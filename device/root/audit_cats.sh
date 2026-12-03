#!/bin/sh
# 全量分类体检：遍历 apps.tsv 有包名的条目，查应用宝 is_game，
# is_game=1 但分类不是「游戏」的 → 改为「游戏」。只做「补游戏」这一个单方向修正。
# 用法：audit_cats.sh [limit] [文件]
APPS=${2:-/data/monitor/apps.tsv}
CUSTOM=/data/monitor/custom-apps.tsv
COLS=/data/monitor/recat_cols.tsv
REPORT=/data/monitor/audit_cats.report
BAK="/data/monitor/apps.tsv.bak-$(date +%s)"
LIMIT=${1:-0}
touch "$COLS" 2>/dev/null
cp "$APPS" "$BAK"
ls -1t /data/monitor/apps.tsv.bak-* 2>/dev/null | tail -n +4 | while read -r old; do rm -f "$old"; done

fetchone() {
  pkg=$1
  row=$(awk -F'|' -v p="$pkg" '$1==p{print $2"|"$3; exit}' "$COLS" 2>/dev/null)
  [ -n "$row" ] && { echo "$row"; return; }
  tmp=/tmp/ac.$$
  curl -s -m 18 -A "Mozilla/5.0" "https://sj.qq.com/appdetail/$pkg" -o "$tmp" 2>/dev/null
  awk -v pkg="$pkg" '
    function fld(s, key,   p, v, q) {
      p = index(s, "\"" key "\":\"")
      if (p == 0) return ""
      v = substr(s, p + length(key) + 4)
      q = index(v, "\"")
      if (q == 0) return ""
      return substr(v, 1, q - 1)
    }
    {
      p = index($0, "\"pkg_name\":\"" pkg "\"")
      if (p == 0) next
      rest = substr($0, p)
      print fld(rest, "is_game") "|" fld(rest, "cate_name_new")
      exit
    }
  ' "$tmp" > /tmp/acv.$$
  rm -f "$tmp"
  rv=$(cat /tmp/acv.$$); rm -f /tmp/acv.$$
  [ -z "$rv" ] && rv="|"
  echo "$pkg|$rv" >> "$COLS"
  echo "$rv"
}

: > "$REPORT"
fixed=0; checked=0; miss=0
: > /tmp/ac_new.$$
while IFS='|' read -r id name pkg cat rest; do
  [ -z "$id" ] && continue
  newcat="$cat"
  if [ -n "$pkg" ]; then
    if [ "$LIMIT" -gt 0 ] && [ "$checked" -ge "$LIMIT" ]; then
      printf '%s|%s|%s|%s|%s\n' "$id" "$name" "$pkg" "$newcat" "$rest" >> /tmp/ac_new.$$
      continue
    fi
    checked=$((checked + 1))
    rv=$(fetchone "$pkg")
    isg=$(echo "$rv" | cut -d'|' -f1)
    cl=$(echo "$rv" | cut -d'|' -f2)
    if [ -z "$isg" ]; then
      miss=$((miss + 1))
    elif [ "$isg" = "1" ] && [ "$cat" != "游戏" ]; then
      newcat="游戏"
      fixed=$((fixed + 1))
      echo "FIX $id | $name | $cat -> 游戏 (cate=$cl)" >> "$REPORT"
    fi
    usleep 200000
  fi
  printf '%s|%s|%s|%s|%s\n' "$id" "$name" "$pkg" "$newcat" "$rest" >> /tmp/ac_new.$$
done < "$APPS"
cp /tmp/ac_new.$$ "$APPS"
rm -f /tmp/ac_new.$$
echo "audit: checked=$checked fixed=$fixed noinfo=$miss backup=$BAK" >> "$REPORT"
echo "audit: checked=$checked fixed=$fixed noinfo=$miss"
