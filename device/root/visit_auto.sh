#!/bin/sh
# visit_auto.sh — cron 每分钟无头采集（不依赖面板是否打开）
# 作用：刷新 Clash 快照 + AdGuard querylog，并让 visit_collect 的「终端访问会话」持续记录，
#       面板关着的时候也能积累最近 7 天的应用/域名访问起止时间。
D=/tmp/visits
mkdir -p "$D" 2>/dev/null
now=$(date +%s)

# 1) Clash 快照（拉不到不影响 conntrack 通道）
curl -s -m 4 -o "$D/cur.tmp" http://127.0.0.1:9999/connections 2>/dev/null
sz=$(wc -c < "$D/cur.tmp" 2>/dev/null | tr -d ' ')
[ -z "$sz" ] && sz=0
if [ "$sz" -ge 20 ]; then mv -f "$D/cur.tmp" "$D/cur.json"; else rm -f "$D/cur.tmp"; fi

# 2) AdGuard querylog（每 25 秒最多一次）→ 刷新 IP→域名 反查表
qt=0
if [ -f "$D/qlog.json" ]; then
  qt=$(date -r "$D/qlog.json" +%s 2>/dev/null)
  case "$qt" in ""|*[!0-9]*) qt=0 ;; esac
fi
if [ $((now - qt)) -ge 25 ]; then
  ah=$(cat /data/monitor/agh.auth 2>/dev/null | tr -d '\r\n')
  if [ -n "$ah" ]; then
    curl -s -m 8 -H "Authorization: Basic $ah" "http://127.0.0.1:3000/control/querylog?limit=10000" -o "$D/qlog.tmp" 2>/dev/null
    qsz=$(wc -c < "$D/qlog.tmp" 2>/dev/null | tr -d ' ')
    [ -z "$qsz" ] && qsz=0
    if [ "$qsz" -gt 1000 ]; then
      mv -f "$D/qlog.tmp" "$D/qlog.json"
      lua /data/monitor/visit_collect.lua dnsupdate >/dev/null 2>"$D/err_dns.log" || true
    else
      rm -f "$D/qlog.tmp"
    fi
  fi
fi

# 3) 增量汇总（单实例锁在 visit_collect 里；tick 节流 60s）
lua /data/monitor/visit_collect.lua 300 >/dev/null 2>"$D/err.log" || true
