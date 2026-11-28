using System;
using System.Collections;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;

public static class HammerV4Workload
{
    const ulong Base = 0x80000000UL, ArrayA = Base + 0x10000, ArrayB = Base + 0x10200;
    const ulong Result = Base + 0x10400, Identity = 0x0002000000024859UL;
    const ulong DdrEnd = 0x100000000UL, Sentinel = 0xd5d5d5d5d5d5d5d5UL;
    const string Magic = "0x48414d4d45525634", Protocol = "softreg-readback/v1";
    const string DotProgram =
        "9702010013830220138e0240233cae002330be029303000413040000f32e00b083b4020003360300b386c4023304d40093828200130383009383f3ffe39203fe732f00b0330fdf4123308e002334ee010f003003930f505a6f000000";
    const string ArchProgram =
        "97020000938202167390523017290100130949ff9302b0fe13034000b3c362021304b0ff639a8314bb8362021304c0fa" +
        "63948314bbc302021304f0ff639e8312930270002330590013039000af33690063945312af33091013040001639e8310" +
        "af336918639a031083330900639663109702000093820210e7800200639e030e3703a0021303333923a062000f100000" +
        "e78002001304a0026390830eb70900029302800073a0423073a00230130b00009302100023a0590063000b009302f0ff" +
        "9392f2039382320063185b0ab702011003c35200137303026300030ab702000c1303300023a2620083e3420063966308" +
        "930210009392c203939232003703080013038301b3e262007390021873000012b7030040970200009382421017030000" +
        "130343eeb3826240b3827200739052109702000093820205b3826240b382720073901234b7b200009382021073902230" +
        "930210009392b2007390023073002030732b2034635a0b0023a00900730020309303000067800000930f106e6f000000" +
        "372700400334070093049000631c940c930d0000b73700401308f00023b007009304100063909d0cb74700401308d000" +
        "03b007009304200063969d0ab757004003b0070093043000639e9d08b7120040170300001303830297030000938383e2" +
        "33037340b3826200739012149302001073b002107300201003b4070093049000631294069304d00423b0970013088000" +
        "730000006f000000732c2014f32c301463120c0593028000630e5c00639cfc02938d1d00f32210149382420073901214" +
        "7300201093023000639e5d00033407009304d004631894000f003003930f506a6f000000930f206e6f000000";
    const uint LegacyEntryJump = 0x1a40006fU;
    const string LegacyAscending = "b7220040732300101373031023b462000f003003930f506a6f000000";
    const string LegacyHighBit = "b72200401b03f0ff1313f3031303130023b462001303f0ff938382002fbe63000f003003930f506a6f000000";
    const string LegacyWrap = "b722004003b302007113651323b462000f003003930f506a6f000000";
    const ulong LegacyAscendingAnswer = 0x0000000000000000UL;
    const ulong LegacyHighBitAnswer = 0x8000000000000000UL;
    const ulong LegacyWrapAnswer = 0x0000000000000042UL;
    static readonly ulong[,] PageTable = {
        {0x80018008UL, 0x20006401UL}, {0x80019000UL, 0x20006801UL},
        {0x8001a000UL, 0x2000004bUL}, {0x8001a008UL, 0x2000005bUL},
        {0x8001a010UL, 0x200048c7UL}, {0x8001a018UL, 0x20004843UL},
        {0x8001a020UL, 0x0UL}, {0x8001a028UL, 0x200048d7UL}
    };

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr security,
                                              uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, IntPtr input, uint inputBytes,
                                       [Out] byte[] output, uint outputBytes, out uint size, IntPtr overlapped);

    static void Check(bool good, string why)
    {
        if (!good) throw new InvalidDataException(why);
    }

    static string Hex(ulong value) { return "0x" + value.ToString("x16", CultureInfo.InvariantCulture); }

    static Dictionary<string, object> Obj(object value)
    {
        var obj = value as Dictionary<string, object>;
        Check(obj != null, "JSON object required");
        return obj;
    }

    static IList Items(object value)
    {
        var items = value as IList;
        Check(items != null, "JSON array required");
        return items;
    }

    static ulong Word(object value)
    {
        ulong word;
        Check(value != null && !(value is string) && !(value is bool), "Unsigned integer required");
        Check(ulong.TryParse(Convert.ToString(value, CultureInfo.InvariantCulture), NumberStyles.None,
                             CultureInfo.InvariantCulture, out word), "Unsigned 64-bit pattern required");
        return word;
    }

    static byte[] Decode(string text)
    {
        Check(text != null && text.Length != 0 && (text.Length & 1) == 0, "Invalid hex length");
        var bytes = new byte[text.Length / 2];
        for (int i = 0; i < bytes.Length; ++i)
            bytes[i] = byte.Parse(text.Substring(2*i, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
        return bytes;
    }

    static string BytesHex(byte[] bytes)
    {
        return BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant();
    }

    static bool DdrRange(ulong address, ulong bytes)
    {
        return address >= Base && address < DdrEnd && (address & 7) == 0 &&
               bytes > 0 && (bytes & 7) == 0 && bytes <= DdrEnd - address;
    }

    sealed class Witnesses
    {
        const int Edge = 16;

        struct Access
        {
            internal DateTime Utc;
            internal string Operation, Phase;
            internal int Index, Ordinal;
            internal ulong Value;
        }

        // Retain both ends of each phase, even when polling or bulk DDR access dominates.
        readonly Access[] window = new Access[2*Edge];
        readonly List<Access> captured = new List<Access>();
        string phase;
        int count;

        static int Slot(int i) { return i < Edge ? i : Edge + (i - Edge) % Edge; }

        void Flush()
        {
            for (int i = 0; i < Math.Min(count, Edge); ++i) captured.Add(window[i]);
            for (int i = Math.Max(Edge, count - Edge); i < count; ++i) captured.Add(window[Slot(i)]);
            count = 0;
        }

        internal void Begin(string name)
        {
            Flush();
            phase = name;
        }

        internal void Observe(string op, int reg, ulong val)
        {
            window[Slot(count)] = new Access {
                Utc = DateTime.UtcNow, Operation = op, Index = reg, Value = val,
                Phase = phase, Ordinal = count + 1
            };
            ++count;
        }

        internal List<object> Take()
        {
            Flush();
            var transactions = new List<object>(captured.Count);
            foreach (var access in captured)
                transactions.Add(new {
                    Utc = access.Utc.ToString("o", CultureInfo.InvariantCulture),
                    access.Operation, access.Index, ValueHex = Hex(access.Value), access.Phase, access.Ordinal
                });
            captured.Clear();
            return transactions;
        }
    }

    sealed class Mmio : IDisposable
    {
        readonly SafeFileHandle handle;
        readonly IntPtr bar;
        readonly Stopwatch wall = Stopwatch.StartNew();
        readonly Witnesses witnesses = new Witnesses();

        internal Mmio(string path)
        {
            Check(Environment.Is64BitProcess && BitConverter.IsLittleEndian, "64-bit little-endian host required");
            Check(path != null && path.StartsWith(@"\\?\PCI#", StringComparison.OrdinalIgnoreCase),
                  "Runtime PCI device path required");
            handle = CreateFileW(path, 0xC0000000U, 3U, IntPtr.Zero, 3U, 0U, IntPtr.Zero);
            if (handle.IsInvalid) {
                var error = new Win32Exception(Marshal.GetLastWin32Error(), "CreateFileW on managed PCI device");
                handle.Dispose();
                throw error;
            }
            try {
                var response = new byte[16];
                uint size;
                if (!DeviceIoControl(handle, 0xB0B28004U, IntPtr.Zero, 0U, response, 16U,
                                     out size, IntPtr.Zero))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "BAR0 mapping IOCTL");
                Check(size == 16 && BitConverter.ToInt64(response, 0) != 0, "Invalid driver BAR0 mapping");
                bar = new IntPtr(BitConverter.ToInt64(response, 0));
            } catch {
                handle.Dispose();
                throw;
            }
        }

        public void Dispose() { handle.Dispose(); }

        internal void BeginPhase(string name) { witnesses.Begin(name); }

        internal List<object> TakeTransactions() { return witnesses.Take(); }

        internal ulong Read(int reg)
        {
            Thread.MemoryBarrier();
            ulong val = unchecked((ulong)Marshal.ReadInt64(IntPtr.Add(bar, 0x800000 + 8*reg)));
            Thread.MemoryBarrier();
            witnesses.Observe("read", reg, val);
            return val;
        }

        internal void Write(int reg, ulong val)
        {
            Thread.MemoryBarrier();
            Marshal.WriteInt64(IntPtr.Add(bar, 0x800000 + 8*reg), unchecked((long)val));
            Thread.MemoryBarrier();
            witnesses.Observe("write", reg, val);
        }

        void Poll(string why, Func<bool> step, int timeoutMilliseconds = 5000)
        {
            long until = wall.ElapsedMilliseconds + timeoutMilliseconds;
            int polls = 0;
            do {
                if (step()) return;
                if ((++polls & 31) == 0) Thread.Sleep(1);
            } while (wall.ElapsedMilliseconds < until);
            throw new TimeoutException(why + " at " + wall.ElapsedMilliseconds + " ms");
        }

        void Command(int reg, ulong op)
        {
            ulong before = Read(25);
            Write(reg, op);
            Poll("command " + reg + "/" + op, delegate {
                ulong status = Read(3);
                Check((status & 16) == 0, "Role sticky error " + Hex(status) + " after command " + reg + "/" + op);
                ulong after = Read(25);
                if (after == before) return false;
                Check(after == unchecked(before + 1), "Unexpected completion sequence " + Hex(after));
                return true;
            });
        }

        internal void Ready()
        {
            Poll("trampoline boot", delegate {
                ulong status = Read(33);
                Check((status & 2) == 0, "Trampoline boot error " + Hex(status));
                return (status & 1) != 0;
            });
            Check((Read(3) & 1) != 0, "Hart not halted at boot");
        }

        internal void Reset()
        {
            Command(2, 4);
            Ready();
        }

        internal void Put(ulong address, ulong value)
        {
            Write(26, address);
            Write(27, value);
            Command(28, 2);
        }

        internal ulong Get(ulong address)
        {
            Write(26, address);
            Command(28, 1);
            return Read(29);
        }

        internal ulong Debug(int reg)
        {
            Write(9, (ulong)reg);
            return Read(10);
        }

        internal void Upload(ulong address, string hex)
        {
            byte[] image = Decode(hex);
            int padded = (image.Length + 7) & ~7;
            Check(DdrRange(address, (ulong)padded), "Invalid upload range");
            Array.Resize(ref image, padded);
            for (int i = 0; i < image.Length; i += 8)
                Put(address + (ulong)i, BitConverter.ToUInt64(image, i));
        }

        internal void RejectDescriptor()
        {
            BeginPhase("descriptor/reject");
            ulong sequence = Read(25), payload = Read(24), completed = Read(21);
            Write(17, 0);
            Write(18, 0);
            Write(19, 31);
            Write(20, 0);
            Poll("invalid PCIe descriptor rejection", delegate {
                ulong status = Read(3);
                if ((status & 16) == 0) return false;
                Check(((status >> 8) & 255) == 5 && (status & 4) == 0,
                      "Invalid descriptor did not retire as a local descriptor error");
                return true;
            });
            Check(Read(25) == sequence && Read(24) == payload && Read(21) == completed,
                  "Rejected descriptor advanced PCIe traffic or completion");
            BeginPhase("descriptor/recover");
            Command(2, 8);
        }

        internal ulong Execute(ulong marker, string phase)
        {
            ulong from = Read(14), before = Read(15);
            Command(2, 1);
            BeginPhase(phase + "/completion");
            Write(9, 31);
            try {
                Poll("guest completion", delegate {
                    ulong state = Read(10);
                    Check(state != 0x6e1 && state != 0x6e2, "Guest architectural assertion " + Hex(state));
                    return state == marker;
                }, 20000);
            } finally {
                BeginPhase(phase + "/halt");
                Command(2, 2);
            }
            ulong elapsed = unchecked(Read(15) - before);
            Check(elapsed > 0 && Read(14) > from, "No cycle/retirement progress");
            return elapsed;
        }
    }

    static object Legacy(Mmio mmio, string id, Dictionary<string, object> args)
    {
        Check(args.Count == 4, "Expected four input words");
        ulong a = Word(args["a0"]), sa = Word(args["a_step"]), b = Word(args["b0"]), sb = Word(args["b_step"]);
        int span = id == "ascending" ? 1 : id == "high_bit" ? 16 : id == "wrap" ? 128 : 0;
        Check(span != 0, "Unexpected frozen vector " + id);
        mmio.BeginPhase("dot/boot");
        mmio.Reset();
        long start = Stopwatch.GetTimestamp();
        mmio.BeginPhase("dot/stage");
        mmio.Upload(Base, DotProgram);
        ulong localSum = 0;
        unchecked {
            for (ulong i = 0; i < 64; ++i) {
                ulong ai = a + i*sa, bi = b + i*sb;
                mmio.Put(ArrayA + i*8, ai);
                mmio.Put(ArrayB + i*8, bi);
                localSum += ai*bi;
            }
        }
        for (ulong i = 0; i < 5; ++i) mmio.Put(Result + i*8, 0xd5d5d5d5d5d5d5d5UL);
        mmio.BeginPhase("dot/start");
        ulong serviceCycles = mmio.Execute(0x5a5, "dot");
        mmio.BeginPhase("dot/readback");
        ulong output = mmio.Get(Result), cycles = mmio.Get(Result + 8);
        long stop = Stopwatch.GetTimestamp();
        Check(cycles > 0 && cycles <= serviceCycles && output == localSum,
              "Incorrect dot output/timing " + id + ": " + Hex(output));
        Check(mmio.Get(Result + 24) == 0 && mmio.Get(Result + 32) == 0x87e00000 &&
              mmio.Read(11) == 0 && mmio.Read(12) == 0 && mmio.Read(13) == 0, "Boot ABI or unexpected dot trap " + id);
        var transport = new { ddr_reads = mmio.Read(22), ddr_writes = mmio.Read(23),
                              ddr_stalls = mmio.Read(30), ddr_read_beats = mmio.Read(31), ddr_bursts = mmio.Read(32) };
        Check(transport.ddr_reads > 0 && transport.ddr_writes > 0 && transport.ddr_bursts > 0, "Missing DDR traffic");

        const ulong edge = Base + 0x7ffeff8, last = Base + 0x7fffff8;
        mmio.BeginPhase("ddr-boundary/write");
        for (int i = 0; i < span; ++i)
            mmio.Put(edge + 8UL*(ulong)i, unchecked(a ^ (b + (ulong)i*0x123456789UL)));
        mmio.Put(last, 0x0f1e2d3c4b5a6978UL);
        mmio.BeginPhase("ddr-boundary/readback");
        for (int i = span-1; i >= 0; --i)
            Check(mmio.Get(edge + 8UL*(ulong)i) == unchecked(a ^ (b + (ulong)i*0x123456789UL)),
                  "DDR boundary/address mismatch at sweep word " + i);
        Check(mmio.Get(last) == 0x0f1e2d3c4b5a6978UL, "Last staged DDR word disagrees");
        mmio.BeginPhase("diagnostic/boot");
        mmio.Reset();
        mmio.BeginPhase("diagnostic/stage");
        mmio.Upload(Base, ArchProgram);
        byte[] arch = Decode(ArchProgram);
        int tail = arch.Length - 16;
        uint jump = LegacyEntryJump;
        ulong slot = (ulong)(tail & ~7);
        int half = tail & 7;
        ulong old = mmio.Get(Base + slot);
        mmio.Put(Base + slot, (old & ~(0xffffffffUL << (8*half))) | ((ulong)jump << (8*half)));
        string suffix = id == "ascending" ? LegacyAscending : id == "high_bit" ? LegacyHighBit : LegacyWrap;
        mmio.Upload(Base + 0x400, suffix);
        mmio.Put(Base + 0x12008, Sentinel);
        for (int i = 0; i < PageTable.GetLength(0); ++i) mmio.Put(PageTable[i, 0], PageTable[i, 1]);
        mmio.BeginPhase("diagnostic/start");
        ulong archCycles = mmio.Execute(0x6a5, "diagnostic");
        mmio.BeginPhase("diagnostic/readback");
        ulong trapPc = mmio.Read(11), cause = mmio.Read(12), tval = mmio.Read(13);
        ulong irq = mmio.Debug(22), faults = mmio.Debug(27), signature = mmio.Get(Base + 0x12000);
        Check(trapPc >= 0x40001000 && trapPc < 0x40002000 && cause == 8 && tval == 0 &&
              irq == 0x8000000000000003UL && faults == 3 && signature == 77,
              "Architectural readback for Sv39/M/S/U, trap, interrupt or atomic failed");
        ulong diagnostic = mmio.Get(Base + 0x12008);
        ulong wantedDiagnostic = id == "ascending" ? LegacyAscendingAnswer :
                                  id == "high_bit" ? LegacyHighBitAnswer : LegacyWrapAnswer;
        Check(diagnostic == wantedDiagnostic, "Independent " + id + " diagnostic mismatch: " + Hex(diagnostic));
        return new {
            id = id, cycles = cycles, transactions = mmio.TakeTransactions(),
            output_hex = BytesHex(BitConverter.GetBytes(output)),
            operations = 64, workload_bytes = 1024, ddr_sweep_words = span,
            elapsed_s_including_load_start_halt_readback = (double)(stop-start)/Stopwatch.Frequency,
            role_service_cycles = serviceCycles, transport = transport, architecture_cycles = archCycles,
            arch = new { trap_pc = Hex(trapPc), cause = cause, tval = Hex(tval), irq = Hex(irq),
                         page_faults = faults, signature = signature, additional_diagnostic = Hex(diagnostic) }
        };
    }

    static object Architectural(Mmio mmio, string id, Dictionary<string, object> args)
    {
        Check(args.Count == 1, "Invalid architectural input fields: " + id);
        var launches = Items(args["launches"]);
        Check(launches.Count == (id == "v4_boot_relaunch" ? 2 : 1), "Unexpected launch count: " + id);
        ulong totalCycles = 0;
        var phases = new List<object>();
        var result = new List<byte>();
        foreach (object rawPhase in launches) {
            var phase = Obj(rawPhase);
            Check(phase.Count == 2, "Invalid launch fields: " + id);
            string launch = "launch-" + (phases.Count + 1);
            mmio.BeginPhase(launch + "/boot");
            mmio.Reset();
            if (id == "v4_boot_relaunch" && phases.Count == 0) mmio.RejectDescriptor();
            mmio.BeginPhase(launch + "/stage");
            var loaded = new HashSet<ulong>();
            bool entry = false;
            foreach (object rawSegment in Items(phase["segments"])) {
                var segment = Obj(rawSegment);
                Check(segment.Count == 3, "Invalid segment fields: " + id);
                ulong address = Word(segment["address"]);
                string kind = (string)segment["kind"];
                string hex = (string)segment["hex"];
                Check(kind == "code" || kind == "data" || kind == "page_table", "Unknown segment kind");
                Check(hex != null && hex.Length % 16 == 0 && DdrRange(address, (ulong)hex.Length / 2),
                      "Unaligned segment: " + id);
                if (kind == "code" && address == Base) entry = true;
                for (ulong i = 0; i < (ulong)hex.Length / 2; i += 8)
                    Check(loaded.Add(address + i), "Overlapping segments: " + id);
                mmio.Upload(address, hex);
            }
            Check(entry, "Missing V4 DDR boot entry: " + id);
            var ordered = new List<ulong>();
            var distinct = new HashSet<ulong>();
            foreach (object rawRange in Items(phase["readback"])) {
                var range = Obj(rawRange);
                Check(range.Count == 2, "Invalid readback fields: " + id);
                ulong address = Word(range["address"]), words = Word(range["words"]);
                Check(words <= 4096 && DdrRange(address, 8*words), "Invalid readback range: " + id);
                for (ulong i = 0; i < words; ++i) {
                    ulong word = address + 8*i;
                    Check(distinct.Add(word), "Repeated readback word: " + id);
                    ordered.Add(word);
                    if (!loaded.Contains(word)) mmio.Put(word, Sentinel);
                }
            }
            Check(ordered.Count != 0, "Missing guest readback: " + id);
            mmio.BeginPhase(launch + "/start");
            ulong reads = mmio.Read(22), writes = mmio.Read(23);
            ulong cycles = mmio.Execute(0x6a5, launch);
            ulong guestReads = unchecked(mmio.Read(22) - reads), guestWrites = unchecked(mmio.Read(23) - writes);
            Check(guestReads != 0 && guestWrites != 0, "No hardware DDR traffic from guest: " + id);
            mmio.BeginPhase(launch + "/readback");
            foreach (ulong address in ordered) {
                ulong value = mmio.Get(address);
                Check(value != Sentinel, "Unwritten observation " + id + " at " + Hex(address));
                result.AddRange(BitConverter.GetBytes(value));
            }
            totalCycles += cycles;
            phases.Add(new { cycles = cycles, ddr_reads = guestReads, ddr_writes = guestWrites,
                             words_read = ordered.Count });
        }
        return new { id = id, cycles = totalCycles, transactions = mmio.TakeTransactions(),
                     output_hex = BytesHex(result.ToArray()), phases = phases };
    }

    public static string Run(string path, string expectedMagic, string identity, string inputHash, string payload)
    {
        Check(expectedMagic == Magic, "Unexpected required Hammer magic");
        var serializer = new JavaScriptSerializer { MaxJsonLength = 128*1024*1024 };
        var input = Obj(serializer.DeserializeObject(payload));
        Check(Word(input["schema"]) == 1 && (string)input["workload_protocol"] == Protocol, "Invalid payload ABI");
        var runs = Items(input["runs"]);
        Check(runs.Count == 3, "The admitted board plan requires three runs");
        List<object> observations;
        var results = new List<object>();
        int comparisons = 0;
        string observed;
        using (var mmio = new Mmio(path)) {
            mmio.BeginPhase("identity");
            observed = Hex(mmio.Read(0));
            Check(observed == expectedMagic && mmio.Read(1) == Identity && mmio.Read(0x30000) == 0,
                  "Hammer identity or full-width SoftReg mismatch");
            mmio.Ready();
            observations = mmio.TakeTransactions();
            foreach (object run in runs) {
                var rows = new List<object>();
                var ids = new HashSet<string>(StringComparer.Ordinal);
                var vectors = Items(Obj(run)["vectors"]);
                Check(vectors.Count == 16, "Each run must cover the sixteen admitted cases");
                foreach (object vector in vectors) {
                    var item = Obj(vector);
                    var id = (string)item["id"];
                    Check(ids.Add(id), "Duplicate vector ID");
                    var args = Obj(item["inputs"]);
                    rows.Add(id.StartsWith("v4_", StringComparison.Ordinal) ?
                             Architectural(mmio, id, args) : Legacy(mmio, id, args));
                    ++comparisons;
                }
                results.Add(new { vectors = rows });
            }
        }
        string json = serializer.Serialize(new {
            workload_protocol = Protocol, passed = true, hardware_access = true, run_identity = identity,
            device_path = path, input_sha256 = inputHash, expected_magic = expectedMagic, observed_magic = observed,
            comparisons = comparisons, mismatches = 0, observations = observations, runs = results
        });
        Check(Encoding.UTF8.GetByteCount(json) < 4*1024*1024, "Board trace exceeds the managed stdout capture budget");
        return json;
    }
}
