using System;
using System.Collections;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;

namespace HammerBoard
{
    public static class Workload
    {
        const string Protocol = "softreg-readback/v1";
        const ulong Magic = 0x48414d4d45525631UL;
        const int Pairs = 64, InstructionWords = 30;
        const int ImemWords = 16384, DmemWords = 8192, ModelLimit = 16384;
        static readonly string[] VectorIds = {
            "signed", "zero", "overflow", "forwarding_load_use", "redirect_stress", "mul_high",
            "unsigned_divrem", "word_signext", "misaligned_access", "bounds_restart", "ddr_lanes", "ddr_boundaries"
        };

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr security,
            uint creation, uint flags, IntPtr template);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool DeviceIoControl(SafeFileHandle device, uint code, IntPtr input, uint inputSize,
            [Out] byte[] response, uint responseSize, out uint returned, IntPtr overlapped);

        sealed class Bar : IDisposable
        {
            readonly SafeFileHandle handle;
            readonly IntPtr address;

            public Bar(string devicePath)
            {
                if (!Environment.Is64BitProcess || !BitConverter.IsLittleEndian)
                    throw new InvalidOperationException("The board ABI requires a 64-bit little-endian process");
                handle = CreateFileW(devicePath, 0xC0000000U, 3U, IntPtr.Zero, 3U, 0U, IntPtr.Zero);
                try
                {
                    if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error(), "Open managed PCIe device");
                    byte[] response = new byte[16];
                    uint n;
                    if (!DeviceIoControl(handle, 0xB0B28004U, IntPtr.Zero, 0U, response, 16U, out n, IntPtr.Zero))
                        throw new Win32Exception(Marshal.GetLastWin32Error(), "Map PCIe BAR0");
                    if (n != 16 || BitConverter.ToInt64(response, 0) == 0)
                        throw new IOException("Invalid BAR0 mapping response");
                    address = new IntPtr(BitConverter.ToInt64(response, 0));
                }
                catch
                {
                    handle.Dispose();
                    throw;
                }
            }

            IntPtr Register(int index) { return IntPtr.Add(address, 0x800000 + 8 * index); }

            public ulong Read(int index)
            {
                Thread.MemoryBarrier();
                ulong result = unchecked((ulong)Marshal.ReadInt64(Register(index)));
                Thread.MemoryBarrier();
                return result;
            }

            public void Write(int index, ulong bits)
            {
                Thread.MemoryBarrier();
                Marshal.WriteInt64(Register(index), unchecked((long)bits));
                Thread.MemoryBarrier();
            }

            public ulong Wait(int index, ulong mask, ulong expected)
            {
                Stopwatch timer = Stopwatch.StartNew();
                ulong value;
                do
                {
                    value = Read(index);
                    if ((value & mask) == expected) return value;
                    if (index == 3 && (value & 16) != 0)
                        throw new IOException("Scratchpad command failed: " + Hex(Read(15)));
                    Thread.SpinWait(40);
                } while (timer.ElapsedMilliseconds < 3000);
                throw new TimeoutException("SoftReg " + index + " last value " + Hex(value));
            }

            public ulong Scratchpad(bool imem, bool write, int offset, ulong bits)
            {
                Write(4, 8);
                Wait(3, 0x1C, 0);
                Write(5, (ulong)offset);
                Write(6, bits);
                Write(7, imem ? (write ? 0xF03UL : 2UL) : (write ? 0xFF01UL : 0UL));
                Write(4, 4);
                Wait(3, 0x1C, 8);
                if (Read(15) != 0) throw new IOException("Scratchpad command reported a sticky error");
                return write ? 0UL : Read(8);
            }

