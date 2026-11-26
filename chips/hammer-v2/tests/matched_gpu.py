"""Native V100 workloads compared against the frozen Hammer-V2 oracle."""

import sys
sys.dont_write_bytecode = True

import argparse
import hashlib
from importlib.util import module_from_spec, spec_from_file_location
import math
import os
from pathlib import Path
import subprocess
import tempfile
import time

# Runtime may enable PYTHONSAFEPATH; load only the declared sibling input.
spec = spec_from_file_location("hammer_workloads", Path(__file__).with_name("hammer_workloads.py"))
if spec is None or spec.loader is None:
    raise ImportError("cannot load the declared hammer_workloads.py input")
workloads = module_from_spec(spec)
sys.modules[spec.name] = workloads
spec.loader.exec_module(workloads)

NVCC = "/usr/local/cuda-12.8/bin/nvcc"
HOST_COMPILER = "g++"
FLAGS = ["-std=c++17", "-O3", "-arch=sm_70", "-ccbin", HOST_COMPILER,
         "-Xcompiler=-Wall,-Wextra,-Werror"]
GPU_UUID = "GPU-72785cc7-7de4-f849-e712-a03528e46823"
REPS = 9


def read_sample(lines, case, index, rep):
    fields = next(lines, "").split()
    label = f"{case.name} sample {rep}"
    if len(fields) != 12 or fields[0] != "sample":
        raise ValueError(f"{label}: missing or malformed CUDA sample: {fields!r}")
    case_index, kind, size, repetition, low, high = map(int, fields[1:7])
    if (case_index, kind, size, repetition) != (index, case.kind, case.size, rep):
        raise ValueError(f"{label}: unexpected CUDA sample identity {fields[1:5]}")
    if not (0 <= low <= workloads.MASK and 0 <= high <= workloads.MASK):
        raise ValueError(f"{label}: output is not two unsigned 64-bit words")
    output = workloads.ROW.pack(low, high)
    if output != case.expected:
        raise ValueError(f"{label}: got {output.hex()}, expected {case.expected.hex()}")
    device_ms = float(fields[7])
    launch, sync, transfer, wall = map(int, fields[8:])
    if (not math.isfinite(device_ms) or device_ms <= 0 or min(launch, sync, transfer) < 0
            or wall <= 0 or wall != launch + sync + transfer):
        raise ValueError(f"{label}: invalid CUDA timing {fields[7:]}")
    return {"repetition": rep, "output_hex": output.hex(),
            "output_sha256": hashlib.sha256(output).hexdigest(),
            "compute_device_ms": device_ms, "launch_host_ns": launch,
            "synchronize_host_ns": sync, "transfer_d2h_host_ns": transfer,
            "end_to_end_host_ns": wall}


def read_results(stdout, matrix, visible):
    lines = iter(stdout.splitlines())
    header = next(lines, "").split(maxsplit=7)
    if len(header) != 8 or header[0] != "gpu":
        raise ValueError(f"missing or malformed CUDA device metadata: {header!r}")
    _, uuid, major, minor, runtime, driver, setup, model = header
    if uuid != GPU_UUID:
        raise ValueError(f"CUDA reported {uuid}, expected leased GPU {GPU_UUID}")
    if (major, minor) != ("7", "0") or min(int(runtime), int(driver), int(setup)) <= 0:
        raise ValueError(f"invalid CUDA device metadata: {header!r}")

    warmups = [read_sample(lines, case, index, 0) for index, case in enumerate(matrix)]
    records = []
    for index, (case, warmup) in enumerate(zip(matrix, warmups, strict=True)):
        samples = [read_sample(lines, case, index, rep) for rep in range(1, REPS + 1)]
        records.append({"id": case.name, "workload_id": case.kind, "size": case.size,
                        "expected_hex": case.expected.hex(), "output_hex": warmup["output_hex"],
                        "output_sha256": warmup["output_sha256"], "comparisons": 1 + len(samples),
                        "warmup": warmup, "samples": samples})
    if next(lines, None) is not None:
        raise ValueError("unexpected extra CUDA output")

    return {"gpu": {"uuid": uuid, "model": model, "compute_capability": f"{major}.{minor}",
                    "device_ordinal": 0, "cuda_visible_devices": visible},
            "cuda_runtime_version": int(runtime), "cuda_driver_api_version": int(driver),
            "setup_cuda_ns": int(setup), "cases": records}


