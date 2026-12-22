#!/bin/sh
# IPv6 逐设备流量：按邻居表全局 v6 地址建 ip6tables 计数器，按 MAC 求增量，写入 acct/flow 文件（与 IPv4 共用统计口径）
ACC=/data/monitor/acct
DAY=$(date +%Y-%m-%d)
FLOW="$ACC/flow-$DAY.tsv"
CUR="$ACC/v6_cur.tsv"
LAST="$ACC/v6_last.tsv"
OUT="$ACC/v6_day.tsv"
LOCK=/tmp/acct6.lock
mkdir -p "$ACC" 2>/dev/null
if ! mkdir "$LOCK" 2>/dev/null; then exit 0; fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

ip6tables -w 2 -n -L XQ6_UP >/dev/null 2>&1 || ip6tables -w 2 -N XQ6_UP
ip6tables -w 2 -n -L XQ6_DOWN >/dev/null 2>&1 || ip6tables -w 2 -N XQ6_DOWN
# 计数链要在 FORWARD 最前面，避免被 Clash 的 -o utun ACCEPT 规则绕过；
# 但只有不在最前时才重排（删除再插入会清零计数器，不能每 5 分钟做一次）。
TOP6=$(ip6tables -w 2 -L FORWARD -n --line-numbers 2>/dev/null | awk 'NR==3||NR==4{print $2}' | tr '\n' ' ')
if [ "$TOP6" != "XQ6_UP XQ6_DOWN " ]; then
  while ip6tables -w 2 -D FORWARD -j XQ6_UP 2>/dev/null; do :; done
  while ip6tables -w 2 -D FORWARD -j XQ6_DOWN 2>/dev/null; do :; done
  ip6tables -w 2 -I FORWARD 1 -j XQ6_UP
  ip6tables -w 2 -I FORWARD 2 -j XQ6_DOWN
fi

ADDRS=$(ip -6 neigh show dev br-lan 2>/dev/null | awk '$2=="lladdr" && $1 ~ /^2[0-9a-f]/ {print $1}' | sort -u)
for a in $ADDRS; do
  ip6tables -w 2 -C XQ6_UP -s "$a" -j RETURN 2>/dev/null || ip6tables -w 2 -A XQ6_UP -s "$a" -j RETURN
  ip6tables -w 2 -C XQ6_DOWN -d "$a" -j RETURN 2>/dev/null || ip6tables -w 2 -A XQ6_DOWN -d "$a" -j RETURN
done
KEEP=" $(echo $ADDRS) "
for a in $(ip6tables -S XQ6_UP 2>/dev/null | sed -n 's/.*-s \([0-9a-f:]*\)\/128.*/\1/p'); do
  case "$KEEP" in *" $a "*) continue ;; esac
  while ip6tables -w 2 -D XQ6_UP -s "$a/128" -j RETURN 2>/dev/null; do :; done
  while ip6tables -w 2 -D XQ6_DOWN -d "$a/128" -j RETURN 2>/dev/null; do :; done
done

TMPU=/tmp/xq6u.$$; TMPD=/tmp/xq6d.$$
ip6tables -w 2 -L XQ6_UP -v -x -n 2>/dev/null > "$TMPU"
ip6tables -w 2 -L XQ6_DOWN -v -x -n 2>/dev/null > "$TMPD"
awk '$3=="RETURN" && $7 ~ /^[0-9a-f:]+$/ {print $7, $2}' "$TMPU" > /tmp/xq6u.tsv
awk '$3=="RETURN" && $8 ~ /^[0-9a-f:]+$/ {print $8, $2}' "$TMPD" > /tmp/xq6d.tsv
rm -f "$TMPU" "$TMPD"
ip -6 neigh show dev br-lan 2>/dev/null | awk '$2=="lladdr" {print $1, $3}' > /tmp/xq6mac.tsv
awk 'NR==FNR{u[$1]=$2;next} {d[$1]=$2} END{for(k in u) print k, u[k], (k in d?d[k]:0); for(k in d) if(!(k in u)) print k, 0, d[k]}' /tmp/xq6u.tsv /tmp/xq6d.tsv > "$CUR"

# 地址 -> MAC -> 当日增量（与上次快照比较）
awk 'NR==FNR{m[$1]=$2;next} {if($1 in m) print m[$1], $2, $3}' /tmp/xq6mac.tsv "$CUR" > /tmp/xq6by.tsv
# MAC -> IPv4（用于并入逐设备统计）
{ awk 'NR>1 && $4!="00:00:00:00:00:00" {print $4, $1}' /proc/net/arp 2>/dev/null
  awk 'NF>=4 {print $2, $3}' /tmp/dhcp.leases 2>/dev/null
} | awk '!seen[$1]++' > /tmp/xq4map.tsv
cp "$CUR" "$ACC/v6_cur_prev" 2>/dev/null
awk -v last="$LAST" -v day="$DAY" -v flow="$FLOW" '
  BEGIN { OFS=sprintf("%c",9)
    while ((getline l < last) > 0) { split(l,a," "); lu[a[1]]=a[2]; ld[a[1]]=a[3] }
    while ((getline l < "/tmp/xq4map.tsv") > 0) { split(l,b," "); mac2ip[b[1]]=b[2] }
    tmp = last ".tmp"
  }
  {
    mac=$1; up=$2; dn=$3
    du=up-(mac in lu?lu[mac]:0); dd=dn-(mac in ld?ld[mac]:0)
    if(du<0)du=up; if(dd<0)dd=dn   # 计数器被重置时按「从头累计」计，否则整段流量丢失
    cur[mac]=up" "dn
    if (du+dd>0 && (mac in mac2ip)) print day, "-", mac2ip[mac], du, dd >> flow
  }
  END { OFS=" "; for (m in cur) print m, cur[m] > tmp }
  ' /tmp/xq6by.tsv
mv "$LAST.tmp" "$LAST" 2>/dev/null
rm -f /tmp/xq6u.tsv /tmp/xq6d.tsv /tmp/xq6mac.tsv /tmp/xq6by.tsv /tmp/xq4map.tsv
echo "acct6: addrs=$(echo $ADDRS | wc -w) devices=$(wc -l < "$LAST" 2>/dev/null)"
