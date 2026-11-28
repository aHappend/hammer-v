#!/usr/bin/env python3
"""Admitted Hammer-V4 checks. Never opens a board."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import hammer_workload as hw


ROOT = Path.cwd()
GOLDEN = Path("tests/hammer_v4_oracle.json")
TARGET = "bedrock-longspeak-arria10"
SUITES = ("behavior", "softshell", "negative_controls", "matched_cpu", "board_staging")
LIMITS = dict(zip(SUITES, (5400, 3600, 3600, 2400, 1200)))
SHELL_SOURCES = (
    "fpga/longspeak/Types/ShellTypes.sv",
    "fpga/longspeak/SoftShell.sv",
    "fpga/longspeak/longspeak_dma_cdc.sv",
)


class Budget:
    def __init__(self, limit):
        relative = float(os.environ.get("VULCAN_PATROL_CHECK_TIMEOUT_S") or limit)
        absolute = float(os.environ.get("VULCAN_EXECUTION_DEADLINE") or (time.time() + limit))
        self.deadline = time.monotonic() + min(relative, absolute - time.time(), limit)

    def remaining(self):
        return max(0, self.deadline - time.monotonic())

    def timeout(self, headroom=1.5):
        safe = self.remaining() / headroom
        hw.require(safe >= 1, "Runtime deadline cannot accommodate another process")
        return safe


def command(argv, cwd, budget):
    p = subprocess.run(argv, cwd=cwd, timeout=budget.timeout(), check=False,
                       text=True, capture_output=True)
    return p


def checked(argv, cwd, budget):
    p = command(argv, cwd, budget)
    hw.require(p.returncode == 0, f"{argv[0]} exited {p.returncode}\n{p.stdout}\n{p.stderr}")
    return p.stdout


# The simulator CLI drives Verilator's generated main. A generated DPI bridge
# gives the C++ peers a portable pin-level interface to that executable.
COMMON_IN = (
    ("clk", 1), ("reset", 1), ("reg_read", 1), ("reg_write", 1),
    ("reg_addr", 18), ("reg_wdata", 64),
    ("ddr_clk", 1), ("ddr_reset", 1), ("amm_ready", 1),
    ("amm_readdata", 512), ("amm_readdatavalid", 1),
)
COMMON_OUT = (
    ("reg_rdata", 64), ("reg_rvalid", 1), ("role_id", 32), ("role_version", 32),
    ("role_status", 32), ("amm_read", 1), ("amm_write", 1), ("amm_address", 26),
    ("amm_writedata", 512), ("amm_burstcount", 7), ("amm_byteenable", 64),
)
ROLE_IN = (
    ("dma_cmd_ready", 1), ("dma_cpl_valid", 1), ("dma_cpl_error", 1), ("dma_abort", 1),
    ("dma_tx_ready", 1), ("dma_rx_valid", 1), ("dma_rx_last", 1), ("dma_rx_data", 128),
    ("dma_rx_keep", 16),
)
ROLE_OUT = (
    ("dma_cmd_valid", 1), ("dma_cmd_write", 1), ("dma_cmd_addr", 64), ("dma_cmd_bytes", 26),
    ("dma_cpl_ready", 1), ("dma_tx_valid", 1), ("dma_tx_last", 1), ("dma_tx_data", 128),
    ("dma_tx_keep", 16), ("dma_rx_ready", 1),
)
SHELL_IN = (
    ("pcieA_clk", 1), ("pcieA_rst", 1), ("pcieA_rdack_in", 1), ("pcieA_rddata_in", 256),
    ("pcieA_rddata_wren_in", 1), ("pcieA_wrack_in", 1), ("pcieA_wrdata_rden_in", 1),
    ("pcieA_wrdone_in", 1), ("aslregB_read_in", 1),
)
SHELL_OUT = (
    ("pcieA_rdreq_out", 1), ("pcieA_rdaddr_out", 64), ("pcieA_rdbytes_out", 26),
    ("pcieA_rddata_afull_out", 1), ("pcieA_wrreq_out", 1), ("pcieA_wraddr_out", 64),
    ("pcieA_wrbytes_out", 26), ("pcieA_wrdata_out", 256), ("aslregB_rddata_out", 64),
    ("aslregB_rdvalid_out", 1), ("asl_id_out", 32), ("asl_version_out", 32),
    ("ammB_read_out", 1), ("ammB_write_out", 1), ("pcieB_rdreq_out", 1),
    ("pcieB_wrreq_out", 1),
)
AXI_IN = (
    ("axi_awaddr", 64), ("axi_awvalid", 1), ("axi_wdata", 64), ("axi_wstrb", 8),
    ("axi_wvalid", 1), ("axi_bready", 1), ("axi_arvalid", 1), ("axi_req_ready", 1),
    ("axi_rsp_valid", 1),
)
AXI_OUT = (
    ("axi_awready", 1), ("axi_wready", 1), ("axi_bvalid", 1), ("axi_bresp", 2),
    ("axi_arready", 1), ("axi_req_valid", 1), ("axi_req_write", 1),
    ("axi_req_address", 26), ("axi_req_writedata", 512), ("axi_req_byteenable", 64),
)

SHELL_PINS = dict(zip(
    (name for name, _ in COMMON_IN + COMMON_OUT),
    """clk_100 rst_100 aslregA_read_in aslregA_write_in aslregA_addr_in aslregA_wrdata_in
    ammA_clk ammA_rst ammA_ready_in ammA_readdata_in ammA_readdatavalid_in
    aslregA_rddata_out aslregA_rdvalid_out role_id_out role_version_out role_status_out
    ammA_read_out ammA_write_out ammA_address_out ammA_writedata_out ammA_burstcount_out
    ammA_byteenable_out""".split(), strict=True))

SHELL_TIES = dict.fromkeys("""
    pcie_refclk nic_refclk tor_refclk aslregB_write_in aslregB_addr_in aslregB_wrdata_in
    shellreg_rddata_in shellreg_rdvalid_in asl_network_active_in nic_clk tor_clk
    nic_rx_in tor_rx_in nic_rx_valid_in nic_rx_error_in nic_rx_fcs_error_in nic_rx_fcs_valid_in
    tor_rx_valid_in tor_rx_error_in tor_rx_fcs_error_in tor_rx_fcs_valid_in nic_tx_ready_in tor_tx_ready_in
    ammB_clk ammB_ready_in ammB_readdata_in ammB_readdatavalid_in pcieB_clk
    pcieA_intack_in pcieB_intack_in pcieA_intmax_in pcieB_intmax_in
    pcieA_intaux_read_in pcieB_intaux_read_in pcieB_wrack_in pcieB_wrdata_rden_in
    pcieB_wrdone_in pcieB_rdack_in pcieB_rddata_in pcieB_rddata_wren_in
    """.split(), "'0")
SHELL_TIES.update(dict.fromkeys("pcie_pinrst_n nic_rst tor_rst ammB_rst pcieB_rst".split(), "'1"))


def pin_layout(pins):
    layout, start = [], 0
    for name, bits in pins:
        words = (bits + 31) // 32
        layout.append((name, bits, words, start))
        start += words
    return layout, start


def wrapper(shell, params, split):
    ins, ni = pin_layout(COMMON_IN + (SHELL_IN if shell else ROLE_IN) + (AXI_IN if split else ()))
    outs, no = pin_layout(COMMON_OUT + (SHELL_OUT if shell else ROLE_OUT) + (AXI_OUT if split else ()))
    sv = [f"""module hammer_tb;
    bit [{ni*32-1}:0] drive;
    bit [{ni*32-1}:0] pending;
    wire [{no*32-1}:0] observe;
    string scenario;
    int ended;
    import "DPI-C" function int hammer_step(input string scenario,
        input bit [{no*32-1}:0] snapshot, output bit [{ni*32-1}:0] next_drive);
    """.strip()]
    ports = dict(SHELL_TIES) if shell else {}
    aux = {name: "'0" for name in ("araddr", "rready", "rsp_data")}
    aux.update(wlast="'1", online="'1", clk="drive[0]", rst_n="!drive[32]")
    for name, bits, _, at in ins:
        pin = f"drive[{at*32} +: {bits}]"
        if name.startswith("axi_"):
            aux[name[4:]] = pin
        else:
            ports[SHELL_PINS.get(name, name) if shell else name] = pin
    for name, bits, words, at in outs:
        sv.append(f"wire [{bits-1}:0] {name};")
        sv.append(f"assign observe[{at*32} +: {words*32}] = {words*32}'({name});")
        if name.startswith("axi_"):
            aux[name[4:]] = name
        else:
            ports[SHELL_PINS.get(name, name) if shell else name] = name
    override = " #(" + ", ".join(f".{k}({v})" for k, v in params.items()) + ")" if params else ""
    top = "SoftShell" if shell else "vulcan_role"
    sv.append(top + override + " dut (\n" + ",\n".join(f".{k}({v})" for k, v in ports.items()) + ");")
    if split:
        sv.append("hammer_bedrock_axi independent_channels (\n" +
                  ",\n".join(f".{k}({v})" for k, v in aux.items()) + ");")
    sv.append("""
    initial begin
        if (!$value$plusargs("case=%s", scenario)) $fatal(1, "missing +case");
        if (scenario != "prepare") begin
            #1;
            while (ended == 0) begin
                ended = hammer_step(scenario, observe, pending);
                drive = pending;
                #1;
            end
        end
        $finish;
    end
