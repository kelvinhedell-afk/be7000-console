#!/bin/sh
# play_sweep.sh — Google Play 多源搜刮（输出契约同 yyb_sweep.sh：TSV pkg \t name \t cat \t icon）
# 用法: play_sweep.sh <mode: hot|top|new|kw> <kwq> [limit] [refresh(0/1)]
#   top — 20 个热门分类页（hl=en_US&gl=US）+ 7 个中文高频词，约 600 款（约 20~35s，缓存 20 分钟）
#   hot — 全量：40 个应用/游戏分类 + 约 110 个高频中英词，数千款去重（约 60~100s，缓存 20 分钟）
#   new — 效率/工具/摄影等分类 + 新品关键词
#   kw  — 按空格/逗号分隔的多个关键词（最多 30 个词）并发搜刮
# 内存安全（防 OOM，路由器空闲内存常只有 60MB）：
#   - HTML 临时文件写 U 盘（不占 /tmp tmpfs 内存），解析完立即删除
#   - 每批 4 个 curl 并发下载，wait 后**串行单个 Lua 进程**解析这批文件，绝不并发 10 个 Lua 读 1.5MB HTML
#   - 分类页用 hl=en_US&gl=US（zh_TW 分类页常无卡片壳）；搜索页用 hl=zh_CN&gl=US（中文标题）

MODE=${1:-hot}
KWQ=${2:-}
LIMIT=${3:-5000}
REFRESH=${4:-0}
case "$LIMIT" in ''|*[!0-9]*) LIMIT=5000 ;; esac
[ "$LIMIT" -lt 1 ] && LIMIT=5000
[ "$LIMIT" -gt 5000 ] && LIMIT=5000

MON=/data/monitor
# 解析器版本号：升级 play_parse.lua 时递增，自动丢弃旧缓存格式
PV="v3"
kkey=$(printf '%s|%s|%s' "$PV" "$MODE" "$KWQ" | md5sum | cut -c1-12)
CACHE="/tmp/.play_sweep_cache_${kkey}.tsv"
BUSYLOCK="/tmp/.play_sweep_lock_${kkey}.lock"

# 找 U 盘挂载目录做临时缓冲（有至少 30MB 可用优先，否则退 /data/monitor）
WROOT=""
for u in /mnt/usb-*; do
  if [ -d "$u/panel" ]; then
    WROOT="$u/panel/.ps_tmp"
    break
  fi
done
if [ -z "$WROOT" ]; then WROOT="/data/monitor/.ps_tmp"; fi
mkdir -p "$WROOT" 2>/dev/null || WROOT=/tmp/.ps_tmp
mkdir -p "$WROOT" 2>/dev/null

MPORT=$(awk -F'[:[:space:]]+' '/^[[:space:]]*mixed-port:/ {print $2; exit}' /data/ShellCrash/config.yaml 2>/dev/null)
case "$MPORT" in ''|*[!0-9]*) MPORT=7890 ;; esac
PX="http://127.0.0.1:$MPORT"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

now=$(date +%s)
cache_fresh() {
  [ -s "$CACHE" ] || return 1
  local mt
  mt=$(date -r "$CACHE" +%s 2>/dev/null || echo 0)
  [ "$mt" -gt 0 ] && [ $((now - mt)) -ge 0 ] && [ $((now - mt)) -lt 1200 ]
}

if [ "$REFRESH" != "1" ] && cache_fresh; then
  head -n "$LIMIT" "$CACHE"
  exit 0
fi

# 同查询互斥锁（PID 存活检查，死锁立即接管）
if ! mkdir "$BUSYLOCK" 2>/dev/null; then
  owner=$(cat "$BUSYLOCK/pid" 2>/dev/null || echo "")
  if [ -z "$owner" ] || ! kill -0 "$owner" 2>/dev/null; then
    rm -rf "$BUSYLOCK" 2>/dev/null
    mkdir "$BUSYLOCK" 2>/dev/null || exit 0
  else
    w=0
    while [ "$w" -lt 120 ]; do
      sleep 2; w=$((w + 2))
      now=$(date +%s)
      if cache_fresh; then head -n "$LIMIT" "$CACHE"; exit 0; fi
      if ! kill -0 "$owner" 2>/dev/null; then break; fi
    done
    now=$(date +%s)
    if cache_fresh; then head -n "$LIMIT" "$CACHE"; exit 0; fi
    rm -rf "$BUSYLOCK" 2>/dev/null
    mkdir "$BUSYLOCK" 2>/dev/null || exit 0
  fi
