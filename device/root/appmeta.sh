#!/bin/sh
# appmeta.sh — 按包名精确拉取商店官方元数据（名称/图标/分类），绝不返回别的 App 的数据
# 用法: appmeta.sh <pkg> [--refresh] [--json]
# 成功输出一行（制表符分隔）：pkg \t name \t icon \t cat \t src \t is_game
#   src 取值: yyb | play | cache-yyb | cache-play
# 失败退出码非 0，不输出任何行（调用方绝不可用此结果覆盖已有数据）。

MON=/data/monitor
LUA="$MON/libmeta.lua"
CACHE="$MON/appmeta_cache.tsv"
PKG="$1"
REFRESH=0
[ "$2" = "--refresh" ] && REFRESH=1
case "$PKG" in
  ""|*[!A-Za-z0-9._]*) exit 2 ;;
esac

# 从 ShellCrash 配置读 mixed-port（BusyBox netstat 对 IPv6 监听端口输出不稳定，且 7892 是 redir 口不能当 HTTP 代理）
PROXY_PORT=$(awk -F'[:[:space:]]+' '/^[[:space:]]*mixed-port:/ {print $2; exit}' /data/ShellCrash/config.yaml 2>/dev/null)
case "$PROXY_PORT" in ''|*[!0-9]*) PROXY_PORT=7890 ;; esac
proxy_args() {
  printf -- '-x http://127.0.0.1:%s' "$PROXY_PORT"
}

# 读缓存（30 天有效，仅缓存商店原始字段，不缓存分类结果——分类永远按当前 libmeta.lua 实时计算，
# 否则规则修复后仍被 30 天旧分类卡住）。
# 新格式: pkg \t name \t icon \t raw_cate \t srcraw(yybraw|playraw) \t is_game \t ts \t raw_tags
# 旧格式: pkg \t name \t icon \t cat \t src(yyb|play) \t is_game \t ts —— 视为未命中自动重拉一次。
if [ "$REFRESH" = "0" ] && [ -f "$CACHE" ]; then
  NOW=$(date +%s)
  LINE=$(awk -F'\t' -v p="$PKG" '$1==p{print; exit}' "$CACHE" 2>/dev/null)
  if [ -n "$LINE" ]; then
    TS=$(printf '%s' "$LINE" | cut -f7)
    case "$TS" in ''|*[!0-9]*) TS=0 ;; esac
    if [ $((NOW - TS)) -lt 2592000 ]; then
      C=$(printf '%s' "$LINE" | cut -f5)
      case "$C" in
        miss)
          # 负缓存 24 小时（86400 秒）内直接失败返回，避免每天重扫时对不存在的包反复卡 30 秒
          [ $((NOW - TS)) -lt 86400 ] && exit 1
          ;;
        yybraw)
          NAME=$(printf '%s' "$LINE" | cut -f2)
          ICON=$(printf '%s' "$LINE" | cut -f3)
          CATE=$(printf '%s' "$LINE" | cut -f4)
          ISG=$(printf '%s' "$LINE" | cut -f6)
          TAGS=$(printf '%s' "$LINE" | cut -f8)
          CAT=$(lua "$LUA" mapcat "$ISG" "$CATE" "$TAGS" "$NAME" "$PKG" 2>/dev/null)
          [ -z "$CAT" ] && CAT="工具"
          printf '%s\t%s\t%s\t%s\tcache-yyb\t%s\n' "$PKG" "$NAME" "$ICON" "$CAT" "$ISG"
          exit 0
          ;;
        playraw)
          NAME=$(printf '%s' "$LINE" | cut -f2)
          ICON=$(printf '%s' "$LINE" | cut -f3)
          PCODE=$(printf '%s' "$LINE" | cut -f4)
          ISG=$(printf '%s' "$LINE" | cut -f6)
          PLBL=$(printf '%s' "$LINE" | cut -f8)
          CAT=$(lua "$LUA" mapplay "$PCODE" "$PLBL" "$PKG" 2>/dev/null)
          [ -z "$CAT" ] && CAT="工具"
          case "$ICON" in *=*) ;; *) [ -n "$ICON" ] && ICON="$ICON=s128" ;; esac
          printf '%s\t%s\t%s\t%s\tcache-play\t0\n' "$PKG" "$NAME" "$ICON" "$CAT"
          exit 0
          ;;
      esac
    fi
  fi
fi

OUT=""   # pkg \t name \t icon \t cat \t src \t is_game
SRCRAW="" RAW_ICON=""
TMP="/tmp/ameta.$$"
trap 'rm -f "$TMP.yyb" "$TMP.play" "$TMP.icon" 2>/dev/null; rmdir /tmp/.appmeta.lock 2>/dev/null' EXIT INT TERM

fetch_yyb() {
  curl -s -m 10 -A "Mozilla/5.0" "https://sj.qq.com/appdetail/$PKG" -o "$TMP.yyb" </dev/null 2>/dev/null || return 1
  R=$(lua "$LUA" parse-yyb "$TMP.yyb" "$PKG" 2>/dev/null) || return 1
  NAME=$(printf '%s' "$R" | cut -f1)
  ICON=$(printf '%s' "$R" | cut -f2)
  ISG=$(printf '%s' "$R" | cut -f3)
  CATE=$(printf '%s' "$R" | cut -f4)
  TAGS=$(printf '%s' "$R" | cut -f5)
  [ -z "$NAME" ] && return 1
  CAT=$(lua "$LUA" mapcat "$ISG" "$CATE" "$TAGS" "$NAME" "$PKG" 2>/dev/null)
  [ -z "$CAT" ] && CAT="工具"
  ICON=$(printf '%s' "$ICON" | sed 's#^http:#https:#')
  SRCRAW=yybraw; RAW_ICON="$ICON"
  OUT="$PKG	$NAME	$ICON	$CAT	yyb	$ISG"
  return 0
}

