#!/bin/sh
# policy.sh — 行为管理规则执行器（幂等、批量下发、每分钟由 cron 调用）
# 规则文件 /data/monitor/policies.tsv（| 分隔 8 列）：
#   id | name | users | apps | sites | windows | days | action
# action 取值：
#   net          完全断网（时段内禁止指定终端上网）
#   app / block  拦截指定应用与网站（DNS 域名过滤）
#   allow        放行白名单（时段内只放行指定域名解析与内网访问，拦截其余外网）
# 安全约束：
#   users 为空直接跳过（绝不默认对全网生效），仅显式 users=ALL 作用于整个 LAN；
#   days 空或 ALL = 每天（0 与 7 均视为周日），windows 空 = 全天（支持跨零点如 22:00-07:00）。
POL=/data/monitor/policies.tsv
APPS=/data/monitor/apps.tsv
CUSTOM=/data/monitor/custom-apps.tsv
LOCKDIR=/tmp/.policy-sh.lock
FPFILE=/tmp/.pol-fp
LAN_PREFIX="192.168.31"
case "$LAN_PREFIX" in *@*) LAN_PREFIX="192.168.31" ;; esac
LAN_NET="${LAN_PREFIX}.0/24"

# --- 互斥锁（mkdir 原子锁，30 秒陈旧锁回收） ---
if ! mkdir "$LOCKDIR" 2>/dev/null; then
  now=$(date +%s 2>/dev/null || echo 0)
  mt=$(date -r "$LOCKDIR" +%s 2>/dev/null || echo 0)
  age=$((now - mt))
  if [ "$mt" -gt 0 ] && [ "$age" -ge 0 ] && [ "$age" -lt 30 ]; then
    exit 0
  fi
  rm -rf "$LOCKDIR"
  mkdir "$LOCKDIR" 2>/dev/null || exit 0
fi
TMPDIR_D="/tmp/xqpol.$$"
mkdir -p "$TMPDIR_D" 2>/dev/null
cleanup() {
  rm -rf "$TMPDIR_D" 2>/dev/null
  rm -rf "$LOCKDIR" 2>/dev/null
}
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM

[ -f "$POL" ] || : > "$POL" 2>/dev/null || exit 0

valid_ipv4() {
  printf '%s\n' "$1" | awk -F. 'NF != 4 { exit 1 } { for (i = 1; i <= 4; i++) if ($i !~ /^[0-9]+$/ || length($i) > 3 || $i + 0 > 255 || (length($i) > 1 && substr($i, 1, 1) == "0")) exit 1 }' 2>/dev/null
}

inwin() {
  [ -z "$1" ] && return 0
  nw=$(date +%H%M | sed 's/^0*//'); [ -z "$nw" ] && nw=0
  oldIFS=$IFS; IFS=';'
  for w in $1; do
    case "$w" in *-*) ;; *) continue ;; esac
    s=$(printf '%s' "${w%%-*}" | tr -d ' :' | sed 's/^0*//'); [ -z "$s" ] && s=0
    e=$(printf '%s' "${w#*-}" | tr -d ' :' | sed 's/^0*//'); [ -z "$e" ] && e=0
    case "$s$e" in *[!0-9]*) continue ;; esac
    [ "$s" -gt 2400 ] && continue
    [ "$e" -gt 2400 ] && continue
    [ "$e" = "2359" ] && e=2400
    if [ "$s" -le "$e" ]; then
      if [ "$nw" -ge "$s" ] && [ "$nw" -lt "$e" ]; then IFS=$oldIFS; return 0; fi
    else
      if [ "$nw" -ge "$s" ] || [ "$nw" -lt "$e" ]; then IFS=$oldIFS; return 0; fi
    fi
  done
  IFS=$oldIFS
  return 1
}

inday() {
  case "$1" in ""|ALL) return 0 ;; esac
  dow=$(date +%w)
  oldIFS=$IFS; IFS=','
  for d in $1; do
    d=$(printf '%s' "$d" | tr -d ' ')
    [ "$d" = "7" ] && d=0
    if [ "$d" = "$dow" ]; then IFS=$oldIFS; return 0; fi
  done
  IFS=$oldIFS
  return 1
}

