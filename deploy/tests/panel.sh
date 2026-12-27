#!/usr/bin/env bash
# Run the real installer with a temporary filesystem and service stubs.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$(mktemp -d)
export root
trap 'rm -rf -- "$root"' EXIT
mkdir -p "$root"/{run/systemd/system,etc/systemd/system,etc/caddy,tmp,assets,usr/local/bin}
export ctl="$root/usr/local/bin/fxgatectl"
# Point every mutable path at the test directory before invoking the panel.
sed -e "s|/usr/local/bin|$root/usr/local/bin|g;s|/etc/|$root/etc/|g;s|/var/lib/|$root/var/lib/|g;s|/run/|$root/run/|g;s|/tmp/fxgate|$root/tmp/fxgate|g" \
    -e 's/if (( EUID != 0 ));/if false;/' setup.sh > "$root/setup.sh"
sed "s|/usr/local/bin|$root/usr/local/bin|g" deploy/fxgate.service > "$root/assets/fxgate.service"
uname() { if [[ "$1" == -s ]]; then echo Linux; else echo x86_64; fi; }
systemctl() {
  case "$1" in
    is-active) [[ "${*: -1}" == caddy || -f "$root/active" ]];;
    is-enabled) [[ -f "$root/enabled" ]];;
    start|restart) grep -q 'broken' "$root/usr/local/bin/fxgate" && return 1; touch "$root/active";;
    stop) rm -f "$root/active";;
    enable) touch "$root/enabled";;
    disable) rm -f "$root/enabled";;
    daemon-reload|reload|status) return 0;;
    *) return 1;;
  esac
}
curl() {
  [[ ! -f "$root/wget-only" ]] || return 1
  if [[ "${*: -1}" == */health ]]; then echo 'FXGate OK'; return; fi
  local url="${*: -1}"
  cp "$root/assets/${url##*/}" "${*: -2:1}"
}
wget() {
  touch "$root/wget-used"
  if [[ "${*: -1}" == */health ]]; then echo 'FXGate OK'; return; fi
  local url="${*: -1}"
  cp "$root/assets/${url##*/}" "${*: -2:1}"
}
flock() { :; }
caddy() { [[ ! -e "$root/caddy-fail" ]]; }
journalctl() { echo 'log sample'; }
# MSYS cannot create Linux symlinks without host permissions.
ln() { printf '%s\n' "$2" > "$3"; }
readlink() { cat "$1"; }
export -f uname systemctl curl wget flock caddy journalctl ln readlink
bundle() (
  cd "$root/assets"
  sed "s/^  local VERSION=.*/  local VERSION=$1/" "$root/setup.sh" > fxgatectl
  printf '#!/bin/sh\n# %s\n' "$2" > fxgate
  tar -czf fxgate-linux-amd64.tar.gz fxgate fxgatectl fxgate.service
  { echo "# FXGate $1"; sha256sum fxgate-linux-amd64.tar.gz; } > SHA256SUMS
)
bundle v0.2.1 good
printf '1\n6\n7\n4\n3\n5\n0\n' | bash "$root/setup.sh" > "$root/log"
[[ -f "$root/active" && -f "$root/enabled" && -x "$ctl" ]]
grep -q 'log sample' "$root/log"
grep -q 'v0.2.1' "$root/log"
printf '9\n1\nfake_test_value\n0\n' | bash "$ctl" > "$root/keylog"
grep -q 'fake_test_value' "$root/etc/default/fxgate"
! grep -q 'fake_test_value' "$root/keylog"
echo 'other.example.com {}' > "$root/etc/caddy/Caddyfile"
printf 'fx.example.com\n' | bash "$ctl" caddy
grep -q 'fx.example.com' "$root/etc/caddy/Caddyfile"
touch "$root/caddy-fail"
if printf 'bad.example.com\n' | bash "$ctl" caddy; then exit 1; fi
rm "$root/caddy-fail"
grep -q 'fx.example.com' "$root/etc/caddy/Caddyfile"
mkdir -p "$root/var/lib/private/fxgate" "$root/var/lib/fxgate"
echo data > "$root/var/lib/private/fxgate/record"
bundle v0.2.2 broken
if bash "$ctl" upgrade; then exit 1; fi
grep -q good "$root/usr/local/bin/fxgate"
[[ -f "$root/active" ]]
bundle v0.2.2 next
echo 'tampered' >> "$root/assets/fxgate-linux-amd64.tar.gz"
if bash "$ctl" upgrade; then exit 1; fi
grep -q good "$root/usr/local/bin/fxgate"
bundle v0.2.2 next
touch "$root/wget-only"
printf '4\n2\n0\n' | bash "$ctl" > "$root/upgrade"
[[ ! -f "$root/active" && -f "$root/wget-used" ]]
grep -q next "$root/usr/local/bin/fxgate"
grep -q fake_test_value "$root/etc/default/fxgate"
printf '11\nno\n0\n' | bash "$ctl" > "$root/keep"
[[ -x "$ctl" ]]
printf '10\ny\n' | bash "$ctl" > "$root/uninstall"
[[ ! -f "$ctl" && -f "$root/var/lib/private/fxgate/record" && -f "$root/etc/default/fxgate" ]]
grep -q 'other.example.com' "$root/etc/caddy/Caddyfile"
if grep -q 'fx.example.com' "$root/etc/caddy/Caddyfile"; then exit 1; fi
bash "$root/setup.sh" install
printf '11\nDELETE\n' | bash "$ctl" > "$root/purge"
[[ ! -f "$ctl" && ! -d "$root/var/lib/private/fxgate" && ! -f "$root/etc/default/fxgate" && ! -d "$root/var/lib/fxgate" ]]
echo 'PASS: lifecycle, API, Caddy, rollback, digest mismatch, wget, preserve, purge'
