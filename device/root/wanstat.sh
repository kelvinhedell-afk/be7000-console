#!/bin/sh
# WAN 流量按天累计：每分钟由 cron 调用
# 真实上网口从默认路由动态获取（BE7000 是 pppoe-wan），没有则回退 eth3
D=/data/monitor
S=$D/wan_state
H=$D/wan_hours
L=$D/wan_daily
WH=$D/wan_hourly.tsv
IFACE=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
[ -z "$IFACE" ] && IFACE=eth3
normalize() {
  echo "$1" | awk '{for(i=1;i<=24;i++) printf "%s%s", (i>1?" ":""), ($i==""?0:$i); print ""}'
}
day=$(date +%F)
hour=$(date +%H)
hour=${hour#0}
hour=$((hour + 1))
set -- $(awk -v dev="$IFACE:" '$1==dev{gsub(/:/,"",$1);print $2,$10}' /proc/net/dev)
rx=$1; tx=$2
[ -z "$rx" ] && exit 0
[ -f "$S" ] && read sday brx btx arx atx lrx ltx siface < "$S"
if [ -z "$sday" ]; then sday=$day; brx=$rx; btx=$tx; arx=0; atx=0; fi
if [ "$sday" != "$day" ]; then
  if [ -n "$lrx" ]; then echo "$sday $((arx+lrx-brx)) $((atx+ltx-btx))" >> "$L"; fi
  if [ -f "$L" ]; then tail -n 30 "$L" > "$L.tmp" && mv "$L.tmp" "$L"; fi
  sday=$day; brx=$rx; btx=$tx; arx=0; atx=0; lrx=""; ltx=""
elif [ -n "$siface" ] && [ "$siface" != "$IFACE" ]; then
  if [ -n "$lrx" ]; then arx=$((arx + lrx - brx)); atx=$((atx + ltx - btx)); fi
  sday=$day; brx=$rx; btx=$tx; lrx=""; ltx=""
elif [ -n "$lrx" ] && { [ "$rx" -lt "$lrx" ] || [ "$tx" -lt "$ltx" ]; }; then
  arx=$((arx + lrx - brx)); atx=$((atx + ltx - btx)); brx=$rx; btx=$tx
fi
hrx=""; htx=""
if [ -f "$H" ]; then
  hday=$(head -n 1 "$H")
  hrx=$(sed -n 2p "$H")
  htx=$(sed -n 3p "$H")
fi
if [ "$hday" != "$day" ]; then
  # 跨天：把上一天 24 小时分布（rx 24 值 + tx 24 值）追加到 wan_hourly.tsv，
  # 供流量统计按天查看小时明细（wan_hours 每天被覆盖，只保当天）。
  if [ -n "$hday" ]; then
    echo "$hday $(normalize "$hrx") $(normalize "$htx")" >> "$WH"
    tail -n 30 "$WH" > "$WH.tmp" && mv "$WH.tmp" "$WH"
  fi
  hrx=""; htx=""
fi
hrx=$(normalize "$hrx")
htx=$(normalize "$htx")
if [ -n "$lrx" ]; then
  drx=$((rx - lrx)); dtx=$((tx - ltx))
  [ "$drx" -lt 0 ] && drx=0
  [ "$dtx" -lt 0 ] && dtx=0
  hrx=$(echo $hrx | awk -v h=$hour -v d=$drx '{for(i=1;i<=NF;i++) if(i==h) $i=$i+d; print}')
  htx=$(echo $htx | awk -v h=$hour -v d=$dtx '{for(i=1;i<=NF;i++) if(i==h) $i=$i+d; print}')
fi
echo "$sday $brx $btx $arx $atx $rx $tx $IFACE" > "$S"
printf '%s\n%s\n%s\n' "$day" "$hrx" "$htx" > "$H"
