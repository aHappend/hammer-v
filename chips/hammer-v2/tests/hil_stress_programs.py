"""Reproduce the board-only public RV64 programs and their bounded input layouts."""

import struct

from hammer_workloads import DATA, DDR, Program
from hil_stress_oracle import (
    CASE_IDS, GUARDS, LRSC, SHA_LENGTHS, SIGNED_PAIRS, UNSIGNED_PAIRS,
    amo_rows, linked_nodes, matrices, message, node_address, slabs, sort_values, words,
)

OUT = 0x8000
IRQ_RAW = 0x6000
IRQ_DELAY = 1024
NOP = 0x00000013
MRET = 0x30200073
SRET = 0x10200073


class Guest(Program):
    @property
    def pc(self):
        return 4 * len(self.words)

    def at(self, pc):
        if self.pc > pc or pc % 4:
            raise ValueError(f"Bad instruction layout at {pc:#x}, current PC {self.pc:#x}")
        while self.pc < pc:
            self.emit(NOP)

    def addr(self, rd, value):
        upper = (value + 2048) & ~4095
        self.lui(rd, upper)
        if value != upper:
            self.i(rd, rd, value - upper)

    def jump(self, label):
        self.br(0, 0, 0, label)

    def start(self):
        self.lui(27, DATA)
        self.csr(29, 0xC00)
        self.st(29, 27, 24)

    def end(self, code=93):
        if code == 93:
            self.lui(27, DATA)
            self.csr(30, 0xC00)
            self.ld(29, 27, 24)
            self.r(30, 30, 29, ext=0x20)
            self.st(30, 27, 16)
        self.i(31, 0, code)
        self.emit(0x0000006F)

    def copy(self, src, dst, count, label):
        self.addr(10, src)
        self.addr(11, dst)
        self.i(12, 0, count)
        self.label(label)
        self.ld(13, 10)
        self.st(13, 11)
        self.i(10, 10, 8)
        self.i(11, 11, 8)
        self.i(12, 12, -1)
        self.br(1, 12, 0, label)


def lrsc(p):
    p.addr(10, DATA + 0x1000)
    p.addr(20, DATA + OUT)
    p.ld(2, 10, 8)
    p.ld(3, 10, 16)
    p.atom(2, 4, 10, width=2, aqrl=2)
    p.atom(3, 5, 10, 2, width=2, aqrl=1)
    p.i(5, 5, 1, 3)  # Normalize SC: any nonzero code becomes 1.
    p.i(5, 5, 1, 4)
    p.ld(6, 10)
    p.st(4, 20)
    p.st(5, 20, 8)
    p.st(6, 20, 16)
    p.atom(2, 4, 10, width=2, aqrl=2)
    p.st(3, 10, f=2)
    p.atom(3, 5, 10, 2, width=2, aqrl=1)
    p.i(5, 5, 1, 3)
    p.i(5, 5, 1, 4)
    p.ld(6, 10)
    p.ld(7, 10, 24)
    for off, reg in enumerate((4, 5, 6, 7), 3):
        p.st(reg, 20, off * 8)
    p.end()
    return 2, [(0x1000, words(LRSC))], [(OUT, 56)], {}


def amo(p):
    p.addr(10, DATA + 0x1000)
    p.addr(20, DATA + OUT)
    for f in (1, 0, 4, 12, 8, 16, 20, 24, 28):
        p.ld(2, 10, 8)
        p.atom(f, 3, 10, 2, width=2, aqrl=3)
        p.ld(4, 10)
        p.st(3, 20)
        p.st(4, 20, 8)
        p.i(10, 10, 16)
        p.i(20, 20, 16)
    p.end()
    return 9, [(0x1000, words(x for row in amo_rows() for x in row))], [(OUT, 144)], {}


