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
    -e 's/SECONDS+120/SECONDS+1/;s/^  other_proxy() {/  other_proxy() { [[ -f "$root\/manual" ]]; return; /' \
    -e 's/if (( EUID != 0 ));/if false;/' setup.sh > "$root/setup.sh"
sed "s|/usr/local/bin|$root/usr/local/bin|g" deploy/fxgate.service > "$root/assets/fxgate.service"
uname() { if [[ "$1" == -s ]]; then echo Linux; else echo x86_64; fi; }
systemctl() {
  case "$1" in
    clean) return 0;;
    is-active)
      case "${*: -1}" in
        caddy) [[ ! -f "$root/no-caddy" && ! -f "$root/stopped-caddy" ]];;
        *) [[ -f "$root/active" ]];;
      esac;;
    list-units)
      if [[ -f "$root/ext-caddy" ]]; then echo "custom-caddy.service loaded active running Custom Caddy"; fi;;
    show)
      if [[ " $* " == *" FragmentPath "* ]]; then echo "$root/etc/systemd/system/fxgate-proxy.service"
      elif [[ " $* " == *" custom-caddy.service "* && " $* " == *" ExecStart "* && -f "$root/ext-caddy" ]]; then
        echo "{ path=/usr/local/bin/caddy ; argv[]=/usr/local/bin/caddy run --config $root/etc/custom-caddy.conf ; }"
      elif [[ " $* " == *" ExecStart "* && -f "$root/sys-caddy" ]]; then echo "/usr/bin/caddy run --environ --config $root/etc/caddy/Caddyfile"
      elif [[ " $* " == *" User "* && -f "$root/sys-caddy" ]]; then echo "caddy"
      fi;;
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
runuser() {
  # Verify validation file is outside the 0700 work directory before invoking caddy.
  shift 3
  local cfg="${*: -1}"
  [[ "$cfg" == "$root/etc/caddy/.fxgate-check."* && -f "$cfg" ]] || return 1
  "$@"
}
caddy() {
  [[ ! -e "$root/caddy-fail" ]] || return 1
  if [[ "$1" == adapt ]]; then echo '{"host":["other.example.com"]}'; fi
}
apt-get() { echo "$*" >> "$root/apt-calls"; touch caddy_1.deb; }
dpkg-deb() { mkdir -p usr/bin; printf '#!/bin/sh\nexit 0\n' > usr/bin/caddy; chmod +x usr/bin/caddy; }
export -f dpkg-deb
dnf() { return 1; }
getent() { [[ "$2" != invalid.example.com ]]; }
ss() { if [[ -f "$root/busy" ]]; then echo 'LISTEN 0 80'; fi; }
export -f apt-get dnf getent ss
journalctl() { echo 'log sample'; }
# MSYS cannot create Linux symlinks without host permissions.
ln() { printf '%s\n' "$2" > "$3"; }
readlink() { cat "$1"; }
export -f uname systemctl curl wget flock runuser caddy journalctl ln readlink
bundle() (
  cd "$root/assets"
  sed "s/^  local VERSION=.*/  local VERSION=$1/" "$root/setup.sh" > fxgatectl
  printf '#!/bin/sh\n# %s\n' "$2" > fxgate
  tar -czf fxgate-linux-amd64.tar.gz fxgate fxgatectl fxgate.service
  { echo "# FXGate $1"; sha256sum fxgate-linux-amd64.tar.gz; } > SHA256SUMS
)
# First-use and narrow SSH views, including a disabled but boot-enabled proxy.
touch "$root/manual"
printf '0\n' | COLUMNS=38 NO_COLOR=1 bash "$root/setup.sh" > "$root/first"
grep -q '首次安装' "$root/first"
grep -q '手动配置反向代理' "$root/first"
if grep -Eq '删除全部数据|重启服务|升级到最新版' "$root/first"; then exit 1; fi
if grep -q $'\033' "$root/first"; then exit 1; fi
rm "$root/manual"
sed 's/\[\[ -S .*docker.sock \]\] || return 0/true/' "$root/setup.sh" > "$root/docker-panel"
docker() { :; }
export -f docker
timeout() { echo "another 0.0.0.0:80->8080/tcp"; }
export -f timeout
printf '0\n' | bash "$root/docker-panel" > "$root/docker-log"
grep -q '端口占用' "$root/docker-log"
unset -f docker timeout
bundle v0.2.1 good
printf '1\n4\n8\n2\n1\n3\n0\n' | bash "$root/setup.sh" > "$root/log"
[[ -f "$root/active" && -f "$root/enabled" && -x "$ctl" ]]
grep -q 'log sample' "$root/log"
grep -q 'v0.2.1' "$root/log"
printf '0\n' | COLUMNS=36 bash "$ctl" > "$root/narrow"
grep -q '状态与地址' "$root/narrow"
grep -q '删除全部数据' "$root/narrow"
printf '0\n' | COLUMNS=86 bash "$ctl" > "$root/wide"
grep -q '1  启动服务.*2  停止服务' "$root/wide"
if grep -q '启动服务.*停止服务' "$root/narrow"; then exit 1; fi
printf '6\n1\nfake_test_value\n0\n' | bash "$ctl" > "$root/keylog"
grep -q 'fake_test_value' "$root/etc/default/fxgate"
grep -q '已接收 15 个字符' "$root/keylog"
printf '6\n0\n' | bash "$ctl" > "$root/keyhint"
grep -q 'fake...alue（共 15 个字符）' "$root/keyhint"
! grep -q 'fake_test_value' "$root/keylog"
echo 'other.example.com {}' > "$root/etc/caddy/Caddyfile"
touch "$root/manual"
# Read-only detection of an external active Caddy site pointing at FXGate's port.
cat > "$root/etc/custom-caddy.conf" <<'EOF'
{
    admin off
}
other.example.com {
    reverse_proxy 127.0.0.1:7777
}
# commented.example.com { reverse_proxy 127.0.0.1:7816 }
ext.example.com {
    encode zstd gzip
    reverse_proxy 127.0.0.1:7816
}
EOF
touch "$root/ext-caddy"
printf '0\n' | bash "$ctl" > "$root/ext-panel"
grep -q 'https://ext.example.com/' "$root/ext-panel"
grep -q '外部反代（只读，未托管）' "$root/ext-panel"
bash "$ctl" status > "$root/ext-status"
grep -q 'https://ext.example.com/（外部反代，只读）' "$root/ext-status"
printf '2\n' | bash "$ctl" caddy > "$root/ext-caddy-menu"
grep -q '当前外部  https://ext.example.com/' "$root/ext-caddy-menu"
rm "$root/ext-caddy" "$root/etc/custom-caddy.conf"
printf '2\n' | bash "$ctl" caddy | grep '转发目标' >/dev/null
if printf '1\nfx.example.com\n' | bash "$ctl" caddy; then exit 1; fi
rm "$root/manual"
# Active standard system Caddy should be reused safely with rollback and clean removal.
cat > "$root/etc/caddy/Caddyfile" <<'EOF'
# fx.example.com
other.example.com {}
EOF
touch "$root/sys-caddy"
printf '0\n' | bash "$ctl" caddy > "$root/shared-menu"
grep -q '复用正在运行的系统 Caddy' "$root/shared-menu"
if printf '1\nother.example.com\n' | bash "$ctl" caddy; then exit 1; fi
touch "$root/https-fail"
if printf '1\nbroken.example.com\n' | bash "$ctl" caddy; then exit 1; fi
rm "$root/https-fail"
if grep -q 'broken.example.com' "$root/etc/caddy/Caddyfile"; then exit 1; fi
grep -q 'other.example.com' "$root/etc/caddy/Caddyfile"
printf '1\nfx.example.com\n' | bash "$ctl" caddy
grep -q 'other.example.com' "$root/etc/caddy/Caddyfile"
grep -q 'fx.example.com' "$root/etc/caddy/Caddyfile"
! compgen -G "$root/etc/caddy/.fxgate-check.*" >/dev/null
printf '3\ny\n' | bash "$ctl" caddy
grep -q 'other.example.com' "$root/etc/caddy/Caddyfile"
grep -q '# fx.example.com' "$root/etc/caddy/Caddyfile"
if grep -q 'fx.example.com {' "$root/etc/caddy/Caddyfile"; then exit 1; fi
printf '1\nfx.example.com\n' | bash "$ctl" caddy
bash "$ctl" uninstall <<< $'y\n'
grep -q 'other.example.com' "$root/etc/caddy/Caddyfile"
grep -q '# fx.example.com' "$root/etc/caddy/Caddyfile"
if grep -q 'fx.example.com {' "$root/etc/caddy/Caddyfile"; then exit 1; fi
rm "$root/sys-caddy"
bash "$root/setup.sh" install
touch "$root/busy"
if printf '1\nfx.example.com\n' | bash "$ctl" caddy; then exit 1; fi
rm "$root/busy"
if printf '1\ninvalid.example.com\n' | bash "$ctl" caddy; then exit 1; fi
[[ ! -f "$root/apt-calls" ]]
printf '1\nfx.example.com\n' | bash "$ctl" caddy
grep -q 'download caddy' "$root/apt-calls"
touch "$root/https-fail"
if printf '1\nanother.example.com\n' | bash "$ctl" caddy; then exit 1; fi
rm "$root/https-fail"
grep -q 'fx.example.com' "$root/etc/fxgate-proxy/Caddyfile"
echo '# user' >> "$root/etc/fxgate-proxy/Caddyfile"
if printf '1\nchanged.example.com\n' | bash "$ctl" caddy; then exit 1; fi
grep -q '# user' "$root/etc/fxgate-proxy/Caddyfile"
sed -i '$d' "$root/etc/fxgate-proxy/Caddyfile"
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
printf '2\n7\n0\n' | bash "$ctl" > "$root/upgrade"
[[ ! -f "$root/active" && -f "$root/wget-used" ]]
grep -q next "$root/usr/local/bin/fxgate"
grep -q fake_test_value "$root/etc/default/fxgate"
printf '10\nno\n0\n' | bash "$ctl" > "$root/keep"
[[ -x "$ctl" ]]
printf '9\ny\n' | bash "$ctl" > "$root/uninstall"
[[ ! -f "$ctl" && -f "$root/var/lib/private/fxgate/record" && -f "$root/etc/default/fxgate" ]]
grep -q 'other.example.com' "$root/etc/caddy/Caddyfile"
grep -q '# fx.example.com' "$root/etc/caddy/Caddyfile"
if grep -q 'fx.example.com {' "$root/etc/caddy/Caddyfile"; then exit 1; fi
bash "$root/setup.sh" install
printf '10\nDELETE\n' | bash "$ctl" > "$root/purge"
[[ ! -f "$ctl" && ! -d "$root/var/lib/private/fxgate" && ! -f "$root/etc/default/fxgate" && ! -d "$root/var/lib/fxgate" ]]
echo 'PASS: lifecycle, API, Caddy, rollback, digest mismatch, wget, preserve, purge'
