# Last step on the build VM, as SYSTEM from a scheduled task (it takes away the
# remote access Packer uses). Removes everything that belongs to the build, then
# generalizes and powers off. The outcome goes to the serial port, where the
# workflow reads it: SEAL-OK is written only when sysprep is about to power off.
$dir = 'C:\ProgramData\xcloud'
$port = New-Object System.IO.Ports.SerialPort 'COM1', 115200
$port.Open()
function Log([string]$m) { $port.WriteLine("$(Get-Date -Format s) $m") }
try {
  $ErrorActionPreference = 'Stop'
  Log 'sealing'
  # Some cumulative updates add an unused recovery partition after C:, which
  # would stop C: growing on a VM.
  $c = Get-Partition -DriveLetter C
  $re = (reagentc.exe /info | Select-String 'Windows RE location').Line
  foreach ($p in (Get-Partition -DiskNumber $c.DiskNumber | Where-Object { $_.Offset -gt $c.Offset })) {
    if ($re -match "partition$($p.PartitionNumber)\\") { throw "the recovery environment is on partition $($p.PartitionNumber), after C:" }
    Remove-Partition -DiskNumber $c.DiskNumber -PartitionNumber $p.PartitionNumber -Confirm:$false
    Log "removed unused partition $($p.PartitionNumber)"
  }
  $max = (Get-PartitionSupportedSize -DriveLetter C).SizeMax
  if ($max -gt (Get-Partition -DriveLetter C).Size + 1MB) { Resize-Partition -DriveLetter C -Size $max }

  Log 'cleaning up the component store'
  Dism.exe /Online /Cleanup-Image /StartComponentCleanup /Quiet | Out-Null
  Log "dism exit $LASTEXITCODE"

  # Remote management as Windows ships it: no basic sign-in, no clear text.
  winrm.cmd set winrm/config/service/auth '@{Basic="false"}' | Out-Null
  winrm.cmd set winrm/config/service '@{AllowUnencrypted="false"}' | Out-Null
  netsh.exe advfirewall firewall delete rule name="WinRM-HTTP" | Out-Null

  # The build's automatic sign-in and its password.
  $logon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
  Set-ItemProperty $logon -Name AutoAdminLogon -Value '0'
  Remove-ItemProperty $logon -Name DefaultPassword, AutoLogonCount -ErrorAction SilentlyContinue
  Remove-Item C:\Windows\Panther\unattend.xml, C:\Windows\Panther\Unattend\unattend.xml, C:\Windows\System32\Sysprep\unattend.xml -Force -ErrorAction SilentlyContinue

  # The guest agent answers only once a VM has finished its first start
  # (ready.ps1), so "the agent answers" means "the VM is ready".
  Set-Service QEMU-GA -StartupType Manual

  Unregister-ScheduledTask -TaskName ximages-wu, ximages-restart -Confirm:$false -ErrorAction SilentlyContinue
  Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
  Remove-Item C:\Windows\SoftwareDistribution\Download\*, C:\Windows\Temp\*, C:\Users\Administrator\AppData\Local\Temp\* -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item "$dir\wu*", "$dir\update.ps1", "$dir\base.ps1", "$dir\restart*" -Force -ErrorAction SilentlyContinue
  Remove-Item 'C:\Program Files\Cloudbase Solutions\Cloudbase-Init\log\*' -Force -ErrorAction SilentlyContinue
  Get-ChildItem C:\Windows\System32\Sysprep\Panther -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item C:\Windows\System32\Sysprep\Sysprep_succeeded.tag -Force -ErrorAction SilentlyContinue
  Optimize-Volume -DriveLetter C -ReTrim -ErrorAction SilentlyContinue

  Log 'running sysprep'
  $p = Start-Process C:\Windows\System32\Sysprep\sysprep.exe -ArgumentList '/generalize', '/oobe', '/quit', '/mode:vm', '/quiet', "/unattend:$dir\first-start.xml" -Wait -PassThru
  # sysprep can fail and still exit 0; the tag is written only on success.
  if ($p.ExitCode -ne 0 -or -not (Test-Path C:\Windows\System32\Sysprep\Sysprep_succeeded.tag)) { throw "sysprep failed (exit $($p.ExitCode))" }
  Unregister-ScheduledTask -TaskName ximages-seal -Confirm:$false -ErrorAction SilentlyContinue
  Remove-Item "$dir\seal.ps1" -Force
  Log 'SEAL-OK'
} catch {
  Log "SEAL-FAILED $_"
  Get-Content C:\Windows\System32\Sysprep\Panther\setuperr.log -Tail 40 -ErrorAction SilentlyContinue | ForEach-Object { Log "  $_" }
}
$port.Close()
shutdown.exe /s /t 5 /f
