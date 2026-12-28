#!/bin/sh
# yyb_sweep.sh — 应用宝多源并发搜刮器（把原本只有 40 条的热门列表扩展为数百至两千+独立应用）
# 用法：sh yyb_sweep.sh <list: hot|top|new|kw> <关键词> <limit>
# 输出：TSV 行 `pkg \t name \t cat \t icon`（按来源优先级排序、按包名去重、分类经 libmeta 统一判定）

LIST=${1:-hot}
Q=$2
LIMIT=${3:-2000}
case "$LIMIT" in ''|*[!0-9]*) LIMIT=2000 ;; esac
[ "$LIMIT" -lt 1 ] && LIMIT=2000
[ "$LIMIT" -gt 5000 ] && LIMIT=5000

MON=/data/monitor
TMP=/tmp/yysweep.$$
rm -rf "$TMP"
mkdir -p "$TMP/pages"
trap 'rm -rf "$TMP"' EXIT INT TERM

UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0"

fetch_url() {
  fu_url=$1
  fu_name=$2
  fu_out="$TMP/pages/$fu_name.html"
  curl -s -m 18 -A "$UA" "$fu_url" -o "$fu_out" 2>/dev/null || rm -f "$fu_out"
  [ -f "$fu_out" ] || : > "$TMP/fail_$fu_name"
}
fetch_kw() {
  fk_q=$1
  fk_name=$2
  fk_out="$TMP/pages/$fk_name.html"
  curl -s -m 20 -A "$UA" -G --data-urlencode "q=$fk_q" "https://sj.qq.com/search" -o "$fk_out" 2>/dev/null || rm -f "$fk_out"
}

# 并发执行一批后台任务，限制最大并发数（默认 10），避免一次性 fork 过多把内存打爆
run_pool() {
  # 本脚本所有任务函数在同一 shell 内以 & 启动；调用方负责分批 wait
  return 0
}

if [ "$LIST" = "kw" ]; then
  # 关键词模式：支持空格/逗号/顿号分隔的多个关键词（最多 16 个），每个关键词一次搜索（应用宝每次搜索实测 ~69 条）
  kws=$(printf '%s' "$Q" | tr '，、；;' '   ' | awk '{ for(i=1;i<=NF;i++) if(length($i)>0 && n<16) a[++n]=$i; for(i=1;i<=n;i++) print a[i] }')
  n=0
  for kw in $kws; do
    [ -z "$kw" ] && continue
    n=$((n + 1))
    fetch_kw "$kw" "$(printf '10_kw%02d' $n)" &
    [ $((n % 8)) -eq 0 ] && wait
  done
  wait
  if [ "$n" -eq 0 ]; then LIST=hot; fi
fi

if [ "$LIST" = "top" ] || [ "$LIST" = "new" ] || [ "$LIST" = "hot" ]; then
  # 第一批：核心榜单页（并发 10 路）
  fetch_url "https://sj.qq.com/app/rank" "00_apprank" &
  fetch_url "https://sj.qq.com/software/rank" "01_softrank" &
  fetch_url "https://sj.qq.com/software/new" "02_softnew" &
  fetch_url "https://sj.qq.com/app" "03_app" &
  fetch_url "https://sj.qq.com/game" "04_game" &
  fetch_url "https://sj.qq.com/software" "05_soft" &
  fetch_url "https://sj.qq.com/popular-app-list" "06_pop" &
  fetch_url "https://sj.qq.com/recommend-list" "07_rec" &
  wait
fi

