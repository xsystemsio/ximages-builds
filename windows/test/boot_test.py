#!/usr/bin/env python3
"""Start a built Windows image the way xCompute does and check the result.

    boot_test.py <image.qcow2> uefi|legacy <output folder>

The VM gets the hardware xCompute gives it (virtio disk and network, guest agent
channel, a config-2 disc in the hypervisor's own format), a disk larger than the
image, a name, a fixed address and an Administrator password. Every criterion is
then read from inside Windows through the guest agent. Exits 1 if any fails.
"""
import base64, json, os, secrets, shutil, socket, subprocess, sys, time

image, firmware, out = os.path.abspath(sys.argv[1]), sys.argv[2], os.path.abspath(sys.argv[3])
assert firmware in ("uefi", "legacy")
os.makedirs(out, exist_ok=True)
NAME, ADDRESS, DISK_GB = "accounting-server-01", "10.0.2.77", 60
PASSWORD = "Aa1!" + secrets.token_urlsafe(12)
FIRST_START_LIMIT = 25 * 60

disc = os.path.join(out, "disc", "openstack")
os.makedirs(f"{disc}/latest"); os.makedirs(f"{disc}/content")
open(f"{disc}/latest/user_data", "w").write(
    f"#cloud-config\nhostname: {NAME}\nmanage_etc_hosts: true\nfqdn: {NAME}\nuser: Administrator\n"
    f"password: {PASSWORD}\nchpasswd:\n  expire: False\nusers:\n  - default\npackage_upgrade: true\n")
open(f"{disc}/latest/vendor_data.json", "w").close()
json.dump({"uuid": secrets.token_hex(20), "admin_pass": PASSWORD, "network_config": {"content_path": "/content/0000"}},
          open(f"{disc}/latest/meta_data.json", "w"))
open(f"{disc}/content/0000", "w").write(
    f"auto eth0\niface eth0 inet static\n        address {ADDRESS}\n        netmask 255.255.255.0\n"
    "        gateway 10.0.2.2\n        dns-nameservers 10.0.2.3\n")
run = lambda *a: subprocess.run(a, check=True)
run("xorriso", "-as", "mkisofs", "-quiet", "-R", "-J", "-V", "config-2", "-o", f"{out}/config.iso", f"{out}/disc")
shutil.rmtree(f"{out}/disc")
run("qemu-img", "create", "-q", "-f", "qcow2", "-F", "qcow2", "-b", image, f"{out}/disk.qcow2", f"{DISK_GB}G")

# UEFI is tested with Secure Boot on, which only starts signed drivers. QEMU
# offers it on q35 only.
machine = "q35,smm=on,accel=kvm" if firmware == "uefi" else "pc,accel=kvm"
# The processor settings a Windows VM gets.
cpu = "host,hv_relaxed,hv_vapic,hv_spinlocks=0x1fff,hv_vpindex,hv_runtime,hv_synic,hv_time,hv_stimer,hv_ipi,hv_reset"
args = ["qemu-system-x86_64", "-machine", machine, "-cpu", cpu, "-smp", "2", "-m", "4096", "-display", "none",
        "-vga", "std", "-rtc", "base=utc",
        "-device", "virtio-scsi-pci,id=s", "-drive", f"id=d,if=none,file={out}/disk.qcow2,cache=unsafe",
        "-device", "scsi-hd,bus=s.0,drive=d,bootindex=1", "-drive", f"file={out}/config.iso,media=cdrom,index=2",
        "-netdev", "user,id=n", "-device", "virtio-net-pci,netdev=n",
        "-device", "virtio-serial", "-chardev", f"socket,id=qga,path={out}/qga.sock,server=on,wait=off",
        "-device", "virtserialport,chardev=qga,name=org.qemu.guest_agent.0",
        "-monitor", f"unix:{out}/monitor.sock,server,nowait"]
if firmware == "uefi":
    shutil.copy("/usr/share/OVMF/OVMF_VARS_4M.ms.fd", f"{out}/vars.fd")
    args += ["-drive", "if=pflash,unit=0,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.secboot.fd",
             "-global", "driver=cfi.pflash01,property=secure,value=on",
             "-drive", f"if=pflash,unit=1,format=raw,file={out}/vars.fd"]
vm = subprocess.Popen(args)


def key(c):
    names = {" ": "spc", "\n": "ret", "-": "minus", "=": "equal", ".": "dot", ",": "comma", "/": "slash", ";": "semicolon", "'": "apostrophe",
             **{s: f"shift-{d}" for s, d in zip("!@#$%^&*()", "1234567890")}, "_": "shift-minus", "+": "shift-equal", ":": "shift-semicolon", '"': "shift-apostrophe", "?": "shift-slash"}
    return names.get(c) or (f"shift-{c.lower()}" if c.isupper() else c)


