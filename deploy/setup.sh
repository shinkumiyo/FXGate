#!/bin/sh
# FXGate one-command Linux installer & interactive panel (systemd + optional Caddy + optional API)
set -eu

REPO_DEFAULT=""
ENV_FILE=/etc/default/fxgate
CADDYFILE=/etc/caddy/Caddyfile
MARK_BEGIN='# >>> FXGate managed start >>>'
MARK_END='# <<< FXGate managed end <<<'
SERVICE=fxgate.service

has() { command -v "$1" >/dev/null 2>&1; }
fail() { printf '%s\n' "$*" >&2; exit 1; }

need_root() {
  if [ "$(id -u)" != 0 ]; then
    [ -f "$0" ] && has sudo || fail "请使用 root 或 sudo sh setup.sh 运行。"
    exec sudo sh "$0" "$@"
  fi
}

valid_domain() {
  case "$1" in
    ''|*[!a-zA-Z0-9.-]*|*..*|.*|*.) return 1 ;;
    *.*) return 0 ;;
    *) return 1 ;;
  esac
}

download_file() {
  url="$1"; dest="$2"
  case "$url" in https://*) ;; *) fail "仅支持 HTTPS 下载地址：$url" ;; esac
  if has curl; then
    curl --proto '=https' -fsSL "$url" -o "$dest"
  elif has wget; then
    wget -qO "$dest" "$url"
  else
    fail "缺少 curl 或 wget。"
  fi
}

verify_checksum() {
  dir="$1"; archive="$2"; sums_file="$3"
  [ -f "$sums_file" ] || fail "缺少 SHA256SUMS"
  expected=$(awk -v f="$archive" '$2 == f || $2 == "*" f { print $1; exit }' "$sums_file")
  [ -n "$expected" ] || fail "校验清单无对应记录"
  if has sha256sum; then
    (cd "$dir" && printf '%s  %s\n' "$expected" "$archive" | sha256sum -c -) || fail "SHA256 校验失败：$archive"
  elif has shasum; then
    actual=$(shasum -a 256 "$dir/$archive" | awk '{print $1}')
    [ "$actual" = "$expected" ] || fail "SHA256 校验失败：$archive"
  else
    fail "缺少 sha256sum 或 shasum"
  fi
}

setup_caddy() {
  if ! has caddy; then
    echo "未检测到 Caddy，服务将仅监听 127.0.0.1:7816。"
    echo "如需自动 HTTPS 反向代理，请先安装 Caddy，之后运行 fx -> 3 一键配置。"
    return 0
  fi
  printf "检测到本机已安装 Caddy，输入域名以自动配置 HTTPS 反代（留空跳过）："
  IFS= read -r domain || return 0
  domain=$(printf '%s' "$domain" | tr -d '[:space:]')
  [ -n "$domain" ] || { echo "已跳过 Caddy 配置。"; return 0; }
  valid_domain "$domain" || { echo "域名格式无效：$domain（已跳过）" >&2; return 0; }

  mkdir -p /etc/caddy
  [ -f "$CADDYFILE" ] || : > "$CADDYFILE"
  [ -f "${CADDYFILE}.bak.fxgate" ] || cp -a "$CADDYFILE" "${CADDYFILE}.bak.fxgate"
  saved=$(mktemp)
  cp -a "$CADDYFILE" "$saved"
  tmp=$(mktemp)
  awk -v b="$MARK_BEGIN" -v e="$MARK_END" '
    $0 == b { skip=1; next }
    $0 == e { skip=0; next }
    !skip { print }
  ' "$CADDYFILE" > "$tmp"
  cp -f "$tmp" "$CADDYFILE"
  rm -f "$tmp"
  cat >> "$CADDYFILE" <<EOF

$MARK_BEGIN
$domain {
    encode zstd gzip
    reverse_proxy 127.0.0.1:7816
}
$MARK_END
EOF
  if caddy validate --config "$CADDYFILE" >/dev/null 2>&1; then
    if systemctl is-active --quiet caddy 2>/dev/null; then
      systemctl reload caddy
    else
      caddy reload --config "$CADDYFILE" >/dev/null 2>&1 || { echo "Caddy 未运行，请启动后检查。" >&2; return 0; }
    fi
    rm -f "$saved"
    echo "Caddy 自动反代已完成：https://$domain -> 127.0.0.1:7816"
  else
    cp -a "$saved" "$CADDYFILE"
    rm -f "$saved"
    echo "Caddy 配置校验失败，已自动回滚原文件。" >&2
  fi
}

