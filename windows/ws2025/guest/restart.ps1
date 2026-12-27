# Restarts the build VM between two steps. Packer keeps sending commands while
# Windows shuts down, and one that is cut off by the restart is never answered:
# Packer then waits for ever, because its restart time limit does not cover that
# call. So remote access stops first, and Windows restarts after that.
# The file restart-pending exists until remote access has stopped; Packer's check
# (restart_check_command) waits while it exists, so it cannot pass too early.
$ErrorActionPreference = 'Stop'
$dir = 'C:\ProgramData\xcloud'
Set-Content "$dir\restart-pending" '1'
@'
Start-Sleep -Seconds 5
Stop-Service WinRM -Force
Remove-Item C:\ProgramData\xcloud\restart-pending -Force
# Packer's own test for a restart may have planned one a minute from now.
shutdown.exe /a
shutdown.exe /r /f /t 0
'@ | Set-Content "$dir\restart-now.ps1" -Encoding ascii
$action = New-ScheduledTaskAction -Execute powershell.exe -Argument "-NoProfile -ExecutionPolicy Bypass -File $dir\restart-now.ps1"
Register-ScheduledTask -TaskName ximages-restart -Force -User SYSTEM -RunLevel Highest -Action $action | Out-Null
Start-ScheduledTask -TaskName ximages-restart
exit 0
