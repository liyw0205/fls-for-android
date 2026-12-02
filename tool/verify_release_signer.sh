#!/usr/bin/env bash
set -euo pipefail

# Public signing certificate of the installed v0.1.30+35 release.
expected=cd44b4ce544e5390e56240892955410c2aac2e3092bdfc044989114fe7e70347
apk=${1:?Usage: verify_release_signer.sh APK}
certs=$("${APKSIGNER:-apksigner}" verify --print-certs "$apk")
# Multiple signers produce multiple lines and must not match a single signer.
digests=$(printf '%s\n' "$certs" | sed -nE 's/^Signer #[0-9]+ certificate SHA-256 digest: ([[:xdigit:]]+)$/\1/p')
if [[ "$digests" != "$expected" ]]; then
  printf 'APK signing certificate differs from v0.1.30+35. Expected %s, found %s.\n' \
    "$expected" "${digests:-no signer digest}" >&2
  exit 1
fi
printf 'Verified release signing certificate %s\n' "$expected"
