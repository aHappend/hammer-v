"""Independent RV64 and Bedrock pin-level verification with frozen binary rows."""

import sys
sys.dont_write_bytecode = True

import argparse
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import resource
import subprocess
import tempfile
import time

from hammer_workloads import DONE, ROW, cases, digest, oracle_args, workload, write_result

SHELL = "fpga/longspeak"
TARGET = "bedrock-longspeak-arria10"
SUITES = {"behavior": "behavior", "softshell": "softshell_integration",
          "negative-control": "negative_control"}


class Mismatch(ValueError):
    def __init__(self, kind, expected, actual, *, reached=None):
        self.witness = dict(kind=kind, expected=expected, observed=actual, reached=reached)
        super().__init__(str(self.witness))


def eq(kind, expected, actual):
    if actual != expected:
        raise Mismatch(kind, expected, actual)


class Runs:
    def __init__(self, project, suite):
        self.project = project.resolve()
        deadline = os.environ.get("VULCAN_EXECUTION_DEADLINE")
        budget = float(os.environ.get("VULCAN_PATROL_CHECK_TIMEOUT_S") or
                       {"behavior": 3600, "softshell": 1800, "negative-control": 1800}[suite])
        if deadline:
            budget = min(budget, float(deadline) - time.time())
        self.deadline = time.monotonic() + budget / 1.5
        self.cpus = len(os.sched_getaffinity(0))
        (self.project / "evidence").mkdir(exist_ok=True)
        self.work = Path(tempfile.mkdtemp(prefix=f"hammer-{suite}-", dir=self.project / "evidence"))
        manifest_path = self.project / "rtl/longspeak_sources.json"
        manifest = json.loads(manifest_path.read_text())
        eq("source schema", "vulcan-longspeak-sources/v1", manifest["schema"])
        self.rtl = [name for name in manifest["sources"] if name.endswith(".sv")]
        self.builds = []

    def remaining(self):
        remaining = self.deadline - time.monotonic()
        if remaining < 1:
            raise TimeoutError("no managed simulation budget remains after reserving headroom")
        return remaining

    def build(self, top, mutation=None):
        shell = top == "softshell_tb"
        testbench = "tests/softshell_tb.sv" if shell else "tests/core_tb.sv"
        shell_inputs = [f"{SHELL}/Types/ShellTypes.sv", f"{SHELL}/longspeak_dma_cdc.sv",
                        f"{SHELL}/SoftShell.sv"] if shell else []
        inputs = [*shell_inputs, *self.rtl, testbench]
        project = self.project
        if mutation:
            path, anchor, replacement = mutation
            project = self.work / (Path(path).stem + "-mutation")
            for name in inputs:
                target = project / name
                target.parent.mkdir(parents=True, exist_ok=True)
                source = (self.project / name).read_bytes()
                if name == path:
                    old = anchor.encode()
                    eq("mutation anchor occurrences", 1, source.count(old))
                    source = source.replace(old, replacement.encode())
                target.write_bytes(source)
        argv = [sys.executable, "-m", "vulcan_agent.vulcan_kit.simulation", "--project",
                str(project), "--top", top, "--target", TARGET, "--plusarg", "+SMOKE",
                "--timeout-s", str(self.remaining()), "--jobs", str(min(8, self.cpus))]
        if shell:
            argv += ["--define", "USE_ECC_DDR", "--vendor-lib", "altera_mf.v"]
        for name in inputs:
            argv += ["--input", name]
        command = subprocess.run(argv, capture_output=True, text=True, timeout=self.remaining())
        if not command.stdout.strip():
            raise RuntimeError(f"{top} simulator did not produce a receipt: {command.stderr}")
        report = json.loads(command.stdout)
        if command.returncode or report["status"] != "passed" or not report["inputs_current"]:
            receipt = report["receipt"]
            failures = [phase for phase in report["phases"].values() if phase["result"]["status"] != "passed"]
            last = [Path(p[stream]).read_text(errors="replace")[-2000:] for p in failures
                    for stream in ("stderr", "stdout")]
            raise RuntimeError(f"{top} compilation/smoke failed ({receipt}): {last} {command.stderr}")
        self.builds.append({"top": top, "mutated_source": mutation[0] if mutation else None,
                            "receipt": report["receipt"], "tool": report["tool"]})
        return Path(report["workspace"]) / "obj/sim"

    def execute(self, sim, name, vector=None, option=None):
        directory = self.work / name
        directory.mkdir()
        argv = [str(sim)]
        if vector is not None:
            source = directory / "stimulus.hex"
            source.write_text(vector, encoding="ascii")
            argv.append(f"+VECTOR={source}")
        if option:
            argv.append(option)
        log = directory / "simulator.log"
        with log.open("w", encoding="utf-8") as out:
            result = subprocess.run(argv, stdout=out, stderr=subprocess.STDOUT, cwd=directory,
                                    timeout=self.remaining())
        return result.returncode, log, log.read_text(encoding="utf-8", errors="replace")

    def parallel(self, run, args):
        with ThreadPoolExecutor(max_workers=min(8, self.cpus, len(args))) as executor:
            return list(executor.map(run, args))


