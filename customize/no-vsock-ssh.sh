#!/usr/bin/env bash
# Runs inside the image (chroot). Turns off systemd-ssh-generator.
#
# systemd 256 and later ship a generator that offers SSH over a virtual socket
# (AF_VSOCK) between a host and its VMs. Our VMs have no such socket. On Debian
# 13 (systemd 257) the generator then fails with "Failed to query local
# AF_VSOCK CID: Cannot assign requested address" at boot and at every systemd
# reload, and the line is written over the login prompt on the console.
#
# A link to /dev/null under /etc is systemd's documented way to turn one
# generator off (systemd.generator(7)). It stays in place when systemd is
# updated. SSH over the network is ssh.service and is not affected; no other
# message is hidden.
set -euo pipefail

mkdir -p /etc/systemd/system-generators
ln -sfn /dev/null /etc/systemd/system-generators/systemd-ssh-generator
