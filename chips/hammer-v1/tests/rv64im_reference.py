"""Instruction-level oracle, encoding helpers and the matched workload contract."""

import hashlib
import json
import re
import struct
from pathlib import Path

MASK = (1 << 64) - 1
DMEM = 0x10000000
DDR = 0x40000000
BREAK = 0x00100073
RESULTS = ("sum", "product_lo", "quotient", "remainder")
DATASETS = ("signed", "zero", "overflow")


def signed(x, bits):
    return (x & ((1 << (bits - 1)) - 1)) - (x & (1 << (bits - 1)))


def divrem(a, b, bits, unsigned=False):
    mask = (1 << bits) - 1
    a, b = a & mask, b & mask
    if not b:
        return mask, a
    if not unsigned:
        a, b = signed(a, bits), signed(b, bits)
    q = abs(a) // abs(b)
    if (a < 0) != (b < 0):
        q = -q
    return q & mask, (a - q * b) & mask


def four_results(a, b):
    return ((a + b) & MASK, (a * b) & MASK, *divrem(a, b, 64))


def words_bytes(words):
    return b"".join(struct.pack("<Q", word) for word in words)


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def load_json(path):
    def unique(items):
        result = {}
        for key, value in items:
            if key in result:
                raise ValueError(f"{path}: duplicate key {key!r}")
            result[key] = value
        return result
    return json.loads(Path(path).read_text(encoding="utf-8"), object_pairs_hook=unique)


def pinned(root, binding):
    name = binding["path"]
    path = root / name
    if not path.resolve().is_relative_to(root.resolve()) or path.resolve() != path.absolute():
        raise ValueError(f"Invalid bound path: {name}")
    if digest(path) != binding["sha256"]:
        raise ValueError(f"SHA-256 mismatch: {name}")
    return path


def u64_hex(value):
    if not isinstance(value, str) or not re.fullmatch(r"[a-f0-9]{16}", value):
        raise ValueError(f"Expected 16 lowercase hex digits, got {value!r}")
    return int(value, 16)


def r(rd, a, b, f=0, funct7=0, word=False):
    return funct7 << 25 | b << 20 | a << 15 | f << 12 | rd << 7 | (0x3B if word else 0x33)


def i(rd, a, imm, f=0, op=0x13):
    return (imm & 0xFFF) << 20 | a << 15 | f << 12 | rd << 7 | op


def s(a, b, off, f=3):
    return (off & 0xFE0) << 20 | b << 20 | a << 15 | f << 12 | (off & 0x1F) << 7 | 0x23


def branch(a, b, off, f=0):
    return ((off & 0x1000) << 19 | (off & 0x7E0) << 20 | b << 20 | a << 15 |
            f << 12 | (off & 0x1E) << 7 | (off & 0x800) >> 4 | 0x63)


def jal(rd, off):
    return ((off & 0x100000) << 11 | (off & 0x7FE) << 20 | (off & 0x800) << 9 |
            (off & 0xFF000) | rd << 7 | 0x6F)


def lui(rd, page, op=0x37):
    return (page & 0xFFFFF) << 12 | rd << 7 | op


def ld(rd, a, off, f=3):
    return i(rd, a, off, f, 0x03)


class Trap(Exception):
    def __init__(self, cause, pc):
        self.cause, self.pc = cause, pc
        super().__init__(f"trap {cause} at {pc:#x}")


