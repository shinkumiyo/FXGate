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
    -e 's/SECONDS+120/SECONDS+1/;s/has() {/has() { if [[ "$1" == caddy \&\& -e "$root\/no-caddy" ]]; then return 1; fi;/' \
    -e 's/if (( EUID != 0 ));/if false;/' setup.sh > "$root/setup.sh"
sed "s|/usr/local/bin|$root/usr/local/bin|g" deploy/fxgate.service > "$root/assets/fxgate.service"
uname() { if [[ "$1" == -s ]]; then echo Linux; else echo x86_64; fi; }
systemctl() {
  case "$1" in
    is-active)
      case "${*: -1}" in
        caddy) [[ ! -f "$root/no-caddy" && ! -f "$root/stopped-caddy" ]];;
        azure-manager-caddy.service) [[ -f "$root/azure" ]];;
        *) [[ -f "$root/active" ]];;
      esac;;
    show) if [[ " $* " == *" ExecStart "* ]]; then echo "caddy run --config $root/etc/caddy/Caddyfile"; fi;;
    cat) return 1;;
    is-enabled) [[ -f "$root/enabled" ]];;
    start|restart) if [[ "$2" == caddy ]]; then rm -f "$root/stopped-caddy"; return; fi; grep -q 'broken' "$root/usr/local/bin/fxgate" && return 1; touch "$root/active";;
    stop) if [[ "$2" == caddy ]]; then touch "$root/stopped-caddy"; else rm -f "$root/active"; fi;;
    enable) touch "$root/enabled";;
    disable) rm -f "$root/enabled";;
    daemon-reload|reload|status) return 0;;
    *) return 1;;
  esac
}
curl() {
  if [[ "${*: -1}" == https:*/health && -f "$root/https-fail" ]]; then return 1; fi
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
caddy() {
  [[ ! -e "$root/caddy-fail" ]] || return 1
  if [[ "$1" == adapt ]]; then echo '{"host":["other.example.com"]}'; fi
}
apt-get() { echo "$*" >> "$root/apt-calls"; if [[ " $* " == *" install "* ]]; then rm -f "$root/no-caddy"; echo 'other.example.com {}' > "$root/etc/caddy/Caddyfile"; fi; }
dnf() { return 1; }
getent() { [[ "$2" != invalid.example.com ]]; }
ss() { if [[ -f "$root/busy" ]]; then echo 'LISTEN 0 80'; fi; }
export -f apt-get dnf getent ss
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
touch "$root/azure"
printf '2\n' | bash "$ctl" caddy > "$root/azure-msg"
grep -q 'Azure' "$root/azure-msg"
rm "$root/azure"
touch "$root/no-caddy" "$root/busy"
if printf '1\nfx.example.com\n' | bash "$ctl" caddy; then exit 1; fi
[[ ! -e "$root/apt-calls" ]]
rm "$root/busy"
if printf '1\ninvalid.example.com\n' | bash "$ctl" caddy; then exit 1; fi
[[ ! -e "$root/apt-calls" ]]
printf '1\nfx.example.com\n' | bash "$ctl" caddy
grep -q 'install caddy' "$root/apt-calls"
if printf '1\nother.example.com\n' | bash "$ctl" caddy; then exit 1; fi
touch "$root/https-fail"
if printf '1\nanother.example.com\n' | bash "$ctl" caddy; then exit 1; fi
rm "$root/https-fail"
grep -q 'fx.example.com' "$root/etc/caddy/Caddyfile"
printf '1\nfx.example.com\n' | bash "$ctl" caddy
[[ $(grep -c '^fx.example.com {' "$root/etc/caddy/Caddyfile") == 1 ]]
grep -q 'fx.example.com' "$root/etc/caddy/Caddyfile"
touch "$root/caddy-fail"
if printf '1\nbad.example.com\n' | bash "$ctl" caddy; then exit 1; fi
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