setup_api_key() {
  echo ""
  echo "可选：配置 Twelve Data 实时源（不填也可使用 Wise、欧洲央行、CFETS、加拿大央行、澳洲联储及 4 家银行）"
  printf "输入 Twelve Data API Key（隐藏输入，直接回车跳过）："
  stty -echo 2>/dev/null || true
  IFS= read -r tdkey || true
  stty echo 2>/dev/null || true
  echo ""
  tdkey=$(printf '%s' "$tdkey" | tr -d '[:space:]')
  [ -n "$tdkey" ] || { echo "未填写 API Key，保留已有配置。"; return 0; }
  touch "$ENV_FILE"
  chmod 600 "$ENV_FILE"
  tmp=$(mktemp)
  grep -v '^TWELVE_DATA_KEY=' "$ENV_FILE" > "$tmp" 2>/dev/null || true
  printf 'TWELVE_DATA_KEY=%s\n' "$tdkey" >> "$tmp"
  cp -f "$tmp" "$ENV_FILE"
  chmod 600 "$ENV_FILE"
  rm -f "$tmp"
  unset tdkey
  echo "已安全写入 $ENV_FILE（权限 600）。"
}

do_install() {
  explicit_base="${1:-${FX_RELEASE_BASE:-}}"
  [ "$(uname -s)" = Linux ] || fail "setup.sh 仅适用于 Linux。"
  has systemctl && [ -d /run/systemd/system ] || fail "当前系统未运行 systemd。"
  case "$(uname -m)" in
    x86_64|amd64) arch=amd64 ;;
    arm64|aarch64) arch=arm64 ;;
    *) fail "仅支持 x86_64 和 arm64 架构。" ;;
  esac
  archive="fxgate-linux-$arch.tar.gz"
  script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
  tmp=$(mktemp -d)
  archive_tmp="$tmp"
  trap 'rm -rf "$archive_tmp"' EXIT

  if [ -n "$explicit_base" ]; then
    explicit_base=${explicit_base%/}
    download_file "$explicit_base/$archive" "$tmp/$archive"
    download_file "$explicit_base/SHA256SUMS" "$tmp/SHA256SUMS" || true
    verify_checksum "$tmp" "$archive" "$tmp/SHA256SUMS"
  elif [ -f "$script_dir/$archive" ]; then
    cp "$script_dir/$archive" "$tmp/$archive"
    [ -f "$script_dir/SHA256SUMS" ] || fail "缺少 SHA256SUMS"
    verify_checksum "$tmp" "$archive" "$script_dir/SHA256SUMS"
  elif [ -f "$script_dir/../$archive" ]; then
    cp "$script_dir/../$archive" "$tmp/$archive"
    [ -f "$script_dir/../SHA256SUMS" ] || fail "缺少 SHA256SUMS"
    verify_checksum "$tmp" "$archive" "$script_dir/../SHA256SUMS"
  elif [ -n "$REPO_DEFAULT" ]; then
    download_file "$REPO_DEFAULT/$archive" "$tmp/$archive"
    download_file "$REPO_DEFAULT/SHA256SUMS" "$tmp/SHA256SUMS" || true
    verify_checksum "$tmp" "$archive" "$tmp/SHA256SUMS"
  else
    fail "未找到 $archive。请将 setup.sh 与安装包放在同一目录，或传入 HTTPS 发布地址：sudo sh setup.sh https://example.com/releases"
  fi

  tar -xzf "$tmp/$archive" -C "$tmp" fxgate fxgate.service fxgatectl
  for alias in fx FX; do
    if [ -e "/usr/local/bin/$alias" ] && [ "$(readlink "/usr/local/bin/$alias" 2>/dev/null || true)" != /usr/local/bin/fxgatectl ]; then
      fail "已存在其他程序 /usr/local/bin/$alias，已中止安装。"
    fi
  done
  install -d /usr/local/bin
  install -m 755 "$tmp/fxgate" /usr/local/bin/fxgate.new
  mv -f /usr/local/bin/fxgate.new /usr/local/bin/fxgate
  install -m 755 "$tmp/fxgatectl" /usr/local/bin/fxgatectl
  ln -sf /usr/local/bin/fxgatectl /usr/local/bin/fx
  ln -sf /usr/local/bin/fxgatectl /usr/local/bin/FX
  install -m 644 "$tmp/fxgate.service" "/etc/systemd/system/$SERVICE"

  if [ -t 0 ]; then
    setup_api_key
  fi

  systemctl daemon-reload
  systemctl enable "$SERVICE" >/dev/null
  systemctl restart "$SERVICE"
  sleep 1
  systemctl is-active --quiet "$SERVICE" || { journalctl -u "$SERVICE" -n 15 --no-pager; fail "FXGate 启动失败。"; }

  if [ -t 0 ]; then
    echo ""
    setup_caddy
  fi

  echo ""
  echo "服务已启动。默认本机地址 http://127.0.0.1:7816/"
  if has curl; then
    curl -fsS --max-time 4 http://127.0.0.1:7816/health || echo "请检查服务日志和自定义监听端口。" >&2
  fi
  echo "快捷命令：输入 fx 或 FX 随时打开管理菜单（状态 / API / Caddy / 日志 / 卸载）。"
}

