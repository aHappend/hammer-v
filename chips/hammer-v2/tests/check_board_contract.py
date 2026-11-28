"""Reproduce the NETSYS17 staged programs and both independent oracle sets offline."""

import sys
sys.dont_write_bytecode = True

import argparse
import hashlib
import json
from pathlib import Path
import re
import struct

from hammer_workloads import cases, digest, hil_inputs, oracle_args
from hil_stress_oracle import CASE_IDS, expected
from hil_stress_programs import stimulus

REFERENCE = Path("platform-inputs/netsys17/host-board-reference.json")
CONFIG = Path("tests/platform_config.json")
BOARD = Path("fpga/board_hil.json")
PROGRAMS = Path("tests/hil_stress_programs.py")
STRESS_ORACLE = Path("tests/hil_stress_oracle.py")
FROZEN = {
    Path("tests/run-0002/hammer_golden.bin"): "1040b427e5ca7252f75a2aac68d4b95eefa6a5d64d8f67e152319778fae1421d",
    Path("tests/run-0002/hammer_muldiv_seed.bin"): "d10b36aa74a59bcf4a88185837f658afaf3646eff2bb16c3928d0e9335e945d2",
    REFERENCE: "b75bcce124d1345d4611d2b7e258a1ecb6abc9a1836ff324fb5fd7da04d95333",
}
MAGIC = "0x48414d4d45525632"
# The Runtime-discovered Hammer V1 reference is outside this check's input closure.
# Keep a hash-bound snapshot of its input semantics and each staged IMEM phase.
PARENT_BOARD_SHA256 = "cfe1531666d731678118afcfbdc86fbcfddcdd3dc1354626b28983906a056058"
PARENT_PAYLOADS = {
    "signed": "180dd1ce8ebfe8519ab9c1f4f396bd944da7bf8909e3bdfd0cc8175f5bfb2b3e",
    "zero": "622089dfd025310aeabac8fd8ebe30b765b677658d4988a005e51ff7c6ecef07",
    "overflow": "2db2f38e7b36268d63e01668cdb924c183898e5d60f64969b29843f3424fc1a4",
    "forwarding_load_use": "f9e0d1365a004d1d1696f1fd93bc1691892d7a6919c7e7b4f7582353fe3656fe",
    "redirect_stress": "33db4934725aa1801a5ef57431253f3880b1326221ee87611e58ad07b7630159",
    "mul_high": "15485b2eacbdba899dcefb006197a73e395ce1497e83fd91054d0eed91306c9a",
    "unsigned_divrem": "4be85b3a4034325b475d5cb957b64c79ab46b064c67004659028ee12154e13d8",
    "word_signext": "3b6dd9b15b1b912f68ccb0a63e5159d3464e89932673e1a00867a7ed18316ace",
    "misaligned_access": "a86be0d670a6eca610c88961db330da4c22043a2750767f316d2d7f7fc3ce464",
    "bounds_restart": "8bbcc7ab8a54eb5d23b7790c1e7f63fb4fcd6c6d5c3326b54d867b5a58ea743a",
    "ddr_lanes": "7ec0085c389b8614c763f523824e504ecdc532d3962f12bc324c90bc953f7242",
    "ddr_boundaries": "7b633b50dff3eb7724e803c436392fbd756af32bb50c5b58b1a090340ed54a89",
}
PARENT_PROGRAMS = {
    "48861484022b13ebc870bddeeae49657b42627a629fef6edd0f6921a5615a491",
    "6efa72bc6f582f15a22c0bc9011abae5dfcf91a45d3e6c171119e552dbb19251",
    "890db658563910fc9571f7fe0fe320c497699e330c7a16e6ca7d3859f7ead53f",
    "91854b8970f45ec274a010c7d138e4b0ffc40bea5622d33113cd2326ff17d7d2",
    "943f30952de6b4a14fd09c1fc517ca324d0ed51d65539bfbb7b8d1b768ef1388",
    "9a08e55819074b6b54a6138cd66e8c0f23f6d07bd570667218a24bb5778a8c88",
    "a13fcaa134054cb43e78e58042ad2c63cfe0928ab00b1ef7e8234b9eb4034ff1",
    "b9e44fd271022171f9731d1605625171d68c17ecbff9cdb0356174c0875667de",
    "c7d4741b5ddff422b684454f2852ba0b8a677741a82cfe177b534184a36f91fc",
    "d7723156485df2e93ae3a8b451f441787022a61620613d9ac3d25826816439c0",
    "e2b352dded71270d435a03ff20e380105b6cd026418950315035d32b1a073017",
}
DDR_RANGES = {
    "rv64_ddr_sort_512": [(0x40001000, 4112)],
    "rv64_ddr_gemm_16": [(0x40001000, 2048), (0x40001800, 2048), (0x40002000, 2048)],
    "rv64_ddr_pointer_chase_512": [(addr, 2048) for addr in (0x40001000, 0x40004000, 0x40007000, 0x4000A000)],
}
CAPABILITIES = {
    "rv64_lrsc_w_local": ("atomic_amo", "Local LR.W/SC.W; nonzero SC is 1. Single-hart store interference."),
    "rv64_amo_w_local": ("atomic_amo", "All nine AMO.W operations; sign-extended old value and complete stored lane pair."),
    "rv64_clint_mret": ("interrupt_controller", "Live MTIME/MTIMECMP and nested MSIP; volatile observations are not golden bytes."),
    "rv64_privilege_traps": ("privilege_traps", "Bare M/S/U transitions, delegation, precise cause/EPC/tval and returns."),
    "rv64_halted_imem_fence_i": ("cache_hierarchy", "Halted patch and FENCE.I coherence without attributing the result to either alone."),
    "rv64_local_dirty_conflicts": ("cache_hierarchy", "All 64 local sets; dirty evictions, guest reloads, halted drains and guards."),
    "rv64_ddr_sort_512": ("uncached_ddr4", "512 signed values and two guard words, entirely compared after a DDR4 sort."),
    "rv64_ddr_gemm_16": ("uncached_ddr4 / scalar_muldiv_pipeline", "16x16 MUL/ADD with full modulo-2^64 C readback."),
    "rv64_ddr_pointer_chase_512": ("uncached_ddr4", "Full dependent DDR4 walk across four disjoint regions, including null end."),
    "rv64_signed_divrem": ("scalar_muldiv_pipeline", "Signed XLEN/W division edge cases, W sign extension and dependent result."),
    "rv64_unsigned_divrem": ("scalar_muldiv_pipeline", "Unsigned XLEN/W division, W sign extension and dependent result."),
    "rv64_predictor_thrash": ("scalar_muldiv_pipeline / sha_padding_digest",
                             "24 aliasing branch sites, load-use/forwarding and six guest-software SHA-256 digests."),
}


