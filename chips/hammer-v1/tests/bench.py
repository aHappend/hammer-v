"""Matched 64-record CPU/CUDA workloads; GPU execution requires the admitted UUID."""

import argparse
import hashlib
import json
import math
import os
import platform
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

# Managed Python does not put the script directory on sys.path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from rv64im_reference import dataset_words, digest, read_workload, words_bytes
sys.path.pop(0)

SOURCE = Path("tests/matched_cpu.cpp")
NVCC = Path("/usr/local/cuda-12.8/bin/nvcc")
WARMUP = 5
REPETITIONS = 31


def command(argv, timeout):
    p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout, check=False)
    if p.returncode:
        raise ValueError(f"{argv[0]} exited {p.returncode}:\n{p.stderr}\n{p.stdout}")
    return p.stdout, p.stderr


def cpu_identity():
    fields = Path("/proc/cpuinfo").read_text().split("\n\n")[0].splitlines()
    model = next(line.partition(":")[2].strip() for line in fields if line.startswith("model name"))
    return {"machine": platform.machine(), "model": model, "allowed_cpus": sorted(os.sched_getaffinity(0)),
            "threads": 1, "kernel": platform.release()}


def compile_engine(engine, output):
    if engine == "gpu":
        compiler = NVCC
        flags = ["-O3", "-x", "cu", "-arch=sm_70", "-std=c++17"]
    else:
        cc = shutil.which("g++")
        if not cc:
            raise ValueError("g++ is not installed")
        compiler = Path(cc).resolve(strict=True)
        flags = ["-O3", "-march=native", "-std=c++17", "-Wall", "-Wextra", "-Werror"]
    version, _ = command([str(compiler), "--version"], 10)
    argv = [str(compiler), *flags, str(SOURCE), "-o", str(output)]
    _, stderr = command(argv, 180)
    return {"path": str(compiler), "sha256": digest(compiler), "version": version,
            "argv": argv, "stderr": stderr}


def measure(executable, name, binding, pairs, selected, warmup=WARMUP, repetitions=REPETITIONS):
    stage = executable.parent
    data = words_bytes(word for row in pairs for word in row)
    expected = words_bytes(dataset_words(pairs))
    payload, oracle = stage / f"{name}.input", stage / f"{name}.oracle"
    payload.write_bytes(data)
    oracle.write_bytes(expected)
    argv = [str(executable), str(payload), str(oracle), str(warmup), str(repetitions), selected or "cpu"]
    out, err = command(argv, 80)
    timing = {"WARMUP": [], "MEASURE": []}
    output = None
    device = None
    for line in out.splitlines():
        kind, *fields = line.split("\t")
        if kind == "DEVICE" and len(fields) == 5 and device is None and selected and fields[0] == selected:
            device = dict(zip(("gpu_uuid", "name", "compute_capability", "runtime", "driver"), fields))
        elif kind == "OUTPUT" and len(fields) == 1 and output is None:
            output = bytes.fromhex(fields[0])
        elif kind in timing and len(fields) == 3 and int(fields[0]) == len(timing[kind]):
            inside, outside = map(float, fields[1:])
            if not all(math.isfinite(x) and x > 0 for x in (inside, outside)):
                raise ValueError(f"{name}: invalid latency sample")
            timing[kind].append({"resident": inside, "end_to_end": outside})
        else:
            raise ValueError(f"{name}: invalid benchmark record {line!r}")
    if (output != expected or device is None and selected or len(timing["WARMUP"]) != warmup
            or len(timing["MEASURE"]) != repetitions):
        raise ValueError(f"{name}: output bytes, device identity or timing samples differ")
    summaries = {}
    for boundary in ("resident", "end_to_end"):
        samples = sorted(row[boundary] for row in timing["MEASURE"])
        summaries[boundary] = {"median_s": statistics.median(samples),
                               "p95_s": samples[math.ceil(0.95 * len(samples)) - 1]}
    return {
        "id": name, "input_binding": binding, "input_sha256": digest(payload),
        "expected_sha256": digest(oracle), "output_sha256": hashlib.sha256(output).hexdigest(),
        "records": len(pairs), "result_words_compared": len(expected) // 8,
        "arithmetic_operations": len(pairs) * 4, "input_bytes": len(data), "output_bytes": len(expected),
        "device": device, "unit": "s", "statistics": summaries,
        "warmup": timing["WARMUP"], "measurement": timing["MEASURE"], "argv": argv,
        "raw_stdout": out, "raw_stderr": err,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--engine", choices=("cpu", "gpu"), required=True)
    parser.add_argument("--gpu-uuid")
    parser.add_argument("--workload", type=Path, required=True)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    if args.engine == "gpu":
        if (not args.gpu_uuid
                or not re.fullmatch(r"GPU-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}", args.gpu_uuid)
                or os.environ.get("CUDA_VISIBLE_DEVICES") != args.gpu_uuid):
            parser.error("GPU execution requires the runtime-pinned CUDA_VISIBLE_DEVICES UUID")
    elif args.gpu_uuid:
        parser.error("--gpu-uuid is only used for GPU")
    gpu = args.engine == "gpu"
    doc = {
        "schema": "hammer-matched-baseline/v1", "backend": args.engine, "passed": False,
        "precision": "u64 raw bits; two's complement signed DIV and REM", "batch_size": 64,
        "workload": str(args.workload), "workload_sha256": digest(args.workload),
        "source_sha256": {str(p): digest(p) for p in (SOURCE, Path(__file__), Path("tests/rv64im_reference.py"))},
        "warmup_iterations": WARMUP, "repetitions": REPETITIONS,
        "bounds": {
            "resident": ("CUDA event kernel interval, excluding transfers" if gpu else
                         "steady-clock compute only on resident host arrays"),
            "end_to_end": ("preallocated host bytes through H2D, kernel, D2H and host synchronization" if gpu else
                           "preallocated host bytes through operand decoding, compute and result encoding"),
        },
        "excluded": "process start, parsing input JSON, allocations, output comparison and file IO",
        "cpu": cpu_identity(), "datasets": [],
    }
    try:
        with tempfile.TemporaryDirectory(prefix="hammer-bench-", dir="/tmp") as directory:
            exe = Path(directory) / "baseline"
            doc["compiler"] = compile_engine(args.engine, exe)
            doc["executable_sha256"] = digest(exe)
            for name, binding, pairs in read_workload(args.workload):
                doc["datasets"].append(measure(exe, name, binding, pairs, args.gpu_uuid))
        doc["passed"] = True
    except (OSError, KeyError, ValueError, subprocess.TimeoutExpired) as error:
        doc["error"] = str(error)
        print(f"Hammer benchmark: {error}", file=sys.stderr)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    with args.report.open("x", encoding="utf-8") as file:
        json.dump(doc, file, indent=2, allow_nan=False)
        file.write("\n")
    return 0 if doc["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
