# The last step of a VM's first start, run once by Cloudbase-Init after it has
# set the password. Only now is the VM opened to the network, and only now does
# the guest agent answer, which is how the platform knows the VM is ready.
$log = 'C:\ProgramData\xcloud\first-start.log'
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name UserAuthentication -Value 1
Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'
Enable-NetFirewallRule -Name 'FPS-ICMP4-ERQ-In'
Remove-Item C:\ProgramData\xcloud\first-start.xml, C:\Windows\Panther\unattend.xml -Force -ErrorAction SilentlyContinue
Set-Service QEMU-GA -StartupType Automatic
Start-Service QEMU-GA
Add-Content $log "$(Get-Date -Format s) ready"
exit 0