endmodule
""")
    cpp = [CPP_INCLUDES]
    for kind, layout, count, source in (
        ("Drive", ins, ni, False), ("Observe", outs, no, True),
    ):
        cpp.append(f"struct {kind} {{")
        for name, _, words, _ in layout:
            typ = ("uint32_t" if words == 1 else "uint64_t" if words == 2 else
                   f"std::array<uint32_t,{words}>")
            cpp.append(f"{typ} {name}{{}};")
        cpp.append(f"void {'read(const' if source else 'write('} uint32_t* p) "
                   + ("{" if source else "const {"))
        cpp.append(f"static_assert({count} > 0, \"pin layout\");")
        for name, _, words, at in layout:
            if source and words == 1:
                cpp.append(f"{name} = p[{at}];")
            elif source and words == 2:
                cpp.append(f"{name} = p[{at}] | (uint64_t(p[{at+1}]) << 32);")
            elif source:
                cpp.append(f"std::copy_n(p + {at}, {words}, {name}.begin());")
            elif words <= 2:
                cpp.append(f"p[{at}] = uint32_t({name});")
                if words == 2:
                    cpp.append(f"p[{at+1}] = uint32_t({name} >> 32);")
            else:
                cpp.append(f"std::copy({name}.begin(), {name}.end(), p + {at});")
        cpp.append("}\n};")
    cpp.append("#define HAMMER_SHELL 1" if shell else "#define HAMMER_SHELL 0")
    cpp.append("#define HAMMER_SPLIT_AXI 1" if split else "#define HAMMER_SPLIT_AXI 0")
    cpp.append(CPP_BRIDGE)
    return "\n".join(sv), "\n".join(cpp)


CPP_INCLUDES = r"""
#pragma once
#include "svdpi.h"
#include <algorithm>
#include <array>
#include <condition_variable>
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <map>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
"""

CPP_BRIDGE = r"""
using U64 = uint64_t;
using Line = std::array<uint32_t,16>;
static constexpr U64 base = 0x80000000, result = base + 0x10400;
static constexpr U64 magic = 0x48414d4d45525634, identity = 0x0002000000024859;
static constexpr unsigned liveness_cycles = 1u << 18;

