"""Verify the admitted Hammer-V4 NETSYS17 inputs without a collector or device."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import sys

sys.dont_write_bytecode = True
import hammer_workload as hw
from hil_v4 import reference as ref
from verify import ROOT, bound


BOARD = "fpga/board_hil.json"
GOLDEN = "tests/hammer_v4_oracle.json"
NEW_ORACLE = "tests/hil_v4/oracle.json"
PROGRAMS = "tests/hil_v4/v4_programs.json"
PROTOCOL = "softreg-readback/v1"
LEGACY_CONSTANTS = {"ascending": "LegacyAscending", "high_bit": "LegacyHighBit", "wrap": "LegacyWrap"}
STRESS = ("v4_cache_sort", "v4_vm_atomic_scan")
CAPABILITIES = {
    "virtual_memory_mmu", "privilege_traps", "interrupt_controller", "atomic_amo",
    "compressed_isa", "cache_hierarchy", "v4_boot", "coherent_ddr", "pcie_descriptor_rejection",
}


def canonical(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), allow_nan=False)


def load(path):
    def unique(pairs):
        obj = dict(pairs)
        hw.require(len(pairs) == len(obj), f"{path}: duplicate JSON field")
        return obj

    return json.loads(path.read_bytes(), object_pairs_hook=unique)


def pin(blob):
    return hashlib.sha256(blob).hexdigest()


def abi(manifest):
    native = manifest["native_collector"]
    config, collector = "tests/platform_config.json", "tests/collector.py"
    hw.require(set(manifest) == {"expected_magic_hex", "runs", "native_collector", "experiment_plan"}
               and manifest["expected_magic_hex"] == f"0x{hw.MAGIC:016x}"
               and type(manifest["runs"]) is int and manifest["runs"] == 3, "board magic/runs/fields")
    hw.require(set(native) == {"argv", "managed_board_owner", "timeout_s", "configuration", "dma_ownership",
                               "api_sources", "workload_sources"}
               and native["managed_board_owner"] is True and native["timeout_s"] == 4800
               and native["argv"] == ["python3", collector, "--config", config], "managed collector contract")
    hw.require(len(native["api_sources"]) == 1, "expected one bound host API")
    api = load(bound(native["api_sources"][0], "platform-inputs/netsys17/host-board-reference.json"))
    hw.require(api["schema"] == "netsys17-softreg-board-hil-reference/v2", "host platform API schema")
    hw.require(canonical(load(bound(native["configuration"], config))) == canonical(api["platform_config_template"]),
               "configuration differs from reference template")
    hw.require((ROOT / collector).read_text(encoding="ascii") == api["collector_entrypoint"]["exact_python_source"],
               "collector differs from managed entrypoint")
    hw.require(native["dma_ownership"] == api["board_hil_json_contract"]["required_top_level_fields"]
               ["native_collector"]["dma_ownership"], "managed SoftReg-only DMA ownership")
    ws = native["workload_sources"]
    hw.require(set(ws) == {"business_script", "companion"}, "workload bindings")
    cs = bound(ws["companion"], "tests/Workload.cs").read_text(encoding="ascii")
    ps = bound(ws["business_script"], "tests/business-test.ps1").read_text(encoding="ascii")
    for spec in (*api["windows_workload_contract"]["cli_parameters"], "-TypeDefinition",
                 "[IO.FileMode]::CreateNew", "[Console]::OpenStandardOutput()", "[switch]$CompileOnly",
                 "Read-BoundFile $PSCommandPath $ExpectedScriptSha256"):
        hw.require(spec in ps, f"business-script contract missing: {spec}")
    for spec in ("0xB0B28004U", "0x800000 + 8*reg", "0xC0000000U", "Thread.MemoryBarrier()",
                 "0x0002000000024859UL", "0xd5d5d5d5d5d5d5d5UL", "mmio.RejectDescriptor()",
                 'workload_protocol = Protocol', "hardware_access = true",
                 'const string Magic = "0x48414d4d45525634", Protocol = "softreg-readback/v1"'):
        hw.require(spec in cs, f"companion contract missing: {spec}")
    return cs


def literal_program(cs, name):
    body = re.search(rf"const string {name}\s*=\s*([^;]+);", cs)
    hw.require(body is not None, f"missing board program {name}")
    return bytes.fromhex("".join(re.findall(r'"([0-9a-f]+)"', body[1])))


def legacy(cs, oracle, sections):
    dot, arch = [literal_program(cs, n) for n in ("DotProgram", "ArchProgram")]
    hw.require(dot == hw.packed_program(hw.dot_program()) and arch == hw.packed_program(hw.architecture_program()),
               "legacy dot and diagnostic prefix differ from independent encodings")
    ptes = re.search(r"static readonly ulong\[,] PageTable = \{([^;]+)\};", cs)
    hw.require(ptes is not None and
               tuple(int(word, 16) for word in re.findall(r"0x([0-9a-f]+)UL", ptes[1])) ==
               tuple(word for pair in hw.page_tables() for word in pair), "legacy page tables differ from reference")
    tail = len(arch) - 16
    offset = 0x400 - tail
    jump = re.search(r"const uint LegacyEntryJump = 0x([0-9a-f]{8})U;", cs)
    hw.require(0 < offset <= 0x7FE and struct.unpack_from("<I", arch, tail)[0] == 0x6A500F93
               and jump is not None and int(jump[1], 16) == ((offset << 20) | 0x6F),
               "legacy diagnostic handoff is not a JAL to the suffix")
    patched = arch[:tail] + struct.pack("<I", int(jump[1], 16)) + arch[tail + 4:]
    diagnostics = oracle["legacy_diagnostics"]
    hw.require(set(diagnostics) == hw.CASE_IDS, "legacy diagnostic pins")
    parsed = {}
    for name, constant in LEGACY_CONSTANTS.items():
        section = f"legacy_{name}"
        suffix = literal_program(cs, constant)
        observation, value = ref.LEGACY_NAMES[name]
        answer = re.search(rf"const ulong {constant}Answer = 0x([0-9a-f]{{16}})UL;", cs)
        hw.require(canonical(diagnostics[name]) == canonical(
            {"section": section, "observation": observation, "expected_word": value,
             "diagnostic_sha256": pin(suffix)})
            and answer is not None and int(answer[1], 16) == value, f"{name}: independent legacy diagnostic binding")
        hw.require(sections[section] == {"address": hw.BASE + 0x400, "bytes": len(suffix), "sha256": pin(suffix)},
                   f"{name}: legacy diagnostic differs from authored section")
        variant = patched + bytes(0x400 - len(patched)) + suffix
        parsed[name] = {**diagnostics[name], "executable_sha256": pin(variant)}
    return {"dot": pin(dot), "legacy_base": pin(arch)}, parsed


def ddr_range(address, size):
    return (type(address) is int and type(size) is int and hw.BASE <= address < 0x100000000
            and address % 8 == 0 and size > 0 and size % 8 == 0 and address + size <= 0x100000000)


def architecture(name, inputs, metadata, expected, sections):
    case = ref.CASES[name]
    comparison = {key: value for key, value in case.items() if key != "readbacks"}
    hw.require(canonical(metadata) == canonical(comparison), f"{name}: independent observation mapping mismatch")
    hw.require(set(inputs) == {"launches"} and len(inputs["launches"]) == len(case["readbacks"]),
               f"{name}: launch shape")
    word_count = 0
    known_sections = {}
    entries = []
    initial = []
    staged_data = []
    for phase, readback in zip(inputs["launches"], case["readbacks"], strict=True):
        wanted = [{"address": address, "words": count} for address, count in readback]
        hw.require(set(phase) == {"readback", "segments"} and canonical(phase["readback"]) == canonical(wanted),
                   f"{name}: invalid physical readback plan")
        loaded = {}
        entry = None
        last_end = hw.BASE
        for segment in phase["segments"]:
            hw.require(set(segment) == {"kind", "address", "hex"} and
                       segment["kind"] in {"code", "data", "page_table"}, f"{name}: segment shape")
            address, text = segment["address"], segment["hex"]
            hw.require(isinstance(text, str) and re.fullmatch(r"[0-9a-f]+", text) is not None
                       and len(text) % 16 == 0, f"{name}: segment hex")
            blob = bytes.fromhex(text)
            hw.require(ddr_range(address, len(blob)) and last_end <= address, f"{name}: overlapping or invalid load")
            last_end = address + len(blob)
            loaded.update((address + 8*i, value) for i, value in enumerate(ref.unpack(blob)))
            if segment["kind"] == "code":
                matches = [key for key, row in sections.items() if row["address"] == address
                           and len(blob) == ((row["bytes"] + 7) & ~7)
                           and not any(blob[row["bytes"]:]) and pin(blob[:row["bytes"]]) == row["sha256"]]
                hw.require(len(matches) == 1 and matches[0] not in known_sections, f"{name}: unknown executable")
                key = matches[0]
                known_sections[key] = sections[key]["sha256"]
                if address == hw.BASE:
                    entry = known_sections[key]
            if segment["kind"] == "data":
                staged_data.append((address, blob))
        hw.require(entry is not None, f"{name}: no executable at V4 boot address")
        entries.append(entry)
        seen = set()
        for address, count in readback:
            hw.require(type(count) is int and count <= 4096 and ddr_range(address, 8*count),
                       f"{name}: invalid readback range")
            for loc in range(address, address + 8*count, 8):
                hw.require(loc not in seen, f"{name}: duplicated readback address")
                seen.add(loc)
                initial.append(loaded.get(loc, ref.SENTINEL))
            word_count += count
        check_translation_fixture(name, loaded, known_sections)
    words = ref.unpack(expected)
    hw.require(word_count == len(words) and ref.SENTINEL not in words,
               f"{name}: invalid readback size or sentinel collision")
    if name not in STRESS:
        hw.require(all(left != right for left, right in zip(initial, words, strict=True)),
                   f"{name}: unstimulated observation")
    if name == "v4_cache_sort":
        data = ref.words(ref.sort_data())
        hw.require((ref.STRESS_FIRST, data) in staged_data and len(data) >= 4096
                   and ref.STRESS_FIRST // 4096 != (ref.STRESS_FIRST + len(data) - 1) // 4096
                   and sum(before != after for before, after in zip(initial[-ref.STRESS_COUNT:],
                                                                    words[-ref.STRESS_COUNT:], strict=True)) > 1,
                   f"{name}: sort must load and modify a real cross-page data array")
    elif name == "v4_vm_atomic_scan":
        src = ref.scan_data()
        split = ref.STRESS_FIRST_WORDS
        a, b = ref.words(src[:split]), ref.words(src[split:])
        hw.require((ref.STRESS_FIRST, a) in staged_data and (ref.STRESS_SPLIT, b) in staged_data
                   and len(a) + len(b) >= 4096 and ref.STRESS_FIRST + len(a) ==
                   (ref.STRESS_FIRST & ~0xFFF) + 4096 and ref.STRESS_FIRST + len(a) != ref.STRESS_SPLIT
                   and all(x != y for x, y in zip(initial[-ref.STRESS_COUNT:], words[-ref.STRESS_COUNT:], strict=True)),
                   f"{name}: scan must update every word across noncontiguous DDR pages")
    return entries, known_sections, sum(len(blob) for _, blob in staged_data)


def check_translation_fixture(name, memory, sections):
    base, leaves, pte = ref.BASE, ref.LEAVES, ref.pte
    required = {
        "v4_sv39_walk": {leaves + 0x118: pte(base + 0x27000, 0x4B),
                        leaves + 0x188: pte(base + 0x22000, 0x43), leaves + 0x190: pte(base + 0x2B000, 0xC7)},
        "v4_sv39_superpages": {base + 0x18010: pte(base, 0xCF), base + 0x19800: pte(base + 0x200000, 0xCF)},
        "v4_sfence_remap": {leaves + 0x180: pte(base + 0x30000, 0xCF),
                           leaves + 0x188: pte(base + 0x32000, 0xC7)},
        "v4_pagefault_replay": {leaves + 0x180: pte(base + 0x30000, 0xC3),
                               leaves + 0x188: pte(base + 0x31000, 0x03),
                               leaves + 0x190: pte(base + 0x32000, 0x47)},
        "v4_rvc_split_page": {leaves: pte(base + 0x20000, 0x4B),
                              leaves + 8: pte(base + 0x25000, 0x43)},
        "v4_vm_atomic_scan": {leaves + 0x120: pte(base + 0x24000, 0xC7),
                              leaves + 0x128: pte(ref.STRESS_SPLIT, 0xC7)},
    }
    if name in required:
        hw.require(memory.get(base + 0x18008) == pte(base + 0x19000, 1)
                   and memory.get(base + 0x19000) == pte(leaves, 1)
                   and all(memory.get(address) == value for address, value in required[name].items()),
                   f"{name}: fixture page-table geometry")
    if name == "v4_rvc_split_page":
        hw.require({"split_first", "split_second", "split_trap"}.issubset(sections)
                   and memory.get(base + 0x20FF8, 0) >> 48 == 0x8493
                   and (memory.get(base + 0x25000, 0) & 0xFFFF) == 0x0214,
                   f"{name}: the ADDI must physically span page offsets 4094 and 0")


def review(golden):
    from vulcan_agent.board_campaign import workload_payload, workload_vectors

    hw.require(golden.resolve(strict=True) == ROOT / GOLDEN, "use the admitted frozen oracle")
    cases = hw.vectors(golden)
    hw.require(hw.digest(golden) == "8584d85205e8cfa3d25513d11d904611c6623b3c2d789194eb5170d72c07819d",
               "frozen MAC publication changed")
    manifest_path = ROOT / BOARD
    manifest = load(manifest_path)
    cs = abi(manifest)
    plan = manifest["experiment_plan"]
    hw.require(set(plan) == {"protocol", "workload_protocol", "vectors"}
               and plan["protocol"] == "reviewed-native-v1" and plan["workload_protocol"] == PROTOCOL,
               "experiment protocol")
    order = [row["id"] for row in plan["vectors"]]
    hw.require(len(order) == 16 and set(order) == hw.CASE_IDS | set(ref.CASES)
               and tuple(order[-2:]) == STRESS, "sixteen unique vectors with both stress workloads last")
    oracle = load(ROOT / NEW_ORACLE)
    hw.require(set(oracle) == {"schema", "reference", "parents", "programs", "legacy_diagnostics", "cases"}
               and oracle["schema"] == "vulcan-black-box-vectors/v1" and set(oracle["cases"]) == set(ref.CASES)
               and canonical(oracle["parents"]) == canonical(ref.PARENTS), "independent architecture publication")
    bound(oracle["reference"], "tests/hil_v4/reference.py")
    programs = load(bound(oracle["programs"], PROGRAMS))
    hw.require(programs["schema"] == "hammer-v4-rv64-fixtures/v1" and programs["assembly"],
               "missing RV64 fixture source")
    sections = programs["sections"]
    program_hashes, legacy_diagnostics = legacy(cs, oracle, sections)
    rows = []
    envelope = []
    capabilities = set()
    executables = []
    used = {diag["section"] for diag in legacy_diagnostics.values()}
    for row in plan["vectors"]:
        name = row["id"]
        old = name in hw.CASE_IDS
        hw.require(set(row) == {"id", "input", "expected", "oracle_source", "comparison"}
                   and row["comparison"] == {"format": "bytes"}, f"{name}: vector fields")
        bound(row["oracle_source"], GOLDEN if old else NEW_ORACLE)
        stem = f"tests/{'hil' if old else 'hil_v4'}/{name}"
        document = load(bound(row["input"], f"{stem}.json"))
        raw = bound(row["expected"], f"{stem}.bin").read_bytes()
        binding = cases[name] if old else oracle["cases"][name]
        hw.require(canonical(document) == canonical({"inputs": binding["inputs"]}),
                   f"{name}: staged object differs from oracle object")
        observations = {"id": name, "input_sha256": row["input"]["sha256"], "expected_sha256": pin(raw),
                        "expected_bytes": len(raw), "oracle_sha256": row["oracle_source"]["sha256"]}
        if old:
            hw.require(raw == struct.pack("<Q", binding["expected"]["sum64"]), f"{name}: frozen gold bytes")
            observations["diagnostic"] = legacy_diagnostics[name]
            executables.append(legacy_diagnostics[name]["executable_sha256"])
        else:
            hw.require(raw == ref.expected(name) and binding["expected"] == {"output_hex": raw.hex()},
                       f"{name}: expected bytes differ from independent reference")
            metadata = {k: v for k, v in binding.items() if k not in {"inputs", "expected"}}
            entries, guest, data_bytes = architecture(name, document["inputs"], metadata, raw, sections)
            hw.require(not used.intersection(guest), f"{name}: executable section reused across vectors")
            used.update(guest)
            executables.extend(entries)
            observations.update(metadata, guest=guest, decoded_data_bytes=data_bytes)
            capabilities.update(metadata["capabilities"])
        rows.append(observations)
        envelope.append({"id": name, "inputs": document["inputs"]})

    hw.require(len(executables) == 17 and len(set(executables)) == 17 and used == set(sections)
               and len({row["input_sha256"] for row in rows}) == len(rows),
               "expected unique guest entries and inputs, including two distinct boot images")
    hw.require(capabilities == CAPABILITIES, "capability coverage incomplete")
    novelty = {}
    for parent, baseline in ref.PARENTS.items():
        observations = {row["id"]: row["novel"] for row in rows
                        if row["id"] not in baseline["vector_ids"] and row.get("novel")}
        hw.require(len(observations) >= 8, f"{parent}: fewer than eight semantic novelty witnesses")
        novelty[parent] = {**baseline, "novel": observations}
    payload = workload_payload(manifest, PROTOCOL, workload_vectors(ROOT, manifest, PROTOCOL))
    hw.require(canonical(payload) == canonical({"schema": 1, "workload_protocol": PROTOCOL,
               "runs": [{"vectors": envelope} for _ in range(3)]}), "Runtime staged workload object parity")
    return {"board_manifest_sha256": hw.digest(manifest_path), "program_sha256": program_hashes, "vectors": rows,
            "capabilities": sorted(capabilities), "novelty": novelty, "planned_comparisons": 3*len(rows),
            "staged_object_sha256": pin(canonical(payload).encode("ascii")), "hardware_access": False,
            "scope": "Offline byte/ABI staging only; Windows compile and physical execution not performed."}


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--suite", choices=["board_staging"], required=True)
    parser.add_argument("--golden", type=Path, required=True)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    path = args.report.absolute()
    hw.require(path.resolve() == path and path.is_relative_to(ROOT / "evidence") and not path.exists(),
               "choose a fresh report path within evidence/")
    result = review(args.golden)
    report = {"schema": "hammer-v4-board-staging/v1", "status": "passed", "engineering_acceptance": False,
              "oracle_sha256": hw.digest(args.golden), "results": {args.suite: result}}
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("x", encoding="utf-8") as output:
        json.dump(report, output, indent=2, allow_nan=False)
        output.write("\n")


if __name__ == "__main__":
    main()
