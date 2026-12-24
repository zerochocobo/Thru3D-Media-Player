using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

// Only the launcher holds the unnamed job handle. Windows 10+ adds the engine
// during creation, before its first instruction. A crash cannot orphan a
// suspended process between CreateProcess and AssignProcessToJobObject.
internal static class PlayerJob {
    const int ExtendedLimitInformation = 9, BasicAccountingInformation = 1;
    const uint KillOnClose = 0x2000, ExtendedStartup = 0x80000, NoWindow = 0x08000000;
    // A headset frame is due every 11 ms, however busy the PC is. Helpers started by the engine stay normal.
    const uint HighPriority = 0x80;
    const int JobList = 0x2000D;

    [StructLayout(LayoutKind.Sequential)]
    struct Limits {
        public long ProcessTime, JobTime;
        public uint Flags;
        public UIntPtr MinWorkingSet, MaxWorkingSet;
        public uint ActiveLimit;
        public UIntPtr Affinity;
        public uint Priority, Scheduling;
        public ulong Reads, Writes, Others, ReadBytes, WriteBytes, OtherBytes;
        public UIntPtr ProcessMemory, JobMemory, PeakProcess, PeakJob;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Accounting {
        public long User, Kernel, PeriodUser, PeriodKernel;
        public uint Faults, Total, Active, Terminated;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Startup {
        public int Size;
        public IntPtr Reserved, Desktop, Title;
        public uint X, Y, Width, Height, Cols, Rows, Fill, Flags;
        public ushort Show, ReservedSize;
        public IntPtr ReservedData, Input, Output, Error, Attributes;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Child {
        public IntPtr Process, Thread;
        public uint Pid, Tid;
    }

    [DllImport("kernel32.dll", SetLastError=true)]
    static extern IntPtr CreateJobObjectW(IntPtr security, IntPtr name);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool SetInformationJobObject(IntPtr job, int type, ref Limits limits, int size);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool QueryInformationJobObject(IntPtr job, int type, out Accounting info, int size, IntPtr returned);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool UpdateProcThreadAttribute(IntPtr list, int flags, IntPtr attribute, IntPtr value,
        IntPtr size, IntPtr previous, IntPtr returned);
    [DllImport("kernel32.dll")]
    static extern void DeleteProcThreadAttributeList(IntPtr list);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool CreateProcessW(string exe, StringBuilder command, IntPtr processAttributes,
        IntPtr threadAttributes, bool inheritHandles, uint flags, IntPtr environment,
        string workingDirectory, ref Startup startup, out Child child);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern uint WaitForSingleObject(IntPtr handle, uint ms);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetExitCodeProcess(IntPtr process, out int code);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);

    static Child Start(IntPtr job, string exe, StringBuilder command, string folder) {
        IntPtr size = IntPtr.Zero;
        InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref size);
        if (size == IntPtr.Zero) throw new Win32Exception();
        var startup = new Startup { Size = Marshal.SizeOf(typeof(Startup)) };
        startup.Attributes = Marshal.AllocHGlobal(size);
        IntPtr value = IntPtr.Zero;
        bool initialized = false;
        try {
            initialized = InitializeProcThreadAttributeList(startup.Attributes, 1, 0, ref size);
            if (!initialized) throw new Win32Exception();
            value = Marshal.AllocHGlobal(IntPtr.Size);
            Marshal.WriteIntPtr(value, job);
            if (!UpdateProcThreadAttribute(startup.Attributes, 0, new IntPtr(JobList), value,
                    new IntPtr(IntPtr.Size), IntPtr.Zero, IntPtr.Zero)) throw new Win32Exception();
            Child child;
            if (!CreateProcessW(exe, command, IntPtr.Zero, IntPtr.Zero, false,
                    ExtendedStartup | NoWindow | HighPriority,
                    IntPtr.Zero, folder, ref startup, out child)) throw new Win32Exception();
            return child;
        } finally {
            if (initialized) DeleteProcThreadAttributeList(startup.Attributes);
            Marshal.FreeHGlobal(value);
            Marshal.FreeHGlobal(startup.Attributes);
        }
    }

    public static int Run(string exe, StringBuilder command, string folder) {
        IntPtr job = CreateJobObjectW(IntPtr.Zero, IntPtr.Zero);
        if (job == IntPtr.Zero) throw new Win32Exception();
        try {
            var limits = new Limits { Flags = KillOnClose };
            if (!SetInformationJobObject(job, ExtendedLimitInformation, ref limits,
                    Marshal.SizeOf(typeof(Limits)))) throw new Win32Exception();
            Child child = Start(job, exe, command, folder);
            CloseHandle(child.Thread);
            try {
                int code;
                if (WaitForSingleObject(child.Process, UInt32.MaxValue) != 0 ||
                        !GetExitCodeProcess(child.Process, out code)) throw new Win32Exception();
                // Allow EOF handlers to flush and remove temporary profiles. Hung
                // readers cannot keep the launcher or the rest of the tree alive.
                for (int i = 0; i < 40; i++) {
                    Accounting info;
                    if (!QueryInformationJobObject(job, BasicAccountingInformation, out info,
                            Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero) || info.Active == 0) break;
                    Thread.Sleep(50);
                }
                return code;
            } finally { CloseHandle(child.Process); }
        } finally { CloseHandle(job); }
    }
}
