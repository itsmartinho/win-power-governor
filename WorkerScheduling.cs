// WorkerScheduling.cs
// Windows x64 (single processor group) safe process CPU Set, Affinity, and Priority helper.
// Guards against PID reuse (creation time check), cross-user access (SID check),
// foreground window throttling, and overwriting external manual overrides.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Principal;
using Microsoft.Win32.SafeHandles;

public static class WorkerScheduling {
    [StructLayout(LayoutKind.Sequential, Size = 32)]
    struct ProcessorInfo {
        public ulong Mask;
        public int Relation;
    }

    [StructLayout(LayoutKind.Sequential, Size = 16)]
    struct GroupMask {
        public ulong Mask;
        public ushort Group;
    }

    [DllImport("kernel32.dll")] static extern bool GetLogicalProcessorInformation([Out] ProcessorInfo[] info, ref uint size);
    [DllImport("kernel32.dll")] static extern SafeProcessHandle OpenProcess(int rights, bool inherit, int id);
    [DllImport("kernel32.dll")] static extern bool GetProcessTimes(SafeProcessHandle h, out long start, out long stop, out long kernel, out long user);
    [DllImport("kernel32.dll")] static extern bool GetProcessAffinityMask(SafeProcessHandle h, out ulong process, out ulong system);
    [DllImport("kernel32.dll")] static extern bool SetProcessAffinityMask(SafeProcessHandle h, ulong mask);
    [DllImport("kernel32.dll")] static extern bool GetProcessDefaultCpuSetMasks(SafeProcessHandle h, out GroupMask mask, ushort count, out ushort needed);
    [DllImport("kernel32.dll")] static extern bool SetProcessDefaultCpuSetMasks(SafeProcessHandle h, GroupMask[] mask, ushort count);
    [DllImport("kernel32.dll")] static extern int GetPriorityClass(SafeProcessHandle h);
    [DllImport("kernel32.dll")] static extern bool SetPriorityClass(SafeProcessHandle h, int priority);
    [DllImport("advapi32.dll")] static extern bool OpenProcessToken(SafeProcessHandle h, int access, out SafeAccessTokenHandle token);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr window, out int id);

    public static int Foreground() {
        int id = 0;
        GetWindowThreadProcessId(GetForegroundWindow(), out id);
        return id;
    }

    /// <summary>
    /// Returns sorted logical-processor bitmasks for each physical CPU core in processor group 0.
    /// </summary>
    public static ulong[] Cores() {
        if (IntPtr.Size != 8 || Environment.ProcessorCount > 64) return new ulong[0];
        uint size = 0;
        GetLogicalProcessorInformation(null, ref size);
        if (size == 0 || size % 32 != 0) return new ulong[0];
        var info = new ProcessorInfo[size / 32];
        if (!GetLogicalProcessorInformation(info, ref size)) return new ulong[0];
        var cores = new List<ulong>();
        foreach (var row in info) {
            if (row.Relation == 0) cores.Add(row.Mask);
        }
        cores.Sort();
        return cores.ToArray();
    }

    static readonly SecurityIdentifier userId = CurrentUser();
    static SecurityIdentifier CurrentUser() {
        using (var identity = WindowsIdentity.GetCurrent()) return identity.User;
    }

    static bool SameUser(SafeProcessHandle h) {
        if (userId == null) return false;
        SafeAccessTokenHandle token;
        if (!OpenProcessToken(h, 8, out token)) return false;
        using (token)
        using (var user = new WindowsIdentity(token.DangerousGetHandle())) {
            return userId.Equals(user.User);
        }
    }

    static long Identity(SafeProcessHandle h) {
        long start, end, kernel, user;
        return GetProcessTimes(h, out start, out end, out kernel, out user) ? start : 0;
    }

    static bool TryGetMask(SafeProcessHandle h, out ulong mask) {
        GroupMask result;
        ushort count;
        if (!GetProcessDefaultCpuSetMasks(h, out result, 1, out count) ||
            (count > 0 && result.Group != 0)) {
            mask = 0;
            return false;
        }
        mask = count == 0 ? 0 : result.Mask;
        return true;
    }

    static bool IsValidPriorityClass(ulong value) {
        return value == 0x00000040 || // IDLE_PRIORITY_CLASS
               value == 0x00004000 || // BELOW_NORMAL_PRIORITY_CLASS
               value == 0x00000020 || // NORMAL_PRIORITY_CLASS
               value == 0x00008000 || // ABOVE_NORMAL_PRIORITY_CLASS
               value == 0x00000080 || // HIGH_PRIORITY_CLASS
               value == 0x00000100;   // REALTIME_PRIORITY_CLASS
    }

    static bool IsLimitingPriorityClass(ulong value) {
        return value == 0x00004000 || value == 0x00000040; // BELOW_NORMAL or IDLE
    }

    public sealed class Settings {
        public int Id;
        public long Born;
        public int Priority;
        public ulong CpuSet;
        public ulong Affinity;
        public ulong SystemMask;
    }

    /// <summary>
    /// Inspects a process owned by the current user, matching creation time (allowing WMI 100ns truncation).
    /// Pass expectedFileTime = 0 to inspect without a WMI pre-check.
    /// </summary>
    public static Settings Inspect(int id, long expectedFileTime) {
        using (var h = OpenProcess(0x1000, false, id)) {
            if (h.IsInvalid) return null;
            long born = Identity(h);
            ulong current, system, cpuSet;
            if (born == 0 || (expectedFileTime != 0 && born / 10 != expectedFileTime / 10) ||
                !SameUser(h) || !GetProcessAffinityMask(h, out current, out system) ||
                !TryGetMask(h, out cpuSet)) {
                return null;
            }
            return new Settings {
                Id = id,
                Born = born,
                Priority = GetPriorityClass(h),
                CpuSet = cpuSet,
                Affinity = current,
                SystemMask = system
            };
        }
    }

    /// <summary>
    /// Updates inheritable process affinity only if PID lifetime, user SID, prior mask, and foreground checks hold.
    /// Returns: 0 = applied, 1 = skipped (PID reuse / manual override / foreground), 2 = unavailable / invalid mask.
    /// </summary>
    public static int SetAffinity(int id, long born, ulong before, ulong after) {
        using (var h = OpenProcess(0x1000 | 0x0200, false, id)) {
            if (h.IsInvalid) return 2;
            if (Identity(h) != born || !SameUser(h)) return 1;
            ulong current, system, cpuSet;
            if (!GetProcessAffinityMask(h, out current, out system) || !TryGetMask(h, out cpuSet)) return 2;
            if (after == 0 || (after & ~system) != 0) return 2;
            if (current != before) return 1;
            if (after != system && (current != system || cpuSet != 0 || id == Foreground())) return 1;
            return SetProcessAffinityMask(h, after) &&
                GetProcessAffinityMask(h, out current, out system) && current == after ? 0 : 2;
        }
    }

    /// <summary>
    /// Updates either CPU Set mask (useCpuSet = true) or Priority Class (useCpuSet = false) on one verified handle.
    /// Returns: 0 = applied, 1 = skipped (PID reuse / manual override / foreground), 2 = unavailable / invalid value.
    /// </summary>
    public static int Change(int id, long born, bool useCpuSet, ulong before, ulong after) {
        using (var h = OpenProcess(0x1000 | 0x0200 | 0x2000, false, id)) {
            if (h.IsInvalid) return 2;
            if (!useCpuSet && !IsValidPriorityClass(after)) return 2;
            bool limiting = useCpuSet ? after != 0 : IsLimitingPriorityClass(after);
            if (Identity(h) != born || !SameUser(h) || (limiting && id == Foreground())) return 1;
            if (!useCpuSet) {
                if ((ulong)GetPriorityClass(h) != before) return 1;
                return SetPriorityClass(h, (int)after) && GetPriorityClass(h) == (int)after ? 0 : 2;
            }
            ulong current, system, currentCpuSet;
            if (!GetProcessAffinityMask(h, out current, out system) || !TryGetMask(h, out currentCpuSet)) return 2;
            if (after != 0 && (after & ~system) != 0) return 2;
            if (currentCpuSet != before) return 1;
            if (after != 0 && current != system) return 1;
            var masks = after == 0 ? null : new GroupMask[] { new GroupMask { Mask = after } };
            ulong verifiedCpuSet;
            return SetProcessDefaultCpuSetMasks(h, masks, (ushort)(after == 0 ? 0 : 1)) &&
                TryGetMask(h, out verifiedCpuSet) && verifiedCpuSet == after ? 0 : 2;
        }
    }
}
