#!/usr/bin/env bash
# Downloads the latch CLI for this runner and installs it only if its SHA-256 matches the
# checksum pinned in this action (checksums.txt). Used by action.yml; tested in CI.
#
#   install.sh <version> <download-base-url> <checksums-file> <dest-dir>
#
# The download base must be https. file:// is accepted only when LATCH_INSTALL_ALLOW_FILE=1,
# which this script's own CI tests set and action.yml clears. Nothing is executed before the
# checksum matches.
set -euo pipefail

version=${1#v}
base=${2%/}
sums=$3
dest=$4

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

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
curl --fail --silent --show-error --location --proto "$proto" --proto-redir '=https' --tlsv1.2 --retry 3 \
  --output "$tmp" "$base/v$version/$name" || fail "download of $name failed"

if command -v sha256sum >/dev/null; then
  actual=$(sha256sum "$tmp" | cut -d' ' -f1)
else
  actual=$(shasum -a 256 "$tmp" | cut -d' ' -f1)
fi
[[ $actual == "$expected" ]] || fail "checksum mismatch for $name (expected $expected, got $actual)"

mkdir -p "$dest"
install -m 0755 "$tmp" "$dest/$exe"
echo "latch $version installed to $dest/$exe"
