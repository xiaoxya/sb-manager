#!/usr/bin/env bash
# 通用 sing-box 管理工具，面向 Debian/Ubuntu systemd, sing-box 1.14.x
set -uo pipefail
umask 077
VERSION=2.4.15
C=/etc/sing-box/config.json
D=/var/lib/sing-box
B=/root/sb-backups
META=/etc/sing-box/sb-host
BASE=https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite

# Color is presentation only; prompts must not contaminate captured values.
ui_color(){ [[ -t ${1:-1} && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; }
paint_stderr(){ local c=$1; shift; if ui_color 2; then printf '\033[%sm%s\033[0m' "$c" "$*" >&2; else printf '%s' "$*" >&2; fi; }
ui_stage(){ printf '\n' >&2; paint_stderr '1;36' "◆ $*"; printf '\n' >&2; }
paint(){ local c=$1; shift; if ui_color; then printf '\033[%sm%s\033[0m' "$c" "$*"; else printf '%s' "$*"; fi; }
ui_width(){
 local w
 w=$(tput cols 2>/dev/null || echo 80)
 [[ $w =~ ^[0-9]{1,5}$ ]] && ((w>0)) || w=80
 ((w<=100)) || w=100
 printf '%s\n' "$w"
}
ui_separator(){
 local line w
 w=$(ui_width)
 printf -v line '%*s' "$w" ''
 paint '36' "${line// /-}"
 printf '\n'
}
# Clear only interactive menu screens, never diagnostic output or redirected logs.
ui_clear(){
 if [[ -t 1 && -t 0 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
  # Clear visible screen and move cursor home, retaining terminal scrollback.
  printf '\033[H\033[2J'
 fi
}
ui_menu_title(){
 ui_clear
 ui_title "$@"
}
ui_pause(){
 read -rp "$(ui_prompt '回车继续...')" _
}
ui_title(){
 local w indent=6 title="$*" length
 w=$(ui_width)
 [[ $title != sing-box\ Manager* ]] || indent=8
 if command -v python3 >/dev/null; then
  length=$(python3 -c 'import sys,unicodedata as u;print(sum(0 if u.combining(c) else 2 if u.east_asian_width(c) in "WF" else 1 for c in sys.argv[1]))' "==== $title ====")
 else length=${#title}; length=$((length*2+10)); fi
 [[ $length =~ ^[0-9]+$ ]] || length=$w
 ((indent+length<=w)) || indent=$((w-length))
 ((indent>=0)) || indent=0
 printf '\n%*s' "$indent" ''
 paint '1;36' "==== $title ===="
 printf '\n'
 ui_separator
}
ui_prompt(){ if ui_color 2; then printf '\033[1;36m%s\033[0m' "$1"; else printf '%s' "$1"; fi; }
msg(){ local c=36; case $1 in OK|PASS) c=32;; ERROR|FAIL) c=31;; WARN|WARNING) c=33;; esac; printf '\n'; paint "$c" "[$1]"; printf ' %s\n' "$2"; }
err(){ printf '\n' >&2; paint_stderr '31' '[ERROR]'; printf ' %s\n' "$*" >&2; return 1; }
ask(){
 local a
 if [[ -t 0 ]]; then
  paint_stderr '1;36' "$1"
  printf ' [' >&2; paint_stderr '34' "$2"; printf ']: ' >&2
 fi
 IFS= read -r a || return 1
 printf '%s' "${a:-$2}"
}
ask_ws_path(){
 local p
 while true; do
  p=$(ask 'WebSocket Path' "${1:-/ws}") || return 1
  if [[ $p != *[[:space:][:cntrl:]]* && $p != *'?'* && $p != *'#'* && $p != *://* ]]; then
   if [[ $p != /* ]]; then
    p="/$p"
    paint_stderr '33' "[INFO] 自动补全路径：$p"; printf '\n' >&2
   fi
   printf '%s' "$p"; return 0
  fi
  err 'WS Path 无效：请输入路径，例如 /ws，不含空白、查询参数或完整 URL' || :
 done
}
# Numbered choices: display on stderr so command substitutions return only the value.
# Input rows are TSV: value first, followed by optional display metadata.
choose_existing(){
 local prompt=$1 default=$2 rows=$3 line val input i=0 idx default_index='' layout=${4:-} tag type p
 local -a vals=()
 [[ -n $rows ]] || { err '没有可选项目'; return 1; }
 while IFS= read -r line; do
  [[ -n $line ]] || continue
  val=${line%%$'\t'*}
  [[ -n $val ]] || continue
  vals+=("$val")
  ((i+=1))
  local number
  printf -v number '%02d' "$i"
  paint_stderr '1;32' "$number"; printf '  ' >&2
  if [[ $layout == inbound ]]; then
   IFS=$'\t' read -r tag type p <<< "$line"
   if (( $(ui_width) >= 48 )) && [[ ${#tag} -le 24 && ${#type} -le 14 ]]; then
    printf '%-24s %-14s %s\n' "$tag" "$type" "$p" >&2
   else
    printf '%s\n    %s / %s\n' "$tag" "$type" "$p" >&2
   fi
  else
   printf '%s\n' "$line" >&2
  fi
  [[ $val != "$default" ]] || default_index=$i
 done <<< "$rows"
 ((i>0)) || { err '没有可选项目'; return 1; }
 paint_stderr '1;31' '00'; printf '  返回 / 取消\n' >&2
 while true; do
  input=$(ask "$prompt（编号或名称）" "$default_index") || return 1
  [[ $input != 0 && $input != 00 ]] || return 1
  if [[ $input =~ ^[0-9]{1,7}$ ]]; then
   idx=$((10#$input))
   if ((idx>=1 && idx<=i)); then printf '%s' "${vals[idx-1]}"; return 0; fi
  else
   for val in "${vals[@]}"; do
    if [[ $input == "$val" ]]; then printf '%s' "$val"; return 0; fi
   done
  fi
  err '无效选择，请输入列表编号或完整名称' || :
 done
}
select_inbound(){
 local rows
 rows=$(jq -r '.inbounds[]?|[.tag,.type,(.listen_port//"-")]|@tsv' "$C") || return 1
 choose_existing "${1:-入站}" "${2:-}" "$rows" inbound
}
select_ruleset(){
 local rows
 rows=$(jq -r '.route.rule_set[]?|[.tag,.type]|@tsv' "$C") || return 1
 choose_existing '规则集' '' "$rows"
}
select_backup(){
 local kind=$1 d rows=''
 for d in "$B"/*; do
  [[ -d $d ]] || continue
  case $kind in config) [[ -f $d/sing-box/config.json ]] || continue;; cert) [[ -s $d/sing-box/cert/fullchain.pem && -s $d/sing-box/cert/server.key ]] || continue;; esac
  rows+="$d"$'\n'
 done
 choose_existing '备份目录' '' "$rows"
}
secret(){ local a; read -rsp "$(ui_prompt "$1: ")" a || { echo >&2; return 1; }; echo >&2; printf '%s' "$a"; }
confirm(){ local a; read -rp "$(ui_prompt "$1 [y/N]: ")" a || return 1; [[ $a == y || $a == Y ]]; }
need(){ local x; for x in "$@"; do command -v "$x" >/dev/null || { err "缺少 $x，请先安装依赖"; return 1; }; done; }
port(){ [[ $1 =~ ^[0-9]{1,5}$ ]] && ((10#$1>=1 && 10#$1<=65535)); }
virt(){ systemd-detect-virt 2>/dev/null || :; }
# Architecture and host capability detection; no configuration changes.
env_arch(){ case $(uname -m) in x86_64) echo amd64;; aarch64|arm64) echo arm64;; *) uname -m;; esac; }
env_os(){ ( . /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-未知 Linux}" ); }
env_preflight(){
 local a os da
 a=$(env_arch); os=$( . /etc/os-release 2>/dev/null; echo "${ID:-unknown}" )
 [[ $a == amd64 || $a == arm64 ]] || { err "未验证的 CPU 架构: $a"; return 1; }
 [[ $os == debian || $os == ubuntu ]] || { err "仅支持 Debian/Ubuntu: $os"; return 1; }
 need apt-get dpkg systemctl || return 1
 da=$(dpkg --print-architecture) || return 1
 [[ $da == "$a" ]] || { err "内核与软件包架构不一致: $a / $da"; return 1; }
 [[ -d /run/systemd/system ]] && systemctl show --property=Version --value >/dev/null 2>&1 || { err 'systemd 不可用'; return 1; }
}
env_report(){
 local x a
 a=$(env_arch)
 ui_title '系统环境检测'
 printf '操作系统：%s\nCPU 架构：%s (%s)\n内核：%s\n虚拟化：%s\n' "$(env_os)" "$a" "$(uname -m)" "$(uname -r)" "$(virt)"
 printf '软件包架构：%s\n' "$(dpkg --print-architecture 2>/dev/null || echo unknown)"
 if [[ -d /run/systemd/system ]] && systemctl show --property=Version --value >/dev/null 2>&1; then echo 'systemd：可用'; else echo 'systemd：不可用'; fi
 free -h 2>/dev/null || :; df -h / /var/lib 2>/dev/null || :
 for x in curl jq openssl python3 ip ss systemctl sing-box cloudflared; do
  if command -v "$x" >/dev/null; then printf '%s: OK\n' "$x"; else printf '%s: 未安装\n' "$x"; fi
 done
 if command -v sing-box >/dev/null; then sing-box version; fi
 bbr_status || :
 printf 'Argo 服务：%s\n' "$(systemctl is-active sb-argo.service 2>/dev/null || :)"
}
ARGO_UNIT=/etc/systemd/system/sb-argo.service
ARGO_DIR=/etc/sb-argo
ARGO_DROP=/etc/systemd/system/sb-argo.service.d
ARGO_NET=$ARGO_DROP/network.conf
# A registration log is historical evidence, not a live connection count.
argo_metrics(){
 local pid log addr candidate
 pid=$(systemctl show sb-argo.service -p MainPID --value 2>/dev/null) || return 1
 [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
 # Discover actual TCP listeners owned by this connector, even after journal rotation.
 # Convert wildcard addresses to loopback; never query a public metrics endpoint.
 while IFS= read -r candidate; do
  [[ -n $candidate ]] || continue
  if curl --noproxy '*' -fsS --connect-timeout 1 --max-time 1 "http://$candidate/metrics" 2>/dev/null | grep -E '^cloudflared_tunnel_ha_connections([ {]|$)' >/dev/null; then
   printf '%s\n' "$candidate"; return 0
  fi
 done < <(ss -H -lntp 2>/dev/null | python3 -c 'import sys,re
pid=sys.argv[1]
for line in sys.stdin:
 if not re.search(r"\bpid="+pid+r"[,)]",line): continue
 a=line.split()[3]; host,sep,port=a.rpartition(":")
 if not sep or not port.isdigit(): continue
 if host in ("127.0.0.1","0.0.0.0","*"): print("127.0.0.1:"+port)
 if host in ("[::1]","[::]","::","*"): print("[::1]:"+port)' "$pid")
 # Fallback to current process journal if socket ownership is unavailable.
 log=$(journalctl -u sb-argo.service "_PID=$pid" -b --no-pager -o cat 2>/dev/null) || return 1
 addr=$(sed -nE 's/.*Starting metrics server on (127\.0\.0\.1|0\.0\.0\.0|\[::1\]|\[::\]):([0-9]+)\/metrics.*/\1:\2/p' <<< "$log" | tail -1)
 [[ -n $addr ]] || return 1
 case $addr in 0.0.0.0:*) addr="127.0.0.1:${addr##*:}";; '[::]:'*) addr="[::1]:${addr##*:}";; esac
 printf '%s\n' "$addr"
}

argo_ready(){
 local addr
 systemctl is-active --quiet sb-argo.service || return 1
 addr=$(argo_metrics) || return 1
 curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 "http://$addr/ready" >/dev/null 2>&1
}
argo_health(){
 local pid log n addr live execargs ipver proto
 if ! systemctl is-active --quiet sb-argo.service; then echo '连接器：未运行'; return 1; fi
 pid=$(systemctl show sb-argo.service -p MainPID --value 2>/dev/null) || return 1
 log=$(journalctl -u sb-argo.service "_PID=$pid" -b --no-pager -o cat 2>/dev/null) || log=''
 n=$(sed -nE '/Registered tunnel connection/s/.*connIndex=([0-9]+).*/\1/p' <<< "$log" | sort -u | wc -l)
 execargs=$(systemctl show sb-argo.service -p ExecStart --value 2>/dev/null)
 ipver=$(sed -nE 's/.*--edge-ip-version[ =]+(auto|4|6)([ ;]|$).*/\1/p' <<< "$execargs"); ipver=${ipver:-默认}
 proto=$(sed -nE 's/.*--protocol[ =]+(auto|quic|http2)([ ;]|$).*/\1/p' <<< "$execargs"); proto=${proto:-auto}
 printf '连接器：运行中 | IP 版本：%s | 配置协议：%s\n' "$ipver" "$proto"
 printf '本次进程曾注册连接：%s / 4（非实时数量）\n' "$n"
 if addr=$(argo_metrics); then
  live=$(curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 "http://$addr/metrics" 2>/dev/null | awk '$1=="cloudflared_tunnel_ha_connections"{print $2;exit}') || live=''
  [[ -z $live ]] || printf '当前活动连接指标：%s\n' "$live"
 fi
 if [[ -s $C ]]; then jq -r '.inbounds[]|select(.tag=="argo-vless-in")|"本地入站：\(.listen):\(.listen_port)"' "$C" 2>/dev/null; fi
 if argo_ready; then msg OK '隧道实时 readiness 检查通过'; return 0; fi
 echo '隧道实时健康尚未确认（可能仍在注册，或 metrics 不可用）'
 return 1
}
argo_wait(){
 local i
 for ((i=0;i<30;i++)); do
  systemctl is-active --quiet sb-argo.service || return 1
  argo_ready && return 0
  sleep 1
 done
 return 1
}
argo_status(){ systemctl status sb-argo.service --no-pager -l; argo_health; }
argo_network_set() (
 local field=${1:-both} bin current ipver proto w other
 [[ -s $ARGO_UNIT && -s $ARGO_DIR/token ]] || { err '请先配置 Argo'; exit 1; }
 bin=$(command -v cloudflared) || exit 1
 [[ $bin =~ ^/[A-Za-z0-9_./-]+$ ]] || exit 1
 current=$(systemctl show sb-argo.service -p ExecStart --value) || exit 1
 ipver=$(sed -nE 's/.*--edge-ip-version[ =]+(auto|4|6)([ ;]|$).*/\1/p' <<< "$current"); ipver=${ipver:-4}
 proto=$(sed -nE 's/.*--protocol[ =]+(auto|quic|http2)([ ;]|$).*/\1/p' <<< "$current"); proto=${proto:-auto}
 for other in "$ARGO_DROP"/*.conf; do
  [[ -f $other && $other != "$ARGO_NET" ]] || continue
  if grep -Eq '^[[:space:]]*ExecStart[[:space:]]*=' "$other"; then err "存在其他 ExecStart 覆盖：$other，请手动处理"; exit 1; fi
 done
 if [[ -f $ARGO_NET ]]; then
  if grep -Evq '^[[:space:]]*(#.*|;.*|\[Service\]|ExecStart=|ExecStart=/[^[:space:]]+/cloudflared tunnel --no-autoupdate( --edge-ip-version (auto|4|6)| --protocol (auto|quic|http2)| --metrics 127\.0\.0\.1:[0-9]+)* run --token-file /etc/sb-argo/token|)$' "$ARGO_NET"; then err 'network.conf 含自定义内容，拒绝覆盖'; exit 1; fi
 fi
 case $field in
 ip) ipver=$(ask '边缘 IP 版本 auto/4/6' "$ipver") || exit 1;;
 protocol) proto=$(ask '传输协议 auto/quic/http2' "$proto") || exit 1;;
 repair) ipver=4; proto=auto;;
 *) exit 1;;
 esac
 [[ $ipver == auto || $ipver == 4 || $ipver == 6 ]] && [[ $proto == auto || $proto == quic || $proto == http2 ]] || { err '参数无效'; exit 1; }
 confirm "设置 IP 版本 $ipver / $proto，重启 Argo 并验证实时健康，失败恢复旧配置?" || exit 0
 w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT
 local active=0 had=0
 systemctl is-active --quiet sb-argo.service && active=1
 if [[ -f $ARGO_NET ]]; then cp -a "$ARGO_NET" "$w/old" || exit 1; had=1; fi
 mkdir -p "$ARGO_DROP" || exit 1
 cat > "$w/new" <<UNIT
[Service]
ExecStart=
ExecStart=$bin tunnel --no-autoupdate --edge-ip-version $ipver --protocol $proto run --token-file $ARGO_DIR/token
UNIT
 install -m 644 "$w/new" "$ARGO_NET" || exit 1
 if systemctl daemon-reload && systemctl restart sb-argo.service && argo_wait; then msg OK '网络参数已应用，隧道实时健康检查通过'; argo_health; exit 0; fi
 echo '新配置未通过实时健康检查，恢复原配置。'
 if ((had)); then cp -a "$w/old" "$ARGO_NET" || exit 1; else rm -f "$ARGO_NET" || exit 1; fi
 systemctl daemon-reload || exit 1
 if ((active)); then systemctl restart sb-argo.service || exit 1; else systemctl stop sb-argo.service || exit 1; fi
 err '新配置未确认成功，已尝试恢复旧设置'
)
argo_network_test(){
 local region addr
 need getent nc || return 1
 for region in region1 region2; do
  printf '\n=== %s IPv4 TCP 7844 ===\n' "$region"
  while IFS= read -r addr; do
   [[ -n $addr ]] || continue
   nc -4 -z -w 3 "$addr" 7844 && printf '%s: OK\n' "$addr" || printf '%s: FAIL\n' "$addr"
  done < <(getent ahostsv4 "$region.v2.argotunnel.com" | awk '{print $1}' | sort -u)
 done
 echo 'UDP/QUIC 是否成功以 cloudflared 当前进程预检查和注册日志为准：'
 local pid; pid=$(systemctl show sb-argo.service -p MainPID --value 2>/dev/null) || return 1
 journalctl -u sb-argo.service "_PID=$pid" -b --no-pager -o cat | grep -Ei 'UDP Connectivity|TCP Connectivity|precheck complete|Registered tunnel connection' | tail -30 || :
}
argo_public_test() (
 local w host
 [[ -s $ARGO_DIR/meta.json && -s $C ]] || { err '未配置 Argo'; exit 1; }
 w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT
 host=$(jq -er '.hostname' "$ARGO_DIR/meta.json") || exit 1
 jq -e --arg h "$host" '.inbounds[]|select(.tag=="argo-vless-in" and .transport.type=="ws")|{type:"vless",tag:"argo-public-test",server:$h,server_port:443,uuid:.users[0].uuid,tls:{enabled:true,server_name:$h},transport:{type:"ws",path:.transport.path,headers:{Host:$h}}}' "$C" > "$w/o" || exit 1
 echo '通过公网域名建立真实 VLESS WS TLS 连接并查询出口 IP；不修改正式配置。'
 probe "$w/o"
)
argo_start_checked(){
 local action=$1
 systemctl "$action" sb-argo.service || return 1
 if argo_wait; then argo_health; else err '连接器已启动，但隧道实时健康未确认'; return 1; fi
}
argo_install_core(){
 env_preflight || return 1
 command -v cloudflared >/dev/null && { cloudflared --version; return; }
 confirm '添加 Cloudflare 官方 APT 仓库并安装 cloudflared?' || return 1
 apt-get update && apt-get install -y ca-certificates curl || return 1
 local k; k=$(mktemp) || return 1
 if ! curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o "$k"; then rm -f "$k"; return 1; fi
 install -m 644 "$k" /usr/share/keyrings/sb-cloudflare.gpg && rm -f "$k" || return 1
 local list=/etc/apt/sources.list.d/sb-cloudflared.list
 if [[ -e $list ]]; then
  grep -Fxq 'deb [signed-by=/usr/share/keyrings/sb-cloudflare.gpg] https://pkg.cloudflare.com/cloudflared any main' "$list" || { err 'APT 配置已存在且不同'; return 1; }
 else
  printf '%s\n' 'deb [signed-by=/usr/share/keyrings/sb-cloudflare.gpg] https://pkg.cloudflare.com/cloudflared any main' > "$list" || return 1
 fi
 apt-get update && apt-get install -y cloudflared && { install -d -m 700 /var/lib/sb-manager && touch /var/lib/sb-manager/cloudflared-installed; }
}
argo_setup() (
 local w p host path uuid token bin
 [[ -s $C ]] || { err '请先安装 sing-box 服务'; exit 1; }
 [[ ! -e $ARGO_UNIT && ! -e $ARGO_DIR ]] || { err '已存在 Argo 管理配置，拒绝覆盖'; exit 1; }
 jq -e 'any(.inbounds[];.tag=="argo-vless-in")' "$C" >/dev/null && { err 'argo-vless-in 已存在'; exit 1; }
 argo_install_core || exit 1
 bin=$(command -v cloudflared) || exit 1
 [[ $bin =~ ^/[A-Za-z0-9_./-]+$ ]] || exit 1
 cloudflared tunnel run --help 2>&1 | grep -q -- '--token-file' || { err 'cloudflared 不支持 token-file，请升级'; exit 1; }
 p=$(ask '本地 WS TCP 端口' 18080) || exit 1; port "$p" || exit 1; p=$((10#$p))
 jq -e --argjson p "$p" 'any(.inbounds[];.listen_port==$p and .type!="hysteria2")' "$C" >/dev/null && { err '端口冲突'; exit 1; }
 [[ -z $(ss -H -lnt "sport = :$p") ]] || { err '端口已被占用'; exit 1; }
 host=$(ask 'Cloudflare 已配置的公网域名' '') || exit 1
 [[ $host =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || { err '域名无效'; exit 1; }
 path=$(ask 'WebSocket 路径' "/$(openssl rand -hex 12)") || exit 1
 [[ $path =~ ^/[A-Za-z0-9_/-]+$ ]] || { err '路径无效'; exit 1; }
 printf '请在 Cloudflare Tunnel 控制台设置公开应用：%s → HTTP http://127.0.0.1:%s\n' "$host" "$p"
 read -rs -p "$(ui_prompt '粘贴 Tunnel connector token（不回显）: ')" token || exit 1; echo
 [[ $token =~ ^[A-Za-z0-9_+/=-]+$ ]] || { err '令牌格式无效'; exit 1; }
 uuid=$(sing-box generate uuid) || exit 1
 w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT
 jq --argjson p "$p" --arg path "$path" --arg u "$uuid" '.inbounds += [{type:"vless",tag:"argo-vless-in",listen:"127.0.0.1",listen_port:$p,users:[{name:"client",uuid:$u}],transport:{type:"ws",path:$path}}]' "$C" > "$w/new" || exit 1
 confirm '添加独立 VLESS WS 入站并启动固定 Argo 隧道？sing-box 将重启' || exit 0
 mkdir -m 700 "$ARGO_DIR" || exit 1
 printf '%s' "$token" > "$ARGO_DIR/token"; unset token
 chmod 600 "$ARGO_DIR/token" || exit 1
 jq -n --arg host "$host" '{hostname:$host}' > "$ARGO_DIR/meta.json" || exit 1
 cat > "$ARGO_UNIT" <<UNIT
[Unit]
Description=sb-manager Cloudflare Tunnel
After=network-online.target sing-box.service
Wants=network-online.target
[Service]
Type=simple
ExecStart=$bin tunnel --no-autoupdate --edge-ip-version 4 --protocol auto run --token-file $ARGO_DIR/token
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
 if ! apply "$w/new"; then rm -f "$ARGO_UNIT" "$ARGO_DIR/token" "$ARGO_DIR/meta.json"; rmdir "$ARGO_DIR"; exit 1; fi
 if systemctl daemon-reload && systemctl enable --now sb-argo.service; then
  if argo_wait; then msg OK '隧道实时健康检查通过'; else echo '警告：连接器已启动，但隧道实时健康尚未确认'; fi
  argo_info
 else err '连接器启动失败；入站已添加，请检查日志或使用删除功能'; exit 1; fi
)
argo_info(){
 [[ -s $ARGO_DIR/meta.json ]] || { err '未配置 Argo'; return 1; }
 python3 - "$C" "$ARGO_DIR/meta.json" <<'PYARGO'
import json,sys
from urllib.parse import urlencode
c=json.load(open(sys.argv[1])); h=json.load(open(sys.argv[2]))["hostname"]
for i in c["inbounds"]:
 if i.get("tag")=="argo-vless-in":
  for u in i["users"]:
   q=urlencode(dict(encryption="none",security="tls",type="ws",sni=h,host=h,path=i["transport"]["path"]))
   print("vless://"+u["uuid"]+"@"+h+":443?"+q+"#argo-vless")
PYARGO
}
argo_remove(){
 [[ -f $ARGO_UNIT ]] || { err '未安装本工具管理的 Argo'; return 1; }
 if jq -e 'any(.inbounds[];.tag=="argo-vless-in")' "$C" >/dev/null; then
  [[ $(jq '.inbounds|length' "$C") -gt 1 ]] || { err '至少保留一个入站'; return 1; }
  if jq -e 'del(.inbounds[]|select(.tag=="argo-vless-in"))|any(..|strings;.=="argo-vless-in")' "$C" >/dev/null || { [[ -s $POLICY ]] && jq -e 'any(..|strings;.=="argo-vless-in")' "$POLICY" >/dev/null; }; then err 'Argo 入站仍被配置引用'; return 1; fi
  confirm '删除本地 Argo 入站及连接器服务？不删除 Cloudflare 云端隧道' || return 0
  edit '.inbounds |= map(select(.tag!="argo-vless-in"))' || return 1
 else confirm '删除本地连接器服务?' || return 0; fi
 systemctl disable --now sb-argo.service || return 1
 rm -f "$ARGO_UNIT" "$ARGO_DIR/token" "$ARGO_DIR/meta.json" "$ARGO_NET" || return 1; rmdir "$ARGO_DIR" "$ARGO_DROP" 2>/dev/null || :
 systemctl daemon-reload
}
# Read-only stability diagnostics; no automatic tuning of kernel or live services.
argo_log_stats(){
 local period log
 period=$(ask '统计最近多少分钟（1-1440）' 30) || return 1
 [[ $period =~ ^[0-9]{1,4}$ ]] && ((10#$period>=1 && 10#$period<=1440)) || { err '时间范围无效'; return 1; }
 log=$(journalctl -u sb-argo.service --since "$((10#$period)) minutes ago" --no-pager -o cat) || return 1
 printf '最近 %s 分钟 Cloudflared 日志事件（非实际断线次数）：\n' "$period"
 printf '隧道注册：%s\n' "$(grep -ic 'Registered tunnel connection' <<< "$log" || :)"
 printf '连接服务失败：%s\n' "$(grep -icE 'failed to serve tunnel connection|serve tunnel error' <<< "$log" || :)"
 printf '超时：%s\n' "$(grep -icE 'timeout|no recent network activity' <<< "$log" || :)"
 printf '重试：%s\n' "$(grep -icE 'retrying connection|retrying in' <<< "$log" || :)"
 printf '错误/警告：%s\n' "$(grep -icE ' (ERR|WRN) ' <<< "$log" || :)"
 echo '最近相关日志：'
 grep -Ei ' (ERR|WRN) |timeout|retrying|registered tunnel connection' <<< "$log" | tail -40 || :
}
argo_tcp_quality(){
 local seconds before after
 need nstat ss || return 1
 seconds=$(ask '采样间隔秒数（1-60）' 10) || return 1
 [[ $seconds =~ ^[0-9]{1,2}$ ]] && ((10#$seconds>=1 && 10#$seconds<=60)) || return 1
 sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc
 ss -s
 before=$(nstat -asz) || return 1
 sleep "$((10#$seconds))"
 after=$(nstat -asz) || return 1
 python3 -c 'import sys
def parse(s):
 return {x[0]:int(x[1]) for l in s.splitlines() if len(x:=l.split())>=2 and x[1].isdigit()}
a,b=map(parse,sys.argv[1:])
keys=["TcpOutSegs","TcpRetransSegs","TcpExtTCPTimeouts"]
for k in keys:
 print(k, b[k]-a[k] if k in a and k in b and b[k]>=a[k] else "N/A")
if all(k in a and k in b for k in keys[:2]) and b["TcpOutSegs"]>a["TcpOutSegs"] and b["TcpRetransSegs"]>=a["TcpRetransSegs"]:
 print("TCP 重传段/发送段近似比率：%.2f%%"%(100*(b["TcpRetransSegs"]-a["TcpRetransSegs"])/(b["TcpOutSegs"]-a["TcpOutSegs"])))' "$before" "$after"
 echo '以上是整个系统 TCP 统计，不是 QUIC 丢包率，也不是单个 YouTube 连接。'
}
# Only use original inbound/outbound connection targets, never DNS CNAME targets.
argo_video_extract(){
 python3 - "$1" <<'PYVIDEO'
import re,sys
lines=open(sys.argv[1],encoding="utf-8",errors="replace").read().splitlines()
target=re.compile(r'(?:inbound|outbound) connection to ([a-z0-9.-]+\.googlevideo\.com):443(?:\s|$)',re.I)
seen=set()
for line in reversed(lines):
 m=target.search(line)
 if not m: continue
 host=m.group(1).lower()
 if host not in seen:
  print(host)
  seen.add(host)
  if len(seen)==5: break
PYVIDEO
}
argo_video_errors(){
 python3 - "$1" <<'PYERROR'
import re,sys
lines=open(sys.argv[1],encoding="utf-8",errors="replace").read().splitlines()
idre=re.compile(r'\[(\d+)\s+[^]]+\]')
video=re.compile(r'(?:inbound|outbound) connection to [a-z0-9.-]+\.(?:googlevideo|youtube)\.com(?::\d+)?(?:\s|$)',re.I)
ids={m.group(1) for l in lines if video.search(l) and (m:=idre.search(l))}
groups={"视频相关错误":[],"IPv6 历史错误":[],"其他错误":[]}
for l in lines:
 if not re.search(r'\bERROR\b|broken pipe|reset by peer|i/o timeout',l,re.I): continue
 m=idre.search(l)
 key="视频相关错误" if m and m.group(1) in ids else "IPv6 历史错误" if re.search(r'\[[0-9a-f:]*:[0-9a-f:]+\]:\d+',l,re.I) else "其他错误"
 groups[key].append(l)
for k,ls in groups.items():
 print(f"{k}：{len(ls)} 条")
 for l in ls[-10:]: print("  "+l)
print("统计的是日志行，不是断线次数；仅关联采样窗口内可识别的连接 ID。")
PYERROR
}
argo_video_diagnose() (
 local w period samples host i rc result total=0 good=0 bad=0
 period=$(ask '日志范围（分钟，1-1440）' 30) || exit 1
 samples=$(ask '每个 CDN 测试次数（1-3）' 2) || exit 1
 [[ $period =~ ^[0-9]{1,4}$ && $samples =~ ^[1-3]$ ]] && ((10#$period>=1 && 10#$period<=1440)) || { err '参数无效'; exit 1; }
 w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT
 journalctl -u sing-box --since "$((10#$period)) minutes ago" --no-pager -o cat > "$w/log" || exit 1
 argo_video_extract "$w/log" > "$w/hosts" || exit 1
 echo '最近视频连接日志（最多 20 行）：'
 grep -Ei '(inbound|outbound) connection to .* (.*googlevideo|.*youtube)|connection to [A-Za-z0-9.-]+\.(googlevideo|youtube)\.com:' "$w/log" | tail -20 || :
 echo '仅测试最近实际连接的原始 CDN 域名，不测试 DNS CNAME。'
 : > "$w/results"
 while IFS= read -r host; do
  for ((i=1;i<=samples;i++)); do
   rc=0
   result=$(curl -4 --noproxy '*' -sS -o /dev/null --connect-timeout 5 --max-time 12 -w '%{http_code} %{time_namelookup} %{time_connect} %{time_appconnect} %{time_starttransfer} %{time_total}' "https://$host/" 2>"$w/curlerr") || rc=$?
   printf '%s\t%s\t%s\t%s\n' "$host" "$i" "$rc" "$result" >> "$w/results"
   if ((rc)); then printf '%s #%s curl=%s: ' "$host" "$i" "$rc"; head -1 "$w/curlerr"; fi
  done
 done < "$w/hosts"
 python3 - "$w/results" <<'PYRESULT'
import sys,statistics
ok=[]; failed=0; n=0
print("CDN / 次数 / HTTP / DNS / TCP阶段 / TLS阶段 / 首字节 / 总耗时（ms）")
for line in open(sys.argv[1]):
 h,i,r,v=line.rstrip("\n").split("\t",3)
 n+=1
 if int(r):
  failed+=1
  label={6:"DNS 失败",7:"TCP 连接失败",28:"超时",35:"TLS 握手失败",60:"TLS 证书验证失败"}.get(int(r),"传输失败")
  print(f"{h} #{i} {label} (curl {r})")
  continue
 try:
  code,d,c,t,first,end=v.split()
  d,c,t,first,end=map(float,(d,c,t,first,end))
 except ValueError:
  failed+=1; print(f"{h} #{i} 测试结果无法解析"); continue
 if code=="000":
  failed+=1; print(f"{h} #{i} 未收到 HTTP 响应"); continue
 ok.append(end*1000)
 print(f"{h} #{i} {code} {d*1000:.2f} {max(0,c-d)*1000:.2f} {max(0,t-c)*1000:.2f} {first*1000:.2f} {end*1000:.2f} HTTPS可达")
print(f"有效 HTTPS 响应：{len(ok)}/{n}；失败：{failed}")
if ok: print(f"成功样本总耗时：平均 {statistics.mean(ok):.2f} ms，最小 {min(ok):.2f} ms，最大 {max(ok):.2f} ms")
if not n: print("未发现实际 CDN 连接目标，请先播放视频。")
elif failed: print("存在直连测试失败，请结合错误类型检查。")
else: print("已测试 CDN HTTPS 可达，持续视频传输尚未验证。")
PYRESULT
 echo 'HTTP 403/404 仅表示根路径收到响应；测试使用 VPS 系统 DNS 和 IPv4 直连，不经过 Argo。'
 argo_video_errors "$w/log"
)
argo_repeat_probe(){
 local n i ok=0 fail=0
 n=$(ask '重复公网节点测试次数（1-10）' 3) || return 1
 [[ $n =~ ^[0-9]{1,2}$ ]] && ((10#$n>=1 && 10#$n<=10)) || return 1
 for ((i=1;i<=10#$n;i++)); do
  printf '\n=== 公网端到端测试 %s/%s ===\n' "$i" "$n"
  if argo_public_test; then ((ok+=1)); else ((fail+=1)); fi
  if ((i<10#$n)); then sleep 2; fi
 done
 printf '成功：%s 失败：%s\n' "$ok" "$fail"
 echo '重复短请求不等于持续视频长连接测试。'
 ((fail==0))
}
argo_stability_monitor(){
 echo '同时显示 Argo 与 sing-box 实时日志；Ctrl+C 退出。'
 journalctl -u sb-argo.service -u sing-box.service -n 20 -f -o short-iso | grep --line-buffered -Ei 'googlevideo|youtube|ERR|WRN|timeout|reset|broken pipe|EOF|closed|registered|retry'
}
argo_stability_menu(){
 local n
 while true; do
 ui_menu_title 'Argo 稳定性诊断'
 columns '01 查看隧道日志统计|02 YouTube CDN 诊断|03 TCP 网络质量' '04 重复公网节点测试|05 双服务实时日志|06 切换 QUIC/HTTP2'
 columns '00 返回' ''
 read -rp "$(ui_prompt '请选择操作：')" n || return
 case $n in
  1|01) argo_log_stats;; 2|02) argo_video_diagnose;; 3|03) argo_tcp_quality;; 4|04) argo_repeat_probe;; 5|05) argo_stability_monitor;; 6|06) argo_network_set protocol;; 0|00) return;; *) err '无效选项';;
 esac
 ui_pause || return
 done
}
argo_menu(){
 local n
 while true; do ui_menu_title 'Argo 固定隧道管理'
 argo_health || :
 columns '01 安装连接器|02 配置固定隧道及 WS 入站|03 查看隧道状态|04 查看分享链接|05 启动连接器|06 停止连接器|07 实时日志' '08 删除本地隧道|09 重启连接器|10 设置传输协议|11 设置 IP 版本|12 网络环境检测|13 公网节点测试|14 IPv4 自动修复'
 columns '15 稳定性诊断' '00 返回'
 read -rp "$(ui_prompt '请选择操作：')" n || return
 case $n in
  1|01) argo_install_core;; 2|02) argo_setup;; 3|03) argo_status;; 4|04) argo_info;;
  5|05) argo_start_checked start;; 6|06) systemctl stop sb-argo.service;; 7|07) journalctl -u sb-argo.service -n 30 -f;; 8|08) argo_remove;;
  9|09) argo_start_checked restart;; 10) argo_network_set protocol;; 11) argo_network_set ip;; 12) argo_network_test;; 13) argo_public_test;; 14) argo_network_set repair;; 15) argo_stability_menu;;
  0|00) return;; *) err '无效选项';;
 esac
 if [[ $n != 15 ]]; then ui_pause || return; fi
 done
}

install_core(){
 env_preflight || return 1
 apt-get update && apt-get install -y --no-install-recommends ca-certificates curl jq openssl iproute2 netcat-openbsd python3 procps || return 1
 local f; f=$(mktemp); curl -fsSL https://sing-box.app/install.sh -o "$f" && bash "$f"; local rc=$?; rm -f "$f"; ((rc==0)) || return "$rc"
 sing-box version; systemctl enable sing-box
}
backup(){ mkdir -p "$B"; local f; f=$(mktemp -d "$B/$(date +%Y%m%d-%H%M%S).XXXXXX") || return 1; cp -a /etc/sing-box "$f/" || return 1; if [[ -f $POLICY ]]; then cp -a "$POLICY" "$f/sb-policy.json" || return 1; fi; printf '%s\n' "$f"; }
check(){ sing-box check -c "$1"; }
permissions(){
 local u g; u=$(systemctl show sing-box -p User --value); u=${u:-root}; g=$(systemctl show sing-box -p Group --value); g=${g:-$(id -gn "$u")}
 mkdir -p "$D" /etc/sing-box; chown "$u:$g" "$D"; chmod 750 "$D"; chown root:"$g" /etc/sing-box; chmod 750 /etc/sing-box
 if [[ -f $C ]]; then chown root:"$g" "$C"; chmod 640 "$C"; fi
 if [[ -d /etc/sing-box/cert ]]; then chown root:"$g" /etc/sing-box/cert; chmod 750 /etc/sing-box/cert; find /etc/sing-box/cert -maxdepth 1 -type f \( -name '*.key' -o -name 'privkey.pem' \) -exec chown root:"$g" {} + -exec chmod 640 {} +; find /etc/sing-box/cert -maxdepth 1 -type f -name fullchain.pem -exec chmod 644 {} +; fi
}
apply(){
 local new=$1 old='' stage was=0; policy_migrate || return 1; business_guard "$new" || { err '业务节点专属规则缺失或顺序错误，拒绝应用；请使用业务管理菜单'; return 1; }; check "$new" || return 1; systemctl is-active --quiet sing-box && was=1
 if [[ -f $C ]]; then old=$(backup) || return 1; fi
 mkdir -p /etc/sing-box; stage=$(mktemp /etc/sing-box/.config.XXXXXX) || return 1; cp "$new" "$stage" && mv "$stage" "$C" || return 1
 if permissions && sing-box check -C /etc/sing-box && systemctl restart sing-box && sleep 2 && systemctl is-active --quiet sing-box; then msg OK "配置已应用，备份 ${old:-无（首次安装）}"; return 0; fi
 journalctl -u sing-box -n 25 --no-pager; if [[ -n $old ]]; then cp -a "$old/sing-box/config.json" "$C"; else rm -f "$C"; fi
 if ((was)); then systemctl restart sing-box || :; else systemctl stop sing-box || :; fi; err '应用失败，已尝试回滚'
}
edit(){ local f rc; f=$(mktemp); jq "$@" "$C" > "$f" && apply "$f"; rc=$?; rm -f "$f"; return "$rc"; }
cert(){
 local p=/etc/sing-box/cert; mkdir -p "$p"; if [[ -s $p/fullchain.pem && -s $p/privkey.pem && ! -e $p/server.key ]]; then err "检测到旧证书 privkey.pem；请使用维护菜单，不要重新初始化，或先备份并迁移证书"; return 1; fi; if [[ -s $p/fullchain.pem && -s $p/server.key ]]; then return 0; fi
 if [[ -e $p/fullchain.pem || -e $p/server.key ]]; then err '证书文件不完整，拒绝覆盖'; return 1; fi
 openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 3650 -subj "/CN=$1" -addext "subjectAltName=DNS:$1" -keyout "$p/server.key" -out "$p/fullchain.pem" || return 1; permissions
}
pin(){ openssl x509 -in "$1" -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | openssl base64 -A; }
public_key(){ python3 - "$1" <<'PY'
import sys,base64,subprocess
s=sys.argv[1]; raw=base64.urlsafe_b64decode(s+'='*(-len(s)%4)); assert len(raw)==32
p=subprocess.check_output(['openssl','pkey','-inform','DER','-pubout','-outform','DER'],input=bytes.fromhex('302e020100300506032b656e04220420')+raw)
print(base64.urlsafe_b64encode(p[-32:]).decode().rstrip('='))
PY
}
rules(){ jq -n --arg base "$BASE" '{http_clients:[{tag:"rule-download"}],route:{default_http_client:"rule-download",default_domain_resolver:"local-dns",rule_set:([ ["geosite-ai","category-ai-!cn"],["geosite-crypto","category-cryptocurrency"],["geosite-tiktok","tiktok"] ]|map({type:"remote",tag:.[0],format:"binary",url:($base+"/"+.[1]+".srs"),update_interval:"24h"})),rules:[{action:"sniff"},{ip_is_private:true,action:"reject"},{rule_set:["geosite-ai","geosite-crypto","geosite-tiktok"],outbound:"relay-out"},{domain_suffix:["openai.com","chatgpt.com","oaistatic.com","oaiusercontent.com","claude.ai","anthropic.com","gemini.google.com","aistudio.google.com","generativelanguage.googleapis.com","grok.com","perplexity.ai","poe.com","binance.com","okx.com","bybit.com","bitget.com","coinbase.com","metamask.io","etherscan.io","tiktok.com","tiktokcdn.com"],outbound:"relay-out"},{action:"resolve"},{ip_is_private:true,action:"reject"}],final:"direct"}}'; }
# VLESS TCP, with REALITY or verified TLS. Never require a shared password.
make_vless(){
 local f=$1 host=$2 p=$3 old=$4 uuid flow security sni pub sid fp prior='{}' default_security=reality
 if [[ -f $old ]] && jq -e '.type=="vless"' "$old" >/dev/null; then
  prior=$(cat "$old") || return 1
  if jq -e '.transport != null and .transport.type != "tcp" and .transport.type != "ws"' <<< "$prior" >/dev/null; then err '现有 VLESS 传输暂不支持编辑'; return 1; fi
  if jq -e '.tls.enabled==true and .tls.reality.enabled!=true' <<< "$prior" >/dev/null; then default_security=tls; fi
 fi
 uuid=$(secret 'VLESS UUID（编辑同协议时回车保留）') || return 1
 [[ -n $uuid ]] || uuid=$(jq -r '.uuid // ""' <<< "$prior")
 [[ $uuid =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]] || { err 'UUID 格式不正确'; return 1; }
 security=$(ask '安全类型 reality/tls' "$default_security") || return 1
 case $security in reality|tls) ;; *) err '安全类型不支持'; return 1;; esac
 local default_flow=none transport ws_path ws_host pin_key
 transport=$(choose_existing 'VLESS 传输' "$(jq -r '.transport.type//"tcp"' <<< "$prior")" $'tcp\nws') || return 1
 [[ $security != reality || $transport == tcp ]] || { err 'REALITY 仅支持 TCP'; return 1; }
 [[ $security == reality ]] && default_flow=xtls-rprx-vision
 flow=$(ask 'Flow xtls-rprx-vision/none' "$(jq -r --arg d "$default_flow" 'if has("flow") then (if .flow=="" then "none" else .flow end) else $d end' <<< "$prior")") || return 1
 case $flow in none) flow='';; xtls-rprx-vision) ;; *) err 'Flow 不支持'; return 1;; esac
 [[ $transport != ws || -z $flow ]] || { err 'WS 不支持 Vision'; return 1; }
 sni=$(ask 'TLS SNI / server_name' "$(jq -r '.tls.server_name // ""' <<< "$prior")") || return 1
 [[ -n $sni ]] || { err 'SNI 必填'; return 1; }
 if [[ $security == reality ]]; then
  pub=$(ask 'REALITY PublicKey（公钥）' "$(jq -r '.tls.reality.public_key // ""' <<< "$prior")") || return 1
  [[ $pub =~ ^[A-Za-z0-9_-]{43}$ ]] || { err 'REALITY 公钥格式不正确'; return 1; }
  sid=$(ask 'REALITY Short ID（十六进制，可为空；输入 none 清空）' "$(jq -r '.tls.reality.short_id // ""' <<< "$prior")") || return 1
  [[ $sid != none ]] || sid=''
  [[ $sid =~ ^[[:xdigit:]]{0,16}$ ]] && (( ${#sid} % 2 == 0 )) || { err 'Short ID 必须为偶数长度的十六进制字符串，最多16字符'; return 1; }
  fp=$(ask 'uTLS 指纹' "$(jq -r '.tls.utls.fingerprint // "chrome"' <<< "$prior")") || return 1
  [[ -n $fp ]] || return 1
  jq -n --arg h "$host" --argjson p "$p" --arg id "$uuid" --arg flow "$flow" --arg s "$sni" --arg k "$pub" --arg sid "$sid" --arg fp "$fp" '{type:"vless",tag:"relay-out",server:$h,server_port:$p,uuid:$id,flow:$flow,domain_resolver:{server:"local-dns",strategy:"ipv4_only"},tls:{enabled:true,server_name:$s,utls:{enabled:true,fingerprint:$fp},reality:{enabled:true,public_key:$k,short_id:$sid}}}' > "$f"
 else
  pin_key=$(ask 'TLS SPKI（公信证书可留空，none 清除）' "$(jq -r '.tls.certificate_public_key_sha256[0]//""' <<< "$prior")") || return 1
  [[ $pin_key != none ]] || pin_key=''
  [[ -z $pin_key || $pin_key =~ ^[A-Za-z0-9+/]{43}=$ ]] || return 1
  ws_path=''; ws_host=''
  if [[ $transport == ws ]]; then
   ws_path=$(ask_ws_path "$(jq -r '.transport.path//"/ws"' <<< "$prior")") || return 1
   ws_host=$(ask 'WebSocket Host（可选）' "$(jq -r '.transport.headers.Host//""' <<< "$prior")") || return 1
   [[ $ws_path == /* ]] || return 1
  fi
  jq -n --arg h "$host" --argjson p "$p" --arg id "$uuid" --arg flow "$flow" --arg s "$sni" --arg pin "$pin_key" --arg tr "$transport" --arg path "$ws_path" --arg wh "$ws_host" '{type:"vless",tag:"relay-out",server:$h,server_port:$p,uuid:$id,flow:$flow,domain_resolver:{server:"local-dns",strategy:"ipv4_only"},tls:({enabled:true,server_name:$s,insecure:false}+(if $pin=="" then {} else {certificate_public_key_sha256:[$pin]} end))}+(if $tr=="ws" then {transport:({type:"ws",path:$path}+(if $wh=="" then {} else {headers:{Host:$wh}} end))} else {} end)' > "$f"
 fi
}
make_snell(){
 local f=$1 host=$2 p=$3 old=$4 prior='{}' v psk userkey mode obfs oh reuse
 if [[ -f $old ]] && jq -e '.type=="snell"' "$old" >/dev/null; then prior=$(cat "$old") || return 1; fi
 v=$(ask 'Snell 客户端版本 4/6（v5 服务端使用 4）' "$(jq -r '.version // 6' <<< "$prior")") || return 1
 [[ $v == 4 || $v == 6 ]] || { err '仅支持官方核心出站版本 4/6'; return 1; }
 psk=$(secret 'Snell PSK（编辑时回车保留）') || return 1
 [[ -n $psk ]] || psk=$(jq -r '.psk // ""' <<< "$prior")
 [[ -n $psk ]] || { err 'PSK 必填'; return 1; }
 if [[ $v == 6 ]]; then
  local bytes; bytes=$(printf '%s' "$psk" | wc -c)
  ((bytes>=12 && bytes<=255)) || { err 'v6 PSK 长度必须为12至255字节'; return 1; }
 fi
 userkey=$(secret '多用户 userkey（可选，回车保留，none 清除）') || return 1
 [[ -n $userkey ]] || userkey=$(jq -r '.userkey // ""' <<< "$prior")
 [[ $userkey != none ]] || userkey=''
 reuse=$(ask '连接复用 true/false' "$(jq -r '.reuse // false' <<< "$prior")") || return 1
 [[ $reuse == true || $reuse == false ]] || return 1
 if [[ $v == 6 ]]; then
  mode=$(ask '流量整形 default/unshaped' "$(jq -r '.mode // "default"' <<< "$prior")") || return 1
  [[ $mode == default || $mode == unshaped ]] || { err '不支持该整形模式'; return 1; }
  jq -n --arg h "$host" --argjson p "$p" --arg psk "$psk" --arg u "$userkey" --arg mode "$mode" --argjson reuse "$reuse" '{type:"snell",tag:"relay-out",server:$h,server_port:$p,version:6,psk:$psk,mode:$mode,reuse:$reuse,domain_resolver:{server:"local-dns",strategy:"ipv4_only"}}+ (if $u=="" then {} else {userkey:$u} end)' > "$f"
 else
  obfs=$(ask 'HTTP 混淆 none/http' "$(jq -r '.obfs_mode // "none"' <<< "$prior")") || return 1
  [[ $obfs == none || $obfs == http ]] || return 1
  oh=''; if [[ $obfs == http ]]; then oh=$(ask '混淆 Host' "$(jq -r '.obfs_host // "bing.com"' <<< "$prior")") || return 1; fi
  jq -n --arg h "$host" --argjson p "$p" --arg psk "$psk" --arg u "$userkey" --arg obfs "$obfs" --arg oh "$oh" --argjson reuse "$reuse" '{type:"snell",tag:"relay-out",server:$h,server_port:$p,version:4,psk:$psk,obfs_mode:$obfs,reuse:$reuse,domain_resolver:{server:"local-dns",strategy:"ipv4_only"}}+(if $u=="" then {} else {userkey:$u} end)+(if $oh=="" then {} else {obfs_host:$oh} end)' > "$f"
 fi
}
snell_inbound(){
 local cfg=$1 out=$2 p v psk mode obfs
 p=$(ask 'Snell TCP 监听端口' 8443) || return 1; port "$p" || return 1; p=$((10#$p))
 jq -e --argjson p "$p" 'any(.inbounds[];.listen_port==$p and .type!="hysteria2")' "$cfg" >/dev/null && { err 'Snell TCP 端口与现有入站冲突'; return 1; }
 v=$(ask 'Snell 服务端版本 5/6' 6) || return 1
 [[ $v == 5 || $v == 6 ]] || { err '服务端仅支持5/6'; return 1; }
 psk=$(openssl rand -hex 24) || return 1
 if [[ $v == 6 ]]; then
  mode=$(ask '流量整形 default/unshaped' default) || return 1
  [[ $mode == default || $mode == unshaped ]] || return 1
  jq --argjson p "$p" --arg k "$psk" --arg m "$mode" '.inbounds += [{type:"snell",tag:"snell-in",listen:"0.0.0.0",listen_port:$p,version:6,psk:$k,mode:$m}]' "$cfg" > "$out"
 else
  obfs=$(ask 'HTTP 混淆 none/http' none) || return 1
  [[ $obfs == none || $obfs == http ]] || return 1
  jq --argjson p "$p" --arg k "$psk" --arg m "$obfs" '.inbounds += [{type:"snell",tag:"snell-in",listen:"0.0.0.0",listen_port:$p,version:5,psk:$k,obfs_mode:$m}]' "$cfg" > "$out"
 fi
}
add_snell() (
 local w; [[ -s $C ]] || { err '请先初始化'; exit 1; }
 jq -e 'any(.inbounds[];.tag=="snell-in")' "$C" >/dev/null && { err 'snell-in 已存在'; exit 1; }
 w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT
 snell_inbound "$C" "$w/config.json" || exit 1
 confirm '添加 Snell 入站（将检查配置并重启服务）?' || exit 0
 apply "$w/config.json" && info
)
# Display through shared UI on stderr; return only the selected protocol.
outbound_protocol_menu(){
 local default=$1 selected i d=1
 local -a types=(anytls shadowsocks hysteria2 vless snell trojan tuic socks http)
 for i in "${!types[@]}"; do
  [[ ${types[i]} != "$default" ]] || d=$((i+1))
 done
 # stdout is captured by make_relay. Redirect before ui_clear/ui_color
 # so interactive terminal detection sees the actual terminal.
 {
  ui_menu_title '添加 / 修改出站协议'
  columns '◆ 常用代理协议|01 AnyTLS|02 Shadowsocks|03 Hysteria2|04 VLESS (REALITY / TLS / WS)|05 Snell' '◆ 扩展代理协议|06 Trojan TLS|07 TUIC v5|08 SOCKS5|09 HTTP'
  ui_separator
  columns '00 返回 / 取消' ''
  ui_separator
 } >&2
 while true; do
  selected=$(ask '出站协议（编号或名称）' "$(printf '%02d' "$d")") || return 1
  case $selected in 0|00) return 1;; esac
  if [[ $selected =~ ^[0-9]{1,2}$ ]]; then
   i=$((10#$selected))
   if ((i>=1 && i<=9)); then printf '%s' "${types[i-1]}"; return 0; fi
  else
   for i in "${types[@]}"; do
    if [[ $selected == "$i" ]]; then printf '%s' "$i"; return 0; fi
   done
  fi
  err '无效协议编号，请重新选择' || :
 done
}
make_relay(){
 local f=$1 type host p pw sni key method old=${2:-} default=anytls
 [[ -f $old ]] && default=$(jq -r '.type' "$old")
 type=$(outbound_protocol_menu "$default") || return 1
 case $type in anytls) p=59007;; shadowsocks) p=18834;; hysteria2) p=21196;; vless) p=443;; snell) p=8443;; trojan|tuic) p=443;; socks) p=1080;; http) p=8080;; *) err '协议错误'; return 1;; esac
 host=$(ask '落地公网域名/IP' "$( [[ -f $old ]] && jq -r '.server' "$old" || echo landing.example.com )") || return 1
 if [[ -f $old && $(jq -r '.type' "$old") == "$type" ]]; then p=$(jq -r '.server_port' "$old"); fi
 p=$(ask '公网端口' "$p") || return 1; port "$p" || { err '公网端口无效'; return 1; }; p=$((10#$p))
 if [[ $type == snell ]]; then
  make_snell "$f" "$host" "$p" "$old"
  return $?
 fi
 if [[ $type == vless ]]; then
  make_vless "$f" "$host" "$p" "$old"
  return $?
 fi
 pw=$(secret '中转密码（同协议回车保留）') || return 1; if [[ -z $pw && -f $old && $(jq -r '.type' "$old") == "$type" ]]; then pw=$(jq -r '.password' "$old"); fi; [[ -n $pw ]] || { err '中转密码不能为空'; return 1; }
 if [[ $type == socks || $type == http ]]; then
  local username
  username=$(ask '代理用户名' "$( [[ -f $old ]] && jq -r '.username//""' "$old" || : )") || return 1
  [[ -n $username ]] || return 1
  jq -n --arg t "$type" --arg h "$host" --argjson p "$p" --arg u "$username" --arg pw "$pw" '{type:$t,tag:"relay-out",server:$h,server_port:$p,username:$u,password:$pw}+(if $t=="socks" then {version:"5"} else {} end)' > "$f"
  return $?
 fi
 if [[ $type == shadowsocks ]]; then
 method=$(ask '加密算法' "$( [[ -f $old ]] && jq -r '.method // "2022-blake3-aes-128-gcm"' "$old" || echo 2022-blake3-aes-128-gcm )") || return 1; jq -n --arg h "$host" --argjson p "$p" --arg pw "$pw" --arg m "$method" '{type:"shadowsocks",tag:"relay-out",server:$h,server_port:$p,password:$pw,method:$m,domain_resolver:{server:"local-dns",strategy:"ipv4_only"}}' > "$f"
 else
 local default_sni=$host
 if [[ -f $old ]]; then default_sni=$(jq -r --arg h "$host" '.tls.server_name // $h' "$old"); fi
 sni=$(ask 'TLS SNI' "$default_sni") || return 1
 [[ -n $sni ]] || { err 'TLS SNI 不能为空'; return 1; }
 key=$(ask '证书公钥 SHA256 Base64（公信 CA 证书可留空，none 清除旧指纹）' "$( [[ -f $old ]] && jq -r '.tls.certificate_public_key_sha256[0] // ""' "$old" || : )") || return 1
 [[ $key != none ]] || key=''
 [[ -z $key || $key =~ ^[A-Za-z0-9+/]{43}=$ ]] || { err '指纹格式不正确'; return 1; }
 jq -n --arg t "$type" --arg h "$host" --argjson p "$p" --arg pw "$pw" --arg s "$sni" --arg k "$key" '{type:$t,tag:"relay-out",server:$h,server_port:$p,password:$pw,domain_resolver:{server:"local-dns",strategy:"ipv4_only"},tls:({enabled:true,server_name:$s,insecure:false}+(if $k=="" then {} else {certificate_public_key_sha256:[$k]} end))}' > "$f" || return 1
 if [[ $type == tuic ]]; then
  local id cc tmp
  id=$(ask 'TUIC UUID' "$( [[ -f $old ]] && jq -r '.uuid//""' "$old" || : )") || return 1
  [[ $id =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]] || { err 'UUID 无效'; return 1; }
  cc=$(choose_existing '拥塞控制' "$( [[ -f $old ]] && jq -r '.congestion_control//"bbr"' "$old" || echo bbr )" $'bbr\ncubic\nnew_reno') || return 1
  tmp=$(mktemp) || return 1
  jq --arg id "$id" --arg cc "$cc" '.uuid=$id|.congestion_control=$cc|.tls.alpn=["h3"]' "$f" > "$tmp" && mv "$tmp" "$f" || { rm -f "$tmp"; return 1; }
 fi
 if [[ $type == hysteria2 ]]; then
 local obfs tmp; obfs=$(secret 'Salamander 混淆密码（无则回车，同协议保留旧值）'); if [[ -z $obfs && -f $old && $(jq -r '.type' "$old") == hysteria2 ]]; then obfs=$(jq -r '.obfs.password // ""' "$old"); fi; if [[ -n $obfs ]]; then tmp=$(mktemp); jq --arg pw "$obfs" '.obfs={type:"salamander",password:$pw}' "$f" > "$tmp" && mv "$tmp" "$f" || return 1; fi
 fi
 fi
}
probe() (
 w=''; pid=''
 local ob=$1 expected=${2:-} p ip; w=$(mktemp -d) || exit 1; trap '[[ -z ${pid:-} ]] || { kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; }; [[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
 for p in 10889 10890 10891 10892; do [[ -z $(ss -H -lnt "sport = :$p") ]] && break; done; [[ -z $(ss -H -lnt "sport = :$p") ]] || exit 1
 jq -n --slurpfile o "$ob" --argjson p "$p" '{log:{level:"debug"},dns:{servers:[{type:"local",tag:"local-dns"}],final:"local-dns"},inbounds:[{type:"mixed",tag:"test-in",listen:"127.0.0.1",listen_port:$p}],outbounds:[($o[0]|if .server then .domain_resolver={server:"local-dns",strategy:"ipv4_only"} else . end)],route:{default_domain_resolver:"local-dns",final:$o[0].tag}}' > "$w/config.json" || exit 1
 check "$w/config.json" || exit 1; sing-box run -D "$w" -c "$w/config.json" > "$w/log" 2>&1 & pid=$!; sleep 2; kill -0 "$pid" || { cat "$w/log"; exit 1; }
 for url in https://api.ipify.org https://ipinfo.io/ip; do
 ip=$(curl -fsS --noproxy '' --proxy "socks5h://127.0.0.1:$p" --connect-timeout 12 --max-time 25 "$url") || continue; ip=$(tr -d '[:space:]' <<< "$ip"); echo "出口IP: $ip"; if [[ -z $expected || $expected == "$ip" ]]; then python3 -c 'import ipaddress,sys; ipaddress.ip_address(sys.argv[1])' "$ip" && exit 0; fi
 done; cat "$w/log"; err '出站连通性或预期出口 IP 校验失败'; exit 1
)
legacy_change_relay() (
 local w expected tag; tag=$(relay_tag) || { err "未配置中转出站"; exit 1; }; w=$(mktemp -d); trap 'rm -rf "$w"' EXIT; jq -e --arg tag "$tag" '.outbounds[]|select(.tag==$tag)' "$C" > "$w/old" || exit 1; make_relay "$w/new" "$w/old" || exit 1; jq --slurpfile old "$w/old" '.tag=$old[0].tag' "$w/new" > "$w/tagged" && mv "$w/tagged" "$w/new" || exit 1; expected=$(ask '预期落地出口IP（必填）' ''); [[ -n $expected ]] || exit 1; probe "$w/new" "$expected" || exit 1; confirm '测试成功，应用配置?' || exit 0; edit --slurpfile o "$w/new" '(.outbounds[]|select(.tag==$o[0].tag))=$o[0]'
)
legacy_relay() ( local w tag; tag=$(relay_tag) || { err "未配置中转出站"; exit 1; }; w=$(mktemp -d); trap 'rm -rf "$w"' EXIT; jq -e --arg tag "$tag" '.outbounds[]|select(.tag==$tag)' "$C" > "$w/o" && probe "$w/o" "${1:-}"; )
# Detect the VPS egress IP directly, without using shell proxy variables.
detect_public_ip(){
 local family url ip
 command -v curl >/dev/null && command -v python3 >/dev/null || return 1
 for family in 4 6; do
  if [[ $family == 4 ]]; then
   local -a urls=(https://api.ipify.org https://ipv4.icanhazip.com)
  else
   local -a urls=(https://api6.ipify.org https://ipv6.icanhazip.com)
  fi
  for url in "${urls[@]}"; do
   ip=$(curl -"$family" --noproxy '*' -fsS --connect-timeout 3 --max-time 5 "$url" 2>/dev/null) || continue
   ip=$(printf '%s' "$ip" | python3 -c 'import sys,ipaddress
try:
 a=ipaddress.ip_address(sys.stdin.read().strip())
 assert a.is_global and not a.is_multicast
 print(a)
except (ValueError,AssertionError): sys.exit(1)') || continue
   printf '%s\n' "$ip"; return 0
  done
 done
 return 1
}
public_address_prompt(){
 local saved='' detected='' default='' h
 if [[ -s $META ]]; then IFS= read -r saved < "$META" || :; fi
 printf '正在检测 VPS 公网出口 IP（优先 IPv4）...\n' >&2
 detected=$(detect_public_ip) || :
 if [[ -n $detected ]]; then printf '检测到公网出口 IP：%s\n' "$detected" >&2; else printf '公网 IP 检测失败，可手动填写。\n' >&2; fi
 if [[ -n $saved ]]; then
  default=$saved
  printf '保留已保存的连接地址：%s；输入 auto 使用本次检测结果。\n' "$saved" >&2
 else default=$detected; fi
 printf '注意：NAT VPS 的出口 IP 不一定等于入站连接地址。\n' >&2
 h=$(ask '本机对外连接地址（公网IP/域名，auto 自动获取）' "$default") || return 1
 if [[ $h == auto ]]; then h=$detected; fi
 [[ -n $h ]] || { err '无法获取公网地址，请手动填写'; return 1; }
 h=$(printf '%s' "$h" | python3 -c 'import sys,ipaddress,re
s=sys.stdin.read().strip()
if s.startswith("[") and s.endswith("]"): s=s[1:-1]
try:
 print(ipaddress.ip_address(s))
except ValueError:
 if len(s)>253 or not all(re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?",p) for p in s.rstrip(".").split(".")) or "." not in s or re.fullmatch(r"[0-9.]+",s): sys.exit(1)
 print(s.rstrip("."))') || { err '公网地址格式无效'; return 1; }
 printf '%s\n' "$h"
}
set_public_address(){
 local h
 h=$(public_address_prompt) || return 1
 mkdir -p "$(dirname "$META")" || return 1
 printf '%s\n' "$h" > "$META" || return 1
 msg OK "公网连接地址已设置为 $h"
}
init_role() (
 w=''
 local role=$1 host sni hp ap rp ssport hy any relaypw sskey reality keys priv pub uuid sid answer existing=0 saved='' old_sni='' argo_port=''; w=$(mktemp -d) || exit 1; trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 need sing-box jq openssl python3 || exit 1
 if [[ -e $C ]]; then
  existing=1
  echo '警告：重新初始化将重新生成节点密码、UUID 和 REALITY 密钥，替换原有非 Argo 入站、出站及分流/DNS 配置。旧客户端可能失效。'
  echo '现有证书和 Argo 专用入站保留；如需仅添加或删除节点，请返回使用 05/06。'
  read -rp "$(ui_prompt '确认重新初始化请输入 REINIT：')" answer || exit 1
  [[ $answer == REINIT ]] || { echo '已取消，未修改配置'; exit 0; }
  saved=$(backup) || { err '备份失败，拒绝重新初始化'; exit 1; }
  printf '原始配置及证书备份：%s\n' "$saved"
  jq -e 'type=="object" and (.inbounds|type=="array")' "$C" >/dev/null || { err '旧配置无法解析，请先修复'; exit 1; }
  jq '[.inbounds[]|select(.tag=="argo-vless-in")]' "$C" > "$w/argo" || exit 1
  if [[ -e $ARGO_UNIT ]] && ! jq -e 'length==1' "$w/argo" >/dev/null; then err 'Argo 服务存在但专用入站不完整，请先修复 Argo'; exit 1; fi
  old_sni=$(jq -r '[.inbounds[]|select(.tls.certificate_path=="/etc/sing-box/cert/fullchain.pem")|.tls.server_name//empty][0]//empty' "$C")
 else echo '[]' > "$w/argo"; fi
 host=$(public_address_prompt) || exit 1
 if [[ $role != landing ]]; then hp=443; ap=59007; else hp=21196; ap=59007; fi
 hp=$(ask 'HY2 UDP 监听端口' "$hp"); ap=$(ask 'AnyTLS TCP 监听端口' "$ap"); port "$hp" && port "$ap" || exit 1; hp=$((10#$hp)); ap=$((10#$ap))
 sni=$(ask '证书 SNI（已有证书请使用其覆盖的域名）' "${old_sni:-$role-proxy.example.com}") || exit 1
 [[ $sni =~ ^[A-Za-z0-9.-]+$ ]] || exit 1; cert "$sni" || exit 1
 openssl x509 -in /etc/sing-box/cert/fullchain.pem -noout -checkhost "$sni" | grep -q 'does match certificate' || { err '现有证书不覆盖该 SNI，请使用原证书域名或通过 38 管理证书'; exit 1; }
 hy=$(openssl rand -hex 24); any=$(openssl rand -hex 24); relaypw=$(openssl rand -hex 24)
 jq -n --arg s "$sni" --arg h "$hy" --arg a "$any" --arg r "$relaypw" --arg role "$role" --argjson hp "$hp" --argjson ap "$ap" '{log:{level:"info",timestamp:true},dns:{servers:[{type:"local",tag:"local-dns"}],final:"local-dns"},inbounds:[{type:"hysteria2",tag:"hy2-in",listen:"0.0.0.0",listen_port:$hp,users:[{name:"client",password:$h}],tls:{enabled:true,server_name:$s,certificate_path:"/etc/sing-box/cert/fullchain.pem",key_path:"/etc/sing-box/cert/server.key"}},{type:"anytls",tag:"anytls-in",listen:"0.0.0.0",listen_port:$ap,users:([{name:"client",password:$a}]+(if $role=="landing" then [{name:"relay-client",password:$r}] else [] end)),tls:{enabled:true,server_name:$s,certificate_path:"/etc/sing-box/cert/fullchain.pem",key_path:"/etc/sing-box/cert/server.key"}}],outbounds:[{type:"direct",tag:"direct"}],route:{default_domain_resolver:"local-dns",rules:[{action:"sniff"},{ip_is_private:true,action:"reject"},{action:"resolve"},{ip_is_private:true,action:"reject"}],final:"direct"},experimental:{cache_file:{enabled:true,path:"/var/lib/sing-box/cache.db"}}}' > "$w/base" || exit 1
 if [[ $role != landing ]]; then
 rp=$(ask 'REALITY TCP 监听端口' 443); port "$rp" || exit 1; rp=$((10#$rp)); [[ $rp != "$ap" ]] || { err 'TCP端口冲突'; exit 1; }; reality=$(ask 'REALITY TLS目标域名' www.apple.com); keys=$(sing-box generate reality-keypair) || exit 1; priv=$(awk '/PrivateKey/{print $NF}' <<< "$keys"); pub=$(awk '/PublicKey/{print $NF}' <<< "$keys"); [[ -n $priv && -n $pub ]] || exit 1; uuid=$(sing-box generate uuid); sid=$(openssl rand -hex 8)
 if [[ $role == entry ]] && confirm '现在配置落地中转?（否：仅本机直连）'; then
 make_relay "$w/relay" || exit 1; local exp; exp=$(ask '预期落地出口IP' ''); [[ -n $exp ]] || exit 1; probe "$w/relay" "$exp" || exit 1; if confirm '启用预设 AI/Crypto/Web3/TikTok 分流?'; then rules > "$w/rules" || exit 1; else jq -n '{}' > "$w/rules"; fi
 else jq -n '{}' > "$w/rules"; : > "$w/relay"; fi
 jq --slurpfile r "$w/rules" --slurpfile o "$w/relay" --arg target "$reality" --arg key "$priv" --arg uuid "$uuid" --arg sid "$sid" --argjson p "$rp" '. * $r[0] | .outbounds += $o | .inbounds += [{type:"vless",tag:"vless-reality-in",listen:"0.0.0.0",listen_port:$p,users:[{name:"client",uuid:$uuid,flow:"xtls-rprx-vision"}],tls:{enabled:true,server_name:$target,reality:{enabled:true,handshake:{server:$target,server_port:443},private_key:$key,short_id:[$sid]}}}]' "$w/base" > "$w/final" || exit 1
 else
 cp "$w/base" "$w/final"; if confirm '额外启用 SS2022（可选，需上游访问限制）?'; then ssport=$(ask 'SS2022 TCP/UDP 监听端口' 18834); port "$ssport" || exit 1; ssport=$((10#$ssport)); [[ $ssport != "$ap" && $ssport != "$hp" ]] || exit 1; sskey=$(openssl rand -base64 16); jq --arg k "$sskey" --argjson p "$ssport" '.inbounds += [{type:"shadowsocks",tag:"relay-ss-in",listen:"0.0.0.0",listen_port:$p,method:"2022-blake3-aes-128-gcm",password:$k}]' "$w/base" > "$w/final" || exit 1; fi
 fi
 local choice t
 for t in hy2-in anytls-in vless-reality-in; do
   if jq -e --arg t "$t" 'any(.inbounds[];.tag==$t)' "$w/final" >/dev/null; then
     choice=$(ask "启用 $t (y/n)" y) || exit 1
     if [[ $choice == n ]]; then jq --arg t "$t" '.inbounds |= map(select(.tag!=$t))' "$w/final" > "$w/next" && mv "$w/next" "$w/final" || exit 1; fi
   fi
 done
 if confirm '额外启用 Snell 入站?'; then snell_inbound "$w/final" "$w/next" && mv "$w/next" "$w/final" || exit 1; fi
 jq --slurpfile a "$w/argo" '.inbounds += $a[0]' "$w/final" > "$w/next" && mv "$w/next" "$w/final" || exit 1
 jq -e '.inbounds|length>0' "$w/final" >/dev/null || { err '至少启用一个入站'; exit 1; }
 if ((existing)); then
  echo '即将应用的新入站（不显示密码）：'
  jq -r '.inbounds[]|[.tag,.type,.listen_port]|@tsv' "$w/final"
  confirm '最终确认：替换现有配置并重启 sing-box？' || { echo '已取消，保留旧配置'; exit 0; }
 fi
 apply "$w/final" || exit 1; rm -f "$POLICY"; printf '%s\n' "$host" > "$META"; systemctl enable sing-box; info
)
info(){
 local selected=${1:-} view=${2:-details} h; h=$(cat "$META" 2>/dev/null || echo '未设置公网地址'); if [[ $view == details ]]; then
 echo "公网连接地址: $h"
 jq --arg t "$selected" '.inbounds[]|select($t=="" or .tag==$t)|{type,tag,listen,listen_port,users,password,method,version,psk,mode,obfs_mode,tls:(.tls|if . then {server_name,certificate_path,reality:(.reality|if . then {short_id,handshake} else null end)} else null end)}' "$C"
 fi
 if [[ $view == details ]]; then
 local certpath k
 while IFS= read -r certpath; do [[ -z $certpath ]] || { printf 'TLS SPKI SHA256 Base64: '; pin "$certpath"; echo; }; done < <(jq -r --arg t "$selected" '.inbounds[]|select($t=="" or .tag==$t)|.tls.certificate_path//empty' "$C")
 while IFS= read -r k; do [[ -z $k ]] || { printf 'REALITY PublicKey: '; public_key "$k"; }; done < <(jq -r --arg t "$selected" '.inbounds[]|select($t=="" or .tag==$t)|.tls.reality.private_key//empty' "$C")
 fi
 if [[ $h != '未设置公网地址' ]]; then
 python3 - "$C" "$h" "$selected" "$view" <<'PYLINK'
import json,sys,urllib.parse as u,base64,subprocess
c=json.load(open(sys.argv[1])); h=sys.argv[2]; h=f'[{h}]' if ':' in h and not h.startswith('[') else h
for i in c['inbounds']:
 if sys.argv[3] and i.get('tag')!=sys.argv[3]: continue
 t=i['type']; p=i.get('listen_port'); tls=i.get('tls',{}); s=tls.get('server_name','')
 if not isinstance(p,int): continue
 if i.get('listen') in ('127.0.0.1','::1') and t not in ('mixed','socks','http'):
  print('本地监听，跳过公网分享链接：'+i['tag'],file=sys.stderr);continue
 if i.get('listen') in ('127.0.0.1','::1') and t in ('mixed','socks','http'):
  print('本地代理：'+i['tag']+' '+str(i['listen'])+':'+str(p)+'（不生成公网链接）',file=sys.stderr); continue
 if t in ('anytls','hysteria2'):
  q={'sni':s,'insecure':1}
  if i.get('tag','').startswith('sb-biz-'):
   try:
    import hashlib
    pem=subprocess.check_output(['openssl','x509','-in',tls['certificate_path'],'-pubkey','-noout'],stderr=subprocess.DEVNULL)
    der=subprocess.check_output(['openssl','pkey','-pubin','-outform','DER'],input=pem,stderr=subprocess.DEVNULL)
    q={'sni':s,'insecure':0,'certificate_public_key_sha256':base64.b64encode(hashlib.sha256(der).digest()).decode()}
   except (KeyError,OSError,subprocess.CalledProcessError):
    print('业务节点证书指纹不可用，跳过链接：'+i['tag'],file=sys.stderr);continue
  for user in i.get('users',[]):
   if user.get('name') in ('hk-relay','relay-client'): continue
   print(f"{t}://{u.quote(user['password'],safe='')}@{h}:{p}?{u.urlencode(q)}#{u.quote(i['tag'],safe='')}")
 elif t=='vless' and tls.get('reality',{}).get('enabled'):
  reality=tls['reality']
  try:
   key=reality['private_key']
   raw=base64.urlsafe_b64decode(key+'='*(-len(key)%4))
   if len(raw)!=32: raise ValueError('invalid X25519 key length')
   der=subprocess.check_output(['openssl','pkey','-inform','DER','-pubout','-outform','DER'],input=bytes.fromhex('302e020100300506032b656e04220420')+raw,stderr=subprocess.DEVNULL)
   pub=base64.urlsafe_b64encode(der[-32:]).decode().rstrip('=')
  except (KeyError,ValueError,OSError,subprocess.CalledProcessError):
   print('警告：无法计算 REALITY 公钥，跳过 VLESS 分享链接',file=sys.stderr)
   continue
  transport=i.get('transport') or {}
  if transport.get('type','tcp')!='tcp':
   print('警告：非 TCP REALITY 入站暂不生成分享链接',file=sys.stderr)
   continue
  ids=reality.get('short_id') or ['']
  for user in i.get('users',[]):
   uuid=user.get('uuid')
   if not uuid: continue
   q={'encryption':'none','security':'reality','sni':s or reality.get('handshake',{}).get('server',''),'fp':'chrome','pbk':pub,'sid':ids[0],'type':'tcp'}
   if user.get('flow'): q['flow']=user['flow']
   name=i.get('tag','vless-reality')+'-'+(user.get('name') or 'client')
   print(f"vless://{u.quote(uuid,safe='')}@{h}:{p}?{u.urlencode(q)}#{u.quote(name,safe='')}")
 elif t in ('trojan','tuic') or (t=='vless' and tls.get('enabled') and not tls.get('reality',{}).get('enabled')):
  q={'sni':s,'security':'tls'}
  try:
   cert=tls.get('certificate_path')
   if cert:
    pem=subprocess.check_output(['openssl','x509','-in',cert,'-pubkey','-noout'],stderr=subprocess.DEVNULL)
    der=subprocess.check_output(['openssl','pkey','-pubin','-outform','der'],input=pem,stderr=subprocess.DEVNULL)
    import hashlib
    q['certificate_public_key_sha256']=base64.b64encode(hashlib.sha256(der).digest()).decode()
  except (OSError,subprocess.CalledProcessError):
   print('无法读取证书指纹，跳过链接：'+i['tag'],file=sys.stderr); continue
  if tls.get('alpn'): q['alpn']=','.join(tls['alpn'])
  for user in i.get('users',[]):
   v=dict(q)
   if t=='vless':
    auth=u.quote(user['uuid'],safe='')
    tr=i.get('transport') or {}
    if tr.get('type','tcp') not in ('tcp','ws'): continue
    v.update(encryption='none',type=tr.get('type','tcp'))
    if v['type']=='ws':
     v['path']=tr.get('path','/')
     # Use the authorized TLS endpoint identity, not a destination routing rule.
     if s: v['host']=s
    if user.get('flow'): v['flow']=user['flow']
   elif t=='tuic':
    auth=u.quote(user['uuid'],safe='')+':'+u.quote(user['password'],safe='')
    if i.get('congestion_control'): v['congestion_control']=i['congestion_control']
   else: auth=u.quote(user['password'],safe='')
   print(f"{t}://{auth}@{h}:{p}?{u.urlencode(v)}#{u.quote(i['tag'],safe='')}")
 elif t in ('mixed','socks','http'):
  for user in i.get('users',[]):
   auth=u.quote(user['username'],safe='')+':'+u.quote(user['password'],safe='')
   if t in ('mixed','socks'): print(f"socks5://{auth}@{h}:{p}#{u.quote(i['tag'],safe='')}")
   if t in ('mixed','http'): print(f"http://{auth}@{h}:{p}#{u.quote(i['tag'],safe='')}")
 elif t=='snell':
  version=4 if i.get('version')==5 else i.get('version',6)
  endpoint=h
  params=[f"snell, {endpoint}, {p}",f"psk={i.get('psk','')}",f"version={version}"]
  if version==4 and i.get('obfs_mode')=='http': params.extend(['obfs=http','obfs-host=bing.com'])
  if version==6: params.append("mode="+i.get('mode','default'))
  if sys.argv[4]=="details": print("Snell 参数（Surge 风格，客户端字段可能不同）: "+', '.join(params))
 elif t=='shadowsocks':
  auth=base64.urlsafe_b64encode((i['method']+':'+i['password']).encode()).decode().rstrip('=')
  print(f"ss://{auth}@{h}:{p}#{i['tag']}")
PYLINK
 [[ $? == 0 ]] || return 1
 [[ $view != details ]] || echo '自签链接中的 insecure=1 仅为兼容部分客户端；优先手动设置上面的公钥指纹。'
 else
  [[ $view == details ]] || { err '请先设置公网连接地址'; return 1; }
 fi
}
# Read-only node overview: never print credentials or private keys.
node_overview(){
 local tag=${1:-} h
 h=$(cat "$META" 2>/dev/null || echo '未设置公网地址')
 python3 - "$C" "$tag" "$h" <<'PYNODE'
import json,sys
def clean(v):
 return ''.join(c if c.isprintable() else '?' for c in str(v))
config=json.load(open(sys.argv[1]))
for n in config.get('inbounds',[]):
 if sys.argv[2] and n.get('tag')!=sys.argv[2]: continue
 t=n.get('type','-'); tls=n.get('tls') or {}; tr=n.get('transport') or {}
 print('╭─ 基础信息 · NODE INFO')
 for k,v in [('节点名称',n.get('tag','-')),('协议类型',{'anytls':'AnyTLS','hysteria2':'Hysteria2','vless':'VLESS','shadowsocks':'Shadowsocks'}.get(t,t)),('公网地址',sys.argv[3]),('监听地址',n.get('listen','-')),('监听端口',n.get('listen_port','-')),('传输类型',tr.get('type','UDP / QUIC' if t in ('hysteria2','tuic') else 'TCP')),('认证信息','已隐藏'),('用户数量',len(n.get('users') or [])),('TLS / SNI',tls.get('server_name') or ('已启用' if tls.get('enabled') else '未启用')),('REALITY','已启用' if (tls.get('reality') or {}).get('enabled') else '未启用')]:
  print('  '+k+' : '+clean(v))
 if tr.get('type')=='ws':
  print('  WebSocket Host : '+clean(tls.get('server_name') or '未设置'))
  print('  WebSocket Path : '+clean(tr.get('path','/')))
 if n.get('method'): print('  加密方法 : '+clean(n['method']))
 if t in ('anytls','hysteria2') and not n.get('tag','').startswith('sb-biz-'):
  print('  注意：兼容分享链接可能跳过 TLS 证书验证。')
 if n.get('tag','').startswith('sb-biz-'):
  print('  节点类型 : 免流节点')
  print('  证书策略 : 分享链接要求 SPKI 指纹验证')
  rules=[r for r in config.get('route',{}).get('rules',[]) if r.get('inbound')==[n['tag']]]
  routes=[r for r in rules if r.get('action')=='route']
  print('  专属规则 : '+str(len(rules))+' 条（完整性见下方检查）')
  for r in routes:
   print('  业务出站 : '+clean(r.get('outbound','未设置')))
   for key,label in [('domain','精确域名'),('domain_suffix','域名后缀')]:
    for domain in r.get(key) or []: print('    '+label+' : '+clean(domain))
  if not routes: print('  警告：未找到业务路由')
  print('  业务分流不代表运营商免计费')
 print('╰─')
PYNODE
 local rc=$?
 ((rc==0)) || return "$rc"
 if [[ $tag == sb-biz-* ]]; then
  if business_guard "$C"; then echo '  业务规则完整性（全局）：通过'; else echo '  业务规则完整性（全局）：未通过'; fi
  if systemctl is-active --quiet sing-box 2>/dev/null; then echo '  sing-box 服务：active（非节点连通性证明）'; else echo '  sing-box 服务：未确认运行'; fi
 fi
}
node_terminal_qr(){
 local mode=${1:-compact}
 if [[ $mode == large ]]; then
  qrencode -t ANSI -m 4
 else
  qrencode -t UTF8 -m 4
 fi
}
node_display_uri(){
 if [[ -t 1 ]]; then
  printf '%s\n' "$1" | fold -w "$(ui_width)"
 else
  printf '%s\n' "$1"
 fi
}
# QR content is piped via stdin; never contact a remote QR service.
node_qr_need(){
 command -v qrencode >/dev/null && return 0
 confirm '缺少 qrencode，是否通过 APT 安装？' || return 1
 apt-get install -y qrencode
}
node_links(){
 local tag=$1
 info "$tag" links
}
node_show_links() (
 w=''
 local tag=$1 mode=$2 link n=0 out=''
 umask 077
 w=$(mktemp -d) || exit 1
 trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 node_links "$tag" > "$w/links" || exit 1
 [[ -s $w/links ]] || { err '没有可导出的分享链接（本地监听或协议不支持）'; exit 1; }
 if [[ $mode == qr || $mode == both || $mode == png || $mode == large ]]; then node_qr_need || exit 1; fi
 if [[ $mode == png ]]; then
  out=$(mktemp -d /root/sb-node-qr.XXXXXX) || exit 1
 fi
 while IFS= read -r link; do
  [[ $link =~ ^(vless|anytls|hysteria2|ss|trojan|tuic|socks5|http):// ]] || continue
  if [[ $link == *'insecure=1'* ]]; then echo '注意：该兼容链接关闭证书验证，建议客户端改用正确证书或 SPKI 固定验证。' >&2; fi
  ((n+=1))
  ui_separator
  printf '节点链接 %02d\n' "$n"
  case $mode in
   links) node_display_uri "$link";;
   both) node_display_uri "$link"; printf '\n╭─ 节点二维码 · QR CODE\n'; printf '%s' "$link" | node_terminal_qr || exit 1;;
   qr) printf '%s' "$link" | node_terminal_qr || exit 1;;
   large) printf '%s' "$link" | node_terminal_qr large || exit 1;;
   png) printf '%s' "$link" | qrencode -t PNG -s 8 -m 4 -o "$out/node-$n.png" || { err "PNG 生成失败，已生成文件位于 $out"; exit 1; }; chmod 600 "$out/node-$n.png" || exit 1;;
  esac
 done < "$w/links"
 ((n>0)) || { err '没有支持二维码的链接'; exit 1; }
 [[ $mode != png ]] || msg OK "二维码保存在 $out（包含认证信息，请勿公开）"
)
node_detail_menu(){
 local tag=$1 n
 while true; do
  ui_menu_title '节点详细信息'
  node_overview "$tag" || return 1
  ui_separator
  columns '01 完整分享链接|02 紧凑二维码|03 链接与二维码' '04 放大二维码|05 显示完整认证信息|06 导出二维码 PNG'
  if [[ $tag == sb-biz-* ]]; then
   columns '07 业务健康检测|08 修改域名及出站|09 域名管理' '10 实时连接日志|11 连接日志统计|12 TLS 证书管理|13 真实代理 HTTPS 检测'
  fi
  columns '00 返回' ''
  read -rp "$(ui_prompt '请选择操作：')" n || return
  case $n in
   0|00) return;;
   7|07|8|08|9|09|10|11|12|13)
    if [[ $tag != sb-biz-* ]]; then err '仅业务节点可使用此选项'; else
     case $n in
      7|07) business_health "$tag";;
      8|08) business_domain_edit "$tag";;
      9|09) business_domain_menu "$tag"; continue;;
      10) business_monitor "$tag";;
      11) business_log_stats "$tag";;
      12) acme_menu; continue;;
      13) business_proxy_health "$tag";;
     esac
    fi;;
   1|01|2|02|3|03|4|04|5|05|6|06)
    confirm '显示或导出完整认证信息，继续？' || continue
    case $n in
     1|01) node_show_links "$tag" links;;
     2|02) node_show_links "$tag" qr;;
     3|03) node_show_links "$tag" both;;
     4|04) node_show_links "$tag" large;;
     5|05) info "$tag";;
     6|06) node_show_links "$tag" png;;
    esac;;
   *) err '无效选项';;
  esac
  ui_pause || return
 done
}
node_info_menu(){
 local n t path
 while true; do
  ui_menu_title '节点信息管理'
  columns '01 查看全部节点|02 查看指定节点|03 显示节点分享链接|04 显示节点二维码' '05 链接与二维码同时显示|06 导出二维码 PNG|07 导出指定入站 JSON|08 导出全部节点链接'
  ui_separator; columns '00 返回' ''; ui_separator
  read -rp "$(ui_prompt '请选择操作：')" n || return
  case $n in
   1|01) node_overview;;
   2|02) t=$(select_inbound '节点' '') && node_detail_menu "$t"; continue;;
   3|03|4|04|5|05|6|06)
    t=$(select_inbound '节点' '') || continue
    confirm '分享链接及二维码含完整认证信息，继续？' || continue
    node_overview "$t"
    case $n in 3|03) node_show_links "$t" links;; 4|04) node_show_links "$t" qr;; 5|05) node_show_links "$t" both;; 6|06) node_show_links "$t" png;; esac;;
   7|07)
    t=$(select_inbound '节点' '') || continue
    confirm '导出服务端入站 JSON（可能含私钥，非客户端配置）？' || continue
    path=$(mktemp /root/sb-inbound.XXXXXX.json) || continue
    if jq -e --arg t "$t" '.inbounds[]|select(.tag==$t)' "$C" > "$path"; then chmod 600 "$path"; msg OK "$path"; else rm -f "$path"; fi;;
   8|08)
    confirm '导出全部分享链接（含认证信息）？' || continue
    path=$(mktemp /root/sb-links.XXXXXX.txt) || continue
    if node_links '' > "$path" && [[ -s $path ]]; then chmod 600 "$path"; msg OK "$path"; else rm -f "$path"; err '没有可导出链接' || :; fi;;
   0|00) return;;
   *) err '无效选项';;
  esac
  ui_pause || return
 done
}
reality_test() ( local w key pub; w=$(mktemp -d); trap 'rm -rf "$w"' EXIT; key=$(jq -er '.inbounds[]|select(.tag=="vless-reality-in")|.tls.reality.private_key' "$C") || exit 1; pub=$(public_key "$key") || exit 1; jq --arg pub "$pub" '.inbounds[]|select(.tag=="vless-reality-in")|{type:"vless",tag:"reality-test",server:"127.0.0.1",server_port:.listen_port,uuid:.users[0].uuid,flow:.users[0].flow,tls:{enabled:true,server_name:.tls.server_name,utls:{enabled:true,fingerprint:"chrome"},reality:{enabled:true,public_key:$pub,short_id:.tls.reality.short_id[0]}}}' "$C" > "$w/o" && probe "$w/o"; )
fix_rules(){ local f; f=$(mktemp); rules > "$f"; edit --slurpfile r "$f" '.http_clients=((.http_clients // [])|map(select(.tag!="rule-download")))+$r[0].http_clients|.route.default_http_client="rule-download"|.route.rule_set |= map(if .type=="remote" and (.http_client == null or .http_client == "rule-download") then del(.download_detour,.http_client) else . end)'; local rc=$?; rm -f "$f"; return "$rc"; }
route_test() (
 w=''; pid=''
 local p domain expect actual code before logs domains relay='' direct_label relay_label rc status i color=0 mode final detected selected geo direct_default='直连' relay_default='中转'
 [[ -s $C ]] || { err '请先初始化服务'; exit 1; }
 need python3 jq curl ss sing-box || exit 1
 relay=$(smart_target 2>/dev/null) || relay=$(relay_tag 2>/dev/null) || relay=''
 final=$(jq -er '.route.final // .outbounds[0].tag' "$C") || exit 1
 # Infer only recognized configurations, never assume arbitrary rules are smart.
 detected=custom
 if jq -e '[.route.rules[]?|select((.action//"route")=="route" or .action=="route-options")]|length==0' "$C" >/dev/null; then
  if [[ $final == direct ]]; then detected=direct; else detected=global; fi
 elif [[ -n $relay && $final == direct ]] && jq -e --arg r "$relay" 'any(.route.rules[]?; .outbound==$r and (((.rule_set//[])|if type=="array" then index("geosite-ai")!=null else .=="geosite-ai" end) or ((.domain_suffix//[])|if type=="array" then index("chatgpt.com")!=null else .=="chatgpt.com" end)))' "$C" >/dev/null; then detected=smart
 fi
 echo '检测模式：direct=全局直连/独立服务，global=默认出站，smart=预设智能分流，custom=仅检测不判定预期'
 mode=$(ask '预期模式 direct/global/smart/custom' "$detected") || exit 1
 case $mode in direct|global|custom) ;; smart) [[ -n $relay ]] || { err '没有预设中转标签'; exit 1; };; *) err '无效模式'; exit 1;; esac
 # Geo lookup is optional, only samples the VPS direct public exit.
 if confirm '查询本机直连公网地区（第三方 ipinfo.io）?'; then
  geo=$(curl -4 --noproxy '*' -fsS --connect-timeout 3 --max-time 6 https://ipinfo.io/json 2>/dev/null | jq -er '.country|select(test("^[A-Z]{2}$"))' 2>/dev/null) || geo=''
  case $geo in KR) direct_default=韩国;; HK) direct_default=香港;; TW) direct_default=台湾;; JP) direct_default=日本;; SG) direct_default=新加坡;; US) direct_default=美国;; CN) direct_default=中国大陆;; '') ;; *) direct_default=$geo;; esac
 fi
 echo '地区为出站显示别名；本机查询不代表逐站点真实出口。'
 direct_label=$(ask '直连地区显示名称' "$direct_default") || exit 1
 if [[ -n $relay ]]; then relay_label=$(ask "中转 $relay 地区显示名称" "$relay_default") || exit 1; else relay_label='未配置'; fi
 domains=$(ask '测试域名（空格分隔）' 'chatgpt.com api.openai.com claude.ai gemini.google.com grok.com www.binance.com www.tiktok.com github.com www.youtube.com api.ipify.org') || exit 1
 w=$(mktemp -d) || exit 1
 trap 'if [[ -n ${pid:-} ]]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi; if [[ -n ${w:-} ]]; then rm -rf -- "$w"; fi' EXIT
 trap 'exit 130' INT; trap 'exit 143' TERM
 for p in 10895 10896 10897; do [[ -z $(ss -H -lnt "sport = :$p") ]] && break; done
 [[ -z $(ss -H -lnt "sport = :$p") ]] || { err '测试端口均被占用'; exit 1; }
 jq --argjson p "$p" --arg cache "$w/cache.db" '.log={level:"debug"}|.inbounds=[{type:"mixed",tag:"route-test-in",listen:"127.0.0.1",listen_port:$p}]|.experimental={cache_file:{enabled:true,path:$cache}}' "$C" > "$w/config.json" || exit 1
 check "$w/config.json" || exit 1
 sing-box run -D "$w" -c "$w/config.json" > "$w/log" 2>&1 & pid=$!
 for i in {1..45}; do kill -0 "$pid" 2>/dev/null || { err '临时测试实例启动失败'; exit 1; }; [[ -n $(ss -H -lnt "sport = :$p") ]] && break; sleep 1; done
 [[ -n $(ss -H -lnt "sport = :$p") ]] || { err '测试端口启动超时'; exit 1; }
 local -a domain_list; read -ra domain_list <<< "$domains"
 : > "$w/results"
 ui_title 'sing-box AI 智能分流测试工具'
 echo '真实 HTTPS 请求及出站日志检测 | 临时实例，不修改正式配置'
 printf '预期模式：%s | 默认出站：%s\n' "$mode" "$final"
 echo 'PASS=实际出站符合预期且收到 HTTPS 响应；HTTP 4xx/5xx 单独提示'
 for domain in "${domain_list[@]}"; do
  [[ $domain =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ && $domain == *.* ]] || continue
  domain=${domain,,}
  case $mode in
   direct) expect=direct;; global) expect=$final;; custom) expect=custom;; smart)
  case $domain in
   chatgpt.com|*.chatgpt.com|openai.com|*.openai.com|claude.ai|*.claude.ai|gemini.google.com|grok.com|*.grok.com|binance.com|*.binance.com|tiktok.com|*.tiktok.com) expect=${relay:-UNCONFIGURED};;
   github.com|www.youtube.com|youtube.com|api.ipify.org) expect=direct;;
   *) expect=custom;;
  esac;;
  esac
  before=$(wc -l < "$w/log")
  rc=0
  code=$(curl -sS --noproxy '' --proxy "socks5h://127.0.0.1:$p" --connect-timeout 8 --max-time 15 -o /dev/null -w '%{http_code}' "https://$domain/" 2>/dev/null) || rc=$?
  logs=$(tail -n "+$((before+1))" "$w/log")
  actual=$(grep -F "$domain:443" <<< "$logs" | sed -n 's/.*outbound\/[^[]*\[\([^]]*\)\]: outbound connection to.*/\1/p' | head -1)
  status=FAIL
  if [[ -n $actual && $rc == 0 && $code =~ ^[1-5][0-9][0-9]$ ]]; then
   if [[ $expect == custom ]]; then status=TEST; elif [[ $expect == "$actual" ]]; then status=PASS; fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$status" "$domain" "$expect" "${actual:-unknown}" "${code:-000}" "$rc" >> "$w/results"
  # Stream each result immediately; renderer counts wide CJK cells before adding ANSI.
  ui_color && color=1
  python3 - "$w/results" "$direct_label" "$relay_label" "$relay" "$color" "$(tput cols 2>/dev/null || echo 80)" <<'PYROW'
import sys,unicodedata as u
f,d,r,tag,color,width=sys.argv[1:]
status,domain,expected,actual,http,rc=open(f).read().splitlines()[-1].split("\t")
def clean(s): return "".join(c for c in s if c.isprintable())
def cells(s): return sum(0 if u.combining(c) else 2 if u.east_asian_width(c) in "WF" else 1 for c in s)
def paint(s,c): return "\033["+c+"m"+s+"\033[0m" if color=="1" else s
region=clean(d if actual=="direct" else r if tag and actual==tag else actual)
left=f"[{status}] {domain}"
right=region
gap=max(2,min(int(width),100)-2-cells(left)-cells(right))
print(paint("["+status+"]",{"PASS":"32","FAIL":"31","TEST":"33"}[status])+" "+domain+" "*gap+paint(right,"34" if actual=="direct" else "32" if tag and actual==tag else "33"))
if status!="PASS": print(f"       预期={expected} 实际={actual} HTTP={http} curl={rc}")
elif http.startswith(("4","5")): print(paint(f"       HTTP {http}：网站响应异常或访问受限，分流仍通过","33"))
PYROW
 done
 python3 - "$w/results" <<'PYSUM'
import sys,collections
c=collections.Counter(l.split("\t",1)[0] for l in open(sys.argv[1]))
print("-"*44)
print(f"通过: {c['PASS']}  失败: {c['FAIL']}  自定义未判定: {c['TEST']}")
warnings=sum(1 for l in open(sys.argv[1]) if l.split("\t")[4].startswith(("4","5")))
print(f"HTTP 4xx/5xx 警告：{warnings}（不等于分流失败）")
print("预期取自选择的模式；自定义规则及入站匹配可能不同。")
print("地区仅为标签别名；未验证每个站点的真实公网出口 IP。")
PYSUM
)

# Journal-based request monitoring, not byte accounting.
monitor_live() (
 trap 'exit 0' INT
 trap 'exit 143' TERM
 local kind=$1 pattern='' tags
 need journalctl python3 || exit 1
 case $kind in
 all) pattern='.';;
 anytls|hysteria2|trojan|tuic|mixed|socks|http|snell|shadowsocks|vless) pattern="inbound/$kind\\[";;
 reality|argo)
  tags=$(jq -ce --arg k "$kind" '[.inbounds[]?|select(.type=="vless" and (if $k=="reality" then .tls.reality.enabled==true else .tag=="argo-vless-in" end))|.tag]' "$C" 2>/dev/null) || { err '无法读取入站配置'; exit 1; }
  [[ $tags != '[]' ]] || { err '未配置对应入站'; exit 1; }
  pattern=$(python3 -c 'import json,re,sys; print(r"inbound/vless\[("+ "|".join(re.escape(x) for x in json.loads(sys.argv[1]))+r")\]")' "$tags") || exit 1;;
 ai) pattern='openai|chatgpt|oaistatic|oaiusercontent|claude|anthropic|gemini|grok|perplexity|aistudio|generativelanguage|x\.ai|poe\.com';;
 crypto) pattern='binance|okx|bybit|bitget|coinbase|metamask|etherscan|kraken|coingecko|coinmarketcap|web3|infura|alchemy\.com';;
 tiktok) pattern='tiktok|byteoversea|tiktokcdn|musical\.ly';;
 relay-client|hk-relay) pattern='relay-client|hk-relay';;
 *) err '无效日志类别'; exit 1;;
 esac
 echo '按 Ctrl+C 返回；仅显示匹配的日志，不代表实际流量字节。'
 if [[ $kind != all ]]; then echo '提示：域名类别为关键词匹配，可能遗漏或误匹配；协议筛选仅显示对应入站日志。'; fi
 journalctl -u sing-box.service -n 0 -f -o cat | grep --line-buffered -Ei -- "$pattern"
)
monitor_tag() (
 trap 'exit 0' INT
 local tag pattern
 tag=${1:-}; [[ -n $tag ]] || tag=$(select_inbound '监控入站' '') || exit 0
 pattern=$(python3 -c 'import re,sys;print(r"inbound/[^[]+\["+re.escape(sys.argv[1])+r"\]")' "$tag") || exit 1
 echo '按 Ctrl+C 返回；仅显示该入站日志'
 journalctl -u sing-box.service -n 0 -f -o cat | grep --line-buffered -E -- "$pattern"
)
monitor_domains(){
 local mins=$1
 [[ $mins =~ ^[0-9]{1,5}$ ]] && ((10#$mins>=1 && 10#$mins<=10080)) || { err '时间范围必须为1–10080分钟'; return 1; }
 echo "最近 $((10#$mins)) 分钟访问目标统计（按入站连接日志计数，不是字节或独立访客）"
 journalctl -u sing-box.service --since "$((10#$mins)) minutes ago" --no-pager -o cat |
 python3 -c 'import sys,re,collections,ipaddress
c=collections.Counter()
for l in sys.stdin:
 m=re.search(r"inbound connection to (\S+)",l)
 if not m: continue
 s=m.group(1)
 if s.startswith("[") and "]:" in s: s=s[1:s.index("]")]
 elif ":" in s and s.rsplit(":",1)[1].isdigit(): s=s.rsplit(":",1)[0]
 s=s.lower().rstrip(".")
 if s: c[s]+=1
for n,v in c.most_common(50): print(f"{v:8d}  {n}")
print(f"总连接日志：{sum(c.values())}；不同目标：{len(c)}")'
}
monitor_tcp() (
 trap 'exit 0' INT
 local kind=$1 ports filter='' p
 need ss watch || exit 1
 if [[ $kind == anytls ]]; then
  ports=$(jq -er '[.inbounds[]?|select(.type=="anytls")|.listen_port|select(type=="number" and .>=1 and .<=65535)]|unique|select(length>0)|.[]' "$C" 2>/dev/null) || { err '未配置 AnyTLS 入站'; exit 1; }
  while IFS= read -r p; do
   [[ $p =~ ^[0-9]+$ ]] || exit 1
   [[ -z $filter ]] || filter+=' or '
   filter+="sport = :$p"
  done <<< "$ports"
  echo "AnyTLS TCP 端口：$(tr '\n' ' ' <<< "$ports")"
  watch -n 1 -- "ss -tinp '( $filter )'"
 else
  watch -n 1 -- 'ss -tinp'
 fi
)
monitor_speed() (
 trap 'exit 0' INT
 local iface default
 need ip python3 || exit 1
 default=$(ip -4 route show default | awk 'NR==1{for(i=1;i<NF;i++)if($i=="dev"){print $(i+1);exit}}')
 local rows
 rows=$(ip -br link | awk '{sub(/@.*/,"",$1);print $1 "\t" $2}') || exit 1
 iface=$(choose_existing '网卡' "${default:-eth0}" "$rows") || exit 1
 [[ $iface =~ ^[A-Za-z0-9_.:-]+$ && -r /sys/class/net/$iface/statistics/rx_bytes && -r /sys/class/net/$iface/statistics/tx_bytes ]] || { err '网卡不存在'; exit 1; }
 echo '网卡总流量（包含非代理业务）；Ctrl+C 返回'
 python3 -c 'import sys,time,pathlib
p=pathlib.Path("/sys/class/net")/sys.argv[1]/"statistics"
def read(): return int((p/"rx_bytes").read_text()),int((p/"tx_bytes").read_text()),time.monotonic()
a,b,t=read()
try:
 while True:
  time.sleep(1); x,y,z=read(); d=z-t
  print(f"\r下载 RX: {max(0,x-a)*8/d/1e6:9.3f} Mbps   上传 TX: {max(0,y-b)*8/d/1e6:9.3f} Mbps",end="",flush=True)
  a,b,t=x,y,z
except KeyboardInterrupt: print()
except OSError: print("\n网卡计数读取失败",file=sys.stderr); sys.exit(1)' "$iface"
)
monitor_resources() (
 trap 'exit 0' INT
 need watch free ps || exit 1
 watch -n 2 -- 'uptime; free -h; df -h /; ps -C sing-box,cloudflared,fail2ban-server -o pid,%cpu,%mem,rss,etime,comm'
)
monitor_tools(){
 confirm '安装辅助监控工具 iproute2 procps nload htop（不修改代理配置）?' || return 0
 apt-get install -y iproute2 procps nload htop
}
monitor(){
 local n mins
 if [[ -n "${1:-}" ]]; then monitor_live "$1"; return; fi
 while true; do
  ui_menu_title '流量与连接监控'
  printf '服务：%s | 时间：%s\n' "$(systemctl is-active sing-box.service 2>/dev/null || :)" "$(date '+%F %T')"
  if [[ -s $C ]]; then jq -r '"入站："+([.inbounds[]?|"\(.type)[\(.tag)]:\(.listen_port//"-")"]|join(" / "))' "$C" 2>/dev/null || :; fi
  columns '◆ 实时请求日志|01 全部代理日志|02 AnyTLS 流量|03 Hysteria2 流量|04 REALITY 流量|05 Argo 隧道流量|06 AI 流量|07 Crypto / Web3 流量|08 TikTok 流量' '◆ 连接与统计|09 最近1小时域名统计|10 最近24小时域名统计|11 自定义时间统计|12 AnyTLS TCP 连接|13 全部 TCP 连接|14 网卡实时速率|15 系统资源监控|16 安装辅助监控工具|17 按入站标签监控'
  ui_separator
  columns '00 返回' ''
  read -rp "$(ui_prompt '请选择操作：')" n || return
  case $n in
   1|01) monitor_live all;; 2|02) monitor_live anytls;; 3|03) monitor_live hysteria2;; 4|04) monitor_live reality;; 5|05) monitor_live argo;; 6|06) monitor_live ai;; 7|07) monitor_live crypto;; 8|08) monitor_live tiktok;;
   9|09) monitor_domains 60;; 10) monitor_domains 1440;; 11) mins=$(ask '统计分钟数（1–10080）' 60) && monitor_domains "$mins";;
   12) monitor_tcp anytls;; 13) monitor_tcp all;; 14) monitor_speed;; 15) monitor_resources;; 16) monitor_tools;; 17) monitor_tag;; 0|00) return;; *) err '无效选项';;
  esac
  read -rp "$(ui_prompt '回车继续...')" _ || return
 done
}

