#!/usr/bin/env bash
# Package prebuilt binaries from <input>/{amd64,arm64}/fxgate.
set -euo pipefail
cd "$(dirname "$0")/.."
src=$(realpath "${1:?provide the binary directory}")
mkdir -p "${2:?provide the release directory}"
out=$(realpath "$2")
ver=$(awk '$1=="local" && $2~/^VERSION=v/ {print substr($2,9); exit}' setup.sh)
[[ "$ver" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp setup.sh "$tmp/fxgatectl"
cp deploy/fxgate.service NOTICE.txt README.md README.en.md "$tmp/"
for a in amd64 arm64; do
  cp "$src/$a/fxgate" "$tmp/fxgate"
  tar -czf "$out/fxgate-linux-$a.tar.gz" -C "$tmp" fxgate fxgate.service fxgatectl NOTICE.txt README.md README.en.md
done
cd "$out"
{
  echo "# FXGate $ver"
  sha256sum fxgate-linux-amd64.tar.gz fxgate-linux-arm64.tar.gz
  if [[ -f FXGate-Windows.zip ]]; then sha256sum FXGate-Windows.zip; fi
} > SHA256SUMS