struct Failure : std::runtime_error {
    std::string code;
    Failure(std::string c, std::string message) : std::runtime_error(message), code(c) {}
};

static void check(bool valid, const char* code, const std::string& message) {
    if (!valid) throw Failure(code, message);
}

static std::string hex(U64 word) {
    std::ostringstream s;
    s << "0x" << std::hex << word;
    return s.str();
}

struct Link {
    Drive in;
    Observe out;
    std::mutex guard;
    std::condition_variable cv;
    bool requested = false, delivered = false, done = false;
    int status = 0;
    std::thread driver;

    void step() {
        std::unique_lock<std::mutex> lock(guard);
        requested = true;
        cv.notify_one();
        cv.wait(lock, [&]{ return delivered; });
        delivered = false;
    }
};

static void run_case(const std::string&, Link&);

extern "C" int hammer_step(const char* name, const svBitVecVal* snapshot, svBitVecVal* next) {
    static Link link;
    std::unique_lock<std::mutex> lock(link.guard);
    link.out.read(snapshot);
    if (!link.driver.joinable()) {
        link.driver = std::thread([name = std::string(name)] {
            try {
                run_case(name, link);
                std::cout << "PASS " << name << std::endl;
            } catch (const Failure& e) {
                link.status = 42;
                std::cout << "FAIL " << e.code << " " << e.what() << std::endl;
            } catch (const std::exception& e) {
                link.status = 43;
                std::cout << "HARNESS " << e.what() << std::endl;
            }
            std::lock_guard<std::mutex> guard(link.guard);
            link.done = true;
            link.cv.notify_one();
        });
    } else {
        link.delivered = true;
        link.cv.notify_one();
    }
    link.cv.wait(lock, [&]{ return link.requested || link.done; });
    if (link.done) {
        lock.unlock();
        link.driver.join();
        if (link.status) std::exit(link.status);
        return 1;
    }
    link.in.write(next);
    link.requested = false;
    return 0;
}

struct Ddr {
    std::map<unsigned,Line> memory;
    std::deque<std::pair<U64, Line>> responses;
    bool hold_ready = false, hold_response = false, stalled = false, corrupt = false;
    U64 ticks = 0, reads = 0, writes = 0, beats = 0, bursts = 0, stalls = 0, delay = 0;
    Observe old;

    void fall(Link& l) {
        auto& i = l.in;
        i.amm_ready = !i.ddr_reset && !hold_ready && (ticks % 7 >= 3);
        i.amm_readdatavalid = !i.ddr_reset && !hold_response && !responses.empty() &&
                            responses.front().first <= ticks;
        i.amm_readdata = i.amm_readdatavalid ? responses.front().second : Line{};
    }

    void rise(Link& l) {
        const auto& i = l.in;
        const auto& o = l.out;
        ++ticks;
        if (i.ddr_reset) {
            stalled = false;
            responses.clear();
            return;
        }
        check(!(o.amm_read && o.amm_write), "DDR_PROTOCOL", "simultaneous native read and write");
        if (stalled)
            check(o.amm_read == old.amm_read && o.amm_write == old.amm_write &&
                  o.amm_address == old.amm_address && o.amm_burstcount == old.amm_burstcount &&
                  o.amm_byteenable == old.amm_byteenable && o.amm_writedata == old.amm_writedata,
                  "DDR_STALL", "native request did not stay stable through ready stall");
        stalled = (o.amm_read || o.amm_write) && !i.amm_ready;
        if (stalled) { old = o; ++stalls; }
        if (i.amm_readdatavalid) {
            check(!responses.empty(), "DDR_MODEL", "unscheduled delayed native beat");
            responses.pop_front();
            ++beats;
        }
        if (!i.amm_ready || !(o.amm_read || o.amm_write)) return;
        const unsigned addr = o.amm_address, n = o.amm_burstcount;
        check(n && addr + n <= (1u << 25), "DDR_ADDRESS", "native geometry/aperture");
        if (o.amm_read) {
            check(responses.empty() && n <= 2 && o.amm_byteenable == ~U64(0),
                  "DDR_PROTOCOL", "read burst/mask or outstanding transaction");
            ++reads;
            bursts += n > 1;
            for (unsigned j = 0; j < n; ++j)
                responses.emplace_back(ticks + 5 + delay + 3*j, memory[addr+j]);
        } else {
            check(n == 1 && o.amm_byteenable, "DDR_PROTOCOL", "write burst or empty mask");
            ++writes;
            for (unsigned j = 0; j < 64; ++j) {
                if (!(o.amm_byteenable & (U64(1) << j))) continue;
                unsigned k = j >> 2, shift = 8*(j & 3), mask = 255u << shift;
                auto& w = memory[addr][k];
                w = (w & ~mask) | (o.amm_writedata[k] & mask);
            }
        }
    }