# 批量把域名列表转成 iptables string 模块的 hex-string（域名 label 长度前缀与 DNS wire 格式一致）
hexify() {
  # 不依赖 awk 的 \x 转义或字符算术（BusyBox awk 兼容性不一），只用显式十六进制表
  awk '
  BEGIN {
    HEX = "0123456789abcdef"
    NC = split("30 31 32 33 34 35 36 37 38 39", D, " ")
    NL = split("61 62 63 64 65 66 67 68 69 6a 6b 6c 6d 6e 6f 70 71 72 73 74 75 76 77 78 79 7a", L, " ")
    DIG = "0123456789"
    LET = "abcdefghijklmnopqrstuvwxyz"
  }
  function hx1(c,   p) {
    if (c == ".") return "2e"
    if (c == "-") return "2d"
    p = index(DIG, c); if (p > 0) return D[p]
    p = index(LET, c); if (p > 0) return L[p]
    return ""
  }
  function tohex(s,   o, j) {
    o = ""
    for (j = 1; j <= length(s); j++) o = o hx1(substr(s, j, 1))
    return o
  }
  {
    d = tolower($0)
    sub(/^https?:\/\//, "", d)
    sub(/^\*\./, "", d)
    sub(/\/.*/, "", d)
    sub(/:.*/, "", d)
    sub(/\.$/, "", d)
    gsub(/[^a-z0-9.\-]/, "", d)
    if (d == "" || index(d, ".") == 0 || length(d) > 253 || seen[d]++) next
    n = split(d, lbl, /\./)
    ok = 1
    for (i = 1; i <= n; i++) {
      L = length(lbl[i])
      if (lbl[i] == "" || L > 63 || lbl[i] ~ /^-/ || lbl[i] ~ /-$/) { ok = 0; break }
    }
    if (!ok) next
    out = ""
    for (i = 1; i <= n; i++) {
      L = length(lbl[i])
      out = out substr(HEX, int(L / 16) + 1, 1) substr(HEX, (L % 16) + 1, 1) tohex(lbl[i])
    }
    printf "%s\n", out
  }'
}

# users 展开：ALL → LAN 网段；空 → 无（不生成规则）；非法 IP 剔除
expand_users() {
  users=$1
  [ -z "$users" ] && return 0
  if [ "$users" = "ALL" ]; then
    printf '%s\n' "$LAN_NET"
    return 0
  fi
  printf '%s' "$users" | tr ',' '\n' | awk '!seen[$0]++' | while IFS= read -r u; do
    case "$u" in ""|-*) continue ;; esac
    if [ "$u" = "ALL" ]; then
      printf '%s\n' "$LAN_NET"
    elif valid_ipv4 "$u"; then
      printf '%s\n' "$u"
    fi
  done
}

collect_domains() {
  apps=$1; sites=$2
  for a in $(printf '%s' "$apps" | tr ',' ' '); do
    [ -z "$a" ] && continue
    line=$(awk -F'|' -v id="$a" '$1 == id { print $5 "|" $3; exit }' "$APPS" 2>/dev/null)
    [ -z "$line" ] && line=$(awk -F'|' -v id="$a" '$1 == id { print $5 "|" $3; exit }' "$CUSTOM" 2>/dev/null)
    dom=${line%%|*}
    pkg=${line#*|}
    printf '%s\n' "$dom" | tr ',' '\n'
    if [ -z "$dom" ] && [ -n "$pkg" ]; then
      case "$pkg" in
        *.*.*.*) ;;  # 超过 3 段的包名不猜域名，避免误伤大厂主域
        *.*.*) printf '%s\n' "$pkg" | awk -F. '{ printf "%s.%s.%s\n", tolower($3), tolower($2), tolower($1) }' ;;
      esac
    fi
  done
  printf '%s\n' "$sites" | tr ',' '\n'
}

ALLOW_DNS=""
DROP_DNS=""
POL_NET=""
WL_DNS_DROP=""
WL_NET=""

while IFS='|' read -r id name users apps sites windows days action; do
  case "$id" in ""|\#*) continue ;; esac
  case "$id" in *[!A-Za-z0-9_-]*) continue ;; esac
  [ -z "$action" ] && action="app"
  inday "$days" || continue
  inwin "$windows" || continue

  ulist=$(expand_users "$users")
  [ -z "$ulist" ] && continue

  if [ "$action" = "net" ]; then
    for u in $ulist; do
      POL_NET="${POL_NET}${u}
"
    done
    continue
  fi

  hexes=$(collect_domains "$apps" "$sites" | hexify | head -n 120)
  [ -z "$hexes" ] && continue

  for u in $ulist; do
    for h in $hexes; do
      if [ "$action" = "allow" ]; then
        ALLOW_DNS="${ALLOW_DNS}${u} ${h}
"
      else
        DROP_DNS="${DROP_DNS}${u} ${h}
"
      fi
    done
    if [ "$action" = "allow" ]; then
      WL_DNS_DROP="${WL_DNS_DROP}${u}
"
      WL_NET="${WL_NET}${u}
"
    fi
  done
done < "$POL"