restore(){ local f; f=$(select_backup config); [[ -f $f/sing-box/config.json ]] || return 1; confirm '恢复 JSON（证书需与备份一致）?' && apply "$f/sing-box/config.json"; }
change_port(){ local tag p; tag=$(select_inbound '修改监听端口的入站' anytls-in); jq -e --arg t "$tag" 'any(.inbounds[];.tag==$t)' "$C" >/dev/null || return 1; p=$(ask '内部监听端口' ''); port "$p" || return 1; edit --arg t "$tag" --argjson p "$((10#$p))" '(.inbounds[]|select(.tag==$t)|.listen_port)=$p'; }
ntp(){ case $(virt) in podman|docker|lxc|openvz|container*) echo '容器时间由宿主机管理'; date -u;; *) local existed=0; dpkg-query -W -f='${db:Status-Status}' systemd-timesyncd 2>/dev/null | grep -qx installed && existed=1; apt-get install -y systemd-timesyncd || return 1; if (( ! existed )); then install -d -m 700 /var/lib/sb-manager && touch /var/lib/sb-manager/timesyncd-installed || return 1; fi; systemctl enable --now systemd-timesyncd; timedatectl status;; esac; }
diagnose(){ cat /etc/os-release; virt; date -u; sing-box version; systemctl status sing-box --no-pager; ss -lntup; df -h /; jq '.outbounds[]|select(.type=="anytls" or .type=="shadowsocks" or .type=="hysteria2" or .type=="vless" or .type=="snell" or .type=="trojan" or .type=="tuic" or .type=="socks" or .type=="http")|del(.password,.obfs.password,.uuid,.psk,.userkey)' "$C"; journalctl -u sing-box -n 20 --no-pager; }
tls_target(){ local t; t=$(ask 'REALITY目标域名' www.apple.com); timeout 10 openssl s_client -connect "$t:443" -servername "$t" -tls1_3 -brief </dev/null; if confirm '修改 REALITY 目标?'; then edit --arg t "$t" '(.inbounds[]|select(.tag=="vless-reality-in")|.tls.server_name)=$t|(.inbounds[]|select(.tag=="vless-reality-in")|.tls.reality.handshake.server)=$t'; fi; }
foreground() ( confirm '停止正式服务并前台调试?' || exit 0; local active=0; systemctl is-active --quiet sing-box && active=1; trap '((active==0)) || systemctl start sing-box' EXIT; trap 'exit 130' INT; trap 'exit 143' TERM; systemctl stop sing-box && sing-box run -D "$D" -c "$C"; )
disk(){ df -h /; du -sh /var/log/journal /var/cache/apt /usr/lib/modules /boot /var/lib/apt/lists 2>/dev/null; }
clean(){ confirm '清理APT缓存、压缩旧日志至100MB（不删除内核）?' && apt-get clean && journalctl --vacuum-size=100M; }
limit_logs(){ confirm '设置 journald 最大100MB（影响全系统）?' || return; mkdir -p /etc/systemd/journald.conf.d; printf '[Journal]\nSystemMaxUse=100M\nRuntimeMaxUse=50M\n' > /etc/systemd/journald.conf.d/90-sb.conf; systemctl restart systemd-journald; }
# 保留旧版 taiwan-out 标签用于无损升级；新配置使用 relay-out。
relay_tag(){ jq -er '[.outbounds[]? | select(.tag=="relay-out" or .tag=="taiwan-out")][0].tag' "$C"; }
init_menu(){ local n; ui_menu_title '初始化 sing-box 服务'; columns '01 入口中转（智能分流）|02 落地服务（独立节点及中转接收）|00 返回' ''; read -rp "$(ui_prompt '请选择操作：')" n || return; case $n in 1|01) init_role entry;; 2|02) init_role landing;; 0|00) return 0;; *) err '无效选项';; esac; }
route_list(){ jq -r '"默认出站: \(.route.final // "未设置")", "--- 路由规则（索引从0开始，按顺序匹配） ---", ((.route.rules // [])|to_entries[]|"\(.key): \(.value|tojson)"), "--- 规则集 ---", ((.route.rule_set // [])[]|"\(.tag): \(.type) \(.url // .path // "")"), "--- 出站 ---", (.outbounds[]|"\(.tag) [\(.type)]")' "$C"; }
route_index(){ [[ $1 =~ ^(0|[1-9][0-9]{0,6})$ ]] && (( $1 < $(jq '.route.rules // [] | length' "$C") )); }
route_target(){
 local rows
 rows=$(jq -r '.outbounds[]|[.tag,.type]|@tsv' "$C") || return 1
 if [[ "${1:-}" != final ]]; then rows+=$'\nreject\t拒绝连接'; fi
 choose_existing '目标出站' direct "$rows"
}
route_build(){ local k v t a; k=$(ask '匹配类型 domain/domain_suffix/domain_keyword/domain_regex/ip_cidr/rule_set' domain_suffix) || return 1; case $k in domain|domain_suffix|domain_keyword|domain_regex|ip_cidr|rule_set) ;; *) err '不支持的匹配类型'; return 1;; esac; if [[ $k == rule_set ]]; then v=$(select_ruleset) || return 1; else v=$(ask '匹配值，多个用英文逗号分隔' '') || return 1; fi; a=$(jq -cn --arg v "$v" '$v|split(",")|map(gsub("^\\s+|\\s+$";""))|map(select(length>0))') || return 1; [[ $a != '[]' ]] || return 1; if [[ $k == ip_cidr ]]; then python3 -c 'import ipaddress,json,sys; [ipaddress.ip_network(x,strict=False) for x in json.loads(sys.argv[1])]' "$a" || return 1; fi; if [[ $k == rule_set ]]; then jq -e --argjson a "$a" '(.route.rule_set // [] | map(.tag)) as $tags | all($a[]; . as $x | $tags|index($x)!=null)' "$C" >/dev/null || { err '规则集不存在'; return 1; }; fi; t=$(route_target) || return 1; jq -cn --arg k "$k" --argjson a "$a" --arg t "$t" '{($k):$a} + (if $t=="reject" then {action:"reject"} else {action:"route",outbound:$t} end)'; }
legacy_route_manage(){ local n i j r t url fmt interval; [[ -s $C ]] || { err '请先初始化'; return 1; }; while true; do ui_menu_title '分流规则管理'; columns '1 查看规则及出站|2 添加规则|3 修改规则|4 删除规则|5 调整规则顺序' '6 添加远程规则集|7 删除未引用规则集|8 设置默认出站|0 返回'; read -rp "$(ui_prompt '请选择操作：')" n || return; case $n in
1) route_list;;
2) route_list; r=$(route_build) || { ui_pause || return; continue; }; i=$(ask '插入索引（在指定规则之前）' "$(jq '(.route.rules // []) | ([to_entries[] | select(.value.action!="sniff" and (.value.ip_is_private!=true or .value.action!="reject")) | .key][0] // length)' "$C")") || { ui_pause || return; continue; }; [[ $i =~ ^(0|[1-9][0-9]{0,6})$ ]] && ((i <= $(jq '.route.rules // [] | length' "$C"))) || { err '索引无效'; { ui_pause || return; continue; }; }; confirm '应用新规则（将重启服务）?' && edit --argjson i "$i" --argjson r "$r" '.route.rules=((.route.rules // [])| .[:$i]+[$r]+.[$i:])';;
3|4) route_list; i=$(ask '规则索引' '') || { ui_pause || return; continue; }; route_index "$i" || { err '索引无效'; { ui_pause || return; continue; }; }; if jq -e --argjson i "$i" '.route.rules[$i]|(.action=="sniff" or .action=="resolve" or .ip_is_private==true)' "$C" >/dev/null; then confirm '这是基础安全/解析规则，仍然修改或删除?' || { ui_pause || return; continue; }; fi; if [[ $n == 3 ]]; then r=$(route_build) || { ui_pause || return; continue; }; confirm '替换该规则?' && edit --argjson i "$i" --argjson r "$r" '.route.rules[$i]=$r'; else confirm '删除该规则?' && edit --argjson i "$i" 'del(.route.rules[$i])'; fi;;
5) route_list; i=$(ask '原索引' '') || { ui_pause || return; continue; }; j=$(ask '移动后索引' '') || { ui_pause || return; continue; }; route_index "$i" && route_index "$j" || { err '索引无效'; { ui_pause || return; continue; }; }; confirm '调整顺序（可能改变安全策略及匹配结果）?' && edit --argjson i "$i" --argjson j "$j" '.route.rules |= (.[$i] as $r | del(.[$i]) | .[:$j]+[$r]+.[$j:])';;
6) t=$(ask '规则集唯一标签' '') || { ui_pause || return; continue; }; [[ $t =~ ^[a-zA-Z0-9_.-]+$ ]] || { ui_pause || return; continue; }; jq -e --arg t "$t" 'any(.route.rule_set[]?; .tag==$t)' "$C" >/dev/null && { err '标签已存在'; { ui_pause || return; continue; }; }; url=$(ask 'HTTPS 规则集 URL' '') || { ui_pause || return; continue; }; [[ $url == https://* ]] || { ui_pause || return; continue; }; fmt=$(ask '格式 binary/source' binary) || { ui_pause || return; continue; }; [[ $fmt == binary || $fmt == source ]] || { ui_pause || return; continue; }; interval=$(ask '更新周期' 24h) || { ui_pause || return; continue; }; confirm '添加规则集（之后使用添加规则绑定出站）?' && edit --arg t "$t" --arg u "$url" --arg f "$fmt" --arg d "$interval" '.http_clients=((.http_clients // []) | if any(.[]; .tag=="rule-download") then . else .+[{tag:"rule-download"}] end) | .route.default_http_client=(.route.default_http_client // "rule-download") | .route.rule_set=((.route.rule_set // [])+[{type:"remote",tag:$t,url:$u,format:$f,update_interval:$d}])';;
7) t=$(select_ruleset) || { ui_pause || return; continue; }; jq -e --arg t "$t" 'any(.route.rule_set[]?; .tag==$t)' "$C" >/dev/null || { ui_pause || return; continue; }; if { [[ -s $POLICY ]] && jq -e --arg t "$t" 'any(..|strings;.==$t)' "$POLICY" >/dev/null; } || jq -e --arg t "$t" 'any((.route.rules,.dns.rules)|..|objects|.rule_set? // empty; if type=="array" then index($t)!=null else .==$t end)' "$C" >/dev/null; then err '规则集仍被引用，请先删除或修改引用规则'; { ui_pause || return; continue; }; fi; confirm '删除规则集?' && edit --arg t "$t" '.route.rule_set |= map(select(.tag!=$t))';;
8) t=$(route_target final) || { ui_pause || return; continue; }; [[ $t != reject ]] || { err '默认出站必须是已有标签'; { ui_pause || return; continue; }; }; confirm '修改默认出站（所有未匹配流量）?' && edit --arg t "$t" '.route.final=$t';;
0) return 0;; *) err '无效选项';; esac; ui_pause || return; done; }

