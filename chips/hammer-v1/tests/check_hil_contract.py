"""Verify the NETSYS17 input and oracle closure without touching a board."""

import argparse
from collections import defaultdict
from hashlib import sha256
import re
import struct
import sys
from pathlib import Path

from vulcan_agent import board_campaign

# Managed Python does not put the script directory on sys.path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from rv64im_reference import (
    BREAK, DATASETS, DDR, DMEM, LAYOUT, MASK, PROGRAM, Machine, dataset_memory,
    dataset_words, digest, load_json, pinned, read_workload, signed, u64_hex, words_bytes,
)
sys.path.pop(0)

ROOT = Path.cwd()
PLATFORM = "platform-inputs/netsys17/host-board-reference.json"
ORACLE = "tests/rv64im_reference.py"
WORKLOAD = Path("tests/hammer_workload.json")
MAGIC = "0x48414d4d45525631"
PROTOCOL = "softreg-readback/v1"
STRESS = (
    "forwarding_load_use", "redirect_stress", "mul_high", "unsigned_divrem", "word_signext",
    "misaligned_access", "bounds_restart", "ddr_lanes", "ddr_boundaries",
)
IMEM_WORDS, DMEM_WORDS = 16384, 8192
MODEL_LIMIT = 16384

# Compared against the hash-bound 2.0 experiment plan, workload driver and kernel.
# Do not count the overlapping branch-pressure, division or patterned lane cases.
SEED_NOVELTY = {
    "binding_sha256": "87e93433cbb60d689058bbc2ffb88af469ad973baab51b0c8e2ca9b077da2bc4",
    "parent_slug": None,
    "seed_sources": {
        "tests/experiment-plan.json": "5b5d14b18eef43705eba969fcd2f424a1451b8cf02819e943dc3652a8a2540f6",
        "tests/experiment_fpga.py": "15abecd756b3f674f0a2f375058e74e311bf5084081d485499cb07fd91717350",
        "tests/hil_workload.c": "e712a008eec91ec64a04ffcdc006ef6d44b227e8b82ac02ba79fce3a0562a8a1",
        "tests/comparison_kernels.cl": "853a5dc211d9683446873fcbf7b7d7cb4ee083a430c4cf73e513159f2843d098",
    },
    "novel_scenarios_vs_bound_seed": {
        "forwarding_load_use": "Directed dependent signed/unsigned subword loads, not a bulk kernel",
        "mul_high": "All three mixed-signedness high-product instructions, not matrix low products",
        "word_signext": "Explicit W signed/unsigned results and W divide overflow/zero, not RV64 division",
        "misaligned_access": "Precise misaligned STORE trap with guarded outputs and no DDR issue",
        "bounds_restart": "Reject a 64-bit alias and restart without reset; recover with a second program",
        "ddr_boundaries": "Core writes and verifies both aperture ends and the 4 KiB crossing before an exact range trap",
    },
}


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def check_binding(binding, name):
    require(set(binding) == {"path", "sha256"} and binding["path"] == name, f"Unexpected pin: {name}")
    return pinned(ROOT, binding)


def integer(value, low, high, label):
    require(type(value) is int and low <= value <= high, f"Invalid {label}")
    return value


def decode(insn):
    return insn & 127, insn >> 12 & 7, insn >> 25, insn >> 15 & 31, insn >> 20 & 31


