#!/bin/sh
# ifetch.sh — 按包名/精确名称/站点自身图标下载「本应用自己的」图标
# 绝不拿商店推广位、子串首条、商店/搜索默认占位图冒充；失败保留原图标。
# 用法: ifetch.sh <id> [force]
#   icons_src.tsv 格式为  id|来源  （来源：yyb / play / itunes / fav / manual）
#   manual 来源图标永不自动覆盖（手动点「重拉图」也不覆盖 manual，除非先解除锁定）

MON=/data/monitor
LUA="$MON/libmeta.lua"
APPS=$MON/apps.tsv
CUSTOM=$MON/custom-apps.tsv
ICONS=$MON/www/icons
SRC=$MON/icons_src.tsv
TMP="/tmp/ifetch.$$"
trap 'rm -f "$TMP.icon" "$TMP.icon2" "$TMP.json" "$TMP.html" 2>/dev/null' EXIT INT TERM
touch "$CUSTOM" "$SRC" 2>/dev/null

ID="$1"
FORCE="$2"
case "$ID" in
  ""|*[!A-Za-z0-9_.-]*) exit 2 ;;
esac
mkdir -p "$ICONS" 2>/dev/null

PH_MD5=" b8a0bf372c762e966cc99ede8682bc71 95ac6da14da2b32a759491d0197c8181 1b265873a6a11a032d79de1ae1ff08ff 2e20b3ff01cb18afc204b0d684b3d424 a981eac16aa5313d252c39c641526845 "
is_ph() {
  [ -f "$1" ] || return 1
  m=$(md5sum "$1" 2>/dev/null | cut -d' ' -f1)
  case "$PH_MD5" in *" $m "*) return 0 ;; esac
  return 1
}

save_ok() {
  mv -f "$TMP.icon" "$ICONS/$ID.png" 2>/dev/null || { rm -f "$TMP.icon"; return 1; }
  chmod 644 "$ICONS/$ID.png" 2>/dev/null
  sk_name="$1"
  STMP="$MON/.isrc.$$"
  awk -F'|' -v id="$ID" 'NF>=2 && $1!="" && $2!="" && $1 != id { if (!seen[$1]++) print $1"|"$2 }' "$SRC" > "$STMP" 2>/dev/null
  printf '%s|%s\n' "$ID" "$sk_name" >> "$STMP"
  cat "$STMP" > "$SRC" 2>/dev/null
  rm -f "$STMP"
  echo "$sk_name"
  return 0
}

dl_icon() {
  dk_url="$1"
  dk_out="$2"
  dk_minb="$3"
  case "$dk_url" in
    http://*|https://*) ;;
    *) return 1 ;;
  esac
  dk_url=$(printf '%s' "$dk_url" | tr -d ' "')
  dk_px=""
  case "$dk_url" in
    *myapp.com*) dk_px="" ;;
    *) dk_px="$PX" ;;
  esac
  curl $dk_px -sL -m 12 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/120.0" -o "$dk_out" "$dk_url" </dev/null 2>/dev/null || true
  if [ -s "$dk_out" ] && ! is_ph "$dk_out" && lua "$LUA" imgcheck "$dk_out" "$dk_minb" >/dev/null 2>&1; then
    return 0
  fi
  rm -f "$dk_out"
  if [ -n "$dk_px" ]; then dk_px2=""; else dk_px2="$PX"; fi
  curl $dk_px2 -sL -m 10 -A "Mozilla/5.0" -o "$dk_out" "$dk_url" </dev/null 2>/dev/null || true
  [ -s "$dk_out" ] || { rm -f "$dk_out"; return 1; }
  if is_ph "$dk_out"; then rm -f "$dk_out"; return 1; fi
  lua "$LUA" imgcheck "$dk_out" "$dk_minb" >/dev/null 2>&1 || { rm -f "$dk_out"; return 1; }
  return 0
}

PX="-x http://127.0.0.1:7890"
MPORT=$(awk -F'[:[:space:]]+' '/^[[:space:]]*mixed-port:/ {print $2; exit}' /data/ShellCrash/config.yaml 2>/dev/null)
case "$MPORT" in ''|*[!0-9]*) MPORT=7890 ;; esac
PX="-x http://127.0.0.1:$MPORT"

