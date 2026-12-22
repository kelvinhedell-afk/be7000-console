#!/bin/sh
# 从米家/XiaoQiang 设备列表同步「MAC -> 设备名称」
OUT=/data/monitor/devnames.json
TMP="/tmp/devnames.$$"
cleanup() { rm -f "$TMP.json" "$TMP.macs" "$TMP.names" "$TMP.pairs" "$OUT.tmp.$$"; }
trap cleanup EXIT
LOGIN=http://127.0.0.1/cgi-bin/luci/api/xqsystem/login
T=$(curl -s -m 8 -d 'username=admin&password=@ADMIN_PASS_URLENC@&logtype=2' "$LOGIN" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')
[ -z "$T" ] && exit 1
HTTP=$(curl -s -m 12 -o "$TMP.json" -w '%{http_code}' "http://127.0.0.1/cgi-bin/luci/;stok=$T/api/misystem/devicelist" 2>/dev/null)
[ "$HTTP" = "200" ] && [ -s "$TMP.json" ] || exit 2
grep -q '"mac"' "$TMP.json" || exit 2
sed 's/},{/}\n{/g' "$TMP.json" | grep -o '"mac":"[^"]*"' | sed 's/.*"mac":"//;s/"$//' | grep -v '^$' > "$TMP.macs"
sed 's/},{/}\n{/g' "$TMP.json" | grep -o '"name":"[^"]*"' | sed 's/.*"name":"//;s/"$//' > "$TMP.names"
awk 'NR==FNR{a[NR]=$0; next} { if (a[FNR] != "") print a[FNR] "|" $0 }' "$TMP.macs" "$TMP.names" > "$TMP.pairs"
{
  printf '{"devices":{'
  awk -F'|' '!seen[toupper($1)]++ && $2 != "" { name=$2; gsub(/\\/, "", name); gsub(/"/, "", name); gsub(/[\r\n\t]/, " ", name); printf "%s\"%s\":\"%s\"", (n++ ? "," : ""), toupper($1), name }' "$TMP.pairs"
  printf '}}'
} > "$OUT.tmp.$$" && mv -f "$OUT.tmp.$$" "$OUT"
