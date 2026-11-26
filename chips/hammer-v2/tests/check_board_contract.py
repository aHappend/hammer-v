"""Verify the offline NETSYS17 input and frozen-row projections without PCIe."""

import sys
sys.dont_write_bytecode = True

import argparse
import json
from pathlib import Path

from hammer_workloads import cases, digest, hil_inputs, oracle_args, write_result

REFERENCE = Path("platform-inputs/netsys17/host-board-reference.json")
CONFIG = Path("tests/platform_config.json")
BOARD = Path("fpga/board_hil.json")
MAGIC = "0x48414d4d45525632"


def pin(path):
    return {"path": path.as_posix(), "sha256": digest(path)}


def load(path):
    return json.loads(path.read_bytes())


def vector_paths(case):
    return (Path(f"tests/hil/{case.name}.json"), Path(f"tests/hil/{case.name}.bin"))


def manifest(matrix, golden):
    return {
        "expected_magic_hex": MAGIC,
        "runs": 3,
        "native_collector": {
            "argv": ["python3", "tests/collector.py", "--config", CONFIG.as_posix()],
            "managed_board_owner": True,
            "timeout_s": 4800,
            "configuration": pin(CONFIG),
            "dma_ownership": "SoftReg-only PCIe BAR0 MMIO at 0x800000 + 8 * register index via "
                             "IOCTL 0xB0B28004; no host DMA buffers allocated or used.",
            "api_sources": [pin(REFERENCE)],
            "workload_sources": {"business_script": pin(Path("tests/business-test.ps1")),
                                 "companion": pin(Path("tests/Workload.cs"))},
        },
        "experiment_plan": {
            "protocol": "reviewed-native-v1",
            "workload_protocol": "softreg-readback/v1",
            "vectors": [
                {"id": case.name, "input": pin(input_path), "expected": pin(expected_path),
                 "oracle_source": pin(golden), "comparison": {"format": "bytes"}}
                for case in matrix for input_path, expected_path in [vector_paths(case)]
            ],
        },
    }


def validate(golden, seed):
    matrix = cases(golden, seed)
    if golden.is_absolute():
        golden = golden.relative_to(Path.cwd())
    board, ref = load(BOARD), load(REFERENCE)
    if load(CONFIG) != ref["platform_config_template"]:
        raise ValueError(f"{CONFIG} does not match the host-owned template")
    entry = ref["collector_entrypoint"]
    if Path(entry["path"]).read_text(encoding="utf-8") != entry["exact_python_source"]:
        raise ValueError("collector source differs from the host-owned entrypoint")
    if board != manifest(matrix, golden):
        raise ValueError("managed board contract paths, hashes, repetition count, or protocol differ")
    records = []
    for case in matrix:
        input_path, expected_path = vector_paths(case)
        if load(input_path) != {"inputs": hil_inputs(case)}:
            raise ValueError(f"{case.name}: input does not match the frozen stimulus mapping")
        observed = expected_path.read_bytes()
        if observed != case.expected:
            raise ValueError(f"{case.name}: expected-byte projection is {observed.hex()}, "
                             f"frozen row is {case.expected.hex()}")
        records.append({"id": case.name, "workload_id": case.kind, "size": case.size,
                        "input": pin(input_path), "expected": pin(expected_path),
                        "frozen_output_hex": observed.hex()})
    return {"schema": "hammer-board-contract/v1", "passed": True, "hardware_access": False,
            "expected_comparisons_per_campaign": board["runs"] * len(records),
            "board": pin(BOARD), "host_api": pin(REFERENCE), "golden": pin(golden),
            "stimulus": pin(seed), "cases": records}


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    oracle_args(parser)
    args = parser.parse_args()
    result = validate(args.golden, args.oracle_input)
    write_result(Path("evidence/board_contract.json"), result)
    print(f"NETSYS17: {len(result['cases'])} exact 16-byte projections; no physical access")


if __name__ == "__main__":
    main()
