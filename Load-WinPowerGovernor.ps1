# Load-WinPowerGovernor.ps1
# Loads WinPowerPlan (powrprof.dll) and WorkerScheduling (kernel32/advapi32/user32) into the current PowerShell session.
. (Join-Path $PSScriptRoot 'PowerApi.ps1')

if (-not ('WorkerScheduling' -as [type])) {
    Add-Type -ErrorAction Stop -Path (Join-Path $PSScriptRoot 'WorkerScheduling.cs')
}
