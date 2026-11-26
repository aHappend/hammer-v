"""Frozen workload interface and public RV64 program construction."""

import argparse
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import struct
import sys

sys.dont_write_bytecode = True
ROW = struct.Struct("<QQ")
MASK = (1 << 64) - 1
DDR = 0x40000000
DATA = 0x10000000
DONE = 93


@dataclass(frozen=True)
class Case:
    name: str
    kind: int
    size: int
    expected: bytes


def oracle_args(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--golden", required=True, type=Path)
    parser.add_argument("--oracle-input", required=True, type=Path)


def cases(golden: Path, seed: Path) -> list[Case]:
    data, stimulus = golden.read_bytes(), seed.read_bytes()
    mapping = [
        ("integer_control_8", 0, 8),
        ("integer_control_128", 0, 128),
        ("multiply_divide_128", 1, 128),
        ("ddr_stream_copy_32", 2, 32),
        ("pointer_gather_32", 3, 32),
        ("atomic_lock_8", 4, 8),
    ]
    if len(stimulus) != 1 or len(data) != (len(mapping) + 1) * ROW.size:
        raise ValueError(f"malformed frozen oracle: {golden} ({len(data)} B), "
                         f"{seed} ({len(stimulus)} B)")
    mapping.append(("multiply_divide_generated", 1, 64 + stimulus[0] % 64))
    return [Case(*entry, data[i:i+ROW.size])
            for i, entry in zip(range(0, len(data), ROW.size), mapping, strict=True)]


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_result(path: Path, result: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as out:
        json.dump(result, out, indent=2)
        out.write("\n")


class Program:
    def __init__(self):
        self.words = []
        self.labels = {}
        self.fixups = []

    def emit(self, word):
        self.words.append(word)

    def label(self, name):
        if name in self.labels:
            raise ValueError(f"duplicate label {name}")
        self.labels[name] = len(self.words)

    def i(self, rd, rs, imm=0, f=0, op=0x13):
        self.emit((imm & 0xFFF) << 20 | rs << 15 | f << 12 | rd << 7 | op)

    def r(self, rd, a, b, f=0, ext=0, op=0x33):
        self.emit(ext << 25 | b << 20 | a << 15 | f << 12 | rd << 7 | op)

    def ld(self, rd, base, off=0, f=3):
        self.i(rd, base, off, f, 3)

    def st(self, src, base, off=0, f=3):
        imm = off & 0xFFF
        self.emit((imm >> 5) << 25 | src << 20 | base << 15 | f << 12 |
                  (imm & 31) << 7 | 0x23)

    def lui(self, rd, value):
        self.emit(value & 0xFFFFF000 | rd << 7 | 0x37)

    def atom(self, f5, rd, base, src=0, width=3, aqrl=0):
        self.r(rd, base, src, width, f5 << 2 | aqrl, 0x2F)

    def csr(self, rd, addr, rs=0, f=2):
        self.i(rd, rs, addr, f, 0x73)

    def br(self, f, a, b, label):
        self.fixups.append((len(self.words), f, a, b, label))
        self.emit(0)

    def finish(self, result=5, other=6, *, timed=False):
        self.lui(28, DATA)
        self.st(result, 28, 0)
        self.st(other, 28, 8)
        if timed:
            self.st(30, 28, 16)
        self.i(31, 0, DONE)
        self.emit(0x0000006F)  # jal x0, 0; halt is always a host operation

    def encode(self):
        words = self.words.copy()
        for at, f, a, b, label in self.fixups:
            delta = (self.labels[label] - at) * 4
            if not -4096 <= delta < 4096:
                raise ValueError(f"branch out of range: {label}")
            d = delta & 0x1FFF
            words[at] = ((d >> 12) << 31 | ((d >> 5) & 63) << 25 |
                         b << 20 | a << 15 | f << 12 |
                         ((d >> 1) & 15) << 8 | ((d >> 11) & 1) << 7 | 0x63)
        return words


def workload(kind: int, n: int) -> list[int]:
    p = Program()
    p.i(1, 0, n)
    p.i(5, 0)
    p.i(6, 0)
    p.csr(29, 0xB00)
    if kind in (0, 1):
        p.i(5, 0, 1 if kind == 0 else 9)
        p.i(2, 0, 1)
        p.i(3, 0, 7)
        p.i(4, 0, 3)
        p.label("loop")
        if kind == 0:
            p.i(5, 5, 1, 1)
            p.r(5, 5, 2, 4)
        else:
            p.r(5, 5, 3, 0, 1)
            p.r(5, 5, 4, 5, 1)
            p.r(5, 5, 2)
        p.i(2, 2, 1)
        p.br(7, 1, 2, "loop")
    elif kind == 2:
        p.lui(2, DDR)
        p.i(3, 2, 512)
        p.i(7, 0, 7)
        p.i(4, 1)
        p.label("initialize")
        p.st(7, 2)
        p.i(7, 7, 13)
        p.i(2, 2, 8)
        p.i(4, 4, -1)
        p.br(1, 4, 0, "initialize")
        p.lui(2, DDR)
        p.i(4, 1)
        p.label("copy")
        p.ld(7, 2)
        p.st(7, 3)
        p.i(2, 2, 8)
        p.i(3, 3, 8)
        p.i(4, 4, -1)
        p.br(1, 4, 0, "copy")
        p.lui(3, DDR)
        p.i(3, 3, 512)
        p.label("sum")
        p.ld(7, 3)
        p.r(5, 5, 7)
        p.i(3, 3, 8)
        p.i(1, 1, -1)
        p.br(1, 1, 0, "sum")
    elif kind == 3:
        p.lui(2, DATA)
        p.i(2, 2, 128)
        p.i(3, 2)
        p.i(4, 0, 5)
        p.i(7, 1)
        p.label("initialize")
        p.br(6, 4, 1, "in_range")
        p.r(4, 4, 1, ext=0x20)
        p.label("in_range")
        p.st(4, 3)
        p.i(4, 4, 1)
        p.i(3, 3, 8)
        p.i(7, 7, -1)
        p.br(1, 7, 0, "initialize")
        p.i(1, 1, 1, 1)
        p.i(1, 1, 3)
        p.i(4, 0)
        p.label("walk")
        p.i(3, 4, 3, 1)
        p.r(3, 3, 2)
        p.ld(4, 3)
        p.r(5, 5, 4)
        p.i(1, 1, -1)
        p.br(1, 1, 0, "walk")
    elif kind == 4:
        p.lui(2, DATA)
        p.i(2, 2, 128)
        p.st(0, 2)
        p.label("loop")
        p.atom(2, 5, 2, aqrl=2)  # LR.D
        p.st(5, 2)              # a store to the reserved address invalidates it
        p.i(7, 5, 1)
        p.atom(3, 8, 2, 7, aqrl=1)
        p.i(8, 8, 1, 3)         # SLTIU + XORI: count any nonzero SC code
        p.i(8, 8, 1, 4)
        p.r(6, 6, 8)
        p.atom(2, 5, 2, aqrl=2)
        p.i(7, 5, 1)
        p.atom(3, 8, 2, 7, aqrl=1)
        p.br(1, 8, 0, "finish")
        p.i(1, 1, -1)
        p.br(1, 1, 0, "loop")
        p.label("finish")
        p.ld(5, 2)
    else:
        raise ValueError(f"unknown workload {kind}")
    p.csr(30, 0xB00)
    p.r(30, 30, 29, ext=0x20)
    p.finish(timed=True)
    return p.encode()


def hil_inputs(case: Case) -> dict:
    return {"workload_id": case.kind, "size": case.size,
            "program": [f"{word:08x}" for word in workload(case.kind, case.size)]}