class Machine:
    """Sequential RV64IM model. The sparse byte maps contain initialized bytes only."""

    def __init__(self, program, initial, imem_words, dmem_words):
        self.instructions = dict(enumerate(program))
        self.imem_limit = 4 * imem_words
        self.dmem_limit = DMEM + 8 * dmem_words
        self.mem = {
            DMEM + off + n: (word >> (8 * n)) & 255
            for off, word in initial.items() for n in range(8)
        }
        self.reg = [0] * 32
        self.pc = 0
        self.traffic = []

    def step(self):
        pc = self.pc
        if pc >= self.imem_limit:
            raise Trap(1, pc)
        insn = self.instructions[pc // 4]
        op = insn & 127
        rd, f3, ra, rb, f7 = ((insn >> shift) & mask for shift, mask in
                              ((7, 31), (12, 7), (15, 31), (20, 31), (25, 127)))
        a, b = self.reg[ra], self.reg[rb]
        imm = signed(insn >> 20, 12)
        destination = pc + 4
        result = None
        mem = (0, 0, 0, 0, 0, 0)
        if op in (0x37, 0x17):
            result = signed(insn & 0xfffff000, 32) + (pc if op == 0x17 else 0)
        elif op in (0x6F, 0x67, 0x63):
            if op == 0x6F:
                off = ((insn >> 31) << 20 | (insn & 0xFF000) |
                       ((insn >> 20) & 1) << 11 | ((insn >> 21) & 1023) << 1)
                destination = pc + signed(off, 21)
                result = pc + 4
            elif op == 0x67 and f3 == 0:
                destination = (a + imm) & ~1
                result = pc + 4
            elif op == 0x63 and f3 in (0, 1, 4, 5, 6, 7):
                sa, sb = signed(a, 64), signed(b, 64)
                taken = {0: a == b, 1: a != b, 4: sa < sb,
                         5: sa >= sb, 6: a < b, 7: a >= b}[f3]
                if taken:
                    off = ((insn >> 31) << 12 | ((insn >> 7) & 1) << 11 |
                           ((insn >> 25) & 63) << 5 | ((insn >> 8) & 15) << 1)
                    destination = pc + signed(off, 13)
            else:
                raise Trap(2, pc)
            if destination % 4:
                raise Trap(0, pc)
        elif op in (0x03, 0x23):
            write = op == 0x23
            if f3 > (3 if write else 6):
                raise Trap(2, pc)
            width = 1 << (f3 % 4)
            off = signed((insn >> 25) << 5 | rd, 12) if write else imm
            address = (a + off) & MASK
            if address % width:
                raise Trap(6 if write else 4, pc)
            is_ddr = DDR <= address < DDR + 65536
            if not (DMEM <= address < self.dmem_limit or is_ddr):
                raise Trap(7 if write else 5, pc)
            shift = address % 8
            if write:
                self.mem.update({address + n: (b >> (8 * n)) & 255 for n in range(width)})
                mask, payload = ((1 << width) - 1) << shift, (b << (8 * shift)) & MASK
                mem = (1, 1, address, mask, payload, 0)
            else:
                raw = sum(self.mem[address + n] << (8 * n) for n in range(width))
                result = (signed(raw, width * 8) if f3 < 4 else raw) & MASK
                mem = (1, 0, address, 0, 0, result)
            if is_ddr:
                self.traffic.append((int(write), (address - DDR) // 64,
                                     mem[3] << ((address % 64) & ~7) if write else MASK,
                                     (mem[4] & sum(255 << (8*n) for n in range(8)
                                                   if mem[3] >> n & 1))
                                     << (8 * ((address % 64) & ~7)) if write else 0))
        elif op in (0x13, 0x1B, 0x33, 0x3B):
            bits = 32 if op in (0x1B, 0x3B) else 64
            unsigned_mask = (1 << bits) - 1
            rr = op in (0x33, 0x3B)
            if rr and f7 == 1:
                if f3 < 4:
                    if bits == 32 and f3 != 0:
                        raise Trap(2, pc)
                    aa = signed(a, bits) if f3 in (1, 2) else a & unsigned_mask
                    bb = signed(b, bits) if f3 == 1 else b & unsigned_mask
                    result = (aa * bb) >> (bits if f3 else 0)
                else:
                    result = divrem(a, b, bits, unsigned=f3 % 2)[f3 >= 6]
            else:
                if bits == 32 and f3 not in (0, 1, 5):
                    raise Trap(2, pc)
                shift_tag = f7 if rr or bits == 32 else insn >> 26
                alternate = 0x20 if rr or bits == 32 else 0x10
                if rr or f3 in (1, 5):
                    if shift_tag not in ((0, alternate) if f3 == 5 or (rr and f3 == 0) else (0,)):
                        raise Trap(2, pc)
                b = b if rr else imm & MASK
                sh = b % bits
                result = (
                    lambda: a - b if rr and f7 == 0x20 else a + b,
                    lambda: a << sh,
                    lambda: int(signed(a, 64) < signed(b, 64)),
                    lambda: int(a < b),
                    lambda: a ^ b,
                    lambda: (signed(a, bits) if shift_tag == alternate else a & unsigned_mask) >> sh,
                    lambda: a | b,
                    lambda: a & b,
                )[f3]()
            if bits == 32:
                result = signed(result, 32)
        elif op == 0x0F and f3 == rd == ra == 0 and insn >> 28 == 0:
            pass
        else:
            raise Trap({0x73: 11, BREAK: 3}.get(insn, 2), pc)
        self.pc = destination & MASK
        we = result is not None and rd != 0
        if we:
            self.reg[rd] = result & MASK
        return (pc, self.pc, insn, int(we), rd if we else 0, self.reg[rd] if we else 0, *mem)

    def run(self, limit):
        retired = []
        for _ in range(limit + 1):
            try:
                retired.append(self.step())
            except Trap as trap:
                return retired, trap
        raise ValueError(f"Oracle did not trap within {limit} instructions")


PROGRAM = [
    lui(1, (DMEM + 0x1000) >> 12),     # x1: operands
    lui(2, (DMEM + 0x2000) >> 12),     # x2: results
    lui(3, DDR >> 12),
    i(3, 3, 24),                     # x3: external DDR, nonzero starting lane
    lui(4, DMEM >> 12),
    ld(4, 4, 0),                     # x4: record count
    ld(5, 1, 0),                     # loop:
    ld(6, 1, 8),
    r(7, 5, 6), r(8, 5, 6, 0, 1), r(9, 5, 6, 4, 1), r(10, 5, 6, 6, 1),
    *[s(3, 7+n, n*8) for n in range(4)],
    *[ld(11+n, 3, n*8) for n in range(4)],
    *[s(2, 11+n, n*8) for n in range(4)],
    i(1, 1, 16), i(2, 2, 32), i(3, 3, 32), i(4, 4, -1), branch(4, 0, (6-28)*4, 1),
    BREAK,
]
LAYOUT = {"count_offset": 0, "operand_offset": 0x1000, "result_offset": 0x2000,
          "ddr_byte_address": DDR + 24, "byte_order": "little", "output_words": list(RESULTS)}


def dataset_memory(pairs):
    return {0: len(pairs), **{0x1000 + n*8: x for n, x in enumerate(y for p in pairs for y in p)}}


def dataset_words(pairs):
    return [word for pair in pairs for word in four_results(*pair)]


def read_workload(path):
    root = Path.cwd()
    workload = load_json(path)
    if (workload["schema"] != "hammer-matched-workload/v1" or workload["layout"] != LAYOUT
            or workload["program"] != [f"{insn:08x}" for insn in PROGRAM]
            or workload["dataset_pairs"] != 64 or tuple(workload["datasets"]) != DATASETS):
        raise ValueError("Workload declaration does not match the fixed program and layout")
    for name in DATASETS:
        binding = workload["datasets"][name]
        if binding["path"] != f"tests/hil/{name}.input.json":
            raise ValueError(f"{name}: not an admitted dataset path")
        input_path = pinned(root, binding)
        doc = load_json(input_path)
        payload = doc["inputs"]
        if (set(doc) != {"inputs"} or payload["program"] != workload["program"]
                or set(payload) != {"program", "pairs"}):
            raise ValueError(f"{name}: invalid staged inputs")
        pairs = [tuple(u64_hex(word) for word in pair) for pair in payload["pairs"]]
        if len(pairs) != 64 or any(len(pair) != 2 for pair in pairs) or len(set(pairs)) != 64:
            raise ValueError(f"{name}: expected 64 distinct ordered pairs")
        if not (any(a >> 63 != b >> 63 for a, b in pairs) and any(b == 0 for _, b in pairs)
                and (1 << 63, MASK) in pairs):
            raise ValueError(f"{name}: missing mixed signs, divide-zero or overflow")
        yield name, binding, pairs