fi
printf '%s\n' "$$" > "$BUSYLOCK/pid"

W="$WROOT/w_${kkey}_$$"
rm -rf "$W"; mkdir -p "$W"
# 严禁 trap EXIT（BusyBox ash 的 $(...) 与后台子 shell 会继承 EXIT trap，把父脚本目录删掉）！
trap 'rm -rf "$W" "$BUSYLOCK" 2>/dev/null; exit 1' INT TERM HUP

LIST="$W/list.tsv"
: > "$LIST"

add_cat() { printf 'CAT\t%s\t%s\t%s\n' "$1" "$2" "$3" >> "$LIST"; }
add_kw() { printf 'KW\t%s\t%s\t%s\n' "$1" "${2:-0}" "${3:-工具}" >> "$LIST"; }

TOP_CATS="SOCIAL COMMUNICATION VIDEO_PLAYERS TOOLS PRODUCTIVITY FINANCE SHOPPING MUSIC_AND_AUDIO BOOKS_AND_REFERENCE NEWS_AND_MAGAZINES EDUCATION LIFESTYLE HEALTH_AND_FITNESS GAME_ACTION GAME_STRATEGY GAME_CASUAL TRAVEL_AND_LOCAL MAPS_AND_NAVIGATION PHOTOGRAPHY PERSONALIZATION"

case "$MODE" in
  top)
    for c in $TOP_CATS; do
      isg=0; hint="工具"
      case "$c" in
        GAME_*) isg=1; hint="游戏" ;;
        SOCIAL) hint="社交" ;; COMMUNICATION) hint="聊天 通讯" ;; VIDEO_PLAYERS) hint="视频" ;;
        PRODUCTIVITY) hint="办公" ;; FINANCE) hint="金融" ;; SHOPPING) hint="购物" ;;
        MUSIC_AND_AUDIO) hint="音乐" ;; BOOKS_AND_REFERENCE) hint="阅读" ;; NEWS_AND_MAGAZINES) hint="新闻" ;;
        EDUCATION) hint="教育" ;; LIFESTYLE) hint="生活" ;; HEALTH_AND_FITNESS) hint="健康 运动" ;;
        TRAVEL_AND_LOCAL) hint="出行 旅游" ;; MAPS_AND_NAVIGATION) hint="地图 导航" ;; PHOTOGRAPHY) hint="摄影 相机" ;;
        PERSONALIZATION) hint="主题 壁纸" ;;
      esac
      add_cat "$c" "$isg" "$hint"
    done
    for k in 微信 抖音 淘宝 游戏 音乐 视频 小说; do add_kw "$k" 0 常用; done
    ;;
  new)
    for c in TOOLS PRODUCTIVITY PHOTOGRAPHY EDUCATION BOOKS_AND_REFERENCE LIFESTYLE PERSONALIZATION; do
      add_cat "$c" 0 工具
    done
    for k in AI助手 效率工具 扫描 翻译 笔记 待办 日程 小组件 习惯打卡 备忘录 文件管理 拼图 修图 语音转文字; do
      add_kw "$k" 0 工具
    done
    add_kw "记账" 0 金融
    ;;
  kw)
    words=$(printf '%s' "$KWQ" | tr '，、；;' '    ' | awk '{ n=0; for(i=1;i<=NF;i++) if(length($i)>0 && n<30) n++ ; for(i=1;i<=n;i++) print $i }')
    # 不传写死的「工具」提示，交给 libmeta 按应用真实名称与包名分类
    for w in $words; do add_kw "$w" 0 ""; done
    [ -s "$LIST" ] || add_kw "app" 0 ""
    ;;
  *) # hot 全量
    for c in $TOP_CATS GAME_ADVENTURE GAME_RPG GAME_SIMULATION GAME_SPORTS GAME_PUZZLE GAME_BOARD FOOD_AND_DRINK HOUSE_AND_HOME AUTO_AND_VEHICLES BUSINESS ART_AND_DESIGN BEAUTY MEDICAL COMICS SPORTS WEATHER ENTERTAINMENT; do
      isg=0; hint=""
      case "$c" in
        GAME_*) isg=1; hint="游戏" ;;
        SOCIAL|DATING) hint="聊天" ;;
        COMMUNICATION) hint="聊天" ;;
        VIDEO_PLAYERS|ENTERTAINMENT) hint="视频" ;;
        PRODUCTIVITY|BUSINESS|TOOLS) hint="工具" ;;
        FINANCE) hint="金融" ;;
        SHOPPING) hint="购物" ;;
        MUSIC_AND_AUDIO) hint="音乐" ;;
        BOOKS_AND_REFERENCE|COMICS) hint="阅读" ;;
        NEWS_AND_MAGAZINES) hint="常用网站" ;;
        EDUCATION) hint="教育" ;;
        LIFESTYLE|FOOD_AND_DRINK|HOUSE_AND_HOME|BEAUTY|MEDICAL|WEATHER|AUTO_AND_VEHICLES|TRAVEL_AND_LOCAL|MAPS_AND_NAVIGATION|SPORTS|HEALTH_AND_FITNESS) hint="生活" ;;
        PHOTOGRAPHY|PERSONALIZATION|ART_AND_DESIGN) hint="工具" ;;
      esac
      add_cat "$c" "$isg" "$hint"
    done
    # 关键词按领域给出分类提示，避免全部落到「工具」
    add_kw_group() { g_hint="$1"; isg_h="$2"; shift 2; for w in "$@"; do add_kw "$w" "$isg_h" "$g_hint"; done; }
    add_kw_group "AI" 0 ai chatgpt claude deepseek gemini aigc 人工智能 AI绘画 AI写作 AI助手
    add_kw_group "工具" 0 vpn proxy dns camera photo editor launcher keyboard pdf office notes todo calendar calculator weather translator widget wallpaper 壁纸 输入法 修图 清理 浏览器 加速器 扫描 ocr recorder
    add_kw_group "视频" 0 video player streaming live shorts 短剧 视频剪辑 播放器 直播 影视 追剧
    add_kw_group "音乐" 0 music podcast mp3 ringtone audio radio 音乐 电台 播客 铃声
    add_kw_group "阅读" 0 novel reader book comic manga anime ebook 小说 漫画 听书 阅读 书城 知乎 豆瓣
    add_kw_group "金融" 0 finance bank stock crypto wallet budget 记账 股票 基金 理财 银行 支付
    add_kw_group "购物" 0 shopping mall coupon 淘宝 京东 拼多多 购物 外卖 优惠券
    add_kw_group "教育" 0 english study learn exam coding dictionary 英语 题库 学习 考研 背单词 编程
    add_kw_group "生活" 0 fitness workout health travel hotel flight car parking food recipe delivery home tv cast jobs resume 健身 旅游 酒店 机票 租房 招聘 菜谱 美食 导航 地图 停车 智能家居 遥控器
    add_kw_group "下载" 0 download cloud drive backup file manager 下载 网盘 云盘 备份 文件管理
    add_kw_group "聊天" 0 sms call email social dating 微信 qq 聊天 社交 交友
    add_kw_group "常用网站" 0 news weibo 新闻 微博 头条
    add_kw_group "游戏" 1 chess puzzle sudoku racing simulator shooting strategy sports football basketball offline arcade casual idle merge 游戏 传奇 王者 吃鸡 射击 跑酷 消除
    ;;