legacy_menu(){ while true; do
 ui_menu_title "sb 通用管理 v$VERSION"
 columns '01 安装/更新核心|02 初始化 sing-box 服务|03 启动|04 停止|05 重启|06 状态|07 日志|08 节点信息|09 修改端口|10 修改中转|11 修复规则下载|12 中转测试|13 日志级别|14 REALITY测试|15 REALITY公钥|16 TLS目标|17 时间同步' '18 系统诊断|19 前台调试|20 修复权限|21 备份|22 恢复JSON|23 磁盘检查|24 安全清理|25 限制日志|26 BBR状态|27 开机启动|28 分流规则管理|29 分流测试|30 实时监控|31 域名统计|32 AnyTLS连接|33 网卡速率|34 设置公网地址'
 columns '00 退出' ''
 local n; read -rp "$(ui_prompt '请选择操作：')" n || return
 case $n in 0|00) return;; *) dispatch "$n";; esac
 ui_pause || return
 done; }
legacy_dispatch(){ case ${1:-} in
1|update) install_core;; 2|02|init) init_menu;; init-entry|init-hk) init_role entry;; init-landing|init-tw) init_role landing;; 28|rules) route_manage;; 3|start) systemctl start sing-box;; 4|stop) systemctl stop sing-box;; 5|restart) systemctl restart sing-box;; 6|status) systemctl status sing-box --no-pager -l;; 7|logs) journalctl -u sing-box -n 30 -f -o cat;; 8|info) info;; 9|port) change_port;; 10|change-relay) change_relay;; 11|fix-rules) fix_rules;; 12|relay) relay "${2:-}";; 13) local l; l=$(ask '日志级别' info); edit --arg l "$l" '.log.level=$l';; 14|test) reality_test;; 15) local k; k=$(jq -er '.inbounds[]|select(.tag=="vless-reality-in")|.tls.reality.private_key' "$C") && public_key "$k";; 16) tls_target;; 17) ntp;; 18|diagnose) diagnose;; 19) foreground;; 20|fix-perm) permissions;; 21|backup) backup;; 22|restore) restore;; 23|disk) disk;; 24|clean) clean;; 25) limit_logs;; 26) sysctl net.ipv4.tcp_congestion_control net.ipv4.tcp_available_congestion_control net.core.default_qdisc;; 27) local a; a=$(ask 'enable/disable' enable); case $a in enable|disable) systemctl "$a" sing-box;; esac;; 29|test-route) route_test;; 30|monitor) monitor "${2:-}";; 31) local period; period=$(ask '统计时间（1 hour/24 hours）' '1 hour'); journalctl -u sing-box --since "$period ago" -o cat --no-pager | sed -n 's/.*inbound connection to //p' | sort | uniq -c | sort -nr | head -50;; 32) local p; p=$(jq -r '.inbounds[]|select(.tag=="anytls-in")|.listen_port' "$C"); watch -n 1 "ss -tinp 'sport = :$p'";; 33) command -v nload >/dev/null || apt-get install -y nload; nload;; 34|public-address) set_public_address;; install-manager) if [[ $(readlink -f "$0") == /usr/local/bin/sb ]]; then return 0; fi; if [[ -e /usr/local/bin/sb ]]; then confirm "备份并替换旧 sb?" || return 0; cp -a /usr/local/bin/sb "/usr/local/bin/sb.bak.$(date +%s)" || return 1; fi; install -m 755 "$0" /usr/local/bin/sb;; '') menu;; *) err '未知命令';; esac; }
# v2.2: use screen-cell width rather than byte width for Chinese menus.
columns(){
 local width color=0; width=$(ui_width); ui_color && color=1
 if ! command -v python3 >/dev/null; then
  local item
  while IFS= read -r item; do
   [[ -n $item ]] || continue
   case $item in
    00\ *|99\ *) paint '1;31' "$item";;
    ◆*) paint '1;36' "$item";;
    *) if [[ $item =~ ^([0-9]+)([[:space:]]+)(.*)$ ]]; then paint '1;32' "${BASH_REMATCH[1]}"; printf '%s%s' "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"; else printf '%s' "$item"; fi;;
   esac
   printf '\n'
  done < <(printf '%s\n' "$1" "$2" | tr '|' '\n')
  return
 fi
 python3 -c 'import sys,unicodedata as u,re
