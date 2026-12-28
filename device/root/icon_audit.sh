#!/bin/sh
# icon_audit.sh — 安全版图标补齐：只为「缺图标」的条目下载，绝不强制覆盖已有图标。
# 历史教训：旧版对 v* 前缀每天 force 重搜覆盖，导致 22 个不同应用被同一个错误图标覆盖。现已彻底去掉 force 逻辑。
MON=/data/monitor
ICONS=$MON/www/icons
APPS=$MON/apps.tsv
CUSTOM=$MON/custom-apps.tsv
touch "$CUSTOM" 2>/dev/null
n=0; ok=0
for id in $(awk -F'|' '$1!="" && !seen[$1]++{print $1}' "$APPS" "$CUSTOM"); do
  if [ ! -s "$ICONS/$id.png" ]; then
    n=$((n + 1))
    if "$MON/ifetch.sh" "$id" >/dev/null 2>&1; then ok=$((ok + 1)); fi
  fi
done
echo "$(date '+%Y-%m-%d %H:%M') safe-icon-audit missing=$n fetched=$ok" >> "$MON/icon_audit.log"
[ "$(wc -l < "$MON/icon_audit.log" 2>/dev/null || echo 0)" -gt 200 ] && tail -n 200 "$MON/icon_audit.log" > "$MON/icon_audit.log.tmp" && cat "$MON/icon_audit.log.tmp" > "$MON/icon_audit.log" && rm -f "$MON/icon_audit.log.tmp"
exit 0