def measure(matrix, scratch, visible):
    source = Path(__file__).with_suffix(".cu")
    binary = scratch / "matched_gpu"
    setup = time.perf_counter_ns()
    subprocess.run([NVCC, *FLAGS, str(source), "-o", str(binary)], check=True)
    compile_ns = time.perf_counter_ns() - setup
    requests = []
    for case in matrix:
        low, high = workloads.ROW.unpack(case.expected)
        requests.append(f"{case.kind} {case.size} {low} {high}\n")
    start = time.perf_counter_ns()
    run = subprocess.run([str(binary), GPU_UUID], input="".join(requests),
                         text=True, capture_output=True)
    process_ns = time.perf_counter_ns() - start
    if run.returncode:
        raise RuntimeError(f"native GPU workload exited {run.returncode}: {run.stderr.strip()}")
    record = read_results(run.stdout, matrix, visible)
    driver_release = Path("/sys/module/nvidia/version")
    if driver_release.is_file():
        record["nvidia_kernel_driver_version"] = driver_release.read_text().strip()
    return record | {
        "schema": "hammer-matched-gpu/v1", "passed": True, "case_count": len(matrix),
        "repetitions": REPS, "warmup_repetitions": 1, "blocks": 1, "threads_per_block": 1,
        "comparison_format": "bytes", "setup_compile_ns": compile_ns,
        "end_to_end_process_ns": process_ns, "compiler_path": NVCC,
        "compiler": subprocess.check_output([NVCC, "--version"], text=True).strip(),
        "host_compiler": subprocess.check_output([HOST_COMPILER, "--version"],
                                                text=True).splitlines()[0],
        "compiler_flags": FLAGS, "source_sha256": workloads.digest(source),
        "binary_sha256": workloads.digest(binary),
        "timing_scope": {
            "compute_device_ms": "CUDA events around one serial kernel, including workload initialization",
            "launch_host_ns": "CPU time submitting both events and kernel, including scalar arguments",
            "synchronize_host_ns": "CPU wait for end event; overlaps device time, not additive to it",
            "transfer_d2h_host_ns": "CPU wall time of blocking 16-byte result copy after synchronization",
            "transfer_h2d": "no input buffer transfer; workload parameters are kernel arguments",
            "end_to_end_host_ns": "per invocation, submission through result copy, before validation",
            "setup_cuda_ns": "device identification, selection, context, buffers and events",
            "end_to_end_process_ns": "native process wall time including setup, validation and output",
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    workloads.oracle_args(parser)
    args = parser.parse_args()
    try:
        input_paths = (args.golden, args.oracle_input)
        golden_hash, stimulus_hash = map(workloads.digest, input_paths)
        matrix = workloads.cases(*input_paths)
        if len(matrix) != 7:
            raise ValueError(f"expected seven frozen workloads, found {len(matrix)}")
        visible = os.environ.get("CUDA_VISIBLE_DEVICES", "")
        if not visible.strip() or "," in visible:
            raise ValueError("expected Runtime's single-device CUDA_VISIBLE_DEVICES lease")
        with tempfile.TemporaryDirectory(prefix="hammer-gpu-", dir="/tmp") as work:
            record = measure(matrix, Path(work), visible)
        if (golden_hash, stimulus_hash) != tuple(map(workloads.digest, input_paths)):
            raise ValueError("frozen oracle inputs changed during the benchmark")
        record.update(golden_sha256=golden_hash, stimulus_sha256=stimulus_hash)
        workloads.write_result(Path("evidence/matched_gpu.json"), record)
    except (OSError, RuntimeError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Matched GPU: {error}\n")
    print(f"Matched GPU: {len(matrix)} cases x {REPS} measured repetitions; all words match")


if __name__ == "__main__":
    main()
