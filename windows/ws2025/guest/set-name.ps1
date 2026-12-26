# First start, before Windows picks a random computer name: use the VM's name,
# cut to the 15 characters Windows allows. The name takes effect at the restart
# that is part of the first start anyway, so no extra restart is needed.
$log = 'C:\ProgramData\xcloud\first-start.log'
try {
  $drive = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=5" | Where-Object { $_.VolumeName -eq 'config-2' } | Select-Object -First 1
  $line = Select-String -Path "$($drive.DeviceID)\openstack\latest\user_data" -Pattern '^hostname:\s*([A-Za-z0-9-]+)' | Select-Object -First 1
  $full = $line.Matches[0].Groups[1].Value
  $name = $full.Substring(0, [Math]::Min(15, $full.Length)).Trim('-')
  if ($name -notmatch '[A-Za-z]') { throw "'$name' cannot be a computer name" }
  Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' -Name ComputerName -Value $name.ToUpper()
  Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' -Name 'NV Hostname' -Value $name
  Add-Content $log "$(Get-Date -Format s) computer name $name"
} catch { Add-Content $log "$(Get-Date -Format s) computer name not set: $_" }
exit 0
