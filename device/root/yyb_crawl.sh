#!/bin/sh
# 应用宝增量采集：按种子应用的相似推荐，反查包名/名称/图标，归档到 apps.tsv
# 每天跑一次（cron），游标轮转，避免一次抓太多
APPS=/data/monitor/apps.tsv
CATS=/data/monitor/yyb_cats.tsv
CURSOR=/data/monitor/yyb_cursor
SEEDS=5          # 每次取多少个种子应用
MAXICON=6         # 本次顺手补几个图标（其余交给 ensure.sh）
OUT=/tmp/yyb_out.$$
ADDED=/tmp/yyb_added.$$
: > "$OUT"; : > "$ADDED"

total=$(wc -l < "$APPS")
start=$(cat "$CURSOR" 2>/dev/null || echo 1)
case "$start" in ''|*[!0-9]*) start=1 ;; esac
[ "$start" -gt "$total" ] && start=1
end=$((start + SEEDS - 1))
[ "$end" -gt "$total" ] && end=$total

awk -v s="$start" -v e="$end" 'NR>=s && NR<=e' "$APPS" | while IFS='|' read -r id name pkg cat rest; do
  [ -z "$pkg" ] && continue
  page=/tmp/yyb_p.$$
  curl -s -m 20 -A "Mozilla/5.0" "https://sj.qq.com/similar-app-list/$pkg" -o "$page" 2>/dev/null || continue
  grep -o '"pkg_name":"[^"]*","app_id":"[^"]*","name":"[^"]*","icon":"[^"]*"' "$page" 2>/dev/null |
    sed 's/"pkg_name":"//; s/","app_id":"/|/; s/","name":"/|/; s/","icon":"/|/; s/"$//' |
    awk -F'|' -v c="$cat" '$1 != "com.tencent.android.qqdownloader" && $1 != "" { print $1"|"$3"|"c }' >> "$OUT"
  rm -f "$page"
done

# 已存在的包名
cut -d'|' -f3 "$APPS" | sort -u > /tmp/yyb_have.$$

# 新包名入库（去重，保留第一次出现的分类）
sort -u "$OUT" > /tmp/yyb_uniq.$$
while IFS='|' read -r pkg name cat; do
  [ -z "$pkg" ] && continue
  grep -qx "$pkg" /tmp/yyb_have.$$ && continue
  # 名称里去掉竖线，避免破坏 TSV
  nm=$(printf '%s' "$name" | tr '|' ' ')
  printf '%s|%s|%s|%s|\n' "$pkg" "$nm" "$pkg" "$cat" >> "$APPS"
  echo "$pkg" >> "$ADDED"
  echo "$pkg" >> /tmp/yyb_have.$$
done < /tmp/yyb_uniq.$$

# 顺手补几个图标
n=0
while read -r id; do
  [ -z "$id" ] && continue
  /data/monitor/ifetch.sh "$id" >/dev/null 2>&1
  n=$((n+1))
  [ "$n" -ge "$MAXICON" ] && break
done < "$ADDED"

# 轮转游标
next=$((end + 1))
[ "$next" -gt "$total" ] && next=1
echo "$next" > "$CURSOR"

added=$(wc -l < "$ADDED")
rm -f "$OUT" "$ADDED" /tmp/yyb_have.$$ /tmp/yyb_uniq.$$
msg="yyb: seeds=$start..$end added=$added total=$(wc -l < "$APPS")"
echo "$msg"
echo "$(date '+%Y-%m-%d %H:%M') $msg" >> /data/monitor/yyb_crawl.log
