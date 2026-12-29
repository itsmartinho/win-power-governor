# win-power-governor

Zero-subprocess Win32 P/Invoke primitives for Windows laptop thermal governance and safe background-worker CPU scheduling from PowerShell / .NET.

## Why?
1. **No `powercfg.exe` process churn or locale parsing:** Calling `powercfg.exe` in a 5-second thermal governor loop spawns child processes constantly and breaks across non-English Windows locales. `WinPowerPlan` calls `powrprof.dll` directly (`PowerGetActiveScheme`, `PowerRead*ValueIndex`, `PowerWrite*ValueIndex`, `PowerSetActiveScheme`) with readback verification.
2. **PID-reuse-safe CPU Sets & Priority throttling:** `WorkerScheduling` wraps `SetProcessDefaultCpuSetMasks`, `SetProcessAffinityMask`, and `SetPriorityClass` on a single opened handle while checking:
   - Exact Win32 `GetProcessTimes` creation timestamp (prevents acting on a recycled PID)
   - Current-user SID match (`OpenProcessToken`)
   - Foreground window guard (never throttles the active interactive app)
   - Prior-state match (never overwrites a manual override)

## Usage

```powershell
# Load both WinPowerPlan and WorkerScheduling types
. .\Load-WinPowerGovernor.ps1

# Read active Windows power scheme and AC max processor state (zero subprocesses)
$scheme = [WinPowerPlan]::GetActiveSchemeGuid()
[WinPowerPlan]::Read($scheme, [WinPowerPlan]::SettingMaxState, $false)

# Inspect physical core bitmasks and a background worker process
$cores = [WorkerScheduling]::Cores()
$info  = [WorkerScheduling]::Inspect($somePid, 0)

# Example: restrict a background build worker to the last 2 physical cores via Windows CPU Sets
if ($info -and $cores.Length -ge 4) {
    $mask = $cores[$cores.Length - 2] -bor $cores[$cores.Length - 1]
    [WorkerScheduling]::Change($info.Id, $info.Born, $true, $info.CpuSet, $mask)
}
```

## Testing

All tests are strictly **read-only** (never modify live power plans or process scheduling):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-WinPowerGovernor.ps1
```

## License

MIT — see [LICENSE](LICENSE).
