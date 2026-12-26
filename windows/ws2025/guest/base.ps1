# Build VM, first step: drivers, guest agent, Cloudbase-Init, UEFI boot files and
# the settings every VM made from this image starts with.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$dir = 'C:\ProgramData\xcloud'
New-Item -ItemType Directory -Path $dir -Force | Out-Null

# Every download is one exact file: anything else stops the build.
function Get-Exact([string]$Uri, [string]$OutFile, [string]$Sha256) {
  Write-Host "download $Uri"
  curl.exe -fsSL --retry 5 --retry-all-errors -o $OutFile $Uri
  if ($LASTEXITCODE -ne 0) { throw "download failed: curl exit $LASTEXITCODE" }
  $got = (Get-FileHash $OutFile -Algorithm SHA256).Hash
  if ($got -ne $Sha256) { throw "$Uri is not the expected file: $got" }
}
function Install([string]$File, [string[]]$Arguments) {
  $p = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru
  if ($p.ExitCode -notin 0, 3010) { throw "$File exited $($p.ExitCode)" }
}

Write-Host '== drivers and guest agent'
$virtio = 'C:\Windows\Temp\virtio-win.iso'
Get-Exact $env:VIRTIO_URL $virtio $env:VIRTIO_SHA256
$disc = (Mount-DiskImage -ImagePath $virtio -PassThru | Get-Volume).DriveLetter + ':'
# Without this the installer stops on a "trust this publisher?" question for
# the drivers that Microsoft did not sign. The disk and network drivers are
# signed by Microsoft.
$store = New-Object System.Security.Cryptography.X509Certificates.X509Store('TrustedPublisher', 'LocalMachine')
$store.Open('ReadWrite')
Get-ChildItem $disc -Recurse -Filter *.cat | Where-Object { $_.FullName -match '\\2k25\\amd64\\' } |
  ForEach-Object { (Get-AuthenticodeSignature $_.FullName).SignerCertificate } |
  Where-Object { $_ -and $_.Subject -notmatch 'Microsoft' } | Sort-Object Thumbprint -Unique |
  ForEach-Object { $store.Add($_); Write-Host "trusted publisher: $($_.Subject)" }
$store.Close()
Install "$disc\virtio-win-guest-tools.exe" '/install', '/quiet', '/norestart'
Dismount-DiskImage -ImagePath $virtio | Out-Null
# The build VM carries an empty virtio disk so that the disk driver is really
# installed and starts at boot; a driver that is only staged cannot start Windows.
$drv = Get-CimInstance Win32_SystemDriver -Filter "Name='vioscsi'"
if (-not $drv -or $drv.StartMode -ne 'Boot') { throw "the virtio disk driver is not a boot driver: $($drv.StartMode)" }
if (-not (Get-Service QEMU-GA -ErrorAction SilentlyContinue)) { throw 'the guest agent is not installed' }

Write-Host '== Cloudbase-Init'
$cbi = 'C:\Windows\Temp\CloudbaseInitSetup.msi'
Get-Exact $env:CLOUDBASE_URL $cbi $env:CLOUDBASE_SHA256
# User data is not read: the disc's holds the password in a form that some
# passwords break, and everything in it is applied another way.
# As LocalSystem, so no second administrator account is left on the VM.
Install 'msiexec.exe' '/i', $cbi, '/qn', '/norestart', 'RUN_SERVICE_AS_LOCAL_SYSTEM=1'
$home_ = 'C:\Program Files\Cloudbase Solutions\Cloudbase-Init'
if (-not (Test-Path "$home_\conf")) { throw 'Cloudbase-Init did not install' }
Set-Content -Path "$home_\conf\cloudbase-init.conf" -Encoding ascii -Value @"
[DEFAULT]
username=Administrator
groups=Administrators
inject_user_password=true
first_logon_behaviour=no
rename_admin_user=false
netbios_host_name_compatibility=true
real_time_clock_utc=true
check_latest_version=false
allow_reboot=true
stop_service_on_exit=false
bsdtar_path=$home_\bin\bsdtar.exe
mtools_path=$home_\bin\
logdir=$home_\log\
logfile=cloudbase-init.log
default_log_levels=comtypes=INFO,suds=INFO,iso8601=WARN,requests=WARN
local_scripts_path=$home_\LocalScripts\
metadata_services=cloudbaseinit.metadata.services.configdrive.ConfigDriveService
plugins=cloudbaseinit.plugins.common.mtu.MTUPlugin,cloudbaseinit.plugins.windows.ntpclient.NTPClientPlugin,cloudbaseinit.plugins.common.networkconfig.NetworkConfigPlugin,cloudbaseinit.plugins.windows.extendvolumes.ExtendVolumesPlugin,cloudbaseinit.plugins.common.setuserpassword.SetUserPasswordPlugin,cloudbaseinit.plugins.common.localscripts.LocalScriptsPlugin
[config_drive]
raw_hdd=false
cdrom=true
vfat=false
types=iso
locations=cdrom
"@
if ((Get-CimInstance Win32_Service -Filter "Name='cloudbase-init'").StartName -ne 'LocalSystem') { throw 'Cloudbase-Init does not run as LocalSystem' }

Write-Host '== boot files for UEFI and legacy boot'
$system = Get-Partition -DiskNumber 0 -PartitionNumber 1
$system | Set-Partition -NewDriveLetter S
bcdboot.exe C:\Windows /s S: /f ALL
if ($LASTEXITCODE -ne 0) { throw "bcdboot exited $LASTEXITCODE" }
if (-not (Test-Path 'S:\EFI\Boot\bootx64.efi')) {
  New-Item -ItemType Directory -Path 'S:\EFI\Boot' -Force | Out-Null
  Copy-Item 'S:\EFI\Microsoft\Boot\bootmgfw.efi' 'S:\EFI\Boot\bootx64.efi'
}
Remove-PartitionAccessPath -DiskNumber 0 -PartitionNumber 1 -AccessPath 'S:\'

Write-Host '== settings'
# On a small disk Windows compresses its own files. That costs a VM processor
# time, and the finished image, compressed as a whole, comes out larger.
compact.exe /compactos:never | Select-Object -Last 1
# The clock of a VM is UTC.
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation' -Name RealTimeIsUniversal -Value 1 -Type DWord
# A console that goes black after ten minutes looks like a dead VM.
powercfg.exe /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c
powercfg.exe /change monitor-timeout-ac 0
powercfg.exe /setacvalueindex scheme_current sub_video 8ec4b3a5-6868-48c2-be75-4f3044be88a7 0
powercfg.exe /setactive scheme_current
# No "make this PC discoverable?" question at the first sign-in.
New-Item 'HKLM:\SYSTEM\CurrentControlSet\Control\Network\NewNetworkWindowOff' -Force | Out-Null

Copy-Item C:\Windows\Temp\ximages\* $dir -Force
Copy-Item "$dir\ready.ps1" "$home_\LocalScripts\ready.ps1" -Force
Remove-Item $virtio, $cbi -Force
Write-Host 'base done'