            public void Dispose() { handle.Dispose(); }
        }

        static string Hex(ulong value) { return "0x" + value.ToString("x16", CultureInfo.InvariantCulture); }

        static void Require(bool good, string description)
        {
            if (!good) throw new InvalidDataException(description);
        }

        static Dictionary<string, object> Obj(object value, params string[] fields)
        {
            var result = value as Dictionary<string, object>;
            Require(result != null, "Expected JSON object");
            Require(result.Count == fields.Length, "Unexpected JSON object fields");
            foreach (string field in fields) Require(result.ContainsKey(field), "Missing JSON field " + field);
            return result;
        }

        static IList Arr(object value)
        {
            var result = value as IList;
            Require(result != null, "Expected JSON array");
            return result;
        }

        static ulong Bits(object raw, int digits)
        {
            string value = raw as string;
            ulong bits;
            if (value == null || value.Length != digits ||
                !ulong.TryParse(value, NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out bits) ||
                value != bits.ToString("x" + digits, CultureInfo.InvariantCulture))
                throw new InvalidDataException("Invalid raw integer word");
            return bits;
        }

        static int Number(object value, int min, int max, string field)
        {
            Require(value is int && (int)value >= min && (int)value <= max, "Invalid " + field);
            return (int)value;
        }

        sealed class Phase
        {
            public ulong[] Program;
            public List<KeyValuePair<int, ulong>> Memory;
            public int ResultStart, ResultWords;
            public ulong Pc, Cause, Retired, Reads, Writes;
        }

        sealed class Vector
        {
            public string Id;
            public ulong[] Program;
            public ulong[,] Operands;
            public Phase[] Phases;
        }

        static ulong[] ProgramWords(object raw, int min, int max)
        {
            IList words = Arr(raw);
            Require(words.Count >= min && words.Count <= max, "Invalid IMEM words");
            var program = new ulong[words.Count];
            for (int n = 0; n < words.Count; n++) program[n] = Bits(words[n], 8);
            return program;
        }

        static Phase ParsePhase(object raw)
        {
            var row = Obj(raw, "program", "dmem", "result", "terminal");
            var program = ProgramWords(row["program"], 1, ImemWords);
            var staged = Arr(row["dmem"]);
            Require(staged.Count >= 1 && staged.Count <= DmemWords, "Invalid DMEM staging");
            var offsets = new HashSet<int>();
            var memory = new List<KeyValuePair<int, ulong>>();
            foreach (object cell in staged)
            {
                var pair = Arr(cell);
                Require(pair.Count == 2, "Invalid DMEM entry");
                int offset = Number(pair[0], 0, (DmemWords - 1) * 8, "DMEM offset");
                Require(offset % 8 == 0 && offsets.Add(offset), "Duplicate or unaligned DMEM offset");
                memory.Add(new KeyValuePair<int, ulong>(offset, Bits(pair[1], 16)));
            }
            var result = Obj(row["result"], "offset", "words");
            int start = Number(result["offset"], 0, (DmemWords - 1) * 8, "result offset");
            int count = Number(result["words"], 1, DmemWords - start / 8, "result word count");
            Require(start % 8 == 0, "Unaligned result offset");
            for (int n = 0; n < count; n++)
                Require(offsets.Contains(start + 8 * n), "Missing initial result sentinel");
            var terminal = Obj(row["terminal"], "pc", "cause", "retired", "ddr_reads", "ddr_writes");
            int pc = Number(terminal["pc"], 0, 4 * (program.Length - 1), "terminal PC");
            Require(pc % 4 == 0, "Unaligned terminal PC");
            int retired = Number(terminal["retired"], 1, ModelLimit, "retirement bound");
            return new Phase
            {
                Program = program, Memory = memory, ResultStart = start, ResultWords = count,
                Pc = (ulong)pc, Cause = (ulong)Number(terminal["cause"], 0, 15, "terminal cause"),
                Retired = (ulong)retired, Reads = (ulong)Number(terminal["ddr_reads"], 0, retired, "DDR reads"),
                Writes = (ulong)Number(terminal["ddr_writes"], 0, retired, "DDR writes")
            };
        }

        static List<Vector> Parse(object raw, JavaScriptSerializer serializer)
        {
            var envelope = Obj(raw, "schema", "workload_protocol", "runs");
            Require(Number(envelope["schema"], 1, 1, "schema") == 1 &&
                (string)envelope["workload_protocol"] == Protocol,
                "Unexpected staged workload envelope");
            IList runs = Arr(envelope["runs"]);
            Require(runs.Count == 3, "Expected three independent executions of the plan");
            string stagedRun = serializer.Serialize(runs[0]);
            for (int n = 1; n < runs.Count; n++)
                Require(serializer.Serialize(runs[n]) == stagedRun, "Repeated runs do not have identical inputs");
            IList vectors = Arr(Obj(runs[0], "vectors")["vectors"]);
            Require(vectors.Count == VectorIds.Length, "Wrong number of staged vectors");
            var result = new List<Vector>();
            var programs = new HashSet<string>();
            string baseline = null;
            for (int v = 0; v < VectorIds.Length; v++)
            {
                var row = Obj(vectors[v], "id", "inputs");
                Require((string)row["id"] == VectorIds[v], "Expected the admitted vector order");
                var vector = new Vector { Id = VectorIds[v] };
                if (v < 3)
                {
                    var payload = Obj(row["inputs"], "program", "pairs");
                    vector.Program = ProgramWords(payload["program"], InstructionWords, InstructionWords);
                    Require(vector.Program[InstructionWords - 1] == 0x00100073UL, "No terminal EBREAK");
                    string words = serializer.Serialize(vector.Program);
                    if (v == 0)
                    {
                        baseline = words;
                        programs.Add(baseline);
                    }
                    Require(words == baseline, "Matched vectors must share the baseline program");
                    IList pairs = Arr(payload["pairs"]);
                    Require(pairs.Count == Pairs, "Invalid operand pair count");
                    vector.Operands = new ulong[Pairs, 2];
                    for (int n = 0; n < Pairs; n++)
                    {
                        IList pair = Arr(pairs[n]);
                        Require(pair.Count == 2, "Invalid operand pair");
                        vector.Operands[n, 0] = Bits(pair[0], 16);
                        vector.Operands[n, 1] = Bits(pair[1], 16);
                    }
                }
                else
                {
                    IList phases = Arr(Obj(row["inputs"], "phases")["phases"]);
                    Require(phases.Count == (vector.Id == "bounds_restart" ? 2 : 1), "Invalid phase count");
                    vector.Phases = new Phase[phases.Count];
                    for (int n = 0; n < phases.Count; n++)
                    {
                        var phase = ParsePhase(phases[n]);
                        Require(programs.Add(serializer.Serialize(phase.Program)), vector.Id + ": duplicate program");
                        vector.Phases[n] = phase;
                    }
                }
                result.Add(vector);
            }
            return result;
        }

        static object Observation(string operation, int index, ulong value, string label)
        {
            return new
            {
                Utc = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture),
                Operation = operation,
                Index = index,
                ValueHex = Hex(value),
                Meaning = label
            };
        }

        static ulong[] Arithmetic(ulong a, ulong b)
        {
            unchecked
            {
                long x = (long)a, y = (long)b;
                if (y == 0) return new[] { a, 0UL, ulong.MaxValue, a };
                if (x == long.MinValue && y == -1) return new[] { a + b, a * b, a, 0UL };
                return new[] { a + b, a * b, (ulong)(x / y), (ulong)(x % y) };
            }
        }

        static object ExecuteBaseline(Bar bar, Vector vector)
        {
            Stopwatch endToEnd = Stopwatch.StartNew();
            var transactions = new List<object>();
            bar.Write(4, 9);
            bar.Wait(3, 0x3F, 1);
            for (int n = 0; n < vector.Program.Length; n++) bar.Scratchpad(true, true, n * 4, vector.Program[n]);
            bar.Scratchpad(false, true, 0, Pairs);
            for (int n = 0; n < Pairs; n++)
            {
                bar.Scratchpad(false, true, 0x1000 + n * 16, vector.Operands[n, 0]);
                bar.Scratchpad(false, true, 0x1008 + n * 16, vector.Operands[n, 1]);
            }
            for (int n = 0; n < Pairs * 4; n++)
                bar.Scratchpad(false, true, 0x2000 + 8*n, 0x35fe9a686c55bb42UL ^ (ulong)n);

            ulong beforeReads = bar.Read(22), beforeWrites = bar.Read(23);
            transactions.Add(Observation("read", 22, beforeReads, "ddr_reads_before"));
            transactions.Add(Observation("read", 23, beforeWrites, "ddr_writes_before"));
            DateTime startUtc = DateTime.UtcNow;
            Stopwatch execution = Stopwatch.StartNew();
            bar.Write(4, 2);
            ulong status = bar.Wait(3, 3, 3);
            execution.Stop();
            transactions.Add(new { Utc = startUtc.ToString("o", CultureInfo.InvariantCulture), Operation = "write", Index = 4,
                ValueHex = Hex(2), Meaning = "start" });
            ulong pc = bar.Read(11), cause = bar.Read(12), cycles = bar.Read(13), retired = bar.Read(14);
            ulong afterReads = bar.Read(22), afterWrites = bar.Read(23);
            transactions.Add(Observation("read", 3, status, "terminal_status"));
            transactions.Add(Observation("read", 11, pc, "trap_pc"));
            transactions.Add(Observation("read", 12, cause, "trap_cause"));
            transactions.Add(Observation("read", 13, cycles, "execution_cycles"));
            transactions.Add(Observation("read", 14, retired, "retired_instructions"));
            transactions.Add(Observation("read", 22, afterReads, "ddr_reads_after"));
            transactions.Add(Observation("read", 23, afterWrites, "ddr_writes_after"));
            Require(pc == 4 * (InstructionWords - 1) && cause == 3 && retired == 6 + 23 * Pairs
                && cycles > retired && bar.Read(15) == 0, vector.Id + ": missing precise trap or actual progress");
            Require(afterReads >= beforeReads && afterReads - beforeReads == 4 * Pairs
                && afterWrites >= beforeWrites && afterWrites - beforeWrites == 4 * Pairs,
                vector.Id + ": missing real DDR reads/writes");
            var readback = new ulong[4 * Pairs];
            for (int n = 0; n < readback.Length; n++)
                readback[n] = bar.Scratchpad(false, false, 0x2000 + 8*n, 0);
            endToEnd.Stop();
            Require(execution.ElapsedTicks > 0 && endToEnd.ElapsedTicks > 0, "Invalid host timing observation");
            var output = new StringBuilder(16 * 4 * Pairs);
            for (int n = 0; n < Pairs; n++)
            {
                ulong[] expected = Arithmetic(vector.Operands[n, 0], vector.Operands[n, 1]);
                for (int field = 0; field < 4; field++)
                {
                    ulong actual = readback[n * 4 + field];
                    Require(actual == expected[field], vector.Id + ": actual result mismatch at record " + n +
                        " word " + field + " expected " + Hex(expected[field]) + ", got " + Hex(actual));
                    for (int k = 0; k < 8; k++)
                        output.Append(((byte)(actual >> (8*k))).ToString("x2", CultureInfo.InvariantCulture));
                }
            }
            return new
            {
                id = vector.Id, cycles = cycles, transactions = transactions, output_hex = output.ToString(),
                retired_instructions = retired, ddr_reads = afterReads - beforeReads, ddr_writes = afterWrites - beforeWrites,
                device_execution_elapsed_s = execution.Elapsed.TotalSeconds,
                end_to_end_elapsed_s = endToEnd.Elapsed.TotalSeconds
            };
        }

        static ulong Observe(Bar bar, List<object> trace, int index, string label)
        {
            ulong actual = bar.Read(index);
            trace.Add(Observation("read", index, actual, label));
            return actual;
        }

        static void Issue(Bar bar, List<object> trace, ulong command, string label)
        {
            bar.Write(4, command);
            trace.Add(Observation("write", 4, command, label));
        }

        static object ExecuteStress(Bar bar, Vector vector)
        {
            Stopwatch endToEnd = Stopwatch.StartNew();
            var transactions = new List<object>();
            var phases = new List<object>();
            var output = new StringBuilder();
            ulong totalCycles = 0, totalRetired = 0, totalReads = 0, totalWrites = 0;
            double deviceTime = 0;
            for (int n = 0; n < vector.Phases.Length; n++)
            {
                Phase phase = vector.Phases[n];
                string label = vector.Id + " phase " + (n + 1);
                ulong beforeStageReads = Observe(bar, transactions, 22, "ddr_reads_before_staging");
                ulong beforeStageWrites = Observe(bar, transactions, 23, "ddr_writes_before_staging");
                Issue(bar, transactions, 9, "reset_and_clear");
                transactions.Add(Observation("read", 3, bar.Wait(3, 0x3F, 1), "reset_status"));
                Require(Observe(bar, transactions, 11, "reset_trap_pc") == 0 &&
                    Observe(bar, transactions, 12, "reset_trap_cause") == 0 &&
                    Observe(bar, transactions, 13, "reset_cycles") == 0 &&
                    Observe(bar, transactions, 14, "reset_retired") == 0,
                    label + ": explicit reset did not clear core state");
                for (int j = 0; j < phase.Program.Length; j++) bar.Scratchpad(true, true, j * 4, phase.Program[j]);
                foreach (var cell in phase.Memory) bar.Scratchpad(false, true, cell.Key, cell.Value);
                ulong beforeReads = Observe(bar, transactions, 22, "ddr_reads_before_start");
                ulong beforeWrites = Observe(bar, transactions, 23, "ddr_writes_before_start");
                Require(beforeReads == beforeStageReads && beforeWrites == beforeStageWrites,
                    label + ": DDR traffic during reset or staging");

                Stopwatch execution = Stopwatch.StartNew();
                Issue(bar, transactions, 2, "start");
                ulong status = bar.Wait(3, 0x37, 3);
                execution.Stop();
                transactions.Add(Observation("read", 3, status, "terminal_status"));
                ulong pc = Observe(bar, transactions, 11, "trap_pc");
                ulong cause = Observe(bar, transactions, 12, "trap_cause");
                ulong cycles = Observe(bar, transactions, 13, "execution_cycles");
                ulong retired = Observe(bar, transactions, 14, "retired_instructions");
                ulong afterReads = Observe(bar, transactions, 22, "ddr_reads_after_trap");
                ulong afterWrites = Observe(bar, transactions, 23, "ddr_writes_after_trap");
                Require(pc == phase.Pc && cause == phase.Cause && retired == phase.Retired &&
                    cycles > retired && bar.Read(15) == 0, label + ": incorrect trap or progress");
                Require(afterReads >= beforeReads && afterReads - beforeReads == phase.Reads &&
                    afterWrites >= beforeWrites && afterWrites - beforeWrites == phase.Writes,
                    label + ": unexpected DDR traffic during execution");

                if (n + 1 < vector.Phases.Length)
                {
                    Issue(bar, transactions, 2, "restart_without_reset");
                    // The preceding scratchpad completion may still set host_done.
                    transactions.Add(Observation("read", 3, bar.Wait(3, 0x37, 0x13), "restart_rejected_status"));
                    Require(Observe(bar, transactions, 15, "restart_rejected_error") == 7 &&
                        Observe(bar, transactions, 11, "restart_trap_pc") == pc &&
                        Observe(bar, transactions, 12, "restart_trap_cause") == cause &&
                        Observe(bar, transactions, 13, "restart_cycles") == cycles &&
                        Observe(bar, transactions, 14, "restart_retired") == retired &&
                        Observe(bar, transactions, 22, "restart_ddr_reads") == afterReads &&
                        Observe(bar, transactions, 23, "restart_ddr_writes") == afterWrites,
                        label + ": restart was not rejected without side effects");
                }

                for (int j = 0; j < phase.ResultWords; j++)
                {
                    ulong actual = bar.Scratchpad(false, false, phase.ResultStart + 8 * j, 0);
                    for (int k = 0; k < 8; k++)
                        output.Append(((byte)(actual >> (8 * k))).ToString("x2", CultureInfo.InvariantCulture));
                }
                Require(Observe(bar, transactions, 22, "ddr_reads_after_readback") == afterReads &&
                    Observe(bar, transactions, 23, "ddr_writes_after_readback") == afterWrites,
                    label + ": unexpected DDR traffic during readback");
                Require(execution.ElapsedTicks > 0, label + ": invalid host timing observation");
                totalCycles += cycles;
                totalRetired += retired;
                totalReads += afterReads - beforeReads;
                totalWrites += afterWrites - beforeWrites;
                deviceTime += execution.Elapsed.TotalSeconds;
                phases.Add(new
                {
                    phase = n + 1, trap_pc = pc, trap_cause = cause, cycles = cycles, retired_instructions = retired,
                    ddr_reads = afterReads - beforeReads, ddr_writes = afterWrites - beforeWrites
                });
            }
            endToEnd.Stop();
            return new
            {
                id = vector.Id, cycles = totalCycles, transactions = transactions, output_hex = output.ToString(),
                retired_instructions = totalRetired, ddr_reads = totalReads, ddr_writes = totalWrites,
                device_execution_elapsed_s = deviceTime, end_to_end_elapsed_s = endToEnd.Elapsed.TotalSeconds,
                phases = phases
            };
        }

        public static string Execute(string expectedMagic, string identity, string devicePath, string inputPath, string inputSha)
        {
            Require(expectedMagic == Hex(Magic) && !String.IsNullOrWhiteSpace(identity)
                && !String.IsNullOrEmpty(devicePath) && devicePath.StartsWith(@"\\?\PCI#", StringComparison.OrdinalIgnoreCase),
                "Invalid managed board binding");
            var serializer = new JavaScriptSerializer { MaxJsonLength = 1 << 20 };
            byte[] input = File.ReadAllBytes(inputPath);
            string actualSha;
            using (var sha = SHA256.Create())
                actualSha = BitConverter.ToString(sha.ComputeHash(input)).Replace("-", "").ToLowerInvariant();
            Require(actualSha == inputSha, "Staged input SHA-256 mismatch");
            List<Vector> plan = Parse(serializer.DeserializeObject(new UTF8Encoding(false, true).GetString(input)), serializer);
            var tracedRuns = new List<object>();
            var observations = new List<object>();
            int comparisons = 0;
            ulong observedMagic;
            using (var bar = new Bar(devicePath))
            {
                observedMagic = bar.Read(0);
                observations.Add(Observation("read", 0, observedMagic, "role_magic"));
                Require(observedMagic == Magic && bar.Read(1) == 0x20000UL && bar.Read(2) == 0x24856UL,
                    "App2 image did not expose the expected Hammer-V1 role");
                for (int run = 0; run < 3; run++)
                {
                    var vectors = new List<object>();
                    foreach (var vector in plan)
                    {
                        bool baseline = vector.Phases == null;
                        vectors.Add(baseline ? ExecuteBaseline(bar, vector) : ExecuteStress(bar, vector));
                        // Stress outputs are compared to pinned bytes by the managed collector.
                        comparisons += baseline ? Pairs * 4 : vector.Phases.Length;
                    }
                    tracedRuns.Add(new { vectors = vectors });
                }
            }
            return serializer.Serialize(new
            {
                workload_protocol = Protocol, passed = true, hardware_access = true, run_identity = identity,
                device_path = devicePath, input_sha256 = actualSha, expected_magic = expectedMagic,
                observed_magic = Hex(observedMagic), comparisons = comparisons, mismatches = 0,
                observations = observations, runs = tracedRuns
            });
        }
    }
}