if [ "$FORCE" != "force" ] && [ -s "$ICONS/$ID.png" ]; then
  if ! is_ph "$ICONS/$ID.png" && lua "$LUA" imgcheck "$ICONS/$ID.png" 250 >/dev/null 2>&1; then exit 0; fi
fi

MSRC0=$(awk -F'|' -v id="$ID" '$1==id{print $2; exit}' "$SRC" 2>/dev/null)
if [ "$MSRC0" = "manual" ]; then
  echo "manual-locked"
  exit 0
fi

NAME=$(awk -F'|' -v id="$ID" '$1==id && $2!=""{print $2; exit}' "$APPS" "$CUSTOM" 2>/dev/null)
PKG=$(awk -F'|' -v id="$ID" '$1==id && $3!=""{print $3; exit}' "$APPS" "$CUSTOM" 2>/dev/null)
DOM=$(awk -F'|' -v id="$ID" '$1==id && $5!=""{print $5; exit}' "$APPS" "$CUSTOM" 2>/dev/null | cut -d',' -f1)
case "$ID" in
  svc_*)
    [ -z "$NAME" ] && NAME=$(awk -F'|' -v id="$ID" '$1=="@app" && $2==id{print $3; exit}' "$MON/app_domains.tsv" 2>/dev/null)
    ;;
esac
[ -z "$NAME" ] && exit 3

MPORT=$(awk -F'[:[:space:]]+' '/^[[:space:]]*mixed-port:/ {print $2; exit}' /data/ShellCrash/config.yaml 2>/dev/null)
case "$MPORT" in ''|*[!0-9]*) MPORT=7890 ;; esac
PX="-x http://127.0.0.1:$MPORT"

# 0) 人工精确锁定表 icon_pins.tsv（id \t trackid|pkg \t 值）：经人工核对官方卖家后写死，100% 确定图标来源
PINS=$MON/icon_pins.tsv
if [ -f "$PINS" ]; then
  pline=$(awk -F'\t' -v id="$ID" '$1==id{print; exit}' "$PINS" 2>/dev/null)
  pmode=$(printf '%s' "$pline" | cut -f2)
  pval=$(printf '%s' "$pline" | cut -f3)
  if [ "$pmode" = "trackid" ] && [ -n "$pval" ]; then
    case "$pval" in *[!0-9]*) pval="" ;; esac
    if [ -n "$pval" ]; then
      for cpx in "$PX" ""; do
        curl $cpx -s -m 12 -A "Mozilla/5.0" "https://itunes.apple.com/lookup?id=$pval&country=cn" -o "$TMP.json" </dev/null 2>/dev/null
        [ -s "$TMP.json" ] || continue
        iu=$(lua "$LUA" itunes-lookup-url "$TMP.json" 2>/dev/null | sed 's/512x512bb/256x256bb/')
        if [ -n "$iu" ] && dl_icon "$iu" "$TMP.icon" 600; then
          save_ok itunes && exit 0
        fi
      done
    fi
  elif [ "$pmode" = "pkg" ] && [ -n "$pval" ]; then
    PKG="$pval"
  elif [ "$pmode" = "site" ] && [ -n "$pval" ]; then
    # 产品专属官网图标（仅当该产品在商店无官方条目时用，如 app.mi.com 小米应用商店官网）：
    # 从该产品站 HTML <link rel=icon/apple-touch-icon> 提取并校验尺寸，拒绝通用默认地球
    pdom=$(printf '%s' "$pval" | tr -cd 'A-Za-z0-9.-')
    if [ -n "$pdom" ]; then
      for cpx in "" "$PX"; do
        page_out=$(curl $cpx -sL -m 10 -A "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15" -w '\n%{url_effective}' "https://$pdom/" </dev/null 2>/dev/null)
        [ -z "$page_out" ] && continue
        base_url=$(printf '%s' "$page_out" | tail -1)
        case "$base_url" in http://*|https://*) ;; *) base_url="https://$pdom/" ;; esac
        printf '%s' "$page_out" > "$TMP.html"
        links=$(lua "$MON/siteicon.lua" "$TMP.html" "$base_url" 2>/dev/null)
        rm -f "$TMP.html"
        for u in $links; do
          u=$(printf '%s' "$u" | tr -cd 'A-Za-z0-9:/?&=._~%+-')
          case "$u" in http://*|https://*) ;; *) continue ;; esac
          if dl_icon "$u" "$TMP.icon" 800; then save_ok site && exit 0; fi
        done
      done
    fi
  fi
