#!/bin/sh
ACC=/data/monitor/acct
mkdir -p "$ACC"
S="$ACC/sample.tsv"
R="$ACC/rate.tsv"
NOW=$(date +%s)
BASE="$ACC/base-$(date +%Y-%m-%d).tsv"
LOCK=/tmp/rate.lock
if ! mkdir "$LOCK" 2>/dev/null; then exit 0; fi
U="/tmp/rate.$$.u"
D="/tmp/rate.$$.d"
SN="$ACC/sample.$$"
RT="$ACC/rate.$$"
cleanup() { rm -f "$U" "$D" "$SN" "$RT" "$BASE.tmp.$$"; rmdir "$LOCK" 2>/dev/null; }
trap cleanup EXIT
# 计数源：ctmon.sh 的 /tmp/ctmon/tot.tsv（conntrack 字节累计，ip up down）。
# 不用 iptables XQ 链：小米固件硬件加速会卸载已建立流，XQ 只数到慢路径首包。
awk -F'\t' '{ u[$1] += $2 } END { for (ip in u) printf "%s\t%.0f\n", ip, u[ip] }' /tmp/ctmon/tot.tsv 2>/dev/null > "$U"
awk -F'\t' '{ d[$1] += $3 } END { for (ip in d) printf "%s\t%.0f\n", ip, d[ip] }' /tmp/ctmon/tot.tsv 2>/dev/null > "$D"
if [ ! -s "$BASE" ]; then
  awk -v uf="$U" -v df="$D" 'BEGIN {
    while ((getline l < uf) > 0) { split(l, a, "\t"); u[a[1]] = a[2] }
    while ((getline l < df) > 0) { split(l, a, "\t"); d[a[1]] = a[2] }
    for (ip in u) printf "%s\t%.0f\t%.0f\n", ip, u[ip], (ip in d ? d[ip] : 0)
    for (ip in d) if (!(ip in u)) printf "%s\t0\t%.0f\n", ip, d[ip]
  }' > "$BASE.tmp.$$" && mv -f "$BASE.tmp.$$" "$BASE"
fi
touch "$S"
: > "$SN"
: > "$RT"
awk -v now="$NOW" -v sfile="$S" -v rfile="$RT" -v nsf="$SN" -v bfile="$BASE" '
BEGIN {
  while ((getline l < sfile) > 0) { split(l, a, "\t"); if (a[1] ~ /^[0-9]+$/) { ots = a[1]; ou[a[2]] = a[3]; od[a[2]] = a[4] } }
  while ((getline l < bfile) > 0) { split(l, a, "\t"); bu[a[1]] = a[2]; bd[a[1]] = a[3] }
  dt = now - ots
  if (dt < 1 || dt > 60) { dt = 0 }
}
FILENAME ~ /\.u$/ { u[$1] = $2; ips[$1] = 1; next }
FILENAME ~ /\.d$/ { d[$1] = $2; ips[$1] = 1; next }
END {
  for (ip in ips) {
    cu = (ip in u) ? u[ip] : 0
    cd = (ip in d) ? d[ip] : 0
    du = cu - ((ip in ou) ? ou[ip] : cu)
    dd = cd - ((ip in od) ? od[ip] : cd)
    # 计数器被重置（规则重排/重启）时当前值小于上次：增量就是当前值本身
    if (du < 0) { du = cu }
    if (dd < 0) { dd = cd }
    ru = (dt > 0) ? du / dt : 0
    rd = (dt > 0) ? dd / dt : 0
    tu = cu - ((ip in bu) ? bu[ip] : 0)
    td = cd - ((ip in bd) ? bd[ip] : 0)
    if (tu < 0) { tu = cu }
    if (td < 0) { td = cd }
    printf "%s\t%.0f\t%.0f\t%.0f\t%.0f\n", ip, ru, rd, tu, td > rfile
    printf "%d\t%s\t%.0f\t%.0f\n", now, ip, cu, cd > nsf
  }
}' "$U" "$D" && {
  mv -f "$SN" "$S" 2>/dev/null
  mv -f "$RT" "$R" 2>/dev/null
}
rm -f "$ACC/totals.tsv"
exit 0