w=int(sys.argv[1]); a,b=sys.argv[2].split("|"),sys.argv[3].split("|"); color=sys.argv[4]=="1"
def cells(s): return sum(0 if u.combining(c) else 2 if u.east_asian_width(c) in "WF" else 1 for c in s)
def p(s,c): return "\033["+c+"m"+s+"\033[0m" if color else s
def fmt(s):
 if s.startswith("◆"): return p(s,"1;36")
 if s.startswith("运行中"): return p("运行中","1;32")+s[len("运行中"):]
 if s.startswith(("故障","未运行")): return p(s,"1;31")
 if s.startswith("Argo：健康"): return p("Argo：健康","1;32")+s[len("Argo：健康"):]
 if s.startswith("Argo：不健康"): return p(s,"1;31")
 if s.startswith("防护：运行中"): return p("防护：运行中","1;32")+s[len("防护：运行中"):]
 if s.startswith("证书：已过期"): return p(s,"1;31")
 m=re.match(r"^(\d+)(\s+)(.*)$",s)
 if not m: return s
 n,sp,label=m.groups()
 if int(n) in (0,99): return p(s,"1;31")
 c=""
 if any(x in label for x in ("停止","退出")): c="1;31"
 elif any(x in label for x in ("初始化","恢复","重启","清理","删除","更新核心")): c="1;33"
 elif any(x in label for x in ("分流","中转","出站")): c="1;34"
 return p(n,"1;32")+sp+(p(label,c) if c else label)
def wrap(s,limit):
 if not s: return [""]
 result=[]; part=""; used=0
 for ch in s:
  size=cells(ch)
  if used+size>limit and part:
   result.append(part); part=""; used=0
  part+=ch; used+=size
 if part: result.append(part)
 return result
# Stable starting position across status, main menu and all submenus.
n=(w+2)//2
if w<80 or not any(b):
 for x in a+b:
  if x:
   for part in wrap(x,max(1,w)): print(fmt(part))
else:
 for i in range(max(len(a),len(b))):
  l=wrap(a[i] if i<len(a) else "",n-3)
  r=wrap(b[i] if i<len(b) else "",w-n)
  for j in range(max(len(l),len(r))):
   x=l[j] if j<len(l) else ""; y=r[j] if j<len(r) else ""
   print(fmt(x)+(" "*max(0,n-cells(x))+fmt(y) if y else ""))' "$width" "$1" "$2" "$color"
}
init_menu(){ local n; ui_menu_title '初始化 sing-box 服务'; columns '01 独立代理（单 VPS）|02 入口中转|03 落地服务|00 返回' ''; read -rp "$(ui_prompt '请选择操作：')" n || return; case $n in 1|01) init_role standalone;; 2|02) init_role entry;; 3|03) init_role landing;; 0|00) return;; *) err '无效选项';; esac; }
proxy_list(){ jq -r '.outbounds[]|[.tag,.type,(.server // "-"),(.server_port // "-")]|@tsv' "$C"; }
select_proxy(){
 local rows
 rows=$(jq -r '.outbounds[]|select(.type=="anytls" or .type=="shadowsocks" or .type=="hysteria2" or .type=="vless" or .type=="snell" or .type=="trojan" or .type=="tuic" or .type=="socks" or .type=="http" or .type=="direct")|[.tag,.type,(.server//"-"),(.server_port//"-")]|@tsv' "$C") || return 1
 choose_existing '出站' "${1:-relay-out}" "$rows"
}
proxy_test() ( local t=$1 w; w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT; jq -e --arg t "$t" '.outbounds[]|select(.tag==$t)' "$C" > "$w/o" || exit 1; if jq -e 'has("detour")' "$w/o" >/dev/null; then err '链式 detour 出站暂不支持独立测试'; exit 1; fi; jq 'if .server then .domain_resolver={server:"local-dns",strategy:"ipv4_only"} else . end' "$w/o" > "$w/test" || exit 1; probe "$w/test" "${2:-}"; )
relay(){ local t; t=$(relay_tag 2>/dev/null) || t=$(select_proxy) || return 1; proxy_test "$t" "${1:-}"; }
# Map a newly generated outbound to an existing resolver in the production config.
proxy_resolver(){
 local input=$1 output=$2 tag
 tag=$(jq -er '(.dns.servers//[]|map(.tag//empty)) as $tags | ([(.route.default_domain_resolver|if type=="object" then .server else . end),.dns.final]|map(select(type=="string" and .!="")) + ["local-dns"] + $tags) | map(select(. as $t|$tags|index($t)!=null)) | .[0]//empty' "$C" 2>/dev/null) || tag=''
 if [[ -n $tag ]]; then
  jq --arg tag "$tag" 'if .server then .domain_resolver={server:$tag,strategy:"ipv4_only"} else . end' "$input" > "$output"
 else
  jq 'del(.domain_resolver)' "$input" > "$output"
 fi
}
proxy_change() (
 w=''
 local op=$1 t exp choice
 [[ -s $C ]] || { err '请先初始化服务'; exit 1; }
 need jq sing-box curl python3 ss || exit 1
 w=$(mktemp -d) || exit 1; trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 if [[ $op == add ]]; then
  t=$(ask '新出站唯一标签' relay-out) || exit 1
  [[ $t =~ ^[A-Za-z0-9_.-]+$ && $t != direct && $t != reject && $t != test-in ]] || { err '标签无效或为保留名称'; exit 1; }
  if jq -e --arg t "$t" 'any(.outbounds[];.tag==$t)' "$C" >/dev/null; then err '标签重复'; exit 1; fi
  make_relay "$w/new" || { err '出站参数生成失败，未修改配置'; exit 1; }
 else
  t=$(select_proxy) || exit 1
  jq -e --arg t "$t" '.outbounds[]|select(.tag==$t and .type!="direct")' "$C" > "$w/old" || { err '不能修改该出站'; exit 1; }
  make_relay "$w/new" "$w/old" || { err '出站参数生成失败，未修改配置'; exit 1; }
 fi
 jq -e --arg t "$t" 'select(type=="object" and (.type|type=="string"))|.tag=$t' "$w/new" > "$w/tagged" || { err '出站 JSON 无效'; exit 1; }
 proxy_resolver "$w/tagged" "$w/resolved" || exit 1
 if [[ $op == add ]]; then
  jq --slurpfile o "$w/resolved" '.outbounds += $o' "$C" > "$w/full" || exit 1
 else
  jq --arg t "$t" --slurpfile o "$w/resolved" '(.outbounds[]|select(.tag==$t))=$o[0]' "$C" > "$w/full" || exit 1
 fi
 echo '正在检查完整配置...'
 check "$w/full" || { err '完整配置校验失败，未修改正式配置'; exit 1; }
 msg OK '完整配置校验通过'
 exp=$(ask '预期出口 IP（回车仅验证连通性）' '') || exit 1
 if ! probe "$w/resolved" "$exp"; then
  echo '临时测试失败可能是网络、远端认证、TLS 或 IP 查询站点问题。'
  if [[ $op != add ]]; then err '修改现有出站必须通过测试，原配置保留'; exit 1; fi
  echo '可保存为未验证的备用出站；不会切换默认出口或分流规则。'
  read -rp "$(ui_prompt '仍要保存请输入 SAVE：')" choice || exit 1
  [[ $choice == SAVE ]] || { echo '已取消'; exit 0; }
 else
  msg OK '出站连通性测试通过'
 fi
 confirm '应用出站配置（将重启 sing-box）?' || exit 0
 if [[ $op == add ]]; then
  if jq -e --arg t "$t" 'any(.outbounds[];.tag==$t)' "$C" >/dev/null; then err '标签已存在'; exit 1; fi
  edit --slurpfile o "$w/resolved" '.outbounds += $o'
 else
  edit --arg t "$t" --slurpfile o "$w/resolved" '(.outbounds[]|select(.tag==$t))=$o[0]'
 fi
)
proxy_delete(){ local t; t=$(select_proxy) || return 1; [[ $t != direct ]] || { err '不能删除直连出站'; return 1; }; # conservative reference check, includes saved policies
 if jq -e --arg t "$t" 'del(.outbounds[]|select(.tag==$t)) | any(..|strings; .==$t)' "$C" >/dev/null || { [[ -s $POLICY ]] && jq -e --arg t "$t" 'any(..|strings;.==$t)' "$POLICY" >/dev/null; }; then err '仍被配置或已保存策略引用'; return 1; fi; confirm '删除出站?' && edit --arg t "$t" '.outbounds |= map(select(.tag!=$t))'; }
set_final(){ local t; t=$(route_target final) || return 1; [[ $t != reject ]] || return 1; confirm '修改默认出站?' && edit --arg t "$t" '.route.final=$t'; }
# Parse supported share URLs from stdin. Credentials are not command arguments.
parse_share_link(){
 python3 -c '
import sys,json,re,base64,uuid
from urllib.parse import urlsplit,parse_qs,unquote
class Invalid(Exception): pass
def check(ok,msg):
 if not ok: raise Invalid(msg)
def b64(s):
 return base64.b64decode(s+"="*(-len(s)%4),altchars=b"-_",validate=True)
def boolean(s):
 check(s.lower() in ("0","1","true","false"),"布尔参数无效")
 return s.lower() in ("1","true")
def parse(raw,tag):
 raw=raw.strip()
 check(0<len(raw)<=16384 and not re.search(r"\s",raw),"请输入单条完整分享链接")
 scheme,sep,body=raw.partition("://")
 scheme=scheme.lower()
 check(sep and scheme in ("vless","anytls","hy2","hysteria2","ss","trojan","tuic","socks5","http"),"不支持的分享链接协议")
 if scheme=="ss" and "@" not in body.split("#",1)[0].split("?",1)[0]:
  check("?" not in body.split("#",1)[0],"旧式 SS 链接不支持扩展参数")
  raw="ss://"+b64(unquote(body.split("#",1)[0])).decode()
 x=urlsplit(raw)
 q=parse_qs(x.query,keep_blank_values=True,strict_parsing=True)
 check(all(len(v)==1 for v in q.values()),"查询参数重复")
 def g(k,d=""): return q.get(k,[d])[0]
 def only(keys):
  # Ignore display metadata, not transport or security settings.
  unknown=set(q)-set(keys.split())-{"name","remarks","remark","ps","group","tag"}
  if unknown:
   safe=[k if re.fullmatch(r"[A-Za-z0-9_.-]{1,48}",k) else "[非标准参数名]" for k in sorted(unknown)]
   raise Invalid("暂不支持的扩展参数："+", ".join(safe))
 host=x.hostname; port=x.port
 check(host and port and 1<=port<=65535 and not any(c in host for c in "/\\\x00"),"服务器地址或端口无效")
 check(x.path in ("","/"),"不支持此链接路径")
 user=unquote(x.username or "")
 pw=user+(":"+unquote(x.password) if x.password is not None else "")
 o={"type":{"hy2":"hysteria2","ss":"shadowsocks","socks5":"socks"}.get(scheme,scheme),"tag":tag,"server":host,"server_port":port,"domain_resolver":{"server":"local-dns","strategy":"ipv4_only"}}
 def tls():
  sni=g("sni"); peer=g("peer")
  check(not(sni and peer and sni!=peer),"SNI 参数冲突")
  t={"enabled":True,"server_name":sni or peer or host}
  flags=[boolean(g(k)) for k in ("insecure","allowInsecure") if g(k)]
  check(not flags or all(v==flags[0] for v in flags),"证书校验参数冲突")
  if flags: t["insecure"]=flags[0]
  pins=[b64(g(k)) for k in ("pinSHA256","certificate_public_key_sha256") if g(k)]
  if pins:
   check(all(len(p)==32 and p==pins[0] for p in pins),"公钥指纹格式无效或冲突")
   t["certificate_public_key_sha256"]=[base64.b64encode(pins[0]).decode()]
  if g("alpn"): t["alpn"]=g("alpn").split(",")
  return t
 if scheme=="vless":
  only("encryption security type flow sni peer fp pbk sid spx headerType alpn insecure allowInsecure host path pinSHA256 certificate_public_key_sha256")
  check(x.password is None,"VLESS 用户信息无效")
  o["uuid"]=str(uuid.UUID(user))
  check(g("encryption","none")=="none","不支持 VLESS 加密扩展")
  transport=g("type","tcp") or "tcp"
  check(transport in ("tcp","raw","ws","grpc"),"不支持的 VLESS 传输类型")
  check(g("headerType","none") in ("","none"),"不支持 HTTP 伪装")
  if transport=="ws":
   check(g("flow")=="","WebSocket 不支持 Vision Flow")
   o["transport"]={"type":"ws","path":g("path") or "/"}
   if g("host"): o["transport"]["headers"]={"Host":g("host")}
  elif transport=="grpc":
   raise Invalid("gRPC 暂未支持，请使用原生 JSON 或其他传输方式")
  else:
   check(not g("host") and g("path") in ("","/"),"TCP 链接包含非空 Host/Path")
  check(g("flow") in ("","xtls-rprx-vision"),"不支持的 Flow")
  if g("flow"): o["flow"]=g("flow")
  sec=g("security","none")
  check(sec in ("reality","tls"),"仅支持 VLESS REALITY 或 TLS")
  t=tls()
  check(not t.get("insecure"),"VLESS 不允许关闭证书验证")
  if sec=="reality":
   check(transport in ("tcp","raw"),"REALITY 仅支持 TCP/RAW 导入")
   pbk=g("pbk"); sid=g("sid")
   check(bool(re.fullmatch(r"[A-Za-z0-9_-]{43}",pbk)) and len(b64(pbk))==32,"REALITY 公钥无效")
   check(bool(re.fullmatch(r"(?:[0-9A-Fa-f]{2}){0,8}",sid)),"REALITY Short ID 无效")
   check(g("spx") in ("","/"),"不支持自定义 spiderX")
   t["utls"]={"enabled":True,"fingerprint":g("fp") or "chrome"}
   t["reality"]={"enabled":True,"public_key":pbk,"short_id":sid}
  else:
   check(not any(g(k) for k in ("pbk","sid","spx")),"TLS 链接包含 REALITY 参数")
   if g("fp"): t["utls"]={"enabled":True,"fingerprint":g("fp")}
  o["tls"]=t
 elif scheme in ("trojan","tuic"):
  only("sni peer insecure allowInsecure pinSHA256 certificate_public_key_sha256 alpn security type congestion_control congestionControl udp_relay_mode")
  check(g("security") in ("","tls"),"仅支持 TLS")
  check(g("type") in (("","tcp","raw") if scheme=="trojan" else ("","udp","quic")),"传输类型不支持")
  o["tls"]=tls()
  if scheme=="trojan":
   check(pw,"缺少密码")
   check(not any(g(k) for k in ("congestion_control","congestionControl","udp_relay_mode")),"Trojan 不支持 TUIC 参数")
   o["password"]=pw
  else:
   check(x.password is not None and unquote(x.password),"TUIC 缺少密码")
   o["uuid"]=str(uuid.UUID(user)); o["password"]=unquote(x.password)
   cc=g("congestion_control") or g("congestionControl")
   check(not(g("congestion_control") and g("congestionControl") and g("congestion_control")!=g("congestionControl")),"拥塞控制参数冲突")
   if cc:
    check(cc in ("bbr","cubic","new_reno"),"不支持的拥塞控制")
    o["congestion_control"]=cc
   if g("udp_relay_mode"):
    check(g("udp_relay_mode") in ("native","quic"),"不支持的 UDP 转发模式")
    o["udp_relay_mode"]=g("udp_relay_mode")
 elif scheme in ("socks5","http"):
  only("")
  check(user and x.password is not None and unquote(x.password),"需要用户名和密码")
  o.update(username=user,password=unquote(x.password))
  if scheme=="socks5": o["version"]="5"
 elif scheme in ("anytls","hy2","hysteria2"):
  only("sni peer insecure allowInsecure pinSHA256 certificate_public_key_sha256 alpn obfs obfs-password fp type security headerType")
  check(pw,"缺少节点密码")
  check(g("security").lower() in ("","tls"),"AnyTLS/Hysteria2 仅支持 TLS 安全类型")
  check(g("headerType").lower() in ("","none"),"不支持非 none 的 headerType")
  check(g("type").lower() in (("","tcp","raw") if scheme=="anytls" else ("","udp")),"不支持此协议传输类型")
  o.update(password=pw,tls=tls())
  if g("fp"):
   check(scheme=="anytls","Hysteria2 不支持 uTLS 指纹")
   o["tls"]["utls"]={"enabled":True,"fingerprint":g("fp")}
  if scheme=="anytls":
   check(not g("obfs") and not g("obfs-password"),"AnyTLS 不支持此混淆")
  elif g("obfs"):
   check(g("obfs")=="salamander" and g("obfs-password"),"仅支持带密码的 Salamander 混淆")
   o["obfs"]={"type":"salamander","password":g("obfs-password")}
  else: check(not g("obfs-password"),"缺少混淆类型")
 else:
  only("")
  auth=pw if ":" in pw else b64(pw).decode()
  method,sep,key=auth.partition(":")
  check(sep and key,"SS 认证信息无效")
  check(method in ("2022-blake3-aes-128-gcm","2022-blake3-aes-256-gcm","2022-blake3-chacha20-poly1305","aes-128-gcm","aes-192-gcm","aes-256-gcm","chacha20-ietf-poly1305","xchacha20-ietf-poly1305"),"不支持此 SS 加密算法")
  if method.startswith("2022-"):
   n=16 if method=="2022-blake3-aes-128-gcm" else 32
   check(all(len(b64(k))==n for k in key.split(":")),"SS2022 密钥长度无效")
  o.update(method=method,password=key)
 return o
try:
 print(json.dumps(parse(sys.stdin.read(),sys.argv[1]),ensure_ascii=False))
except Invalid as e:
 print("导入失败："+str(e),file=sys.stderr); sys.exit(1)
except Exception:
 print("导入失败：链接格式或参数无效",file=sys.stderr); sys.exit(1)
' "$1"
}
proxy_import() (
 w=""
 local link t exp pin choice
 [[ -s $C ]] || { err '请先初始化'; exit 1; }
 need python3 jq curl sing-box || exit 1
 w=$(mktemp -d) || exit 1; trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 t=$(ask '新出站唯一标签' relay-import) || exit 1
 [[ $t =~ ^[A-Za-z0-9_.-]+$ && $t != direct && $t != reject ]] || { err '标签无效'; exit 1; }
 jq -e --arg t "$t" 'any(.outbounds[];.tag==$t)' "$C" >/dev/null && { err '标签重复'; exit 1; }
 read -rs -p "$(ui_prompt '粘贴单条分享链接（不回显）: ')" link || exit 1
 echo
 printf '%s' "$link" | parse_share_link "$t" > "$w/o" || exit 1
 unset link
 if jq -e '(.type=="anytls" or .type=="hysteria2" or .type=="trojan" or .type=="tuic" or (.type=="vless" and .tls.reality.enabled!=true))' "$w/o" >/dev/null; then
  pin=$(ask 'TLS SPKI SHA256 Base64（可选，回车保留链接设置）' '') || exit 1
  if [[ -n $pin ]]; then
   [[ $pin =~ ^[A-Za-z0-9+/]{43}=$ ]] || { err '指纹格式不正确'; exit 1; }
   jq --arg pin "$pin" '.tls.certificate_public_key_sha256=[$pin]|.tls.insecure=false' "$w/o" > "$w/next" && mv "$w/next" "$w/o" || exit 1
  fi
 fi
 if jq -e '.tls.insecure==true' "$w/o" >/dev/null; then
  confirm '警告：链接关闭证书验证，存在中间人风险，仍继续?' || exit 0
 fi
 msg OK '链接解析成功（隐藏认证信息）'
 jq 'del(.password,.uuid,.obfs.password,.psk,.userkey)' "$w/o" || exit 1
 proxy_resolver "$w/o" "$w/resolved" || exit 1
 jq --slurpfile o "$w/resolved" '.outbounds += $o' "$C" > "$w/full" || exit 1
 check "$w/full" || { err '完整配置校验失败，未修改正式配置'; exit 1; }
 msg OK '完整配置校验通过'
 exp=$(ask '预期出口 IP（回车仅验证连通性）' '') || exit 1
 if ! probe "$w/resolved" "$exp"; then
  echo '测试失败，可保留为未验证备用节点，不切换默认出口或分流规则。'
  read -rp "$(ui_prompt '仍要保存请输入 SAVE：')" choice || exit 1
  [[ $choice == SAVE ]] || exit 0
 fi
 confirm '添加出站配置（将重启 sing-box）?' || exit 0
 jq -e --arg t "$t" 'any(.outbounds[];.tag==$t)' "$C" >/dev/null && { err '标签已存在'; exit 1; }
 edit --slurpfile o "$w/resolved" '.outbounds += $o'
)
# Export native JSON without losing protocol-specific settings. Never overwrite a file.
# Build a candidate URI; verify it with the importer before exporting.
outbound_share_candidate(){
 python3 -c '
import sys,json,base64,ipaddress
from urllib.parse import quote,urlencode
try:
 o=json.load(sys.stdin); t=o["type"]; host=o["server"]; port=o["server_port"]
 if ":" in host: host="["+str(ipaddress.IPv6Address(host))+"]"
 tag=quote(o["tag"],safe="")
 q={}
 if t=="shadowsocks":
  auth=base64.urlsafe_b64encode((o["method"]+":"+o["password"]).encode()).decode().rstrip("=")
  scheme="ss"
 elif t in ("vless","anytls","hysteria2","trojan","tuic"):
  tls=o["tls"]
  if not tls.get("enabled"): raise ValueError()
  if tls.get("server_name"): q["sni"]=tls["server_name"]
  if "insecure" in tls: q["insecure"]=int(tls["insecure"])
  if tls.get("alpn"): q["alpn"]=",".join(tls["alpn"])
  pins=tls.get("certificate_public_key_sha256",[])
  if pins:
   if len(pins)!=1: raise ValueError()
   q["certificate_public_key_sha256"]=pins[0]
  if t=="vless":
   auth=quote(o["uuid"],safe=""); scheme="vless"
   q.update(encryption="none",type="tcp",security="tls")
   tr=o.get("transport") or {}
   if tr.get("type")=="ws":
    q["type"]="ws"; q["path"]=tr.get("path","/")
    if tr.get("headers",{}).get("Host"): q["host"]=tr["headers"]["Host"]
   if o.get("flow"): q["flow"]=o["flow"]
   utls=tls.get("utls",{})
   if utls.get("enabled"): q["fp"]=utls.get("fingerprint","chrome")
   r=tls.get("reality",{})
   if r.get("enabled"):
    q.update(security="reality",pbk=r["public_key"],sid=r.get("short_id",""),fp=utls.get("fingerprint","chrome"))
  else:
   auth=quote(o["password"],safe=""); scheme=t
   if t=="tuic":
    auth=quote(o["uuid"],safe="")+":"+auth
    for k in ("congestion_control","udp_relay_mode"):
     if k in o: q[k]=o[k]
   if t=="hysteria2" and o.get("obfs"):
    q["obfs"]=o["obfs"]["type"]; q["obfs-password"]=o["obfs"]["password"]
 elif t in ("socks","http"):
  if t=="socks" and o.get("version","5")!="5": raise ValueError()
  scheme="socks5" if t=="socks" else "http"
  auth=quote(o["username"],safe="")+":"+quote(o["password"],safe="")
 else: raise ValueError()
 print(scheme+"://"+auth+"@"+host+":"+str(port)+("?" + urlencode(q) if q else "")+"#"+tag)
except Exception: sys.exit(1)
'
}
# Ignore only well-defined equivalent defaults; all other fields must survive.
outbound_share_equivalent(){
 jq -e -s '
 def norm:
  (if .type=="vless" and .flow=="" then del(.flow) else . end)
  | (if .type=="vless" and .transport=={"type":"tcp"} then del(.transport) else . end)
  | (if .tls.insecure==false then del(.tls.insecure) else . end)
  | (if .tls.alpn==[] then del(.tls.alpn) else . end)
  | (if .tls.certificate_public_key_sha256==[] then del(.tls.certificate_public_key_sha256) else . end)
  | (if .tls.server_name==null or .tls.server_name=="" then
       if .tls.enabled==true then .tls.server_name=.server else . end
     else . end);
 length==2 and ((.[0]|norm)==(.[1]|norm))
 ' "$1" "$2" >/dev/null
}
proxy_export() (
 local scope tag prefix w link n links=0 fallback=0
 [[ -s $C ]] || { err '请先安装服务'; exit 1; }
 need jq python3 || exit 1
 scope=$(ask '导出范围 single/all' single) || exit 1
 w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT
 case $scope in
 single)
  tag=$(choose_existing '导出出站' '' "$(proxy_list)") || exit 1
  jq -e --arg t "$tag" '[.outbounds[]|select(.tag==$t)]|select(length==1)' "$C" > "$w/selected" || { err '出站不存在或标签不唯一'; exit 1; };;
 all) jq -e '.outbounds|select(type=="array" and length>0)' "$C" > "$w/selected" || exit 1;;
 *) err '无效范围'; exit 1;;
 esac
 : > "$w/links.txt"; : > "$w/fallback.ndjson"
 n=$(jq 'length' "$w/selected") || exit 1
 for ((i=0;i<n;i++)); do
  jq --argjson i "$i" '.[$i]' "$w/selected" > "$w/node" || exit 1
  tag=$(jq -er '.tag' "$w/node") || exit 1
  if link=$(outbound_share_candidate < "$w/node") &&
    printf '%s' "$link" | parse_share_link "$tag" > "$w/parsed" 2>/dev/null &&
    outbound_share_equivalent "$w/node" "$w/parsed"; then
   printf '%s\n' "$link" >> "$w/links.txt"; ((links+=1))
   printf '%s: 分享链接\n' "$tag"
  else
   jq -c . "$w/node" >> "$w/fallback.ndjson" || exit 1; ((fallback+=1))
   printf '%s: 原生 JSON（协议或参数无法无损转换）\n' "$tag"
  fi
 done
 unset link
 jq -s '{outbounds:.}' "$w/fallback.ndjson" > "$w/fallback.json" || exit 1
 printf '分享链接: %s  JSON 回退: %s\n' "$links" "$fallback"
 echo '导出包含完整认证信息，请勿公开。'
 prefix=$(ask '导出路径前缀（不带扩展名）' "/root/sb-outbounds-$(date +%Y%m%d-%H%M%S)") || exit 1
 [[ -n $prefix ]] || exit 1
 confirm '确认导出敏感配置到文件?' || exit 0
 # Exclusive creation; on failure remove only files created by this invocation.
 python3 - "$prefix" "$w" "$links" "$fallback" <<'PYEXPORT'
