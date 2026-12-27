# From here on the build VM works by itself: restart, install every update that
# Microsoft offers, restart, and again until nothing is left; then seal.ps1.
# Packer only waits for the VM to power off. Remote commands are not used,
# because installing updates stops and restarts the service that answers them.
#
# "finish.ps1 -Start" plans the work and restarts. The task then runs at every
# start of Windows, and every five minutes in case an update stopped it.
# Progress goes to the serial port, which the workflow shows.
param([switch]$Start)
$ErrorActionPreference = 'Stop'
$dir = 'C:\ProgramData\xcloud'

if ($Start) {
  $action = New-ScheduledTaskAction -Execute powershell.exe -Argument "-NoProfile -ExecutionPolicy Bypass -File $dir\finish.ps1"
  $triggers = (New-ScheduledTaskTrigger -AtStartup),
    (New-ScheduledTaskTrigger -Once -At '2020-01-01' -RepetitionInterval (New-TimeSpan -Minutes 5))
  $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries
  Set-Content "$dir\finish-round.txt" '-1'
  Register-ScheduledTask -TaskName ximages-finish -Force -User SYSTEM -RunLevel Highest -Action $action -Trigger $triggers -Settings $settings | Out-Null
  Start-ScheduledTask -TaskName ximages-finish
  exit 0
}

function Log([string]$m) {
  $port = New-Object System.IO.Ports.SerialPort 'COM1', 115200
  $port.Open(); $port.WriteLine("$(Get-Date -Format s) $m"); $port.Close()
}
# The script stays until Windows ends it, so the task cannot start a second time
# while Windows shuts down.
function Stop-Windows([string]$How) { shutdown.exe $How /f /t 5; Start-Sleep -Seconds 7200; exit }

$round = [int](Get-Content "$dir\finish-round.txt") + 1
Set-Content "$dir\finish-round.txt" $round
if ($round -eq 0) { Start-Sleep -Seconds 10; Log 'restart before the first round'; Stop-Windows '/r' }
if ($round -gt 10) { Log 'UPDATE-FAILED: updates are still offered after ten rounds'; Stop-Windows '/s' }

try {
  Log "round ${round}: searching"
  $session = New-Object -ComObject Microsoft.Update.Session
  $found = @($session.CreateUpdateSearcher().Search("IsInstalled=0 and IsHidden=0 and Type='Software'").Updates | ForEach-Object { $_ })
  $found | ForEach-Object { Log "offered: $($_.Title)" }
  # Defender's definitions and the removal tool are renewed all the time.
  $left = @($found | Where-Object { $_.Title -notmatch 'KB2267602|KB4052623|KB890830' })
  $done = $found.Count -eq 0 -or ($left.Count -eq 0 -and $round -gt 1)
  if (-not $done) {
    $list = New-Object -ComObject Microsoft.Update.UpdateColl
    foreach ($u in $found) { if (-not $u.EulaAccepted) { $u.AcceptEula() }; [void]$list.Add($u) }
    Log 'downloading'
    $d = $session.CreateUpdateDownloader(); $d.Updates = $list
    Log "download result $($d.Download().ResultCode)"
    $i = $session.CreateUpdateInstaller(); $i.Updates = $list
    Log 'installing'
    $r = $i.Install()
    Log "install result $($r.ResultCode), restart $($r.RebootRequired)"
  }
} catch {
  # The network or the update service may not be up yet: the next round tries again.
  $done = $false
  Log "round ${round} stopped: $_"
  Start-Sleep -Seconds 60
}
if (-not $done) { Stop-Windows '/r' }
Log 'UPDATES-OK'
& "$dir\seal.ps1"
Start-Sleep -Seconds 7200