    U64 word(U64 address) const {
        const auto it = memory.find((address-base) >> 6);
        if (it == memory.end()) return 0;
        const auto& line = it->second;
        const unsigned off = ((address-base) & 63) >> 2;
        return U64(line[off]) | (U64(line[off+1]) << 32);
    }
};

struct Bench {
    Link& l;
    Drive& i;
    const Observe& o;
    Ddr ddr;
    U64 role_edges = 0, role_next = 5, ddr_next = 9;
#if HAMMER_SHELL
    U64 pcie_edges = 0, pcie_next = 15;
#endif

    Bench(Link& link) : l(link), i(link.in), o(link.out) {}

    void settle() { l.step(); }

    void event() {
        U64 when = std::min(role_next, ddr_next);
#if HAMMER_SHELL
        when = std::min(when, pcie_next);
#endif
        if (ddr_next == when) {
            if (i.ddr_clk) ddr.fall(l); else ddr.rise(l);
            i.ddr_clk ^= 1;
            ddr_next += 7;
        }
#if HAMMER_SHELL
        if (pcie_next == when) {
            i.pcieA_clk ^= 1;
            pcie_edges += i.pcieA_clk;
            pcie_next += 11;
        }
#endif
        if (role_next == when) {
            i.clk ^= 1;
            role_edges += i.clk;
            role_next += 5;
        }
        settle();
    }

    void ticks(unsigned n = 1) {
        const U64 end = role_edges + n;
        while (role_edges < end) event();
    }

#if HAMMER_SHELL
    void pcie_tick() {
        const U64 end = pcie_edges + 1;
        while (pcie_edges < end) event();
    }
#endif

    void reset() {
        i.reset = i.ddr_reset = 1;
#if HAMMER_SHELL
        i.pcieA_rst = 1;
#endif
        i.reg_read = 1;
        settle();
        ticks(8);
        check(!o.reg_rvalid, "SOFTREG_RESET", "read valid during reset");
        i.reg_read = 0;
        i.reset = i.ddr_reset = 0;
#if HAMMER_SHELL
        i.pcieA_rst = 0;
#endif
        settle();
        ticks(4);
    }

    U64 read(unsigned index) {
        i.reg_addr = index;
        i.reg_read = 1;
        settle();
        check(!o.reg_rvalid, "SOFTREG_TIMING", "valid before registered read");
        ticks();
        check(o.reg_rvalid, "SOFTREG_TIMING", "missing registered read valid: index " +
              hex(index) + " at role edge " + std::to_string(role_edges));
        U64 word = o.reg_rdata;
        i.reg_read = 0;
        settle();
        check(o.reg_rvalid && word == o.reg_rdata, "SOFTREG_TIMING", "response not held to edge");
        ticks();
        check(!o.reg_rvalid, "SOFTREG_TIMING", "valid did not drop after idle edge");
        return word;
    }

    void write(unsigned index, U64 word) {
        i.reg_addr = index;
        i.reg_wdata = word;
        i.reg_write = 1;
        settle();
        ticks();
        i.reg_write = 0;
        settle();
    }

    void abi() {
        check(read(0) == magic && read(1) == identity && o.role_id == uint32_t(identity) &&
              o.role_version == uint32_t(identity >> 32), "SOFTREG_ABI", "identity");
        check(read(0x30000) == 0 && read(0x30001) == 0 && read(0x3ffff) == 0,
              "SOFTREG_ALIAS", "unmapped high address aliases");
        check(read(0x20001) == 65536 && read(0x20002) == 64, "SOFTREG_ABI", "high-word ABI");
    }

    void boot() {
        for (unsigned n = 0; n < liveness_cycles; ++n) {
            U64 flags = read(33);
            check(!(flags & 2), "BOOT_ERROR", "boot loader reported an error");
            if (flags & 1) {
                check(read(3) & 1, "BOOT_STATE", "hart not halted after boot");
                ticks(20); // native reset/CDC rendezvous, independent of boot configuration
                return;
            }
        }
        throw Failure("LIVENESS", "boot did not become ready");
    }

    void complete(U64 seq) {
        for (unsigned n = 0; n < liveness_cycles; ++n) {
            U64 status = read(3);
            check(!(status & 16), "ROLE_ERROR", "unexpected sticky status " + hex(status));
            U64 now = read(25);
            if (now == seq + 1) return;
            check(now == seq, "SEQ", "duplicate or stale completion epoch");
        }
        throw Failure("LIVENESS", "command did not complete");
    }

    void clear() {
        U64 seq = read(25);
        write(2, 8);
        complete(seq);
        check(!(read(3) & 24), "STICKY", "clear did not clear done/error flags");
    }

    void expect_error(U64 seq, unsigned code) {
        U64 status = read(3);
        check((status & 16) && ((status >> 8) & 255) == code && read(25) == seq,
              "REJECTION", "wrong status, or failed command reported success: " + hex(status));
    }

    void ctrl(unsigned op) {
        U64 seq = read(25);
        write(2, op);
        complete(seq);
    }

    U64 host(U64 address, U64 word, unsigned descriptor) {
        U64 seq = read(25);
        write(4, address);
        write(5, word);
        write(6, descriptor);
        write(7, 1);
        complete(seq);
        return read(8);
    }

    void ext_write(U64 address, U64 word) {
        U64 seq = read(25);
        write(26, address);
        write(27, word);
        write(28, 2);
        complete(seq);
    }

