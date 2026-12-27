#!/usr/bin/env bash
# Disposable Ubuntu runner only. No DNS changes, public CA requests or trust-store edits.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]
test ! -e /etc/fxgate-proxy
# Even a stopped, custom Caddy must trigger manual setup.
mkdir -p "$RUNNER_TEMP/manual/bin"
touch "$RUNNER_TEMP/manual/bin/caddy"
chmod +x "$RUNNER_TEMP/manual/bin/caddy"
printf '2\n' | sudo env PATH="$RUNNER_TEMP/manual/bin:$PATH" bash setup.sh caddy > "$RUNNER_TEMP/manual/result"
grep -F '请手动配置' "$RUNNER_TEMP/manual/result"
test ! -e /etc/fxgate-proxy
trial=$(mktemp)
trap 'rm -f "$trial"' EXIT
# Keep the release logic, use a loopback-only test name and the local Caddy CA.
# Simulate a clean host despite preinstalled Apache. Still check real ports.
sed -e 's/^  other_proxy() {/  other_proxy() { return 1;/' \
    -e 's/getent ahosts "$domain"/getent ahosts localhost/' \
    -e 's/    encode zstd gzip/    tls internal\\n    encode zstd gzip/' \
    -e 's/curl -q --noproxy/curl -q --cacert "$(find -L \/var\/lib\/fxgate-proxy -name root.crt -print -quit 2>\/dev\/null)" --noproxy/' \
    -e 's/SECONDS+120/SECONDS+35/' setup.sh > "$trial"
grep -q 'tls internal' "$trial"
printf '1\nfxgate.test\n' | sudo bash "$trial" caddy
systemctl is-active --quiet fxgate-proxy
grep -Fq 'fxgate.test {' /etc/fxgate-proxy/Caddyfile
printf '1\nsecond.test\n' | sudo bash "$trial" caddy
grep -Fq 'second.test {' /etc/fxgate-proxy/Caddyfile
if grep -Fq 'fxgate.test {' /etc/fxgate-proxy/Caddyfile; then exit 1; fi
printf '3\ny\n' | fx caddy
test ! -e /etc/fxgate-proxy
test ! -e /usr/local/bin/fxgate-proxy
test ! -e /etc/systemd/system/fxgate-proxy.service
curl -fsS http://127.0.0.1:7816/health | grep -F 'FXGate OK'