def clint(p):
    p.addr(20, DATA + OUT)
    p.addr(21, DATA + IRQ_RAW)
    for rd, address in ((11, 0x02000000), (12, 0x02004000), (13, 0x0200BFF8)):
        p.addr(rd, address)
    p.i(1, 0, 0x200)
    p.csr(0, 0x305, 1, 1)
    p.i(1, 0, 0x88)
    p.csr(0, 0x304, 1, 1)
    p.addr(25, 2048)
    p.ld(1, 13)
    p.i(2, 1, IRQ_DELAY)
    p.st(1, 21)
    p.st(2, 21, 8)
    p.st(2, 12)
    p.csr(0, 0x300, 8, 6)
    active_begin = p.pc
    p.label("active")
    p.i(22, 22, 1)
    p.i(23, 23, 7)
    p.br(6, 22, 25, "active")
    active_end = p.pc
    p.st(26, 20, 32)
    p.st(22, 20, 40)
    p.csr(1, 0x344)
    p.i(1, 1, 0x88, 7)
    p.st(1, 20, 48)
    p.st(23, 20, 56)
    p.end()
    p.at(0x200)
    p.i(26, 26, 1)
    p.csr(1, 0x342)
    p.csr(2, 0x343)
    p.i(3, 1, 15, 7)
    p.i(4, 0, 3)
    p.br(0, 3, 4, "nested")
    p.i(4, 0, 7)
    p.br(1, 3, 4, "unexpected")
    p.i(4, 0, 1)
    p.br(1, 26, 4, "unexpected")
    p.st(1, 20)
    p.st(2, 20, 8)
    p.csr(14, 0x300)
    p.csr(15, 0x341)
    p.i(16, 1)
    p.i(17, 2)
    p.ld(3, 13)
    p.st(3, 21, 16)
    p.st(15, 21, 24)
    p.i(3, 0, -1)
    p.st(3, 12)  # Retire the timer source before allowing nested delivery.
    p.i(3, 0, 1)
    p.st(3, 11, f=2)
    p.csr(0, 0x300, 8, 6)
    nested_begin = p.pc
    p.at(p.pc + 32)
    nested_end = p.pc
    p.csr(0, 0x300, 8, 7)
    p.i(3, 0, 2)
    p.br(1, 26, 3, "unexpected")
    p.csr(0, 0x341, 15, 1)
    p.csr(0, 0x342, 16, 1)
    p.csr(0, 0x343, 17, 1)
    p.csr(0, 0x300, 14, 1)
    p.csr(3, 0x341)
    p.st(3, 21, 48)
    p.emit(MRET)
    p.label("nested")
    p.i(4, 0, 2)
    p.br(1, 26, 4, "unexpected")
    p.st(1, 20, 16)
    p.st(2, 20, 24)
    p.csr(3, 0x341)
    p.st(3, 21, 32)
    p.ld(3, 13)
    p.st(3, 21, 40)
    p.st(0, 11, f=2)
    p.emit(MRET)
    p.label("unexpected")
    p.end(95)
    return 2048, [], [(OUT, 64)], {"irq_pc_windows": [active_begin, active_end, nested_begin, nested_end]}


def privilege(p):
    p.addr(20, DATA + OUT)
    p.i(22, 0, 5)
    for csr, val in ((0x305, 0x180), (0x105, 0x220), (0x302, 0x100), (0x300, 0x800),
                     (0x341, 0x80), (0x306, 1), (0x106, 1)):
        p.addr(1, val)
        p.csr(0, csr, 1, 1)
    p.emit(MRET)
    p.at(0x80)
    p.i(22, 22, 11)
    p.emit(0x00000073)
    p.i(22, 22, 13)
    p.i(1, 0, 0xC0)
    p.csr(0, 0x141, 1, 1)
    p.emit(SRET)
    p.at(0xC0)
    p.i(22, 22, 17)
    p.emit(0x00000073)
    p.i(22, 22, 19)
    p.emit(0x00100073)
    p.i(22, 22, 23)
    p.emit(0xFFFFFFFF)
    p.lui(10, DATA + 0x10000)
    p.ld(11, 10)
    p.i(22, 22, 29)
    p.st(22, 20)
    p.st(21, 20, 8)
    p.end()
    for pc, csr, target, ret in ((0x180, 0x300, 3, MRET), (0x220, 0x100, 1, SRET)):
        p.at(pc)
        p.csr(2, csr + 0x42)
        p.csr(3, csr + 0x41)
        p.csr(4, csr + 0x43)
        p.i(5, 0, target)
        for i, reg in enumerate((2, 3, 4, 5)):
            p.st(reg, 20, 8 * i)
        p.i(20, 20, 32)
        p.i(21, 21, 1)
        p.i(3, 3, 4)
        p.csr(0, csr + 0x41, 3, 1)
        p.emit(ret)
    return 5, [], [(OUT, 176)], {}


