#!/bin/sh
ACC=/data/monitor/acct
LOCK=/tmp/acct.lock
if ! mkdir "$LOCK" 2>/dev/null; then exit 0; fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT
mkdir -p "$ACC"
DAY=$(date +%Y-%m-%d)
HOUR=$(date +%H)
BASE="$ACC/base-$DAY.tsv"
CUR="$ACC/cur.tsv"
LAST="$ACC/last.tsv"
FLOW="$ACC/flow-$DAY.tsv"

iptables -w 2 -n -L XQ_UP >/dev/null 2>&1 || iptables -w 2 -N XQ_UP
iptables -w 2 -n -L XQ_DOWN >/dev/null 2>&1 || iptables -w 2 -N XQ_DOWN
iptables -w 2 -C FORWARD -j XQ_UP >/dev/null 2>&1 || iptables -w 2 -I FORWARD 1 -j XQ_UP
iptables -w 2 -C FORWARD -j XQ_DOWN >/dev/null 2>&1 || iptables -w 2 -I FORWARD 2 -j XQ_DOWN

IPS=$( (awk '{print $3}' /tmp/dhcp.leases 2>/dev/null; awk 'NR>1{print $1}' /proc/net/arp 2>/dev/null) )
for ip in $IPS; do
  case "$ip" in ""|*[!0-9.]*) continue ;; esac
  iptables -w 2 -C XQ_UP -s "$ip" -j RETURN 2>/dev/null || iptables -w 2 -A XQ_UP -s "$ip" -j RETURN
  iptables -w 2 -C XQ_DOWN -d "$ip" -j RETURN 2>/dev/null || iptables -w 2 -A XQ_DOWN -d "$ip" -j RETURN
done

KEEP=" $(printf '%s ' $IPS) "
for ip in $(iptables -S XQ_UP 2>/dev/null | sed -n 's/.*-s \([0-9.]*\)\/32.*/\1/p'); do
  case "$KEEP" in *" $ip "*) continue ;; esac
  while iptables -w 2 -D XQ_UP -s "$ip/32" -j RETURN 2>/dev/null; do :; done
  while iptables -w 2 -D XQ_DOWN -d "$ip/32" -j RETURN 2>/dev/null; do :; done
done

TMPU="/tmp/xq_up.$$"
TMPD="/tmp/xq_dn.$$"
iptables -w 2 -L XQ_UP -v -x -n 2>/dev/null > "$TMPU"
iptables -w 2 -L XQ_DOWN -v -x -n 2>/dev/null > "$TMPD"
awk 'NR > 2 && $3 == "RETURN" { print $8, $2 }' "$TMPU" > "$ACC/up.tmp"
awk 'NR > 2 && $3 == "RETURN" { print $9, $2 }' "$TMPD" > "$ACC/down.tmp"
rm -f "$TMPU" "$TMPD"

if [ -s "$ACC/up.tmp" ]; then
  awk -v uf="$ACC/up.tmp" -v df="$ACC/down.tmp" 'BEGIN {
    while ((getline l < uf) > 0) { split(l, a, " "); u[a[1]] += a[2] }
    while ((getline l < df) > 0) { split(l, a, " "); d[a[1]] += a[2] }
    for (ip in u) { v = (ip in d) ? d[ip] : 0; printf "%s\t%s\t%s\n", ip, u[ip], v }
  }' > "$CUR.tmp"
  if [ -s "$CUR.tmp" ]; then mv -f "$CUR.tmp" "$CUR"; else rm -f "$CUR.tmp"; fi
fi
rm -f "$ACC/up.tmp" "$ACC/down.tmp"

if [ -s "$LAST" ] && [ -s "$CUR" ]; then
  awk -v lf="$LAST" -v cf="$CUR" -v d="$DAY" -v h="$HOUR" 'BEGIN {
    while ((getline l < lf) > 0) { split(l, a, "\t"); lu[a[1]] = a[2]; ld[a[1]] = a[3] }
    while ((getline l < cf) > 0) {
      split(l, a, "\t")
      du = a[2] - ((a[1] in lu) ? lu[a[1]] : a[2])
      dd = a[3] - ((a[1] in ld) ? ld[a[1]] : a[3])
      if (du < 0) du = 0
      if (dd < 0) dd = 0
      if (du > 0 || dd > 0) printf "%s\t%s\t%s\t%d\t%d\n", d, h, a[1], du, dd
    }
  }' >> "$FLOW"
fi
cp "$CUR" "$LAST" 2>/dev/null

if [ ! -f "$BASE" ] && [ -s "$CUR" ]; then
  for f in $(ls "$ACC"/base-*.tsv 2>/dev/null); do
    [ "$f" = "$BASE" ] && continue
    d=$(echo "$f" | sed 's|.*/base-||; s|\.tsv||')
    awk -v bf="$f" -v cf="$CUR" 'BEGIN {
      while ((getline l < bf) > 0) { split(l, a, "\t"); bu[a[1]] = a[2]; bd[a[1]] = a[3] }
      while ((getline l < cf) > 0) { split(l, a, "\t"); printf "%s\t%d\t%d\n", a[1], a[2] - bu[a[1]], a[3] - bd[a[1]] }
    }' > "$ACC/hist-$d.tsv"
    rm -f "$f"
  done
  cp "$CUR" "$BASE"
fi

# 注意：本机 BusyBox 1.25.1 的 find 不支持 -mtime（会直接报 unrecognized），
# 旧写法 `find -mtime +14 -delete 2>/dev/null` 一直静默失败，导致 flow 永不清理。
# 改为按文件名日期序裁剪：ISO 日期文件名排序即时间序，保留最新 N 个。
prune_keep() {
  pat=$1
  keep=$2
  n=$(ls $ACC/$pat 2>/dev/null | wc -l)
  [ "$n" -le "$keep" ] && return 0
  ls $ACC/$pat 2>/dev/null | sort | head -n $((n - keep)) | while read -r f; do
    rm -f "$f"
  done
}
prune_keep 'flow-*.tsv' 14
prune_keep 'hist-*.tsv' 30
exit 0
