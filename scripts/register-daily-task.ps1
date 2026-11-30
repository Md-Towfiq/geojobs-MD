<#
.SYNOPSIS
  Registers a daily Windows Scheduled Task (current user, no admin required) to refresh GeoDispatch jobs every morning.
#>
param(
    [string]$Time = "08:30",
    [switch]$Unregister
)

$TaskName = "GeoDispatch-DailyGISJobRefresh"
$RootDir = Split-Path -Parent $PSScriptRoot
$FetchScript = Join-Path $PSScriptRoot "fetch-jobs.ps1"

if ($Unregister) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-Host "Removed scheduled task '$TaskName'." -ForegroundColor Yellow
    exit 0
}

$action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$FetchScript`" -Quiet"
$trigger = New-ScheduledTaskTrigger -Daily -At $Time
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Description "Daily live refresh of Esri, Middle East & Remote GIS jobs for GeoDispatch." -Force | Out-Null
Write-Host "Registered daily task '$TaskName' at $Time (no admin rights required)." -ForegroundColor Green
Write-Host "To remove later, run: powershell -ExecutionPolicy Bypass -File scripts\register-daily-task.ps1 -Unregister" -ForegroundColor Gray
