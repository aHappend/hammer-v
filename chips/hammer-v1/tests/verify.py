"""Vulcan's admitted Hammer behavioral, SoftShell and mutation checks."""

import argparse
import json
import random
import re
import resource
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

# Managed Python does not put the script directory on sys.path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from rv64im_reference import (
    BREAK, DMEM, MASK, PROGRAM, RESULTS, Machine, branch, dataset_memory, dataset_words, digest,
    i, jal, ld, load_json, lui, r, read_workload, s,
)
sys.path.pop(0)

ROOT = Path(__file__).resolve().parents[1]
SHELL = ["fpga/longspeak/Types/ShellTypes.sv", "fpga/longspeak/longspeak_dma_cdc.sv",
         "fpga/longspeak/SoftShell.sv"]
SEEDS = (17, 89, 2027)
GOLD_IDS = {"positive_inexact", "negative_dividend", "negative_divisor", "zero_divisor", "signed_overflow"}


def report(path, doc):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("x", encoding="utf-8") as file:
        json.dump(doc, file, indent=2, sort_keys=True)
        file.write("\n")


def randomized(seed):
    rng = random.Random(seed)
    initial = {offset: rng.getrandbits(64) for offset in range(0, 128, 8)}
    program = [lui(1, DMEM >> 12), i(31, 0, 116)]
    for rd in range(2, 16):
        program.append(ld(rd, 1, (rd - 2) * 8))
    loop = len(program)
    regs = range(2, 16)
    for k in range(96):
        dest, a, b = rng.choices(regs, k=3)
        if k % 16 == 0:
            program.append(r(dest, a, b, rng.randrange(8), 1))
        elif k % 13 == 0:
            program.append(ld(dest, 1, rng.randrange(16) * 8, rng.randrange(7)))
        elif k % 11 == 0:
            program.append(s(1, a, rng.randrange(16) * 8, rng.randrange(4)))
        elif k % 7 == 0:
            program.append(i(dest, a, rng.randrange(-2048, 2048), rng.choice([0, 2, 3, 4, 6, 7])))
        else:
            f = rng.randrange(8)
            program.append(r(dest, a, b, f, rng.choice([0, 32]) if f in (0, 5) else 0))
    program.extend([i(31, 31, -1), branch(31, 0, 4 * (loop - len(program) - 1), 1), BREAK])
    return program, initial