def events(text, kind, base=16):
    return [tuple(int(field, base) for field in ln.split()[1:])
            for ln in text.splitlines() if ln.startswith(kind + " ")]


@dataclass(frozen=True)
class Scenario:
    name: str
    words: list
    initial: dict
    mode: int = 0
    frozen: bytes | None = None
    timed: bool = False
    continuation: int | None = None


def core_probe(runs, sim, scenario, iw, dw):
    from hammer_workloads import DATA
    from rv64_model import Model

    tail = 8*(dw-1)
    init = {tail: 0x11BBCCDDEEFF1288, **scenario.initial}
    probes = [0] if scenario.mode == 1 else sorted({0, 8, tail, *scenario.initial,
                                                   *([16] if scenario.timed else [])})
    model = Model(scenario.words, init, iw, dw)
    if scenario.mode == 1:
        model.step()
        model.step()
    elif scenario.mode == 3:
        for _ in range(len(scenario.words)):
            if model.pc == scenario.continuation:
                break
            model.step()
        eq("model park PC", scenario.continuation, model.pc)
        model.reservation = None
        model.program[model.pc // 4] = 0x13
        model.run()
    elif scenario.mode != 2:
        model.run()
    if scenario.frozen is not None:
        eq("independent model vs frozen row", scenario.frozen.hex(), model.output().hex())
    # Cycle watchdog limits simulated work, not host cycles/sec.
    budget = 1200 + 300*max(len(model.retired), len(scenario.words))
    vector = f"{len(scenario.words)} {len(init)} {len(probes)} {scenario.mode} {budget}\n"
    vector += "".join(f"{word:08x}\n" for word in scenario.words)
    vector += "".join(f"{addr:x} {word:016x}\n" for addr, word in init.items())
    if scenario.mode == 3:
        vector += f"{scenario.continuation}\n"
    vector += "".join(f"{addr:x}\n" for addr in probes)
    status, log, text = runs.execute(sim, scenario.name, vector)
    if status:
        raise RuntimeError(f"{scenario.name}: simulator failed ({log}): {text[-1600:]}")
    eq("completion marker count", 1, len(events(text, "CORE_DONE", 10)))
    elapsed, ld_stalls, mem_stalls, md_stalls = events(text, "CORE_DONE", 10)[0]
    eq("positive completion time", True, elapsed > 0)
    trap, retired = events(text, "TRAP"), events(text, "RET")
    data = events(text, "DATA")
    if scenario.mode == 3:
        eq("dirty cache data visible after intermediate halt", [(27,)], events(text, "PARKED_DATA"))
        retired = [row for row in retired if not (row[0] == scenario.continuation and row[2] == 0x6F)]
    if scenario.mode == 2:
        verify_interrupts(trap, retired, data, scenario.continuation)
    else:
        eq("retirement count", len(model.retired), len(retired))
        for expected, actual in zip(model.retired, retired, strict=True):
            eq("retire instruction/PC/privilege/destination", expected[:5], actual[:5])
            pc, _npc, word, _priv, reg, value = expected
            if not (scenario.timed and reg in (29, 30)) and actual[-1] != value:
                raise Mismatch("retire-register", value, actual[-1],
                               reached={"pc": pc, "instruction": word, "rd": reg, "log": str(log)})
        if scenario.mode == 1:
            eq("singleton first fault", model.traps, trap[:1])
        else:
            eq("trap sequence", model.traps, trap)
        eq("post-halt addresses", probes, [addr for addr, _ in data])
        for addr, value in data:
            if scenario.timed and addr == 16:
                eq("positive program cycle window", True, 0 < value <= elapsed)
                eq("stored cycle window matches retirement", [value], [row[-1] for row in retired
                                                                       if row[2] == 0x41DF0F33])
            else:
                eq(f"post-halt data at {addr:#x}", model.get(DATA + addr, 8), value)
        eq("AXI traffic", model.ddr_ops, events(text, "AXI"))
    record = {"id": scenario.name, "retired": len(retired), "traps": trap, "cycles_to_done": elapsed,
              "stalls": {"load_use": ld_stalls, "memory": mem_stalls, "muldiv": md_stalls},
              "axi_ops": len(events(text, "AXI")), "log": str(log)}
    if scenario.frozen is not None:
        actual = dict(data)
        output = ROW.pack(actual[0], actual[8])
        eq("measured full output vs frozen", scenario.frozen.hex(), output.hex())
        record.update(output_hex=output.hex(), output_sha256=hashlib.sha256(output).hexdigest(),
                      program_cycles=actual[16])
    return record


def verify_interrupts(traps, retired, data, continuation):
    eq("CLINT priority and precise restart", [(continuation, 1 << 63 | 3, 0, 3, 1),
                                              (continuation, 1 << 63 | 7, 0, 3, 1)], traps)
    eq("CLINT vector order", [0x10C, 0x11C],
       [r[0] for r in retired if r[0] in (0x10C, 0x11C)])
    eq("CLINT handler mcause", [1 << 63 | 3, 1 << 63 | 7],
       [r[-1] for r in retired if r[2] == 0x342023F3])
    eq("CLINT restart count", 1, sum(r[0] == continuation for r in retired))
    eq("CLINT handler results", [(0, 3), (8, 3)], data[:2])


def behavior(runs, matrix):
    from rv64_model import arithmetic, atomics, halt_resume, interrupts, privilege, seeded

    scenarios = [Scenario(c.name, workload(c.kind, c.size), {}, frozen=c.expected, timed=True)
                 for c in matrix]
    scenarios += [Scenario(name, *generator()) for name, generator in (
        ("rv64im_edges", arithmetic), ("reservation_and_signed_amo", atomics),
        ("precise_privilege_traps", privilege),
    )]
    words, continuation = interrupts()
    scenarios.append(Scenario("clint_priority", words, {}, mode=2, continuation=continuation))
    words, continuation = halt_resume()
    scenarios.append(Scenario("halt_drain_resume", words, {}, mode=3, continuation=continuation))
    scenarios += [Scenario(f"production_seed_{seed}", *seeded(seed, 65528))
                  for seed in (0x4857, 0x5632)]
    prod = runs.build("core_tb")
    records = runs.parallel(lambda case: core_probe(runs, prod, case, 16384, 8192), scenarios)
    partial = runs.build("core_partial_tb")
    reduced = [Scenario(f"partial_seed_{seed}", *seeded(seed, 416))
               for seed in (0x4857, 0x5632)]
    reduced.append(Scenario("partial_pointer_gather", workload(3, 32), {},
                            frozen=matrix[4].expected, timed=True))
    records += runs.parallel(lambda case: core_probe(runs, partial, case, 251, 53), reduced)
    single = runs.build("core_singleton_tb")
    records.append(core_probe(runs, single, Scenario("singleton", [DONE << 20 | 31 << 7 | 0x13],
                                                   {}, mode=1), 1, 1))
    return {"cases": records, "comparisons": len(matrix)}


def soft_program(runs, sim, case):
    words = workload(case.kind, case.size)
    vector = f"{len(words)} {1500+250*case.size}\n" + "".join(f"{w:08x}\n" for w in words)
    status, log, text = runs.execute(sim, case.name, vector,
                                     option="+STREAM_AND_DMA" if case.kind == 2 else None)
    if status:
        raise RuntimeError(f"{case.name}: SoftShell simulation failed ({log}): {text[-1600:]}")
    result = events(text, "SHELL_WORDS")
    eq("shell completion count", 1, len(result))
    lo, hi, cycles = result[0]
    payload = ROW.pack(lo, hi)
    eq("shell full output", case.expected.hex(), payload.hex())
    eq("positive shell cycle count", True, cycles > 0)
    writes, reads = events(text, "DDR_W"), events(text, "DDR_R")
    if case.kind == 2:
        expected = []
        bases = (1024, 1536)
        for base in bases:
            for i in range(case.size):
                line, lane = divmod(base + 8*i, 64)
                expected.append((line, 255 << lane, (7+13*i) << (8*lane)))
        cpu_writes = [(addr, mask, data) for addr, mask, data in writes if addr < 32]
        eq("CPU DDR aperture byte masks and payloads", expected, cpu_writes)
        eq("CPU DDR read addresses/geometry",
           [((base+8*i)//64, 1) for base in bases for i in range(case.size)], reads)
        eq("concurrent DMA commands", [(0, 0x8000, 128), (0, 0x8080, 128)],
           events(text, "PCIE", 10))
        dma_positions = [i for i, (addr, _, _) in enumerate(writes) if addr >= 32]
        if len(dma_positions) != 4 or dma_positions[0] == 0 or dma_positions[-1] == len(writes)-1:
            raise Mismatch("CPU/DMA progress on competing Avalon traffic",
                           "four DMA writes between CPU writes", dma_positions,
                           reached={"total_writes": len(writes), "log": str(log)})
    else:
        eq("no unintended DDR traffic", ([], []), (writes, reads))
    return {"id": case.name, "output_hex": payload.hex(), "program_cycles": cycles,
            "output_sha256": hashlib.sha256(payload).hexdigest(), "log": str(log),
            "ddr_read_commands": len(reads), "ddr_write_beats": len(writes)}


def softshell(runs, matrix):
    sim = runs.build("softshell_tb")
    records = runs.parallel(lambda case: soft_program(runs, sim, case), matrix)
    status, log, text = runs.execute(sim, "transport", option="+TRANSPORT")
    if status:
        raise RuntimeError(f"transport failed ({log}): {text[-2400:]}")
    flags = ["INBOUND_OBSERVED", "OUTBOUND_OBSERVED", "EARLY_COMPLETION_RETIRED",
             "PCIE_RESET_RETIRED", "DDR_RESET_RECOVERED"]
    eq("reached all transport scenarios", flags, [s for s in text.splitlines() if s in flags])
    counts = events(text, "SHELL_TRANSPORT_DONE", 10)
    eq("transport completion count", 1, len(counts))
    return {"cases": records, "comparisons": len(matrix),
            "transport": {"coverage": flags, "accepted_requests": events(text, "PCIE", 10),
                          "counts": counts[0], "log": str(log)}}


def negative(runs, matrix):
    records = []
    for label, ix, source, anchor, replacement, opcode, funct in (
        ("arithmetic", 2, "rtl/hammer_v2_muldiv.sv",
         "result <= final_result;", "result <= final_result ^ 64'h1;", 0x33, 1),
        ("sc", 5, "rtl/hammer_v2_atomic.sv",
         "result_q <= 64'd1;", "result_q <= 64'd0;", 0x2F, 3),
    ):
        sim = runs.build("core_tb", (source, anchor, replacement))
        case = matrix[ix]
        try:
            core_probe(runs, sim, Scenario(f"{label}_mutant", workload(case.kind, case.size), {},
                                          frozen=case.expected, timed=True), 16384, 8192)
        except Mismatch as error:
            w = error.witness
            reached = w["reached"]
            if w["kind"] != "retire-register" or reached is None:
                raise
            insn = reached["instruction"]
            eq(f"{label} mutated instruction reached",
               (opcode, funct), (insn & 127, insn >> (25 if opcode == 0x33 else 27)))
            records.append({"id": label, **w})
        else:
            raise ValueError(f"{label} mutation did not change observable behavior")
    sim = runs.build("softshell_tb", ("rtl/hammer_bedrock_ddr.sv",
                     "second ? native_mask[127:64] : native_mask[63:0];",
                     "second ? native_mask[127:64] : (native_mask[63:0] | 64'h1);"))
    status, log, text = runs.execute(sim, "lane_mutant", option="+TRANSPORT")
    witness = next((ln for ln in text.splitlines() if "SEMANTIC_DMA_LANE" in ln), None)
    if not status or not witness or len(events(text, "DDR_W")) != 4:
        raise ValueError(f"DDR lane mutation did not reach a semantic comparison ({log}): {text[-1600:]}")
    records.append({"id": "avalon_byte_lane", "witness": witness, "log": str(log)})
    return {"negative_controls": records}


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--suite", choices=SUITES)
    oracle_args(parser)
    args = parser.parse_args()
    project = Path(__file__).resolve().parent.parent
    matrix = cases(args.golden, args.oracle_input)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    for suite in ([args.suite] if args.suite else SUITES):
        runs = Runs(project, suite)
        print(f"{suite}: simulator artifacts {runs.work}", flush=True)
        run = {"behavior": behavior, "softshell": softshell, "negative-control": negative}[suite]
        record = run(runs, matrix)
        record.update(passed=True, schema="hammer-verification/v1", suite=suite, builds=runs.builds,
                      golden_sha256=digest(args.golden), stimulus_sha256=digest(args.oracle_input))
        write_result(project / "evidence" / f"{SUITES[suite]}.json", record)
        print(f"{suite}: compared all required results")


if __name__ == "__main__":
    main()