esac

# 下载单页到 U 盘（curl 内存占用仅几 MB，失败或文件太小重试 2 次）
dl_one() {
  typ="$1"; val="$2"; out="$3"
  # 单次 -m 8，最多 2 次；HTML > 100KB 即认为有效（包含几十张卡片），避免个别慢请求拖垮整批超时
  t=1
  while [ "$t" -le 2 ]; do
    rm -f "$out"
    if [ "$typ" = "CAT" ]; then
      curl -x "$PX" -sL -m 8 --http1.1 -A "$UA" -o "$out" "https://play.google.com/store/apps/category/${val}?hl=en_US&gl=US" 2>/dev/null || true
    else
      curl -x "$PX" -sL -m 8 --http1.1 -A "$UA" -G --data-urlencode "q=$val" -o "$out" "https://play.google.com/store/search?c=apps&hl=zh_CN&gl=US" 2>/dev/null || true
    fi
    sz=0
    [ -f "$out" ] && sz=$(wc -c < "$out" 2>/dev/null)
    # 有时代理节点返回 100KB+ 的页面壳但没有应用数据（packageid / details?id= 都为 0），
    # 只按大小判断会把空壳当成功解析出 0 条；必须同时有应用数据标记才认为有效。
    if [ "${sz:-0}" -gt 100000 ] && grep -q -e 'packageid' -e '/store/apps/details' "$out" 2>/dev/null; then break; fi
    t=$((t + 1))
  done
}

