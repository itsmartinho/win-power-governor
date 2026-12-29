# Read-only unit tests for win-power-governor (never mutates power plans or live process settings)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'Load-WinPowerGovernor.ps1')

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
}

# 1. powrprof.dll read-only checks
$activeScheme = [WinPowerPlan]::GetActiveSchemeGuid()
Assert-True ($activeScheme -ne [Guid]::Empty) 'GetActiveSchemeGuid returns non-empty GUID'

$acMax = [WinPowerPlan]::Read($activeScheme, [WinPowerPlan]::SettingMaxState, $false)
Assert-True ($acMax -ge 0 -and $acMax -le 100) "Read(SettingMaxState, AC) in 0..100 (got $acMax)"

# 2. WorkerScheduling physical core topology & self-inspection checks
$cores = [WorkerScheduling]::Cores()
Assert-True ($cores.Length -ge 1) "Cores() discovered at least 1 physical core (got $($cores.Length))"
$combined = [uint64]0
foreach ($m in $cores) {
    Assert-True ($m -gt 0) 'Each core mask is non-zero'
    $combined = $combined -bor $m
}
Assert-True ($combined -gt 0) 'Combined core mask is non-zero'

# 3. Inspect current PowerShell process with exact creation time & reject bogus creation time (PID-reuse guard)
$me = [WorkerScheduling]::Inspect($PID, 0)
Assert-True ($null -ne $me) 'Inspect(self, 0) succeeds for current user process'
Assert-True ($me.Id -eq $PID) 'Inspect returns matching PID'
Assert-True ($me.Born -gt 0) 'Inspect captures exact Win32 FileTime creation timestamp'
Assert-True ($me.SystemMask -gt 0) 'Inspect returns non-zero system affinity mask'

$mismatch = [WorkerScheduling]::Inspect($PID, 123456789)
Assert-True ($null -eq $mismatch) 'Inspect rejects mismatched creation time (PID-reuse guard)'

# 4. Change() with wrong `born` must return 1 (skipped) without touching the process
$rc = [WorkerScheduling]::Change($PID, $me.Born + 1000, $false, [uint64]$me.Priority, [uint64]0x4000)
Assert-True ($rc -eq 1) "Change() with stale creation timestamp returns 1 (got $rc)"

# 5. Read-only validation guards (invalid priority class, out-of-range masks, invalid thermal policy args)
$rcBadPrio = [WorkerScheduling]::Change($PID, $me.Born, $false, [uint64]$me.Priority, [uint64]0)
Assert-True ($rcBadPrio -eq 2) "Change() rejects invalid priority class 0 with 2 (got $rcBadPrio)"

$rcZeroAff = [WorkerScheduling]::SetAffinity($PID, $me.Born, $me.Affinity, [uint64]0)
Assert-True ($rcZeroAff -eq 2) "SetAffinity() rejects zero mask with 2 (got $rcZeroAff)"

$invalidMask = [uint64](-bnot $me.SystemMask)
if ($invalidMask -ne 0) {
    $rcOobAff = [WorkerScheduling]::SetAffinity($PID, $me.Born, $me.Affinity, $invalidMask)
    Assert-True ($rcOobAff -eq 2) "SetAffinity() rejects out-of-range mask with 2 (got $rcOobAff)"
    $rcOobSet = [WorkerScheduling]::Change($PID, $me.Born, $true, $me.CpuSet, $invalidMask)
    Assert-True ($rcOobSet -eq 2) "Change() rejects out-of-range CPU Set mask with 2 (got $rcOobSet)"
}

$threwState = $false
try { [WinPowerPlan]::ApplyThermalStep($activeScheme, 0, 0, 101) } catch [System.ArgumentOutOfRangeException] { $threwState = $true }
Assert-True $threwState 'ApplyThermalStep rejects maxStatePct > 100 before writing'

$threwBoost = $false
try { [WinPowerPlan]::ApplyThermalStep($activeScheme, 0, 7, 100) } catch [System.ArgumentOutOfRangeException] { $threwBoost = $true }
Assert-True $threwBoost 'ApplyThermalStep rejects boostMode > 6 before writing'

Write-Host "PASS: All win-power-governor read-only P/Invoke tests passed (cores=$($cores.Length), activeScheme=$activeScheme)"
