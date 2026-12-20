#!/usr/bin/env bash
# Downloads the latch CLI for this runner and installs it only if its SHA-256 matches the
# checksum pinned in this action (checksums.txt). Used by action.yml; tested in CI.
#
#   install.sh <version> <download-base-url> <checksums-file> <dest-dir> [release-key.pem]
#
# With a release key (the action's release-key.pem, once there is one), the release must also be
# signed with it: its SHA256SUMS and SHA256SUMS.sig are downloaded, the signature checked with
# the runner's openssl (ECDSA P-256, SHA-256; KMS key alias/latch-release), and the binary's line
# in the signed list must be the pinned one. A missing or bad signature refuses the install
# (Mythos round 2, low: releases were not signed).
#
# The download base must be https. file:// is accepted only when LATCH_INSTALL_ALLOW_FILE=1,
# which this script's own CI tests set and action.yml clears. Nothing is executed before the
# checksum matches.
set -euo pipefail

version=${1#v}
base=${2%/}
sums=$3
dest=$4
key=${5:-}

fail() { echo "::error::latch install: $*" >&2; exit 1; }

[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] || fail "invalid version '$1'"
proto='=https'
if [[ $base == file:///* && ${LATCH_INSTALL_ALLOW_FILE:-} == 1 ]]; then
  proto='=file'
elif [[ $base != https://* ]]; then
  fail "download URL must be https"
fi

case "${RUNNER_OS:-$(uname -s)}" in
  Linux) os=linux ;;
  macOS | Darwin) os=darwin ;;
  Windows | MINGW* | MSYS* | CYGWIN*) os=windows ;;
  *) fail "unsupported OS ${RUNNER_OS:-$(uname -s)}" ;;
esac
case "${RUNNER_ARCH:-$(uname -m)}" in
  X64 | x86_64 | amd64) arch=amd64 ;;
  ARM64 | arm64 | aarch64) arch=arm64 ;;
  *) fail "unsupported architecture ${RUNNER_ARCH:-$(uname -m)}" ;;
esac
name="latch_${version}_${os}_${arch}"
exe=latch
if [[ $os == windows ]]; then name+=.exe; exe=latch.exe; fi

expected=$(awk -v n="$name" '$2 == n || $2 == "*"n { print $1 }' "$sums")
[[ $expected =~ ^[0-9a-f]{64}$ ]] || fail "no pinned checksum for $name in this action version"

fetch() {
  curl --fail --silent --show-error --location --proto "$proto" --proto-redir '=https' --tlsv1.2 --retry 3 \
    --output "$2" "$base/v$version/$1"
}

tmp=$(mktemp)
signed=$(mktemp)
sig=$(mktemp)
trap 'rm -f "$tmp" "$signed" "$sig"' EXIT

if [[ -n $key ]]; then
  [[ -s $key ]] || fail "release key $key is missing"
  command -v openssl >/dev/null || fail "openssl is needed to check the release's signature"
  fetch SHA256SUMS "$signed" || fail "download of SHA256SUMS failed"
  fetch SHA256SUMS.sig "$sig" || fail "download of SHA256SUMS.sig failed: is this release signed?"
  openssl dgst -sha256 -verify "$key" -signature "$sig" "$signed" >/dev/null 2>&1 ||
    fail "the release's SHA256SUMS is not signed with latch's release key"
  in_signed=$(awk -v n="$name" '$2 == n || $2 == "*"n { print $1 }' "$signed")
  [[ $in_signed == "$expected" ]] || fail "the signed release lists another checksum for $name than this action pins"
fi

fetch "$name" "$tmp" || fail "download of $name failed"

if command -v sha256sum >/dev/null; then
  actual=$(sha256sum "$tmp" | cut -d' ' -f1)
else
  actual=$(shasum -a 256 "$tmp" | cut -d' ' -f1)
fi
[[ $actual == "$expected" ]] || fail "checksum mismatch for $name (expected $expected, got $actual)"

mkdir -p "$dest"
install -m 0755 "$tmp" "$dest/$exe"
echo "latch $version installed to $dest/$exe"