if [ "$LIST" = "hot" ]; then
  # 第二批：从 /game 提取游戏分类页链接（实测 23 个）+ 应用宝全部 20 个应用分类页 + 46 个领域高频热词
  grep -o 'href="/game/[0-9]*"' "$TMP/pages/04_game.html" 2>/dev/null | sed 's/href="//; s/"//' | sort -u > "$TMP/gcats.txt"
  # 动态生成 20 个软件分类页（已在页面上的链接优先）
  grep -o 'href="/app/[0-9]*"' "$TMP/pages/03_app.html" "$TMP/pages/00_apprank.html" 2>/dev/null | sed 's/.*href="\([^"]*\)".*/\1/; s/"//' | awk '{ sub(/.*:\/app\//, "/app/"); if ($0 ~ /^\/app\/[0-9]+$/) print }' > "$TMP/acats.txt"
  # 兜底分类 id（应用宝公开分类）
  for cid in 110005 200002 200003 200004 200005 200006 200007 200008 200009 200010 200011 200012 200013 200014 200015 200016 200017 200018 210056 310010; do
    printf '/app/%s\n' "$cid" >> "$TMP/acats.txt"
  done
  sort -u "$TMP/acats.txt" > "$TMP/acats.u" && mv "$TMP/acats.u" "$TMP/acats.txt"

  j=0
  for p in $(cat "$TMP/acats.txt"); do
    case "$p" in /app/[0-9]*) ;; *) continue ;; esac
    j=$((j + 1))
    fetch_url "https://sj.qq.com$p" "30_acat_${p#/app/}" &
    [ $((j % 10)) -eq 0 ] && wait
  done
  wait

  g=0
  for p in $(cat "$TMP/gcats.txt"); do
    case "$p" in /game/[0-9]*) ;; *) continue ;; esac
    g=$((g + 1))
    fetch_url "https://sj.qq.com$p" "20_gcat_${p#/game/}" &
    [ $((g % 10)) -eq 0 ] && wait
  done
  wait

  KWS="社交 视频 音乐 购物 游戏 小说 阅读 工具 教育 生活 拍照 相机 天气 地图 银行 支付 理财 汽车 旅游 外卖 招聘 健康 运动 新闻 浏览器 输入法 壁纸 翻译 办公 网盘 直播 动漫 宠物 母婴 房产 二手 短剧 影视 停车 快递 菜谱 三国 传奇 健身 美妆 亲子"
  i=0
  for kw in $KWS; do
    i=$((i + 1))
    fetch_kw "$kw" "$(printf '40_hotkw%02d' $i)" &
    [ $((i % 10)) -eq 0 ] && wait
  done
  wait
fi

# 解析所有 HTML -> 批量分类 -> 按顺序去重并截取 LIMIT 行
set -- "$TMP/pages"/*.html
if [ "$1" = "$TMP/pages/*.html" ] || [ -z "$1" ]; then
  exit 0
fi
lua "$MON/yyb_parse.lua" "$@" > "$TMP/raw.tsv" 2>"$TMP/err.log"
[ -s "$TMP/raw.tsv" ] || exit 0

# 转成 libmeta mapcat-batch 输入：is_game \t cate \t tags \t name \t pkg
awk -F'\t' 'BEGIN{OFS="\t"} NF>=6 { print $4, $5, $6, $2, $1 }' "$TMP/raw.tsv" > "$TMP/min.tsv"
lua "$MON/libmeta.lua" mapcat-batch < "$TMP/min.tsv" > "$TMP/cats.txt" 2>/dev/null

# 合并分类、兜底过滤无效名称、按原始顺序输出 LIMIT 条
awk -F'\t' -v lim="$LIMIT" '
  FILENAME == ARGV[1] { cat[FNR] = ($0 != "" ? $0 : "工具"); next }
  NF >= 6 && $1 ~ /^[A-Za-z][A-Za-z0-9_]*\.[A-Za-z0-9_.]+$/ && $1 !~ /\.pcgame\./ {
    c = cat[FNR]
    if (c !~ /^(游戏|视频|音乐|聊天|金融|购物|下载|招聘|生活|教育|阅读|工具|常用网站|AI)$/) c = "工具"
    nm = $2; gsub(/\|/, " ", nm)
    if (nm == "") nm = $1
    printf "%s\t%s\t%s\t%s\n", $1, nm, c, $3
    n++
    if (n >= lim) exit
  }
' "$TMP/cats.txt" "$TMP/raw.tsv"
