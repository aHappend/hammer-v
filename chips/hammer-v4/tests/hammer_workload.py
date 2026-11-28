"""Independent RV64 workload images and the frozen-vector byte layout."""

import hashlib
import json
import struct
from pathlib import Path

MASK64 = (1 << 64) - 1
BASE = 0x80000000
ARRAY_A = BASE + 0x10000
ARRAY_B = BASE + 0x10200
RESULT = BASE + 0x10400
ARCH_DATA = BASE + 0x12000
ROOT = BASE + 0x18000
READY = 0x5A5
ARCH_READY = 0x6A5
MAGIC = 0x48414D4D45525634
IDENTITY = 0x0002000000024859
CASE_IDS = {"ascending", "high_bit", "wrap"}
INPUT_KEYS = ("a0", "a_step", "b0", "b_step")


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def vectors(path):
    publication = json.loads(Path(path).read_bytes())
    require(publication["schema"] == "vulcan-black-box-vectors/v1", "oracle schema")
    cases = publication["cases"]
    require(set(cases) == CASE_IDS, "oracle case IDs")
    for name, row in cases.items():
        inp, out = row["inputs"], row["expected"]
        require(set(inp) == set(INPUT_KEYS) and set(out) == {"sum64"}, f"{name}: oracle fields")
        require(all(type(x) is int and 0 <= x <= MASK64 for x in (*inp.values(), *out.values())),
                f"{name}: not unsigned 64-bit patterns")
        # Audit the publication with the closed-form identity. Never substitute this
        # value for an oracle output or use the shortcut in a timed implementation.
        a, da, b, db = (inp[k] for k in INPUT_KEYS)
        independent = (64*a*b + 2016*(a*db + b*da) + 85344*da*db) & MASK64
        require(out["sum64"] == independent, f"{name}: frozen oracle disagrees with specification")
    return cases


def arrays(inp):
    a, da, b, db = (inp[k] for k in INPUT_KEYS)
    return (tuple((a + i*da) & MASK64 for i in range(64)),
            tuple((b + i*db) & MASK64 for i in range(64)))


class Code:
    """Only uncompressed ISA encodings used by these test programs."""

    def __init__(self):
        self.words = []
        self.labels = {}
        self.fixups = []

    def emit(self, word):
        self.words.append(word)

    def label(self, name):
        require(name not in self.labels, f"duplicate label {name}")
        self.labels[name] = 4*len(self.words)

    def pad(self, offset):
        require(offset >= 4*len(self.words) and offset % 4 == 0, "guest segment overlap")
        while 4*len(self.words) < offset:
            self.addi(0, 0, 0)

    def i(self, op, d, f, s, imm):
        require(-2048 <= imm <= 2047, f"guest I immediate {imm}")
        self.emit(((imm & 4095) << 20) | (s << 15) | (f << 12) | (d << 7) | op)

    def r(self, op, d, f, s, t, f7=0):
        self.emit((f7 << 25) | (t << 20) | (s << 15) | (f << 12) | (d << 7) | op)

    def addi(self, d, s, n):
        self.i(0x13, d, 0, s, n)

    def load(self, d, s, n=0, f=3):
        self.i(0x03, d, f, s, n)

    def store(self, t, s, n=0, f=3):
        require(-2048 <= n <= 2047, f"guest S immediate {n}")
        self.emit((((n >> 5) & 127) << 25) | (t << 20) | (s << 15) |
                  (f << 12) | ((n & 31) << 7) | 0x23)

    def upper(self, op, d, imm):
        self.emit(((imm & 0xFFFFF) << 12) | (d << 7) | op)

    def csr(self, d, address, s=0, op=2):
        self.emit((address << 20) | (s << 15) | (op << 12) | (d << 7) | 0x73)

    def branch(self, f, s, t, name):
        def encode(n):
            require(-4096 <= n <= 4094 and n % 2 == 0, f"branch range to {name}")
            return (((n >> 12) & 1) << 31) | (((n >> 5) & 63) << 25) | (t << 20) | (
                s << 15) | (f << 12) | (((n >> 1) & 15) << 8) | (((n >> 11) & 1) << 7) | 0x63
        self.fixups.append((len(self.words), name, encode))
        self.emit(0)

    def address(self, d, name):
        idx = len(self.words)
        self.fixups.append((idx, name, lambda n: (((n + 0x800) >> 12) & 0xFFFFF) << 12 |
                            (d << 7) | 0x17))
        self.fixups.append((idx + 1, name, lambda n: (((n + 4) & 4095) << 20) |
                            (d << 15) | (d << 7) | 0x13))
        self.emit(0)
        self.emit(0)

    def finish(self):
        for i, label, encode in self.fixups:
            self.words[i] = encode(self.labels[label] - 4*i)
        return tuple(self.words)