import sys,os
prefix,w,links,fallback=sys.argv[1:]
items=[]
if int(links): items.append((w+"/links.txt",prefix+".txt"))
if int(fallback): items.append((w+"/fallback.json",prefix+".json"))
created=[]
try:
 for src,dst in items:
  fd=os.open(dst,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
  created.append(dst)
  with os.fdopen(fd,"wb") as f,open(src,"rb") as r: f.write(r.read())
except OSError:
 for p in created:
  try: os.unlink(p)
  except OSError: pass
 print("导出失败：文件已存在或路径不可写",file=sys.stderr); sys.exit(1)
for p in created: print("已导出："+p)
PYEXPORT
 [[ $? == 0 ]] || exit 1
 if ((links)) && confirm '在终端显示分享链接（包含认证信息）?'; then cat "$w/links.txt"; fi
)
# Full removal of the managed proxy stack. Keep unrelated/shared OS components.
purge_service_package(){
 local pkg=$1 plan name
 dpkg-query -W "$pkg" >/dev/null 2>&1 || return 0
 plan=$(LC_ALL=C apt-get -s purge "$pkg") || return 1
 while read -r name; do
  [[ -z $name || $name == "$pkg" || $name == "$pkg":* ]] || { err "卸载 $pkg 将影响其他软件包 $name，拒绝自动卸载"; return 1; }
 done < <(awk '/^(Remv|Purg) /{print $2}' <<< "$plan")
 apt-get -y purge "$pkg"
}
stop_managed_unit(){
 local unit=$1 load
 load=$(systemctl show -p LoadState --value "$unit" 2>/dev/null) || :
 if [[ $load == not-found || -z $load ]]; then
  if systemctl is-active --quiet "$unit"; then systemctl stop "$unit" || return 1; fi
  return 0
 fi
 systemctl stop "$unit" || return 1
 systemctl disable "$unit" || return 1
 ! systemctl is-active --quiet "$unit"
}
uninstall_service(){
 local answer pkg old q p owner cloud_owned=0 keep_cloud=0
 local -a leftovers=()
 need systemctl dpkg-query apt-get sysctl pgrep || return 1
 [[ -d /run/systemd/system ]] && systemctl show -p Version --value >/dev/null 2>&1 || { err 'systemd 不可用，无法安全停止服务'; return 1; }
 echo '彻底卸载将停止 sing-box 和 sb-argo，删除核心、节点、证书、规则、缓存、管理器及其备份。'
 echo '删除 /root/sb-backups 和默认路径的节点/规则导出文件；无法恢复。请先另行保存需要的数据。'
 echo '恢复本工具保存的 BBR 参数，移除本工具的 journald 限额。共用系统依赖及其他应用不强制删除。'
 echo 'Cloudflare 云端 Tunnel/DNS 不会删除。若 SSH 依赖代理或隧道，请先切换至独立连接。'
 read -r -p "$(ui_prompt '确认彻底卸载请输入 PURGE：')" answer || return 2
 [[ $answer == PURGE ]] || { echo '已取消卸载'; return 2; }
 [[ -f /etc/apt/sources.list.d/sb-cloudflared.list || -f /var/lib/sb-manager/cloudflared-installed ]] && cloud_owned=1
 sec_remove purge || return 1
 stop_managed_unit sb-argo.service && stop_managed_unit sing-box.service || { err '停止服务失败，未继续删除'; return 1; }
 # Do not remove a connector used by another service or manually running process.
 if command -v cloudflared >/dev/null || dpkg-query -W cloudflared >/dev/null 2>&1; then
  if pgrep -x cloudflared >/dev/null 2>&1 ||
    systemctl list-unit-files --no-legend 'cloudflared*.service' 2>/dev/null | grep -q '^cloudflared' ||
    [[ -e /etc/cloudflared || -e /root/.cloudflared ]]; then
   keep_cloud=1
  elif (( ! cloud_owned )); then
   if ! confirm '检测到来源不明的 cloudflared，确认仅供本管理器使用并卸载?'; then keep_cloud=1; fi
  fi
  if (( ! keep_cloud )); then
   purge_service_package cloudflared || return 1
   if command -v cloudflared >/dev/null; then
    p=$(command -v cloudflared)
    if [[ $p == /usr/local/bin/cloudflared || $p == /usr/bin/cloudflared ]]; then
     if ! dpkg-query -S "$p" >/dev/null 2>&1; then rm -f -- "$p" || return 1; fi
    fi
   fi
  fi
 fi
 for pkg in sing-box sing-box-beta sing-box-alpha; do purge_service_package "$pkg" || return 1; done
 # Official package purge removes packaged files; clean known manual installations too.
 for p in /usr/local/bin/sing-box /usr/bin/sing-box /etc/systemd/system/sing-box.service /usr/lib/systemd/system/sing-box.service /lib/systemd/system/sing-box.service; do
  if [[ -e $p || -L $p ]]; then
   if dpkg-query -S "$p" >/dev/null 2>&1; then leftovers+=("$p (其他软件包所有)"); else rm -f -- "$p" || return 1; fi
  fi
 done
 if [[ -e $IPV6_STATE ]]; then ipv6_restore purge || return 1; elif [[ -e $IPV6_CONF ]]; then echo "IPv6 配置来源不明，保留 $IPV6_CONF，请手动处理"; fi
 if [[ -e $BBR_CONF || -e $BBR_STATE ]]; then
  if [[ -s $BBR_STATE ]]; then
   { read -r old; read -r q; } < "$BBR_STATE"
   [[ $old =~ ^[A-Za-z0-9_]+$ && $q =~ ^[A-Za-z0-9_]+$ ]] || { err 'BBR 原值记录无效，请手动恢复后重试'; return 1; }
   sysctl -w "net.ipv4.tcp_congestion_control=$old" "net.core.default_qdisc=$q" || { err 'BBR 恢复失败，保留记录，请处理后重试'; return 1; }
  else echo '未找到 BBR 原值记录，仅移除持久化文件；当前内核运行值需手动检查。'; fi
  rm -f -- "$BBR_CONF" "$BBR_STATE" || return 1
 fi
 if [[ -f /etc/systemd/journald.conf.d/90-sb.conf ]]; then
  rm -f /etc/systemd/journald.conf.d/90-sb.conf || return 1
  systemctl restart systemd-journald || { err 'journald 重新加载失败'; return 1; }
 fi
 # Time sync is a system service, not proxy-exclusive. Remove only if ownership is known
 # and the operator explicitly agrees, or explicitly confirms an older untracked install.
 if dpkg-query -W -f='${db:Status-Status}' systemd-timesyncd 2>/dev/null | grep -qx installed; then
  if [[ -f /var/lib/sb-manager/timesyncd-installed ]]; then
   if confirm '本工具曾安装 systemd-timesyncd，是否一并卸载（影响全系统时间同步）?'; then
    stop_managed_unit systemd-timesyncd.service && purge_service_package systemd-timesyncd || return 1
   fi
  else
   echo 'systemd-timesyncd 来源未记录，默认保留。'
   if confirm '确认时间同步服务仅由本工具安装且不再需要，是否卸载?'; then
    stop_managed_unit systemd-timesyncd.service && purge_service_package systemd-timesyncd || return 1
   fi
  fi
 fi
 rm -f -- "$ARGO_UNIT" "$ARGO_NET" || return 1
 rmdir "$ARGO_DROP" 2>/dev/null || :
 if (( ! keep_cloud )); then rm -f -- /etc/apt/sources.list.d/sb-cloudflared.list || return 1; fi
 # Do not remove a signing key still referenced by another repository.
 if ! grep -RqsF /usr/share/keyrings/sb-cloudflare.gpg /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null; then
  rm -f /usr/share/keyrings/sb-cloudflare.gpg || return 1
 fi
 if [[ -e /etc/systemd/system/sb-cert-renew.timer ]]; then
  systemctl disable --now sb-cert-renew.timer || return 1
  systemctl stop sb-cert-renew.service || return 1
  rm -f /etc/systemd/system/sb-cert-renew.timer /etc/systemd/system/sb-cert-renew.service || return 1
  systemctl daemon-reload || return 1
 fi
 rm -rf --one-file-system -- /etc/sing-box /var/lib/sing-box /var/cache/sing-box /var/log/sing-box /etc/sb-argo /var/lib/sb-manager /etc/systemd/system/sing-box.service.d /root/sb-backups || return 1
 # Only remove files matching the manager's default generated names.
 for p in /root/sb-outbounds-*.txt /root/sb-outbounds-*.json /root/sb-routing-*.json /usr/local/bin/sb.bak.*; do
  [[ -f $p || -L $p ]] || continue
  rm -f -- "$p" || return 1
 done
 systemctl daemon-reload || return 1
 systemctl reset-failed sing-box.service sb-argo.service 2>/dev/null || :
 if systemctl is-active --quiet sing-box.service || systemctl is-active --quiet sb-argo.service; then err '服务仍在运行，保留管理器供排查'; return 1; fi
 hash -r
 if command -v sing-box >/dev/null; then leftovers+=("$(command -v sing-box) (未识别的核心路径)"); fi
 if ((keep_cloud)); then echo '检测到其他用途或来源不明的 cloudflared，已保留。'; fi
 if ((${#leftovers[@]} > 0)); then printf '未自动清除：%s\n' "${leftovers[@]}"; err '请检查残留项后重试；管理器已保留'; return 1; fi
 rm -f -- /usr/local/bin/sb || return 1
 hash -r
 msg OK '本工具管理的代理服务和已知配置已卸载；共用组件、系统日志及云端资源不强制清除。'
}
uninstall_manager(){ uninstall_service; }
uninstall_manager_cli(){
 local rc=0
 uninstall_service || rc=$?
 [[ $rc == 2 ]] && return 0
 return "$rc"
}
show_help(){
 cat <<HELP
sing-box Manager v$VERSION
用法：sb [命令] [参数]
      sb [菜单编号]
      sb -h | --help
      sb -v | --version

不带参数：打开交互式菜单。
除帮助和版本查询外，管理命令需要 root 权限。

安装及更新
  install-manager        安装当前脚本到 /usr/local/bin/sb
  self-update            从 GitHub 更新管理器（不更新核心）
  uninstall-service      彻底卸载代理服务及管理器（删除配置和备份）
  uninstall-manager      同上（兼容旧命令，行为已变更）
  update                 安装/更新 sing-box 核心
  init / install-service / inbounds
                         安装服务及入站管理菜单
  init-standalone        独立代理初始化
  init-entry             入口初始化（旧别名 init-hk）
  init-landing           落地初始化（旧别名 init-tw）
  add-inbound [协议]     添加入站（交互选择）
  delete-inbound         删除指定入站
  add-snell              Snell 入站快捷入口
  注意：已有服务重新初始化需输入 REINIT 并最终确认，旧节点凭据及分流可能失效。

服务及节点
  start | stop | restart | status
                         启动、停止、重启、查看状态
  logs                   实时服务日志
  info                   仅查看入站信息及客户端链接
  port                   修改入站监听端口
  outbounds              出站管理菜单
  change-relay           修改中转出站
  import-node            导入分享链接（别名 import-outbound）
  export-outbound        优先导出分享链接，不可无损转换则导出 JSON
  relay [出口IP]         测试中转
  test-outbound 标签 [出口IP]
                         测试指定出站
  test                   REALITY 本机测试

分流及维护
  rules                  分流规则管理
  test-route             域名分流测试
  fix-rules              修复规则下载
  monitor [类别]         综合监控菜单，或直接筛选 all/anytls/hysteria2/reality/argo/ai/crypto/tiktok/relay-client
  diagnose               综合诊断
  fix-perm               修复文件权限
  backup | restore       备份 / 恢复配置 JSON
  disk | clean           磁盘检查 / 清理
  bbr                    BBR 管理
  public-address         自动检测或设置公网连接地址
  env                    系统环境检测
  argo                   固定 Argo 隧道管理
  argo-stability         Argo 稳定性诊断
  dns                    DNS 与 IPv6 管理（含系统级 IPv6 启停）
  cert                   TLS 证书管理
  security               REALITY 安全防护管理
  01-39                  保留 v2.2 旧数字 CLI 映射（与新版交互菜单不同）
  menu [01-20]           打开新版主菜单或按新版编号执行（推荐使用文字命令）
  99                     彻底卸载服务
  部分维护功能仅提供数字菜单入口。

示例：
  sb add-inbound snell
  sb test-outbound relay-jp
  sb export-outbound
  sb self-update
HELP
}
# UDP test through an isolated sing-box SOCKS5 UDP ASSOCIATE session.
# DNS transaction validation includes random ID, response flag and question.
proxy_udp_test() (
 w=''; pid=''
 local tag=$1 p rc count=${2:-3} mode=${3:-new}
 case $mode in new|reuse|both) ;; *) err '模式必须为 new / reuse / both'; exit 1;; esac
 [[ $count =~ ^[0-9]{1,2}$ ]] && ((10#$count>=1 && 10#$count<=20)) || { err '测试次数必须为1–20'; exit 1; }
 count=$((10#$count))
 need jq python3 sing-box ss || exit 1
 w=$(mktemp -d) || exit 1
 trap '[[ -z ${pid:-} ]] || { kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; }; [[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 trap 'exit 130' INT; trap 'exit 143' TERM
 jq -e --arg t "$tag" '.outbounds[]|select(.tag==$t)' "$C" > "$w/o" || exit 1
 if jq -e 'has("detour")' "$w/o" >/dev/null; then err '链式出站暂不支持独立 UDP 测试'; exit 1; fi
 if jq -e '.type=="http" or .network=="tcp"' "$w/o" >/dev/null; then echo '[SKIP] 出站仅支持 TCP 或配置限制为 TCP'; exit 2; fi
 p=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])') || exit 1
 jq -n --slurpfile o "$w/o" --argjson p "$p" '{log:{level:"info"},dns:{servers:[{type:"local",tag:"local-dns"}],final:"local-dns"},inbounds:[{type:"socks",tag:"udp-test",listen:"127.0.0.1",listen_port:$p}],outbounds:[($o[0]|if .server then .domain_resolver={server:"local-dns",strategy:"ipv4_only"} else . end)],route:{default_domain_resolver:"local-dns",final:$o[0].tag}}' > "$w/config.json" || exit 1
 check "$w/config.json" || exit 1
 sing-box run -D "$w" -c "$w/config.json" > "$w/log" 2>&1 & pid=$!
 sleep 2; kill -0 "$pid" 2>/dev/null || { err '临时核心启动失败'; exit 1; }
 local report_color=0 report_width
 ui_color && report_color=1
 report_width=$(ui_width)
 ui_menu_title 'UDP 转发测试报告'
 python3 - "$p" "$count" "$mode" "$tag" "$report_color" "$report_width" <<'PYUDP'
import socket,struct,secrets,sys,time
def exact(s,n):
 data=b""
 while len(data)<n:
  part=s.recv(n-len(data))
  if not part: raise OSError("SOCKS control connection closed")
  data+=part
 return data
from contextlib import contextmanager
import statistics,math
@contextmanager
def session():
 with socket.create_connection(("127.0.0.1",int(sys.argv[1])),timeout=5) as c:
  c.settimeout(8); c.sendall(b"\x05\x01\x00")
  if exact(c,2)!=b"\x05\x00": raise ValueError("SOCKS authentication failed")
  with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as u:
   u.bind(("127.0.0.1",0))
   c.sendall(b"\x05\x03\x00\x01"+socket.inet_aton("127.0.0.1")+struct.pack("!H",u.getsockname()[1]))
   v,r,z,a=exact(c,4)
   if (v,r,z)!=(5,0,0): raise ValueError("UDP ASSOCIATE failed")
   if a==1: h=socket.inet_ntoa(exact(c,4))
   elif a==3: h=exact(c,exact(c,1)[0]).decode()
   elif a==4: h=socket.inet_ntop(socket.AF_INET6,exact(c,16))
   else: raise ValueError("Invalid relay address")
   port=struct.unpack("!H",exact(c,2))[0]
   if h=="0.0.0.0": h="127.0.0.1"
   if h!="127.0.0.1": raise ValueError("Unexpected non-loopback UDP relay")
   u.connect((h,port))
   yield u
def probe(u,dst):
 ident=secrets.randbelow(65536)
 question=b"\x07example\x03com\x00\x00\x01\x00\x01"
 query=struct.pack("!6H",ident,0x0100,1,0,0,0)+question
 start=time.monotonic(); deadline=start+8
 u.send(b"\x00\x00\x00\x01"+socket.inet_aton(dst)+b"\x00\x35"+query)
 while True:
  remaining=deadline-time.monotonic()
  if remaining<=0: raise TimeoutError("DNS response deadline")
  u.settimeout(remaining);data=u.recv(65535)
  if len(data)<22 or data[:4]!=b"\x00\x00\x00\x01" or data[4:8]!=socket.inet_aton(dst) or data[8:10]!=b"\x00\x35": continue
  payload=data[10:]; rid,flags,qd,an,_,_=struct.unpack("!6H",payload[:12])
  if rid!=ident: continue
  if not flags&0x8000 or flags&15 or qd!=1 or an<1 or payload[12:12+len(question)]!=question: raise ValueError("DNS response validation failed")
  return 1000*(time.monotonic()-start)
count=int(sys.argv[2]); mode=sys.argv[3]; total=0
modes=("new","reuse") if mode=="both" else (mode,)
errors=(OSError,ValueError,struct.error)
color=sys.argv[5]=="1"
width=max(1,min(100,int(sys.argv[6])))
tag="".join(ch if ch.isprintable() else "?" for ch in sys.argv[4])
def paint(s,c):
 return "\033["+c+"m"+s+"\033[0m" if color else s
def line():
 print(paint("-"*width,"36"),flush=True)
def field(label,value,c=""):
 print("  "+label+"： "+(paint(value,c) if c else value),flush=True)
def status(ok):
 return paint("[PASS]" if ok else "[FAIL]","1;32" if ok else "1;31")
names={"new":"新建会话","reuse":"复用会话","both":"会话对比"}
targets={"1.1.1.1":"Cloudflare","8.8.8.8":"Google"}
results={}
field("出站节点",tag)
field("测试模式",names[mode])
field("每个目标测试次数",str(count))
for kind in modes:
 line()
 print(paint("◆ "+kind.upper()+" — "+names[kind],"1;36"),flush=True)
 for dst in ("1.1.1.1","8.8.8.8"):
  line()
  print(paint("  DNS："+targets[dst]+"  "+dst+":53","1;34"),flush=True)
  samples=[]; previous=None; diffs=[]
  def sample(i,u=None):
   global previous
   try:
    if u is None:
     with session() as sock: ms=probe(sock,dst)
    else: ms=probe(u,dst)
    samples.append(ms)
    if previous is not None: diffs.append(abs(ms-previous))
    previous=ms
    print(f"  {status(True)}  第 {i+1:02d}/{count:02d} 次    {ms:8.1f} ms",flush=True)
   except errors as e:
    previous=None
    print(f"  {status(False)}  第 {i+1:02d}/{count:02d} 次    {e}",flush=True)
   if i+1<count: time.sleep(0.2)
  if kind=="reuse":
   try:
    with session() as sock:
     for i in range(count): sample(i,sock)
   except errors as e: print(f"  {status(False)}  会话建立失败：{e}",flush=True)
  else:
   for i in range(count): sample(i)
  total+=len(samples)
  print(paint("  ◆ 统计结果","1;36"),flush=True)
  field("成功次数",f"{len(samples)}/{count}","1;32" if len(samples)==count else "1;31")
  field("失败率",f"{(count-len(samples))*100/count:.1f}%","1;32" if len(samples)==count else "1;31")
  avg=statistics.mean(samples) if samples else None
  results[kind,dst]=(len(samples),avg)
  if samples:
   p95=sorted(samples)[math.ceil(.95*len(samples))-1]
   for label,value in (("最低延迟",min(samples)),("平均延迟",avg),("最高延迟",max(samples)),("中位延迟",statistics.median(samples)),("P95 延迟",p95)):
    field(label,f"{value:.1f} ms")
   field("RTT 波动",f"{statistics.mean(diffs):.1f} ms" if diffs else "N/A")
  else:
   field("延迟统计","无有效样本")
expected=2*count*len(modes)
line()
print(paint("◆ 测试汇总","1;36"),flush=True)
if mode=="both":
 for dst in targets:
  field("DNS",targets[dst]+" "+dst)
  for kind in modes:
   n,avg=results[kind,dst]
   field(names[kind],f"{n}/{count}  |  平均 "+(f"{avg:.1f} ms" if avg is not None else "N/A"))
  a=results["new",dst][1]; b=results["reuse",dst][1]
  if a is not None and b is not None and all(results[k,dst][0]==count for k in modes):
   field("平均延迟差",f"{b-a:+.1f} ms（复用 - 新建）")
line()
field("测试结果",status(total==expected)+f"  {total}/{expected}")
field("总失败率",f"{(expected-total)*100/expected:.1f}%")
print("  注：SOCKS 会话复用不保证远端 TLS 复用；不代表吞吐或出口 IP。",flush=True)
sys.exit(0 if total==expected else 1)
PYUDP
 rc=$?
 exit "$rc"
)
proxy_suite(){
 local t tcp=0 udp=0
 t=$(select_proxy) || return 1
 echo '==== TCP / HTTPS 出口测试 ===='
 proxy_test "$t" || tcp=$?
 echo '==== UDP DNS 转发测试 ===='
 proxy_udp_test "$t" || udp=$?
 printf 'TCP/HTTPS: %s | UDP DNS: %s\n' "$([[ $tcp == 0 ]] && echo PASS || echo FAIL)" "$(case $udp in 0) echo PASS;; 2) echo SKIP;; *) echo FAIL;; esac)"
 ((tcp==0 && (udp==0 || udp==2)))
}
manager_syntax(){
 bash -n "${BASH_SOURCE[0]}" && msg OK 'Bash 语法检查通过'
}
manager_core_check(){
 need sing-box || return 1
 sing-box version
 sing-box check -C /etc/sing-box && msg OK '核心配置检查通过（未启动或重启服务）'
}
manager_uri_test() (
 local uri tag
 local -a cases=(
 'vless://12345678-1234-4234-8234-123456789abc@example.com:443?security=tls&type=ws&path=%2Fws'
 'anytls://test@example.com:443?security=tls&headerType=none'
 'hysteria2://test@example.com:443?sni=example.com'
 'trojan://test@example.com:443?sni=example.com'
 'tuic://12345678-1234-4234-8234-123456789abc:test@example.com:443?congestion_control=bbr'
 'socks5://user:test@example.com:1080'
 'http://user:test@example.com:8080'
 )
 local fail=0
 for uri in "${cases[@]}"; do
  tag=${uri%%://*}
  if printf '%s' "$uri" | parse_share_link fixture | jq -e 'type=="object" and .tag=="fixture" and .server=="example.com"' >/dev/null; then echo "[PASS] $tag URI 解析"
  else echo "[FAIL] $tag URI 解析"; fail=1; fi
 done
 echo '仅验证分享链接解析；未验证第三方客户端或实际网络。'
 exit "$fail"
)
proxy_menu(){ local n t; [[ -s $C ]] || return 1; while true; do ui_menu_title '出站节点管理'; proxy_list; columns '01 查看出站详情|02 添加出站|03 修改出站|04 删除出站' '05 测试指定出站|06 设置默认出站|07 测试全部出站|08 分享链接导入|09 导出出站节点|10 中转测试|11 UDP 转发测试|12 协议综合测试|00 返回'; read -rp "$(ui_prompt '请选择操作：')" n || return; case $n in 1|01) t=$(select_proxy) && jq --arg t "$t" '.outbounds[]|select(.tag==$t)|del(.password,.obfs.password,.uuid,.psk,.userkey)' "$C";; 2|02) proxy_change add;; 3|03) proxy_change edit;; 4|04) proxy_delete;; 5|05) t=$(select_proxy) && proxy_test "$t";; 6|06) set_final;; 7|07) while IFS= read -r t; do echo "==== $t ===="; proxy_test "$t" || echo '[FAIL]'; done < <(jq -r '.outbounds[]|select(.type=="direct" or .type=="anytls" or .type=="hysteria2" or .type=="shadowsocks" or .type=="vless" or .type=="snell" or .type=="trojan" or .type=="tuic" or .type=="socks" or .type=="http")|.tag' "$C");; 8|08) proxy_import;; 9|09) proxy_export;; 10) relay;; 11) t=$(select_proxy) && { local samples; samples=$(ask '每个 DNS 测试次数（1–20）' 3) && { local udp_mode; udp_mode=$(choose_existing 'UDP 会话模式' new $'new\t每次新建\nreuse\t复用会话\nboth\t对比测试') && proxy_udp_test "$t" "$samples" "$udp_mode"; }; };; 12) proxy_suite;; 0|00) return;; esac; ui_pause || return; done; }
# Store disabled rules and mode snapshots outside the native config.
POLICY=/var/lib/sb-manager/sb-policy.json
policy_migrate(){
 local old=/etc/sing-box/sb-policy.json
 [[ -e $old ]] || return 0
 install -d -m 700 /var/lib/sb-manager || return 1
 if [[ -e $POLICY ]]; then
  if cmp -s "$old" "$POLICY"; then
   rm -- "$old" || return 1
  else
   err "新旧策略文件内容不同；请先备份并手动处理 $old 与 $POLICY，拒绝覆盖"
   return 1
  fi
 else
  mv -- "$old" "$POLICY" || return 1
 fi
 chmod 600 "$POLICY" || return 1
 msg OK "旧策略文件已迁移至 $POLICY（未重启服务）"
}
policy_ready(){ policy_migrate || return 1; install -d -m 700 "${POLICY%/*}" || return 1; if [[ ! -e $POLICY ]]; then printf '{"disabled":[],"saved":null}\n' > "$POLICY"; fi; jq -e 'type=="object" and (.disabled|type=="array")' "$POLICY" >/dev/null; }
policy_edit(){ local f; f=$(mktemp "${POLICY%/*}/.policy.XXXXXX") || return 1; if jq "$@" "$POLICY" > "$f"; then mv "$f" "$POLICY"; else rm -f "$f"; return 1; fi; }
policy_normal(){ policy_ready && jq -e '.saved==null' "$POLICY" >/dev/null || { err '请先切回智能分流模式'; return 1; }; }
rule_toggle(){ local i r; policy_normal || return 1; route_list; jq -r '.disabled|to_entries[]|"禁用索引 \(.key): \(.value.rule|tojson)"' "$POLICY"; local action; action=$(ask 'disable/enable' disable) || return 1; i=$(ask '规则索引' '') || return 1; [[ $i =~ ^(0|[1-9][0-9]{0,6})$ ]] || return 1; if [[ $action == disable ]]; then route_index "$i" || return 1; r=$(jq -c --argjson i "$i" '.route.rules[$i]' "$C") || return 1; jq -e '(.action=="sniff" or .action=="resolve" or .ip_is_private==true)|not' <<< "$r" >/dev/null || { err '基础规则不可禁用'; return 1; }; confirm '禁用规则?' || return 0; policy_edit --argjson r "$r" --argjson i "$i" '.disabled += [{rule:$r,index:$i}]' || return 1; if ! edit --argjson i "$i" 'del(.route.rules[$i])'; then policy_edit '.disabled |= .[:-1]'; return 1; fi; elif [[ $action == enable ]]; then r=$(jq -ce --argjson i "$i" '.disabled[$i]' "$POLICY") || return 1; confirm '恢复规则（请检查优先级）?' || return 0; edit --argjson r "$r" '.route.rules |= (.[:$r.index]+[$r.rule]+.[$r.index:])' && policy_edit --argjson i "$i" 'del(.disabled[$i])'; fi; }
# Recognize both legacy implicit route actions and explicit route actions.
smart_target(){
 jq -er '[.outbounds[]?|select(.type!="direct")|.tag] as $tags | [.route.rules[]?|select((.action//"route")=="route")|select(((.rule_set//[])|if type=="array" then index("geosite-ai")!=null else .=="geosite-ai" end) or ((.domain_suffix//[])|if type=="array" then index("chatgpt.com")!=null else .=="chatgpt.com" end))|.outbound|select(. as $t|$tags|index($t)!=null)]|unique|select(length==1)|.[0]' "$C"
}
smart_activate() (
 w=''
 local t default existing
 w=$(mktemp -d) || exit 1
 trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 if ! jq -e 'any(.outbounds[]?;.type=="direct" and .tag=="direct")' "$C" >/dev/null; then err '缺少 direct 直连出站'; exit 1; fi
 if ! jq -e 'any(.outbounds[]?;.type=="anytls" or .type=="shadowsocks" or .type=="hysteria2" or .type=="vless" or .type=="snell" or .type=="trojan" or .type=="tuic" or .type=="socks" or .type=="http")' "$C" >/dev/null; then err '没有可用中转节点，请先通过出站管理添加'; exit 1; fi
 existing=$(smart_target 2>/dev/null) || existing=''
 default=$existing
 if [[ -z $default ]]; then default=$(jq -r '[.outbounds[]?|select(.type=="anytls" or .type=="shadowsocks" or .type=="hysteria2" or .type=="vless" or .type=="snell" or .type=="trojan" or .type=="tuic" or .type=="socks" or .type=="http")][0].tag//empty' "$C"); fi
 t=$(select_proxy "$default") || exit 1
 [[ $t != direct ]] || { err '智能分流需要选择非 direct 中转节点'; exit 1; }
 rules > "$w/preset" || exit 1
 # Preserve custom rules, rule sets, DNS settings and the IPv6 reject rule.
 # Insert the managed preset before the first non-foundation rule, after sniff/private rejects.
 jq --arg t "$t" --slurpfile p "$w/preset" '
  ($p[0].route.rules|map(select(.outbound=="relay-out")|.outbound=$t|.action="route")) as $new
  | .http_clients=((.http_clients//[])|if any(.[];.tag=="rule-download") then . else .+[{tag:"rule-download"}] end)
  | .route.default_http_client=(.route.default_http_client//"rule-download")
  | .route.rule_set=((.route.rule_set//[]) as $old|$old+[$p[0].route.rule_set[]|select(.tag as $tag|all($old[];.tag!=$tag))])
  | .route.rules=((.route.rules//[])|map(select(. as $r|all($new[];((del(.action,.outbound))!=($r|del(.action,.outbound))))))
    | ([to_entries[]|select(.value.action!="sniff" and .value.action!="resolve" and .value.action!="reject")|.key][0]//length) as $i
    | .[:$i]+$new+.[$i:])
  | .route.final="direct"
 ' "$C" > "$w/new" || { err '生成智能分流配置失败'; exit 1; }
 echo "预设 AI / Crypto / Web3 / TikTok → $t；其他流量默认 direct（保留自定义规则）"
 confirm '启用或更新预设智能分流（将重启 sing-box）?' || exit 0
 apply "$w/new" || exit 1
 msg OK "智能分流已应用，中转：$t，默认：direct"
)
mode_switch(){
 local m t snapshot
 policy_ready || return 1
 m=$(ask '模式 smart/direct/relay' smart) || return 1
 case $m in
 smart)
  if jq -e '.saved!=null' "$POLICY" >/dev/null; then
   confirm '恢复切换前的分流规则?' || return 0
   edit --slurpfile p "$POLICY" '.route.rules=$p[0].saved.rules|.route.final=$p[0].saved.final' && policy_edit '.saved=null' || return 1
   msg OK '已恢复切换前的分流规则'
   if [[ -n $(smart_target 2>/dev/null || :) ]]; then return 0; fi
   echo '恢复的配置没有预设智能分流规则，可继续创建。'
  fi
  smart_activate;;
 direct|relay)
  t=direct
  [[ $m == direct ]] || { t=$(select_proxy) || return 1; [[ $t != direct ]] || { err '请选择非直连出站'; return 1; }; }
  confirm '切换全局模式（保留基础嗅探、解析及私网拒绝）?' || return 0
  if jq -e '.saved==null' "$POLICY" >/dev/null; then
   snapshot=$(jq -c '.route|{rules,final}' "$C") || return 1
   policy_edit --argjson r "$snapshot" '.saved=$r' || return 1
   if ! edit --arg t "$t" '.route.rules |= map(select(.action=="sniff" or .action=="resolve" or (.ip_is_private==true and .action=="reject") or .=={"ip_version":6,"action":"reject","method":"default","no_drop":true}))|.route.final=$t'; then policy_edit '.saved=null'; return 1; fi
  else edit --arg t "$t" '.route.final=$t' || return 1; fi
  msg OK "全局模式已切换，默认出站：$t";;
 *) err '无效模式';;
 esac
}
route_export(){ local f; policy_ready || return 1; f=$(ask '导出文件路径' "/root/sb-routing-$(date +%s).json") || return 1; [[ ! -e $f ]] || { err '文件已存在'; return 1; }; jq --slurpfile p "$POLICY" '{route:{rules:.route.rules,rule_set:(.route.rule_set // []),final:.route.final},policy:$p[0]}' "$C" > "$f" && echo "已导出 $f（规则 URL 可能包含令牌，请保密）"; }
route_import(){ local f; policy_normal || return 1; f=$(ask '导入文件路径' '') || return 1; jq -e '.route.rules|type=="array"' "$f" >/dev/null || return 1; # only active rules imported; metadata is intentionally not imported
 confirm '替换当前活动分流规则及规则集？保留本机 DNS/出站，不导入禁用规则' || return 0; edit --slurpfile p "$f" '.route.rules=$p[0].route.rules|.route.rule_set=$p[0].route.rule_set|.route.final=$p[0].route.final'; }
add_preset(){ local n name tag target url w; policy_normal || return 1; ui_menu_title '预设规则集管理'; columns '01 AI 全部|02 OpenAI|03 Claude|04 Gemini|05 Crypto / Web3 全部|06 Binance|07 OKX|08 TikTok|09 Netflix|10 YouTube|11 Disney+|12 Spotify|13 Twitch' '14 Telegram|15 Twitter/X|16 Discord|17 GitHub|18 Google|19 Microsoft|20 Apple|21 Cloudflare|22 国外游戏|23 Speedtest|24 广告拦截|25 中国大陆域名|26 中国大陆IP'; echo '支持逗号多选；每个规则集先下载检测'; n=$(ask '编号' '') || return 1; target=$(route_target) || return 1; local -a names=(none 'category-ai-!cn' openai anthropic google-gemini category-cryptocurrency binance okx tiktok netflix youtube disney spotify twitch telegram twitter discord github google microsoft apple cloudflare category-games-!cn speedtest category-ads-all cn cn); local -a picks; local -A seen=(); IFS=, read -ra picks <<< "$n"; for n in "${picks[@]}"; do [[ $n =~ ^[0-9]{1,2}$ ]] || return 1; n=$((10#$n)); ((n>=1 && n<=26)) || { err "无效预设编号：$n"; return 1; }; [[ -z ${seen[$n]:-} ]] || continue; seen[$n]=1; name=${names[n]}; tag="preset-$name"; url="$BASE/$name.srs"; if ((n==26)); then tag=preset-geoip-cn; url="${BASE%/geosite}/geoip/cn.srs"; fi; if jq -e --arg tag "$tag" --arg t "$target" 'any(.route.rules[]?; .rule_set==[$tag] and (if $t=="reject" then .action=="reject" else (.action//"route")=="route" and .outbound==$t end))' "$C" >/dev/null; then echo "规则已存在：$tag → $target，跳过"; continue; fi; if ! curl -fsSL --max-time 24 -o /dev/null "$url"; then err "上游规则集不可用: $name ($url)，跳过"; continue; fi; confirm "添加 $tag → $target?" || continue; edit --arg tag "$tag" --arg url "$url" --arg t "$target" '.http_clients=((.http_clients // [])|if any(.[];.tag=="rule-download") then . else .+[{tag:"rule-download"}] end)|.route.default_http_client=(.route.default_http_client // "rule-download")|.route.rule_set=((.route.rule_set // [])|if any(.[];.tag==$tag) then . else .+[{type:"remote",tag:$tag,format:"binary",url:$url,update_interval:"24h"}] end)|.route.rules |= (([to_entries[]|select(.value.action=="resolve")|.key][0] // length) as $i | .[:$i]+[({rule_set:[$tag]}+(if $t=="reject" then {action:"reject"} else {action:"route",outbound:$t} end))]+.[$i:])' || return 1; done; }
route_manage(){ local n; [[ -s $C ]] || return 1; policy_ready || return 1; while true; do ui_menu_title '分流规则管理'; jq -r '"默认出站: \(.route.final) | 活动规则: \(.route.rules|length)"' "$C"; columns '01 查看规则|02 添加/修改/删除/排序规则|05 启用/禁用规则|07 添加预设规则集|08 自定义规则集管理' '13 设置默认出站|14 切换分流模式|15 测试域名/IP|16 实时日志|17 导入配置|18 导出配置|19 修复规则下载|00 返回'; read -rp "$(ui_prompt '请选择操作：')" n || return; case $n in 1|01) route_list; jq '.disabled' "$POLICY";; 2|02|8|08) policy_normal && legacy_route_manage;; 5|05) rule_toggle;; 7|07) add_preset;; 13) policy_normal && set_final;; 14) mode_switch;; 15) route_test;; 16) monitor;; 17) route_import;; 18) route_export;; 19) fix_rules;; 0|00) return;; esac; case $n in 2|02|8|08|16) ;; *) ui_pause || return;; esac; done; }
# Append/remove only the selected inbound; never regenerate other credentials.
inbound_list(){ jq -r '.inbounds[]|[.tag,.type,(.listen_port // "-")]|@tsv' "$C"; }
# Conservative port check: allow TCP/UDP sharing but reject same transport
# even across distinct listen addresses. Check both configured and live sockets.
inbound_port_free(){
 local cfg=$1 type=$2 p=$3 sockets
 jq -e --arg t "$type" --argjson p "$p" '
 all(.inbounds[]?; .listen_port!=$p or
 (if ($t=="hysteria2" or $t=="tuic") then (.type=="anytls" or .type=="vless" or .type=="snell" or .type=="trojan" or .type=="http")
 elif ($t=="shadowsocks" or $t=="mixed") then false
 else .type=="hysteria2" or .type=="tuic" end))' "$cfg" >/dev/null || return 1
 if [[ $type != hysteria2 && $type != tuic ]]; then
  sockets=$(ss -H -lnt "sport = :$p") || return 1
  [[ -z $sockets ]] || return 1
 fi
 if [[ $type == hysteria2 || $type == tuic || $type == shadowsocks || $type == mixed ]]; then
  sockets=$(ss -H -lnu "sport = :$p") || return 1
  [[ -z $sockets ]] || return 1
 fi
}
inbound_password(){
 local mode pw
 mode=$(choose_existing '认证方式' auto $'auto\t自动生成\nmanual\t手动输入') || return 1
 if [[ $mode == auto ]]; then openssl rand -hex 24
 else
  pw=$(secret '认证密码（不回显）') || return 1
  [[ -n $pw ]] || { err '密码不能为空'; return 1; }
  printf '%s' "$pw"
 fi
}
inbound_add() (
 w=''; created=''; committed=0
 local business=${2:-} biz_domains='' biz_target='' type tag base i p default mode listen pw ws_path flow cc user sni='' cp='' kp='' keys priv uuid sid target method bytes v shape certsource='无' rows choice source_c source_k domain u g transport default_sni
 [[ -s $C ]] || { err '请先安装服务'; exit 1; }
 need jq openssl sing-box ss python3 || exit 1
 umask 077
 w=$(mktemp -d) || exit 1
 # Never delete a certificate that might still be referenced after a failed rollback.
 trap 'if [[ -n ${created:-} && ${committed:-0} == 0 ]] && jq -e --arg p "$created/" "all(.inbounds[]?; ((.tls.certificate_path//\"\")|startswith(\$p)|not) and ((.tls.key_path//\"\")|startswith(\$p)|not))" "$C" >/dev/null 2>&1; then rm -rf -- "$created"; fi; [[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 cp "$C" "$w/base" || exit 1
 if [[ $business == business ]]; then
  ui_menu_title '创建免流节点'
  ui_stage '[01/06] 接入协议'
  echo '业务域名用于实际目的地址匹配，不改变 TLS Host/SNI，不代表运营商免计费。'
  type=$(choose_existing '接入协议' vless-ws $'vless-ws\tVLESS WebSocket + TLS（默认）\ntrojan\tTrojan TLS\nanytls\tAnyTLS\nvless-tls\tVLESS TCP + TLS') || exit 0
 else
 ui_menu_title '添加协议入站'
 columns '◆ 常用代理协议|01 Hysteria2|02 AnyTLS|03 VLESS REALITY|04 Shadowsocks 2022|05 Snell' '◆ 扩展代理协议|06 VLESS WS + TLS|07 VLESS TCP + TLS|08 Trojan TLS|09 TUIC v5|10 SOCKS5 / HTTP'
 ui_separator
 columns '11 导入原生入站 JSON' '00 返回'
 ui_separator
 local -a types=(hysteria2 anytls vless shadowsocks snell vless-ws vless-tls trojan tuic mixed json)
 local selected default_choice=2
 for i in "${!types[@]}"; do [[ "${types[i]}" != "${1:-anytls}" ]] || default_choice=$((i+1)); done
 selected=$(ask '协议编号' "$(printf '%02d' "$default_choice")") || exit 0
 if [[ $selected =~ ^[0-9]{1,2}$ ]]; then
  i=$((10#$selected)); ((i>=1 && i<=11)) || exit 0; type=${types[i-1]}
 else type=$selected; fi
 fi
 if [[ $type == json ]]; then inbound_import; exit $?; fi
 case $type in hysteria2) default=443; transport=UDP; base=hy2-in;; anytls) default=59007; transport=TCP; base=anytls-in;; vless) default=443; transport=TCP; base=vless-reality-in;; shadowsocks) default=18834; transport=TCP/UDP; base=ss-in;; snell) default=8443; transport=TCP; base=snell-in;; vless-ws|vless-tls|trojan) default=443; transport=TCP; base=$type-in;; tuic) default=443; transport=UDP; base=tuic-in;; mixed) default=1080; transport=TCP/UDP; base=mixed-in;; *) err '不支持的协议'; exit 1;; esac
 if [[ $business == business ]]; then base="sb-biz-$type"; fi
 tag=$base; i=2
 while jq -e --arg t "$tag" 'any(.inbounds[]?;.tag==$t)' "$w/base" >/dev/null; do tag="$base-$i"; ((i+=1)); done
 tag=$(ask '新入站唯一标签' "$tag") || exit 1
 [[ $tag =~ ^[A-Za-z0-9_.-]{1,100}$ ]] && [[ $tag != . && $tag != .. ]] || { err '标签无效'; exit 1; }
 jq -e --arg t "$tag" 'any(.inbounds[]?;.tag==$t)' "$w/base" >/dev/null && { err '标签重复'; exit 1; }
 if [[ $business == business ]]; then
  [[ $tag == sb-biz-* ]] || { err '免流节点标签必须以 sb-biz- 开头'; exit 1; }
  ui_stage '[02/06] 业务域名及出站'
  biz_domains=$(business_domains_choose) || exit 0
  biz_target=$(business_target) || exit 0
  printf '\n已选择业务目的域名（仅用于路由匹配）：\n'
  jq -r '(.domain // [])[]?, (.domain_suffix // [])[]?' <<< "$biz_domains"
  printf '业务出站：%s\n' "$biz_target"
  echo '下一步设置监听和 TLS 证书；证书域名不会替换上述业务域名。'
 elif [[ $tag == sb-biz-* ]]; then err 'sb-biz- 为业务节点保留前缀'; exit 1; fi
 [[ $business != business ]] || ui_stage '[03/06] 监听配置'
 while true; do
  mode=$(choose_existing '监听端口' default "$(printf 'default\t默认端口 %s\nrandom\t随机可用端口\ncustom\t自定义端口' "$default")") || exit 0
  case $mode in
   default) p=$default;;
   custom) p=$(ask '内部监听端口' '') || exit 1; port "$p" || { err '端口无效'; continue; }; p=$((10#$p));;
   random)
    p=''
    for ((i=0;i<100;i++)); do
     choice=$(python3 -c 'import secrets;print(20000+secrets.randbelow(40000))') || exit 1
     if inbound_port_free "$w/base" "$type" "$choice"; then p=$choice; break; fi
    done
    [[ -n $p ]] || { err '未找到随机可用端口'; continue; };;
  esac
  inbound_port_free "$w/base" "$type" "$p" && break
  err "端口 $p/$transport 已占用或无法检测，请重新选择" || :
 done
 msg OK "监听端口 $p/$transport 可用（部署前再次检查）"
 echo 'NAT VPS 请确认供应商允许此端口及公网映射；不会自动修改防火墙。'
 choice=0.0.0.0; [[ $type != mixed ]] || choice=127.0.0.1
 listen=$(choose_existing '监听地址' "$choice" $'0.0.0.0\tIPv4 全部\n::\tIPv6 通配（双栈取决于系统）\n127.0.0.1\t本地 IPv4\ncustom\t自定义') || exit 0
 if [[ $listen == custom ]]; then listen=$(ask '本机监听 IP' '') || exit 1; fi
 python3 -c 'import ipaddress,sys; ipaddress.ip_address(sys.argv[1])' "$listen" || { err '监听 IP 无效'; exit 1; }
 case $type in
 hysteria2|anytls|vless-ws|vless-tls|trojan|tuic)
  pw=''
  if [[ $type != vless-ws && $type != vless-tls ]]; then pw=$(inbound_password) || exit 0; fi
  [[ $business != business ]] || ui_stage '[04/06] TLS 证书配置'
  rows=$'self\t独立自签证书\nexisting\t复用已有入站证书\nacme\t复制已有 ACME 证书（独立副本）\nexternal\t复制外部证书文件'
  choice=self
  if jq -e 'any(.inbounds[]?;.tls.certificate_path and .tls.key_path)' "$w/base" >/dev/null; then choice=existing; fi
  certsource=$(choose_existing 'TLS 证书来源' "$choice" "$rows") || exit 0
  default_sni=proxy.example.com
  case $certsource in
   existing)
    rows=$(jq -r '.inbounds[]?|select(.tls.certificate_path and .tls.key_path)|[.tag,(.tls.server_name//"-"),.tls.certificate_path]|@tsv' "$w/base") || exit 1
    choice=$(choose_existing '复用证书的入站' '' "$rows") || exit 0
    cp=$(jq -er --arg t "$choice" '.inbounds[]|select(.tag==$t)|.tls.certificate_path' "$w/base") || exit 1
    kp=$(jq -er --arg t "$choice" '.inbounds[]|select(.tag==$t)|.tls.key_path' "$w/base") || exit 1
    default_sni=$(jq -r --arg t "$choice" '.inbounds[]|select(.tag==$t)|.tls.server_name//"proxy.example.com"' "$w/base");;
   acme)
    domain=$(acme_select) || exit 0
    source_c="$ACME_LIVE/$domain/fullchain.pem"; source_k="$ACME_LIVE/$domain/privkey.pem"; default_sni=$domain
    echo '独立 ACME 副本部署后可在 TLS 证书菜单 15 手动绑定自动续期。';;
   external)
    source_c=$(ask '证书完整路径' '') || exit 1
    source_k=$(ask '私钥完整路径' '') || exit 1;;
  esac
  if [[ $business == business ]]; then
   ui_separator
   echo 'TLS 接入设置（与业务目的域名独立）'
   printf '业务目的域名：%s\n' "$(jq -r '[(.domain // [])[], (.domain_suffix // [])[]] | join(", ")' <<< "$biz_domains")"
   printf '公网连接地址：%s\n' "$(cat "$META" 2>/dev/null || echo '未设置')"
   printf '证书默认 SNI：%s\n' "$default_sni"
   echo 'TLS SNI 必须由自己的证书覆盖，不应填写第三方业务域名。'
  fi
  sni=$(ask 'TLS SNI（证书覆盖的域名）' "$default_sni") || exit 1
  [[ $sni =~ ^[A-Za-z0-9.-]+$ ]] || { err 'SNI 无效'; exit 1; }
  if [[ $business == business ]]; then
   business_sni_check "$sni" "$biz_domains" || { err '业务目的域名不能作为业务节点的 TLS SNI；请使用自己拥有或获授权的独立域名'; exit 1; }
   confirm "确认有权为 $sni 配置 TLS 服务？" || exit 0
  fi
  if [[ $certsource != existing ]]; then
   cp="$w/fullchain.pem"; kp="$w/server.key"
   if [[ $certsource == self ]]; then
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 3650 -subj "/CN=$sni" -addext "subjectAltName=DNS:$sni" -keyout "$kp" -out "$cp" || exit 1
   else
    cp -- "$source_c" "$cp" && cp -- "$source_k" "$kp" || exit 1
   fi
  fi
  acme_pair_check "$cp" "$kp" || { err '证书过期、无法读取或私钥不匹配'; exit 1; }
  openssl x509 -in "$cp" -noout -checkhost "$sni" | grep -q 'does match certificate' || { err '证书不覆盖该 SNI'; exit 1; }
  jq -n --arg t "$tag" --arg type "$type" --arg l "$listen" --argjson p "$p" --arg pw "$pw" --arg s "$sni" --arg cp "$cp" --arg kp "$kp" '{type:$type,tag:$t,listen:$l,listen_port:$p,users:[{name:"client",password:$pw}],tls:{enabled:true,server_name:$s,certificate_path:$cp,key_path:$kp}}' > "$w/raw" || exit 1
  case $type in
   vless-ws|vless-tls)
    uuid=$(sing-box generate uuid) || exit 1; flow=''
    if [[ $type == vless-ws ]]; then
     [[ $business != business ]] || ui_stage '[05/06] WebSocket 配置'
     ws_path=$(ask_ws_path '/ws') || exit 1
     jq --arg id "$uuid" --arg path "$ws_path" '.type="vless"|.users=[{name:"client",uuid:$id}]|.transport={type:"ws",path:$path}' "$w/raw" > "$w/node" || exit 1
    else
     flow=$(choose_existing 'VLESS Flow' none $'none\nxtls-rprx-vision') || exit 0
     jq --arg id "$uuid" --arg f "$flow" '.type="vless"|.users=[({name:"client",uuid:$id}+(if $f=="none" then {} else {flow:$f} end))]' "$w/raw" > "$w/node" || exit 1
    fi;;
   tuic)
    uuid=$(sing-box generate uuid) || exit 1
    cc=$(choose_existing 'TUIC 拥塞控制' bbr $'bbr\ncubic\nnew_reno') || exit 0
    jq --arg id "$uuid" --arg cc "$cc" '.users[0].uuid=$id|.congestion_control=$cc|.tls.alpn=["h3"]' "$w/raw" > "$w/node" || exit 1;;
   *) cp "$w/raw" "$w/node" || exit 1;;
  esac;;
 mixed)
  user=$(ask '代理认证用户名' client) || exit 1
  [[ -n $user ]] || exit 1
  pw=$(inbound_password) || exit 0
  if [[ $listen != 127.0.0.1 && $listen != ::1 ]]; then
   echo '警告：SOCKS/HTTP 认证不加密，建议仅在可信网络或 SSH 隧道中使用。'
   confirm '仍在非回环地址监听？' || exit 0
  fi
  jq -n --arg t "$tag" --arg l "$listen" --argjson p "$p" --arg u "$user" --arg pw "$pw" '{type:"mixed",tag:$t,listen:$l,listen_port:$p,users:[{username:$u,password:$pw}]}' > "$w/node" || exit 1;;
 vless)
  target=$(ask 'REALITY TLS 目标域名' www.apple.com) || exit 1
  [[ $target =~ ^[A-Za-z0-9.-]+$ ]] || exit 1
  keys=$(sing-box generate reality-keypair) || exit 1
  priv=$(awk '/PrivateKey/{print $NF}' <<< "$keys"); [[ -n $priv ]] || exit 1
  uuid=$(sing-box generate uuid) && sid=$(openssl rand -hex 8) || exit 1
  jq -n --arg t "$tag" --arg l "$listen" --argjson p "$p" --arg s "$target" --arg k "$priv" --arg u "$uuid" --arg sid "$sid" '{type:"vless",tag:$t,listen:$l,listen_port:$p,users:[{name:"client",uuid:$u,flow:"xtls-rprx-vision"}],tls:{enabled:true,server_name:$s,reality:{enabled:true,handshake:{server:$s,server_port:443},private_key:$k,short_id:[$sid]}}}' > "$w/node" || exit 1;;
 shadowsocks)
  method=$(choose_existing '加密算法' 2022-blake3-aes-128-gcm $'2022-blake3-aes-128-gcm\t16字节密钥\n2022-blake3-aes-256-gcm\t32字节密钥\n2022-blake3-chacha20-poly1305\t32字节密钥') || exit 0
  bytes=32; [[ $method != 2022-blake3-aes-128-gcm ]] || bytes=16
  mode=$(choose_existing '认证密钥' auto $'auto\t自动生成\nmanual\t输入 Base64 密钥') || exit 0
  if [[ $mode == auto ]]; then pw=$(openssl rand -base64 "$bytes") || exit 1; else pw=$(secret 'Base64 密钥') || exit 1; fi
  printf '%s' "$pw" | python3 -c 'import base64,sys; assert len(base64.b64decode(sys.stdin.read(),validate=True))==int(sys.argv[1])' "$bytes" || { err '密钥长度或 Base64 格式错误'; exit 1; }
  jq -n --arg t "$tag" --arg l "$listen" --argjson p "$p" --arg m "$method" --arg pw "$pw" '{type:"shadowsocks",tag:$t,listen:$l,listen_port:$p,method:$m,password:$pw}' > "$w/node" || exit 1;;
 snell)
  v=$(choose_existing 'Snell 版本' v6 $'v5\t服务端版本5\nv6\t服务端版本6') || exit 0
  pw=$(inbound_password) || exit 0
  if [[ $v == v6 ]]; then
   shape=$(choose_existing '流量整形' default $'default\nunshaped') || exit 0
   jq -n --arg t "$tag" --arg l "$listen" --argjson p "$p" --arg pw "$pw" --arg m "$shape" '{type:"snell",tag:$t,listen:$l,listen_port:$p,version:6,psk:$pw,mode:$m}' > "$w/node" || exit 1
  else
   shape=$(choose_existing 'HTTP 混淆' none $'none\nhttp') || exit 0
   jq -n --arg t "$tag" --arg l "$listen" --argjson p "$p" --arg pw "$pw" --arg m "$shape" '{type:"snell",tag:$t,listen:$l,listen_port:$p,version:5,psk:$pw,obfs_mode:$m}' > "$w/node" || exit 1
  fi;;
 esac
 jq --slurpfile n "$w/node" '.inbounds += $n' "$w/base" > "$w/new" || exit 1
 if [[ $business == business ]]; then
  business_rules_build "$w/new" "$tag" "$biz_domains" "$biz_target" > "$w/business" || exit 1
  business_guard "$w/business" || { err '现有分流拒绝规则或业务专属规则的顺序不兼容，未部署'; exit 1; }
  mv "$w/business" "$w/new" || exit 1
 fi
 if [[ $business == business ]]; then ui_stage '[06/06] 配置确认'; else ui_menu_title '新入站配置确认'; fi
 printf '协议：%s\n标签：%s\n监听：%s / %s / %s\n证书来源：%s\n' "$type" "$tag" "$listen" "$p" "$transport" "$certsource"
 if [[ $business == business ]]; then
  printf '业务目的域名：%s\n' "$(jq -r '[(.domain // [])[], (.domain_suffix // [])[]] | join(", ")' <<< "$biz_domains")"
  printf '业务出站：%s\nTLS 证书域名：%s\n公网连接地址：%s\n' "$biz_target" "$sni" "$(cat "$META" 2>/dev/null || echo '未设置')"
  echo '业务域名仅用于实际目的地址分流，不代表运营商免计费。'
  echo '仅匹配真实业务目的域名；未匹配域名拒绝。业务专用规则优先于普通分流规则。'
 else echo '路由：继承现有全局策略'; fi
 [[ -z $sni ]] || printf 'TLS SNI：%s\n' "$sni"
 [[ $type != vless-ws ]] || printf 'WebSocket Host（TLS 接入域名）：%s\nWebSocket Path：%s\n' "$sni" "$ws_path"
 [[ $certsource != acme ]] || echo '注意：独立 ACME 副本需要手动绑定续期（TLS 证书菜单 15）。'
 check "$w/new" || { err '核心不支持该参数或完整配置校验失败'; exit 1; }
 msg OK '完整配置校验通过'
 confirm '确认添加并重启 sing-box？' || exit 0
 cmp -s "$C" "$w/base" || { err '配置在向导期间已变化，请重新添加'; exit 1; }
 inbound_port_free "$C" "$type" "$p" || { err '端口已被占用'; exit 1; }
 if [[ $certsource == self || $certsource == acme || $certsource == external ]]; then
  local cd="/etc/sing-box/cert/inbound-$tag"
  [[ ! -e $cd ]] || { err '独立证书目录已存在，拒绝覆盖'; exit 1; }
  u=$(systemctl show sing-box -p User --value); u=${u:-root}
  g=$(systemctl show sing-box -p Group --value); g=${g:-$(id -gn "$u")}
  install -d /etc/sing-box/cert || exit 1
  mkdir -m 750 "$cd" || exit 1; created=$cd
  chown root:"$g" "$cd" && install -o root -g "$g" -m 644 "$cp" "$cd/fullchain.pem" && install -o root -g "$g" -m 640 "$kp" "$cd/server.key" || exit 1
  jq --arg t "$tag" --arg c "$cd/fullchain.pem" --arg k "$cd/server.key" '(.inbounds[]|select(.tag==$t)|.tls) |= (.certificate_path=$c|.key_path=$k)' "$w/new" > "$w/final" || exit 1
 else cp "$w/new" "$w/final" || exit 1; fi
 apply "$w/final" || exit 1
 committed=1
 msg OK "新增入站 $tag 已应用"
 if [[ $type == vless && -s $SEC_STATE ]]; then echo '提醒：REALITY 防护端口可能变化，请在安全防护管理重新应用配置。'; fi
 echo '以下仅显示新增节点认证配置，请妥善保管。'
 jq --arg t "$tag" '.inbounds[]|select(.tag==$t)|del(.tls.reality.private_key)' "$C"
 if [[ $type == vless ]]; then printf 'REALITY PublicKey: '; public_key "$priv"; fi
 if [[ -n $sni ]]; then
  cp=$(jq -r --arg t "$tag" '.inbounds[]|select(.tag==$t)|.tls.certificate_path' "$C")
  printf 'TLS SPKI SHA256 Base64: '; pin "$cp"; echo
 fi
 echo '可通过入站管理 → 查看节点信息获取客户端配置。'
)

