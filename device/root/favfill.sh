#!/bin/sh
# favfill.sh — 一键补缺网站图标：把「网站访问」最近 7 天出现过的域名（可注册主域）逐个交给 cgi-bin/fav 后台模式抓 favicon
# 状态：/tmp/favfill/{pid,meta,done.tsv,finished}；由 cgi-bin/favfill 读取展示；运行中重复调用直接退出
MON=/data/monitor
D=/tmp/favfill
FAVDIR=$MON/www/fav
SESS=$MON/visits/sessions
FAV=$MON/www/cgi-bin/fav
mkdir -p "$D" 2>/dev/null
now=$(date +%s)
if [ -f "$D/pid" ]; then
  pid=$(cat "$D/pid" 2>/dev/null)
  case "$pid" in ''|*[!0-9]*) pid=0 ;; esac
  if [ "$pid" -gt 0 ] && kill -0 "$pid" 2>/dev/null; then exit 0; fi
fi
echo $$ > "$D/pid"
: > "$D/done.tsv"
rm -f "$D/finished" "$D/miss.txt"
: > "$D/domains.tmp"
for f in "$SESS"/*.tsv; do
  [ -f "$f" ] || continue
  awk -F'\t' '{print $2}' "$f"
done | lua "$MON/favdomains.lua" > "$D/domains.tmp" 2>/dev/null
mv -f "$D/domains.tmp" "$D/domains"

rm -f "$D/q1" "$D/q2" "$D/q3"
: > "$D/todo"
total=0
while IFS= read -r dom; do
  [ -n "$dom" ] || continue
  cf="$FAVDIR/$dom.bin"; ctf="$FAVDIR/$dom.ct"
  if [ -s "$cf" ] && [ -s "$ctf" ]; then continue; fi
  nf="/tmp/fav_neg/$dom"
  if [ -f "$nf" ]; then
    mt=$(date -r "$nf" +%s 2>/dev/null || echo 0)
    case "$mt" in ''|*[!0-9]*) mt=0 ;; esac
    [ $((now - mt)) -lt 900 ] && continue
  fi
  total=$((total + 1))
  echo "$dom" >> "$D/todo"
  echo "$dom" >> "$D/q$((total % 3 + 1))"
done < "$D/domains"
echo "total=$total" > "$D/meta"

worker() {
  q="$1"
  [ -f "$q" ] || return 0
  while IFS= read -r dom; do
    [ -n "$dom" ] || continue
    FAV_BG=1 D="$dom" /bin/sh "$FAV" </dev/null >/dev/null 2>&1
    if [ -s "$FAVDIR/$dom.bin" ] && [ -s "$FAVDIR/$dom.ct" ]; then
      printf 'ok\t%s\n' "$dom" >> "$D/done.tsv"
    else
      printf 'fail\t%s\n' "$dom" >> "$D/done.tsv"
    fi
  done < "$q"
}
worker "$D/q1" &
worker "$D/q2" &
worker "$D/q3" &
wait
rm -f "$D/pid"
echo "finished=$(date +%s)" > "$D/finished"
