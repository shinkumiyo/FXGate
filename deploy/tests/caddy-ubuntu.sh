#!/usr/bin/env bash
# Disposable Ubuntu runner only. No DNS changes, public CA requests or trust-store edits.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]
test ! -e /etc/caddy/Caddyfile
test ! -e /usr/bin/caddy
trial=$(mktemp)
trap 'rm -f "$trial"' EXIT
# Keep the release logic, use a loopback-only test name and the local Caddy CA.
sed -e 's/getent ahosts "$domain"/getent ahosts localhost/' \
    -e 's/    encode zstd gzip/    tls internal\\n    encode zstd gzip/' \
    -e 's/curl -q --noproxy/curl -q --cacert "$(find \/var\/lib\/caddy -name root.crt -print -quit 2>\/dev\/null)" --noproxy/' \
    -e 's/SECONDS+120/SECONDS+35/' setup.sh > "$trial"
grep -q 'tls internal' "$trial"
printf '1\nfxgate.test\n' | sudo bash "$trial" caddy
systemctl is-active --quiet caddy
grep -Fq 'fxgate.test {' /etc/caddy/Caddyfile
printf '1\nsecond.test\n' | sudo bash "$trial" caddy
grep -Fq 'second.test {' /etc/caddy/Caddyfile
if grep -Fq 'fxgate.test {' /etc/caddy/Caddyfile; then exit 1; fi
printf '3\ny\n' | fx caddy
if grep -Fq 'FXGate managed' /etc/caddy/Caddyfile; then exit 1; fi
systemctl is-active --quiet caddy
curl -fsS http://127.0.0.1:7816/health | grep -F 'FXGate OK'
