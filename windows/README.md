# Windows images

One folder per image. `ws2025` is the one VMs are made from; `ws2022` and `win11` were built before the images were tested as VMs and are not offered.

## Windows Server 2025

- Windows Server 2025 Standard with Desktop Experience, evaluation edition, with every update Microsoft offered on the build day.
- Starts with UEFI (Secure Boot on) and with legacy boot. The disk is MBR with a small FAT32 partition that holds the boot files for both. An MBR disk can use 2 TB at most.
- Virtual disk and network drivers, and the guest agent. The agent answers only once a VM has finished its first start.
- At its first start a VM takes its name (cut to the 15 characters Windows allows), its address, the size of its disk and the Administrator password it was created with.
- Remote Desktop is on, with network level authentication. Defender is on.
- Needs 4 GB of memory and a 40 GB disk.

### Build it

Run the `windows-server-2025` workflow. It builds the image, then starts it twice, with UEFI and with legacy boot, on the hardware a VM gets, and checks it from inside (`test/boot_test.py`). Only an image that passes both is published. `dry_run` stops before publishing.

`guest/base.ps1` installs. From there the build VM works by itself: `guest/finish.ps1` installs updates and restarts until none are left, then `guest/seal.ps1` removes everything of the build and generalizes. `guest/first-start.xml`, `set-name.ps1` and `ready.ps1` run at a VM's first start.

### The evaluation's time limit

- It works for 180 days. After that Windows shuts itself down every hour.
- It must reach Microsoft over the internet within its first 10 days to activate.
- `slmgr /dlv` in the VM shows the days left.

### What a licensed VM needs

A Windows Server Standard or Datacenter licence, and its product key. In the VM, as Administrator:

```powershell
DISM /Online /Get-TargetEditions
DISM /Online /Set-Edition:ServerStandard /ProductKey:XXXXX-XXXXX-XXXXX-XXXXX-XXXXX /AcceptEula
```

Use an edition that the first command lists. The VM restarts and keeps its data. With a volume licence, use Microsoft's published setup key for the edition here and activate with `slmgr` afterwards. A domain controller cannot be converted: convert first, then promote it. To offer a licensed image, build from the volume licence ISO instead of the evaluation ISO.
