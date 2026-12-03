#!/bin/sh
# 图标轮检：每天强制重抓 N 个应用的图标，纠正模糊匹配造成的错图标
APPS=/data/monitor/apps.tsv
CUR=/data/monitor/icon_audit_cursor
LOG=/data/monitor/icon_audit.log
N=${1:-20}
total=$(wc -l < "$APPS")
start=$(cat "$CUR" 2>/dev/null || echo 1)
case "$start" in ''|*[!0-9]*) start=1 ;; esac
[ "$start" -gt "$total" ] && start=1
end=$((start + N - 1))
[ "$end" -gt "$total" ] && end=$total
awk -F'|' -v s="$start" -v e="$end" 'NR>=s && NR<=e { print $1 }' "$APPS" | while read -r id; do
  [ -z "$id" ] && continue
  src=$(/data/monitor/ifetch.sh "$id" force 2>/dev/null)
  echo "$(date '+%Y-%m-%d %H:%M') $id ${src:-fail}" >> "$LOG"
done
next=$((end + 1))
[ "$next" -gt "$total" ] && next=1
echo "$next" > "$CUR"
echo "audit: $start..$end"