fi

# 1) 有包名 → 按包名从应用宝/Play 详情页拿该包自己的图标（包名比较忽略大小写：如 com.miHoYo.Yuanshen）
if [ -n "$PKG" ]; then
  M=$("$MON/appmeta.sh" "$PKG" 2>/dev/null)
  if [ -n "$M" ]; then
    MPKG=$(printf '%s' "$M" | cut -f1)
    MICON=$(printf '%s' "$M" | cut -f3)
    MSRC=$(printf '%s' "$M" | cut -f5)
    p_low=$(printf '%s' "$MPKG" | tr 'A-Z' 'a-z')
    q_low=$(printf '%s' "$PKG" | tr 'A-Z' 'a-z')
    if [ -n "$p_low" ] && [ "$p_low" = "$q_low" ]; then
      case "$MICON" in
        http://*|https://*)
          URL=$(printf '%s' "$MICON" | sed 's#^http:#https:#')
          case "$URL" in http://pp.myapp.com/*|https://pp.myapp.com/*) URL=$(printf '%s' "$URL" | sed 's#/[0-9]\{1,4\}$#/128#') ;; esac
          case "$MSRC" in cache-*) MSRC=${MSRC#cache-} ;; esac
          case "$MSRC" in yyb|play) ;; *) MSRC=yyb ;; esac
          if dl_icon "$URL" "$TMP.icon" 600; then
            save_ok "$MSRC" && exit 0
          fi
          if [ -n "$MICON" ] && dl_icon "$MICON" "$TMP.icon" 600; then
            save_ok "$MSRC" && exit 0
          fi
          ;;
      esac
    fi
  fi
fi

# 2) 包名查不到商店（或下架，如 cnBeta、拉勾）→ iTunes 严格同名匹配（代理优先直连兜底，CN 无结果再查 US）
it_search() {
  case "$ID" in svc_*) return 1 ;; esac
  it_country="$1"
  it_px="$2"
  it_bundle="$3"
  curl $it_px -s -m 12 -A "Mozilla/5.0" -G --data-urlencode "term=$NAME" --data "country=$it_country&entity=software&limit=15" "https://itunes.apple.com/search" -o "$TMP.json" </dev/null 2>/dev/null
  [ -s "$TMP.json" ] || return 1
  if [ -n "$it_bundle" ]; then
    R=$(lua "$LUA" parse-itunes "$TMP.json" "$NAME" "$it_bundle" 2>/dev/null)
  else
    R=$(lua "$LUA" parse-itunes "$TMP.json" "$NAME" 2>/dev/null)
  fi
  [ -n "$R" ] || return 1
  URL=$(printf '%s' "$R" | cut -f2 | sed 's/512x512bb/256x256bb/; s/100x100bb/256x256bb/')
  dl_icon "$URL" "$TMP.icon" 600
}