def core_cases(full, short):
    dmem_bytes = 65536 if full else 512
    pattern = 0xfedcba9887654381
    directed = [
        (1, [lui(1, DMEM >> 12), i(0, 0, 7), ld(2, 1, 0), i(3, 2, 19), BREAK],
         {0: pattern}, (4, 1, 0, 0)),
        (2, [i(2, 0, -17), i(3, 0, 5), r(4, 2, 3, 4, 1), BREAK], {}, (4, 0, 66, 0)),
        (3, [i(1, 0, 1), branch(1, 0, 8, 1), s(0, 1, 0), i(2, 0, 7),
             jal(3, 8), 0xffffffff, i(4, 0, 37), i(5, 4, 0, 0, 0x67),
             s(0, 1, 0), i(6, 0, 9), BREAK], {}, (4, 0, 0, 1)),
    ]
    # JALR aligns bit zero and jumps over the poisoned store to byte 36.
    if short:
        return directed
    initial = {0: pattern, 8: 0xffffffffffffffff, 16: 0x8000000000000000,
               24: 0x0000000080000000, 32: 0x1234567880000000, 40: 0}
    isa = [lui(1, DMEM >> 12), ld(2, 1, 0), ld(3, 1, 8), ld(4, 1, 16), ld(5, 1, 24),
           ld(6, 1, 32), ld(7, 1, 40), lui(12, 0x80000), lui(13, 0xfffff, 0x17)]
    for f in range(7):
        isa.append(ld(14 + f, 1, (7 // (1 << (f % 4))) * (1 << (f % 4)), f))
    for f in range(4):
        isa.extend([s(1, 2, 40 + (8 - (1 << f)), f), ld(30, 1, 40)])
    for f in range(8):
        isa.append(r(14 + f, 2, 3, f))
        for a, b in ((2, 3), (3, 2), (4, 3), (4, 7)):
            isa.append(r(14 + f, a, b, f, 1))
        if f in (0, 4, 5, 6, 7):
            isa.extend(r(14 + f, a, b, f, 1, True) for a, b in ((5, 3), (3, 6), (5, 7)))
    isa.extend([r(21, 5, 3, word=True), r(22, 5, 3, 0, 32, True),
                i(23, 3, 31, 1, 0x1b), i(24, 5, 0x401, 5, 0x1b), i(25, 5, 1, 5, 0x1b),
                i(26, 4, 63, 5), i(27, 4, 0x43f, 5), i(28, 4, -1, 0, 0x1b),
                0x0000000f, BREAK])
    directed.append((4, isa, initial, (-1, -1, -1, -1)))
    faults = [
        [0x73], [0xffffffff], [jal(5, 2)],
        [lui(1, DMEM >> 12), ld(2, 1, 1)], [lui(1, DMEM >> 12), s(1, 0, 2)],
        [lui(1, (DMEM + dmem_bytes) >> 12), ld(2, 1, dmem_bytes % 4096)],
        [lui(1, DMEM >> 12), i(2, 0, 1), i(2, 2, 32, 1), r(1, 1, 2), s(1, 2, 0)],
        [lui(1, DMEM >> 12), i(2, 0, 1), i(2, 2, 32, 1), r(1, 1, 2), ld(2, 1, 0)],
        [lui(1, (16384 if full else 128) * 4 >> 12),
         i(2, 1, (16384 if full else 128) * 4 % 4096, 0, 0x67)],
        [i(1, 0, 1), i(1, 1, 32, 1), i(2, 1, 0, 0, 0x67)],
    ]
    for n, fault in enumerate(faults, 10):
        directed.append((n, [lui(29, DMEM >> 12), s(29, 0, 8), *fault, s(29, 29, 8), BREAK],
                         {0: pattern, 8: pattern}, (-1, -1, -1, -1)))
    if not full:
        # A divide in the penultimate slot holds ID while the speculative read crosses IMEM.
        divide_slot = 126
        setup = [i(2, 0, -17), i(3, 0, 5), jal(0, 4 * (divide_slot - 2)), BREAK]
        to_edge = setup + [0xffffffff] * (divide_slot - len(setup)) + [r(4, 2, 3, 4, 1)]
        directed.extend([
            (20, [*to_edge, i(5, 4, 19)], {}, (4, 0, 66, -1)),
            (21, [*to_edge, i(5, 0, 12, 0, 0x67)], {}, (4, 0, 66, 1)),
        ])
    if full:
        for seed in SEEDS:
            program, memory = randomized(seed)
            directed.append((seed + 100, program, memory, (-1, -1, -1, -1)))
    return directed


def behavior_vectors(path, full, short):
    cases = core_cases(full, short)
    counts = {}
    with path.open("w", encoding="ascii") as file:
        def line(*fields):
            print(*fields, file=file)
        line(len(cases))
        for case, program, initial, timing in cases:
            machine = Machine(program, initial, 16384 if full else 128, 8192 if full else 64)
            retired, trap = machine.run(20000)
            counts[case] = len(retired)
            if case in (seed + 100 for seed in SEEDS) and len(retired) < 10000:
                raise ValueError(f"Insufficient seed retirements: {case}")
            line(case, len(program), len(initial), len(retired), len(initial),
                 f"{trap.pc:x}", f"{trap.cause:x}", *timing)
            for insn in program:
                line(f"{insn:08x}")
            for off, word in initial.items():
                line(f"{off:x}", f"{word:016x}")
            for row in retired:
                line(*(f"{value:x}" if k not in (3, 4, 6, 7) else value for k, value in enumerate(row)))
            for word in machine.reg:
                line(f"{word:016x}")
            for off in initial:
                line(f"{off:x}", f"{sum(machine.mem[DMEM+off+n] << (8*n) for n in range(8)):016x}")
    return counts


def integration_vectors(path, golden, short):
    doc = load_json(golden)
    if doc["schema"] != "vulcan-black-box-vectors/v1" or set(doc["cases"]) != GOLD_IDS:
        raise ValueError("Frozen oracle must contain all five admitted cases")
    vectors = []
    for name, case in sorted(doc["cases"].items()):
        operands, expected = case["inputs"], case["expected"]
        if set(operands) != {"a", "b"} or set(expected) != set(RESULTS):
            raise ValueError(f"{name}: malformed oracle case")
        words = [operands["a"], operands["b"], *[expected[key] for key in RESULTS]]
        if any(type(word) is not int or not 0 <= word <= MASK for word in words):
            raise ValueError(f"{name}: expected unsigned raw 64-bit patterns")
        vectors.append((name, [tuple(words[:2])], words[2:]))
    matched = list(read_workload(ROOT / "tests/hammer_workload.json"))
    if not short:
        vectors.extend((name, pairs, dataset_words(pairs)) for name, _, pairs in matched)
    with path.open("w", encoding="ascii") as file:
        print(len(PROGRAM), len(vectors), file=file)
        for insn in PROGRAM:
            print(f"{insn:08x}", file=file)
        for name, pairs, expected in vectors:
            model = Machine(PROGRAM, dataset_memory(pairs), 16384, 8192)
            retired, trap = model.run(2000)
            if trap.cause != 3 or len(model.traffic) != 8 * len(pairs):
                raise ValueError(f"{name}: reference program failed its workload contract")
            print(name, len(pairs), len(retired), f"{trap.pc:x}", len(model.traffic), file=file)
            for a, b in pairs:
                print(f"{a:016x} {b:016x}", file=file)
            for word in expected:
                print(f"{word:016x}", file=file)
            for wr, addr, mask, data in model.traffic:
                print(wr, f"{addr:x} {mask:016x} {data:0128x}", file=file)
    return {name: len(pairs) for name, pairs, _ in vectors}


MUTATIONS = {
    "arithmetic": ("behavior", "rtl/hammer_v1_alu.sv", "0: full_result = a + b;",
                   "0: full_result = a - b;", {"retire_register"}),
    "interlock": ("behavior", "rtl/hammer_v1_hazard.sv", "assign interlock = ex_load",
                  "assign interlock = 1'b0 && ex_load", {"retire_register", "cycle_contract"}),
    "redirect": ("behavior", "rtl/hammer_v1_core.sv", "wire redirect = ex_advance",
                 "wire redirect = 1'b0 && ex_advance", {"retire_flow", "precise_trap"}),
    "ddr_lane": ("softshell", "rtl/vulcan_role.sv", "{core_ddr_address[5:3], 6'b000000}",
                  "{3'b000, 6'b000000}", {"ddr_payload"}),
    "dma_half": ("softshell", "rtl/hammer_dma_block.sv", "upper ? tx_payload[255:128] : tx_payload[127:0]",
                  "upper ? tx_payload[127:0] : tx_payload[255:128]", {"dma_tx_payload"}),
}


def simulate(suite, golden, runs, mutation=None, probe=False):
    manifest_path = ROOT / "rtl/longspeak_sources.json"
    manifest = load_json(manifest_path)
    rtl = [name for name in manifest["sources"] if name.endswith(".sv")]
    if (manifest["schema"] != "vulcan-longspeak-sources/v1" or len(set(rtl)) != len(rtl)
            or set(rtl) != {p.relative_to(ROOT).as_posix() for p in (ROOT / "rtl").glob("*.sv")}):
        raise ValueError("Role manifest does not declare the exact flat SV closure")
    is_shell = suite == "softshell"
    top = "hammer_softshell_tb" if is_shell else "hammer_core_tb"
    sources = (SHELL if is_shell else []) + rtl + [f"tests/{top}.sv"]
    with tempfile.TemporaryDirectory(prefix="hammer-sim-", dir="/tmp") as tmp:
        stage = Path(tmp)
        for name in sources:
            out = stage / name
            out.parent.mkdir(exist_ok=True, parents=True)
            shutil.copyfile(ROOT / name, out)
        if mutation:
            _, name, old, new, _ = MUTATIONS[mutation]
            out = stage / name
            text = out.read_text()
            if text.count(old) != 1:
                raise ValueError(f"Mutation {mutation}: expected exactly one matching source anchor")
            out.write_text(text.replace(old, new))
        extra, expected = [], {}
        if is_shell:
            extra = ["--vendor-lib", "altera_mf.v", "--define", "USE_ECC_DDR"]
            names = ["workload"]
            expected = integration_vectors(stage / "workload.txt", golden, mutation is not None or probe)
        else:
            names = ["default", "small"]
            for name in names:
                expected[name] = behavior_vectors(stage / f"{name}.txt", name == "default",
                                                  mutation is not None or probe)
        cmd = [sys.executable, "-m", "vulcan_agent.vulcan_kit.simulation", "--project", tmp,
               "--target", "bedrock-longspeak-arria10", "--top", top, "--jobs", "4",
               "--timeout-s", "270" if mutation else ("1650" if is_shell else "1920"), *extra]
        for name in sources + [f"{name}.txt" for name in names]:
            cmd.extend(["--input", name])
        for name in names:
            cmd.extend(["--plusarg", f"+{name}={name}.txt"])
        if mutation == "dma_half":
            cmd.extend(["--plusarg", "+dma_first"])
        result = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, check=False)
        record = {"argv": cmd, "exit_code": result.returncode, "runner_stdout": result.stdout,
                  "runner_stderr": result.stderr, "expected": expected,
                  "source_manifest_sha256": digest(manifest_path)}
        runs[mutation or suite] = record
        try:
            receipt = json.loads(result.stdout)
        except json.JSONDecodeError as error:
            raise ValueError(f"{mutation or suite}: no simulator receipt (exit {result.returncode}): "
                             f"{result.stderr.strip()}") from error
        if receipt["schema"] != "vulcan-rtl-simulation/v1" or not receipt["inputs_current"]:
            raise ValueError(f"{mutation or suite}: invalid or stale simulator receipt")
        for phase in receipt["phases"].values():
            for key in ("stdout", "stderr"):
                phase[key + "_sha256"] = digest(phase[key])
                phase[key + "_text"] = Path(phase[key]).read_text(errors="replace")
        record["receipt"] = receipt
        build = receipt["phases"]["build"]["result"]
        if build["status"] != "passed" or not build["process_scope_settled"]:
            raise ValueError(f"{mutation or suite}: Verilator build did not settle successfully")
        run = receipt["phases"]["run"]
        out = run["stdout_text"]
        state = run["result"]
        if mutation:
            witness = re.search(r"^HAMMER_MISMATCH (\w+) .+", out, re.MULTILINE)
            if (result.returncode != 1 or receipt["status"] != "failed" or state["status"] != "failed"
                    or not state["process_scope_settled"] or not witness
                    or witness.group(1) not in MUTATIONS[mutation][-1] or "HAMMER_PASS" in out):
                raise ValueError(f"{mutation}: no settled executed comparison failure for this defect")
            record["detected_by"] = witness.group(0)
        else:
            if (result.returncode != 0 or receipt["status"] != "passed" or state["status"] != "passed"
                    or not state["process_scope_settled"] or f"HAMMER_PASS {suite}" not in out.splitlines()):
                witness = next((line for line in out.splitlines() if line.startswith("HAMMER_MISMATCH")), "")
                raise ValueError(f"{suite}: simulation did not pass: {witness}")
            if is_shell:
                rows = re.findall(r"^HAMMER_VECTOR (\w+) (\d+) (\d+) (\d+) (\d+)$", out, re.MULTILINE)
                if (len(rows) != len(expected) or {n: int(c) for n, c, *_ in rows} != expected
                        or any(int(cy) <= 0 or int(rd) != 4*int(c) or int(wr) != 4*int(c)
                               for _, c, cy, rd, wr in rows)):
                    raise ValueError("Missing or incomplete in-simulation workload coverage")
                record["vectors"] = rows
            else:
                rows = re.findall(r"^HAMMER_CORE (\w+) (\d+) (\d+) (\S+) (\d+) (\d+) (\d+)$", out, re.MULTILINE)
                observed = {(name, int(case)): int(count) for name, case, count, *_ in rows}
                if len(rows) != len(observed) or observed != {(name, case): count for name, counts
                                                             in expected.items() for case, count in counts.items()}:
                    raise ValueError("Missing independent retirement coverage")
                record["core_cases"] = rows


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--suite", choices=["behavior", "softshell", "negative"], required=True)
    parser.add_argument("--golden", type=Path)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    if (args.golden is None) != (args.suite == "behavior"):
        parser.error("--golden is required for softshell/negative and not used for behavior")
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    doc = {"schema": "hammer-verification/v1", "suite": args.suite, "passed": False, "simulations": {}}
    try:
        if args.golden:
            doc["golden_sha256"] = digest(args.golden)
        if args.suite == "negative":
            for name, (suite, *_rest) in MUTATIONS.items():
                simulate(suite, args.golden, doc["simulations"], name)
        else:
            simulate(args.suite, args.golden, doc["simulations"])
        doc["passed"] = True
    except (OSError, KeyError, ValueError, TypeError) as error:
        doc["error"] = str(error)
        print(f"Hammer verification: {error}", file=sys.stderr)
    report(args.report, doc)
    return 0 if doc["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
