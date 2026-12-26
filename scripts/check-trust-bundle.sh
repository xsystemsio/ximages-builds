#!/usr/bin/env bash
# Fails unless the trust bundle is signed by the trust master key and names
# this repository's workflows on main as a trusted image signer.
#
# Usage: scripts/check-trust-bundle.sh <trust-bundle.json> <master-key.pub>
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 <trust-bundle.json> <master-key.pub>" >&2; exit 2; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
jq -er .payload "$1" | base64 -d >"$tmp/payload"
jq -er .signature "$1" | base64 -d >"$tmp/signature"
openssl pkeyutl -verify -pubin -inkey "$2" -rawin -in "$tmp/payload" -sigfile "$tmp/signature" >/dev/null ||
  { echo "FAIL the bundle is not signed by the trust master key"; exit 1; }
echo "ok   signed by the trust master key"

signer="https://github.com/${GITHUB_REPOSITORY:-xsystemsio/ximages-builds}/.github/workflows/publish-official.yml@refs/heads/main"
jq -e --arg s "$signer" 'any(.identities[]; .identity_regexp as $r | $s | test($r))' "$tmp/payload" >/dev/null ||
  { echo "FAIL the bundle does not trust $signer"; exit 1; }
echo "ok   version $(jq .bundle_version "$tmp/payload") trusts $signer"