# 预按每 8 个 URL 切分成批次文件（逐行 >> 立即开关文件，避免 BusyBox awk 多文件 fd 耗尽）
: > "$W/cur_batch"
n_in=0
while IFS="$(printf '\t')" read -r typ val isg hint; do
  [ -z "$typ" ] && continue
  n_in=$((n_in + 1))
  bn=$(printf '%04d' $(( (n_in - 1) / 8 )))
  printf '%s\t%s\t%s\t%s\n' "$typ" "$val" "$isg" "$hint" >> "$W/b_${bn}.tsv"
done < "$LIST"

RAW="$W/raw.tsv"
: > "$RAW"
for bf in "$W"/b_*.tsv; do
  [ -f "$bf" ] || continue
  j=0
  while IFS="$(printf '\t')" read -r typ val isg hint; do
    [ -z "$typ" ] && continue
    j=$((j + 1))
    hf="$W/h_$(printf '%02d' "$j").html"
    dl_one "$typ" "$val" "$hf" &
  done < "$bf"
  wait

  j=0
  while IFS="$(printf '\t')" read -r typ val isg hint; do
    [ -z "$typ" ] && continue
    j=$((j + 1))
    hf="$W/h_$(printf '%02d' "$j").html"
    [ -f "$hf" ] || : > "$hf"
    lua "$MON/play_parse.lua" "$isg" "$hint" "$hf" >> "$RAW" 2>/dev/null || true
    rm -f "$hf"
  done < "$bf"
done

# 包名去重（保留有图标的），交 libmeta.mapcat-batch 统一分类
awk -F'\t' -v inf="$W/mc_in.tsv" -v meta="$W/mc_meta.tsv" '
  $1 ~ /^[A-Za-z][A-Za-z0-9_]*\.[A-Za-z0-9_.]+$/ {
    p=$1; lp=tolower(p)
    if (lp == "com.tencent.android.qqdownloader") next
    if (!(lp in nm)) {
      ord[++n]=lp; orig[lp]=p; nm[lp]=$2; ic[lp]=$3; isg[lp]=$4; ch[lp]=$5
    } else if ($3 != "" && ic[lp] == "") {
      nm[lp]=$2; ic[lp]=$3
    }
  }
  END {
    for (i=1;i<=n;i++) {
      k=ord[i]
      printf "%s\t%s\t%s\t%s\t%s\n", isg[k], ch[k], ch[k] " " nm[k], nm[k], orig[k] >> inf
      printf "%s\t%s\t%s\n", orig[k], nm[k], ic[k] >> meta
    }
  }' "$RAW"

if [ -s "$W/mc_in.tsv" ]; then
  lua "$MON/libmeta.lua" mapcat-batch < "$W/mc_in.tsv" > "$W/cats.txt" 2>/dev/null
  IN_F="$W/mc_in.tsv" META_F="$W/mc_meta.tsv" CAT_F="$W/cats.txt" OUT_F="$CACHE.new" lua - <<'LUA'
local function lines(p)
  local t = {}
  local f = io.open(p, 'r')
  if f then for l in f:lines() do t[#t + 1] = l end; f:close() end
  return t
end
local mc = lines(os.getenv('IN_F'))
local mf = lines(os.getenv('META_F'))
local ct = lines(os.getenv('CAT_F'))
local valid = {}
for _, c in ipairs({'游戏','视频','音乐','聊天','金融','购物','下载','招聘','生活','教育','阅读','工具','常用网站','AI','网络服务','智能家居','办公协作'}) do
  valid[c] = true
end
local o = io.open(os.getenv('OUT_F'), 'w')
if o then
  for i = 1, #mc do
    local f = {}
    for x in (mc[i] .. '\t'):gmatch('([^\t]*)\t') do f[#f + 1] = x end
    local pkg = f[5] or ''
    local name = (mf[i] or ''):match('^[^\t]*\t([^\t]*)\t') or f[4] or pkg
    local icon = (mf[i] or ''):match('^[^\t]*\t[^\t]*\t(.*)$') or ''
    local c = ct[i] or '工具'
    if not valid[c] then c = '工具' end
    if pkg ~= '' and name ~= '' then
      o:write(pkg, '\t', name, '\t', c, '\t', icon, '\n')
    end
  end
  o:close()
end
LUA
  [ -s "$CACHE.new" ] && mv -f "$CACHE.new" "$CACHE" || rm -f "$CACHE.new"
fi

if [ -s "$CACHE" ]; then
  head -n "$LIMIT" "$CACHE"
fi
rm -rf "$W"
rm -rf "$BUSYLOCK"
exit 0
