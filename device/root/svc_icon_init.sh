#!/bin/sh
# svc_icon_init.sh — 为「网络/云服务」专用卡（app_domains.tsv 的 @app svc_*）拉专属官网 favicon
# 原则：
#   1) 只用该服务自己的域名（官网图标 / apple-touch-icon / Google s2 非默认地球），绝不借其它 App 图标；
#   2) 拉不到就保持无图标（前端显示首字圆标），绝不留通用占位图或与其它卡片重复的图标；
#   3) 幂等：已有有效图标的不重拉；拉不到的 7 天内不重试，避免每次开机都反复外网请求。
MON=${MON_DIR:-/data/monitor}
ICONS=$MON/www/icons
SRC=$MON/icons_src.tsv
RULES=$MON/app_domains.tsv
TRIED=$MON/.svc_icon_tried
[ -f "$RULES" ] || exit 0
mkdir -p "$ICONS" 2>/dev/null
touch "$SRC" "$TRIED" 2>/dev/null

now=$(date +%s 2>/dev/null || echo 0)
case "$now" in ''|*[!0-9]*) now=0 ;; esac

# 同步第 5 列域名，保证策略按应用封禁覆盖到服务卡域名
[ -x "$MON/domain_rules_sync.sh" ] && sh "$MON/domain_rules_sync.sh" >/dev/null 2>&1

TMT="/tmp/svc_tried.$$"
: > "$TMT"
pids=""
n=0
awk -F'|' '$1=="@app" && $2 ~ /^svc_/ { print $2 }' "$RULES" | sort -u | while read -r id; do
  [ -n "$id" ] || continue
  f="$ICONS/$id.png"
  if [ -s "$f" ] && [ ! -f "$f.ph" ]; then
    # 已有图标但不在锁定表也保留；先跳过
    continue
  fi
  last=$(awk -F'\t' -v i="$id" '$1==i { print $2 }' "$TRIED" 2>/dev/null | tail -1)
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  if [ "$now" -gt 0 ] && [ $((now - last)) -lt 604800 ]; then
    continue
  fi
  sh "$MON/ifetch.sh" "$id" >/dev/null 2>&1
  # 统一放到锁外写，避免并发交错（这里单进程循环，安全）
  awk -F'\t' -v i="$id" '$1!=i' "$TRIED" > "$TMT" 2>/dev/null
  cat "$TMT" > "$TRIED"
  printf '%s\t%s\n' "$id" "$now" >> "$TRIED"
done
rm -f "$TMT"

# 跨服务卡 MD5 去重：两个不同服务卡共享同一张 favicon 时全部移除，退回清晰的首字圆标
TMPL="$ICONS/.svc_md5.$$"
: > "$TMPL"
for f in "$ICONS"/svc_*.png; do
  [ -f "$f" ] || continue
  id=$(basename "$f" .png)
  m=$(md5sum "$f" 2>/dev/null | cut -d' ' -f1)
  [ -n "$m" ] && printf '%s\t%s\n' "$m" "$id" >> "$TMPL"
done
for m in $(awk -F'\t' '{c[$1]++} END { for (k in c) if (c[k] > 1) print k }' "$TMPL"); do
  for id in $(awk -F'\t' -v mm="$m" '$1==mm { print $2 }' "$TMPL"); do
    rm -f "$ICONS/$id.png"
    awk -F'|' -v i="$id" '$1!=i' "$SRC" > "$SRC.t" 2>/dev/null && cat "$SRC.t" > "$SRC" && rm -f "$SRC.t"
  done
done
rm -f "$TMPL"
exit 0