RF="$TMPDIR_D/rules"
{
  printf '*filter\n'
  # 必须用 :CHAIN 声明（不存在才建），不能用 -N（链已存在时 iptables-restore 整批报错回滚！）
  printf -- ':XQPOL - [0:0]\n:XQPDNS - [0:0]\n-F XQPOL\n-F XQPDNS\n'
  printf '%s' "$POL_NET" | sed '/^$/d' | awk '{print "-A XQPOL -s " $1 " -j DROP"}'
  printf '%s' "$WL_NET" | sed '/^$/d' | awk -v lan="$LAN_NET" '{print "-A XQPOL -s " $1 " ! -d " lan " -j DROP"}'
  printf '%s' "$ALLOW_DNS" | sed '/^$/d' | awk '{print "-A XQPDNS -s " $1 " -p udp -m multiport --dports 53,5353 -m string --hex-string |" $2 "| --algo bm -j ACCEPT"; print "-A XQPDNS -s " $1 " -p tcp -m multiport --dports 53,5353 -m string --hex-string |" $2 "| --algo bm -j ACCEPT"}'
  printf '%s' "$DROP_DNS" | sed '/^$/d' | awk '{print "-A XQPDNS -s " $1 " -p udp -m multiport --dports 53,5353 -m string --hex-string |" $2 "| --algo bm -j DROP"; print "-A XQPDNS -s " $1 " -p tcp -m multiport --dports 53,5353 -m string --hex-string |" $2 "| --algo bm -j DROP"}'
  printf '%s' "$WL_DNS_DROP" | sed '/^$/d' | awk '{print "-A XQPDNS -s " $1 " -p udp -m multiport --dports 53,5353 -j DROP"; print "-A XQPDNS -s " $1 " -p tcp -m multiport --dports 53,5353 -j DROP"}'
  printf 'COMMIT\n'
} > "$RF"

fp=$(md5sum "$RF" 2>/dev/null | cut -d' ' -f1)
chains_ok=1
iptables -n -L XQPOL >/dev/null 2>&1 || chains_ok=0
iptables -n -L XQPDNS >/dev/null 2>&1 || chains_ok=0
want_cnt=$(grep -c '^-A XQ' "$RF" 2>/dev/null)
have_cnt=$(( $(iptables -S XQPOL 2>/dev/null | grep -c '^-A XQPOL') + $(iptables -S XQPDNS 2>/dev/null | grep -c '^-A XQPDNS') ))

# 清理旧版直接插在 INPUT/FORWARD 上的 xq-pol- / xq-polnet- 内联规则（去引号后按位置参数展开，不用 eval）
clean_inline() {
  ch=$1
  iptables -S "$ch" 2>/dev/null | awk '/--comment "?xq-pol(net)?-/ { gsub(/"/, ""); print }' > "$TMPDIR_D/inline"
  while read -r l; do
    [ -z "$l" ] && continue
    (
      # 行格式固定为 iptables 生成的 -A CHAIN -s ...，无用户可控空格
      set -- $l
      [ "$1" = "-A" ] && shift
      iptables -D "$@" 2>/dev/null
    )
  done < "$TMPDIR_D/inline"
}
if iptables -S INPUT 2>/dev/null | grep -q 'xq-pol'; then clean_inline INPUT; fi
if iptables -S FORWARD 2>/dev/null | grep -q 'xq-pol'; then clean_inline FORWARD; fi

if [ "$chains_ok" = 0 ] || [ "${want_cnt:-0}" -ne "${have_cnt:-0}" ] || [ "$fp" != "$(cat "$FPFILE" 2>/dev/null)" ]; then
  if iptables-restore -w 2 -n < "$RF" 2>/dev/null || iptables-restore -n < "$RF" 2>/dev/null; then
    (umask 077; printf '%s' "$fp" > "$FPFILE.tmp" 2>/dev/null) && mv -f "$FPFILE.tmp" "$FPFILE" 2>/dev/null
  fi
fi

hook_chain() {
  ch=$1; tgt=$2; pos=$3; want=$4
  if iptables -C "$ch" -j "$tgt" 2>/dev/null; then
    [ "$want" = "0" ] && iptables -D "$ch" -j "$tgt" 2>/dev/null
  elif [ "$want" = "1" ]; then
    iptables -I "$ch" "$pos" -j "$tgt" 2>/dev/null
  fi
}
pol_rules=$(iptables -S XQPOL 2>/dev/null | grep -c '^-A XQPOL')
dns_rules=$(iptables -S XQPDNS 2>/dev/null | grep -c '^-A XQPDNS')
hook_chain FORWARD XQPOL 1 "$([ "${pol_rules:-0}" -gt 0 ] && echo 1 || echo 0)"
hook_chain FORWARD XQPDNS 2 "$([ "${dns_rules:-0}" -gt 0 ] && echo 1 || echo 0)"
hook_chain INPUT XQPDNS 1 "$([ "${dns_rules:-0}" -gt 0 ] && echo 1 || echo 0)"

exit 0
