#!/usr/bin/env bash
# FXGate panel. Also installed as /usr/local/bin/fxgatectl.
if [ -z "${BASH_VERSION:-}" ]; then exec bash "$0" "$@"; fi

fxgate_panel() {
  set -uo pipefail
  local VERSION=v0.2.7
  local releases=https://github.com/shinkumiyo/FXGate/releases
  local bin=/usr/local/bin service=fxgate.service unit=/etc/systemd/system/fxgate.service
  local envfile=/etc/default/fxgate proxy=fxgate-proxy.service proxy_dir=/etc/fxgate-proxy
  local proxy_bin="$bin/fxgate-proxy" proxy_unit="/etc/systemd/system/$proxy"
  local caddyfile="$proxy_dir/Caddyfile" receipt="$proxy_dir/files.sha256"
  local sys_caddyfile=/etc/caddy/Caddyfile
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
  external_https_host() {
    local port pub unit es cfg found=''
    if [[ -f "$envfile" ]]; then
      pub=$(awk -F= '$1=="FX_PUBLIC_URL"{sub(/^[[:space:]]*FX_PUBLIC_URL=/,""); v=$0} END{print v}' "$envfile" | tr -d "\"'[:space:]")
      if [[ "$pub" =~ ^https://(([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63})/?$ ]]; then
        echo "${BASH_REMATCH[1]}"
        return 0
      fi
    fi
    port=$(address)
    port=${port##*:}
    [[ "$port" =~ ^[0-9]+$ ]] || return 1
    local -a configs=()
    while IFS= read -r unit; do
      [[ -n "$unit" && "$unit" != "$proxy" ]] || continue
      es=$(systemctl show "$unit" -p ExecStart --value 2>/dev/null) || continue
      cfg=$(grep -oE -- '--config[= ][^ ;]+' <<<"$es" | head -n1 | sed -E 's/^--config[= ]//')
      [[ -n "$cfg" && -f "$cfg" ]] && configs+=("$cfg")
    done < <(systemctl list-units --type=service --state=active --no-legend --no-pager 2>/dev/null | awk '$1 ~ /caddy.*\.service$/ {print $1}')
    if [[ -f "$sys_caddyfile" ]]; then configs+=("$sys_caddyfile"); fi
    for cfg in "${configs[@]}"; do
      found=$(awk -v port="$port" '
        function clean_host(line,    s) {
          sub(/\{.*/, "", line)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
          sub(/,.*/, "", line)
          if (line ~ /^http:\/\//) return ""
          sub(/^https:\/\//, "", line)
          if (line ~ /^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$/) return line
          return ""
        }
        {
          raw = $0
          sub(/(^|[[:space:]])#.*/, "", raw)
          tmp = raw; o = gsub(/\{/, "{", tmp)
          tmp = raw; c = gsub(/\}/, "}", tmp)
          if (depth == 0 && o > 0) site = clean_host(raw)
          depth += o
          if (depth >= 1 && site != "" && raw ~ ("reverse_proxy[[:space:]]+(http://)?(127\\.0\\.0\\.1|localhost|\\[::1\\]):" port "([[:space:];}/]|$)")) {
            print site
            exit
          }
          depth -= c
          if (depth <= 0) { depth = 0; site = "" }
        }
      ' "$cfg" 2>/dev/null) || found=''
      if [[ -n "$found" ]]; then echo "$found"; return 0; fi
    done
    return 1
  }
  show_address() {
    local ext=''
    echo "本机地址  http://$(address)/"
    if [[ -f "$caddyfile" ]]; then
      awk -v b="$begin" '$0==b && (getline)>0 {print "访问地址  https://" $1 "/";exit}' "$caddyfile"
    elif [[ -f "$sys_caddyfile" ]] && grep -Fxq "$begin" "$sys_caddyfile"; then
      awk -v b="$begin" '$0==b && (getline)>0 {print "访问地址  https://" $1 "/";exit}' "$sys_caddyfile"
    else
      ext=$(external_https_host) || ext=''
      if [[ -n "$ext" ]]; then echo "访问地址  https://$ext/（外部反代，只读）"; fi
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
  put_ref() {
    local src=$1 dst=$2 ref=$3 tmp mode
    mode=$(stat -c '%a' "$ref") || return 1
    tmp=$(mktemp "$dst.tmp.XXXXXX") || return 1
    if install -m "$mode" "$src" "$tmp" && { chown --reference="$ref" "$tmp" 2>/dev/null || :; } && mv -fT "$tmp" "$dst"; then
      return 0
    fi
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
    if [[ -n "${sys_checkfile:-}" ]]; then rm -f -- "$sys_checkfile"; fi
    if (( sys_proxy_rollback )); then restore_sys_caddy; fi
    if (( proxy_rollback )); then restore_caddy; fi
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
      [[ "$action" != install ]] || { echo "已安装 $old。想更新请选 7。"; return 0; }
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
      echo "以后输入 fx 回到面板。配置域名选 5，API 密钥选 6。"
      if [[ -z "$old" && -t 0 ]]; then
        change_caddy configure
      fi
    else
      rollback=0
      echo "已更新至 $ver，保持停止状态。选 1 启动。"
    fi
  }

  ports_free() {
    local busy
    if has ss; then
      busy=$(ss -H -ltn 'sport = :80 or sport = :443') || return 1
      [[ -z "$busy" ]]
    else
      local -a net=(/proc/net/tcp)
      if [[ -r /proc/net/tcp6 ]]; then net+=(/proc/net/tcp6); fi
      awk '$4=="0A" && $2 ~ /:(0050|01BB)$/ {exit 1}' "${net[@]}"
    fi
  }
  # Never adopt a system proxy, even if it uses conventional paths.
  proxy_fingerprint() {
    sha256sum "$proxy_bin" "$proxy_unit" "$caddyfile"
  }
  proxy_owned() {
    local path fragment drops
    [[ -d "$proxy_dir" && ! -L "$proxy_dir" ]] || return 1
    for path in "$proxy_bin" "$proxy_unit" "$caddyfile" "$receipt"; do
      [[ -f "$path" && ! -L "$path" ]] || return 1
    done
    fragment=$(systemctl show "$proxy" -p FragmentPath --value) || return 1
    drops=$(systemctl show "$proxy" -p DropInPaths --value) || return 1
    [[ "$fragment" == "$proxy_unit" && -z "$drops" ]] || return 1
    proxy_fingerprint | cmp -s - "$receipt"
  }
  docker_free() {
    [[ -S /run/docker.sock ]] || return 0
    local rows
    has docker && has timeout || return 1
    rows=$(timeout 4 docker --host unix:///run/docker.sock ps --format '{{.Ports}}') || return 1
    ! grep -Eq ':(80|443)->[0-9]+/tcp' <<<"$rows"
  }
  other_proxy() {
    local cmd path units
    for cmd in nginx openresty caddy apache2 httpd traefik haproxy; do
      if has "$cmd"; then return 0; fi
    done
    for path in /etc/{nginx,caddy,openresty,apache2,httpd,traefik,haproxy} /usr/local/{nginx,openresty} /www/server/nginx; do
      if [[ -e "$path" || -L "$path" ]]; then return 0; fi
    done
    units=$(systemctl list-unit-files --type=service --no-legend --no-pager) || return 0
    grep -Eiq '^[^[:space:]]*(nginx|caddy|openresty|apache2|httpd|traefik|haproxy)[^[:space:]]*\.service[[:space:]]' <<<"$units"
  }
  caddy_standard() {
    local start
    systemctl is-active --quiet caddy 2>/dev/null || return 1
    has caddy && [[ -f "$sys_caddyfile" && ! -L "$sys_caddyfile" && ! -L /etc/caddy ]] || return 1
    start=$(systemctl show caddy -p ExecStart --value 2>/dev/null) || return 1
    [[ "$start" =~ --config(=|[[:space:]])/etc/caddy/Caddyfile([[:space:]]|;|$) && "$start" != *--resume* ]]
  }
  caddy_check() {
    local user
    user=$(systemctl show caddy -p User --value 2>/dev/null) || user=''
    if [[ -n "$user" && "$user" != root ]]; then
      runuser -u "$user" -- caddy "$@"
    else
      caddy "$@"
    fi
  }
  validate_sys_caddy() {
    local src=$1 ref=$2 check rc=0
    check=$(mktemp "$(dirname "$sys_caddyfile")/.fxgate-check.XXXXXX") || return 1
    sys_checkfile=$check
    if put_ref "$src" "$check" "$ref"; then
      caddy_check validate --adapter caddyfile --config "$check" || rc=$?
    else
      rc=1
    fi
    rm -f -- "$check"
    sys_checkfile=''
    return "$rc"
  }
  strip_sys_block() {
    awk -v b="$begin" -v e="$end" '
      $0==b { if (skip || seen++) exit 1; skip=1; next }
      $0==e { if (!skip) exit 1; skip=0; next }
      !skip { print }
      END { if (skip) exit 1 }
    ' "$1"
  }
  restore_sys_caddy() {
    local failed=0
    if ! cmp -s "$sys_caddyfile" "$work/sys-Caddyfile"; then
      echo "系统 Caddy 配置已被外部改动，未覆盖。备份位于 $work。" >&2
      keep=1
      return 0
    fi
    put_ref "$work/sys-saved" "$sys_caddyfile" "$work/sys-saved" || failed=1
    systemctl reload caddy || failed=1
    if (( failed )); then
      keep=1
      echo "无法恢复系统 Caddy，请检查 $work。" >&2
    else
      echo "已撤销本次系统 Caddy 变更，原站点未受影响。" >&2
    fi
  }
  proxy_reason() {
    local start other_caddy c port_info
    if systemctl is-active --quiet caddy 2>/dev/null; then
      start=$(systemctl show caddy -p ExecStart --value 2>/dev/null) || start=''
      if [[ -n "$start" ]]; then
        echo "检测到正在运行自定义 caddy.service（未使用标准 /etc/caddy/Caddyfile）"
        return
      fi
    fi
    other_caddy=$(systemctl list-units --type=service --state=active --no-legend --no-pager 2>/dev/null | awk '$1 ~ /caddy/ {print $1; exit}') || other_caddy=''
    if [[ -n "$other_caddy" ]]; then
      echo "检测到运行中的独立代理服务 $other_caddy（非标准系统 caddy.service）"
      return
    fi
    for c in nginx openresty apache2 httpd traefik haproxy; do
      if has "$c"; then
        echo "检测到已安装 $c，FXGate 不会改动其配置"
        return
      fi
    done
    if ! ports_free; then
      port_info=$(ss -H -ltnp 'sport = :80 or sport = :443' 2>/dev/null | head -n1) || port_info=''
      if [[ -n "$port_info" ]]; then
        echo "80/443 端口已被占用：$port_info"
      else
        echo "80/443 端口已被其他服务占用"
      fi
      return
    fi
    if ! docker_free 2>/dev/null; then
      echo "检测到容器占用了 80/443 端口"
      return
    fi
    echo "未确认有独立的标准反代环境，请手动配置"
  }
  proxy_plan() {
    local path
    if proxy_owned; then
      echo owned
      return
    fi
    for path in "$proxy_dir" "$proxy_bin" "$proxy_unit" "$proxy_unit.d" /var/lib/{,private/}fxgate-proxy; do
      if [[ -e "$path" || -L "$path" ]]; then echo manual; return; fi
    done
    if caddy_standard; then
      echo shared
    elif systemctl cat "$proxy" >/dev/null 2>&1 || other_proxy; then
      echo manual
    elif ! ports_free || ! docker_free 2>/dev/null; then
      echo busy
    elif { has apt-get && has dpkg-deb; } || { has dnf && has rpm2cpio && has cpio && has rpmkeys; }; then
      echo new
    else
      echo manual
    fi
  }
  prepare_proxy() {
    echo "从系统软件源下载 Caddy，仅供 FXGate 使用。"
    mkdir "$work/pkg"
    (
      cd "$work/pkg"
      if has apt-get && has dpkg-deb; then
        if ! apt-get -q download caddy; then
          apt-get -q update
          apt-get -q download caddy
        fi
        dpkg-deb -x caddy_*.deb .
      else
        dnf -y download caddy
        rpmkeys --checksig caddy-*.rpm
        rpm2cpio caddy-*.rpm | cpio -id './usr/bin/caddy'
      fi
    )
    [[ -f "$work/pkg/usr/bin/caddy" && ! -L "$work/pkg/usr/bin/caddy" ]] || fail "未取得 Caddy，请使用手动反代。"
    printf '%s\n' '[Unit]' 'Description=FXGate HTTPS' 'After=network-online.target fxgate.service' \
      'Wants=network-online.target' '[Service]' 'DynamicUser=yes' 'StateDirectory=fxgate-proxy' \
      'StateDirectoryMode=0700' 'Environment=XDG_DATA_HOME=/var/lib/fxgate-proxy' \
      'Environment=XDG_CONFIG_HOME=/var/lib/fxgate-proxy' \
      "ExecStart=$proxy_bin run --adapter caddyfile --config $caddyfile" \
      'AmbientCapabilities=CAP_NET_BIND_SERVICE' 'CapabilityBoundingSet=CAP_NET_BIND_SERVICE' \
      'NoNewPrivileges=yes' 'ProtectSystem=strict' 'ProtectHome=yes' 'PrivateTmp=yes' 'UMask=0077' \
      'Restart=on-failure' 'RestartSec=5' '[Install]' 'WantedBy=multi-user.target' > "$work/proxy.service"
  }
  discard_proxy() {
    systemctl stop "$proxy" || return 1
    systemctl disable "$proxy" || return 1
    systemctl clean --what=state "$proxy" || return 1
    rm -f -- "$proxy_bin" "$proxy_unit" "$caddyfile" "$receipt" || return 1
    rmdir "$proxy_dir" 2>/dev/null || :
    systemctl daemon-reload
  }
  web_ready() {
    local host=$1 reply='' until_time=$((SECONDS+120))
    while (( SECONDS < until_time )); do
      if has curl; then
        reply=$(curl -q --noproxy '*' -fsS --max-time 4 --resolve "$host:443:127.0.0.1" "https://$host/health" 2>/dev/null) || reply=''
      elif has wget; then
        reply=$(wget -Y off --max-redirect=0 -q -T 4 -t 1 -O - "https://$host/health" 2>/dev/null) || reply=''
      fi
      [[ "$reply" == 'FXGate OK' ]] && return 0
      sleep 2
    done
    return 1
  }
  restore_caddy() {
    if ! cmp -s "$caddyfile" "$work/Caddyfile"; then
      echo "代理配置已被外部改动，未覆盖。请检查 $work。" >&2
      keep=1
    elif [[ -f "$work/original" ]]; then
      if put "$work/original" "$caddyfile" 644 && put "$work/receipt" "$receipt" 600; then
        if (( proxy_running )); then systemctl restart "$proxy" || keep=1
        else systemctl stop "$proxy" || keep=1; fi
      else keep=1; fi
    else
      discard_proxy || keep=1
    fi
    if (( keep )); then echo "请人工检查 FXGate 专用代理。备份位于 $work。" >&2
    else echo "已撤销本次 HTTPS 变更，其他代理未改动。" >&2; fi
  }
  change_caddy() {
    local mode=$1 plan choice domain upstream binary
    if [[ "$mode" == remove ]]; then
      if proxy_owned; then
        discard_proxy
        echo "已删除 FXGate 专用反代及其证书。"
      elif [[ -e "$proxy_dir" || -e "$proxy_unit" || -e "$proxy_bin" ]]; then
        echo "代理文件已被改动或归属不明，请手动处理。未停止或修改代理。" >&2
      fi
      if [[ -f "$sys_caddyfile" ]] && grep -Fxq "$begin" "$sys_caddyfile"; then
        if caddy_standard; then
          cp -p "$sys_caddyfile" "$work/sys-saved"
          strip_sys_block "$sys_caddyfile" > "$work/sys-Caddyfile" || fail "系统 Caddy 受控区块异常，请手动检查 $sys_caddyfile。"
          validate_sys_caddy "$work/sys-Caddyfile" "$work/sys-saved" || fail "移除区块后校验失败，已保留 $sys_caddyfile。"
          put_ref "$work/sys-Caddyfile" "$sys_caddyfile" "$work/sys-saved"
          sys_proxy_rollback=1
          systemctl reload caddy || fail "重载系统 Caddy 失败。"
          sys_proxy_rollback=0
          echo "已从系统 Caddy 移除 FXGate 域名区块，其他站点未受影响。"
        else
          echo "检测到系统 Caddy 内的 FXGate 区块，但当前非标准运行状态，请手动检查 $sys_caddyfile。" >&2
        fi
      fi
      return 0
    fi
    plan=$(proxy_plan)
    upstream=$(address)
    title 访问方式
    case "$plan" in
      new) echo "  1  安装 FXGate 专用 Caddy，自动配置 HTTPS";;
      owned) echo "  1  更换 FXGate 专用反代的域名";;
      shared) echo "  1  复用正在运行的系统 Caddy，自动添加独立站点";;
      busy) echo "  80/443 已占用或无法确认，请使用手动反代。";;
      manual) echo "  未确认有独立的反代环境，请手动配置。";;
    esac
    if [[ "$plan" == manual || "$plan" == busy ]]; then
      local ext=''
      ext=$(external_https_host) || ext=''
      if [[ -n "$ext" ]]; then
        echo "  当前外部  https://$ext/（只读识别，不会修改或删除）"
      fi
      echo "  原因      $(proxy_reason)"
      echo "  转发目标  http://$upstream"
      hint "不会修改或重载已有服务。"
    elif [[ "$plan" == shared ]]; then
      hint "仅维护 FXGate 受控区块，自动备份、校验并支持失败回滚。"
    fi
    echo "  2  查看手动反代说明"
    if [[ "$plan" == owned ]] || { [[ "$plan" == shared ]] && grep -Fxq "$begin" "$sys_caddyfile"; }; then
      echo "  3  移除 FXGate 域名配置"
    fi
    echo "  0  暂不更改"
    read -rp "  ${accent}选择${plain}（回车跳过）> " choice || return 0
    case "$choice" in
      0|'') return 0;;
      2) echo "在你使用的代理中添加站点，绑定域名和证书，转发目标 http://$upstream"
         echo
         echo "Caddy 示例："
         echo "  fx.example.com {"
         echo "      encode zstd gzip"
         echo "      reverse_proxy $upstream"
         echo "  }"
         echo
         echo "Nginx 示例（放在 HTTPS server 块内）："
         echo "  location / {"
         echo "      proxy_pass http://$upstream;"
         echo "      proxy_set_header Host \$host;"
         echo "      proxy_set_header X-Forwarded-Proto \$scheme;"
         echo "  }"
         echo
         echo "容器内的 127.0.0.1 指向容器自身，请确认代理能访问宿主机。"
         echo "公开后看板和 CSV 无需登录即可访问。"
         return 0;;
      3) [[ "$plan" == owned ]] || { [[ "$plan" == shared ]] && grep -Fxq "$begin" "$sys_caddyfile"; } || fail "没有可移除的 FXGate 域名配置。"
         read -rp "移除 FXGate 域名配置？[y/N] " choice || return 0
         [[ "$choice" == [yY] ]] || return 0
         change_caddy remove
         return 0;;
      1) [[ "$plan" == new || "$plan" == owned || "$plan" == shared ]] || fail "请选 2 查看手动配置说明。";;
      *) fail "请输入菜单中的编号。";;
    esac
    [[ "$upstream" =~ ^(127\.0\.0\.1|localhost|\[::1\]):[0-9]+$ ]] || fail "自定义监听地址请手动反代。"
    active && health || fail "请先选 1 启动 FXGate，确认服务正常后再配置域名。"
    echo "  请先把域名解析到本机，放行 TCP 80、443。"
    echo "  公开后看板和 CSV 无需登录即可访问。仅供自己使用可按回车跳过。"
    read -rp "输入域名（如 fx.example.com）> " domain || return 0
    [[ -n "$domain" ]] || return 0
    domain=${domain,,}
    [[ ${#domain} -le 253 && "$domain" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]] || fail "只需域名，不带协议、端口或路径。"
    getent ahosts "$domain" >/dev/null || fail "请检查 DNS 后通过 fx → 5 重试。"
    if [[ "$plan" == shared ]]; then
      cp -p "$sys_caddyfile" "$work/sys-saved"
      strip_sys_block "$sys_caddyfile" > "$work/sys-base" || fail "系统 Caddy 受控区块异常，请手动检查 $sys_caddyfile。"
      if awk '{sub(/(^|[[:space:]])#.*/, ""); print}' "$work/sys-base" | grep -Eiq "(^|[[:space:],])(https?://)?${domain//./\\.}(:[0-9]+)?([[:space:],{]|$)"; then
        fail "系统 Caddy 中已存在 $domain 站点，未覆盖。"
      fi
      cat "$work/sys-base" > "$work/sys-Caddyfile"
      printf '\n%s\n%s {\n    encode zstd gzip\n    reverse_proxy %s\n}\n%s\n' "$begin" "$domain" "$upstream" "$end" >> "$work/sys-Caddyfile"
      validate_sys_caddy "$work/sys-Caddyfile" "$work/sys-saved" || fail "系统 Caddy 校验失败，已保留原配置。"
      [[ "$(proxy_plan)" == shared ]] || fail "服务状态发生变化，请重新进入菜单。"
      put_ref "$work/sys-Caddyfile" "$sys_caddyfile" "$work/sys-saved"
      sys_proxy_rollback=1
      systemctl reload caddy || fail "重载系统 Caddy 失败。"
      echo "正在等待证书并验证 HTTPS 入口，最长约 2 分钟 …"
      web_ready "$domain" || fail "HTTPS 验证失败，请检查域名解析与 systemctl status caddy。"
      sys_proxy_rollback=0
      echo "已通过系统 Caddy 验证 https://$domain/"
      return 0
    fi
    printf '{\n    admin off\n}\n%s\n%s {\n    encode zstd gzip\n    reverse_proxy %s\n}\n' "$begin" "$domain" "$upstream" > "$work/Caddyfile"
    binary="$proxy_bin"
    if [[ "$plan" == new ]]; then
      prepare_proxy
      binary="$work/pkg/usr/bin/caddy"
    fi
    XDG_DATA_HOME="$work" XDG_CONFIG_HOME="$work" "$binary" validate --adapter caddyfile --config "$work/Caddyfile"
    [[ "$(proxy_plan)" == "$plan" ]] || fail "服务状态发生变化，请重新进入菜单。"
    if [[ "$plan" == new ]]; then
      mkdir -m 755 "$proxy_dir"
      put "$binary" "$proxy_bin" 755
      put "$work/proxy.service" "$proxy_unit" 644
    else
      cp "$caddyfile" "$work/original"
      cp "$receipt" "$work/receipt"
      if systemctl is-active --quiet "$proxy"; then proxy_running=1; fi
    fi
    put "$work/Caddyfile" "$caddyfile" 644
    proxy_rollback=1
    proxy_fingerprint > "$work/fingerprint"
    put "$work/fingerprint" "$receipt" 600
    if [[ "$plan" == new ]]; then
      systemctl daemon-reload
      systemctl enable "$proxy"
    fi
    systemctl restart "$proxy"
    echo "正在等待证书并验证 HTTPS 入口，最长约 2 分钟 …"
    web_ready "$domain" || fail "HTTPS 验证失败，请查看 journalctl -u fxgate-proxy。"
    proxy_rollback=0
    echo "已验证 https://$domain/"
  }
  has_key() {
    [[ -f "$envfile" ]] && grep -Eq '^[[:space:]]*TWELVE_DATA_KEY=.[^[:space:]]*' "$envfile"
  }
  saved_key_hint() {
    local val
    val=$(awk -F= '/^[[:space:]]*TWELVE_DATA_KEY=/{sub(/^[[:space:]]*TWELVE_DATA_KEY=/,""); print; exit}' "$envfile" 2>/dev/null) || val=''
    if (( ${#val} > 8 )); then
      echo "${val:0:4}...${val: -4}（共 ${#val} 个字符）"
    else
      echo "已保存（共 ${#val} 个字符）"
    fi
  }
  configure_api() {
    local choice key='' new="$work/environment"
    title 报价来源
    echo "  Twelve Data（可选）"
    echo "  只想换算或查银行牌价，直接回车即可。Wise 等 11 个来源无需密钥。"
    echo "  配置后可以对照 Wise 和 Twelve Data 同一时段的报价。"
    if [[ "${1:-}" == first ]]; then
      choice=1
    else
      if has_key; then
        echo "  当前已保存密钥：$(saved_key_hint)"
        echo "  最近的采集结果请看网页底部「数据质量 → 来源状态」。"
      else
        echo "  尚未设置密钥。选 1 查看申请步骤。"
      fi
      printf '\n  '; item 1 '填写或更换密钥'; printf '\n  '; item 2 '清除密钥' "$danger"
      printf '\n  '; item 0 '返回' "$quiet"; printf '\n\n'
      read -rp "  ${accent}选择${plain}  > " choice || return 0
    fi
    case "$choice" in
      1)
         echo "  1. 在浏览器打开 https://twelvedata.com/register 注册，已有账号可以跳过。"
         echo "  2. 登录后打开 https://twelvedata.com/account/api-keys 复制 API Key。"
         echo "  3. 回到这里直接粘贴密钥并按回车（输入会明文显示，方便核对，请勿截图分享）。"
         echo "  每次检查会请求 8 个币对，按本程序估算每天最多 768 个额度。"
         while :; do
           read -rp "API Key（回车跳过，之后可用 fx → 6 补填）> " key || return 0
           [[ -n "$key" ]] || { echo "已跳过，保留现有设置。"; return 0; }
           echo "  已接收 ${#key} 个字符。"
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
      echo "如果一直失败，选 8 查看日志，检查密钥、账户额度和网络。"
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
      echo "FXGate 已彻底卸载。未操作其他代理或系统日志。"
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
    proxy_rollback=0 sys_proxy_rollback=0 proxy_running=0 sys_checkfile=''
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
          start|restart) systemctl "$cmd" "$service"; health || fail "服务没有响应，请选 8 查看日志。"
                         echo "服务运行正常。"; show_address;;
        esac;;
      *) fail "用法：fx [install|upgrade|start|stop|restart|status|logs|caddy|api|uninstall|purge]";;
    esac
  )
  # Keep shortcuts stable. Only show actions that make sense before installation.
  local width=60 brand='' strong='' accent='' quiet='' danger='' plain='' rule=''
  ui_init() {
    local cols=80 dims=''
    if [[ -t 0 ]]; then dims=$(stty size 2>/dev/null || :); fi
    if [[ "$dims" =~ ^[0-9]+[[:space:]]+([1-9][0-9]{0,3})$ ]]; then
      cols=${BASH_REMATCH[1]}
    elif [[ ${COLUMNS:-} =~ ^[1-9][0-9]{0,3}$ ]]; then cols=$COLUMNS; fi
    width=$((cols>64 ? 60 : cols>23 ? cols-4 : 20))
    local line='────────────────────────────────────────────────────────────'
    if [[ ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} != *[uU][tT][fF]* ]]; then
      line='------------------------------------------------------------'
    fi
    rule=${line:0:width}
    if [[ -t 1 && -n ${TERM:-} && $TERM != dumb && -z ${NO_COLOR:-} ]]; then
      brand=$'\033[1;30;43m'; strong=$'\033[1m'; quiet=$'\033[2m'
      accent=$'\033[1;33m'; danger=$'\033[31m'; plain=$'\033[0m'
      if [[ $TERM == *256color* ]]; then
        brand=$'\033[1;38;5;232;48;5;221m'
        accent=$'\033[1;38;5;221m'
      fi
    fi
  }
  divider() { printf '  %s%s%s\n' "$quiet" "$rule" "$plain"; }
  title() {
    local name=$1 ver=${2:-} gap
    printf '\n  %s FXGate %s  %s%s%s' "$brand" "$plain" "$strong" "$name" "$plain"
    if [[ -n "$ver" ]]; then
      gap=$((width-18-${#ver}))
      if ((gap<2)); then gap=2; fi
      printf '%*s%s%s%s' "$gap" '' "$quiet" "$ver" "$plain"
    fi
    printf '\n'
    divider
  }
  item() {
    local tone=${3:-$accent}
    printf '%s%2s%s  %s' "$tone" "$1" "$plain" "$2"
  }
  # Fixed cell widths also work when Bash counts UTF-8 bytes rather than glyphs.
  pair() {
    local tone=${7:-$accent}
    printf '  %s%s%s    ' "$quiet" "$1" "$plain"
    item "$2" "$3" "$tone"
    if (( width>=48 )); then printf '%*s' "$(( (width-8)/2-4-$4 ))" ''
    else printf '\n          '; fi
    item "$5" "$6" "$tone"
    printf '\n'
  }
  hint() { printf '  %s%s%s\n' "$quiet" "$1" "$plain"; }
  proxy_hint() {
    case "$1" in
      owned) echo "  HTTPS   FXGate 专用代理";;
      shared) echo "  HTTPS   可复用系统 Caddy";;
      busy) echo "  HTTPS   端口占用或无法确认"
            hint "请用已有代理转发，保留原站点。";;
      manual) echo "  HTTPS   手动配置反向代理";;
      new) echo "  HTTPS   可选装 Caddy";;
    esac
  }
  draw_panel() {
    local plan host='' addr
    ui_init
    if [[ "$status" == 未安装 ]]; then
      title 首次安装 "$VERSION"
      printf '  %sLinux%s   %s\n' "$strong" "$plain" "$arch"
      plan=$(proxy_plan)
      proxy_hint "$plan"
      printf '\n'
      if (( retained )); then
        hint "检测到原数据，安装后可继续使用。"
      else
        hint "域名和 API 密钥都可以稍后配置。"
      fi
      printf '\n  '; item 1 '安装并启动'
      if (( retained )); then printf '\n  '; item 2 '清除保留的数据' "$danger"; fi
      printf '      '; item 0 '退出' "$quiet"; printf '\n'
    else
      local ext=''
      title 汇率看板 "$before"
      if [[ -f "$caddyfile" ]]; then
        host=$(awk -v b="$begin" '$0==b && (getline)>0 && $1~/^[a-zA-Z0-9.-]+$/{print $1;exit}' "$caddyfile")
      elif [[ -f "$sys_caddyfile" ]] && grep -Fxq "$begin" "$sys_caddyfile"; then
        host=$(awk -v b="$begin" '$0==b && (getline)>0 && $1~/^[a-zA-Z0-9.-]+$/{print $1;exit}' "$sys_caddyfile")
      else
        ext=$(external_https_host) || ext=''
        if [[ -n "$ext" ]]; then host=$ext; fi
      fi
      if [[ -n "$host" ]]; then addr="https://$host/"
      else addr="http://$(address)/"; fi
      if (( ${#addr}+10 > width )); then
        printf '  %s%s%s\n  %s\n' "$strong" "$status" "$plain" "$addr"
      else
        printf '  %s%s%s    %s\n' "$strong" "$status" "$plain" "$addr"
      fi
      if [[ -n "$ext" ]]; then
        hint "HTTPS   外部反代（只读，未托管）"
      elif [[ -z "$host" ]]; then
        plan=$(proxy_plan)
        case "$plan" in
          shared) hint "HTTPS   未绑定 · 可复用系统 Caddy（选 5）";;
          new) hint "HTTPS   未绑定 · 可自动装 Caddy（选 5）";;
          *) hint "HTTPS   未绑定（选 5 查看说明）";;
        esac
      fi
      if has_key; then hint "API     已配置 Twelve Data"
      else hint "API     未配置（可选，选 6）"; fi
      echo
      pair '服务' 1 '启动服务' 8 2 '停止服务'
      pair '    ' 3 '重启服务' 8 4 '状态与地址'
      echo
      pair '设置' 5 '域名与 HTTPS' 12 6 'API 密钥'
      pair '维护' 7 '升级到最新版' 12 8 '查看日志'
      echo
      divider
      pair '卸载' 9 '保留数据' 8 10 '删除全部数据' "$danger"
      printf '\n  '; item 0 '退出面板' "$quiet"; printf '\n'
    fi
    printf '\n'
  }
  local opt cmd before after status retained rc
  local -a commands=(exit start stop restart status caddy api upgrade logs uninstall purge)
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
  ui_init
  if [[ "${1:-menu}" != menu ]]; then run_action "$@"; return $?; fi
  while :; do
    before=$(current_version)
    status=未安装
    retained=0
    if installed; then
      if active; then status=运行中; else status=已停止; fi
    elif [[ -e "$envfile" || -d "$state" || -d "$private" ]]; then
      retained=1
    fi
    draw_panel
    read -rp "  ${accent}选择${plain}  > " opt || return 0
    [[ "$opt" =~ ^([0-9]|10)$ ]] || { echo "请输入菜单中的编号。"; continue; }
    [[ "$opt" != 0 ]] || return 0
    if [[ "$status" == 未安装 ]]; then
      if [[ "$opt" == 1 ]]; then cmd=install
      elif [[ "$opt" == 2 && "$retained" == 1 ]]; then cmd=purge
      else echo "请先选 1 安装 FXGate。"; continue; fi
    else
      cmd=${commands[opt]}
    fi
    run_action "$cmd"
    rc=$?
    if (( rc != 0 )); then echo "操作未完成，请检查上方提示。"; fi
    if (( rc == 0 )) && [[ "$cmd" == purge || "$cmd" == uninstall ]] && ! installed; then return 0; fi
    if [[ -t 0 ]]; then
      read -rp "  按回车返回菜单 … " _ || return 0
    fi
    if (( rc == 0 )) && [[ "$cmd" == upgrade || "$cmd" == install ]] && installed; then
      after=$(current_version)
      if [[ "$after" != "$before" && "$after" != "$VERSION" ]]; then exec bash "$ctl" menu; fi
    fi
  done
}
fxgate_panel "$@"
