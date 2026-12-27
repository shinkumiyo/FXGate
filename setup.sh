#!/usr/bin/env bash
# FXGate panel. Also installed as /usr/local/bin/fxgatectl.
if [ -z "${BASH_VERSION:-}" ]; then exec bash "$0" "$@"; fi

fxgate_panel() {
  set -uo pipefail
  local VERSION=v0.2.1
  local releases=https://github.com/shinkumiyo/FXGate/releases
  local bin=/usr/local/bin service=fxgate.service unit=/etc/systemd/system/fxgate.service
  local envfile=/etc/default/fxgate caddyfile=/etc/caddy/Caddyfile
  local state=/var/lib/fxgate private=/var/lib/private/fxgate
  local begin='# >>> FXGate managed start >>>' end='# <<< FXGate managed end <<<'
  local ctl="$bin/fxgatectl" exe="$bin/fxgate" arch
  local -a files=("$exe" "$ctl" "$unit" "$bin/fx" "$bin/FX")
  has() { command -v "$1" >/dev/null 2>&1; }
  fail() { echo "FXGate · $*" >&2; exit 1; }
  installed() { [[ -x "$exe" && -f "$unit" ]]; }
  active() { systemctl is-active --quiet "$service" 2>/dev/null; }
  current_version() {
    local v=''
    if [[ -f "$ctl" ]]; then
      v=$(awk '$1=="local" && $2 ~ /^VERSION=v[0-9]+\.[0-9]+\.[0-9]+$/ {print substr($2,9);exit}' "$ctl")
    fi
    echo "${v:-旧版}"
  }
  address() {
    local addr=''
    if [[ -f "$envfile" ]]; then
      addr=$(awk -F= '$1=="FX_LISTEN"{v=$2} END{print v}' "$envfile" | tr -d "\"'[:space:]")
    fi
    case "$addr" in
      :*|0.0.0.0:*|'[::]:'*) addr="127.0.0.1:${addr##*:}" ;;
    esac
    echo "${addr:-127.0.0.1:7816}"
  }
  show_address() {
    echo "本机地址  http://$(address)/"
    if [[ -f "$caddyfile" ]]; then
      awk -v b="$begin" '$0==b && (getline)>0 {print "访问地址  https://" $1 "/";exit}' "$caddyfile"
    fi
  }
  download() {
    echo "正在下载 ${1##*/} …"
    if has curl && curl -q -fsSL --proto '=https' --retry 2 --connect-timeout 12 --max-time 150 -o "$2" "$1"; then return; fi
    if has wget && wget -q -T 30 -t 3 -O "$2" "$1"; then return; fi
    fail "下载失败。请检查 curl 或 wget 是否可用，以及服务器能否连接 GitHub。"
  }
  health() {
    local url="http://$(address)/health" response='' i
    for i in {1..12}; do
      if active; then
        if has curl; then
          response=$(curl -q -fsS --noproxy '*' --max-time 2 "$url" 2>/dev/null) || response=''
        fi
        if [[ "$response" != 'FXGate OK' ]] && has wget; then
          response=$(wget -Y off -q -T 2 -t 1 -O - "$url" 2>/dev/null) || response=''
        fi
        [[ "$response" == 'FXGate OK' ]] && return 0
      fi
      sleep 1
    done
    return 1
  }
  # Replace each file on its own filesystem, never truncate a running executable.
  put() {
    local dst=$2 mode=$3 tmp
    tmp=$(mktemp "$dst.tmp.XXXXXX") || return 1
    if install -m "$mode" "$1" "$tmp" && mv -fT "$tmp" "$dst"; then return 0; fi
    rm -f -- "$tmp"
    return 1
  }
  remember() {
    local path
    for path in "${files[@]}"; do
      if [[ -e "$path" || -L "$path" ]]; then cp -a -- "$path" "$work/old-${path##*/}"; fi
    done
  }
  restore() {
    local path old bad=0
    echo "安装未完成，正在恢复原来的程序和服务状态 …" >&2
    systemctl stop "$service" 2>/dev/null || :
    if (( !was_enabled )); then systemctl disable "$service" 2>/dev/null || :; fi
    for path in "${files[@]}"; do
      old="$work/old-${path##*/}"
      if [[ -L "$old" ]]; then
        ln -sfnT "$(readlink "$old")" "$path" || bad=1
      elif [[ -f "$old" ]]; then
        put "$old" "$path" "$(stat -c '%a' "$old")" || bad=1
      else
        rm -f -- "$path" || bad=1
      fi
    done
    systemctl daemon-reload || bad=1
    if (( was_enabled )); then systemctl enable "$service" >/dev/null || bad=1; fi
    if (( was_active )); then systemctl start "$service" && health || bad=1; fi
    if (( bad )); then
      echo "恢复未完成，请检查服务日志。原文件保留在 $work" >&2
      keep=1
    else
      echo "已恢复原来的程序和服务状态。数据库没有回滚。" >&2
    fi
  }
  finish() {
    local rc=$?
    trap - EXIT INT TERM HUP
    set +e
    if (( rollback )); then restore; fi
    if (( !keep )); then rm -rf -- "$work"; fi
    exit "$rc"
  }
  owned() {
    if [[ -e "$unit" || -L "$unit" ]]; then
      [[ -f "$unit" && ! -L "$unit" ]] && grep -qF "ExecStart=$exe " "$unit" || fail "现有服务文件不属于标准 FXGate 安装，未改动。"
    elif [[ -e "$exe" || -e "$ctl" ]]; then
      fail "发现同名程序但缺少 FXGate 服务文件，请先确认安装路径。"
    fi
  }
  install_release() {
    local action=$1 dir= archive="fxgate-linux-$arch.tar.gz" ver old='' checksum a
    owned
    if installed; then
      old=$(current_version)
      [[ "$action" != install ]] || { echo "已安装 $old。想更新请选 2。"; return 0; }
    elif [[ "$action" == upgrade ]]; then
      fail "还没有安装，请先选 1。"
    fi
    for a in "$bin/fx" "$bin/FX"; do
      if [[ -e "$a" || -L "$a" ]]; then
        [[ "$(readlink "$a" || :)" == "$ctl" ]] || fail "$a 已由其他程序使用，未改动。"
      fi
    done
    has curl || has wget || fail "需要 curl 或 wget。"
    has sha256sum || fail "请先安装 coreutils（需要 sha256sum）。"
    if [[ "$action" == local ]]; then
      dir="${2:?请指定离线包目录}"
      cp "$dir/SHA256SUMS" "$work/SHA256SUMS"
    else
      download "$releases/latest/download/SHA256SUMS" "$work/SHA256SUMS"
    fi
    ver=$(awk '$1=="#" && $2=="FXGate" {print $3;exit}' "$work/SHA256SUMS")
    [[ "$ver" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "无法识别发布版本，请稍后再试。"
    checksum=$(awk -v f="$archive" '$2==f || $2=="*"f {print $1}' "$work/SHA256SUMS")
    [[ "$checksum" =~ ^[a-fA-F0-9]{64}$ ]] || fail "校验清单中缺少 $archive。"
    if [[ -n "$old" ]]; then
      if [[ "$old" == "$ver" ]]; then echo "当前已是 $ver，无需重启。"; return 0; fi
      if [[ "$old" == v* && "$(printf '%s\n' "$old" "$ver" | sort -V | tail -n1)" != "$ver" ]]; then
        fail "当前版本 $old 比 $ver 新，已跳过降级。"
      fi
      echo "准备升级 $old → $ver。数据库、密钥和域名设置会保留。"
    fi
    if [[ -n "$dir" ]]; then cp "$dir/$archive" "$work/$archive"
    else download "$releases/download/$ver/$archive" "$work/$archive"; fi
    (cd "$work" && printf '%s  %s\n' "$checksum" "$archive" | sha256sum -c -) || fail "安装包校验失败，未改动服务。"
    tar -xzf "$work/$archive" -C "$work" fxgate fxgatectl fxgate.service
    for a in fxgate fxgatectl fxgate.service; do
      [[ -s "$work/$a" && ! -L "$work/$a" && -f "$work/$a" ]] || fail "安装包缺少 $a。"
    done
    bash -n "$work/fxgatectl"
    grep -Fxq "  local VERSION=$ver" "$work/fxgatectl" || fail "安装包版本与校验清单不符。"
    mkdir -p "$bin"
    if active; then was_active=1; fi
    if systemctl is-enabled --quiet "$service" 2>/dev/null; then was_enabled=1; fi
    remember
    if [[ -z "$old" && -t 0 ]] && ! has_key; then configure_api first; fi
    rollback=1
    put "$work/fxgate" "$exe" 755
    put "$work/fxgatectl" "$ctl" 755
    put "$work/fxgate.service" "$unit" 644
    ln -sfnT "$ctl" "$bin/fx"
    ln -sfnT "$ctl" "$bin/FX"
    systemctl daemon-reload
    if [[ -z "$old" ]]; then systemctl enable "$service" >/dev/null; fi
    if [[ -z "$old" || "$was_active" == 1 ]]; then
      systemctl restart "$service"
      health || fail "服务健康检查未通过，请用 fx logs 查看日志。"
      rollback=0
      echo "FXGate $ver 已启动。"
      show_address
      echo "以后输入 fx 回到面板。配置域名选 8，API 密钥选 9。"
      if [[ -z "$old" && -t 0 ]] && has caddy; then
        echo "要通过域名访问吗？没有域名或已经配置反向代理，直接回车跳过。"
        change_caddy configure
      fi
    else
      rollback=0
      echo "已更新至 $ver，保持停止状态。选 3 启动。"
    fi
  }

  change_caddy() {
    local mode=$1 domain='' upstream bak="$work/caddy.saved" new="$work/Caddyfile"
    if [[ "$mode" == remove ]]; then
      [[ -f "$caddyfile" ]] && grep -Fxq "$begin" "$caddyfile" || return 0
    else
      has caddy || fail "请先安装 Caddy，已有其他反向代理可以跳过此项。"
      echo "请先把域名解析到这台服务器。启用后，知道网址的人都能访问看板和 CSV。"
      read -rp "输入域名（如 fx.example.com，回车取消）> " domain || return 0
      [[ -n "$domain" ]] || return 0
      [[ "$domain" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$ ]] || fail "只需输入域名，不要带 https:// 或路径。"
      upstream=$(address)
      [[ "$upstream" =~ ^([a-zA-Z0-9.-]+|\[[a-fA-F0-9:]+\]):[0-9]+$ ]] || fail "请检查 FX_LISTEN。"
    fi
    [[ ! -L "$caddyfile" ]] || fail "Caddyfile 为符号链接，请手动管理 FXGate 区块。"
    mkdir -p "$(dirname "$caddyfile")"
    if [[ -f "$caddyfile" ]]; then
      cp -p "$caddyfile" "$bak"
      awk -v b="$begin" -v e="$end" '
        $0==b {if(skip)exit 1;skip=1;next}
        $0==e {if(!skip)exit 1;skip=0;next}
        !skip {print}
        END {if(skip)exit 1}
      ' "$bak" > "$new" || fail "Caddyfile 标记不完整，已保留原文件。"
    else
      : > "$new"
    fi
    if [[ -n "$domain" ]]; then
      printf '\n%s\n%s {\n    encode zstd gzip\n    reverse_proxy %s\n}\n%s\n' "$begin" "$domain" "$upstream" "$end" >> "$new"
    fi
    if [[ -e "$bak" ]]; then cat "$new" > "$caddyfile"; else install -m 644 "$new" "$caddyfile"; fi
    if { has caddy && ! caddy validate --config "$caddyfile" >/dev/null; } ||
       { systemctl is-active --quiet caddy && ! systemctl reload caddy; }; then
      if [[ -f "$bak" ]]; then cat "$bak" > "$caddyfile"; else rm -f -- "$caddyfile"; fi
      fail "Caddy 校验或重载失败，已还原原配置。"
    fi
    if [[ -n "$domain" ]]; then
      echo "已写入 https://$domain/"
      systemctl is-active --quiet caddy || echo "Caddy 尚未运行，请启动 Caddy 后访问。"
    else echo "已移除 FXGate 的 Caddy 配置。"; fi
  }
  has_key() {
    [[ -f "$envfile" ]] && grep -Eq '^[[:space:]]*TWELVE_DATA_KEY=.[^[:space:]]*' "$envfile"
  }
  configure_api() {
    local choice key='' new="$work/environment"
    echo
    echo "  需要第二家市场报价吗？  ·  Twelve Data（可选）"
    echo "  只想换算或查银行牌价，直接回车即可。Wise 等 11 个来源无需密钥。"
    echo "  配置后可以对照 Wise 和 Twelve Data 同一时段的报价。"
    if [[ "${1:-}" == first ]]; then
      choice=1
    else
      if has_key; then
        echo "  当前已保存密钥。最近的采集结果请看网页底部「数据质量 → 来源状态」。"
      else
        echo "  尚未设置密钥。选 1 查看申请步骤。"
      fi
      read -rp "1 申请或更换密钥   2 清除密钥   0 返回 > " choice || return 0
    fi
    case "$choice" in
      1)
         echo "  ① 在浏览器打开 https://twelvedata.com/register 注册，已有账号可以跳过。"
         echo "  ② 登录后打开 https://twelvedata.com/account/api-keys 复制 API Key。"
         echo "  ③ 回到这里粘贴密钥并按回车。屏幕不会显示字符，请勿粘贴密码。"
         echo "  每次检查会请求 8 个币对，按本程序估算每天最多 768 个额度。"
         while :; do
           read -rsp "API Key（回车跳过，之后可用 fx → 9 补填）> " key || return 0
           echo
           [[ -n "$key" ]] || { echo "已跳过，保留现有设置。"; return 0; }
           [[ "$key" =~ ^[a-zA-Z0-9._-]+$ ]] && break
           echo "请只粘贴密钥本身，不要带空格、引号或 API Key 字样。"
         done;;
      2) read -rp "清除后将停止请求 Twelve Data，确认清除？[y/N] " choice || return 0
         [[ "$choice" == y || "$choice" == Y ]] || return 0;;
      *) return 0;;
    esac
    [[ ! -L "$envfile" ]] || fail "配置文件为符号链接，请手动更新。"
    : > "$new"
    if [[ -f "$envfile" ]]; then awk '!/^[[:space:]]*TWELVE_DATA_KEY=/' "$envfile" > "$new"; fi
    if [[ -n "$key" ]]; then printf 'TWELVE_DATA_KEY=%s\n' "$key" >> "$new"; fi
    mkdir -p "$(dirname "$envfile")"
    put "$new" "$envfile" 600
    if [[ "${1:-}" != first ]] && active; then systemctl restart "$service"; fi
    if [[ -n "$key" ]]; then
      echo "密钥已保存到 $envfile（权限 600）。下一轮采集时才会验证，最长需等约 15 分钟。"
      echo "打开网页底部「数据质量 → 来源状态」，找到 Twelve Data，查看最近成功时间。"
      echo "如果一直失败，选 7 查看日志，检查密钥、账户额度和网络。"
    else echo "已清除密钥。其他来源仍可使用。"; fi
    unset key
  }
  uninstall() {
    local mode=$1 answer a
    owned
    if [[ "$mode" == purge ]]; then
      echo "将移除服务、程序、快捷命令、受管反代、API 配置及全部本地汇率记录。"
      read -rp "数据无法找回。确认彻底卸载请输入 DELETE，回车取消 > " answer || return 0
      [[ "$answer" == DELETE ]] || { echo "已取消，未做改动。"; return 0; }
      if [[ -L "$state" && "$(readlink -f "$state" || :)" != "$private" ]] || [[ -L "$private" ]]; then
        fail "发现自定义数据链接，请先确认数据目录。"
      fi
    else
      read -rp "卸载程序并保留数据库和密钥？[y/N] " answer || return 0
      [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]] || { echo "已取消，未做改动。"; return 0; }
    fi
    change_caddy remove
    if [[ -f "$unit" ]]; then
      systemctl stop "$service"
      systemctl disable "$service"
      rm -f -- "$unit"
      systemctl daemon-reload
    fi
    for a in "$bin/fx" "$bin/FX"; do
      if [[ -L "$a" && "$(readlink "$a")" == "$ctl" ]]; then rm -f -- "$a"; fi
    done
    rm -f -- "$exe" "$ctl"
    if [[ "$mode" == purge ]]; then
      # DynamicUser stores the actual files under /var/lib/private.
      rm -f -- "$envfile"
      rm -rf --one-file-system -- "$state" "$private"
      echo "FXGate 已彻底卸载。其他站点、Caddy 本身和系统日志未改动。"
    else
      echo "程序已卸载。数据库和配置已保留，重新安装后可继续使用。"
    fi
  }
  run_action() (
    set -e
    local cmd=$1
    shift
    work=$(mktemp -d /tmp/fxgate.XXXXXXXX)
    rollback=0 keep=0 was_enabled=0 was_active=0
    trap finish EXIT
    trap 'exit 130' INT TERM HUP
    exec 9>/run/fxgate-manager.lock
    flock -n 9 || fail "另一个面板正在操作，请稍后再试。"
    case "$cmd" in
      install|upgrade|local) install_release "$cmd" "$@";;
      uninstall|purge) uninstall "$cmd";;
      status) show_address; systemctl status "$service" --no-pager || :;;
      logs) journalctl -u "$service" -n 60 --no-pager;;
      start|stop|restart|caddy|api)
        installed || fail "请先选 1 安装 FXGate。"
        case "$cmd" in
          api) configure_api;;
          caddy) change_caddy configure;;
          stop) systemctl stop "$service"; echo "已停止服务。";;
          start|restart) systemctl "$cmd" "$service"; health || fail "服务没有响应，请选 7 查看日志。"
                         echo "服务运行正常。"; show_address;;
        esac;;
      *) fail "用法：fx [install|upgrade|start|stop|restart|status|logs|caddy|api|uninstall|purge]";;
    esac
  )
  local opt cmd before after status
  local -a commands=(exit install upgrade start stop restart status logs caddy api uninstall purge)
  [[ "$(uname -s)" == Linux ]] || fail "请在 Linux VPS 上运行。"
  case "$(uname -m)" in
    x86_64|amd64) arch=amd64;;
    aarch64|arm64) arch=arm64;;
    *) fail "目前支持 x86_64 和 ARM64。";;
  esac
  has systemctl && [[ -d /run/systemd/system ]] || fail "需要使用 systemd 的 Linux 服务器。"
  has flock || fail "请先安装 util-linux（需要 flock）。"
  if (( EUID != 0 )); then
    has sudo || fail "请以 root 用户运行，或先安装 sudo。"
    # A /dev/fd script is not available after sudo closes inherited descriptors.
    exec sudo bash -c "$(declare -f fxgate_panel); fxgate_panel \"\$@\"" fxgate "$@"
  fi
  if [[ "${1:-menu}" != menu ]]; then run_action "$@"; return $?; fi
  while :; do
    before=$(current_version)
    status=未安装
    if installed; then
      if active; then status="$before · 运行中"; else status="$before · 已停止"; fi
    fi
    echo
    echo "  FXGate  ·  $status"
    echo "  ──────────────────────────────"
    echo "   1  安装并启动       2  升级到最新版"
    echo "   3  启动服务         4  停止服务"
    echo "   5  重启服务         6  状态与访问地址"
    echo "   7  最近日志         8  配置 HTTPS 域名"
    echo "   9  API 密钥        10  卸载并保留数据"
    echo "  11  彻底卸载         0  退出"
    echo
    read -rp "输入数字 > " opt || return 0
    [[ "$opt" =~ ^([0-9]|10|11)$ ]] || { echo "请输入 0 到 11 之间的数字。"; continue; }
    [[ "$opt" != 0 ]] || return 0
    cmd=${commands[opt]}
    run_action "$cmd"
    if (( $? != 0 )); then echo "操作未完成，请检查上方提示。"; continue; fi
    if [[ "$cmd" == purge || "$cmd" == uninstall ]] && ! installed; then return 0; fi
    if [[ "$cmd" == upgrade || "$cmd" == install ]] && installed; then
      after=$(current_version)
      if [[ "$after" != "$before" && "$after" != "$VERSION" ]]; then exec bash "$ctl" menu; fi
    fi
  done
}
fxgate_panel "$@"
