# PowerApi.ps1
# Zero-subprocess, locale-independent Win32 powrprof.dll wrapper for Windows power plans.
# Avoids spawning powercfg.exe or parsing localized text output inside thermal/governor loops.

if (-not ('WinPowerPlan' -as [type])) {
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class WinPowerPlan {
    public static readonly Guid BalancedScheme = new Guid("381b4222-f694-41f0-9685-ff5bb260df2e");
    public static readonly Guid ProcessorSubgroup = new Guid("54533251-82be-4824-96c1-47b60b740d00");

    public static readonly Guid SettingIdleDisable = new Guid("5d76a2ca-e8c0-402f-a133-2158492d58ad");
    public static readonly Guid SettingMinState    = new Guid("893dee8e-2bef-41e0-89c6-b55d0929964c");
    public static readonly Guid SettingMaxState    = new Guid("bc5038f7-23e0-4960-96da-33abaf5935ec");
    public static readonly Guid SettingBoostMode   = new Guid("be337238-0d82-4146-a960-4f3749d470c7");
    public static readonly Guid SettingMaxFreqMhz  = new Guid("75b0ae3f-bce0-45a7-8c89-c9611c25e100");

    [DllImport("powrprof.dll")] static extern int PowerGetActiveScheme(IntPtr root, out IntPtr plan);
    [DllImport("powrprof.dll")] static extern int PowerSetActiveScheme(IntPtr root, ref Guid plan);
    [DllImport("powrprof.dll")] static extern int PowerReadACValueIndex(IntPtr root, ref Guid plan, ref Guid group, ref Guid key, out uint value);
    [DllImport("powrprof.dll")] static extern int PowerReadDCValueIndex(IntPtr root, ref Guid plan, ref Guid group, ref Guid key, out uint value);
    [DllImport("powrprof.dll")] static extern int PowerWriteACValueIndex(IntPtr root, ref Guid plan, ref Guid group, ref Guid key, uint value);
    [DllImport("powrprof.dll")] static extern int PowerWriteDCValueIndex(IntPtr root, ref Guid plan, ref Guid group, ref Guid key, uint value);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr ptr);

    static void Check(int status) {
        if (status != 0) throw new Win32Exception(status);
    }

    public static Guid GetActiveSchemeGuid() {
        IntPtr plan = IntPtr.Zero;
        Check(PowerGetActiveScheme(IntPtr.Zero, out plan));
        if (plan == IntPtr.Zero) throw new InvalidOperationException("PowerGetActiveScheme returned a null pointer.");
        try { return (Guid)Marshal.PtrToStructure(plan, typeof(Guid)); }
        finally { LocalFree(plan); }
    }

    public static bool IsBalanced() {
        return GetActiveSchemeGuid() == BalancedScheme;
    }

    public static uint Read(Guid scheme, Guid setting, bool dc) {
        uint value;
        Guid group = ProcessorSubgroup;
        if (dc) Check(PowerReadDCValueIndex(IntPtr.Zero, ref scheme, ref group, ref setting, out value));
        else Check(PowerReadACValueIndex(IntPtr.Zero, ref scheme, ref group, ref setting, out value));
        return value;
    }

    public static uint ReadBalanced(Guid setting, bool dc) {
        return Read(BalancedScheme, setting, dc);
    }

    public static void Write(Guid scheme, Guid setting, uint value, bool dc) {
        Guid group = ProcessorSubgroup;
        if (dc) Check(PowerWriteDCValueIndex(IntPtr.Zero, ref scheme, ref group, ref setting, value));
        else Check(PowerWriteACValueIndex(IntPtr.Zero, ref scheme, ref group, ref setting, value));
    }

    /// <summary>
    /// Applies an AC processor frequency cap (MHz; 0 = uncapped) and boost/max-state policy
    /// on the given power scheme, activates it, and verifies readback.
    /// </summary>
    public static void ApplyThermalStep(Guid scheme, uint maxFreqMhz, uint boostMode, uint maxStatePct) {
        if (maxStatePct > 100) throw new ArgumentOutOfRangeException("maxStatePct");
        if (boostMode > 6) throw new ArgumentOutOfRangeException("boostMode");
        Write(scheme, SettingMaxFreqMhz, maxFreqMhz, false);
        Write(scheme, SettingMaxState, maxStatePct, false);
        Write(scheme, SettingBoostMode, boostMode, false);
        Check(PowerSetActiveScheme(IntPtr.Zero, ref scheme));
        if (Read(scheme, SettingMaxFreqMhz, false) != maxFreqMhz ||
            Read(scheme, SettingMaxState, false) != maxStatePct ||
            Read(scheme, SettingBoostMode, false) != boostMode) {
            throw new InvalidOperationException("Power policy readback verification failed.");
        }
    }
}
'@
}
