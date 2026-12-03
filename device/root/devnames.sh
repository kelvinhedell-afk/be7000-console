#!/bin/sh
# 从米家/XiaoQiang 设备列表同步「MAC -> 设备名称」
OUT=/data/monitor/devnames.json
TMP=/tmp/devnames
LOGIN=http://127.0.0.1/cgi-bin/luci/api/xqsystem/login
T=$(curl -s -m 8 -d 'username=admin&password=@ADMIN_PASS_URLENC@&logtype=2' "$LOGIN" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')
[ -z "$T" ] && exit 1
curl -s -m 12 "http://127.0.0.1/cgi-bin/luci/;stok=$T/api/misystem/devicelist" -o $TMP.json 2>/dev/null
[ -s $TMP.json ] || { rm -f $TMP.json; exit 2; }
sed 's/},{/}\n{/g' $TMP.json | grep -o '"mac":"[^"]*"' | sed 's/.*"mac":"//;s/"$//' | grep -v '^$' > $TMP.macs
sed 's/},{/}\n{/g' $TMP.json | grep -o '"name":"[^"]*"' | sed 's/.*"name":"//;s/"$//' > $TMP.names
awk 'NR==FNR{a[NR]=$0; next} { if (a[FNR] != "") print a[FNR] "|" $0 }' $TMP.macs $TMP.names > $TMP.pairs
{
  printf '{"devices":{'
  awk -F'|' '!seen[toupper($1)]++ && $2 != "" { printf "%s\"%s\":\"%s\"", (n++ ? "," : ""), toupper($1), $2 }' $TMP.pairs
  printf '}}'
} > $OUT.tmp && mv $OUT.tmp $OUT
rm -f $TMP.json $TMP.macs $TMP.names $TMP.pairs