def halted_patch(p):
    p.addr(20, DATA + OUT)
    callee = 0x100
    p.i(1, 0, callee)
    p.i(2, 1, op=0x67)
    p.st(5, 20)
    p.i(6, 5)
    p.lui(7, 0x01000000)
    p.i(31, 0, 94)
    p.label("wait")
    p.ld(8, 27, 40)
    p.br(1, 8, 0, "go")
    p.i(7, 7, -1)
    p.br(1, 7, 0, "wait")
    p.end(95)
    p.label("go")
    p.emit(0x0000100F)  # FENCE.I, following halted IMEM patch and release.
    p.i(2, 1, op=0x67)
    p.st(5, 20, 8)
    p.r(6, 6, 5)
    p.st(6, 20, 16)
    p.end()
    p.at(callee)
    p.i(5, 0, 37)
    p.i(0, 2, op=0x67)
    return 2, [(40, words((0,)))], [(OUT, 24)], {"patch": [callee, f"{(91 << 20) | (5 << 7) | 0x13:08x}"]}


def dirty(p):
    for rd, off in ((10, 0x3000), (11, 0x3800), (12, 0x1000), (13, 0x1800)):
        p.addr(rd, DATA + off)
    p.i(14, 0, 256)
    p.label("dirty")
    for rd, base, dst in ((1, 10, 12), (2, 11, 13)):
        p.ld(rd, base)
        p.st(rd, dst)
    for rd in (10, 11, 12, 13):
        p.i(rd, rd, 8)
    p.i(14, 14, -1)
    p.br(1, 14, 0, "dirty")
    p.copy(DATA + 0xFF8, DATA + OUT, 514, "reload")
    p.end()
    return 512, [(0xFF8, words(GUARDS[:1])), (0x2000, words(GUARDS[1:])),
                 (0x3000, words(slabs()))], [(0xFF8, 4112), (OUT, 4112)], {}


def ddr_sort(p):
    p.copy(DATA + 0x1000, DDR + 0x1000, 514, "stage")
    p.addr(10, DDR + 0x1008)
    p.i(11, 0, 512)
    p.i(12, 0, 256)
    p.label("gap")
    p.i(5, 12)
    p.i(13, 12, 3, 1)
    p.label("insert")
    p.i(7, 5, 3, 1)
    p.r(7, 7, 10)
    p.ld(8, 7)
    p.i(6, 5)
    p.label("shift")
    p.br(6, 6, 12, "placed")
    p.r(14, 7, 13, ext=0x20)
    p.ld(9, 14)
    p.br(5, 8, 9, "placed")  # signed >=
    p.st(9, 7)
    p.i(7, 14)
    p.r(6, 6, 12, ext=0x20)
    p.jump("shift")
    p.label("placed")
    p.st(8, 7)
    p.i(5, 5, 1)
    p.br(6, 5, 11, "insert")
    p.i(12, 12, 1, 5)
    p.br(1, 12, 0, "gap")
    p.copy(DDR + 0x1000, DATA + OUT, 514, "readback")
    p.end()
    return 512, [(0x1000, words((GUARDS[0], *sort_values(), GUARDS[1])))], [(OUT, 4112)], {}


def ddr_gemm(p):
    p.copy(DATA + 0x1000, DDR + 0x1000, 512, "stage")
    for rd, offset in ((11, 0x1000), (12, 0x1800), (13, 0x2000)):
        p.addr(rd, DDR + offset)
    p.i(14, 0, 16)
    p.label("rows")
    p.i(15, 12)
    p.i(16, 0, 16)
    p.label("cols")
    p.i(17, 11)
    p.i(18, 15)
    p.i(19, 0, 16)
    p.i(20, 0)
    p.label("dot")
    p.ld(21, 17)
    p.ld(22, 18)
    p.r(21, 21, 22, ext=1)
    p.r(20, 20, 21)
    p.i(17, 17, 8)
    p.i(18, 18, 128)
    p.i(19, 19, -1)
    p.br(1, 19, 0, "dot")
    p.st(20, 13)
    p.i(13, 13, 8)
    p.i(15, 15, 8)
    p.i(16, 16, -1)
    p.br(1, 16, 0, "cols")
    p.i(11, 11, 128)
    p.i(14, 14, -1)
    p.br(1, 14, 0, "rows")
    p.copy(DDR + 0x2000, DATA + OUT, 256, "readback")
    p.end()
    return 256, [(0x1000, words(x for row in matrices() for x in row))], [(OUT, 2048)], {}