fetch_play() {
  PX=$(proxy_args)
  # play.google.com 在大陆直连 DNS 被污染（常返回 185.45.5.35/2001::1），优先走 HTTP 代理（mixed-port）
  code=$(curl $PX -sL -m 12 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0 Safari/537.36" -o "$TMP.play" -w '%{http_code}' "https://play.google.com/store/apps/details?id=$PKG&hl=zh_CN&gl=CN" </dev/null 2>/dev/null)
  if [ "$code" != "200" ]; then
    code=$(curl -sL -m 4 -A "Mozilla/5.0" -o "$TMP.play" -w '%{http_code}' "https://play.google.com/store/apps/details?id=$PKG&hl=zh_CN&gl=CN" </dev/null 2>/dev/null)
  fi
  [ "$code" = "200" ] || return 1
  R=$(lua "$LUA" parse-play "$TMP.play" "$PKG" 2>/dev/null) || return 1
  NAME=$(printf '%s' "$R" | cut -f1)
  ICON=$(printf '%s' "$R" | cut -f2)
  PCODE=$(printf '%s' "$R" | cut -f3)
  PLBL=$(printf '%s' "$R" | cut -f4)
  [ -z "$NAME" ] && return 1
  CAT=$(lua "$LUA" mapplay "$PCODE" "$PLBL" "$PKG" 2>/dev/null)
  [ -z "$CAT" ] && CAT="工具"
  # Play 图床在大陆可能被墙时图标由 icon_dl 带代理下载；这里保留原始 https 地址
  case "$ICON" in *=*) ;; *) [ -n "$ICON" ] && ICON="$ICON=s128" ;; esac
  SRCRAW=playraw; RAW_ICON="$ICON"
  OUT="$PKG	$NAME	$ICON	$CAT	play	0"
  return 0
}

# 国外知名包优先 Play（避免国内商店里同包名山寨应用或推荐位干扰）；其余先应用宝（直连快、带细标签）
case "$PKG" in
  org.telegram.*|com.twitter.*|com.x.android|com.instagram.*|com.facebook.*|com.whatsapp*|com.google.android.youtube|com.spotify.*|com.netflix.*|com.discord*|com.snapchat.*|com.reddit.*|tv.twitch.*|com.openai.*|ai.perplexity*|com.anthropic.*|com.paypal.*|com.uber.*|com.airbnb.*|com.amazon.*|com.ebay.*|com.linkedin.*)
    fetch_play || fetch_yyb || MISS=1
    ;;
  *)
    fetch_yyb || fetch_play || MISS=1
    ;;
esac
if [ "$MISS" = "1" ]; then
  CTMP="$CACHE.miss.$$"
  awk -F'\t' -v p="$PKG" '$1 != p' "$CACHE" 2>/dev/null > "$CTMP"
  printf '%s\t\t\t\tmiss\t0\t%s\t\n' "$PKG" "$(date +%s)" >> "$CTMP"
  cat "$CTMP" > "$CACHE" 2>/dev/null
  rm -f "$CTMP"
  exit 1
fi

# 名称精简：OUT 第 2 列才是 name（第 1 列是 pkg），去掉营销副标题（如「元宝-腾讯旗下AI助手」→「元宝」）
N0=$(printf '%s' "$OUT" | cut -f2)
SHORT=$(N0="$N0" lua -e '
  local orig = os.getenv("N0") or ""
  local s = orig
  local a = string.match(orig, "^(.-)%s*—%s*[^—]+$")
  local b = string.match(orig, "^(.-)%s*－%s*[^－]+$")
  local c = string.match(orig, "^(.-)%s*%-%s*[^%-]+$")
  local cand = a or b or c
  if cand then
    local nonspace = string.gsub(cand, "%s", "")
    if string.len(nonspace) >= 4 and string.len(nonspace) <= 30 and string.len(cand) <= 40 then s = cand end
  end
  io.write(s)
' 2>/dev/null)
[ -z "$SHORT" ] && SHORT="$N0"
TAIL=$(printf '%s' "$OUT" | cut -f3-)
OUT=$(printf '%s\t%s\t%s' "$PKG" "$SHORT" "$TAIL")

# 写原始元数据缓存（mkdir 锁 + 原子替换，兼容 BusyBox 无 flock 环境）
LOCK=/tmp/.appmeta.lock
i=0
while ! mkdir "$LOCK" 2>/dev/null; do
  i=$((i + 1)); [ "$i" -gt 8 ] && break
  sleep 1
done
CTMP="$CACHE.tmp.$$"
awk -F'\t' '$1 != p && ($5 == "yybraw" || $5 == "playraw")' p="$PKG" "$CACHE" 2>/dev/null > "$CTMP"
case "$SRCRAW" in
  yybraw)
    printf '%s\t%s\t%s\t%s\tyybraw\t%s\t%s\t%s\n' "$PKG" "$SHORT" "$RAW_ICON" "$CATE" "$ISG" "$(date +%s)" "$TAGS" >> "$CTMP"
    ;;
  playraw)
    printf '%s\t%s\t%s\t%s\tplayraw\t0\t%s\t%s\n' "$PKG" "$SHORT" "$RAW_ICON" "$PCODE" "$(date +%s)" "$PLBL" >> "$CTMP"
    ;;
esac
cat "$CTMP" > "$CACHE" 2>/dev/null
rm -f "$CTMP"
rmdir "$LOCK" 2>/dev/null

printf '%s\n' "$OUT"
exit 0