    U64 ext_read(U64 address) {
        U64 seq = read(25);
        write(26, address);
        write(28, 1);
        complete(seq);
        return read(29);
    }

    U64 debug(unsigned idx) {
        write(9, idx);
        return read(10);
    }

    void dma_desc(U64 host, U64 offset, unsigned bytes) {
        write(17, host);
        write(18, offset);
        write(19, bytes);
    }

    template<class Predicate>
    void await(Predicate predicate, const char* why) {
        for (unsigned n = 0; n < liveness_cycles; ++n) {
            if (predicate()) return;
            ticks();
        }
        throw Failure("LIVENESS", why);
    }

    void load_fixture(const std::string& name, U64& expected) {
        std::ifstream f("stim/" + name + ".txt");
        check(bool(f >> std::hex >> expected), "FIXTURE", "cannot read fixture " + name);
        U64 addr, value;
        while (f >> addr) {
            check(bool(f >> value), "FIXTURE", "incomplete fixture pair");
            ext_write(addr, value);
        }
        check(f.eof(), "FIXTURE", "invalid fixture word");
    }

    void guest(const std::string& name, bool arch) {
        reset();
        abi();
        boot();
        U64 expected;
        load_fixture(name, expected);
        const U64 from = read(14);
        ctrl(1);
        const U64 wanted = arch ? 0x6a5 : 0x5a5;
        write(9, 31);
        U64 marker = 0;
        await([&]{
            marker = read(10);
            return marker == wanted || marker == 0x6e1 || marker == 0x6e2;
        }, "guest did not signal retirement");
        ctrl(2);
        const U64 pc = read(11), cause = read(12), tval = read(13);
        check(marker == wanted, "ARCH_GUEST", "guest rejected: marker " + hex(marker) +
              " last trap " + hex(pc) + "/" + hex(cause) + "/" + hex(tval) +
              " x7=" + hex(debug(7)) + " x8=" + hex(debug(8)) + " x27=" + hex(debug(27)));
        check(read(14) > from, "RETIREMENT", "no architectural retirement");
        if (arch) {
            check(cause == 8 && tval == 0 && pc >= 0x40001000 && pc < 0x40002000 &&
                  debug(22) == 0x8000000000000003ULL && debug(27) == 3 &&
                  ext_read(base + 0x12000) == expected, "ARCH_SIGNATURE",
                  "Sv39/M/S/U, delegated fault, interrupt or atomic signature");
        } else {
            const U64 observed = ext_read(result);
            check(observed == expected, "DOT_RESULT", "expected " + hex(expected) +
                  ", observed " + hex(observed));
            const U64 cycles = ext_read(result+8);
            check(cycles > 0 && read(15) >= cycles, "GUEST_CYCLES", "missing compute cycles");
            check(ext_read(result+24) == 0 && ext_read(result+32) == 0x87e00000,
                  "TRAMPOLINE", "incorrect a0/a1 at the external entrypoint");
            check(pc == 0 && cause == 0 && tval == 0, "GUEST_TRAP", "unexpected guest trap");
            std::cout << "METRIC cycles " << cycles << "\nMETRIC sum64 " << observed << '\n';
        }
        check(ddr.reads && ddr.writes && ddr.stalls && ddr.bursts && ddr.beats >= ddr.reads,
              "DDR_COVERAGE", "guest did not exercise delayed/stalled DDR traffic and bursts");
    }