def pointer_chase(p):
    for i in range(4):
        p.copy(DATA + 0x1000 + i * 0x800, node_address(i * 128), 256, f"stage{i}")
    p.addr(12, DATA + 0x3000)
    p.ld(12, 12)
    p.addr(13, DATA + OUT)
    p.i(14, 0, 512)
    p.label("walk")
    p.br(0, 12, 0, "unexpected")
    p.st(12, 13)
    p.ld(15, 12, 8)
    p.st(15, 13, 8)
    p.ld(12, 12)
    p.i(13, 13, 16)
    p.i(14, 14, -1)
    p.br(1, 14, 0, "walk")
    p.st(12, 13)
    p.end()
    p.label("unexpected")
    p.end(95)
    order, nodes = linked_nodes()
    return 512, [(0x1000, words(x for row in nodes for x in row)),
                 (0x3000, words((node_address(order[0]),)))], [(OUT, 8200)], {}


def divide(p, is_signed):
    pairs = SIGNED_PAIRS if is_signed else UNSIGNED_PAIRS
    p.addr(10, DATA + 0x1000)
    p.addr(20, DATA + OUT)
    p.i(2, 0, len(pairs))
    p.label("next")
    p.ld(3, 10)
    p.ld(4, 10, 8)
    for n, op in enumerate((0x33, 0x3B)):
        f = 4 if is_signed else 5
        p.r(5, 3, 4, f, 1, op)
        p.r(6, 3, 4, f + 2, 1, op)
        p.r(7, 5, 6)
        p.r(7, 7, 3, f=4)
        for i, reg in enumerate((5, 6, 7)):
            p.st(reg, 20, n * 24 + i * 8)
    p.i(10, 10, 16)
    p.i(20, 20, 48)
    p.i(2, 2, -1)
    p.br(1, 2, 0, "next")
    p.end()
    return len(pairs), [(0x1000, words(x for row in pairs for x in row))], [(OUT, 48 * len(pairs))], {}


SHA_K = (
    0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
    0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
    0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
    0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
    0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
    0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
    0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
    0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
)
SHA_IV = (0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
          0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19)


def sigma(p, rd, rs, shifts, tmp, half, rotate_last=True):
    for i, k in enumerate(shifts):
        dst = rd if i == 0 else tmp
        p.i(dst, rs, k, 5, 0x1B)
        if i < 2 or rotate_last:
            p.i(half, rs, 32-k, 1, 0x1B)
            p.r(dst, dst, half, f=6)
        if i:
            p.r(rd, rd, dst, f=4)


