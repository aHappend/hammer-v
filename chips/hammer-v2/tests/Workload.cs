using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

public sealed class HammerWorkload : IDisposable
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, uint share,
        IntPtr security, uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DeviceIoControl(SafeFileHandle device, uint control, IntPtr input,
        uint inputSize, [Out] byte[] output, uint outputSize, out uint returned, IntPtr overlapped);

    public sealed class Operation
    {
        public string Utc { get; set; }
        public string Kind { get; set; }
        public int Register { get; set; }
        public string ValueHex { get; set; }
    }

    public sealed class Result
    {
        public long Cycles { get; set; }
        public ulong RoleCycleWindow { get; set; }
        public long StartToHaltNs { get; set; }
        public long EndToEndNs { get; set; }
        public long SetupNs { get; set; }
        public long ReadbackNs { get; set; }
        public long MmioCallNs { get; set; }
        public int Reads { get; set; }
        public int Writes { get; set; }
        public ulong DdrReadCount { get; set; }
        public ulong DdrWriteCount { get; set; }
        public string[] LastTrap { get; set; }
        public string[] InterruptObservations { get; set; }
        public string OutputHex { get; set; }
        public Operation[] Transactions { get; set; }
    }

    public sealed class Stimulus
    {
        internal int Kind, Size, PatchOffset;
        internal uint[] Program;
        internal uint PatchWord;
        internal int[] DataOffsets, ReadOffsets, ReadSizes, IrqWindows;
        internal byte[][] Data;
    }

    private const ulong Magic = 0x48414d4d45525632UL;
    private const ulong Role = 0x0002000000024857UL;
    private const int Control = 2, Status = 3, Offset = 4, WriteData = 5, Descriptor = 6,
        Issue = 7, ReadData = 8, DebugIndex = 9, DebugData = 10, TrapPc = 11, TrapCause = 12,
        TrapValue = 13, Retired = 14, Cycle = 15, DdrBase = 16, DdrReads = 22, DdrWrites = 23, Sequence = 25;
    private const int Clint = 7, Privilege = 8, HaltedPatch = 9, Sort = 11, Gemm = 12, Chase = 13;
    private const ulong Done = 93, Parked = 94, Failed = 95;

    private readonly SafeFileHandle handle;
    private readonly IntPtr bar;
    private readonly List<Operation> operations = new List<Operation>();
    private int reads, writes;
    private long mmioTicks;
    public string ObservedMagic { get; private set; }

    public HammerWorkload(string devicePath, string expectedMagic)
    {
        if (String.IsNullOrEmpty(devicePath) || !devicePath.StartsWith(@"\\?\PCI#", StringComparison.OrdinalIgnoreCase)
            || !String.Equals(expectedMagic, Hex(Magic), StringComparison.OrdinalIgnoreCase))
            throw new ArgumentException("Expected Hammer image and managed PCIe device path are required");
        handle = CreateFileW(devicePath, 0xC0000000U, 3U, IntPtr.Zero, 3U, 0U, IntPtr.Zero);
        try
        {
            if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error(), "CreateFileW");
            byte[] response = new byte[16];
            uint returned;
            if (!DeviceIoControl(handle, 0xB0B28004U, IntPtr.Zero, 0U, response, 16U, out returned, IntPtr.Zero))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "BAR0 mapping");
            if (returned < 8 || BitConverter.ToInt64(response, 0) <= 0)
                throw new InvalidOperationException("Invalid BAR0 mapping response");
            bar = new IntPtr(BitConverter.ToInt64(response, 0));
            ObservedMagic = Hex(Read(0, false));
            if (ObservedMagic != Hex(Magic) || Read(1, false) != Role)
                throw new InvalidOperationException("Unexpected Hammer identity: " + ObservedMagic);
        }
        catch
        {
            handle.Dispose();
            throw;
        }
    }

    private static string Hex(ulong value) { return "0x" + value.ToString("x16", CultureInfo.InvariantCulture); }
    private static long Ns(long ticks) { return (long)(ticks * (1e9 / Stopwatch.Frequency)); }
    private IntPtr Address(int index) { return IntPtr.Add(bar, checked(0x800000 + 8 * index)); }

    private void Observe(string kind, int index, ulong value)
    {
        operations.Add(new Operation { Utc = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture),
            Kind = kind, Register = index, ValueHex = Hex(value) });
    }

    private ulong Read(int index, bool trace)
    {
        IntPtr address = Address(index);
        long start = Stopwatch.GetTimestamp();
        Thread.MemoryBarrier();
        ulong value = unchecked((ulong)Marshal.ReadInt64(address));
        Thread.MemoryBarrier();
        mmioTicks += Stopwatch.GetTimestamp() - start;
        reads++;
        if (trace) Observe("read", index, value);
        return value;
    }

    private void Write(int index, ulong value, bool trace)
    {
        IntPtr address = Address(index);
        long start = Stopwatch.GetTimestamp();
        Thread.MemoryBarrier();
        Marshal.WriteInt64(address, unchecked((long)value));
        Thread.MemoryBarrier();
        mmioTicks += Stopwatch.GetTimestamp() - start;
        writes++;
        if (trace) Observe("write", index, value);
    }

    private void WaitCommand(ulong before, bool halted)
    {
        Stopwatch timer = Stopwatch.StartNew();
        do
        {
            ulong status = Read(Status, false);
            if ((status & 16) != 0) throw new InvalidOperationException("Role command failure " + Hex(status));
            ulong sequence = Read(Sequence, false);
            if (sequence == unchecked(before + 1) && (status & 1) == (halted ? 1UL : 0UL)
                && (status & 2) == 0) return;
            if (sequence != before && sequence != unchecked(before + 1))
                throw new InvalidOperationException("Unexpected completion sequence " + Hex(sequence));
            Thread.SpinWait(32);
        } while (timer.ElapsedMilliseconds < 1000);
        throw new TimeoutException("Role command did not retire");
    }

    private void Command(ulong value, bool halted)
    {
        ulong before = Read(Sequence, true);
        Write(Control, value, true);
        WaitCommand(before, halted);
    }

    private ulong Host(ulong offset, ulong data, ulong desc, bool trace)
    {
        ulong before = Read(Sequence, false);
        Write(Offset, offset, trace);
        Write(WriteData, data, trace);
        Write(Descriptor, desc, trace);
        Write(Issue, 1, trace);
        WaitCommand(before, true);
        return (desc & 2) == 0 ? Read(ReadData, trace) : 0;
    }

    private static uint Instruction(string text)
    {
        uint word;
        if (text == null || text.Length != 8 || !UInt32.TryParse(text, NumberStyles.AllowHexSpecifier,
                CultureInfo.InvariantCulture, out word))
            throw new ArgumentException("Invalid RV64 instruction encoding");
        return word;
    }

    private static void CheckRanges(int[] offsets, int[] sizes, int first)
    {
        if (offsets.Length != sizes.Length || offsets.Length > 8)
            throw new ArgumentException("Invalid local memory range list");
        int total = 0, end = first;
        for (int i = 0; i < sizes.Length; ++i)
        {
            if (offsets[i] < end || sizes[i] < 8 || (offsets[i] & 7) != 0 || (sizes[i] & 7) != 0 ||
                offsets[i] > 65536 - sizes[i])
                throw new ArgumentException("Unaligned, overlapping or out-of-range local memory");
            end = offsets[i] + sizes[i];
            total += sizes[i];
        }
        if (total > 16384) throw new ArgumentException("Workload local memory transfer exceeds 16 KiB");
    }

    public static Stimulus Prepare(int kind, int size, string[] program, int[] dataOffsets,
        string[] dataHex, int[] readOffsets, int[] readSizes, int patchOffset, string patchWord, int[] irqWindows)
    {
        bool legacy = kind >= 0 && kind <= 4;
        if (!BitConverter.IsLittleEndian || kind < 0 || kind > 16 || size < 1 || size > (legacy ? 128 : 2048) ||
            program == null || program.Length < 1 || program.Length > 16384 || dataOffsets == null ||
            dataHex == null || readOffsets == null || readSizes == null || irqWindows == null ||
            dataHex.Length != dataOffsets.Length || dataHex.Length > 8 ||
            (legacy ? dataHex.Length != 0 || readOffsets.Length != 0 : readOffsets.Length == 0))
            throw new ArgumentException("Invalid Hammer stimulus geometry");
        Stimulus s = new Stimulus { Kind = kind, Size = size, Program = Array.ConvertAll(program, Instruction),
            DataOffsets = dataOffsets, ReadOffsets = readOffsets, ReadSizes = readSizes, IrqWindows = irqWindows,
            PatchOffset = patchOffset, Data = new byte[dataHex.Length][] };
        int[] dataSizes = new int[dataHex.Length];
        for (int i = 0; i < dataHex.Length; ++i)
        {
            string hex = dataHex[i];
            if (hex == null || hex.Length == 0 || hex.Length > 32768 || (hex.Length & 15) != 0)
                throw new ArgumentException("Invalid staged data length");
            s.Data[i] = new byte[hex.Length / 2];
            for (int j = 0; j < s.Data[i].Length; ++j)
                s.Data[i][j] = Byte.Parse(hex.Substring(j * 2, 2), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture);
            dataSizes[i] = s.Data[i].Length;
        }
        CheckRanges(dataOffsets, dataSizes, kind == HaltedPatch ? 40 : 64);
        CheckRanges(readOffsets, readSizes, 64);
        if (kind == HaltedPatch)
        {
            if (patchOffset < 4 || (patchOffset & 3) != 0 || patchOffset / 4 >= s.Program.Length ||
                dataOffsets.Length != 1 || dataOffsets[0] != 40 || dataSizes[0] != 8 || BitConverter.ToUInt64(s.Data[0], 0) != 0)
                throw new ArgumentException("Invalid halted IMEM patch or release word");
            s.PatchWord = Instruction(patchWord);
            if (s.PatchWord == s.Program[patchOffset / 4])
                throw new ArgumentException("IMEM patch must not be a no-op");
        }
        else if (patchOffset != -1 || !String.IsNullOrEmpty(patchWord))
            throw new ArgumentException("Unexpected IMEM patch");
        if (kind == Clint)
        {
            if (irqWindows.Length != 4 || irqWindows[0] < 0 || irqWindows[0] >= irqWindows[1] ||
                irqWindows[1] > irqWindows[2] || irqWindows[2] >= irqWindows[3] ||
                irqWindows[3] > 4 * s.Program.Length || ((irqWindows[0] | irqWindows[1] | irqWindows[2] | irqWindows[3]) & 3) != 0)
                throw new ArgumentException("Invalid interrupt PC windows");
        }
        else if (irqWindows.Length != 0)
            throw new ArgumentException("Unexpected interrupt PC windows");
        return s;
    }

    private void WaitMarker(ulong wanted, ulong previous)
    {
        Stopwatch timer = Stopwatch.StartNew();
        ulong marker;
        while ((marker = Read(DebugData, false)) != wanted)
        {
            if (marker == Failed || marker != previous || (Read(Status, false) & 16) != 0)
                throw new InvalidOperationException("Unexpected guest marker or role error: " + Hex(marker));
            if (timer.ElapsedMilliseconds > 2000) throw new TimeoutException("Workload did not reach marker " + wanted);
            Thread.SpinWait(32);
        }
        Observe("read", DebugData, marker);
    }

    private ulong ReadLocal(int offset, bool trace)
    {
        return Host((ulong)offset, 0, 0, trace);
    }

    private void WriteLocal(int offset, ulong value, bool trace)
    {
        Host((ulong)offset, value, 0xff02, trace);
    }

    private static bool InWindow(ulong pc, int[] windows, int start)
    {
        return (pc & 3) == 0 && pc >= (ulong)windows[start] && pc < (ulong)windows[start + 1];
    }

    private string[] CheckInterrupt(int[] windows, ulong trapPc, ulong cause, ulong tval)
    {
        ulong[] raw = new ulong[7];
        for (int i = 0; i < raw.Length; ++i) raw[i] = ReadLocal(0x6000 + 8 * i, true);
        if (raw[1] <= raw[0] || raw[1] - raw[0] != 1024 || raw[2] < raw[1] || raw[2] - raw[1] > 2048 ||
            raw[5] <= raw[2] || raw[5] - raw[2] > 2048 ||
            !InWindow(raw[3], windows, 0) || !InWindow(raw[4], windows, 2) ||
            raw[6] != raw[3] || trapPc != raw[4] || cause != 0x8000000000000003UL || tval != 0)
            throw new InvalidOperationException("Unexpected interrupt window, context, or final trap: " +
                String.Join(",", Array.ConvertAll(raw, Hex)));
        return Array.ConvertAll(raw, Hex);
    }

    private static void CheckChase(byte[] output)
    {
        if (output.Length != 8200 || BitConverter.ToUInt64(output, 8192) != 0)
            throw new InvalidOperationException("DDR walk did not finish at its null terminator");
        HashSet<ulong> visited = new HashSet<ulong>();
        int regions = 0;
        for (int i = 0; i < 8192; i += 16)
        {
            ulong addr = BitConverter.ToUInt64(output, i);
            if (addr < 0x40001000UL || addr >= 0x4000A800UL || (addr & 15) != 0 || !visited.Add(addr))
                throw new InvalidOperationException("Invalid or repeated DDR node: " + Hex(addr));
            ulong relative = addr - 0x40001000UL;
            if (relative % 0x3000 >= 0x800)
                throw new InvalidOperationException("DDR node is outside the staged regions: " + Hex(addr));
            regions |= 1 << (int)(relative / 0x3000);
        }
        if (regions != 15) throw new InvalidOperationException("DDR walk did not reach all four regions");
    }

    private byte[] ReadOutput(int[] offsets, int[] sizes)
    {
        int length = 0;
        foreach (int n in sizes) length += n;
        byte[] output = new byte[length];
        int dst = 0;
        for (int r = 0; r < sizes.Length; ++r)
        {
            for (int j = 0; j < sizes[r]; j += 8)
            {
                bool sample = j % 1024 == 0 || j == sizes[r] - 8;
                ulong word = ReadLocal(offsets[r] + j, sample);
                Buffer.BlockCopy(BitConverter.GetBytes(word), 0, output, dst, 8);
                dst += 8;
            }
            if (ReadLocal(offsets[r], true) != BitConverter.ToUInt64(output, dst - sizes[r]) ||
                ReadLocal(offsets[r] + sizes[r] - 8, true) != BitConverter.ToUInt64(output, dst - 8))
                throw new InvalidOperationException("Unstable halted workload readback");
        }
        return output;
    }

    public Result Run(Stimulus s)
    {
        bool legacy = s.Kind <= 4;
        operations.Clear();
        reads = 0; writes = 0; mmioTicks = 0;
        long begin = Stopwatch.GetTimestamp();
        if (Read(0, true) != Magic || Read(1, true) != Role)
            throw new InvalidOperationException("Hammer identity changed");
        Command(4, true);
        Write(DdrBase, 0, true);
        if (Read(DdrReads, true) != 0 || Read(DdrWrites, true) != 0 || Read(Retired, true) != 0)
            throw new InvalidOperationException("Stale DDR/retirement counters after reset");
        if (legacy)
        {
            WriteLocal(0, 0xdec0deUL, false);
            WriteLocal(8, 0xa5a5a5UL, false);
        }
        WriteLocal(16, 0, false);
        for (int r = 0; r < s.ReadOffsets.Length; ++r)
            for (int j = 0; j < s.ReadSizes[r]; j += 8)
                WriteLocal(s.ReadOffsets[r] + j, 0x79625A4BB77653AFUL ^ (ulong)(s.ReadOffsets[r] + j), j == 0);
        if (s.Kind == Clint)
            for (int i = 0; i < 7; ++i) WriteLocal(0x6000 + 8 * i, UInt64.MaxValue, i == 0);
        for (int r = 0; r < s.DataOffsets.Length; ++r)
            for (int j = 0; j < s.Data[r].Length; j += 8)
                WriteLocal(s.DataOffsets[r] + j, BitConverter.ToUInt64(s.Data[r], j),
                    j % 1024 == 0 || j == s.Data[r].Length - 8);
        for (int i = 0; i < s.Program.Length; ++i)
            Host(4UL * (ulong)i, s.Program[i], 0x0f03, i % 256 == 0 || i == s.Program.Length - 1);
        Write(DebugIndex, 31, true);
        if (Read(DebugData, true) != 0) throw new InvalidOperationException("Stale completion marker");
        long runStart = Stopwatch.GetTimestamp();
        ulong roleStart = Read(Cycle, true);
        Command(1, false);
        if (s.Kind == HaltedPatch)
        {
            WaitMarker(Parked, 0);
            Command(2, true);
            ulong retiredAtPatch = Read(Retired, true);
            ulong offset = (ulong)s.PatchOffset;
            if (retiredAtPatch == 0 || Host(offset, 0, 1, true) != s.Program[s.PatchOffset / 4] || ReadLocal(40, true) != 0)
                throw new InvalidOperationException("Unexpected pre-patch instruction, release, or progress");
            Host(offset, s.PatchWord, 0x0f03, true);
            if (Host(offset, 0, 1, true) != s.PatchWord)
                throw new InvalidOperationException("Halted instruction patch did not read back");
            WriteLocal(40, 1, true);
            Command(1, false);
            WaitMarker(Done, Parked);
            if (Read(Retired, true) <= retiredAtPatch)
                throw new InvalidOperationException("No fresh retirements after the halted patch");
        }
        else WaitMarker(Done, 0);
        Command(2, true);
        ulong roleEnd = Read(Cycle, true);
        long runEnd = Stopwatch.GetTimestamp();
        ulong pc = Read(TrapPc, true), cause = Read(TrapCause, true), tval = Read(TrapValue, true);
        if (Read(Retired, true) == 0) throw new InvalidOperationException("No retired instructions");
        string[] irq = new string[0];
        if (s.Kind == Clint)
            irq = CheckInterrupt(s.IrqWindows, pc, cause, tval);
        else if (s.Kind == Privilege ? pc != 0xdc || cause != 5 || tval != 0x10010000UL : (pc | cause | tval) != 0)
            throw new InvalidOperationException("Unexpected final trap: " + Hex(pc) + "," + Hex(cause) + "," + Hex(tval));
        ulong ddrReads = Read(DdrReads, true), ddrWrites = Read(DdrWrites, true);
        bool trafficOk;
        switch (s.Kind)
        {
            case 2: trafficOk = ddrReads == 2UL * (ulong)s.Size && ddrWrites == ddrReads; break;
            case Sort: trafficOk = ddrReads > 1028 && ddrWrites > 514; break;
            case Gemm: trafficOk = ddrReads == 8448 && ddrWrites == 768; break;
            case Chase: trafficOk = ddrReads == 1024 && ddrWrites == 1024; break;
            default: trafficOk = (ddrReads | ddrWrites) == 0; break;
        }
        if (!trafficOk)
            throw new InvalidOperationException("Unexpected workload DDR reads/writes: " + ddrReads + "/" + ddrWrites);
        ulong cycles = ReadLocal(16, true);
        if (cycles == 0 || cycles > Int64.MaxValue || roleEnd <= roleStart || cycles > roleEnd - roleStart)
            throw new InvalidOperationException("Invalid guest cycle window");
        byte[] output = legacy ? ReadOutput(new int[] { 0 }, new int[] { 16 }) : ReadOutput(s.ReadOffsets, s.ReadSizes);
        if (s.Kind == Chase) CheckChase(output);
        StringBuilder outputHex = new StringBuilder(2 * output.Length);
        foreach (byte value in output) outputHex.Append(value.ToString("x2", CultureInfo.InvariantCulture));
        long end = Stopwatch.GetTimestamp();
        return new Result { Cycles = (long)cycles, RoleCycleWindow = roleEnd - roleStart,
            StartToHaltNs = Ns(runEnd-runStart), EndToEndNs = Ns(end-begin), SetupNs = Ns(runStart-begin),
            ReadbackNs = Ns(end-runEnd), MmioCallNs = Ns(mmioTicks), Reads = reads, Writes = writes,
            DdrReadCount = ddrReads, DdrWriteCount = ddrWrites, LastTrap = Array.ConvertAll(new ulong[] { pc, cause, tval }, Hex),
            InterruptObservations = irq, OutputHex = outputHex.ToString(), Transactions = operations.ToArray() };
    }

    public void Dispose() { handle.Dispose(); }
}