def check_coverage(name, phase, program, machine, trace, trap, offsets, initial, reference):
    stores = {entry[8] - DMEM for entry in trace if entry[6:8] == (1, 1) and entry[9] == 0xFF
              and entry[8] - DMEM in offsets}
    if name == "redirect_stress":
        guards = {offsets[0] + n for n in (8, 16, 24)}
    elif name in ("misaligned_access", "bounds_restart"):
        guards = set(offsets[1:])
    else:
        guards = set()
    require(stores == set(offsets) - guards and all(
        (word == initial[offset]) == (offset in guards)
        for offset, (word,) in zip(offsets, struct.iter_unpack("<Q", reference), strict=True)),
        f"{name}: result or guard stores differ")
    require(bool(machine.traffic) == name.startswith("ddr_"), f"{name}: unexpected DDR traffic classification")
    expected_cause = {"misaligned_access": 6, "bounds_restart": (7, 11)[phase],
                      "ddr_boundaries": 7}.get(name, 3)
    require(trap.cause == expected_cause, f"{name}: wrong terminal cause")
    fault_word = program[trap.pc // 4]
    if expected_cause == 3:
        require(fault_word == BREAK, f"{name}: terminal instruction is not EBREAK")
    elif expected_cause == 11:
        require(fault_word == 0x73 and reference[:8] == words_bytes([41]),
                f"{name}: restart must observe reset register state and terminate at ECALL")
    else:
        op, f, _, a, _ = decode(fault_word)
        addr = (machine.reg[a] + signed((fault_word >> 25) << 5 | (fault_word >> 7 & 31), 12)) & MASK
        fault_addr = {"misaligned_access": DMEM + offsets[0] + 9,
                      "bounds_restart": (1 << 32) + DMEM + offsets[0] + 8,
                      "ddr_boundaries": DDR + 0x10000}[name]
        require((op, f, addr) == (0x23, 3, fault_addr), f"{name}: wrong faulting store or address")
        younger = trap.pc // 4 + 1
        require(younger < len(program) and program[younger] & 127 == 0x23,
                f"{name}: missing younger store witness")

    if name == "forwarding_load_use":
        widths = set()
        for load, consumer, bypass in zip(trace, trace[1:], trace[2:]):
            op, f, _, _, _ = decode(load[2])
            op1, _, _, a1, _ = decode(consumer[2])
            op2, f2, _, a2, b2 = decode(bypass[2])
            if (op == 3 and f in (0, 1, 2, 4, 5, 6) and load[3] and
                    op1 == 0x13 and consumer[3] and a1 == load[4] and
                    (op2, f2, a2, b2) == (0x33, 4, consumer[4], load[4]) and
                    load[5] & (1 << (8 * (1 << (f % 4)) - 1))):
                widths.add(f)
        require(widths == {0, 1, 2, 4, 5, 6}, f"{name}: missing immediate dependent high-bit subword loads")
    elif name == "redirect_stress":
        branches = defaultdict(set)
        calls = returns = 0
        poisoned = set()
        for pc, nxt, insn, _, rd, *_ in trace:
            op = insn & 127
            if op == 0x63:
                branches[pc].add(nxt != pc + 4)
            calls += op == 0x6F and rd != 0
            returns += op == 0x67 and rd == 0
            if (op in (0x63, 0x67, 0x6F) and nxt != pc + 4 and pc // 4 + 1 < len(program)
                    and program[pc // 4 + 1] & 127 == 0x23):
                poisoned.add(op)
        require(sum(states == {True, False} for states in branches.values()) >= 3 and
                calls == returns >= 128 and poisoned == {0x63, 0x67, 0x6F},
                f"{name}: missing nested redirects or wrong-path stores")
    elif name in ("mul_high", "unsigned_divrem", "word_signext"):
        registers = [0] * 32
        operands = defaultdict(set)
        for event, after in zip(trace, trace[1:]):
            op, f, tag, a, b = decode(event[2])
            store_op, _, _, _, store_value = decode(after[2])
            if (event[3] and store_op == 0x23 and store_value == event[4] and after[8] - DMEM in offsets
                    and (op in (0x1B, 0x3B) or (op, tag) == (0x33, 1))):
                key = (op, f, tag if op != 0x1B or f == 5 else 0)
                operands[key].add((registers[a], registers[b], event[5]))
            if event[3]:
                registers[event[4]] = event[5]
        if name == "mul_high":
            require(set(operands) == {(0x33, f, 1) for f in (1, 2, 3)} and all(
                len(cases) >= 4 and any(a >> 63 and b >> 63 for a, b, _ in cases) and
                {a >> 63 for a, _, _ in cases} == {0, 1} and {b >> 63 for _, b, _ in cases} == {0, 1}
                for cases in operands.values()), f"{name}: high-product signedness coverage differs")
        elif name == "unsigned_divrem":
            require(set(operands) == {(0x33, f, 1) for f in (5, 7)} and all(
                any(a >> 63 and b == 0 for a, b, _ in cases) and
                any(a >> 63 and b >> 63 and a >= b and a % b for a, b, _ in cases)
                for cases in operands.values()), f"{name}: unsigned high-bit, inexact and zero cases required")
        else:
            required = {(0x1B, f, tag) for f, tag in ((0, 0), (1, 0), (5, 0), (5, 0x20))}
            required |= {(0x3B, f, tag) for f, tag in ((0, 0), (0, 0x20), (1, 0), (5, 0), (5, 0x20))}
            required |= {(0x3B, f, 1) for f in (0, 4, 5, 6, 7)}
            require(set(operands) == required and all(len(cases) >= 4 for cases in operands.values()) and
                    all(any(b & 0xFFFFFFFF == 0 and b >> 32 for _, b, _ in operands[0x3B, f, 1])
                        for f in (4, 5, 6, 7)) and
                    all(any(a & 0xFFFFFFFF == 0x80000000 and b & 0xFFFFFFFF == 0xFFFFFFFF
                            for a, b, _ in operands[0x3B, f, 1]) for f in (4, 6)) and
                    all(any(value >> 32 == 0xFFFFFFFF for _, _, value in operands[0x3B, f, 1])
                        for f in (0, 4, 5, 6, 7)), f"{name}: missing W operations or sign/divide corners")
    elif name.startswith("ddr_"):
        writes = [event for event in machine.traffic if event[0]]
        reads = [event for event in machine.traffic if not event[0]]
        if name == "ddr_lanes":
            beats = [0x2000 // 64 + n for n in range(32)]
            masks = [0xFF << n for n in range(0, 64, 8)] + [1 << 7, 3 << 10, 15 << 60]
        else:
            beats = [base // 64 + n for base, count in ((0, 2), (0xFC0, 32), (0xFF80, 2)) for n in range(count)]
            masks = [0xFF << n for n in range(0, 64, 8)]
        load_words = [event[11] for event in trace if event[6:8] == (1, 0)
                      and DDR <= event[8] < DDR + 0x10000]
        require(len(reference) >= 2048 and machine.traffic == writes + reads and
                [(beat, mask) for _, beat, mask, _ in writes] == [(beat, mask) for beat in beats for mask in masks] and
                [beat for _, beat, _, _ in reads] == [beat for beat in beats for _ in range(8)] and
                reference == words_bytes(load_words) and len(set(load_words)) == len(load_words),
                f"{name}: missing real DDR traffic, distinct readback words, byte lanes or boundary coverage")


def stress_phase(name, ordinal, phase, programs):
    require(type(phase) is dict and set(phase) == {"program", "dmem", "result", "terminal"}, f"{name}: invalid phase")
    words = phase["program"]
    require(type(words) is list and 1 <= len(words) <= IMEM_WORDS and
            all(type(word) is str and re.fullmatch(r"[a-f0-9]{8}", word) for word in words),
            f"{name}: invalid IMEM words")
    program = [int(word, 16) for word in words]
    program_id = sha256(struct.pack(f"<{len(program)}I", *program)).hexdigest()
    require(program_id not in programs, f"{name}: duplicate program")
    programs.add(program_id)
    memory = phase["dmem"]
    require(type(memory) is list and 1 <= len(memory) <= DMEM_WORDS, f"{name}: invalid DMEM staging")
    initial = {}
    for cell in memory:
        require(type(cell) is list and len(cell) == 2, f"{name}: bad staged DMEM cell")
        offset, word = cell
        integer(offset, 0, (DMEM_WORDS - 1) * 8, "DMEM offset")
        require(offset % 8 == 0 and offset not in initial, f"{name}: duplicate or unaligned DMEM offset")
        initial[offset] = u64_hex(word)
    result = phase["result"]
    require(type(result) is dict and set(result) == {"offset", "words"}, f"{name}: invalid result region")
    start = integer(result["offset"], 0, (DMEM_WORDS - 1) * 8, "result offset")
    count = integer(result["words"], 1, DMEM_WORDS - start // 8, "result words")
    offsets = range(start, start + count * 8, 8)
    require(start % 8 == 0 and all(offset in initial for offset in offsets), f"{name}: unstaged result sentinel")
    terminal = phase["terminal"]
    require(type(terminal) is dict and set(terminal) == {"pc", "cause", "retired", "ddr_reads", "ddr_writes"},
            f"{name}: invalid terminal contract")
    pc = integer(terminal["pc"], 0, (len(program) - 1) * 4, "trap PC")
    require(pc % 4 == 0, f"{name}: unaligned terminal instruction")
    integer(terminal["cause"], 0, 15, "trap cause")
    limit = integer(terminal["retired"], 1, MODEL_LIMIT, "retirement bound")
    for key in ("ddr_reads", "ddr_writes"):
        integer(terminal[key], 0, limit, key)
    machine = Machine(program, initial, IMEM_WORDS, DMEM_WORDS)
    try:
        trace, trap = machine.run(limit)
    except KeyError as error:
        raise ValueError(f"{name}: execution reads unstaged instructions or data at {machine.pc:#x}") from error
    reads = sum(not write for write, *_ in machine.traffic)
    writes = len(machine.traffic) - reads
    require(terminal == {"pc": trap.pc, "cause": trap.cause, "retired": len(trace),
                         "ddr_reads": reads, "ddr_writes": writes},
            f"{name}: terminal or traffic witness differs from oracle")
    reference = bytes(machine.mem[DMEM + start + n] for n in range(8 * count))
    check_coverage(name, ordinal, program, machine, trace, trap, offsets, initial, reference)
    return reference, {"program_sha256": program_id, "staged_imem_words": len(program),
                       "staged_dmem_words": len(initial), "result_words": count, **terminal}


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
    require(tuple(v["id"] for v in plan["vectors"]) == DATASETS + STRESS, "Incorrect ordered HIL vector suite")
    checked, staged = [], []
    dataset_bindings = list(read_workload(WORKLOAD))
    program_id = sha256(struct.pack(f"<{len(PROGRAM)}I", *PROGRAM)).hexdigest()
    programs = {program_id}
    for n, vector in enumerate(plan["vectors"]):
        name = vector["id"]
        require(set(vector) == {"id", "input", "expected", "oracle_source", "comparison"}
                and vector["comparison"] == {"format": "bytes"}, f"{name}: wrong vector fields or comparison")
        source = check_binding(vector["input"], f"tests/hil/{name}.input.json")
        oracle = check_binding(vector["oracle_source"], ORACLE)
        expected = check_binding(vector["expected"], f"tests/hil/{name}.expected.bin")
        doc = load_json(source)
        require(type(doc) is dict and set(doc) == {"inputs"}, f"{name}: invalid input envelope")
        staged.append({"id": name, "inputs": doc["inputs"]})
        if n >= len(DATASETS):
            payload = doc["inputs"]
            require(type(payload) is dict and set(payload) == {"phases"} and type(payload["phases"]) is list and
                    len(payload["phases"]) == (2 if name == "bounds_restart" else 1), f"{name}: wrong phase count")
            phases = [stress_phase(name, i, phase, programs) for i, phase in enumerate(payload["phases"])]
            reference = b"".join(result for result, _ in phases)
            require(expected.read_bytes() == reference, f"{name}: pinned raw bytes differ from model readback")
            checked.append({"id": name, "phases": [witness for _, witness in phases],
                            "restart_without_reset_expected_softreg_error": 7 if len(phases) == 2 else None,
                            "result_bytes": len(reference), "input_sha256": digest(source),
                            "expected_sha256": digest(expected), "oracle_sha256": digest(oracle)})
            continue
        _, binding, pairs = dataset_bindings[n]
        require(vector["input"] == binding, f"{name}: HIL and matched baseline inputs differ")
        reference = words_bytes(dataset_words(pairs))
        require(expected.read_bytes() == reference, f"{name}: independent oracle bytes differ")
        machine = Machine(PROGRAM, dataset_memory(pairs), IMEM_WORDS, DMEM_WORDS)
        retires, trap = machine.run(2000)
        ddr_reads = sum(not wr for wr, *_ in machine.traffic)
        ddr_writes = sum(wr for wr, *_ in machine.traffic)
        modeled = bytes(machine.mem[DMEM + LAYOUT["result_offset"] + n] for n in range(len(reference)))
        require(modeled == reference and trap.cause == 3 and trap.pc == 4 * (len(PROGRAM) - 1)
                and len(retires) == 1478 and ddr_reads == ddr_writes == 256,
                f"{name}: program and arithmetic oracle disagree")
        checked.append({"id": name, "records": len(pairs), "result_bytes": len(reference),
                        "program_sha256": program_id,
                        "input_sha256": binding["sha256"], "expected_sha256": digest(expected),
                        "oracle_sha256": digest(oracle), "model_retirements": len(retires),
                        "model_ddr_reads": ddr_reads, "model_ddr_writes": ddr_writes})
    protocol = board_campaign.workload_protocol(board)
    rows = board_campaign.workload_vectors(ROOT, board, protocol)
    envelope = board_campaign.workload_payload(board, protocol, rows)
    require(envelope == {"schema": 1, "workload_protocol": PROTOCOL, "runs": [{"vectors": staged}] * 3},
            "Managed runtime envelope differs from the exact business workload")
    return {"board_hil_sha256": digest(board_path), "workload_sha256": digest(WORKLOAD),
            "platform_reference_sha256": digest(api), "platform_config_sha256": c["configuration"]["sha256"],
            "business_script_sha256": digest(script), "companion_sha256": digest(companion),
            "runs_declared": board["runs"], "vectors": checked, "seed_novelty": SEED_NOVELTY}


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