# 2a) 包名非空时，先按 iTunes bundleId 精确相等匹配（不受 iOS/Android 命名差异干扰的包直接命中，如原神 com.miHoYo.Yuanshen）
if [ -n "$PKG" ] && printf '%s' "$PKG" | grep -q '\.'; then
  for spec in "cn|$PX" "us|$PX"; do
    ctry=${spec%%|*}; cpx=${spec#*|}
    if it_search "$ctry" "$cpx" "$PKG"; then
      save_ok itunes && exit 0
    fi
  done
fi

for spec in "cn|$PX" "cn|" "us|$PX" "us|"; do
  ctry=${spec%%|*}; cpx=${spec#*|}
  if it_search "$ctry" "$cpx"; then
    save_ok itunes && exit 0
  fi
done

# 3) 站点自身 favicon —— 仅限「网站型条目」（id 以 site_ 开头，或 pkg 就是域名本身且无应用包名）；
# App 条目绝不能用公司官网 favicon 冒充（米哈游官网 favicon 既不是原神也不是崩坏3）
IS_SITE=0
case "$ID" in site_*) IS_SITE=1 ;; esac
# svc_* 服务卡先跳过包名/iTunes 搜索，直接用专属官网 favicon（在下方第 3 段处理）
case "$ID" in svc_*)
  IS_SITE=1
  if [ -z "$DOM" ] && [ -f "$MON/app_domains.tsv" ]; then
    DOM=$(awk -F'|' -v id="$ID" '$1==id && ($2=="suffix" || $2=="exact") { d=tolower($3); sub(/^\*\./, "", d); print d; exit }' "$MON/app_domains.tsv" 2>/dev/null)
  fi
  ;;
esac
case "$PKG" in *.*/*) ;; *.com|*.cn|*.net|*.org) IS_SITE=1 ;; esac
if [ "$IS_SITE" = "0" ]; then exit 1; fi
if [ -z "$DOM" ] && [ -f "$MON/app_domains.tsv" ]; then
  # svc_* 网络服务卡片：按优先级取该服务自己的主域名作 favicon 来源（绝不借其它 App 图标）
  DOM=$(awk -F'|' -v id="$ID" '$1==id && ($2=="suffix" || $2=="exact") && $4+0 > b { b=$4+0; d=tolower($3) } END { sub(/^\*\./, "", d); print d }' "$MON/app_domains.tsv" 2>/dev/null)
fi
if [ -n "$DOM" ]; then
  case "$DOM" in *[!A-Za-z0-9.-]*) DOM="" ;; esac
fi
if [ -n "$DOM" ]; then
  # 3a 抓首页 HTML（带跳转后的最终 URL 作相对路径基准）
  page_out=$(curl $PX -sL -m 10 -A "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15" -w '\n%{url_effective}' "https://$DOM/" </dev/null 2>/dev/null)
  [ -z "$page_out" ] && page_out=$(curl -sL -m 8 -A "Mozilla/5.0" -w '\n%{url_effective}' "https://$DOM/" </dev/null 2>/dev/null)
  if [ -n "$page_out" ]; then
    base_url=$(printf '%s' "$page_out" | tail -1)
    case "$base_url" in http://*|https://*) ;; *) base_url="https://$DOM/" ;; esac
    printf '%s' "$page_out" > "$TMP.html"
    links=$(lua "$MON/siteicon.lua" "$TMP.html" "$base_url" 2>/dev/null)
    rm -f "$TMP.html"
    n=0
    for u in $links; do
      u=$(printf '%s' "$u" | tr -d " \r\n\t\"'<>")
      [ -z "$u" ] && continue
      u=$(printf '%s' "$u" | tr -cd 'A-Za-z0-9:/?&=._~%+-')
      case "$u" in http://*|https://*) ;; *) continue ;; esac
      if dl_icon "$u" "$TMP.icon" 400; then
        save_ok fav && exit 0
      fi
      n=$((n+1)); [ "$n" -ge 4 ] && break
    done
  fi
  # 3b 常规 apple-touch-icon.png
  if dl_icon "https://$DOM/apple-touch-icon.png" "$TMP.icon" 800; then
    save_ok fav && exit 0
  fi
  # 3b2 官网图标优先直连再抓一次（国内站点走代理常被重定向到验证码页）
  if dl_icon "https://$DOM/favicon.ico" "$TMP.icon" 400; then
    save_ok fav && exit 0
  fi
  # 3c Google s2（只在非默认地球占位图时接受）
  if dl_icon "https://www.google.com/s2/favicons?domain=$DOM&sz=128" "$TMP.icon" 200; then
    save_ok fav && exit 0
  fi
fi

exit 1
