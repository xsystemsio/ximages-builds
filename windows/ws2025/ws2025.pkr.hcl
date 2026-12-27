# Windows Server 2025 Evaluation image: unattended install under QEMU/KVM, drivers
# and guest agent, every update Microsoft offers on the build day, then sysprep.
# See ../README.md.

packer {
  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = ">= 1.1.0"
    }
  }
}

variable "iso_path" {
  type        = string
  description = "The evaluation ISO, already downloaded and checked."
}

variable "iso_checksum" {
  type    = string
  default = "none"
}

# Exact files. The driver installer has no signature that Windows could check, so
# each download is pinned to one release and its hash. The
# driver disc is the one inside the project's RPM of the same version.
locals {
  downloads = [
    "VIRTIO_URL=https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/archive-virtio/virtio-win-0.1.285-1/virtio-win-0.1.285.iso",
    "VIRTIO_SHA256=e14cf2b94492c3e925f0070ba7fdfedeb2048c91eea9c5a5afb30232a3976331",
    "CLOUDBASE_URL=https://github.com/cloudbase/cloudbase-init/releases/download/1.1.9/CloudbaseInitSetup_1_1_9_x64.msi",
    "CLOUDBASE_SHA256=ffbf80515a7311ed00800276a6af7aab23b41d7acf13e79ce3d2d56844f638f7",
  ]

  # See guest/restart.ps1.
  restart   = "powershell -NoProfile -ExecutionPolicy Bypass -File C:\\ProgramData\\xcloud\\restart.ps1"
  restarted = "powershell -NoProfile -Command \"while (Test-Path C:\\ProgramData\\xcloud\\restart-pending) { Start-Sleep 1 }\""
}

source "qemu" "ws2025" {
  iso_url          = var.iso_path
  iso_checksum     = var.iso_checksum
  accelerator      = "kvm"
  headless         = true
  cpus             = 4
  memory           = 8192
  disk_size        = "40G"
  format           = "qcow2"
  disk_interface   = "ide"
  disk_cache       = "unsafe"
  disk_discard     = "unmap"
  net_device       = "e1000"
  output_directory = "output"
  vm_name          = "ws2025.qcow2"
  cd_files         = ["autounattend.xml"]
  boot_wait        = "3s"

  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_password = "xToolsBuild2026!"
  winrm_timeout  = "75m"

  shutdown_command = "schtasks /run /tn ximages-seal"
  shutdown_timeout = "60m"

  qemuargs = [
    ["-cpu", "host"],
    ["-serial", "file:serial.log"],
    ["-monitor", "unix:monitor.sock,server,nowait"],
    # An empty disk on the controller VMs have, so its driver is really installed.
    ["-blockdev", "driver=null-co,node-name=empty,size=1073741824,read-zeroes=on"],
    ["-device", "virtio-scsi-pci,id=vscsi"],
    ["-device", "scsi-hd,bus=vscsi.0,drive=empty"],
    ["-device", "e1000,netdev=user.0"],
  ]
}

build {
  sources = ["source.qemu.ws2025"]

  provisioner "powershell" {
    inline = ["New-Item -ItemType Directory C:\\Windows\\Temp\\ximages -Force | Out-Null"]
  }
  provisioner "file" {
    source      = "guest/"
    destination = "C:/Windows/Temp/ximages/"
  }
  provisioner "powershell" {
    environment_vars = local.downloads
    script           = "guest/base.ps1"
  }
  provisioner "windows-restart" {
    restart_command       = local.restart
    restart_check_command = local.restarted
    restart_timeout       = "60m"
  }

  provisioner "powershell" { script = "guest/update.ps1" }
  provisioner "windows-restart" {
    restart_command       = local.restart
    restart_check_command = local.restarted
    restart_timeout       = "60m"
  }
  provisioner "powershell" { script = "guest/update.ps1" }
  provisioner "windows-restart" {
    restart_command       = local.restart
    restart_check_command = local.restarted
    restart_timeout       = "60m"
  }
  provisioner "powershell" { script = "guest/update.ps1" }
  provisioner "windows-restart" {
    restart_command       = local.restart
    restart_check_command = local.restarted
    restart_timeout       = "60m"
  }
  provisioner "powershell" {
    inline = ["& C:\\ProgramData\\xcloud\\update.ps1 -Last"]
  }

  provisioner "powershell" {
    inline = [
      "$a = New-ScheduledTaskAction -Execute powershell.exe -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\\ProgramData\\xcloud\\seal.ps1'",
      "$s = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero)",
      "Register-ScheduledTask -TaskName ximages-seal -Force -User SYSTEM -RunLevel Highest -Action $a -Settings $s | Out-Null",
    ]
  }
}
