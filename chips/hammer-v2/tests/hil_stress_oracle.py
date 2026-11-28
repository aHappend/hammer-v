"""Board-only deterministic stimuli and semantic reference; no ISA execution."""

import hashlib
import random
import struct

MASK = (1 << 64) - 1
DDR = 0x40000000
DATA = 0x10000000
GUARDS = (0x123456789BADC0DE, 0xA50F2ED4CB976138)

CASE_IDS = (
    "rv64_lrsc_w_local", "rv64_amo_w_local", "rv64_clint_mret", "rv64_privilege_traps",
    "rv64_halted_imem_fence_i", "rv64_local_dirty_conflicts", "rv64_ddr_sort_512",
    "rv64_ddr_gemm_16", "rv64_ddr_pointer_chase_512", "rv64_signed_divrem",
    "rv64_unsigned_divrem", "rv64_predictor_thrash",
)

LRSC = (0x11223344F1234567, 0x80000002, 0x87654321, 0x5566778844AABBCC)
AMO = (
    (0x81234567, 0x7FFFFFFE), (0xFFFFFFFE, 0x80000004),
    (0x8765ABCD, 0x12345678), (0xFFC0FFEE, 0x7FFF00FF),
    (0x81000200, 0x0F700001), (0xF0000000, 0x12345678),
    (0xF0000000, 0x12345678), (0xF0000000, 0x12345678),
    (0xF0000000, 0x12345678),
)
SIGNED_PAIRS = (
    (-17, 5), (17, -5), (-17, -5), (-17, 0), (0, 0),
    (-(1 << 63), -1), (-(1 << 31), -1), ((1 << 63) - 1, 23),
    (0x1234567880000000, 0x200000003),
)
UNSIGNED_PAIRS = (
    (MASK, 2), (MASK, 0), (0, 0), (1 << 63, 7), (0xFF112233FFFFFFFF, 1),
    (0x1111111180000000, 0x400000001), (0xC000000080000018, 0x300000003),
    (0x11111111923456EF, 0xC0000000), (0x9000000000000000, MASK),
)
SHA_LENGTHS = (0, 55, 56, 64, 65, 257)


def words(values):
    return b"".join(struct.pack("<Q", n & MASK) for n in values)


def signed(n, width=64):
    n %= 1 << width
    return n - (1 << width) if n >= 1 << (width - 1) else n


def amo_rows():
    return [(old | (0xABC12340 + i) << 32, operand) for i, (old, operand) in enumerate(AMO)]


def slabs():
    rng = random.Random(0x48414D4D)
    return [rng.getrandbits(64) ^ (i << 17) for i in range(512)]


def sort_values():
    rng = random.Random(0x5074)
    boundaries = (-(1 << 63), (1 << 63)-1, -1, 0, 1, -309, 73)
    return [boundaries[i % len(boundaries)] if i % 5 == 0 else
            (signed(rng.getrandbits(64)) if i % 11 else rng.randrange(-128, 128))
            for i in range(512)]


def matrices():
    rng = random.Random(0x6E6D16)
    return [[signed(rng.getrandbits(64)) if i % 7 == 0 else rng.randrange(-251, 252)
             for i in range(256)] for _ in range(2)]


def node_address(index):
    return DDR + 0x1000 + (index // 128) * 0x3000 + (index % 128) * 16


def linked_nodes():
    rng = random.Random(0xC4A5E512)
    order = list(range(512))
    rng.shuffle(order)
    next_address = {i: node_address(j) for i, j in zip(order, order[1:])}
    payloads = [(rng.getrandbits(55) << 9) | i for i in range(512)]
    return order, [(next_address.get(i, 0), payloads[i]) for i in range(512)]


def message():
    return random.Random(0x256B17).randbytes(max(SHA_LENGTHS))


def divrem(a, b, width, is_signed):
    if is_signed:
        a, b = signed(a, width), signed(b, width)
    else:
        a, b = a % (1 << width), b % (1 << width)
    if b == 0:
        return -1, a
    if is_signed and (a < 0) != (b < 0):
        q = -(abs(a) // abs(b))
    else:
        q = abs(a) // abs(b)
    return q, a - q * b


def divide_results(is_signed):
    output = []
    for a, b in SIGNED_PAIRS if is_signed else UNSIGNED_PAIRS:
        for width in (64, 32):
            q, r = (signed(x, width) for x in divrem(a, b, width, is_signed))
            output.extend((q, r, (q + r) ^ a))
    return words(output)


def predictor_results():
    state = 0
    visits = []
    for turn in range(8):
        for site in range(1, 25):
            state += 3 * site if (turn ^ (site - 1)) & 1 else -site
            visits.append(state)
    return words([*visits, state]) + b"".join(
        hashlib.sha256(message()[:n]).digest() for n in SHA_LENGTHS)


def expected(case_id):
    if case_id == "rv64_lrsc_w_local":
        initial, replacement, interference, other = LRSC
        upper = initial & 0xFFFFFFFF00000000
        return words((signed(initial, 32), 0, upper | replacement, signed(replacement, 32),
                      1, upper | interference, other))
    if case_id == "rv64_amo_w_local":
        operations = (lambda a, b: b, int.__add__, int.__xor__, int.__and__, int.__or__,
                      lambda a, b: min(signed(a, 32), signed(b, 32)),
                      lambda a, b: max(signed(a, 32), signed(b, 32)), min, max)
        output = []
        for (pair, b), op in zip(amo_rows(), operations, strict=True):
            a = pair & 0xFFFFFFFF
            output.extend((signed(a, 32), (pair & 0xFFFFFFFF00000000) | (op(a, b) & 0xFFFFFFFF)))
        return words(output)
    if case_id == "rv64_clint_mret":
        # Timing/PCs are validated separately from this ordered cause/context record.
        return words(((1 << 63) | 7, 0, (1 << 63) | 3, 0, 2, 2048, 0, 2048 * 7))
    if case_id == "rv64_privilege_traps":
        # Rows: cause, faulting EPC, tval, destination; then continuity and row count.
        return words((9, 0x84, 0, 3, 8, 0xC4, 0, 1, 3, 0xCC, 0xCC, 3,
                      2, 0xD4, 0xFFFFFFFF, 3, 5, 0xDC, DATA + 0x10000, 3,
                      5 + 11 + 13 + 17 + 19 + 23 + 29, 5))
    if case_id == "rv64_halted_imem_fence_i":
        return words((37, 91, 37 + 91))
    if case_id == "rv64_local_dirty_conflicts":
        a, b = GUARDS
        return words((a, *slabs(), b, a, *slabs(), b))  # halted slabs, then guest reloads
    if case_id == "rv64_ddr_sort_512":
        return words((GUARDS[0], *sorted(sort_values()), GUARDS[1]))
    if case_id == "rv64_ddr_gemm_16":
        a, b = matrices()
        return words(sum(a[i*16+k] * b[k*16+j] for k in range(16))
                     for i in range(16) for j in range(16))
    if case_id == "rv64_ddr_pointer_chase_512":
        order, nodes = linked_nodes()
        return words([value for i in order for value in (node_address(i), nodes[i][1])] + [0])
    if case_id == "rv64_signed_divrem":
        return divide_results(True)
    if case_id == "rv64_unsigned_divrem":
        return divide_results(False)
    if case_id == "rv64_predictor_thrash":
        return predictor_results()
    raise ValueError(f"Unknown independent stress oracle: {case_id}")
