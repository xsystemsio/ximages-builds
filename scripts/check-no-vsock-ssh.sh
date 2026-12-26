#!/usr/bin/env bash
# Fails when the image would log "Failed to query local AF_VSOCK CID" over its
# console: systemd's ssh generator is present and has not been turned off.
# Also fails when the ordinary SSH server is not left enabled.
#
# Why: see customize/no-vsock-ssh.sh.
#
# Usage: sudo scripts/check-no-vsock-ssh.sh <image.qcow2>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: $0 <image.qcow2>" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/image-lib.sh
. "$here/image-lib.sh"

mnt="$(mktemp -d)"
trap 'image_umount; rmdir "$mnt"' EXIT
image_mount "$1" "$mnt" ro

bad=0
shipped=/usr/lib/systemd/system-generators/systemd-ssh-generator
mask=/etc/systemd/system-generators/systemd-ssh-generator
if [ ! -e "$mnt$shipped" ]; then
  echo "ok   $shipped is not in this image"
elif [ "$(readlink "$mnt$mask" 2>/dev/null)" = /dev/null ]; then
  echo "ok   $mask turns the generator off"
else
  echo "FAIL $shipped runs at every boot and reload, and logs an error on a VM with no virtual socket"
  bad=1
fi

if [ -L "$mnt/etc/systemd/system/multi-user.target.wants/ssh.service" ]; then
  echo "ok   the SSH server is enabled"
else
  echo "FAIL the SSH server (ssh.service) is not enabled"
  bad=1
fi
exit "$bad"