do_uninstall() {
  if [ -x /usr/local/bin/fxgatectl ]; then
    /usr/local/bin/fxgatectl uninstall
    return
  fi
  systemctl stop "$SERVICE" 2>/dev/null || true
  systemctl disable "$SERVICE" 2>/dev/null || true
  rm -f "/etc/systemd/system/$SERVICE" /usr/local/bin/fxgate /usr/local/bin/fxgatectl /usr/local/bin/fx /usr/local/bin/FX
  systemctl daemon-reload 2>/dev/null || true
  echo "FXGate 已卸载。"
}

menu() {
  echo ""
  echo "=========================================="
  echo "  FXGate · 实时汇率看板 安装与管理"
  echo "=========================================="
  echo "  1) 安装 / 更新 FXGate（自动检测 Caddy）"
  echo "  2) 配置可选 API 密钥（Twelve Data）"
  echo "  3) 配置 / 更新 Caddy 自动反代"
  echo "  4) 查看状态 / 重启 / 查看日志"
  echo "  5) 卸载 FXGate（含清理 Caddy 配置）"
  echo "  0) 退出"
  echo "=========================================="
  printf "请选择 [0-5]："
  IFS= read -r opt || exit 0
  case "$opt" in
    1) do_install "${1:-}" ;;
    2) /usr/local/bin/fxgatectl api ;;
    3) /usr/local/bin/fxgatectl caddy ;;
    4) /usr/local/bin/fxgatectl status ;;
    5) do_uninstall ;;
    0) exit 0 ;;
    *) fail "无效选项。" ;;
  esac
}

need_root "$@"
case "${1:-}" in
  uninstall) do_uninstall ;;
  install) shift; do_install "${1:-}" ;;
  api) /usr/local/bin/fxgatectl api ;;
  caddy) /usr/local/bin/fxgatectl caddy ;;
  status|restart|stop|start|logs) /usr/local/bin/fxgatectl "$1" ;;
  https://*) do_install "$1" ;;
  '')
    if [ -t 0 ]; then menu ""; else do_install ""; fi
    ;;
  *) echo "用法: sudo sh setup.sh [install|uninstall|api|caddy|status|https://发布地址]"; exit 1 ;;
esac