# Import a single local native inbound; reject unauthenticated proxy listeners.
inbound_import() (
 w=''
 local path tag type p
 umask 077
 w=$(mktemp -d) || exit 1
 trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 path=$(ask '原生入站 JSON 文件路径' '') || exit 1
 [[ -f $path ]] || { err '文件不存在'; exit 1; }
 jq -e 'if has("inbounds") then .inbounds|select(length==1)|.[0] else . end|select(type=="object" and (.tag|type=="string") and (.listen_port|type=="number"))' "$path" > "$w/node" || { err '仅支持单个入站对象'; exit 1; }
 tag=$(jq -r .tag "$w/node"); type=$(jq -r .type "$w/node"); p=$(jq -r .listen_port "$w/node")
 [[ $tag =~ ^[A-Za-z0-9_.-]{1,100}$ && $tag != sb-biz-* ]] && port "$p" || { err '标签或端口无效（sb-biz- 为保留前缀）'; exit 1; }
 case $type in vless|anytls|hysteria2|trojan|tuic|mixed|socks|http|shadowsocks|snell) ;; *) err '不支持导入此入站类型'; exit 1;; esac
 jq -e 'if .type=="shadowsocks" then (.password|type=="string" and length>0) and .method!="none" elif .type=="snell" then (.psk|type=="string" and length>0) else (.users|type=="array" and length>0) and all(.users[]; ((.password//.uuid//"")|type=="string" and length>0)) end' "$w/node" >/dev/null || { err '拒绝无认证入站'; exit 1; }
 jq -e --arg t "$tag" 'any(.inbounds[]?;.tag==$t)' "$C" >/dev/null && { err '标签重复'; exit 1; }
 local transport=$type
 [[ $type != socks && $type != http ]] || transport=mixed
 inbound_port_free "$C" "$transport" "$p" || { err '端口冲突'; exit 1; }
 cp "$C" "$w/base" || exit 1
 jq --slurpfile n "$w/node" '.inbounds += $n' "$w/base" > "$w/new" || exit 1
 check "$w/new" || exit 1
 jq '{type,tag,listen,listen_port}' "$w/node"
 echo '导入引用的证书及其他文件须已存在并可被服务读取；不自动复制。'
 confirm '添加原生入站并重启服务？' || exit 0
 cmp -s "$C" "$w/base" && inbound_port_free "$C" "$transport" "$p" || { err '配置或端口已变化'; exit 1; }
 apply "$w/new"
)
inbound_delete(){
 local t
 [[ -s $C ]] || return 1
 t=$(select_inbound '待删除入站' '') || return 1
 jq -e --arg t "$t" 'any(.inbounds[];.tag==$t)' "$C" >/dev/null || { err '入站不存在'; return 1; }
 [[ $(jq '.inbounds|length' "$C") -gt 1 ]] || { err '至少保留一个入站'; return 1; }
 if jq -e --arg t "$t" 'del(.inbounds[]|select(.tag==$t))|any(..|strings;.==$t)' "$C" >/dev/null || { [[ -s $POLICY ]] && jq -e --arg t "$t" 'any(..|strings;.==$t)' "$POLICY" >/dev/null; }; then err '入站仍被规则或其他配置引用，请先解除引用'; return 1; fi
 confirm "仅删除 $t（保留证书及其他节点，服务将重启）?" || return 0
 edit --arg t "$t" '.inbounds |= map(select(.tag!=$t))'
}
# Authorized destination-domain profiles; never substitute these for TLS SNI.
business_domains_choose(){
 local preset value match
 preset=${1:-}
 [[ -n $preset ]] || preset=$(choose_existing '业务目的域名预设' douyin $'douyin\t抖音（业务域名）\nmaps\tGoogle Maps\ngrab\tGrab\ncustom\t自定义域名') || return 1
 case $preset in
  douyin) printf '%s' '{"domain_suffix":["douyin.com"]}';;
  maps) printf '%s' '{"domain":["maps.google.com"]}';;
  grab) printf '%s' '{"domain_suffix":["grab.com"]}';;
  custom)
   match=$(choose_existing '匹配方式' domain $'domain\t精确匹配\ndomain_suffix\t域名后缀') || return 1
   value=$(ask '目的域名（英文逗号分隔，不含 URL 或通配符）' '') || return 1
   python3 - "$match" "$value" <<'PYBIZ'