def pin(path):
    return {"path": path.as_posix(), "sha256": digest(path)}


def no_duplicate_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON key {key!r}")
        result[key] = value
    return result


def load(path):
    return json.loads(path.read_bytes(), object_pairs_hook=no_duplicate_keys)


def canonical(doc):
    return json.dumps(doc, sort_keys=True, separators=(",", ":"), allow_nan=False)


def input_bytes(doc):
    return (json.dumps(doc, indent=2, allow_nan=False) + "\n").encode("utf-8")


def vector_paths(case_id):
    return Path(f"tests/hil/{case_id}.json"), Path(f"tests/hil/{case_id}.bin")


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
                {"id": name, "input": pin(input_path), "expected": pin(expected_path),
                 "oracle_source": pin(oracle), "comparison": {"format": "bytes"}}
                for names, oracle in (([case.name for case in matrix], golden), (CASE_IDS, STRESS_ORACLE))
                for name in names for input_path, expected_path in [vector_paths(name)]
            ],
        },
    }


def check_ranges(case_id, entries, length, first):
    total, end = 0, first
    if len(entries) > 8:
        raise ValueError(f"{case_id}: too many local memory ranges")
    for row in entries:
        offset, size = row["offset"], length(row)
        if type(offset) is not int or type(size) is not int or offset < end or size <= 0 or (
                offset % 8 or size % 8 or offset + size > 65536):
            raise ValueError(f"{case_id}: invalid, overlapping or unaligned local memory range")
        end = offset + size
        total += size
    if total > 16384:
        raise ValueError(f"{case_id}: local memory transfer exceeds 16 KiB")
    return total