def monitor(command, wait=1):
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(10); s.connect(f"{out}/monitor.sock"); s.recv(4096)
        s.sendall(command.encode() + b"\n"); time.sleep(wait)


def screen(name):
    try:
        monitor(f"screendump {out}/{name}.ppm")
        subprocess.run(["convert", f"{out}/{name}.ppm", f"{out}/{name}.png"], check=False)
        os.path.exists(f"{out}/{name}.ppm") and os.remove(f"{out}/{name}.ppm")
    except OSError as e:
        print("no screenshot:", e)


def agent(command, arguments=None, timeout=10):
    """One guest agent call on a fresh connection, resynchronised first."""
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(timeout); s.connect(f"{out}/qga.sock")
        token = secrets.randbelow(2**31)
        s.sendall(b"\xff" + json.dumps({"execute": "guest-sync-delimited", "arguments": {"id": token}}).encode() + b"\n")
        f = s.makefile("rb")
        while True:
            line = f.readline()
            if not line: raise OSError("agent closed")
            try:
                if json.loads(line.split(b"\xff")[-1]).get("return") == token: break
            except ValueError: pass
        s.sendall(json.dumps({"execute": command, **({"arguments": arguments} if arguments else {})}).encode() + b"\n")
        reply = json.loads(f.readline())
        if "error" in reply: raise RuntimeError(reply["error"])
        return reply["return"]


def powershell(script, limit=180):
    code = base64.b64encode(("$ProgressPreference='SilentlyContinue';" + script).encode("utf-16le")).decode()
    pid = agent("guest-exec", {"path": "powershell.exe", "arg": ["-NoProfile", "-EncodedCommand", code], "capture-output": True})["pid"]
    for _ in range(limit):
        r = agent("guest-exec-status", {"pid": pid})
        if r["exited"]:
            text = lambda k: base64.b64decode(r.get(k, "")).decode("utf-8", "replace").strip()
            if text("err-data"): print("  stderr:", text("err-data")[:600])
            return text("out-data")
        time.sleep(1)
    raise RuntimeError("a check did not finish")


began, ready, last = time.time(), None, 0
failures = []
def check(ok, what, seen=""):
    print(f"{'PASS' if ok else 'FAIL'}  {what}" + (f"  [{seen}]" if seen != "" else ""), flush=True)
    if not ok: failures.append(what)