def sha256(p):
    p.addr(8, DATA + 0x4320)     # six lengths
    p.addr(9, DATA + 0x8800)     # six canonical digest byte strings
    p.i(7, 0, len(SHA_LENGTHS))
    p.label("sha_case")
    p.ld(12, 8)
    p.addr(10, DATA + 0x4000)
    p.addr(11, DATA + 0x5000)
    p.i(13, 12, 72)
    p.i(13, 13, -64, 7)
    p.r(19, 11, 13)
    p.i(14, 19, -8)
    p.r(16, 11, 12)
    p.br(0, 11, 16, "sha_pad")
    p.label("sha_copy")
    p.ld(15, 10, f=4)
    p.st(15, 11, f=0)
    p.i(10, 10, 1)
    p.i(11, 11, 1)
    p.br(1, 11, 16, "sha_copy")
    p.label("sha_pad")
    p.i(15, 0, 128)
    p.st(15, 11, f=0)
    p.i(11, 11, 1)
    p.br(0, 11, 14, "sha_length")
    p.label("sha_zero")
    p.st(0, 11, f=0)
    p.i(11, 11, 1)
    p.br(1, 11, 14, "sha_zero")
    p.label("sha_length")
    p.i(12, 12, 3, 1)
    for i in range(7, -1, -1):
        p.st(12, 14, i, 0)
        p.i(12, 12, 8, 5)
    p.addr(18, DATA + 0x5000)
    p.addr(20, DATA + 0x5200)
    p.addr(21, DATA + 0x5300)
    p.addr(10, DATA + 0x4300)
    for i in range(0, 32, 8):
        p.ld(1, 10, i)
        p.st(1, 21, i)
    p.label("sha_block")
    p.i(23, 20)
    p.i(24, 0, 16)
    p.label("sha_pack")
    p.ld(1, 18, f=4)
    for i in range(1, 4):
        p.i(1, 1, 8, 1)
        p.ld(2, 18, i, 4)
        p.r(1, 1, 2, f=6)
    p.st(1, 23, f=2)
    p.i(18, 18, 4)
    p.i(23, 23, 4)
    p.i(24, 24, -1)
    p.br(1, 24, 0, "sha_pack")
    p.i(24, 0, 48)
    p.label("sha_expand")
    p.ld(1, 23, -60, 2)
    p.ld(2, 23, -8, 2)
    sigma(p, 3, 1, (7, 18, 3), 5, 6, False)
    sigma(p, 4, 2, (17, 19, 10), 5, 6, False)
    p.ld(1, 23, -64, 2)
    p.ld(2, 23, -28, 2)
    p.r(3, 3, 4, op=0x3B)
    p.r(1, 1, 2, op=0x3B)
    p.r(3, 3, 1, op=0x3B)
    p.st(3, 23, f=2)
    p.i(23, 23, 4)
    p.i(24, 24, -1)
    p.br(1, 24, 0, "sha_expand")
    a, b, c, d, e, f, g, h = range(10, 18)
    for i, reg in enumerate(range(a, h + 1)):
        p.ld(reg, 21, i * 4, 2)
    p.addr(22, DATA + 0x4200)
    p.i(23, 20)
    p.i(24, 0, 64)
    p.label("sha_round")
    sigma(p, 1, e, (6, 11, 25), 2, 3)
    p.r(4, e, f, f=7)
    p.i(2, e, -1, 4)
    p.r(2, 2, g, f=7)
    p.r(4, 4, 2, f=4)
    p.r(1, 1, 4, op=0x3B)
    p.r(1, 1, h, op=0x3B)
    p.ld(2, 22, f=2)
    p.ld(3, 23, f=2)
    p.r(2, 2, 3, op=0x3B)
    p.r(1, 1, 2, op=0x3B)  # T1
    sigma(p, 5, a, (2, 13, 22), 2, 3)
    p.r(4, a, b, f=7)
    p.r(2, a, c, f=7)
    p.r(3, b, c, f=7)
    p.r(4, 4, 2, f=4)
    p.r(4, 4, 3, f=4)
    p.r(5, 5, 4, op=0x3B)  # T2
    for rd, rs in ((h, g), (g, f), (f, e)):
        p.i(rd, rs)
    p.r(e, d, 1, op=0x3B)
    for rd, rs in ((d, c), (c, b), (b, a)):
        p.i(rd, rs)
    p.r(a, 1, 5, op=0x3B)
    p.i(22, 22, 4)
    p.i(23, 23, 4)
    p.i(24, 24, -1)
    p.br(1, 24, 0, "sha_round")
    for i, reg in enumerate(range(a, h + 1)):
        p.ld(1, 21, i * 4, 2)
        p.r(1, 1, reg, op=0x3B)
        p.st(1, 21, i * 4, 2)
    p.br(6, 18, 19, "sha_block")
    for i in range(8):
        p.ld(1, 21, i * 4, 6)
        for j in range(4):
            p.i(2, 1, 24-j*8, 5)
            p.st(2, 9, i*4+j, 0)
    p.i(9, 9, 32)
    p.i(8, 8, 8)
    p.i(7, 7, -1)
    p.br(1, 7, 0, "sha_case")


def predictor(p):
    p.addr(20, DATA + OUT)
    p.i(11, 0, 8)
    start = 0x40
    p.label("pass")
    for site in range(24):
        p.at(start + site * 64)
        p.i(3, 10, site, 4)
        p.i(3, 3, 1, 7)
        p.br(0, 3, 0, f"skip{site}")
        p.i(5, 5, 4 * (site + 1))
        p.label(f"skip{site}")
        p.i(6, 5, -(site+1))
        p.st(6, 20)
        p.ld(5, 20)
        p.i(5, 5, 0)  # Immediate consumer of the load feeds the next site's state.
        p.i(20, 20, 8)
    p.i(10, 10, 1)
    p.br(6, 10, 11, "pass")
    p.st(5, 20)
    sha256(p)
    p.end()
    data = [(0x4000, message().ljust(264, b"\0")),
            (0x4200, struct.pack("<72I", *SHA_K, *SHA_IV) + words(SHA_LENGTHS))]
    return 192, data, [(OUT, 1544), (0x8800, 192)], {}


BUILDERS = (lrsc, amo, clint, privilege, halted_patch, dirty, ddr_sort, ddr_gemm,
            pointer_chase, lambda p: divide(p, True), lambda p: divide(p, False), predictor)


def stimulus(case_id):
    index = CASE_IDS.index(case_id)
    p = Guest()
    p.start()
    size, data, readback, extra = BUILDERS[index](p)
    return {
        "workload_id": 5 + index, "size": size,
        "program": [f"{word:08x}" for word in p.encode()],
        "segments": [{"offset": offset, "hex": raw.hex()} for offset, raw in data],
        "readback": [{"offset": offset, "bytes": n} for offset, n in readback],
        **extra,
    }