def check_stress_layout(case_id, inputs, output_len):
    patch = inputs.get("patch")
    staged = check_ranges(case_id, inputs["segments"], lambda x: len(bytes.fromhex(x["hex"])), 40 if patch else 64)
    if check_ranges(case_id, inputs["readback"], lambda x: x["bytes"], 64) != output_len:
        raise ValueError(f"{case_id}: output length does not match local readback ranges")
    program = inputs["program"]
    if patch:
        offset, word = patch
        if not 4 <= offset < 4 * len(program) or offset % 4 or (
                not re.fullmatch(r"[a-f0-9]{8}", word) or word == program[offset // 4] or
                inputs["segments"] != [{"offset": 40, "hex": "0" * 16}]):
            raise ValueError(f"{case_id}: invalid halted patch or release word")
    if case_id == "rv64_clint_mret":
        a, b, c, d = inputs["irq_pc_windows"]
        if not 0 <= a < b <= c < d <= 4 * len(program) or any(t % 4 for t in (a, b, c, d)):
            raise ValueError("Invalid interrupt PC windows")
    if case_id == "rv64_ddr_sort_512" and (staged, output_len) != (4112, 4112):
        raise ValueError("Sort must stage and return all 512 words and both guard words")
    if case_id == "rv64_ddr_gemm_16" and (staged, output_len) != (4096, 2048):
        raise ValueError("GEMM must stage two full 16x16 matrices and return a full matrix")
    return staged


def validate(golden, seed):
    if golden.is_absolute():
        golden = golden.relative_to(Path.cwd())
    if seed.is_absolute():
        seed = seed.relative_to(Path.cwd())
    if {golden, seed, REFERENCE} != set(FROZEN) or any(digest(path) != sha for path, sha in FROZEN.items()):
        raise ValueError("Frozen run-0002 oracle, stimulus or host API identity changed")
    matrix = cases(golden, seed)
    board, ref = load(BOARD), load(REFERENCE)
    if canonical(load(CONFIG)) != canonical(ref["platform_config_template"]):
        raise ValueError(f"{CONFIG} does not match the host-owned template")
    entry = ref["collector_entrypoint"]
    if Path(entry["path"]).read_text(encoding="utf-8") != entry["exact_python_source"]:
        raise ValueError("collector source differs from the host-owned entrypoint")
    if canonical(board) != canonical(manifest(matrix, golden)):
        raise ValueError("managed board contract paths, hashes, repetition count, or protocol differ")
    if len(matrix) != 7 or len(CASE_IDS) != 12 or set(CASE_IDS) != set(CAPABILITIES):
        raise ValueError("Incorrect original or board-only case set")

    records = []
    program_hashes, payload_hashes, novel, large = set(), set(), [], []
    originals = {case.name: case for case in matrix}
    for vector in board["experiment_plan"]["vectors"]:
        case_id = vector["id"]
        original = originals.get(case_id)
        input_path, expected_path = vector_paths(case_id)
        inputs = hil_inputs(original) if original else stimulus(case_id)
        wire = input_path.read_bytes()
        if wire != input_bytes({"inputs": inputs}):
            raise ValueError(f"{case_id}: staged input is not the byte-exact reproduced stimulus")
        predicted = original.expected if original else expected(case_id)
        observed = expected_path.read_bytes()
        if observed != predicted:
            first = next((i for i, (a, b) in enumerate(zip(observed, predicted)) if a != b),
                         min(len(observed), len(predicted)))
            raise ValueError(f"{case_id}: expected projection differs at byte {first}; "
                             f"file/reference lengths {len(observed)}/{len(predicted)}")
        if not 0 < len(inputs["program"]) <= 16384 or any(
                not re.fullmatch(r"[a-f0-9]{8}", word) for word in inputs["program"]):
            raise ValueError(f"{case_id}: invalid IMEM program")
        program = b"".join(struct.pack("<I", int(word, 16)) for word in inputs["program"])
        program_sha = hashlib.sha256(program).hexdigest()
        payload_sha = hashlib.sha256(canonical({k: v for k, v in inputs.items()
                                                 if k != "workload_id"}).encode("utf-8")).hexdigest()
        if program_sha in program_hashes or payload_sha in payload_hashes:
            raise ValueError(f"{case_id}: repeated program or renamed payload")
        program_hashes.add(program_sha)
        payload_hashes.add(payload_sha)
        staged = 0 if original else check_stress_layout(case_id, inputs, len(observed))
        if not original:
            if case_id in PARENT_PAYLOADS or payload_sha in PARENT_PAYLOADS.values() or program_sha in PARENT_PROGRAMS:
                raise ValueError(f"{case_id}: duplicates a Hammer V1 vector, payload or program phase")
            novel.append(case_id)
        if staged >= 1024 or len(observed) >= 512:
            large.append(case_id)
        capability, detail = CAPABILITIES.get(case_id, ("frozen_common_matrix", "Unchanged matched 16-byte projection."))
        records.append({**vector, "workload_id": inputs["workload_id"], "size": inputs["size"],
                        "input_bytes": len(wire), "program_bytes": len(program), "program_sha256": program_sha,
                        "staged_data_bytes": staged, "expected_bytes": len(observed),
                        "capability": capability, "coverage": detail, "novel": not bool(original),
                        "dmem_staging": [{"offset": x["offset"], "bytes": len(x["hex"]) // 2}
                                         for x in inputs.get("segments", [])],
                        "dmem_readback": inputs.get("readback", [{"offset": 0, "bytes": 16}]),
                        **({"ddr_aperture": [{"address": a, "bytes": n} for a, n in DDR_RANGES[case_id]]}
                           if case_id in DDR_RANGES else {}),
                        **{key: inputs[key] for key in ("patch", "irq_pc_windows") if key in inputs}})
    if len(records) != 19 or len(novel) != 12 or 2 * len(novel) < len(records):
        raise ValueError("Generation-novel coverage falls below the admitted 12 of 19 distinct cases")
    if len(large) < 2 or not {"rv64_ddr_sort_512", "rv64_ddr_gemm_16"} <= set(large):
        raise ValueError("Missing or undersized DDR sort/GEMM payloads")
    return {"schema": "hammer-board-contract-stress/v1", "passed": True, "hardware_access": False,
            "expected_comparisons_per_campaign": board["runs"] * len(records),
            "expected_original_comparisons": board["runs"] * len(matrix),
            "board": pin(BOARD), "host_api": pin(REFERENCE), "golden": pin(golden),
            "stimulus": pin(seed), "stress_program_source": pin(PROGRAMS), "stress_oracle": pin(STRESS_ORACLE),
            "expected_magic": MAGIC, "expected_role": "0x0002000000024857",
            "novelty_baseline": {"original_vectors": list(originals), "parent_project": "hammer_v1_v3_0",
                                 "parent_manifest_sha256": PARENT_BOARD_SHA256,
                                 "parent_vector_ids": sorted(PARENT_PAYLOADS),
                                 "parent_distinct_programs": len(PARENT_PROGRAMS)},
            "novel_case_ids": novel, "multi_kib_case_ids": large,
            "scope_exclusions": ["MMU/page walks (Bare only)", "board-external CPU interrupts", "cached DDR4",
                                 "physical PCIe DMA (retained SoftShell check)", "SHA accelerator (software SHA only)"],
            "cases": records}


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    oracle_args(parser)
    args = parser.parse_args()
    result = validate(args.golden, args.oracle_input)
    output = Path("evidence/board_contract_stress.json")
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("xb") as stream:
        stream.write(input_bytes(result))
    print(f"NETSYS17: {len(result['cases'])} exact offline bindings, "
          f"{result['expected_comparisons_per_campaign']} planned comparisons; no physical access")


if __name__ == "__main__":
    main()
