"""Native single-thread CPU workloads, compared before publishing timing."""

import sys
sys.dont_write_bytecode = True

import argparse
import hashlib
import os
from pathlib import Path
import platform
import subprocess
import tempfile
import time

from hammer_workloads import ROW, cases, digest, oracle_args, write_result

COMPILER = "g++"
FLAGS = ["-std=c++17", "-O3", "-Wall", "-Wextra", "-Werror"]
REPS = 9


def measure(matrix, scratch):
    source = Path(__file__).with_name("matched_cpu.cpp")
    binary = scratch / "matched_cpu"
    setup = time.perf_counter_ns()
    subprocess.run([COMPILER, *FLAGS, str(source), "-o", str(binary)], check=True)
    setup = time.perf_counter_ns() - setup
    requests = "".join(f"{case.kind} {case.size} {REPS}\n" for case in matrix)
    start = time.perf_counter_ns()
    run = subprocess.run([str(binary)], input=requests, text=True, capture_output=True)
    wall = time.perf_counter_ns() - start
    if run.returncode:
        raise RuntimeError(f"native CPU workload exited {run.returncode}: {run.stderr}")
    lines = iter(run.stdout.splitlines())
    records = []
    for case in matrix:
        samples = []
        for i in range(REPS + 1):
            kind, n, sample, low, high, ns = map(int, next(lines, "").split())
            output = ROW.pack(low, high)
            if (kind, n, sample) != (case.kind, case.size, i) or output != case.expected or ns <= 0:
                raise ValueError(f"{case.name} sample {i}: got {output.hex()}, "
                                 f"expected {case.expected.hex()}, elapsed {ns} ns")
            samples.append(ns)
        records.append({"id": case.name, "workload_id": case.kind, "size": case.size,
                        "output_hex": output.hex(), "output_sha256": hashlib.sha256(output).hexdigest(),
                        "comparisons": REPS + 1, "warmup_ns": samples[0], "compute_ns": samples[1:]})
    if next(lines, None) is not None:
        raise ValueError("unexpected extra CPU output")
    model = next((line.split(":", 1)[1].strip()
                  for line in Path("/proc/cpuinfo").read_text().splitlines()
                  if line.startswith("model name")), platform.processor())
    return {"schema": "hammer-matched-cpu/v1", "passed": True, "cases": records,
            "repetitions": REPS, "warmup_repetitions": 1, "threads": 1,
            "timing_scope": "single native workload call; includes per-call initialization",
            "setup_compile_ns": setup, "end_to_end_process_ns": wall,
            "host_transfer": "not applicable; input and output reside on CPU",
            "cpu": {"model": model, "platform": platform.platform(),
                    "allowed_cpu_ids": sorted(os.sched_getaffinity(0))},
            "compiler": subprocess.check_output([COMPILER, "--version"], text=True).splitlines()[0],
            "compiler_flags": FLAGS, "source_sha256": digest(source),
            "binary_sha256": digest(binary)}


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    oracle_args(parser)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="hammer-cpu-") as work:
        record = measure(cases(args.golden, args.oracle_input), Path(work))
    record.update(golden_sha256=digest(args.golden), stimulus_sha256=digest(args.oracle_input))
    write_result(Path("evidence/matched_cpu.json"), record)
    print(f"Matched CPU: {len(record['cases'])} cases x {REPS} measured repetitions; all words match")


if __name__ == "__main__":
    main()
