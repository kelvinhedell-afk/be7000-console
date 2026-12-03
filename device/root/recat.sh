#!/bin/sh
# 按应用宝 is_game / cate_name_new 校正分类
# 用法：recat.sh custom   → 校正 custom-apps.tsv（导入项）
#       recat.sh check    → 只体检 apps.tsv，输出可疑条目，不改文件
CUSTOM=/data/monitor/custom-apps.tsv
APPS=/data/monitor/apps.tsv
ICONS=/data/monitor/www/icons
MODE=${1:-custom}
COLS=/data/monitor/recat_cols.tsv
LOG=/data/monitor/recat.log
touch "$CUSTOM" "$COLS" 2>/dev/null

# pkg -> (is_game|cate) 查应用宝详情页，结果缓存到 COLS
fetchone() {
  pkg=$1
  row=$(awk -F'|' -v p="$pkg" '$1==p{print $2"|"$3; exit}' "$COLS" 2>/dev/null)
  [ -n "$row" ] && { echo "$row"; return; }
  tmp=/tmp/rc.$$
  curl -s -m 20 -A "Mozilla/5.0" "https://sj.qq.com/appdetail/$pkg" -o "$tmp" 2>/dev/null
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
  ' "$tmp" > /tmp/rcv.$$
  rm -f "$tmp"
  rv=$(cat /tmp/rcv.$$)
  rm -f /tmp/rcv.$$
  [ -z "$rv" ] && rv="|$"
  echo "$pkg|$rv" >> "$COLS"
  echo "$rv"
}

# 分类映射（与 appsearch.cgi 保持一致）
mapcat() {
  echo "$1" | awk '{
    c = $0
    if (c ~ /SLG|AVG|STG|RPG|MOBA|棋牌|休闲|养成|游戏|射击|策略|动作|冒险|角色|竞技|模拟|辅助|卡牌|体育|竞速|益智/) { print "游戏"; exit }
    if (c == "视频") { print "视频"; exit }
    if (c == "音乐") { print "音乐"; exit }
    if (c == "社交") { print "聊天"; exit }
    if (c == "理财") { print "金融"; exit }
    if (c == "购物") { print "购物"; exit }
    if (c == "下载" || c == "网盘") { print "下载"; exit }
    if (c == "招聘") { print "招聘"; exit }
    if (c == "教育" || c == "阅读" || c == "健康" || c == "生活") { print "生活"; exit }
    print "工具"
  }'
}

if [ "$MODE" = "check" ]; then
  # 只体检：名字里明显是游戏的，分类却不是游戏
  awk -F'|' '$4 != "游戏" && ($2 ~ /游戏|王者|吃鸡|和平精英|英雄|传奇|斗地主|消消乐|跑酷|塔防|射击|闯关|大作战|之戰|之战|派对|王国|秘境|幻想|江湖|三国|西游|魔兽|联盟|对决|争霸|竞技|棋|牌|MOBA|RPG|SLG/ ) {print "GAME? " $1 " | " $2 " | 现分类=" $4}' "$APPS" | head -50
  exit 0
fi

# 校正 custom-apps.tsv
changed=0; total=0; fixed=0
cp "$CUSTOM" /tmp/rc_orig.$$ 2>/dev/null
: > /tmp/rc_new.$$
while IFS='|' read -r id name pkg cat rest; do
  [ -z "$id" ] && continue
  total=$((total + 1))
  rv=$(fetchone "$pkg")
  isg=$(echo "$rv" | cut -d'|' -f1)
  cl=$(echo "$rv" | cut -d'|' -f2)
  newcat=""
  if [ "$isg" = "1" ]; then newcat="游戏"; elif [ -n "$cl" ]; then newcat=$(mapcat "$cl"); fi
  [ -z "$newcat" ] && newcat="$cat"
  if [ "$newcat" != "$cat" ]; then
    changed=$((changed + 1)); fixed=$((fixed + 1))
    echo "$(date '+%m-%d %H:%M') $id $cat -> $newcat (is_game=$isg cate=$cl)" >> "$LOG"
  fi
  printf '%s|%s|%s|%s|%s\n' "$id" "$name" "$pkg" "$newcat" "$rest" >> /tmp/rc_new.$$
done < "$CUSTOM"
cp /tmp/rc_new.$$ "$CUSTOM"
rm -f /tmp/rc_new.$$ /tmp/rc_orig.$$
echo "recat: total=$total changed=$changed"
