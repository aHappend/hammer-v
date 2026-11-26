"""Instruction-level reference and directed architectural stimuli."""

import random

from hammer_workloads import DATA, DDR, DONE, MASK, Program, ROW


def signed(v, width=64):
    v &= (1 << width) - 1
    return v - (1 << width) if v >> (width - 1) else v


def m_op(f, a, b, width):
    if f == 0:
        return a * b
    if f < 4:
        a = signed(a) if f != 3 else a
        b = signed(b) if f == 1 else b
        return (a * b) >> 64
    if not f & 1:
        a, b = signed(a, width), signed(b, width)
    if b == 0:
        return -1 if f < 6 else a
    q = abs(a) // abs(b)
    if (a < 0) != (b < 0):
        q = -q
    return q if f < 6 else a - q*b


class Model:
    """Scalar, byte-addressed ISA model independent of pipeline, bus, and cache."""

    def __init__(self, words, initial=None, instruction_words=16384, data_words=8192):
        self.program = dict(enumerate(words))
        self.imem_limit = 4 * instruction_words
        self.dmem_limit = DATA + 8 * data_words
        self.memory = {}
        self.x = [0] * 32
        self.csr = {0x300: 0, 0x302: 0, 0x305: 0, 0x105: 0}
        self.reservation = None
        self.pc, self.priv = 0, 3
        self.retired, self.traps, self.ddr_ops = [], [], []
        for offset, value in (initial or {}).items():
            self.put(DATA + offset, 8, value)

    def get(self, address, width):
        return sum(self.memory.get(address + i, 0) << (8*i) for i in range(width))

    def put(self, address, width, value):
        for i in range(width):
            self.memory[address + i] = (value >> (8*i)) & 255
        if self.reservation is not None and address // 8 == self.reservation[0] // 8:
            self.reservation = None

    def trap(self, cause, tval):
        target = 1 if self.priv != 3 and self.csr[0x302] >> cause & 1 else 3
        base = 0x100 if target == 1 else 0x300
        self.traps.append((self.pc, cause, tval, target, 0))
        self.csr[base + 0x41] = self.pc
        self.csr[base + 0x42] = cause
        self.csr[base + 0x43] = tval
        status = self.csr[0x300]
        self.csr[0x300] = ((status & ~(3 << 11)) | self.priv << 11 if target == 3
                           else (status & ~(1 << 8)) | ((self.priv & 1) << 8))
        self.reservation = None
        self.pc, self.priv = self.csr[base + 5] & ~3, target

    def step(self):
        pc = self.pc
        if pc >= self.imem_limit:
            self.trap(1, pc)
            return
        w = self.program.get(pc // 4, 0)
        op, rd, f, rs1, rs2 = w & 127, w >> 7 & 31, w >> 12 & 7, w >> 15 & 31, w >> 20 & 31
        a, b = self.x[rs1], self.x[rs2]
        imm, ext = signed(w >> 20, 12), w >> 25
        npc, value, priv = pc + 4, None, self.priv
        if op == 0x37:
            value = signed(w & 0xFFFFF000, 32)
        elif op in (0x13, 0x1B, 0x33, 0x3B):
            width = 32 if op in (0x1B, 0x3B) else 64
            k = (1 << width) - 1
            immediate = op in (0x13, 0x1B)
            a, b = a & k, (imm if immediate else b) & k
            shift = b % width
            if not immediate and ext == 1:
                value = m_op(f, a, b, width)
            elif f == 0:
                value = a - b if not immediate and ext == 0x20 else a + b
            elif f == 1:
                value = a << shift
            elif f == 2:
                value = int(signed(a, width) < signed(b, width))
            elif f == 3:
                value = int(a < b)
            elif f == 4:
                value = a ^ b
            elif f == 5:
                value = (signed(a, width) if w >> 30 & 1 else a) >> shift
            elif f == 6:
                value = a | b
            else:
                value = a & b
            if width == 32:
                value = signed(value, 32)
        elif op in (0x03, 0x23, 0x2F):
            width = 1 << (f & 3)
            atomic = op == 0x2F
            atom = w >> 27
            writing = op == 0x23 or (atomic and atom != 2)
            displacement = (signed((w >> 25) << 5 | rd, 12) if op == 0x23
                            else 0 if atomic else imm)
            address = (a + displacement) & MASK
            ddr = DDR <= address and address + width <= DDR + 65536
            if address % width:
                self.trap(6 if writing else 4, address)
                return
            if not (DATA <= address and address + width <= self.dmem_limit or ddr and not atomic):
                self.trap(7 if writing else 5, address)
                return
            old = self.get(address, width)
            if op == 3:
                value = old if f & 4 else signed(old, 8*width)
            elif op == 0x23:
                self.put(address, width, b)
            elif atom == 2:
                self.reservation = (address, width)
                value = signed(old, 8*width)
            elif atom == 3:
                value = int(self.reservation != (address, width))
                self.reservation = None
                if value == 0:
                    self.put(address, width, b)
            else:
                bits = 8*width
                other = b & ((1 << bits) - 1)
                operations = {0: old + other, 1: other, 4: old ^ other, 8: old | other,
                              12: old & other, 16: min(signed(old, bits), signed(other, bits)),
                              20: max(signed(old, bits), signed(other, bits)),
                              24: min(old, other), 28: max(old, other)}
                self.put(address, width, operations[atom])
                value = signed(old, bits)
            if ddr:
                shift = address % 8
                self.ddr_ops.append((int(writing), address & ~7,
                                     ((1 << width) - 1) << shift if writing else 0,
                                     (b & ((1 << (8*width)) - 1)) << (8*shift) if writing
                                     else self.get(address & ~7, 8)))
        elif op == 0x63:
            cond = {0: a == b, 1: a != b, 4: signed(a) < signed(b),
                    5: signed(a) >= signed(b), 6: a < b, 7: a >= b}
            d = ((w >> 31) << 12 | ((w >> 7) & 1) << 11 |
                 ((w >> 25) & 63) << 5 | ((w >> 8) & 15) << 1)
            if cond[f]:
                npc = pc + signed(d, 13)
        elif op == 0x6F:
            d = ((w >> 31) << 20 | ((w >> 12) & 255) << 12 |
                 ((w >> 20) & 1) << 11 | ((w >> 21) & 1023) << 1)
            npc = pc + signed(d, 21)
            value = pc + 4
        elif op == 0x0F and f in (0, 1):
            pass
        elif op == 0x73 and f:
            csr = w >> 20
            if self.priv < ((csr >> 8) & 3) or (csr >> 10 == 3 and (f in (1, 5) or rs1)):
                self.trap(2, w)
                return
            value = len(self.retired) if csr == 0xB00 else self.csr.get(csr, 0)
            source = rs1 if f & 4 else a
            if f & 3 == 1:
                self.csr[csr] = source
            elif rs1:
                self.csr[csr] = value | source if f & 3 == 2 else value & ~source
        elif w in (0x30200073, 0x10200073):
            supervisor = w == 0x10200073
            status = self.csr[0x300]
            self.priv = (status >> (8 if supervisor else 11)) & (1 if supervisor else 3)
            self.csr[0x300] = status & ~(1 << 8 if supervisor else 3 << 11)
            npc = self.csr[0x141 if supervisor else 0x341]
        elif w in (0x73, 0x00100073):
            self.trap(8 + self.priv if w == 0x73 else 3, 0 if w == 0x73 else pc)
            return
        else:
            self.trap(2, w)
            return
        if npc & 3:
            self.trap(0, npc)
            return
        if rd and value is not None:
            self.x[rd] = value & MASK
        self.retired.append((pc, npc, w, priv, rd if rd and value is not None else 0,
                             value & MASK if rd and value is not None else 0))
        self.pc = npc

    def run(self):
        for _ in range(50000):
            self.step()
            if self.x[31] == DONE:
                return self
        raise ValueError(f"program never completed in model; last PC {self.pc:#x}")

    def output(self):
        return ROW.pack(self.get(DATA, 8), self.get(DATA + 8, 8))


def arithmetic():
    p = Program()
    p.lui(10, DATA)
    input_words = [0, 1, MASK, 1 << 63, 1 << 31, (-17) & MASK, 3, 0x12345678FFFFFFFF]
    for a, b in ((3, 2), (4, 2), (3, 0), (5, 6), (7, 4), (7, 6), (1, 7), (0, 0)):
        p.ld(1, 10, 64 + 8*a)
        p.ld(2, 10, 64 + 8*b)
        for f in range(8):
            p.r(7, 1, 2, f, 1)
            p.r(5, 5, 7, 4)
        for f in (0, 4, 5, 6, 7):
            p.r(7, 1, 2, f, 1, 0x3B)
            p.r(6, 6, 7)
        for f in (0, 1, 5):
            p.r(7, 1, 2, f, 0, 0x3B)
            p.r(5, 5, 7, 4)
        p.r(7, 1, 2, 5, 0x20, 0x3B)
        p.r(6, 6, 7)
        p.i(7, 1, -1, op=0x1B)
        p.r(5, 5, 7, 4)
    p.finish()
    return p.encode(), {64 + 8*i: x for i, x in enumerate(input_words)}


def seeded(seed, tail):
    rng = random.Random(seed)
    p = Program()
    p.lui(10, DATA)
    p.ld(5, 10, 64)
    p.ld(6, 10, 72)
    p.ld(7, 10, 80)
    offsets = (96, 104, 128, 224, 256)
    for _ in range(30):
        a, b, rd = (rng.randrange(5, 8) for _ in range(3))
        p.r(rd, a, b, rng.randrange(8))
        off = rng.choice(offsets)
        f = rng.randrange(4)
        off += rng.randrange(8 >> f) << f
        p.st(rd, 10, off, f)
        p.ld(a, 10, off, f if f == 3 else f + rng.choice((0, 4)))
        if rng.randrange(4) == 0:
            p.br(rng.randrange(2), a, b, f"s{len(p.words)}")
            label = p.fixups[-1][-1]
            p.i(6, 6, rng.randrange(-128, 128))
            p.label(label)
    upper = (tail + 2048) & ~4095
    if tail > 4096:
        p.lui(11, DATA + 4096)
        p.st(5, 11)
        p.st(6, 10)
        p.lui(12, DATA + 8192)
        p.st(7, 12)
        p.ld(5, 11)
        p.ld(6, 10)
        p.ld(7, 12)
        p.r(6, 6, 7, 4)
    p.lui(11, upper)
    p.i(11, 11, tail - upper)
    p.r(11, 10, 11)
    p.st(5, 11)
    p.emit(0x0000000F)
    p.ld(7, 11)
    p.r(6, 6, 7, 4)
    p.emit(0x0000100F)
    p.finish()
    return p.encode(), {64 + i*8: rng.getrandbits(64) for i in range(3)}


def atomics():
    p = Program()
    p.i(1, 0, 0x180)
    p.csr(0, 0x305, 1, 1)
    p.lui(10, DATA)
    p.i(10, 10, 128)
    p.i(11, 10, 4)
    p.i(12, 0, -4)
    p.i(13, 0, 7)
    p.st(12, 10)
    p.atom(2, 5, 11, width=2)
    p.atom(3, 7, 10, 13)  # same doubleword, but wrong width/address
    p.r(6, 6, 7)
    p.atom(3, 7, 11, 13, width=2)  # prior failed SC consumed reservation
    p.r(6, 6, 7)
    p.atom(2, 7, 10)
    p.st(13, 10, 8)  # disjoint doubleword
    p.atom(3, 7, 10, 12)
    p.r(6, 6, 7)
    for width, base in ((2, 11), (3, 10)):
        for op in (20, 16, 24, 28, 0, 1, 4, 8, 12):
            p.atom(op, 7, base, 13, width, 3)
            p.r(5, 5, 7, 4)
    p.atom(2, 7, 10)
    p.atom(0, 7, 10, 13)
    p.atom(3, 7, 10, 12)
    p.r(6, 6, 7)
    p.atom(2, 7, 10)
    p.emit(0x73)  # precise trap invalidates an otherwise matching reservation
    p.atom(3, 7, 10, 13)
    p.r(6, 6, 7)
    p.ld(7, 10)
    p.r(5, 5, 7)
    p.finish()
    while len(p.words) < 0x180 // 4:
        p.emit(0)
    p.csr(1, 0x341)
    p.i(1, 1, 4)
    p.csr(0, 0x341, 1, 1)
    p.emit(0x30200073)
    return p.encode(), {}


def privilege():
    p = Program()
    p.i(1, 0, 0x100)
    p.csr(0, 0x305, 1, 1)
    p.i(1, 0, 0x180)
    p.csr(0, 0x105, 1, 1)
    p.i(1, 0, 1 << 8)
    p.csr(0, 0x302, 1, 1)
    p.lui(1, 0x1000)
    p.i(1, 1, -2048)
    p.csr(0, 0x300, 1, 1)
    p.i(1, 0, 0x80)
    p.csr(0, 0x341, 1, 1)
    p.emit(0x30200073)
    while len(p.words) < 0x80 // 4:
        p.emit(0)
    p.emit(0x73)                     # S ecall to M
    p.i(1, 0, 0xA0)
    p.csr(0, 0x141, 1, 1)
    p.emit(0x10200073)               # enter U
    while len(p.words) < 0xA0 // 4:
        p.emit(0)
    p.emit(0x73)                     # U ecall delegated to S
    p.csr(7, 0x300)                  # forbidden mstatus read in U
    p.lui(10, DATA)
    p.ld(7, 10, 1)                   # precise load-address-misaligned
    p.lui(10, DATA + 0x10000)
    p.st(7, 10)                      # first byte beyond production DMEM
    p.emit(0xFFFFFFFF)
    p.finish()
    for base, scratch in ((0x300, 5), (0x100, 6)):
        while len(p.words) < (0x100 if base == 0x300 else 0x180) // 4:
            p.emit(0)
        p.csr(2, base + 0x42)
        p.csr(3, base + 0x43)
        p.r(scratch, scratch, 2)
        p.r(scratch, scratch, 3, 4)
        p.csr(4, base + 0x41)
        p.i(4, 4, 4)
        p.csr(0, base + 0x41, 4, 1)
        p.emit(0x30200073 if base == 0x300 else 0x10200073)
    return p.encode(), {}


def interrupts():
    p = Program()
    p.i(1, 0, 0x101)
    p.csr(0, 0x305, 1, 1)
    p.lui(10, 0x02000000)
    p.lui(11, 0x02004000)
    p.st(0, 11)                     # timer is pending first
    p.i(1, 0, 1)
    p.st(1, 10, f=2)                # software IRQ also pending
    p.i(1, 0, 0x88)
    p.csr(0, 0x304, 1, 1)
    p.i(1, 0, 8)
    p.csr(0, 0x300, 1)             # global MIE; MSIP outranks MTIP
    continuation = 4 * len(p.words)
    p.i(5, 5, 3)
    p.finish()
    while len(p.words) < 0x10C // 4:
        p.emit(0)
    p.br(0, 0, 0, "software")
    while len(p.words) < 0x11C // 4:
        p.emit(0)
    p.br(0, 0, 0, "timer")
    p.label("software")
    p.csr(7, 0x342)
    p.st(0, 10, f=2)
    p.i(6, 0, 1)
    p.emit(0x30200073)
    p.label("timer")
    p.csr(7, 0x342)
    p.i(1, 0, -1)
    p.st(1, 11)
    p.i(6, 6, 1, 1)
    p.i(6, 6, 1)
    p.emit(0x30200073)
    return p.encode(), continuation


def halt_resume():
    p = Program()
    p.lui(10, DATA)
    p.i(10, 10, 128)
    p.i(1, 0, 17)
    p.st(1, 10)
    p.atom(2, 2, 10, aqrl=2)
    p.i(3, 0, 27)
    p.st(3, 10, 8)
    p.i(31, 0, 94)
    parked_pc = 4 * len(p.words)
    p.emit(0x0000006F)
    p.atom(3, 6, 10, 3, aqrl=1)
    p.ld(5, 10)
    p.finish()
    return p.encode(), parked_pc
