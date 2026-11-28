"""Run the frozen Hammer-V4 uint64 workload on the Runtime-leased V100."""

import argparse
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import time

import hammer_workload as hw


NVCC = Path("/usr/local/cuda-12.8/bin/nvcc")
UUID = "GPU-72785cc7-7de4-f849-e712-a03528e46823"


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--golden", required=True, type=Path)
    parser.add_argument("--report", required=True, type=Path)
    args = parser.parse_args()
    hw.require(os.environ.get("CUDA_VISIBLE_DEVICES") == UUID, "Runtime must select the admitted V100 UUID")
    hw.require(NVCC.is_file() and os.access(NVCC, os.X_OK), f"CUDA compiler unavailable: {NVCC}")
    hw.require(not args.report.exists(), "choose a fresh report path")
    cases = hw.vectors(args.golden)
    cap = min(3600.0, float(os.environ.get("VULCAN_PATROL_CHECK_TIMEOUT_S") or 3600))
    remaining = float(os.environ.get("VULCAN_EXECUTION_DEADLINE") or time.time() + cap) - time.time()
    deadline = time.monotonic() + min(cap, remaining)

    def run(argv):
        timeout = deadline - time.monotonic()
        hw.require(timeout > 0, "Runtime deadline exhausted")
        try:
            result = subprocess.run(argv, capture_output=True, text=True, timeout=timeout)
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError(f"GPU command timed out: {argv!r}; stderr: {exc.stderr!r}") from exc
        if result.returncode:
            raise RuntimeError(f"GPU command failed ({result.returncode}): {argv!r}\n"
                               f"{result.stderr}\n{result.stdout}")
        return result.stdout.strip()

    version = run([str(NVCC), "--version"])
    hw.require("release 12.8," in version, f"Unexpected compiler version: {version}")
    source = Path(__file__).with_suffix(".cu").resolve()
    metrics = []
    with tempfile.TemporaryDirectory(prefix="hammer-v4-gpu-", dir="/tmp") as scratch:
        binary = Path(scratch) / "matched_gpu"
        flags = ["-O3", "-std=c++17", "-arch=sm_70"]
        run([str(NVCC), *flags, str(source), "-o", str(binary)])
        device = None
        for name, row in sorted(cases.items()):
            a, b = hw.arrays(row["inputs"])
            inputs = Path(scratch) / f"{name}.bin"
            inputs.write_bytes(struct.pack("<128Q", *a, *b))
            expected = struct.pack("<Q", row["expected"]["sum64"])
            golden = inputs.with_suffix(".expected")
            golden.write_bytes(expected)
            sample = json.loads(run([str(binary), UUID, str(inputs), str(golden)]))
            identity = sample.pop("device")
            hw.require(identity["uuid"] == UUID and "V100" in identity["name"], "GPU identity mismatch")
            hw.require(device is None or identity == device, "GPU identity changed between cases")
            device = identity
            hw.require(sample["output_hex"] == expected.hex(), f"{name}: GPU output differs from frozen bytes")
            metrics.append({"id": name, "input_sha256": hw.digest(inputs), "input_bytes": 1024, **sample})
    report = {
        "schema": "hammer-v4-matched-gpu/v1",
        "status": "passed",
        "engineering_acceptance": False,
        "oracle_sha256": hw.digest(args.golden),
        "source_sha256": hw.digest(source),
        "tool": {"path": str(NVCC), "sha256": hw.digest(NVCC), "version": version, "flags": flags},
        "device": device,
        "operation_count": 64,
        "scope": "64 unsigned wrapping MACs per materialized case; batch throughput is not single-case latency",
        "cases": metrics,
    }
    args.report.parent.mkdir(parents=True, exist_ok=True)
    with args.report.open("x", encoding="utf-8") as output:
        json.dump(report, output, indent=2, allow_nan=False)
        output.write("\n")


if __name__ == "__main__":
    main()