    void metrics() const {
        std::cout << "METRIC role_cycles " << role_edges << "\nMETRIC ddr_reads " << ddr.reads
                  << "\nMETRIC ddr_writes " << ddr.writes << "\nMETRIC ddr_stall_edges " << ddr.stalls
                  << "\nMETRIC ddr_beats " << ddr.beats << "\nMETRIC ddr_bursts " << ddr.bursts << '\n';
    }
};
"""


def fixture(path, expected, pairs):
    with path.open("x", encoding="ascii") as f:
        f.write(f"{expected:x}\n")
        for addr, word in pairs:
            f.write(f"{addr:x} {word:x}\n")


def program_at(address, program):
    return [(address + 8*i, w) for i, w in enumerate(hw.instructions(program))]


def write_fixtures(stim, cases, names):
    for name in names:
        if name.startswith("dot_"):
            row = cases[name.removeprefix("dot_")]
            a, b = hw.arrays(row["inputs"])
            pairs = program_at(hw.BASE, hw.dot_program())
            pairs += [(hw.ARRAY_A + 8*i, w) for i, w in enumerate(a)]
            pairs += [(hw.ARRAY_B + 8*i, w) for i, w in enumerate(b)]
            pairs += [(hw.RESULT + 8*i, 0xD5D5D5D5D5D5D5D5) for i in range(5)]
            fixture(stim / f"{name}.txt", row["expected"]["sum64"], pairs)
        if name == "architecture":
            fixture(stim / "architecture.txt", 77,
                    program_at(hw.BASE, hw.architecture_program()) + list(hw.page_tables()))


NEGATIVES = {
    "ddr_lane": ("ddr_lanes", "DDR_LANE", "rtl/hammer_bedrock_axi.sv",
                 "wire [2:0] lane = addr_q[5:3];", "wire [2:0] lane = addr_q[5:3] ^ 3'd1;"),
    "sum_corruption": ("dot_ascending", "DOT_RESULT", "rtl/Role_HammerV4.sv",
                       "last_external_data <= coh_words[63:0];",
                       "last_external_data <= coh_words[63:0] ^"
                       " (external_addr_q == 64'h80010400 ? 64'd1 : 64'd0);"),
    "lost_abort_credit": ("dma_faults", "DMA_ABORT_CREDIT", "rtl/hammer_bedrock_dma.sv",
                          "assign dma_cpl_ready = 1'b1;", "assign dma_cpl_ready = !dma_abort;"),
}


def run_sim_case(receipt, name, budget, expected_failure=None):
    work = Path(receipt["workspace"])
    argv = [str(work / "obj/sim"), f"+case={name}"]
    log = work / f"case-{name}.log"
    start = time.monotonic()
    try:
        p = command(argv, work, budget)
    except subprocess.TimeoutExpired as e:
        with log.open("xb") as f:
            f.write(f"{argv!r}\ntimeout={e.timeout}\n".encode())
            f.write(e.stdout or b"")
            f.write(e.stderr or b"")
        raise ValueError(f"{name}: simulator timeout; partial witness {log}") from e
    elapsed = time.monotonic() - start
    with log.open("x", encoding="utf-8") as f:
        f.write(f"{argv!r}\nexit={p.returncode}\n{p.stdout}\n{p.stderr}")
    markers = re.findall(r"^((?:PASS|FAIL|HARNESS) .+)$", p.stdout, re.M)
    if expected_failure:
        ok = (p.returncode == 42 and len(markers) == 1 and
              markers[0].startswith(f"FAIL {expected_failure} "))
    else:
        ok = p.returncode == 0 and markers == [f"PASS {name}"]
    hw.require(ok, f"{name}: wrong result/exit {p.returncode}\n{p.stdout}\n{p.stderr}\nworkspace {work}")
    metrics = {k: int(v) for k, v in re.findall(r"^METRIC (\w+) (\d+)$", p.stdout, re.M)}
    return {"case": name, "assertion": markers[0], "exit_code": p.returncode,
            "elapsed_s": round(elapsed, 6), "metrics": metrics}


def sim_group(scratch, label, cases, names, budget, *, shell=False, params=None, negative=None,
              allocation=None, jobs=None):
    outer = scratch / label
    outer.mkdir()
    stim = outer / "stim"
    stim.mkdir()
    sv, cpp = wrapper(shell, params, "axi_split" in names)
    (stim / "hammer_tb.sv").write_text(sv, encoding="ascii")
    write_fixtures(stim, cases, names)
    manifest = json.loads((ROOT / "rtl/longspeak_sources.json").read_bytes())
    hw.require(manifest["schema"] == "vulcan-longspeak-sources/v1", "invalid source manifest")
    rtl = [Path(p) for p in manifest["sources"]]
    hw.require(all(p.is_relative_to("rtl") and ".." not in p.parts and
                   p.suffix in {".sv", ".v", ".sdc"} for p in rtl) and
               {Path("rtl/vulcan_role.sv"), Path("rtl/vulcan_role.sdc")}.issubset(rtl),
               "invalid or incomplete RTL source paths")
    sources = list(SHELL_SOURCES if shell else ())
    sources += [p.as_posix() for p in rtl if p.suffix != ".sdc"]
    bench_dir = "tests/shell" if shell else "tests/rtl"
    sources += [str(p.relative_to(ROOT)) for p in sorted((ROOT / bench_dir).glob("*.cpp"))]
    original = None
    for src in sources:
        dest = outer / src
        dest.parent.mkdir(parents=True, exist_ok=True)
        if negative and src == negative[2]:
            text = (ROOT / src).read_text(encoding="utf-8")
            hw.require(text.count(negative[3]) == 1, f"mutation anchor changed: {src}")
            original = {"path": src, "original_sha256": hw.digest(ROOT / src)}
            dest.write_text(text.replace(negative[3], negative[4], 1), encoding="utf-8")
            original["mutant_sha256"] = hw.digest(dest)
        else:
            shutil.copyfile(ROOT / src, dest)
    if negative:
        hw.require(original is not None, "mutation source not in compile closure")
    header = f"{bench_dir}/hammer_bridge.hpp"
    (outer / header).write_text(cpp, encoding="ascii")
    sources.append(header)
    sources += [str(p.relative_to(outer)) for p in sorted(stim.iterdir())]
    allocation = allocation or max(1, len(os.sched_getaffinity(0)))
    argv = [sys.executable, "-m", "vulcan_agent.vulcan_kit.simulation", "--project", str(outer),
            "--top", "hammer_tb", "--target", TARGET, "--jobs", str(jobs or min(8, allocation)),
            "--timeout-s", str(budget.timeout(2)), "--plusarg", "+case=prepare"]
    if shell:
        argv += ["--define", "USE_ECC_DDR", "--vendor-lib", "altera_mf.v"]
    for src in sources:
        argv += ["--input", src]
    p = command(argv, outer, budget)
    hw.require(p.stdout.strip(), f"simulator wrapper could not produce a receipt: {p.stderr}")
    receipt = json.loads(p.stdout)
    if p.returncode or receipt["status"] != "passed":
        build = receipt["phases"]["build"]
        log = Path(build["stderr"]).read_text(errors="replace").splitlines()
        errors = [line for line in log if "error:" in line.lower() or line.startswith("%Error")]
        raise ValueError(f"{label}: Verilator did not prepare executable: "
                         f"{errors[-15:] or log[-15:]}; receipt {receipt['receipt']}")
    hw.require(receipt["inputs_current"], f"{label}: build input changed during simulation")
    with ThreadPoolExecutor(max_workers=min(len(names), allocation)) as pool:
        pending = [pool.submit(run_sim_case, receipt, name, budget,
                               negative[1] if negative else None) for name in names]
        results = [job.result() for job in pending]
    return {"configuration": label, "parameters": params or {}, "tool": receipt["tool"],
            "inputs": receipt["input_sha256"], "simulator_receipt": receipt["receipt"],
            "expected_negative": original, "cases": results}


def functional(scratch, suite, cases, budget):
    dots = tuple(f"dot_{name}" for name in sorted(cases))
    if suite == "softshell":
        return [sim_group(scratch, "ecc-shell", cases, (*dots, "shell_dma", "shell_reset"),
                          budget, shell=True)]
    if suite == "negative_controls":
        groups = [(label, (item[0],), {}, item) for label, item in NEGATIVES.items()]
    else:
        groups = [
            ("role", (*dots, "architecture", "ddr_lanes", "ddr_recovery",
                      "axi_split", "dma_payload", "dma_faults"), {}, None),
            ("boot-minimum", ("boot_minimum",), {"IMEM_WORDS": 32, "DMEM_WORDS": 1}, None),
            ("boot-odd", ("boot_odd",), {"IMEM_WORDS": 35, "DMEM_WORDS": 3}, None),
            ("boot-disabled", ("boot_disabled",),
             {"IMEM_WORDS": 1, "DMEM_WORDS": 1, "BOOT_ENABLE": 0}, None),
        ]
    # Verilator 5.020 hit a locked thread pool during parallel build teardown for boot-minimum.
    return [sim_group(scratch, label, cases, names, budget, params=cfg, negative=negative,
                      jobs=1 if label == "boot-minimum" else None)
            for label, names, cfg, negative in groups]


def matched_cpu(scratch, cases, budget):
    executable = shutil.which("g++")
    hw.require(executable is not None, "matched CPU requires g++")
    compiler = Path(executable).resolve(strict=True)
    source = ROOT / "tests/matched_cpu.cpp"
    binary = scratch / "matched_cpu"
    argv = [str(compiler), "-std=c++17", "-O3", "-march=native", "-Wall", "-Wextra",
            "-Werror", str(source), "-o", str(binary)]
    checked(argv, scratch, budget)
    version = checked([str(compiler), "--version"], scratch, budget).splitlines()[0]
    recorded = []
    for name, row in sorted(cases.items()):
        x, y = hw.arrays(row["inputs"])
        payload = struct.pack("<128Q", *x, *y)
        inputs = scratch / f"{name}.bin"
        inputs.write_bytes(payload)
        # Bound sample calibration by the measured deadline, not simulation wall speed.
        interval = min(0.04, budget.timeout(2) / (20*len(cases)))
        p = checked([str(binary), str(inputs), str(row["expected"]["sum64"]), f"{interval:.8f}"],
                    scratch, budget)
        measurement = json.loads(p)
        hw.require(measurement["sum64"] == row["expected"]["sum64"], f"{name}: CPU output mismatch")
        recorded.append({"id": name, "input_sha256": hw.digest(inputs), **measurement})
    return {"tool": {"path": str(compiler), "version": version, "sha256": hw.digest(compiler)},
            "argv": argv, "source_sha256": hw.digest(source), "operation_count": 64,
            "logical_threads": 1, "cpu_affinity": sorted(os.sched_getaffinity(0)), "cases": recorded}


def bound(row, expected):
    hw.require(set(row) == {"path", "sha256"} and row["path"] == expected, f"path binding: {expected}")
    path = ROOT / expected
    hw.require(path.resolve(strict=True) == path and hw.digest(path) == row["sha256"],
               f"digest binding: {expected}")
    return path


def board_staging(cases, golden):
    from vulcan_agent.board_campaign import workload_payload, workload_vectors

    reference = "platform-inputs/netsys17/host-board-reference.json"
    config = "tests/platform_config.json"
    collector = "tests/collector.py"
    script = "tests/business-test.ps1"
    companion = "tests/Workload.cs"
    manifest_path = ROOT / "fpga/board_hil.json"
    manifest = json.loads(manifest_path.read_bytes())
    hw.require(set(manifest) == {"expected_magic_hex", "runs", "native_collector", "experiment_plan"},
               "board manifest fields (host-registry fields not permitted)")
    hw.require(manifest["expected_magic_hex"] == f"0x{hw.MAGIC:016x}" and manifest["runs"] == 3,
               "board magic/runs")
    native = manifest["native_collector"]
    hw.require(native["managed_board_owner"] is True and native["timeout_s"] == 4800 and
               native["argv"] == ["python3", collector, "--config", config], "managed collector contract")
    hw.require(len(native["api_sources"]) == 1, "expected one bound host API")
    api = json.loads(bound(native["api_sources"][0], reference).read_bytes())
    hw.require(api["schema"] == "netsys17-softreg-board-hil-reference/v2", "host platform API schema")
    hw.require(json.loads(bound(native["configuration"], config).read_bytes()) ==
               api["platform_config_template"], "configuration differs from reference template")
    hw.require((ROOT / collector).read_text() == api["collector_entrypoint"]["exact_python_source"],
               "collector differs from managed entrypoint")
    hw.require(native["dma_ownership"] == api["board_hil_json_contract"]["required_top_level_fields"]
               ["native_collector"]["dma_ownership"], "managed SoftReg-only DMA ownership")
    script_path = bound(native["workload_sources"]["business_script"], script)
    cs = bound(native["workload_sources"]["companion"], companion).read_text(encoding="ascii")
    ps = script_path.read_text(encoding="ascii")
    for spec in api["windows_workload_contract"]["cli_parameters"]:
        hw.require(spec in ps, f"business-script CLI missing {spec}")
    for token in ("-TypeDefinition", "[IO.FileMode]::CreateNew", "[Console]::OpenStandardOutput()"):
        hw.require(token in ps, f"missing script contract: {token}")
    for token in ("0xB0B28004U", "0x800000 + 8*reg", "0xC0000000U", "Thread.MemoryBarrier()",
                  'workload_protocol = Protocol', "hardware_access = true"):
        hw.require(token in cs, f"missing companion contract: {token}")
    program_hashes = {}
    for marker, program in (("DotProgram", hw.dot_program()), ("ArchProgram", hw.architecture_program())):
        body = re.search(rf"const string {marker}\s*=\s*([^;]+);", cs)
        hw.require(body is not None, f"missing guest program {marker}")
        encoded = bytes.fromhex("".join(re.findall(r'"([0-9a-f]+)"', body[1])))
        hw.require(encoded == hw.packed_program(program), f"board program differs from simulation: {marker}")
        program_hashes[marker] = hashlib.sha256(encoded).hexdigest()
    ptes = re.search(r"static readonly ulong\[,] PageTable = \{([^;]+)\};", cs)
    hw.require(ptes is not None and
               tuple(int(word, 16) for word in re.findall(r"0x([0-9a-f]+)UL", ptes[1])) ==
               tuple(word for pair in hw.page_tables() for word in pair), "board page tables differ from simulation")
    plan = manifest["experiment_plan"]
    protocol = "softreg-readback/v1"
    hw.require(plan["protocol"] == "reviewed-native-v1" and plan["workload_protocol"] == protocol,
               "experiment protocol")
    hw.require(len(plan["vectors"]) == len(cases) and {r["id"] for r in plan["vectors"]} == set(cases),
               "experiment must bind every admitted case once")
    recorded = []
    for row in plan["vectors"]:
        name = row["id"]
        hw.require(set(row) == {"id", "input", "expected", "oracle_source", "comparison"} and
                   row["comparison"] == {"format": "bytes"}, f"{name}: vector fields")
        bound(row["oracle_source"], str(golden.resolve().relative_to(ROOT)))
        inp = bound(row["input"], f"tests/hil/{name}.json")
        out = bound(row["expected"], f"tests/hil/{name}.bin").read_bytes()
        staged = json.loads(inp.read_bytes())
        hw.require(staged == {"inputs": cases[name]["inputs"]} and
                   all(type(word) is int for word in staged["inputs"].values()),
                   f"{name}: staged input is not the exact unsigned oracle object")
        hw.require(out == struct.pack("<Q", cases[name]["expected"]["sum64"]),
                   f"{name}: staged output differs from eight frozen little-endian bytes")
        recorded.append({"id": name, "input_sha256": row["input"]["sha256"], "expected_hex": out.hex()})
    payload = workload_payload(manifest, protocol, workload_vectors(ROOT, manifest, protocol))
    hw.require(payload == {"schema": 1, "workload_protocol": protocol, "runs": [
               {"vectors": [{"id": row["id"], "inputs": cases[row["id"]]["inputs"]}
                            for row in plan["vectors"]]} for _ in range(3)]}, "Runtime staged payload parity")
    return {"board_manifest_sha256": hw.digest(manifest_path), "program_sha256": program_hashes,
            "vectors": recorded, "planned_comparisons": 3*len(cases), "hardware_access": False,
            "scope": "Offline byte/ABI staging only; Windows compile and physical execution not performed."}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--suite", choices=SUITES)
    parser.add_argument("--golden", type=Path, default=GOLDEN)
    parser.add_argument("--report", type=Path)
    args = parser.parse_args(argv)
    try:
        evidence = ROOT / "evidence"
        hw.require(evidence.resolve() == evidence, "evidence directory must not be a symlink")
        if args.report:
            path = args.report.absolute()
            hw.require(path.resolve() == path and path.is_relative_to(evidence) and not path.exists(),
                       "choose a fresh report path within evidence/")
        cases = hw.vectors(args.golden)
        selected = [args.suite] if args.suite else ["behavior", "softshell", "negative_controls"]
        result = {}
        for name in selected:
            budget = Budget(LIMITS[name])
            if name == "board_staging":
                result[name] = board_staging(cases, args.golden)
                continue
            evidence.mkdir(exist_ok=True)
            scratch = Path(tempfile.mkdtemp(prefix=f"hammer-{name}-", dir=evidence))
            print(f"{name}: {scratch}", file=sys.stderr, flush=True)
            if name == "matched_cpu":
                result[name] = matched_cpu(scratch, cases, budget)
            else:
                result[name] = functional(scratch, name, cases, budget)
        report = {"schema": "hammer-v4-verification/v1", "status": "passed",
                  "oracle_sha256": hw.digest(args.golden), "results": result, "engineering_acceptance": False}
        if args.report:
            args.report.parent.mkdir(parents=True, exist_ok=True)
            with args.report.open("x", encoding="utf-8") as f:
                json.dump(report, f, indent=2, allow_nan=False)
                f.write("\n")
        else:
            print(json.dumps(report, allow_nan=False))
        return 0
    except (OSError, ValueError, KeyError, subprocess.TimeoutExpired) as e:
        print(f"hammer-v4: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