import json,re,sys,ipaddress
out=[]
for raw in sys.argv[2].split(","):
 d=raw.strip().lower().rstrip(".")
 try: d=d.encode("idna").decode()
 except UnicodeError: sys.exit("域名格式错误")
 if len(d)>253 or "." not in d or not all(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?",x) for x in d.split(".")): sys.exit("域名格式错误")
 try: ipaddress.ip_address(d)
 except ValueError: pass
 else: sys.exit("不接受 IP 地址")
 if d not in out: out.append(d)
if not out or len(out)>100: sys.exit("域名数量必须为1–100")
print(json.dumps({sys.argv[1]:out},separators=(",",":")))
PYBIZ
   ;;
 esac
}
business_sni_check(){
 python3 - "$1" "$2" <<'PYBIZSNI'
import json,sys
sni=sys.argv[1].lower().rstrip(".")
domains=json.loads(sys.argv[2])
exact=set(domains.get("domain",[]))|{"maps.google.com"}
suffix=set(domains.get("domain_suffix",[]))|{"douyin.com","grab.com","maps.google.com"}
sys.exit(1 if sni in exact or any(sni==d or sni.endswith("."+d) for d in suffix) else 0)
PYBIZSNI
}
business_target(){
 local rows
 rows=$(jq -r '.outbounds[]|select(.type!="block" and .type!="dns")|[.tag,.type]|@tsv' "$C") || return 1
 choose_existing '业务出站' direct "$rows"
}
# Keep all existing ordinary rules. The dedicated route block is inserted before
# ordinary routing, after the leading IPv6 reject if present. Only actual
# destination domains are matched; no sniff/Host/SNI rewriting is introduced.
business_rules_build(){
 local cfg=$1 tag=$2 domains=$3 target=$4 sni
 sni=$(jq -er --arg t "$tag" '.inbounds[]|select(.tag==$t)|.tls.server_name|select(type=="string" and length>0)' "$cfg") || return 1
 business_sni_check "$sni" "$domains" || { err '业务域名与节点 TLS SNI 必须分离'; return 1; }
 jq -e --arg t "$tag" --argjson d "$domains" --arg o "$target" '
  def owned: .inbound==[$t] and
   ((.action=="route" and (has("domain") or has("domain_suffix"))) or
    (.action=="reject" and ((keys|sort)==["action","inbound"] or (keys|sort)==["action","inbound","ip_is_private"])));
  select(any(.inbounds[]?;.tag==$t) and any(.outbounds[]?;.tag==$o))
  | .route.rules=((.route.rules//[])|map(select(owned|not)))
  | (.route.rules|[.[]|select(.=={"ip_version":6,"action":"reject","method":"default","no_drop":true})]) as $v6
  | .route.rules=($v6+[{inbound:[$t],ip_is_private:true,action:"reject"},
      ({inbound:[$t],action:"route",outbound:$o}+$d),
      {inbound:[$t],action:"reject"}]+[.route.rules[]|select(.!={"ip_version":6,"action":"reject","method":"default","no_drop":true})])
 ' "$cfg"
}
# Fail closed if a generic route edit would remove or reorder a business block.
# Other explicit global reject rules may precede business blocks; ordinary route
# rules must follow the blocks. This is routing policy, not an anti-spoof ACL.
business_guard(){
 jq -e '
  [.inbounds[]?|(.tag//"")|select(startswith("sb-biz-"))] as $tags
  | (.route.rules//[]) as $r
  | all($tags[]; . as $t |
    [$r|to_entries[]|select(.value.inbound==[$t])] as $b |
    ($b|length)==3 and
    $b[0].value=={inbound:[$t],ip_is_private:true,action:"reject"} and
    ($b[1].value.action=="route" and ($b[1].value|((.domain//[])+(.domain_suffix//[])|length)>0)) and
    $b[2].value=={inbound:[$t],action:"reject"} and
    $b[1].key==$b[0].key+1 and $b[2].key==$b[1].key+1 and
    all($r[:$b[0].key][]; . as $p | ($p.action=="reject" or ($p.inbound|type=="array" and length==1 and (.[0] as $x|$tags|index($x)!=null)))) and
    all($r[($b[2].key+1):][]; . as $p |
      ($p.action!="reject" or
       $p=={"ip_is_private":true,"action":"reject"} or
       ($p.inbound|type=="array" and length==1 and (.[0] as $x|$tags|index($x)!=null)))))
 ' "$1" >/dev/null
}
business_select(){
 local rows
 rows=$(jq -r '.inbounds[]?|select((.tag//"")|startswith("sb-biz-"))|[.tag,.type,.listen_port]|@tsv' "$C") || return 1
 choose_existing '业务节点' '' "$rows" inbound
}
business_list(){
 jq -r '.inbounds[]?|select((.tag//"")|startswith("sb-biz-"))|[.tag,.type,.listen_port]|@tsv' "$C"
}
business_domain_list(){
 local t=$1
 jq --arg t "$t" '.route.rules[]?|select(.inbound==[$t] and .action=="route")|{domain,domain_suffix,outbound}' "$C"
}
business_domain_edit() (
 w=''
 local tag=$1 domains target
 domains=$(business_domains_choose) || exit 0
 target=$(business_target) || exit 0
 w=$(mktemp -d) || exit 1
 trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 cp "$C" "$w/base" || exit 1
 business_rules_build "$w/base" "$tag" "$domains" "$target" > "$w/new" || exit 1
 confirm '替换此业务节点的目的域名及出站（重启服务）？' || exit 0
 cmp -s "$C" "$w/base" || { err '配置已变化，请重试'; exit 1; }
 apply "$w/new"
)
business_delete() (
 w=''
 local tag
 tag=$(business_select) || exit 0
 [[ $(jq '.inbounds|length' "$C") -gt 1 ]] || { err '至少保留一个入站'; exit 1; }
 w=$(mktemp -d) || exit 1
 trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 cp "$C" "$w/base" || exit 1
 jq --arg t "$tag" 'del(.inbounds[]|select(.tag==$t))|.route.rules|=map(select(.inbound!=[$t]))' "$w/base" > "$w/new" || exit 1
 if jq -e --arg t "$tag" 'any(..|strings;.==$t)' "$w/new" >/dev/null || { [[ -s $POLICY ]] && jq -e --arg t "$tag" 'any(..|strings;.==$t)' "$POLICY" >/dev/null; }; then err '节点还有其他引用，请先解除'; exit 1; fi
 confirm "删除业务节点 $tag 及其专属规则（保留证书）？" || exit 0
 cmp -s "$C" "$w/base" || exit 1
 apply "$w/new"
)
business_domain_update() (
 w=''
 local tag=$1 op=$2 preset=${3:-} current domains target selection rows added
 umask 077
 w=$(mktemp -d) || exit 1
 trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 cp "$C" "$w/base" || exit 1
 current=$(jq -ce --arg t "$tag" '[.route.rules[]?|select(.inbound==[$t] and .action=="route")]|select(length==1)|.[0]' "$w/base") || exit 1
 target=$(jq -er .outbound <<< "$current") || exit 1
 domains=$(jq -c '{domain:(.domain//[]),domain_suffix:(.domain_suffix//[])}' <<< "$current") || exit 1
 case $op in
 add)
  added=$(business_domains_choose "$preset") || exit 0
  domains=$(jq -cn --argjson a "$domains" --argjson b "$added" '{domain:($a.domain+($b.domain//[])|unique),domain_suffix:($a.domain_suffix+($b.domain_suffix//[])|unique)}|with_entries(select(.value|length>0))') || exit 1;;
 delete)
  rows=$(jq -r 'to_entries[]|.key as $k|.value[]|[($k+":"+.),$k,.]|@tsv' <<< "$domains") || exit 1
  selection=$(choose_existing '删除业务域名' '' "$rows") || exit 0
  domains=$(jq -ce --arg key "${selection%%:*}" --arg val "${selection#*:}" '.[$key]|=map(select(.!=$val))|with_entries(select(.value|length>0))|select(length>0)' <<< "$domains") || { err '至少保留一个业务域名'; exit 1; };;
 *) exit 1;;
 esac
 jq -e '[.domain[]?,.domain_suffix[]?]|length<=100' <<< "$domains" >/dev/null || { err '业务域名最多100个'; exit 1; }
 business_rules_build "$w/base" "$tag" "$domains" "$target" > "$w/new" || exit 1
 printf '节点：%s\n业务出站：%s\n' "$tag" "$target"
 jq . <<< "$domains"
 confirm '应用业务域名变更（重启服务）？' || exit 0
 cmp -s "$C" "$w/base" || { err '配置已变化，请重试'; exit 1; }
 apply "$w/new"
)
business_dns_test(){
 local tag=$1 d result rc=0
 echo '检测业务目的域名的系统 DNS，不判断计费或代理出口。'
 while IFS= read -r d; do
  printf '%s\n' "$d"
  if result=$(timeout 8 getent ahosts "$d") && [[ -n $result ]]; then printf '%s\n' "$result" | sed -n '1,3p'; echo '[PASS] DNS'; else echo '[FAIL] DNS'; rc=1; fi
 done < <(jq -r --arg t "$tag" '.route.rules[]?|select(.inbound==[$t] and .action=="route")|(.domain//[])+(.domain_suffix//[])|.[]' "$C")
 return "$rc"
}
business_domain_menu(){
 local t=${1:-} n
 if [[ -z $t ]]; then t=$(business_select) || return; fi
 while true; do
  ui_menu_title '业务域名管理'
  business_domain_list "$t"
  columns '◆ 内置业务预设|01 添加抖音业务域名|02 添加 Google Maps|03 添加 Grab|04 添加自定义域名' '◆ 域名维护|05 查看域名列表|06 添加业务域名|07 删除业务域名|08 DNS 检测'
  ui_separator; columns '00 返回' ''; ui_separator
  read -rp "$(ui_prompt '请选择操作：')" n || return
  case $n in
   1|01) business_domain_update "$t" add douyin;;
   2|02) business_domain_update "$t" add maps;;
   3|03) business_domain_update "$t" add grab;;
   4|04) business_domain_update "$t" add custom;;
   5|05) business_domain_list "$t";;
   6|06) business_domain_update "$t" add;;
   7|07) business_domain_update "$t" delete;;
   8|08) business_dns_test "$t";;
   0|00) return;; *) err '无效选项';; esac
  ui_pause || return
 done
}
# Read-only domain selection and match classification for diagnostics.
business_test_domains(){
 jq -er --arg t "$1" '[.route.rules[]?|select(.inbound==[$t] and .action=="route")|(.domain//[])[],(.domain_suffix//[])[]]|unique|select(length>0)|.[]' "$C"
}
business_domain_matches(){
 jq -e --arg t "$1" --arg d "$2" '
 ($d|ascii_downcase|rtrimstr(".")) as $h |
 any(.route.rules[]?; .inbound==[$t] and .action=="route" and
 (any(.domain[]?; ascii_downcase==$h) or
 any(.domain_suffix[]?; ascii_downcase as $s | $h==$s or ($h|endswith("."+$s)))))
 ' "$C" >/dev/null
}
business_correlate(){
 python3 -u -c 'import sys,re,collections
tag=sys.argv[1]; selected=collections.OrderedDict()
pat=re.compile(r"inbound/[^\[]+\["+re.escape(tag)+r"\]")
for raw in sys.stdin:
 line=re.sub(r"\x1b\[[0-?]*[ -/]*[@-~]","",raw)
 m=re.search(r"\[(\d+)\s+\d+(?:\.\d+)?(?:ns|µs|us|ms|s)\]",line)
 if pat.search(line):
  if m:
   selected[m[1]]=None; selected.move_to_end(m[1])
   if len(selected)>2048: selected.popitem(last=False)
  print(line,end="",flush=True)
 elif m and m[1] in selected:
  print(line,end="",flush=True)' "$1"
}
business_monitor() (
 trap 'exit 0' INT
 echo '按 Ctrl+C 返回；关联同一请求 ID 的入站、路由和出站日志（仅限已观察到的请求）'
 journalctl -u sing-box.service -n 0 -f -o cat | business_correlate "$1"
)
business_proxy_health() (
 local tag=$1 w='' pid='' p host domains domain result code tc tt rc
 umask 077
 trap 'if [[ -n ${pid:-} ]]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi; [[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 trap 'exit 130' INT; trap 'exit 143' TERM
 need jq python3 curl ss sing-box || exit 1
 domains=$(business_test_domains "$tag") || { err '未找到业务测试域名'; exit 1; }
 domain=$(choose_existing '允许域名 HTTPS 测试' "$(head -n1 <<< "$domains")" "$domains") || exit 0
 business_domain_matches "$tag" "$domain" || exit 1
 [[ $domain =~ ^[A-Za-z0-9.-]+$ ]] || { err '测试域名格式无效'; exit 1; }
 w=$(mktemp -d) || exit 1
 node_links "$tag" > "$w/links" || exit 1
 [[ -s $w/links ]] || { err '没有可用分享链接'; exit 1; }
 head -n1 "$w/links" | parse_share_link biz-test > "$w/out" || exit 1
 jq -e '.tls.enabled==true and (.tls.insecure//false)==false' "$w/out" >/dev/null || { err '测试要求 TLS 验证开启'; exit 1; }
 host=$(jq -er --arg t "$tag" '.inbounds[]|select(.tag==$t)|.listen' "$C") || exit 1
 case $host in 0.0.0.0) host=127.0.0.1;; ::) host=::1;; esac
 for p in 10889 10890 10891 10892 10893; do
  [[ -z $(ss -H -lnt "sport = :$p") ]] && break
 done
 [[ -z $(ss -H -lnt "sport = :$p") ]] || { err '没有空闲测试端口'; exit 1; }
 jq -n --slurpfile o "$w/out" --arg h "$host" --argjson p "$p" '{log:{level:"error"},dns:{servers:[{type:"local",tag:"local-dns"}],final:"local-dns"},inbounds:[{type:"mixed",tag:"test-in",listen:"127.0.0.1",listen_port:$p}],outbounds:[($o[0]|.server=$h)],route:{default_domain_resolver:"local-dns",final:"biz-test"}}' > "$w/config.json" || exit 1
 check "$w/config.json" >/dev/null 2>&1 || { err '临时客户端配置检查失败'; exit 1; }
 sing-box run -D "$w" -c "$w/config.json" > "$w/log" 2>&1 & pid=$!
 sleep 2
 kill -0 "$pid" 2>/dev/null || { err '临时客户端启动失败'; exit 1; }
 msg INFO "本机代理测试：$domain（不证明公网可达或计费）"
 if result=$(curl --noproxy '' --proxy "socks5h://127.0.0.1:$p" --connect-timeout 8 --max-time 20 -sS -o /dev/null -w '%{http_code} %{time_connect} %{time_total}' "https://$domain/" 2>/dev/null); then
  read -r code tc tt <<< "$result"
  if [[ $code =~ ^[1-5][0-9][0-9]$ ]]; then
   msg PASS "允许域名 HTTPS 响应 $code；本地 SOCKS 连接 ${tc}s，总耗时 ${tt}s"
   echo '此结果证明该次代理请求成功，不代表整个应用可用。'
  else err '未取得有效 HTTP 响应'; exit 1; fi
 else err '允许域名代理请求失败；请使用关联日志检查 TLS、认证、路由或出站'; exit 1; fi
 if business_domain_matches "$tag" example.com; then
  msg INFO 'SKIP：example.com 已在允许范围内，不执行反向请求'
 else
  if result=$(curl --noproxy '' --proxy "socks5h://127.0.0.1:$p" --connect-timeout 5 --max-time 10 -sS -o /dev/null -w '%{http_code}' https://example.com/ 2>/dev/null); then
   err "非允许域名收到 HTTP $result，请检查路由"; exit 1
  else
   msg INFO '非允许域名未取得响应（符合拒绝预期，单凭失败不能证明拒绝原因）'
  fi
 fi
 echo '公网连通性与运营商计费：未验证'
)
business_health(){
 local t=$1 p addr sni
 manager_core_check || return 1
 p=$(jq -er --arg t "$t" '.inbounds[]|select(.tag==$t)|.listen_port' "$C") || return 1
 addr=$(jq -r --arg t "$t" '.inbounds[]|select(.tag==$t)|.listen' "$C")
 sni=$(jq -r --arg t "$t" '.inbounds[]|select(.tag==$t)|.tls.server_name//empty' "$C")
 local sockets
 echo 'TCP 监听（不证明公网可达或代理认证）：'
 sockets=$(ss -H -lnt "sport = :$p") || return 1
 [[ -n $sockets ]] || { err '没有检测到 TCP 监听'; return 1; }
 printf '%s\n' "$sockets"
 business_dns_test "$t" || return 1
 echo 'TLS 使用节点自身证书；业务域名不用于替代节点 SNI。'
 local c k
 c=$(jq -r --arg t "$t" '.inbounds[]|select(.tag==$t)|.tls.certificate_path//empty' "$C")
 k=$(jq -r --arg t "$t" '.inbounds[]|select(.tag==$t)|.tls.key_path//empty' "$C")
 if [[ -n $c && -n $k && -n $sni ]]; then
  acme_pair_check "$c" "$k" && LC_ALL=C openssl x509 -in "$c" -noout -checkhost "$sni" | grep -q 'does match certificate' || { err '证书检查失败'; return 1; }
  msg OK '节点 TLS 证书有效、私钥及 SNI 匹配（非握手测试）'
 fi
}
business_log_stats(){
 local t=$1
 journalctl -u sing-box.service --since '1 hour ago' --no-pager -o cat | python3 -c 'import re,sys; p=re.compile(r"inbound/[^[]+\["+re.escape(sys.argv[1])+r"\]"); print("最近1小时匹配入站日志行数（非流量字节）：",sum(bool(p.search(x)) for x in sys.stdin))' "$t"
}
business_menu(){
 local n t
 while true; do
  ui_menu_title '免流节点管理'
  business_list
  echo '业务预设不代表运营商免计费；仅用于实际目的域名分流。'
  columns '◆ 节点配置|01 创建免流节点|02 查看现有节点|03 修改业务域名与出站|04 删除指定节点|05 导出节点信息' '◆ 检测与维护|06 业务域名管理|07 TLS 证书管理|08 节点配置及 DNS 检查|09 实时连接日志|10 连接日志统计|11 真实代理 HTTPS 检测'
  ui_separator; columns '00 返回' ''; ui_separator
  read -rp "$(ui_prompt '请选择操作：')" n || return
  case $n in
   1|01) inbound_add vless-ws business;;
   2|02) t=$(business_select) && node_detail_menu "$t"; continue;;
   3|03) t=$(business_select) && business_domain_edit "$t";;
   4|04) business_delete;;
   5|05) t=$(business_select) && node_detail_menu "$t"; continue;;
   6|06) business_domain_menu; continue;;
   7|07) acme_menu; continue;;
   8|08) t=$(business_select) && business_health "$t";;
   9|09) t=$(business_select) && business_monitor "$t";;
   10) t=$(business_select) && business_log_stats "$t";;
   11) t=$(business_select) && business_proxy_health "$t";;
   0|00) return;;
   *) err '无效选项';;
  esac
  ui_pause || return
 done
}
service_menu(){
 local n
 while true; do
  ui_menu_title '安装服务 / 入站管理'
  columns '01 独立代理（初始化）|02 入口中转（初始化）|03 落地服务（初始化）|04 查看现有入站|05 添加协议入站' '06 删除指定入站|07 修改监听端口|08 查看节点信息|09 设置公网地址|10 免流节点管理|00 返回'
  ui_separator
  read -rp "$(ui_prompt '请选择操作：')" n || return
  case $n in
   1|01|2|02|3|03)
    case $n in 1|01) init_role standalone;; 2|02) init_role entry;; *) init_role landing;; esac;;
   4|04) [[ -s $C ]] && inbound_list;;
   5|05) inbound_add;;
   6|06) inbound_delete;;
   7|07) change_port;;
   8|08) node_info_menu; continue;;
   9|09) set_public_address;;
   10) business_menu; continue;;
   0|00) return;;
   *) err '无效选项';;
  esac
 ui_pause || return
 done
}
BBR_CONF=/etc/sysctl.d/99-sb-bbr.conf
BBR_STATE=/var/lib/sb-manager/bbr-original
bbr_status(){
 sysctl net.ipv4.tcp_congestion_control net.ipv4.tcp_available_congestion_control net.core.default_qdisc 2>/dev/null
}
bbr_enable(){
 local old q tmp
 if [[ -e $BBR_CONF || -e $BBR_STATE ]]; then err '已有 BBR 管理记录，请先查看或恢复'; return 1; fi
 old=$(sysctl -n net.ipv4.tcp_congestion_control) && q=$(sysctl -n net.core.default_qdisc) || return 1
 if ! sysctl -n net.ipv4.tcp_available_congestion_control | grep -qw bbr; then
  command -v modprobe >/dev/null && modprobe tcp_bbr 2>/dev/null || :
 fi
 sysctl -n net.ipv4.tcp_available_congestion_control | grep -qw bbr || { err '内核未提供 BBR；容器可能需要宿主机支持'; return 1; }
 confirm '启用 BBR + fq，并写入持久化 sysctl 配置?' || return 0
 mkdir -p "${BBR_STATE%/*}" || return 1
 printf '%s\n%s\n' "$old" "$q" > "$BBR_STATE" || return 1
 tmp=$(mktemp /etc/sysctl.d/.sb-bbr.XXXXXX) || { rm -f "$BBR_STATE"; return 1; }
 printf 'net.core.default_qdisc = fq\nnet.ipv4.tcp_congestion_control = bbr\n' > "$tmp"
 if sysctl -p "$tmp" && mv "$tmp" "$BBR_CONF"; then msg OK 'BBR 已启用'; bbr_status; else
  sysctl -w "net.ipv4.tcp_congestion_control=$old" "net.core.default_qdisc=$q" || :
  rm -f "$tmp"; err '启用失败，已尝试恢复；保留原设置记录'; return 1
 fi
}
bbr_restore(){
 local old q
 [[ -s $BBR_STATE ]] || { err '没有本工具保存的原设置'; return 1; }
 { read -r old; read -r q; } < "$BBR_STATE"
 [[ $old =~ ^[A-Za-z0-9_]+$ && $q =~ ^[A-Za-z0-9_]+$ ]] || return 1
 confirm '恢复启用前的 TCP 拥塞控制和默认队列?' || return 0
 sysctl -w "net.ipv4.tcp_congestion_control=$old" "net.core.default_qdisc=$q" || return 1
 rm -f "$BBR_CONF" "$BBR_STATE"; msg OK '已恢复原运行时设置'; bbr_status
}
bbr_menu(){
 local n
 while true; do ui_menu_title 'BBR 管理'; bbr_status
 columns '01 查看 BBR 状态|02 启用 BBR + fq' '03 恢复原设置|00 返回'
 read -rp "$(ui_prompt '请选择操作：')" n || return
 case $n in 1|01) bbr_status;; 2|02) bbr_enable;; 3|03) bbr_restore;; 0|00) return;; *) err '无效选项';; esac
 ui_pause || return
 done
}
DNS_STATE=/var/lib/sb-manager/dns-original.json
dns_show(){
 [[ -s $C ]] || { err '请先初始化服务'; return 1; }
 jq '{dns,default_domain_resolver:.route.default_domain_resolver,resolve_rules:[.route.rules[]?|select(.action=="resolve")],outbound_resolvers:[.outbounds[]?|select(has("domain_resolver"))|{tag,domain_resolver}]}' "$C"
}
dns_family_test(){
 local family=$1 url ip
 if [[ $family == 4 ]]; then url=https://api.ipify.org; else url=https://api6.ipify.org; fi
 ip=$(curl -"$family" --noproxy '*' -fsS --connect-timeout 4 --max-time 8 "$url" 2>/dev/null) || return 1
 printf '%s' "$ip" | python3 -c 'import ipaddress,sys
try:
 a=ipaddress.ip_address(sys.stdin.read().strip())
 assert a.version==int(sys.argv[1]) and a.is_global and not a.is_multicast
 print(a)
except (ValueError,AssertionError): sys.exit(1)' "$family"
}
dns_network(){
 local v4 v6
 ip -6 addr show scope global; ip -6 route
 v4=$(dns_family_test 4) || v4='不可达或检测接口失败'
 v6=$(dns_family_test 6) || v6='不可达或检测接口失败'
 printf 'IPv4 HTTPS：%s\nIPv6 HTTPS：%s\n' "$v4" "$v6"
}
# Save only DNS-related fields, never passwords or the entire configuration.
# Resolve rules are keyed by their contents excluding strategy, not by array index.
dns_snapshot(){
 [[ -s $DNS_STATE ]] && return 0
 install -d -m 700 /var/lib/sb-manager || return 1
 local t; t=$(mktemp /var/lib/sb-manager/.dns-original.XXXXXX) || return 1
 jq '{dns_present:has("dns"),dns:.dns,default_present:(.route|has("default_domain_resolver")),default_resolver:.route.default_domain_resolver,resolve:[.route.rules[]?|select(.action=="resolve")|{key:del(.strategy),present:has("strategy"),strategy}],outbounds:[.outbounds[]?|select(has("domain_resolver"))|{tag,domain_resolver}]}' "$C" > "$t" && chmod 600 "$t" && mv "$t" "$DNS_STATE" || { rm -f "$t"; return 1; }
}
dns_strategy(){
 local strategy=$1
 [[ -s $C ]] || { err '请先初始化服务'; return 1; }
 case $strategy in ipv4_only|prefer_ipv4|ipv6_only|prefer_ipv6) ;; *) err '无效策略'; return 1;; esac
 echo "将设置 DNS 默认策略及显式 resolve 动作为 $strategy；保留出站节点专用 resolver、DNS 规则及其他配置。"
 echo '此设置不会禁用系统 IPv6，也不会拦截直接请求 IPv6 地址。'
 confirm '备份并应用？sing-box 将短暂重启' || return 0
 dns_snapshot || return 1
 edit --arg s "$strategy" '.dns.strategy=$s | (.route.rules[]?|select(.action=="resolve")|.strategy)=$s | if (.route.default_domain_resolver|type)=="object" then .route.default_domain_resolver.strategy=$s else . end'
}
dns_auto(){
 local v4='' v6='' strategy
 echo '检测 VPS 直连 IPv4 / IPv6 HTTPS（不使用 shell 代理）...'
 v4=$(dns_family_test 4) || :
 v6=$(dns_family_test 6) || :
 printf 'IPv4：%s\nIPv6：%s\n' "$v4" "$v6"
 if [[ -n $v4 && -n $v6 ]]; then strategy=prefer_ipv4
 elif [[ -n $v4 ]]; then strategy=ipv4_only
 elif [[ -n $v6 ]]; then strategy=ipv6_only
 else err '两个检测接口均不可达，无法可靠判断，不修改配置'; return 1; fi
 printf '建议策略：%s（检测结果仅代表当前 HTTPS 可达性）\n' "$strategy"
 dns_strategy "$strategy"
}
# Build modern DNS server objects with literal IP bootstrap and verified TLS SNI.
dns_build_server(){
 local t=$1 a=$2 name=$3 p=$4 path=$5 tag=$6
 jq -n --arg t "$t" --arg a "$a" --arg n "$name" --argjson p "$p" --arg path "$path" --arg tag "$tag" '
 if $t=="local" then {type:"local",tag:$tag}
 else {type:$t,tag:$tag,server:$a,server_port:$p}
 + (if (["tls","https","quic","h3"]|index($t))!=null then {tls:{enabled:true,server_name:$n}} else {} end)
 + (if $t=="https" or $t=="h3" then {path:$path} else {} end) end'
}
dns_server_set() (
 local choice protocol t address secondary='' name='' p=53 path=/dns-query w add='' custom=0
 [[ -s $C ]] || { err '请先初始化服务'; exit 1; }
 ui_menu_title 'DNS 服务商预设'
 columns '01 系统默认 DNS|02 Cloudflare|03 Google|04 Quad9' '05 AdGuard|06 阿里云 DNS|07 DNSPod|08 自定义 DNS'
 columns '00 返回' ''
 read -rp "$(ui_prompt '请选择服务商：')" choice || exit 1
 case $choice in
  0|00) exit 0;;
  1|01) t=local; address='';;
  2|02) address=1.1.1.1; secondary=1.0.0.1; name=cloudflare-dns.com;;
  3|03) address=8.8.8.8; secondary=8.8.4.4; name=dns.google;;
  4|04) address=9.9.9.9; secondary=149.112.112.112; name=dns.quad9.net;;
  5|05) address=94.140.14.14; secondary=94.140.15.15; name=dns.adguard-dns.com;;
  6|06) address=223.5.5.5; secondary=223.6.6.6; name=dns.alidns.com;;
  7|07) address=119.29.29.29; secondary=''; name='';;
  8|08) custom=1; address='';;
  *) err '无效选项'; exit 1;;
 esac
 if [[ $choice != 1 && $choice != 01 ]]; then
  columns '01 UDP|02 TCP|03 DoH' '04 DoT|05 DoQ|06 DoH3'
  protocol=$(ask '选择协议（部分服务商不支持所有协议）' 03) || exit 1
  case $protocol in 1|01) t=udp;; 2|02) t=tcp;; 3|03) t=https; p=443;; 4|04) t=tls; p=853;; 5|05) t=quic; p=853;; 6|06) t=h3; p=443;; *) err '无效协议'; exit 1;; esac
  # Conservative verified presets: other combinations require custom input.
  case "$choice:$t" in
   2:quic|02:quic|3:quic|03:quic|4:quic|04:quic|7:https|07:https|7:tls|07:tls|7:quic|07:quic|7:h3|07:h3|4:h3|04:h3|6:h3|06:h3|3:h3|03:h3)
    err '该预设未确认支持此协议，请选择其他协议或自定义'; exit 1;;
  esac
  if ((custom)); then
   address=$(ask 'DNS 服务器 IP（IPv4/IPv6，不含端口或 URL）' 1.1.1.1) || exit 1
   p=$(ask '端口' "$p") || exit 1
   [[ $p =~ ^[0-9]{1,5}$ ]] && ((10#$p>=1 && 10#$p<=65535)) || { err '端口无效'; exit 1; }
   p=$((10#$p))
   if [[ $t == https || $t == h3 || $t == tls || $t == quic ]]; then
    name=$(ask 'TLS 证书域名（SNI）' '') || exit 1
    [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ && $name == *.* ]] || { err '请输入证书域名'; exit 1; }
   fi
   if [[ $t == https || $t == h3 ]]; then path=$(ask 'HTTPS 查询路径' /dns-query) || exit 1; [[ $path == /* && $path != *[[:space:]]* ]] || exit 1; fi
  fi
  address=$(python3 -c 'import ipaddress,sys; print(ipaddress.ip_address(sys.argv[1]))' "$address" 2>/dev/null) || { err 'DNS IP 无效'; exit 1; }
  # Secondary is explicitly selectable, not a fictitious automatic failover.
  if [[ -n $secondary ]] && confirm "同时保存备用服务器 $secondary（仅供手动切换，不自动故障转移）?"; then add=$secondary; fi
 fi
 jq -e '[.dns.servers[]?|select(.tag=="local-dns")]|length==1' "$C" >/dev/null || { err '未找到唯一 local-dns，拒绝修改'; exit 1; }
 w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT
 dns_build_server "$t" "$address" "$name" "$p" "$path" local-dns > "$w/main" || exit 1
 jq . "$w/main"
 if [[ -n $add ]]; then
  if jq -e 'any(.dns.servers[]?;.tag=="sb-dns-secondary")' "$C" >/dev/null; then err '备用标签已存在，请先通过备用切换或恢复原始 DNS 处理'; exit 1; fi
  dns_build_server "$t" "$add" "$name" "$p" "$path" sb-dns-secondary > "$w/secondary" || exit 1
 else echo null > "$w/secondary"; fi
 confirm '备份并应用 DNS 配置？sing-box 将短暂重启' || exit 0
 dns_snapshot || exit 1
 edit --slurpfile a "$w/main" --slurpfile b "$w/secondary" '(.dns.servers[]|select(.tag=="local-dns"))=$a[0] | if $b[0]!=null then .dns.servers += [$b[0]] else . end'
)
dns_swap(){
 jq -e '([.dns.servers[]?|select(.tag=="local-dns")]|length)==1 and ([.dns.servers[]?|select(.tag=="sb-dns-secondary")]|length)==1' "$C" >/dev/null || { err '未配置唯一主备 DNS'; return 1; }
 confirm '交换主备 DNS 地址（保留标签引用），重启 sing-box?' || return 0
 dns_snapshot || return 1
 edit '(.dns.servers[]|select(.tag=="local-dns")) as $a | (.dns.servers[]|select(.tag=="sb-dns-secondary")) as $b | .dns.servers |= map(if .tag=="local-dns" then ($b|.tag="local-dns") elif .tag=="sb-dns-secondary" then ($a|.tag="sb-dns-secondary") else . end)'
}
# Isolated sing-box instance: use a temporary SOCKS listener and a DNS resolve
# rule, then measure HTTPS success. This is end-to-end latency, not DNS RTT.
dns_probe_configured() (
 local w tag p pid='' url result
 [[ -s $C ]] || exit 1
 w=$(mktemp -d) || exit 1
 trap '[[ -z $pid ]] || { kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; }; rm -rf "$w"' EXIT
 trap 'exit 130' INT; trap 'exit 143' TERM
 for p in 10896 10897 10898; do [[ -z $(ss -H -lnt "sport = :$p") ]] && break; done
 [[ -z $(ss -H -lnt "sport = :$p") ]] || exit 1
 for tag in local-dns sb-dns-secondary; do
  jq -e --arg t "$tag" 'any(.dns.servers[]?;.tag==$t)' "$C" >/dev/null || continue
  jq --arg t "$tag" --argjson p "$p" '{log:{level:"debug"},dns:{servers:[.dns.servers[]|select(.tag==$t)],final:$t},inbounds:[{type:"mixed",tag:"test-in",listen:"127.0.0.1",listen_port:$p}],outbounds:[{type:"direct",tag:"direct"}],route:{default_domain_resolver:$t,rules:[{action:"resolve",server:$t}],final:"direct"}}' "$C" > "$w/config.json" || exit 1
  printf '\n=== %s ===\n' "$tag"
  if ! sing-box check -c "$w/config.json"; then echo '独立测试配置不兼容（可能依赖其他 DNS/出站）'; continue; fi
  sing-box run -D "$w" -c "$w/config.json" > "$w/log" 2>&1 & pid=$!
  sleep 1
  if kill -0 "$pid" 2>/dev/null; then
   for url in https://www.cloudflare.com/ https://www.google.com/; do
    if result=$(curl --noproxy '' --proxy "socks5h://127.0.0.1:$p" -sS -o /dev/null --connect-timeout 5 --max-time 10 -w 'HTTP %{http_code} | 总耗时 %{time_total}s' "$url"); then printf '%s %s\n' "$url" "$result"; else echo "$url 请求失败"; fi
   done
  fi
  kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; pid=''
  grep -Ei 'dns:.*(lookup|exchange)|ERROR' "$w/log" | tail -15 || :
 done
 echo '总耗时包含 DNS、TCP、TLS 和 HTTP；不是纯 DNS 延迟。'
)
dns_lookup_test(){
 local host
 host=$(ask '测试域名' www.cloudflare.com) || return 1
 [[ $host =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || { err '无效域名'; return 1; }
 echo '系统解析器测试（不是 sing-box 内部 DNS）'
 if command -v dig >/dev/null; then
  dig +time=3 +tries=1 "$host" A; dig +time=3 +tries=1 "$host" AAAA
 else
  timeout 8 getent ahostsv4 "$host" || :
  timeout 8 getent ahostsv6 "$host" || :
 fi
 echo 'sing-box 近期 DNS 错误：'
 journalctl -u sing-box -n 300 --no-pager -o cat | grep -Ei 'dns:.*(failed|SERVFAIL)|router: lookup' | tail -20 || :
}
dns_restore(){
 [[ -s $DNS_STATE && -s $C ]] || { err '无 DNS 原始快照'; return 1; }
 echo '恢复首次 DNS 管理前的 DNS 段、默认 resolver 及仍匹配的 resolve 规则策略；不恢复整个配置。'
 confirm '恢复原始 DNS 设置并重启 sing-box?' || return 0
 edit --slurpfile b "$DNS_STATE" '
 $b[0] as $o |
 (if $o.dns_present then .dns=$o.dns else del(.dns) end) |
 (if $o.default_present then .route.default_domain_resolver=$o.default_resolver else del(.route.default_domain_resolver) end) |
 (.route.rules[]?|select(.action=="resolve")) |= (
  . as $r | [$o.resolve[]|select(.key==($r|del(.strategy)))] as $m |
  if ($m|length)==1 then if $m[0].present then .strategy=$m[0].strategy else del(.strategy) end else . end
 )' || return 1
 rm -f "$DNS_STATE"
}
IPV6_CONF=/etc/sysctl.d/99-sb-ipv6.conf
IPV6_STATE=/var/lib/sb-manager/ipv6-original.json
ipv6_status(){
 local p
 echo '系统 IPv6 接口状态（1=禁用，0=启用）：'
 for p in /proc/sys/net/ipv6/conf/*/disable_ipv6; do
  [[ -r $p ]] || continue
  printf '%-20s %s\n' "$(basename "$(dirname "$p")")" "$(cat "$p")"
 done
 ip -6 addr show; ip -6 route show
 [[ ! -e $IPV6_CONF ]] || printf '持久化配置：%s\n' "$IPV6_CONF"
 [[ ! -e $IPV6_STATE ]] || printf '原始状态记录：%s\n' "$IPV6_STATE"
}
ipv6_capture(){
 python3 -c 'import glob,json
d={p.split("/")[-2]:int(open(p).read().strip()) for p in glob.glob("/proc/sys/net/ipv6/conf/*/disable_ipv6")}
assert "all" in d and "default" in d and all(v in (0,1) for v in d.values())
print(json.dumps(d))'
}
ipv6_restore_runtime(){
 python3 - "$1" <<'PYIP6'
import json,sys,pathlib
d=json.load(open(sys.argv[1]))
assert isinstance(d,dict) and "all" in d and "default" in d
assert all(k not in (".","..") and "/" not in k and v in (0,1) for k,v in d.items())
base=pathlib.Path("/proc/sys/net/ipv6/conf")
for k in ["all","default"]+[p.name for p in base.iterdir() if p.name not in ("all","default")]:
 p=base/k/"disable_ipv6"
 if p.exists():
  v=d.get(k,d["default"])
  if int(p.read_text())!=v: p.write_text(str(v)+"\n")
PYIP6
}
ipv6_restore(){
 [[ -s $IPV6_STATE ]] || { err '没有本工具保存的 IPv6 原始状态'; return 1; }
 if [[ "${1:-}" != purge ]]; then
  confirm '恢复原始 IPv6 接口状态并移除本工具的持久化设置？可能影响网络连接' || return 0
 fi
 ipv6_restore_runtime "$IPV6_STATE" || { err '恢复失败，保留记录'; return 1; }
 rm -f -- "$IPV6_CONF" "$IPV6_STATE" || return 1
 msg OK '已恢复记录的 IPv6 状态；地址与路由可能需网络管理器重新获取'
}
ipv6_change() (
 local v=$1 answer w had=0
 [[ -e /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] || { err '内核 IPv6 sysctl 不可用'; exit 1; }
 [[ ! -e $IPV6_CONF || -s $IPV6_STATE ]] || { err '已存在无原始记录的 IPv6 配置，请先手动处理'; exit 1; }
 echo '系统级操作影响所有网卡、IPv6 回环地址及依赖 IPv6 的服务。请使用 IPv4 SSH；容器可能无权限。'
 if [[ $v == 1 ]]; then
  read -rp "$(ui_prompt '确认禁用请输入 DISABLE：')" answer || exit 1
  [[ $answer == DISABLE ]] || exit 0
 else
  confirm '启用所有接口 IPv6 并持久化？' || exit 0
 fi
 w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT
 ipv6_capture > "$w/before" || exit 1
 if [[ -e $IPV6_CONF ]]; then cp -a "$IPV6_CONF" "$w/old" || exit 1; had=1; fi
 install -d -m 700 /var/lib/sb-manager || exit 1
 if [[ ! -s $IPV6_STATE ]]; then install -m 600 "$w/before" "$IPV6_STATE" || exit 1; fi
 printf 'net.ipv6.conf.all.disable_ipv6 = %s\nnet.ipv6.conf.default.disable_ipv6 = %s\nnet.ipv6.conf.lo.disable_ipv6 = %s\n' "$v" "$v" "$v" > "$w/new" || exit 1
 local p ok=1
 for p in /proc/sys/net/ipv6/conf/all/disable_ipv6 /proc/sys/net/ipv6/conf/default/disable_ipv6 /proc/sys/net/ipv6/conf/*/disable_ipv6; do
  [[ -e $p ]] || continue
  if [[ $(cat "$p") != "$v" ]]; then printf '%s\n' "$v" > "$p" || { ok=0; break; }; fi
 done
 if ((ok)) && install -m 644 "$w/new" "$IPV6_CONF"; then msg OK '系统 IPv6 设置已应用'; ipv6_status; exit 0; fi
 err '设置失败，尝试恢复操作前的状态'
 ipv6_restore_runtime "$w/before" || err '运行时恢复失败，请检查权限'
 if ((had)); then cp -a "$w/old" "$IPV6_CONF" || :; else rm -f "$IPV6_CONF" || :; fi
 exit 1
)
IPV6_BLOCK_RULE='{"ip_version":6,"action":"reject","method":"default","no_drop":true}'
ipv6_block_status(){
 [[ -s $C ]] || { err '请先初始化服务'; return 1; }
 jq --argjson r "$IPV6_BLOCK_RULE" '{managed_rule_first:(.route.rules[0]==$r),ipv6_reject_rules:[.route.rules[]?|select(.ip_version==6 and .action=="reject")],dns_strategy:(.dns.strategy//"核心默认")}' "$C"
}
ipv6_block(){
 [[ -s $C ]] || { err '请先初始化服务'; return 1; }
 local op=$1
 if [[ $op == on ]]; then
  confirm '在路由最前面拒绝 IPv6 目标（影响所有入站及中转），重启 sing-box?' || return 0
  edit --argjson r "$IPV6_BLOCK_RULE" '.route.rules=([$r]+[(.route.rules//[])[]|select(.!=$r)])'
 else
  confirm '删除本功能使用的 IPv6 拒绝规则，重启 sing-box？不改变系统 IPv6 或 DNS' || return 0
  edit --argjson r "$IPV6_BLOCK_RULE" '.route.rules |= map(select(.!=$r))'
 fi
}
ipv4_only_mode() (
 local answer w had=0 newstate=0 p ok=1 current
 [[ -s $C ]] || { err '请先初始化服务'; exit 1; }
 [[ -e /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] || { err '内核 IPv6 sysctl 不可用，请分别管理 DNS 和路由'; exit 1; }
 [[ ! -e $IPV6_CONF || -s $IPV6_STATE ]] || { err '已有来源不明的 IPv6 配置，请先手动处理'; exit 1; }
 if [[ -s $POLICY ]] && jq -e '.saved!=null' "$POLICY" >/dev/null; then err '请先恢复智能分流，再启用一键模式'; exit 1; fi
 echo '将设置 DNS 为 ipv4_only、拒绝 IPv6 目标、禁用系统 IPv6。影响所有入站与中转。请使用 IPv4 SSH；IPv6 专用节点可能不可用。'
 echo 'Argo 已配置时另行检查并确认 IPv4 网络修复；不会无条件覆盖现有隧道配置。'
 read -rp "$(ui_prompt '确认请输入 IPV4ONLY：')" answer || exit 1
 [[ $answer == IPV4ONLY ]] || exit 0
 w=$(mktemp -d) || exit 1; trap 'rm -rf "$w"' EXIT
 ipv6_capture > "$w/before" || exit 1
 if [[ -e $IPV6_CONF ]]; then cp -a "$IPV6_CONF" "$w/old" || exit 1; had=1; fi
 jq --argjson r "$IPV6_BLOCK_RULE" '
 .dns.strategy="ipv4_only" |
 (.route.rules[]?|select(.action=="resolve")|.strategy)="ipv4_only" |
 (if (.route.default_domain_resolver|type)=="object" then .route.default_domain_resolver.strategy="ipv4_only" else . end) |
 .route.rules=([$r]+[(.route.rules//[])[]|select(.!=$r)])' "$C" > "$w/new" || exit 1
 check "$w/new" || exit 1
 dns_snapshot || exit 1
 install -d -m 700 /var/lib/sb-manager || exit 1
 if [[ ! -s $IPV6_STATE ]]; then install -m 600 "$w/before" "$IPV6_STATE" || exit 1; newstate=1; fi
 printf 'net.ipv6.conf.all.disable_ipv6 = 1\nnet.ipv6.conf.default.disable_ipv6 = 1\nnet.ipv6.conf.lo.disable_ipv6 = 1\n' > "$w/sysctl"
 for p in /proc/sys/net/ipv6/conf/all/disable_ipv6 /proc/sys/net/ipv6/conf/default/disable_ipv6 /proc/sys/net/ipv6/conf/*/disable_ipv6; do
  [[ -e $p ]] || continue
  if [[ $(cat "$p") != 1 ]]; then printf '1\n' > "$p" || { ok=0; break; }; fi
 done
 if ! ((ok)) || ! install -m 644 "$w/sysctl" "$IPV6_CONF" || ! apply "$w/new"; then
  err '一键模式应用失败，尝试恢复操作前的系统 IPv6 状态'
  if ipv6_restore_runtime "$w/before"; then
   if ((had)); then cp -a "$w/old" "$IPV6_CONF" || exit 1; else rm -f "$IPV6_CONF" || exit 1; fi
   if ((newstate)); then rm -f "$IPV6_STATE"; fi
  else err '系统恢复失败，保留原始状态记录'; fi
  exit 1
 fi
 msg OK '系统 IPv6、DNS 和路由设置已应用'
 if [[ -s $ARGO_UNIT ]]; then
  current=$(systemctl show sb-argo.service -p ExecStart --value 2>/dev/null) || current=''
  if grep -Eq -- '--edge-ip-version[ =]+4([ ;]|$)' <<< "$current"; then echo 'Argo 已配置 IPv4，无需修改'; argo_health || :
  else echo 'Argo 尚未显式设置 IPv4；可确认执行 IPv4 自动修复'; argo_network_set repair || { err 'Argo 修复未成功；其余三项已应用，请单独检查'; exit 1; }; fi
 fi
 echo '恢复方法：19 解除路由拦截、10 恢复 DNS、15 恢复系统 IPv6；Argo 网络参数在菜单 36 单独管理。'
)
dns_menu(){
 local n
 while true; do
 ui_menu_title 'DNS 与 IPv6 管理'
 if [[ -s $C ]]; then jq -r '"默认 DNS 策略："+(.dns.strategy//"核心默认")' "$C"; fi
 columns '01 查看当前 DNS 配置|02 检测 IPv4 / IPv6|03 自动选择解析策略|04 仅使用 IPv4|05 优先使用 IPv4|06 仅使用 IPv6' '07 优先使用 IPv6|08 设置 DNS 服务器|09 DNS 解析测试|10 恢复原始 DNS 配置|11 主备 DNS 切换|12 DNS 连通及耗时测试'
 columns '13 系统 IPv6 状态|14 禁用系统 IPv6' '15 恢复系统 IPv6|16 启用系统 IPv6'
 columns '17 IPv6 拦截状态|18 拦截 IPv6 流量' '19 解除 IPv6 拦截|20 一键 IPv4-only 模式'
 columns '00 返回' ''
 read -rp "$(ui_prompt '请选择操作：')" n || return
 case $n in
  1|01) dns_show;; 2|02) dns_network;; 3|03) dns_auto;; 4|04) dns_strategy ipv4_only;; 5|05) dns_strategy prefer_ipv4;;
  6|06) dns_strategy ipv6_only;; 7|07) dns_strategy prefer_ipv6;; 8|08) dns_server_set;; 9|09) dns_lookup_test;; 10) dns_restore;; 11) dns_swap;; 12) dns_probe_configured;; 13) ipv6_status;; 14) ipv6_change 1;; 15) ipv6_restore;; 16) ipv6_change 0;; 17) ipv6_block_status;; 18) ipv6_block on;; 19) ipv6_block off;; 20) ipv4_only_mode;;
  0|00) return;; *) err '无效选项';;
 esac
 ui_pause || return
 done
}
# Use distro packaged Certbot, with a separate ACME state directory and timer.
ACME_DIR=/var/lib/sb-manager/acme
ACME_LIVE=/var/lib/sb-manager/acme/config/live
ACME_DEPLOY=/etc/sing-box/cert
ACME_HOOK=/var/lib/sb-manager/acme/deploy-domain
acme_cmd(){ certbot --config-dir "$ACME_DIR/config" --work-dir "$ACME_DIR/work" --logs-dir "$ACME_DIR/logs" "$@"; }
acme_domain(){
 python3 -c 'import re,sys
s=sys.argv[1].lower().rstrip(".")
assert len(s)<=253 and "." in s and all(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?",x) for x in s.split("."))
print(s)' "$1" 2>/dev/null
}
acme_install(){
 apt-get install -y certbot python3-certbot-dns-cloudflare ca-certificates openssl || return 1
 install -d -m 700 "$ACME_DIR" "$ACME_DIR/config" "$ACME_DIR/work" "$ACME_DIR/logs"
}
acme_issue(){
 local mode=$1 domain email token cred
 local -a args names
 need certbot openssl python3 || return 1
 domain=$(ask '域名（不含协议、端口、星号）' '') || return 1
 domain=$(acme_domain "$domain") || { err '域名格式错误'; return 1; }
 email=$(ask 'ACME 联系邮箱' '') || return 1
 [[ $email =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] || { err '邮箱格式错误'; return 1; }
 install -d -m 700 "$ACME_DIR" || return 1
 [[ ! -e $ACME_DIR/config/renewal/$domain.conf ]] || { err '已有同名证书，请使用续期'; return 1; }
 names=(-d "$domain")
 args=(--server https://acme-v02.api.letsencrypt.org/directory --cert-name "$domain" --key-type ecdsa --elliptic-curve secp256r1 --reuse-key --agree-tos --non-interactive --email "$email")
 if [[ $mode == http ]]; then
  [[ -z $(ss -H -lnt 'sport = :80') ]] || { err 'TCP 80 已被占用，不自动停止其他服务'; return 1; }
  echo 'HTTP-01 要求公网 DNS A/AAAA 正确指向本机且 TCP 80 可达；请检查防火墙与 CDN。'
  confirm '确认 HTTP-01 验证条件已满足?' || return 0
  args+=(--standalone --preferred-challenges http)
 else
  cred="$ACME_DIR/$domain.cloudflare.ini"
  echo 'Cloudflare Token 仅授权对应 Zone 的 DNS Edit / Zone Read；不会显示或写入日志。'
  read -rsp "$(ui_prompt 'Cloudflare API Token: ')" token || return 1
  echo
  [[ $token =~ ^[A-Za-z0-9_-]+$ ]] || { err 'Token 格式无效'; return 1; }
  [[ ! -e $cred ]] || { err '已有凭据文件，请先检查，不覆盖'; return 1; }
  (umask 077; printf 'dns_cloudflare_api_token = %s\n' "$token" > "$cred") || return 1
  unset token
  args+=(--dns-cloudflare --dns-cloudflare-credentials "$cred" --dns-cloudflare-propagation-seconds 60)
  [[ $mode != wildcard ]] || names+=(-d "*.$domain")
 fi
 if acme_cmd certonly "${args[@]}" "${names[@]}"; then
  msg OK "证书已签发：$ACME_LIVE/$domain"
  echo '尚未部署，不影响当前节点。可选择 08 部署及 10 启用自动续期。'
 else
  if [[ $mode != http && ! -e $ACME_DIR/config/renewal/$domain.conf ]]; then rm -f -- "$cred"; fi
  err '签发失败，请检查验证记录、端口或 API 权限'
 fi
}
acme_select(){
 local domain d rows=''
 for d in "$ACME_LIVE"/*; do
  [[ -s $d/fullchain.pem && -s $d/privkey.pem ]] || continue
  rows+="${d##*/}"$'\n'
 done
 domain=$(choose_existing '证书' '' "$rows") || return 1
 domain=$(acme_domain "$domain") || return 1
 [[ -s $ACME_LIVE/$domain/fullchain.pem && -s $ACME_LIVE/$domain/privkey.pem ]] || { err '证书不存在'; return 1; }
 printf '%s' "$domain"
}
acme_pair_check(){
 local c=$1 k=$2 a b
 openssl x509 -in "$c" -noout -checkend 0 >/dev/null || return 1
 a=$(openssl x509 -in "$c" -pubkey -noout) || return 1
 b=$(openssl pkey -in "$k" -pubout) || return 1
 [[ $a == "$b" ]] || { err '证书和私钥不匹配'; return 1; }
}
acme_deploy_pair() (
 local c=$1 k=$2 domain=$3 mode=$4 w='' oldpin newpin active=0 old='' u g new_sni='' mismatch=0
 [[ -s $C ]] || { err '请先初始化代理服务'; exit 1; }
 need openssl jq flock || exit 1
 install -d -m 700 "$ACME_DIR" || exit 1
 exec 9>"$ACME_DIR/deploy.lock"; flock -n 9 || { err '证书部署正在进行'; exit 1; }
 acme_pair_check "$c" "$k" || exit 1
 # Only replace the shared pair already used by manager-created TLS inbounds.
 jq -e 'any(.inbounds[]?;.tls.certificate_path=="/etc/sing-box/cert/fullchain.pem" and .tls.key_path=="/etc/sing-box/cert/server.key")' "$C" >/dev/null || { err '没有使用共享证书路径的入站，拒绝部署'; exit 1; }
 if jq -e 'any(.inbounds[]?; ((.tls.certificate_path=="/etc/sing-box/cert/fullchain.pem") != (.tls.key_path=="/etc/sing-box/cert/server.key")))' "$C" >/dev/null; then err '有入站仅引用共享证书或私钥之一，拒绝替换'; exit 1; fi
 [[ -s $ACME_DEPLOY/fullchain.pem && -s $ACME_DEPLOY/server.key ]] || { err '共享证书不完整'; exit 1; }
 oldpin=$(pin "$ACME_DEPLOY/fullchain.pem") || exit 1
 newpin=$(pin "$c") || exit 1
 if [[ $mode == auto && $oldpin != "$newpin" ]]; then err '自动部署拒绝变更 SPKI 指纹，请手动确认'; exit 1; fi
 if [[ $mode != auto ]]; then
  printf '旧 SPKI: %s\n新 SPKI: %s\n' "$oldpin" "$newpin"
  jq -r '.inbounds[]?|select(.tls.certificate_path=="/etc/sing-box/cert/fullchain.pem")|[.tag,.tls.server_name]|@tsv' "$C"
  echo '客户端须使用证书覆盖的 SNI；原有公钥固定客户端可能需要更新。'
  confirm '继续检查证书覆盖范围并准备部署？' || exit 0
 fi
 # Require existing SNI to match the new certificate, including wildcard matching.
 while IFS= read -r u; do
  [[ -n $u ]] || continue
  if ! openssl x509 -in "$c" -noout -checkhost "$u" | grep -q 'does match certificate'; then echo "证书不覆盖现有 SNI：$u"; mismatch=1; fi
 done < <(jq -r '.inbounds[]?|select(.tls.certificate_path=="/etc/sing-box/cert/fullchain.pem")|.tls.server_name//empty' "$C")
 if ((mismatch)); then
  [[ $mode != auto ]] || { err '自动部署拒绝修改 SNI'; exit 1; }
  new_sni=$(ask '输入新证书覆盖的 SNI（会更新共享证书入站）' "$domain") || exit 1
  new_sni=$(acme_domain "$new_sni") || exit 1
  openssl x509 -in "$c" -noout -checkhost "$new_sni" | grep -q 'does match certificate' || { err '证书不覆盖新 SNI'; exit 1; }
  echo '现有客户端需同步修改 SNI；公网地址、端口、密码不变。'
  confirm "将共享证书入站 SNI 更新为 $new_sni 并部署?" || exit 0
 fi
 w=$(mktemp -d) || exit 1; trap 'rm -rf -- "$w"' EXIT
 old=$(backup) || exit 1
 cp -a "$ACME_DEPLOY/fullchain.pem" "$w/oldcert" && cp -a "$ACME_DEPLOY/server.key" "$w/oldkey" && cp -a "$C" "$w/oldconfig" || exit 1
 if [[ -n $new_sni ]]; then
  jq --arg n "$new_sni" '(.inbounds[]|select(.tls.certificate_path=="/etc/sing-box/cert/fullchain.pem" and .tls.key_path=="/etc/sing-box/cert/server.key")|.tls.server_name)=$n' "$C" > "$w/newconfig" || exit 1
 fi
 systemctl is-active --quiet sing-box && active=1
 u=$(systemctl show sing-box -p User --value); u=${u:-root}
 g=$(systemctl show sing-box -p Group --value); g=${g:-$(id -gn "$u")}
 if install -o root -g "$g" -m 644 "$c" "$ACME_DEPLOY/fullchain.pem.new" &&
    install -o root -g "$g" -m 640 "$k" "$ACME_DEPLOY/server.key.new" &&
    mv -f "$ACME_DEPLOY/fullchain.pem.new" "$ACME_DEPLOY/fullchain.pem" &&
    mv -f "$ACME_DEPLOY/server.key.new" "$ACME_DEPLOY/server.key" &&
    { [[ -z $new_sni ]] || { install -o root -g "$g" -m 640 "$w/newconfig" "$C.new" && mv -f "$C.new" "$C"; }; } &&
    sing-box check -C /etc/sing-box &&
    { ((active==0)) || { systemctl restart sing-box && sleep 2 && systemctl is-active --quiet sing-box; }; }; then
  if [[ $mode != auto ]]; then
   if [[ -n $domain ]]; then printf '%s\n' "$domain" > "$ACME_HOOK" || { err "证书已部署，但自动部署绑定保存失败"; exit 1; }; else rm -f "$ACME_HOOK" || exit 1; fi
  fi
  msg OK "证书已部署，备份：$old"; exit 0
 fi
 rm -f "$ACME_DEPLOY/fullchain.pem.new" "$ACME_DEPLOY/server.key.new" "$C.new"
 cp -a "$w/oldconfig" "$C" || { err "配置恢复失败，备份：$old"; exit 1; }
 cp -a "$w/oldcert" "$ACME_DEPLOY/fullchain.pem" && cp -a "$w/oldkey" "$ACME_DEPLOY/server.key" || { err "恢复失败，备份：$old"; exit 1; }
 if ((active)); then systemctl restart sing-box || :; fi
 err "证书部署失败，已尝试恢复，备份：$old"
)
acme_deploy(){
 local d; d=$(acme_select) || return 1
 acme_deploy_pair "$ACME_LIVE/$d/fullchain.pem" "$ACME_LIVE/$d/privkey.pem" "$d" manual
}
acme_import(){
 local c k
 c=$(ask '完整证书链文件路径' '') || return 1
 k=$(ask '私钥文件路径' '') || return 1
 [[ -f $c && -f $k ]] || return 1
 acme_deploy_pair "$c" "$k" '' manual
}
acme_restore(){
 local dir
 dir=$(select_backup cert) || return 1
 [[ -s $dir/sing-box/cert/fullchain.pem && -s $dir/sing-box/cert/server.key ]] || { err '备份没有完整证书'; return 1; }
 acme_deploy_pair "$dir/sing-box/cert/fullchain.pem" "$dir/sing-box/cert/server.key" '' manual
}
acme_auto_deploy(){
 local d
 [[ -s $ACME_HOOK ]] || return 0
 IFS= read -r d < "$ACME_HOOK" || return 1
 [[ $(acme_domain "$d") == "$d" ]] || return 1
 # Do not restart if deployed files are unchanged.
 if cmp -s "$ACME_LIVE/$d/fullchain.pem" "$ACME_DEPLOY/fullchain.pem" && cmp -s "$ACME_LIVE/$d/privkey.pem" "$ACME_DEPLOY/server.key"; then return 0; fi
 acme_deploy_pair "$ACME_LIVE/$d/fullchain.pem" "$ACME_LIVE/$d/privkey.pem" "$d" auto
}
# Bind independent copies by certificate directory, not by transient menu index.
ACME_BINDINGS="$ACME_DIR/independent.json"
acme_bindings(){
 if [[ -f $ACME_BINDINGS ]]; then jq -e 'type=="object"' "$ACME_BINDINGS" >/dev/null && cat "$ACME_BINDINGS"; else echo '{}'; fi
}
acme_binding_edit() (
 local dir=$1 domain=$2 tmp
 umask 077
 install -d -m 700 "$ACME_DIR" || exit 1
 exec 9>"$ACME_DIR/deploy.lock"; flock -n 9 || { err '证书部署正在进行'; exit 1; }
 tmp=$(mktemp "$ACME_DIR/.bindings.XXXXXX") || exit 1
 if acme_bindings | jq --arg p "$dir" --arg d "$domain" 'if $d=="" then del(.[$p]) else .[$p]=$d end' > "$tmp"; then
  mv -f "$tmp" "$ACME_BINDINGS" || { rm -f "$tmp"; exit 1; }
 else rm -f "$tmp"; exit 1; fi
)
acme_independent_dir(){
 local tag dir
 tag=$(select_inbound '独立证书入站' '') || return 1
 dir=$(jq -er --arg t "$tag" '.inbounds[]|select(.tag==$t)|.tls.certificate_path|select(type=="string")|sub("/fullchain.pem$";"")' "$C") || return 1
 [[ $dir =~ ^/etc/sing-box/cert/inbound-[A-Za-z0-9_.-]+$ && -d $dir && ! -L $dir ]] || { err '仅支持管理器独立证书目录'; return 1; }
 printf '%s' "$dir"
}
acme_independent_validate(){
 local dir=$1 domain=$2 c k name names
 [[ $dir =~ ^/etc/sing-box/cert/inbound-[A-Za-z0-9_.-]+$ && -d $dir && ! -L $dir ]] || return 1
 [[ $(acme_domain "$domain") == "$domain" ]] || return 1
 c="$ACME_LIVE/$domain/fullchain.pem"; k="$ACME_LIVE/$domain/privkey.pem"
 [[ -f $dir/fullchain.pem && ! -L $dir/fullchain.pem && -f $dir/server.key && ! -L $dir/server.key ]] || return 1
 acme_pair_check "$c" "$k" || return 1
 [[ $(pin "$c") == "$(pin "$dir/fullchain.pem")" && -n $(pin "$c") ]] || { err 'SPKI 变化，拒绝自动部署'; return 1; }
 names=$(jq -er --arg c "$dir/fullchain.pem" --arg k "$dir/server.key" '
 [.inbounds[]?|select(.tls.certificate_path==$c or .tls.key_path==$k)] |
 select(length>0 and all(.[];.tls.certificate_path==$c and .tls.key_path==$k and (.tls.server_name|type=="string" and length>0))) | .[].tls.server_name' "$C") || return 1
 while IFS= read -r name; do
  LC_ALL=C openssl x509 -in "$c" -noout -checkhost "$name" | grep -q 'does match certificate' || { err "证书不覆盖 $name"; return 1; }
 done <<< "$names"
}
acme_independent_bind(){
 local dir domain
 dir=$(acme_independent_dir) || return 1
 domain=$(acme_select) || return 1
 acme_independent_validate "$dir" "$domain" || { err '绑定校验失败，仅允许相同公钥和匹配 SNI 的证书'; return 1; }
 confirm "绑定 $dir 至 $domain 的自动续期？" || return 0
 acme_binding_edit "$dir" "$domain"
}
acme_independent_unbind(){
 local rows dir
 rows=$(acme_bindings | jq -r 'to_entries[]|[.key,.value]|@tsv') || return 1
 dir=$(choose_existing '解除绑定' '' "$rows") || return 1
 confirm '解除绑定（保留当前证书文件）？' || return 0
 acme_binding_edit "$dir" ''
}
acme_independent_deploy() (
 local dir=$1 domain=$2 active=0 u g old c k
 w=''
 exec 9>"$ACME_DIR/deploy.lock"; flock -n 9 || exit 1
 # Recheck binding while locked; stale selections must not deploy.
 [[ $(acme_bindings | jq -r --arg p "$dir" '.[$p]//empty') == "$domain" ]] || exit 1
 acme_independent_validate "$dir" "$domain" || exit 1
 c="$ACME_LIVE/$domain/fullchain.pem"; k="$ACME_LIVE/$domain/privkey.pem"
 if cmp -s "$c" "$dir/fullchain.pem" && cmp -s "$k" "$dir/server.key"; then exit 0; fi
 umask 077; w=$(mktemp -d) || exit 1
 trap '[[ -z ${w:-} ]] || rm -rf -- "$w"' EXIT
 old=$(backup) || exit 1
 cp -a "$dir/fullchain.pem" "$w/cert" && cp -a "$dir/server.key" "$w/key" || exit 1
 u=$(systemctl show sing-box -p User --value); u=${u:-root}
 g=$(systemctl show sing-box -p Group --value); g=${g:-$(id -gn "$u")}
 systemctl is-active --quiet sing-box && active=1
 # Stage in the destination filesystem; rollback on validation/restart failure.
 if install -o root -g "$g" -m 644 "$c" "$dir/fullchain.pem.next" &&
    install -o root -g "$g" -m 640 "$k" "$dir/server.key.next" &&
    mv -fT "$dir/fullchain.pem.next" "$dir/fullchain.pem" &&
    mv -fT "$dir/server.key.next" "$dir/server.key" &&
    sing-box check -C /etc/sing-box &&
    { ((active==0)) || { systemctl restart sing-box && sleep 2 && systemctl is-active --quiet sing-box; }; }; then
  msg OK "独立证书已更新：$dir；备份：$old"; exit 0
 fi
 rm -f -- "$dir/fullchain.pem.next" "$dir/server.key.next"
 if cp -a "$w/cert" "$dir/fullchain.pem" && cp -a "$w/key" "$dir/server.key"; then
  ((active==0)) || systemctl restart sing-box || :
 else err "证书恢复失败，请使用备份 $old" || :; fi
 err '独立证书部署失败'; exit 1
)
acme_independent_auto(){
 local rows dir domain rc=0
 rows=$(acme_bindings | jq -r 'to_entries[]|[.key,.value]|@tsv') || return 1
 while IFS=$'\t' read -r dir domain; do
  [[ -n $dir ]] || continue
  acme_independent_deploy "$dir" "$domain" || rc=1
 done <<< "$rows"
 return "$rc"
}
acme_dry_run(){
 need certbot || return 1
 confirm '使用 ACME staging 模拟续期？不部署测试证书，但会进行真实域名验证。' || return 0
 acme_cmd renew --dry-run --non-interactive
}
acme_renew(){
 need certbot || return 1
 local rc=0
 acme_cmd renew --non-interactive || rc=1
 acme_auto_deploy || rc=1
 acme_independent_auto || rc=1
 return "$rc"
}
acme_timer(){
 local op
 op=$(ask '自动续期 enable/disable/status' status) || return 1
 case $op in
 enable)
  [[ -x /usr/local/bin/sb ]] || { err '请先安装管理器'; return 1; }
  need certbot || return 1
  confirm '启用独立自动续期定时器（每日两次）?' || return 0
  cat > /etc/systemd/system/sb-cert-renew.service <<'UNIT'
[Unit]
Description=sb-manager ACME renewal
[Service]
Type=oneshot
ExecStart=/usr/local/bin/sb cert-renew
UNIT
  cat > /etc/systemd/system/sb-cert-renew.timer <<'UNIT'
[Unit]
Description=sb-manager ACME renewal timer
[Timer]
OnCalendar=*-*-* 00,12:00:00
RandomizedDelaySec=3600
Persistent=true
[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload && systemctl enable --now sb-cert-renew.timer;;
 disable) systemctl disable --now sb-cert-renew.timer;;
 status) systemctl list-timers --all sb-cert-renew.timer; systemctl status sb-cert-renew.timer --no-pager || :;;
 *) err '无效选项';;
 esac
}
acme_info(){
 local c=$ACME_DEPLOY/fullchain.pem
 [[ -s $c ]] && openssl x509 -in "$c" -noout -subject -issuer -dates -ext subjectAltName
 if command -v certbot >/dev/null; then acme_cmd certificates; fi
}
acme_expiry(){
 local c
 for c in "$ACME_DEPLOY/fullchain.pem" "$ACME_LIVE"/*/fullchain.pem; do
  [[ -s $c ]] || continue
  printf '%s: ' "$c"; openssl x509 -in "$c" -noout -enddate
  openssl x509 -in "$c" -noout -checkend 2592000 || :
 done
}
acme_verify(){
 local d p
 d=$(ask 'TLS 域名' '') || return 1; d=$(acme_domain "$d") || return 1
 p=$(ask 'TCP 端口' 443) || return 1; port "$p" || return 1
 timeout 15 openssl s_client -connect "$d:$p" -servername "$d" -verify_hostname "$d" -verify_return_error -brief </dev/null
}
acme_delete(){
 local d
 d=$(acme_select) || return 1
 if [[ -s $ACME_HOOK ]] && grep -Fxq "$d" "$ACME_HOOK"; then err '证书仍绑定自动部署，先部署其他证书或恢复原始证书'; return 1; fi
 if acme_bindings | jq -e --arg d "$d" 'any(.[];.==$d)' >/dev/null; then err '证书仍有独立续期绑定'; return 1; fi
 confirm "删除 ACME 证书 $d（不撤销、不删除已部署副本）?" || return 0
 acme_cmd delete --cert-name "$d" --non-interactive && rm -f -- "$ACME_DIR/$d.cloudflare.ini"
}
acme_menu(){
 local n
 while true; do
 ui_menu_title 'TLS 证书管理'
 columns '01 安装 ACME 工具|02 HTTP-01 域名签发|03 Cloudflare DNS 签发|04 通配符证书签发|05 导入已有证书|06 查看证书信息|07 查看证书有效期' '08 部署证书至节点|09 手动续期证书|10 自动续期管理|11 证书公钥指纹|12 TCP TLS 连接验证|13 恢复备份证书|14 删除 ACME 证书|15 独立证书续期绑定|16 查看续期绑定|17 解除续期绑定|18 模拟续期测试'
 columns '00 返回' ''
 read -rp "$(ui_prompt '请选择操作：')" n || return
 case $n in
  1|01) acme_install;; 2|02) acme_issue http;; 3|03) acme_issue dns;; 4|04) acme_issue wildcard;; 5|05) acme_import;; 6|06) acme_info;; 7|07) acme_expiry;;
  8|08) acme_deploy;; 9|09) acme_renew;; 10) acme_timer;; 11) pin "$ACME_DEPLOY/fullchain.pem"; echo;; 12) acme_verify;; 13) acme_restore;; 14) acme_delete;; 15) acme_independent_bind;; 16) acme_bindings;; 17) acme_independent_unbind;; 18) acme_dry_run;; 0|00) return;; *) err '无效选项';;
 esac
 ui_pause || return
 done
}
# Dedicated Fail2ban jail. Only REALITY invalid handshake messages are eligible.
SEC_JAIL=sb-reality
SEC_FILTER=/etc/fail2ban/filter.d/sb-reality.conf
SEC_CONF=/etc/fail2ban/jail.d/sb-reality.local
SEC_STATE=/var/lib/sb-manager/security.json
sec_ports(){
 [[ -s $C ]] || return 1
 jq -er '[.inbounds[]?|select(.type=="vless" and .tls.reality.enabled==true)|.listen_port]|unique|select(length>0)|map(tostring)|join(",")' "$C"
}
sec_ip(){
 python3 -c 'import ipaddress,sys; print(ipaddress.ip_address(sys.argv[1]))' "$1" 2>/dev/null
}
sec_status(){
 echo 'REALITY TCP 端口：'
 sec_ports || :
 if [[ -s $SEC_STATE ]]; then jq . "$SEC_STATE"; fi
 if command -v fail2ban-client >/dev/null; then
  fail2ban-client status "$SEC_JAIL" || :
 else echo '未安装 Fail2ban'; fi
}
sec_stats(){
 local m
 m=$(ask '统计最近分钟数（1-1440）' 60) || return 1
 [[ $m =~ ^[0-9]{1,4}$ ]] && ((10#$m>=1 && 10#$m<=1440)) || return 1
 journalctl -u sing-box.service --since "$((10#$m)) minutes ago" --no-pager -o cat |
 python3 -c 'import re,sys,ipaddress,collections
c=collections.Counter()
for l in sys.stdin:
 m=re.search(r"inbound/vless\[[^]]+\]: process connection from (\[[0-9a-fA-F:]+\]|[0-9.]+):\d+: TLS handshake: REALITY: processed invalid connection\s*$",l)
 if m:
  try: c[str(ipaddress.ip_address(m.group(1).strip("[]")))]+=1
  except ValueError: pass
for ip,n in c.most_common(30): print(f"{n:6d}  {ip}")
print(f"无效握手日志总数：{sum(c.values())}；不是攻击次数。")'
}
sec_install(){
 apt-get install -y fail2ban nftables python3-systemd || return 1
 systemctl enable --now fail2ban.service
}
sec_configure(){
 local enabled=$1 ports w tries window ban ignore current sship='' tag
 need fail2ban-client fail2ban-regex nft jq python3 || return 1
 ports=$(sec_ports) || { err '没有 REALITY TCP 入站'; return 1; }
 [[ $ports =~ ^[0-9]+(,[0-9]+)*$ ]] || return 1
 # Never apply a jail to an SSH port, even if a custom config claims it.
 local sshports
 sshports=$(ss -H -lntp | awk '/sshd/ {n=split($4,a,":"); print a[n]}' | sort -u)
 if [[ -n $sshports ]]; then
  while IFS= read -r tag; do
   if [[ ",$ports," == *",$tag,"* ]]; then err 'REALITY 端口与 SSH 监听重叠，拒绝启用'; return 1; fi
  done <<< "$sshports"
 fi
 if [[ -e $SEC_CONF || -e $SEC_FILTER ]]; then
  [[ -s $SEC_STATE ]] || { err '存在同名未知防护配置，拒绝覆盖'; return 1; }
 fi
 w=$(mktemp -d) || return 1
 if [[ -s $SEC_STATE ]]; then
  tries=$(jq -r '.maxretry' "$SEC_STATE"); window=$(jq -r '.findtime' "$SEC_STATE"); ban=$(jq -r '.bantime' "$SEC_STATE"); ignore=$(jq -r '.ignoreip' "$SEC_STATE")
 else tries=20; window=60; ban=600; ignore='127.0.0.0/8 ::1'; fi
 if [[ -n ${SSH_CONNECTION:-} ]]; then
  sship=${SSH_CONNECTION%% *}; sship=$(sec_ip "$sship") || sship=''
  [[ -z $sship ]] || ignore="$ignore $sship"
 fi
 if [[ $enabled == tune ]]; then
  tries=$(ask '无效握手次数阈值' "$tries") || { rm -rf "$w"; return 1; }
  window=$(ask '统计窗口（秒）' "$window") || { rm -rf "$w"; return 1; }
  ban=$(ask '封禁时长（秒）' "$ban") || { rm -rf "$w"; return 1; }
  enabled=false
  if [[ -s $SEC_STATE ]]; then enabled=$(jq -r '.enabled' "$SEC_STATE"); fi
 elif [[ $enabled == whitelist ]]; then
  ignore=$(ask '白名单 IP/CIDR（空格分隔）' "$ignore") || { rm -rf "$w"; return 1; }
  enabled=false
  if [[ -s $SEC_STATE ]]; then enabled=$(jq -r '.enabled' "$SEC_STATE"); fi
 fi
 if ! [[ $tries =~ ^[1-9][0-9]{0,3}$ && $window =~ ^[1-9][0-9]{0,5}$ && $ban =~ ^[1-9][0-9]{0,6}$ && ( $enabled == true || $enabled == false ) ]]; then rm -rf "$w"; err '参数无效'; return 1; fi
 ignore=$(python3 -c 'import ipaddress,sys
a=["127.0.0.0/8","::1"]+sys.argv[1].split()
print(" ".join(dict.fromkeys(str(ipaddress.ip_network(x,strict=False)) for x in a)))' "$ignore" 2>/dev/null) || { rm -rf "$w"; err '白名单无效'; return 1; }
 if [[ -n $sship ]]; then ignore="$ignore $sship"; fi
 cat > "$w/filter" <<'FILTER'
# Managed by sb-manager
[Definition]
failregex = ^.*\binbound/vless\[[^]]+\]: process connection from <HOST>:\d+: TLS handshake: REALITY: processed invalid connection\s*$
ignoreregex =
journalmatch = _SYSTEMD_UNIT=sing-box.service
FILTER
 cat > "$w/jail" <<JAIL
# Managed by sb-manager
[$SEC_JAIL]
enabled = $enabled
filter = sb-reality
backend = systemd
usedns = no
port = $ports
protocol = tcp
banaction = nftables-multiport
maxretry = $tries
findtime = $window
bantime = $ban
ignoreip = $ignore
JAIL
 echo "REALITY TCP 端口 $ports；阈值 $tries / $window 秒；封禁 $ban 秒；启用=$enabled"
 echo "白名单：$ignore"
 echo '仅限制匹配的 REALITY TCP 端口；不封禁 EOF、普通超时或 QUIC 取消。启用前确认自己的客户端已加入白名单。'
 confirm '应用独立 Fail2ban 防护配置？' || { rm -rf "$w"; return 0; }
 [[ ! -e $SEC_FILTER ]] || cp -a "$SEC_FILTER" "$w/oldfilter" || { rm -rf "$w"; return 1; }
 [[ ! -e $SEC_CONF ]] || cp -a "$SEC_CONF" "$w/oldjail" || { rm -rf "$w"; return 1; }
 if install -m 644 "$w/filter" "$SEC_FILTER" && install -m 644 "$w/jail" "$SEC_CONF" && fail2ban-client -t && fail2ban-client reload; then
  install -d -m 700 /var/lib/sb-manager
  jq -n --argjson enabled "$enabled" --argjson maxretry "$tries" --argjson findtime "$window" --argjson bantime "$ban" --arg ignoreip "$ignore" --arg ports "$ports" '{$enabled,$maxretry,$findtime,$bantime,$ignoreip,$ports}' > "$SEC_STATE"
  local rc=$?
  rm -rf "$w"; return "$rc"
 fi
 if [[ -e $w/oldfilter ]]; then cp -a "$w/oldfilter" "$SEC_FILTER"; else rm -f "$SEC_FILTER"; fi
 if [[ -e $w/oldjail ]]; then cp -a "$w/oldjail" "$SEC_CONF"; else rm -f "$SEC_CONF"; fi
 fail2ban-client reload || :
 rm -rf "$w"; err '防护配置应用失败，已尝试恢复'
}
sec_manual(){
 local op=$1 ip
 ip=$(ask 'IP 地址' '') || return 1
 ip=$(sec_ip "$ip") || { err 'IP 无效'; return 1; }
 if [[ $op == banip ]]; then
  [[ -s $SEC_STATE ]] || return 1
  python3 -c 'import ipaddress,sys
a=ipaddress.ip_address(sys.argv[1])
assert not a.is_loopback and not any(a in ipaddress.ip_network(x,strict=False) for x in sys.argv[2].split())' "$ip" "$(jq -r '.ignoreip' "$SEC_STATE")" 2>/dev/null || { err '拒绝封禁白名单地址'; return 1; }
  if [[ -n ${SSH_CONNECTION:-} && $ip == "${SSH_CONNECTION%% *}" ]]; then err '拒绝封禁当前 SSH 来源'; return 1; fi
 fi
 confirm "执行 $op $ip（仅本工具 REALITY jail）?" || return 0
 fail2ban-client set "$SEC_JAIL" "$op" "$ip"
}
sec_remove(){
 [[ -s $SEC_STATE ]] || { echo '无本工具防护记录，不删除未知配置'; return 0; }
 if [[ "${1:-}" != purge ]]; then confirm '删除独立 REALITY 防护配置并解除其封禁？保留其他 Fail2ban jail 和软件包' || return 0; fi
 if command -v fail2ban-client >/dev/null && systemctl is-active --quiet fail2ban.service; then
  if fail2ban-client status "$SEC_JAIL" >/dev/null 2>&1; then fail2ban-client stop "$SEC_JAIL" || return 1; fi
 fi
 rm -f -- "$SEC_CONF" "$SEC_FILTER" || return 1
 if command -v fail2ban-client >/dev/null && systemctl is-active --quiet fail2ban.service; then fail2ban-client reload || return 1; fi
 rm -f -- "$SEC_STATE"
}
security_menu(){
 local n
 while true; do
 ui_menu_title '安全防护管理'
 columns '01 安全防护状态|02 异常 IP 统计|03 安装 Fail2ban|04 启用自动防护|05 停止自动防护|06 设置防护阈值' '07 查看封禁列表|08 手动封禁 IP|09 解除 IP 封禁|10 白名单管理|11 实时防护日志|12 卸载安全防护'
 columns '00 返回' ''
 read -rp "$(ui_prompt '请选择操作：')" n || return
 case $n in
  1|01) sec_status;; 2|02) sec_stats;; 3|03) sec_install;; 4|04) sec_configure true;; 5|05) sec_configure false;; 6|06) sec_configure tune;;
  7|07) fail2ban-client status "$SEC_JAIL";; 8|08) sec_manual banip;; 9|09) sec_manual unbanip;; 10) sec_configure whitelist;; 11) journalctl -u fail2ban.service -n 30 -f;; 12) sec_remove;; 0|00) return;; *) err '无效选项';;
 esac
 ui_pause || return
 done
}
manager_status(){
 local st core final='未知' mode='未初始化' count='未知' dns='未知' strategy='默认' ip6='未知' block='未知' cc q host os mem disk boot addr='未设置' argo='未配置' proto='—' edge='—' live='—' met args ready cert='未配置' expiry now days timer='关' sec='未配置' banned='—' raw ports saved path
 host=$(hostname 2>/dev/null || echo unknown)
 os=$( . /etc/os-release 2>/dev/null; printf '%s %s' "${NAME:-Linux}" "${VERSION_ID:-}" )
 mem=$(awk '/^MemTotal:/{t=$2}/^MemAvailable:/{a=$2}END{if(t>0 && a>=0)printf "%.0f%%",100*(t-a)/t;else print "未知"}' /proc/meminfo 2>/dev/null)
 disk=$(df -P / 2>/dev/null | awk 'NR==2{print $5}')
 st=$(systemctl is-active sing-box.service 2>/dev/null || :)
 case $st in active) st='运行中';; failed) st='故障';; activating|deactivating) st='切换中';; *) st='未运行';; esac
 core=$(sing-box version 2>/dev/null | head -n1); core=${core#sing-box version }; core=${core:-未安装}
 boot='关'; systemctl is-enabled --quiet sing-box.service 2>/dev/null && boot='开'
 [[ ! -s $META ]] || IFS= read -r addr < "$META" || :
 if [[ -s $C ]] && command -v jq >/dev/null && jq -e 'type=="object"' "$C" >/dev/null 2>&1; then
  count=$(jq -r '"入站：\(.inbounds//[]|length) / 出站：\(.outbounds//[]|length)"' "$C")
  final=$(jq -r '.route.final//"未设置"' "$C")
  mode='自定义'
  if jq -e '(.route.rules//[])|all((.action//"route")!="route" and .action!="route-options")' "$C" >/dev/null; then
   if [[ $final == direct ]]; then mode='全局直连'; elif [[ $final != 未设置 ]]; then mode='全局中转'; fi
  elif jq -e 'any(.route.rules[]?; ((.rule_set//[])|index("geosite-ai"))!=null or ((.domain_suffix//[])|index("chatgpt.com"))!=null)' "$C" >/dev/null 2>&1; then mode='智能分流/自定义'; fi
  dns=$(jq -r '(.dns.final//"默认") as $t|([.dns.servers[]?|select(.tag==$t)][0]//.dns.servers[0]//{})|[.type//"未知",.tag//""]|join(" ")' "$C")
  strategy=$(jq -r '.dns.strategy//"默认"' "$C")
  block='关'; jq -e 'any(.route.rules[]?;.ip_version==6 and .action=="reject")' "$C" >/dev/null && block='开'
  path=$(jq -r '[.inbounds[]?|.tls.certificate_path//empty][0]//empty' "$C")
  if [[ -n $path ]]; then
   cert='无法读取'
   expiry=$(openssl x509 -in "$path" -noout -enddate 2>/dev/null); expiry=$(date -d "${expiry#notAfter=}" +%s 2>/dev/null) || expiry=''
   if [[ $expiry =~ ^[0-9]+$ ]]; then now=$(date +%s); days=$(((expiry-now)/86400)); if ((expiry<=now)); then cert='已过期'; else cert="剩余${days}天"; fi; fi
  fi
 fi
 case $(cat /proc/sys/net/ipv6/conf/all/disable_ipv6 2>/dev/null) in 1) ip6='禁用';; 0) ip6='启用';; esac
 cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo 未知)
 q=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo 未知)
 if systemctl is-active --quiet sb-argo.service 2>/dev/null; then
  argo='运行/健康未知'
  args=$(systemctl show sb-argo.service -p ExecStart --value 2>/dev/null)
  proto=$(sed -nE 's/.*--protocol[ =]+(auto|quic|http2)([ ;]|$).*/\1/p' <<< "$args"); proto=${proto:-auto}
  edge=$(sed -nE 's/.*--edge-ip-version[ =]+(auto|4|6)([ ;]|$).*/\1/p' <<< "$args"); edge=${edge:-默认}
  if met=$(argo_metrics); then
   ready=$(curl --noproxy '*' -s --connect-timeout 1 --max-time 2 -o /dev/null -w '%{http_code}' "http://$met/ready" 2>/dev/null) || ready=''
   case $ready in 200) argo='健康';; 503) argo='不健康';; *) argo='运行/探测失败';; esac
   raw=$(curl --noproxy '*' -fsS --connect-timeout 1 --max-time 2 "http://$met/metrics" 2>/dev/null | awk '$1=="cloudflared_tunnel_ha_connections"{print $2;exit}') || raw=''
   [[ $raw =~ ^[0-9]+$ ]] && live=$raw
  else argo='运行/Metrics未找到'; fi
 elif [[ -e $ARGO_UNIT ]]; then argo='未运行'; fi
 systemctl is-enabled --quiet sb-cert-renew.timer 2>/dev/null && timer='开'
 if command -v fail2ban-client >/dev/null; then
  if raw=$(timeout 1 fail2ban-client status "$SEC_JAIL" 2>/dev/null); then
   sec='运行中'; banned=$(awk '/Currently banned:/{print $NF}' <<< "$raw"); banned=${banned:-未知}
  elif [[ -s $SEC_STATE ]]; then sec='未运行/未知'; fi
 fi
 columns "◆ 系统环境|主机：$host / $os|架构：$(env_arch) / $(virt)|内存：${mem:-未知} / 磁盘：${disk:-未知}" "◆ 代理服务|$st / $core / 自启：$boot|$count / $final|分流：$mode"
 columns "◆ 网络状态|连接地址：$addr|DNS：$dns / $strategy|$cc + $q / IPv6：$ip6 / 拦截：$block" "◆ 扩展服务|Argo：$argo / $proto / IP:$edge / $live 条|证书：$cert / 续期：$timer|防护：$sec / 封禁：$banned"
 if [[ -s $SEC_STATE ]] && command -v jq >/dev/null; then
  ports=$(sec_ports 2>/dev/null || :); saved=$(jq -r '.ports//empty' "$SEC_STATE" 2>/dev/null)
  if [[ -n $saved && $ports != "$saved" ]]; then paint '1;33' '[WARN] REALITY 防护端口与配置不一致，请重新应用防护'; printf '\n'; fi
 fi
 if [[ $cert == 已过期 ]]; then paint '1;31' '[WARN] TLS 证书已过期'; printf '\n'; fi
}
group_menu(){
 local title=$1 left=$2 right=$3 n action i
 shift 3
 local -a actions=("$@")
 while true; do
  ui_menu_title "$title"; columns "$left" "$right"; columns '00 返回' ''
  read -rp "$(ui_prompt '请选择操作：')" n || return
  [[ $n == 0 || $n == 00 ]] && return 0
  if [[ $n =~ ^[0-9]{1,2}$ ]]; then
   i=$((10#$n-1))
   if ((i>=0 && i<${#actions[@]})); then
    action=${actions[i]}
    dispatch "$action"
    if [[ $action != bbr ]]; then ui_pause || return; fi
    continue
   fi
  fi
  err '无效选项'
  ui_pause || return
 done
}
main_choice(){
 case $1 in
  01|1) group_menu '核心管理' '01 查看核心版本' '02 安装/更新核心' core-version update;;
  02|2) service_menu;;
  03|3) proxy_menu;;
  04|4) route_manage;;
  05|5) dispatch start;;
  06|6) confirm '停止 sing-box 服务？' && dispatch stop;;
  07|7) confirm '重启 sing-box 服务？' && dispatch restart;;
  08|8) dispatch status;;
  09|9) group_menu 'REALITY 管理' '01 REALITY 连接测试|02 查看 REALITY 公钥' '03 TLS 目标管理|04 异常 IP 统计' test 15 16 security-stats;;
  10) acme_menu;;
  11) argo_menu;;
  12) dns_menu;;
  13) group_menu '网络性能优化' '01 网络环境检测|02 BBR 管理' '03 网卡实时速率' env bbr 33;;
  14) monitor;;
  15) security_menu;;
  16) group_menu '日志管理' '01 实时日志|02 日志级别' '03 限制日志容量' logs 13 25;;
  17) group_menu '系统维护' '01 时间同步|02 系统诊断|03 前台调试' '04 修复权限|05 开机启动|06 管理器语法自检|07 核心配置检查|08 分享链接兼容性测试' 17 diagnose 19 fix-perm 27 syntax-check core-check uri-test;;
  18) group_menu '备份与恢复' '01 创建备份' '02 恢复配置 JSON' backup restore;;
  19) group_menu '磁盘管理' '01 磁盘检查' '02 安全清理' disk clean;;
  *) err '无效主菜单编号';;
 esac
}