try:
    while time.time() - began < FIRST_START_LIMIT and vm.poll() is None:
        try:
            agent("guest-ping", timeout=4); ready = time.time() - began; break
        except (OSError, RuntimeError): pass
        if time.time() - last > 30:
            last = time.time(); screen(f"start-{int(last - began):04d}s"); print(f"  {last - began:.0f} s: first start is running", flush=True)
        time.sleep(3)
    check(ready is not None, f"C1 starts with {firmware} firmware and finishes its first start", f"{ready or 0:.0f} s")
    if ready is None: raise SystemExit
    facts = json.loads(powershell(r"""
      Add-Type -AssemblyName System.DirectoryServices.AccountManagement
      $kernel = Add-Type -Name Kernel -Namespace Test -PassThru -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool GetFirmwareType(out uint type);'
      $firmware = [uint32]0; [void]$kernel::GetFirmwareType([ref]$firmware)
      $ctx = New-Object System.DirectoryServices.AccountManagement.PrincipalContext('Machine')
      $winlogon = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
      $lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey is not null and Name like 'Windows%'"
      @{
        firmware = $firmware
        secureBoot = $(try { Confirm-SecureBootUEFI } catch { $false })
        name = [Net.Dns]::GetHostName()
        address = @(Get-NetIPAddress -AddressFamily IPv4 | ? { $_.IPAddress -ne '127.0.0.1' } | % IPAddress) -join ' '
        gateway = @(Get-NetRoute -DestinationPrefix 0.0.0.0/0 | % NextHop) -join ' '
        card = @(Get-NetAdapter -Physical | % InterfaceDescription) -join ' '
        disk = (Get-CimInstance Win32_DiskDrive | select -First 1).Model
        diskGB = [math]::Round((Get-Volume C).Size / 1GB)
        password = $ctx.ValidateCredentials('Administrator', '__PASSWORD__')
        users = @(Get-LocalUser | ? Enabled | % Name) -join ' '
        mustChange = ([ADSI]'WinNT://./Administrator,user').PasswordExpired.Value -eq 1
        autologon = "$($winlogon.AutoAdminLogon)$($winlogon.DefaultPassword)"
        basic = (Get-Item WSMan:\localhost\Service\Auth\Basic).Value
        clear = (Get-Item WSMan:\localhost\Service\AllowUnencrypted).Value
        rdp = [bool](Get-NetTCPConnection -LocalPort 3389 -State Listen -ErrorAction SilentlyContinue)
        nla = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp').UserAuthentication
        defender = (Get-MpComputerStatus).RealTimeProtectionEnabled
        edition = (Get-CimInstance Win32_OperatingSystem).Caption
        build = "$([Environment]::OSVersion.Version.Build).$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR)"
        evaluationDays = [math]::Round($lic.GracePeriodRemaining / 1440)
        licence = $lic.LicenseStatus; rearms = (Get-CimInstance SoftwareLicensingService).RemainingWindowsReArmCount
        zone = (Get-TimeZone).Id
        drift = [math]::Abs(([DateTime]::UtcNow - [DateTime]'__NOW__').TotalSeconds)
        log = (Get-Content C:\ProgramData\xcloud\first-start.log) -join ' | '
      } | ConvertTo-Json -Compress
    """.replace("__PASSWORD__", PASSWORD).replace("__NOW__", time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime()))))
    print(json.dumps(facts, indent=2), flush=True)
    json.dump({**facts, "firstStartSeconds": round(ready)}, open(f"{out}/facts.json", "w"), indent=2)
    check(facts["firmware"] == (2 if firmware == "uefi" else 1), f"C2 Windows itself reports {firmware}", facts["firmware"])
    if firmware == "uefi": check(facts["secureBoot"] is True, "C2b Secure Boot is on")
    check(facts["name"].lower() == NAME[:15].strip("-"), "C3 the computer is named after the VM", facts["name"])
    check(ADDRESS in facts["address"].split() and "10.0.2.2" in facts["gateway"], "C4 it has the address it was given", facts["address"])
    check("VirtIO" in facts["card"], "C5 the network card uses the virtual driver", facts["card"])
    check("QEMU" in facts["disk"] and "SCSI" in facts["disk"], "C6 the disk uses the virtual driver", facts["disk"])
    check(DISK_GB - 2 <= facts["diskGB"] <= DISK_GB, "C7 C: fills the VM's disk", facts["diskGB"])
    check(facts["password"] is True, "C8 the Administrator password given at create works")
    check(facts["users"] == "Administrator" and not facts["mustChange"], "C9 no other account is enabled", facts["users"])
    check(facts["autologon"] in ("", "0"), "C10 the build's automatic sign-in is gone")
    check(facts["basic"] == "false" and facts["clear"] == "false", "C11 remote management takes no basic or clear-text sign-in")
    check(facts["rdp"] and facts["nla"] == 1, "C12 Remote Desktop is on, with network level authentication")
    check(facts["defender"] is True, "C13 Defender is on")
    check(facts["evaluationDays"] > 5, "C14 the evaluation period has days left", facts["evaluationDays"])
    check(facts["zone"] == "UTC" and facts["drift"] < 60, "C15 the clock is right", f"{facts['drift']:.0f} s off")
    # What a person at the console does. A screen that asks for anything other
    # than the password takes these keys and nobody is signed in.
    time.sleep(15); screen("sign-in")
    monitor("sendkey ctrl-alt-delete"); time.sleep(5); screen("password")
    for c in PASSWORD + "\n": monitor(f"sendkey {key(c)}", 0.2)
    for _ in range(12):
        time.sleep(10)
        who = powershell("(Get-CimInstance Win32_ComputerSystem).UserName; @(Get-Process explorer -ErrorAction SilentlyContinue).Count")
        if "Administrator" in who and not who.endswith("0"): break
    screen("desktop")
    check("Administrator" in who and not who.endswith("0"), "C17 signing in at the console with that password opens the desktop", " ".join(who.split()))
    agent_ok = True
    try: agent("guest-shutdown", {"mode": "powerdown"}, timeout=5)
    except (OSError, RuntimeError): pass
    try: vm.wait(240)
    except subprocess.TimeoutExpired: agent_ok = False
    check(agent_ok, "C16 it shuts down when asked")
except SystemExit: pass
finally:
    if vm.poll() is None: screen("last"); vm.kill()
    for f in ("disk.qcow2", "config.iso", "vars.fd"):
        os.path.exists(f"{out}/{f}") and os.remove(f"{out}/{f}")
print(f"{len(failures)} failed" if failures else "all passed")
sys.exit(1 if failures else 0)
