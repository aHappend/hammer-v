"""Verify the NETSYS17 input and oracle closure without touching a board."""

import argparse
import re
import sys
from pathlib import Path

from vulcan_agent import board_campaign

# Managed Python does not put the script directory on sys.path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from rv64im_reference import (
    DATASETS, DMEM, LAYOUT, PROGRAM, Machine, dataset_memory, dataset_words, digest,
    load_json, pinned, read_workload, words_bytes,
)
sys.path.pop(0)

ROOT = Path.cwd()
PLATFORM = "platform-inputs/netsys17/host-board-reference.json"
ORACLE = "tests/rv64im_reference.py"
WORKLOAD = Path("tests/hammer_workload.json")
MAGIC = "0x48414d4d45525631"
PROTOCOL = "softreg-readback/v1"


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def check_binding(binding, name):
    require(set(binding) == {"path", "sha256"} and binding["path"] == name, f"Unexpected pin: {name}")
    return pinned(ROOT, binding)


def validate():
    board_path = Path("fpga/board_hil.json")
    board = load_json(board_path)
    ref = load_json(PLATFORM)
    require(set(board) == {"expected_magic_hex", "runs", "native_collector", "experiment_plan"}
            and board["expected_magic_hex"] == MAGIC and type(board["runs"]) is int and board["runs"] == 3,
            "Incorrect App2 magic, repeat count or BOARD HIL fields")
    c = board["native_collector"]
    require(set(c) == {"argv", "managed_board_owner", "timeout_s", "configuration", "api_sources",
                       "dma_ownership", "workload_sources"}, "Unexpected native collector fields")
    require(c["argv"] == ["python3", "tests/collector.py", "--config", "tests/platform_config.json"]
            and c["managed_board_owner"] is True and c["timeout_s"] == 4800,
            "Collector command, ownership or bound changed")
    require(c["dma_ownership"] == ref["board_hil_json_contract"]["required_top_level_fields"]
            ["native_collector"]["dma_ownership"], "BAR0 DMA ownership declaration differs")
    config = load_json(check_binding(c["configuration"], "tests/platform_config.json"))
    require(config == ref["platform_config_template"], "Platform template mismatch")
    require(len(c["api_sources"]) == 1, "Expected exact API reference pin")
    api = check_binding(c["api_sources"][0], PLATFORM)
    require(set(c["workload_sources"]) == {"business_script", "companion"}, "Wrong workload source set")
    script = check_binding(c["workload_sources"]["business_script"], config["business_script"])
    companion = check_binding(c["workload_sources"]["companion"], config["companion"])
    startup = ref["collector_entrypoint"]
    require(Path(startup["path"]).read_text(encoding="utf-8") == startup["exact_python_source"],
            "Collector must delegate to the managed runtime verbatim")
    ps1 = script.read_text(encoding="utf-8")
    header = ps1.partition(")\n")[0]
    require(re.findall(r"\[(?:switch|string)\]\$\w+", header) ==
            ref["windows_workload_contract"]["cli_parameters"], "PowerShell parameter ABI mismatch")
    for path_key, hash_key in (("prior_campaign", "prior_campaign_sha256"),
                               ("prior_campaign_result", "prior_campaign_result_sha256")):
        pinned(ROOT, {"path": config[path_key], "sha256": config[hash_key]})
    pinned(ROOT, {"path": config["prior_image"], "sha256": ref["prior_image_sha256"]})

    plan = board["experiment_plan"]
    require(set(plan) == {"protocol", "workload_protocol", "vectors"} and
            plan["protocol"] == "reviewed-native-v1" and plan["workload_protocol"] == PROTOCOL,
            "Unexpected HIL plan")
    require(tuple(v["id"] for v in plan["vectors"]) == DATASETS, "HIL must use the three ordered datasets")
    checked = []
    dataset_bindings = list(read_workload(WORKLOAD))
    for vector, (name, binding, pairs) in zip(plan["vectors"], dataset_bindings, strict=True):
        require(set(vector) == {"id", "input", "expected", "oracle_source", "comparison"}
                and vector["input"] == binding and vector["comparison"] == {"format": "bytes"},
                f"{name}: HIL and baseline inputs or protocol differ")
        check_binding(vector["input"], f"tests/hil/{name}.input.json")
        oracle = check_binding(vector["oracle_source"], ORACLE)
        expected = check_binding(vector["expected"], f"tests/hil/{name}.expected.bin")
        reference = words_bytes(dataset_words(pairs))
        require(expected.read_bytes() == reference, f"{name}: independent oracle bytes differ")
        machine = Machine(PROGRAM, dataset_memory(pairs), 16384, 8192)
        retires, trap = machine.run(2000)
        ddr_reads = sum(not wr for wr, *_ in machine.traffic)
        ddr_writes = sum(wr for wr, *_ in machine.traffic)
        modeled = bytes(machine.mem[DMEM + LAYOUT["result_offset"] + n] for n in range(len(reference)))
        require(modeled == reference and trap.cause == 3 and trap.pc == 4 * (len(PROGRAM) - 1)
                and len(retires) == 1478 and ddr_reads == ddr_writes == 256,
                f"{name}: program and arithmetic oracle disagree")
        checked.append({"id": name, "records": len(pairs), "result_bytes": len(reference),
                        "input_sha256": binding["sha256"], "expected_sha256": digest(expected),
                        "oracle_sha256": digest(oracle), "model_retirements": len(retires),
                        "model_ddr_reads": ddr_reads, "model_ddr_writes": ddr_writes})
    protocol = board_campaign.workload_protocol(board)
    rows = board_campaign.workload_vectors(ROOT, board, protocol)
    envelope = board_campaign.workload_payload(board, protocol, rows)
    staged = [{"id": name, "inputs": load_json(binding["path"])["inputs"]}
              for name, binding, _ in dataset_bindings]
    require(envelope == {"schema": 1, "workload_protocol": PROTOCOL, "runs": [{"vectors": staged}] * 3},
            "Managed runtime envelope differs from the exact business workload")
    return {"board_hil_sha256": digest(board_path), "workload_sha256": digest(WORKLOAD),
            "platform_reference_sha256": digest(api), "platform_config_sha256": c["configuration"]["sha256"],
            "business_script_sha256": digest(script), "companion_sha256": digest(companion),
            "runs_declared": board["runs"], "vectors": checked}


def main():
    from json import dump

    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    doc = {"schema": "hammer-hil-contract/v1", "passed": False, "hardware_access": False,
           "scope": "Offline input binding and golden byte agreement only; not HIL evidence"}
    try:
        doc.update(validate(), passed=True)
    except (OSError, KeyError, ValueError, TypeError) as error:
        doc["error"] = str(error)
        print(f"Hammer HIL contract: {error}", file=sys.stderr)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    with args.report.open("x", encoding="utf-8") as file:
        dump(doc, file, indent=2)
        file.write("\n")
    return 0 if doc["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