def dot_program():
    c = Code()
    c.upper(0x17, 5, 0x10)               # x5 = A (entry + 64 KiB)
    c.addi(6, 5, 512)
    c.addi(28, 5, 1024)
    c.store(10, 28, 24)                  # observe the boot ABI
    c.store(11, 28, 32)
    c.addi(7, 0, 64)
    c.addi(8, 0, 0)
    c.csr(29, 0xB00)
    c.label("loop")
    c.load(9, 5)
    c.load(12, 6)
    c.r(0x33, 13, 0, 9, 12, 1)         # MUL
    c.r(0x33, 8, 0, 8, 13)
    c.addi(5, 5, 8)
    c.addi(6, 6, 8)
    c.addi(7, 7, -1)
    c.branch(1, 7, 0, "loop")
    c.csr(30, 0xB00)
    c.r(0x33, 30, 0, 30, 29, 0x20)
    c.store(8, 28)
    c.store(30, 28, 8)
    c.emit(0x0330000F)                   # FENCE rw,rw
    c.addi(31, 0, READY)
    c.emit(0x0000006F)                   # Wait for the host to halt the hart.
    return c.finish()


def architecture_program():
    c = Code()
    c.address(5, "mtrap")
    c.csr(0, 0x305, 5, 1)               # mtvec
    c.upper(0x17, 18, 0x12)             # align PC to physical data via the add below
    c.addi(18, 18, -12)
    c.addi(5, 0, -21)
    c.addi(6, 0, 4)
    c.r(0x33, 7, 4, 5, 6, 1)          # DIV -21/4 = -5
    c.addi(8, 0, -5)
    c.branch(1, 7, 8, "fail_m")
    c.r(0x3B, 7, 0, 5, 6, 1)          # MULW -21*4 = -84 (sign extended)
    c.addi(8, 0, -84)
    c.branch(1, 7, 8, "fail_m")
    c.r(0x3B, 7, 4, 5, 0, 1)          # DIVW by zero = -1
    c.addi(8, 0, -1)
    c.branch(1, 7, 8, "fail_m")
    c.addi(5, 0, 7)
    c.store(5, 18)
    c.addi(6, 0, 9)
    c.r(0x2F, 7, 3, 18, 6)            # AMOADD.D returns old value 7
    c.branch(1, 7, 5, "fail_m")
    c.r(0x2F, 7, 3, 18, 0, 0x08)      # LR.D sees 16
    c.addi(8, 0, 16)
    c.branch(1, 7, 8, "fail_m")
    c.r(0x2F, 7, 3, 18, 6, 0x0C)      # SC.D stores 9
    c.branch(1, 7, 0, "fail_m")
    c.load(7, 18)
    c.branch(1, 7, 6, "fail_m")
    c.address(5, "patched")
    c.i(0x67, 1, 0, 5, 0)            # populate the I-cache with the original code
    c.branch(1, 7, 0, "fail_m")
    c.upper(0x37, 6, 0x02A00)
    c.addi(6, 6, 0x393)                # addi x7, x0, 42
    c.store(6, 5, 0, 2)
    c.emit(0x0000100F)                 # FENCE.I, invalidate stale instructions
    c.i(0x67, 1, 0, 5, 0)
    c.addi(8, 0, 42)
    c.branch(1, 7, 8, "fail_m")

    c.upper(0x37, 19, 0x02000)         # CLINT MSIP
    c.addi(5, 0, 8)
    c.csr(0, 0x304, 5, 2)             # mie.MSIE
    c.csr(0, 0x300, 5, 2)             # mstatus.MIE
    c.addi(22, 0, 0)
    c.addi(5, 0, 1)
    c.store(5, 19, 0, 2)
    c.label("wait_irq")
    c.branch(0, 22, 0, "wait_irq")
    c.addi(5, 0, -1)
    c.i(0x13, 5, 1, 5, 63)
    c.addi(5, 5, 3)
    c.branch(1, 22, 5, "fail_m")

    c.upper(0x37, 5, 0x10010)         # UART LSR: transmitter can accept a byte
    c.load(6, 5, 5, 4)
    c.i(0x13, 6, 7, 6, 0x20)
    c.branch(0, 6, 0, "fail_m")
    c.upper(0x37, 5, 0x0C000)         # PLIC priority register for source 1
    c.addi(6, 0, 3)
    c.store(6, 5, 4, 2)
    c.load(7, 5, 4, 6)
    c.branch(1, 7, 6, "fail_m")

    c.addi(5, 0, 1)
    c.i(0x13, 5, 1, 5, 60)
    c.i(0x13, 5, 1, 5, 3)             # high 4 bits = Sv39 mode 8
    c.upper(0x37, 6, 0x80)
    c.addi(6, 6, 0x18)                # root PPN = 0x80018
    c.r(0x33, 5, 6, 5, 6)
    c.csr(0, 0x180, 5, 1)
    c.emit(0x12000073)                 # SFENCE.VMA
    c.upper(0x37, 7, 0x40000)
    c.address(5, "strap")
    c.address(6, "entry")
    c.r(0x33, 5, 0, 5, 6, 0x20)
    c.r(0x33, 5, 0, 5, 7)
    c.csr(0, 0x105, 5, 1)             # stvec at S virtual alias
    c.address(5, "supervisor")
    c.r(0x33, 5, 0, 5, 6, 0x20)
    c.r(0x33, 5, 0, 5, 7)
    c.csr(0, 0x341, 5, 1)             # mepc
    c.upper(0x37, 5, 0x0B)
    c.addi(5, 5, 0x100)               # delegate U ecall and I/L/S page faults
    c.csr(0, 0x302, 5, 1)
    c.addi(5, 0, 1)
    c.i(0x13, 5, 1, 5, 11)
    c.csr(0, 0x300, 5, 1)             # MPP = S
    c.emit(0x30200073)                # MRET

    c.label("mtrap")
    c.csr(22, 0x342)
    c.branch(5, 22, 0, "fail_m")       # BGE: no synchronous M traps are expected
    c.store(0, 19, 0, 2)
    c.emit(0x30200073)
    c.label("patched")
    c.addi(7, 0, 0)
    c.i(0x67, 0, 0, 1, 0)
    c.label("fail_m")
    c.addi(31, 0, 0x6E1)
    c.emit(0x0000006F)

    c.label("supervisor")
    c.upper(0x37, 14, 0x40002)
    c.load(8, 14)
    c.addi(9, 0, 9)
    c.branch(1, 8, 9, "fail_s")
    c.addi(27, 0, 0)
    c.upper(0x37, 15, 0x40003)         # S read-only alias
    c.addi(16, 0, 15)
    c.store(0, 15)                    # delegated store page fault; cannot clobber data
    c.addi(9, 0, 1)
    c.branch(1, 27, 9, "fail_s")
    c.upper(0x37, 15, 0x40004)         # unmapped virtual page
    c.addi(16, 0, 13)
    c.load(0, 15)
    c.addi(9, 0, 2)
    c.branch(1, 27, 9, "fail_s")
    c.upper(0x37, 15, 0x40005)         # U data, S SUM=0
    c.load(0, 15)
    c.addi(9, 0, 3)
    c.branch(1, 27, 9, "fail_s")
    c.upper(0x37, 5, 0x40001)         # U executable alias, same physical code page
    c.address(6, "user")
    c.address(7, "entry")
    c.r(0x33, 6, 0, 6, 7, 0x20)
    c.r(0x33, 5, 0, 5, 6)
    c.csr(0, 0x141, 5, 1)
    c.addi(5, 0, 0x100)
    c.csr(0, 0x100, 5, 3)            # clear SPP
    c.emit(0x10200073)               # SRET to U

    c.label("user")
    c.load(8, 15)
    c.addi(9, 0, 9)
    c.branch(1, 8, 9, "fail_s")
    c.addi(9, 0, 77)
    c.store(9, 15)
    c.addi(16, 0, 8)
    c.emit(0x00000073)               # U ECALL returns to S handler, not U
    c.emit(0x0000006F)

    c.label("strap")
    c.csr(24, 0x142)                 # scause
    c.csr(25, 0x143)                 # stval
    c.branch(1, 24, 16, "fail_s")
    c.addi(5, 0, 8)
    c.branch(0, 24, 5, "done")
    c.branch(1, 25, 15, "fail_s")
    c.addi(27, 27, 1)
    c.csr(5, 0x141)
    c.addi(5, 5, 4)
    c.csr(0, 0x141, 5, 1)
    c.emit(0x10200073)
    c.label("done")
    c.addi(5, 0, 3)
    c.branch(1, 27, 5, "fail_s")
    c.load(8, 14)
    c.addi(9, 0, 77)
    c.branch(1, 8, 9, "fail_s")
    c.emit(0x0330000F)
    c.addi(31, 0, ARCH_READY)
    c.emit(0x0000006F)
    c.label("fail_s")
    c.addi(31, 0, 0x6E2)
    c.emit(0x0000006F)
    c.labels["entry"] = 0
    return c.finish()


def packed_program(program):
    return struct.pack(f"<{len(program)}I", *program)


def instructions(program):
    image = packed_program(program)
    return tuple(word[0] for word in struct.iter_unpack("<Q", image + bytes(-len(image) % 8)))


def page_tables():
    def pte(address, flags=1):
        return ((address >> 12) << 10) | flags
    return (
        (ROOT + 8, pte(ROOT + 0x1000)),              # VPN2 of 0x40000000
        (ROOT + 0x1000, pte(ROOT + 0x2000)),
        (ROOT + 0x2000, pte(BASE, 0x4B)),           # S RX, accessed
        (ROOT + 0x2008, pte(BASE, 0x5B)),           # U RX, accessed
        (ROOT + 0x2010, pte(ARCH_DATA, 0xC7)),      # S RW, accessed + dirty
        (ROOT + 0x2018, pte(ARCH_DATA, 0x43)),      # S R, accessed
        (ROOT + 0x2020, 0),                        # invalid
        (ROOT + 0x2028, pte(ARCH_DATA, 0xD7)),      # U RW, accessed + dirty
    )
