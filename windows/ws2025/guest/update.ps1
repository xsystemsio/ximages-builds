# One round of Windows Update on the build VM. The update API refuses a remote
# session, so the work runs as SYSTEM in a scheduled task and this script follows
# it. Packer restarts the VM between rounds. -Last fails when anything other than
# the daily Defender definitions is still offered.
param([switch]$Last)
$ErrorActionPreference = 'Stop'
$dir = 'C:\ProgramData\xcloud'
$state = "$dir\wu-state.txt"
@'
$state = 'C:\ProgramData\xcloud\wu-state.txt'
try {
  $session = New-Object -ComObject Microsoft.Update.Session
  $found = $session.CreateUpdateSearcher().Search("IsInstalled=0 and IsHidden=0 and Type='Software'").Updates
  $list = New-Object -ComObject Microsoft.Update.UpdateColl
  foreach ($u in $found) { if (-not $u.EulaAccepted) { $u.AcceptEula() }; [void]$list.Add($u); Add-Content $state "offered: $($u.Title)" }
  if ($list.Count -eq 0) { Add-Content $state 'DONE none'; exit }
  if (Test-Path 'C:\ProgramData\xcloud\wu-list-only') { Add-Content $state 'DONE listed'; exit }
  Add-Content $state 'downloading'
  $d = $session.CreateUpdateDownloader(); $d.Updates = $list
  Add-Content $state "download result $($d.Download().ResultCode)"
  $i = $session.CreateUpdateInstaller(); $i.Updates = $list
  $r = $i.Install()
  Add-Content $state "DONE install result $($r.ResultCode), restart $($r.RebootRequired)"
} catch { Add-Content $state "DONE error $_" }
'@ | Set-Content "$dir\wu.ps1" -Encoding ascii
if ($Last) { Set-Content "$dir\wu-list-only" '1' }
Set-Content $state 'started'
$action = New-ScheduledTaskAction -Execute powershell.exe -Argument "-NoProfile -ExecutionPolicy Bypass -File $dir\wu.ps1"
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero)
Register-ScheduledTask -TaskName ximages-wu -Force -User SYSTEM -RunLevel Highest -Action $action -Settings $settings | Out-Null
Start-ScheduledTask -TaskName ximages-wu
$shown = 0; $began = Get-Date
while ($true) {
  Start-Sleep -Seconds 20
  $lines = @(Get-Content $state)
  $lines | Select-Object -Skip $shown | ForEach-Object { Write-Host "  $_" }
  $shown = $lines.Count
  if ($lines[-1] -like 'DONE*') { break }
  # A task that ended without a result was stopped by an update; the next round goes on.
  if ((Get-ScheduledTask ximages-wu).State -ne 'Running') { Write-Host '  the round was stopped before it finished'; break }
  $min = ((Get-Date) - $began).TotalMinutes
  Write-Host ("  {0:N1} min" -f $min)
  if ($min -gt 110) { throw 'the update round took more than 110 minutes' }
}
if ($Last) {
  if ($lines[-1] -like 'DONE error*') { throw $lines[-1] }
  $left = $lines | Where-Object { $_ -like 'offered:*' -and $_ -notmatch 'KB2267602|KB4052623|KB890830' }
  if ($left) { throw "updates are still offered: $($left -join '; ')" }
}
exit 0