# Return 10 only when new bytes have actually been installed.
# Return 0 for unchanged/cancelled, 1 for errors. The parent menu reloads on 10.
self_update() (
 w=''; stage=''
 local v backup_file target=/usr/local/bin/sb
 w=$(mktemp -d) || exit 1
 trap '[[ -z ${w:-} ]] || rm -rf -- "$w"; [[ -z ${stage:-} ]] || rm -f -- "$stage"' EXIT
 need curl bash cmp install mktemp mv || exit 1
 curl -fsSL -H 'Cache-Control: no-cache' --connect-timeout 10 --max-time 60 "https://raw.githubusercontent.com/xiaoxya/sb-manager/main/sb.sh?ts=$(date +%s)" -o "$w/sb.sh" || { err '下载失败，保留当前版本'; exit 1; }
 bash -n "$w/sb.sh" || { err '下载脚本语法检查失败，保留当前版本'; exit 1; }
 v=$(sed -n 's/^VERSION=\([0-9][0-9.]*\)$/\1/p' "$w/sb.sh")
 [[ $v =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { err '下载文件版本标识无效'; exit 1; }
 printf '当前运行版本：%s  仓库版本：%s\n' "$VERSION" "$v"
 if [[ -f $target ]] && cmp -s "$w/sb.sh" "$target"; then
  if [[ $v != "$VERSION" ]]; then msg OK '磁盘已有新版，重新加载即可'; exit 10; fi
  msg OK '管理器已是最新版本'; exit 0
 fi
 echo '仅替换管理器，不更新核心、不重启服务。'
 confirm '备份并更新管理器?' || { echo '已取消更新'; exit 0; }
 [[ ! -L $target && ( ! -e $target || -f $target ) ]] || { err '安装路径不是普通文件，拒绝替换'; exit 1; }
 stage=$(mktemp /usr/local/bin/.sb-update.XXXXXX) || exit 1
 install -m 755 "$w/sb.sh" "$stage" && bash -n "$stage" && cmp -s "$stage" "$w/sb.sh" || { err '暂存检查失败'; exit 1; }
 if [[ -f $target ]]; then
  backup_file=$(mktemp /usr/local/bin/sb.bak.XXXXXXXX) || exit 1
  if ! cp -a "$target" "$backup_file"; then rm -f "$backup_file"; err '备份失败，拒绝更新'; exit 1; fi
  printf '旧版备份：%s\n' "$backup_file"
 fi
 mv -fT "$stage" "$target" || { err '替换失败'; exit 1; }
 stage=''
 msg OK "已更新至 v$v"
 exit 10
)
self_update_cli(){
 local rc=0
 self_update || rc=$?
 if ((rc==10)); then
  if [[ -t 0 && -t 1 ]]; then exec /bin/bash /usr/local/bin/sb; fi
  return 0
 fi
 return "$rc"
}

menu(){ local n; while true; do
 ui_menu_title "sing-box Manager v$VERSION"; manager_status
 ui_separator
 columns '◆ 服务与节点管理|01 核心管理|02 入站节点管理|03 出站节点管理|04 智能分流管理|05 启动服务|06 停止服务|07 重启服务|08 服务状态|09 REALITY 管理|10 TLS 证书管理' '◆ 系统与网络管理|11 Argo 隧道管理|12 DNS 与 IPv6 管理|13 网络性能优化|14 流量与连接监控|15 安全防护管理|16 日志管理|17 系统维护|18 备份与恢复|19 磁盘管理|20 更新管理器'
 ui_separator
 columns '00 退出管理工具' '99 彻底卸载服务'
 read -rp "$(ui_prompt '请输入功能编号：')" n || return
 [[ $n == 0 || $n == 00 ]] && return
 if [[ $n == 99 || $n == uninstall-manager || $n == uninstall-service ]]; then
  if uninstall_manager; then return 0; fi
  read -rp "$(ui_prompt '回车继续...')" _ || return
  continue
 fi
 if [[ $n == 20 || $n == self-update ]]; then
  local rc=0
  self_update || rc=$?
  if ((rc==10)); then
   exec /bin/bash /usr/local/bin/sb
   err '新版菜单启动失败，请检查安装文件'
   return 1
  fi
 elif [[ $n =~ ^[0-9]+$ ]]; then
  main_choice "$n"
  local rc=$?
  case $n in
   1|01|2|02|3|03|4|04|9|09|10|11|12|13|14|15|16|17|18|19) ((rc!=0)) || continue;;
  esac
 else dispatch "$n"; fi
 ui_pause || return
 done; }

dispatch(){ local n=${1:-}; if [[ $n =~ ^0[0-9]$ ]]; then n=$((10#$n)); fi; case $n in '') menu;; menu) if [[ -z ${2:-} ]]; then menu; elif [[ $2 == 20 ]]; then self_update_cli; else main_choice "$2"; fi;; 35|self-update) self_update_cli;; 99|uninstall-service|uninstall-manager) uninstall_manager_cli;; 36|argo) argo_menu;; argo-stability) argo_stability_menu;; 37|dns) dns_menu;; 38|cert|certificate) acme_menu;; 39|security) security_menu;; security-stats) sec_stats;; core-version) sing-box version;; cert-renew) acme_renew;; syntax-check) manager_syntax;; core-check) manager_core_check;; uri-test) manager_uri_test;; udp-test) [[ -n ${2:-} ]] && proxy_udp_test "$2" "${3:-3}" "${4:-new}";; env) env_report;; 18|diagnose) env_report; diagnose;; add-snell) inbound_add snell;; 2|init|install-service|inbounds) service_menu;; add-inbound) inbound_add "${2:-anytls}";; delete-inbound) inbound_delete;; 26|bbr) bbr_menu;; init-standalone) init_role standalone;; 10|outbounds) proxy_menu;; import-node|import-outbound) proxy_import;; export-outbound|export-node) proxy_export;; change-relay) proxy_change edit;; test-outbound) [[ -n ${2:-} ]] && proxy_test "$2" "${3:-}";; *) legacy_dispatch "$n" "${@:2}";; esac; }

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then case ${1:-} in -h|--help|help) show_help; exit 0;; -v|--version|version) printf "sb v%s\n" "$VERSION"; exit 0;; esac; [[ $EUID == 0 ]] || { err '请使用 root'; exit 1; }; case ${1:-} in install-manager|self-update|35|uninstall-manager|uninstall-service|99) ;; *) policy_migrate || exit 1;; esac; dispatch "$@"; fi
