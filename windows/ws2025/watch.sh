#!/usr/bin/env bash
# Takes a picture of the build VM's screen every minute: the only view of Windows
# Setup. Windows shows a clock or moves something on every screen it has during
# the build, so a picture that stays the same means the VM has frozen. Then this
# records what the processors were doing and stops the build, which would
# otherwise wait for hours. A black screen only means the display is off, so it
# gets longer.
set -u
export LC_ALL=C
every=${EVERY:-60} limit=${LIMIT:-20} black_limit=${BLACK_LIMIT:-60}
last='' same=0
ask() { echo "$1" | socat -t 5 - UNIX-CONNECT:monitor.sock; }

while sleep "$every"; do
  [ -S monitor.sock ] || continue
  ask "screendump $PWD/screens/now.ppm" >/dev/null 2>&1 || continue
  sleep "${SETTLE:-1}"
  convert screens/now.ppm "screens/$(date +%H%M).png" 2>/dev/null || true
  # The header is 16 bytes at most; what matters is the picture after it.
  now=$(tail -c +17 screens/now.ppm | cksum)
  if [ "$now" = "$last" ]; then same=$((same + 1)); else same=0; last=$now; fi
  max=$limit
  [ "$(tail -c +17 screens/now.ppm | tr -d '\0' | head -c 1 | wc -c)" -eq 0 ] && max=$black_limit
  [ "$same" -ge "$max" ] || continue
  echo "VM-FROZEN: the screen has not changed for $same pictures"
  {
    for _ in 1 2 3; do ask 'info registers -a'; sleep "${SETTLE:-1}"; done
    ask 'info status'
    top -b -H -n 1 | head -30
    sudo dmesg | tail -40
  } > screens/frozen.txt 2>&1
  grep -aE 'CPU#|RIP=|VM status|CPU .*/KVM' screens/frozen.txt || true
  pkill -INT -x packer
  exit 1
done
