#!/bin/sh
# ifetch.sh — 按包名/精确名称/站点自身图标下载「本应用自己的」图标
# 绝不拿商店推广位、子串首条、商店/搜索默认占位图冒充；失败保留原图标。
# 用法: ifetch.sh <id> [force]
#   icons_src.tsv 格式为 id|来源（yyb / play / itunes / site / fav / manual）
#   manual 来源图标永不自动覆盖

MON=/data/monitor
LUA="$MON/libmeta.lua"
APPS=$MON/apps.tsv
CUSTOM=$MON/custom-apps.tsv
ICONS=$MON/www/icons
SRC=$MON/icons_src.tsv
PINS=$MON/icon_pins.tsv
TMP="/tmp/ifetch.$$"
LOCKD=/tmp/.ifetch_src.lock

trap 'rm -f "$TMP.icon" "$TMP.icon2" "$TMP.json" "$TMP.html" "$TMP.src" "$TMP.dup" 2>/dev/null; rmdir "$LOCKD" 2>/dev/null || true' EXIT INT TERM
touch "$CUSTOM" "$SRC" 2>/dev/null
. /data/monitor/appfix.sh 2>/dev/null || true

ID="$1"
FORCE="$2"
case "$ID" in
  ""|*[!A-Za-z0-9_.-]*) exit 2 ;;
esac
mkdir -p "$ICONS" 2>/dev/null

# 已知通用占位图 md5（Google 726B 地球、DDG 4286B 地球、应用宝 29835B 默认图等）
PH_MD5=" b8a0bf372c762e966cc99ede8682bc71 95ac6da14da2b32a759491d0197c8181 5415af037bee87454c6b18b243bfa8fb 1b265873a6a11a032d79de1ae1ff08ff 2e20b3ff01cb18afc204b0d684b3d424 a981eac16aa5313d252c39c641526845 ab1fb25b83d4b333ea661a84bd298b2e "
is_ph() {
  [ -f "$1" ] || return 1
  m=$(md5sum "$1" 2>/dev/null | cut -d' ' -f1)
  case "$PH_MD5" in *" $m "*) return 0 ;; esac
  return 1
}

lock_src() {
  li=0
  while ! mkdir "$LOCKD" 2>/dev/null; do
    # 锁目录超 25 秒视为残留死锁，清理后重试
    lt=$(date -r "$LOCKD" +%s 2>/dev/null || echo 0)
    nw=$(date +%s)
    if [ "$lt" -gt 0 ] && [ $((nw - lt)) -gt 25 ]; then rmdir "$LOCKD" 2>/dev/null || true; fi
    li=$((li + 1))
    [ "$li" -gt 8 ] && return 1
    sleep 1
  done
  return 0
}

save_ok() {
  sk_name="$1"
  if ! lock_src; then rm -f "$TMP.icon"; return 1; fi
  # 跨卡重复保护：App 卡之间严格拒绝相同 MD5（防错套同公司/推广图标）；
  # 但 svc_* / site_* 网站与服务卡属于站点 favicon，同品牌不同服务（如阿里云 OSS 与阿里云 CDN、腾讯云与腾讯云 CDN）合法共享品牌图标，不做 MD5 拦截。
  nsize=$(wc -c < "$TMP.icon" 2>/dev/null | tr -d ' ')
  nmd5=$(md5sum "$TMP.icon" 2>/dev/null | cut -d' ' -f1)
  dup=""
  case "$ID" in
    svc_*|site_*) dup="" ;;
    *)
      if [ -n "$nsize" ] && [ -n "$nmd5" ]; then
        cands=$(ls -ln "$ICONS" 2>/dev/null | awk -v s="$nsize" -v self="$ID.png" '$5 == s && $NF != self && $NF ~ /\.png$/ {print "'"$ICONS"'/"$NF}' | tr '\n' ' ')
        if [ -n "$cands" ]; then
          dup=$(md5sum $cands 2>/dev/null | awk -v m="$nmd5" '{ if ($1 == m) { print $2; exit } }')
        fi
      fi
      ;;
  esac
  if [ -n "$dup" ]; then
    rm -f "$TMP.icon"
    rmdir "$LOCKD" 2>/dev/null || true
    return 1
  fi
  if ! mv -f "$TMP.icon" "$ICONS/$ID.png" 2>/dev/null; then
    rm -f "$TMP.icon"
    rmdir "$LOCKD" 2>/dev/null || true
    return 1
  fi
  chmod 644 "$ICONS/$ID.png" 2>/dev/null
  STMP="$MON/.isrc.$$"
  awk -F'|' -v id="$ID" 'NF>=2 && $1!="" && $2!="" && $1 != id { if (!seen[$1]++) print $1"|"$2 }' "$SRC" > "$STMP" 2>/dev/null
  printf '%s|%s\n' "$ID" "$sk_name" >> "$STMP"
  chmod 644 "$STMP" 2>/dev/null
  cat "$STMP" > "$SRC" 2>/dev/null
  rm -f "$STMP"
  # 单调递增序号：任何图标替换都会改 IV，前端立即刷新缓存，不受 1 秒时间戳粒度限制
  seq=$(cat "$MON/.icons_seq" 2>/dev/null || echo 0)
  case "$seq" in ''|*[!0-9]*) seq=0 ;; esac
  seq=$((seq + 1))
  ( umask 022; printf '%s\n' "$seq" > "$MON/.icons_seq.$$" && mv -f "$MON/.icons_seq.$$" "$MON/.icons_seq" ) 2>/dev/null
  chmod 644 "$MON/.icons_seq" 2>/dev/null
  rmdir "$LOCKD" 2>/dev/null || true
  af_done ok "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true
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
  dk_url=$(printf '%s' "$dk_url" | tr -d ' "' | tr -cd 'A-Za-z0-9:/?&=._~%+-')
  [ -n "$dk_minb" ] || dk_minb=40
  [ "$dk_minb" -lt 40 ] && dk_minb=40

  # 国外图床/Google/iTunes/Play 代理优先直连兜底；国内站/应用宝直连优先代理兜底
  case "$dk_url" in
    *myapp.com*|*xiaomi.com*|*mi.com*|*oppo.com*|*vivo.com*|*tianya*|*10010.com*|*tuya.com*|*tplinkcloud.com*|*aliyun.com*|*tencent.com*|*qq.com*|*sogou.com*|*baidu.com*)
      order="direct proxy" ;;
    *google.com*|*googleusercontent.com*|*apple.com*|*apple.com.cn*|*mzstatic.com*)
      order="proxy direct" ;;
    *)
      order=${4:-"proxy direct"} ;;
  esac
  [ -z "$order" ] && order="direct proxy"

  for mode in $order; do
    rm -f "$dk_out"
    if [ "$mode" = "proxy" ] && [ -n "$PX" ]; then cpx="$PX"; else cpx=""; fi
    # 加 -k：部分站点（如已关停或运维松懈的国内站）HTTPS 证书过期，公共图标下载后仍需过 imgcheck 魔数校验，无安全风险
    curl $cpx -k -fsSL -m 8 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/120.0" -o "$dk_out" "$dk_url" </dev/null 2>/dev/null || true
    if [ -s "$dk_out" ] && ! is_ph "$dk_out" && lua "$LUA" imgcheck "$dk_out" "$dk_minb" >/dev/null 2>&1; then
      return 0
    fi
    rm -f "$dk_out"
  done
  return 1
}

MPORT=$(awk -F'[:[:space:]]+' '/^[[:space:]]*mixed-port:/ {print $2; exit}' /data/ShellCrash/config.yaml 2>/dev/null)
case "$MPORT" in ''|*[!0-9]*) MPORT=7890 ;; esac
PX="-x http://127.0.0.1:$MPORT"

if [ "$FORCE" != "force" ] && [ -f "$ICONS/$ID.png" ]; then
  if [ "$(wc -c < "$ICONS/$ID.png" 2>/dev/null || echo 0)" -gt 40 ] && ! is_ph "$ICONS/$ID.png" && lua "$LUA" imgcheck "$ICONS/$ID.png" 40 >/dev/null 2>&1; then
    exit 0
  fi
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
CAT=$(awk -F'|' -v id="$ID" '$1==id && $4!=""{print $4; exit}' "$APPS" "$CUSTOM" 2>/dev/null)
[ -z "$CAT" ] && case "$ID" in svc_*) CAT="网络服务" ;; site_*) CAT="常用网站" ;; esac
AF_STORE="准备中"
AF_KEY="域名"
if [ -n "$PKG" ]; then AF_KEY="包名"; elif [ -n "$NAME" ]; then AF_KEY="应用名"; fi
af_live "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true

# 0) 人工精确锁定表 icon_pins.tsv（TAB 分隔：id \t trackid|pkg|site|s2|url \t 值）
if [ -f "$PINS" ]; then
  pline=$(awk -F'\t' -v id="$ID" '$1==id{print; exit}' "$PINS" 2>/dev/null)
  pmode=$(printf '%s' "$pline" | cut -f2)
  pval=$(printf '%s' "$pline" | cut -f3 | tr -d ' \r\n')
  case "$pmode" in
    trackid) AF_STORE="App Store"; AF_KEY="trackid"; af_live "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true ;;
    s2|url) AF_STORE="官网"; AF_KEY="图标地址"; af_live "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true ;;
    site) AF_STORE="官网"; AF_KEY="域名"; af_live "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true ;;
  esac
  if [ "$pmode" = "trackid" ] && [ -n "$pval" ]; then
    case "$pval" in *[!0-9]*) pval="" ;; esac
    if [ -n "$pval" ]; then
      for cpx in "$PX" ""; do
        rm -f "$TMP.json"
        curl $cpx -fsSL -m 12 -A "Mozilla/5.0" "https://itunes.apple.com/lookup?id=$pval&country=cn" -o "$TMP.json" </dev/null 2>/dev/null || true
        [ -s "$TMP.json" ] || continue
        iu=$(lua "$LUA" itunes-lookup-url "$TMP.json" 2>/dev/null | sed 's/512x512bb/256x256bb/')
        if [ -n "$iu" ] && dl_icon "$iu" "$TMP.icon" 150; then
          save_ok itunes && exit 0
        fi
      done
    fi
  elif [ "$pmode" = "pkg" ] && [ -n "$pval" ]; then
    PKG="$pval"
  elif [ "$pmode" = "s2" ] && [ -n "$pval" ]; then
    # Google s2 指定域名的真实站点图标（已排除 726B 默认地球占位，仅接受 imgcheck 通过的图）
    pd=$(printf '%s' "$pval" | tr -cd 'A-Za-z0-9.-')
    if [ -n "$pd" ]; then
      for sz in 64 128; do
        if dl_icon "https://www.google.com/s2/favicons?domain=$pd&sz=$sz" "$TMP.icon" 40; then
          save_ok fav && exit 0
        fi
      done
    fi
  elif [ "$pmode" = "url" ] && [ -n "$pval" ]; then
    if dl_icon "$pval" "$TMP.icon" 40; then
      save_ok fav && exit 0
    fi
  elif [ "$pmode" = "site" ] && [ -n "$pval" ]; then
    pdom=$(printf '%s' "$pval" | tr -cd 'A-Za-z0-9.-')
    if [ -n "$pdom" ]; then
      for cpx in "" "$PX"; do
        rm -f "$TMP.html"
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
          if dl_icon "$u" "$TMP.icon" 40; then save_ok site && exit 0; fi
        done
      done
      # 站点 pin 兜底 s2（官网反爬抓不到 HTML 时）
      if dl_icon "https://www.google.com/s2/favicons?domain=$pdom&sz=64" "$TMP.icon" 40; then
        save_ok fav && exit 0
      fi
    fi
  fi
fi

# 1) 有包名 → 按包名从应用宝/Play 详情页拿该包自己的图标（包名比较忽略大小写）
if [ -n "$PKG" ]; then
  AF_STORE="应用宝/Google Play"; AF_KEY="包名"; af_live "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true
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
          case "$MSRC" in play) AF_STORE="Google Play" ;; *) AF_STORE="应用宝" ;; esac
          if dl_icon "$URL" "$TMP.icon" 150; then
            save_ok "$MSRC" && exit 0
          fi
          if [ -n "$MICON" ] && dl_icon "$MICON" "$TMP.icon" 150; then
            save_ok "$MSRC" && exit 0
          fi
          ;;
      esac
    fi
  fi
fi

# 2) 包名查不到商店 → iTunes 严格同名/bundleId 匹配
it_search() {
  case "$ID" in svc_*|site_*) return 1 ;; esac
  it_country="$1"
  it_px="$2"
  it_bundle="$3"
  rm -f "$TMP.json"
  curl $it_px -fsSL -m 12 -A "Mozilla/5.0" -G --data-urlencode "term=$NAME" --data "country=$it_country&entity=software&limit=15" "https://itunes.apple.com/search" -o "$TMP.json" </dev/null 2>/dev/null || true
  [ -s "$TMP.json" ] || return 1
  if [ -n "$it_bundle" ]; then
    R=$(lua "$LUA" parse-itunes "$TMP.json" "$NAME" "$it_bundle" 2>/dev/null)
  else
    R=$(lua "$LUA" parse-itunes "$TMP.json" "$NAME" 2>/dev/null)
  fi
  [ -n "$R" ] || return 1
  URL=$(printf '%s' "$R" | cut -f2 | sed 's/512x512bb/256x256bb/; s/100x100bb/256x256bb/')
  dl_icon "$URL" "$TMP.icon" 150
}

if [ -n "$NAME" ] && [ -n "$PKG" ] && printf '%s' "$PKG" | grep -q '\.'; then
  AF_STORE="App Store"; AF_KEY="包名"; af_live "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true
  for spec in "cn|$PX" "us|$PX"; do
    ctry=${spec%%|*}; cpx=${spec#*|}
    if it_search "$ctry" "$cpx" "$PKG"; then
      save_ok itunes && exit 0
    fi
  done
fi

if [ -n "$NAME" ]; then
  case "$ID" in
    svc_*|site_*) ;;
    *)
      AF_STORE="App Store"; AF_KEY="应用名"; af_live "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true
      for spec in "cn|$PX" "cn|" "us|$PX" "us|"; do
        ctry=${spec%%|*}; cpx=${spec#*|}
        if it_search "$ctry" "$cpx"; then
          save_ok itunes && exit 0
        fi
      done
      ;;
  esac
fi

# 3) 站点自身图标 —— 仅限「网站/服务类条目」（site_*、svc_*、或 pkg 本身是域名）；App 绝不用官网 favicon 冒充
IS_SITE=0
case "$ID" in site_*|svc_*) IS_SITE=1 ;; esac
case "$PKG" in *.com|*.cn|*.net|*.org) IS_SITE=1 ;; esac
if [ "$IS_SITE" = "0" ]; then af_done fail "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true; exit 1; fi

# 收集该条目在 app_domains.tsv 里的全部 suffix/exact 域名（最多 6 个，按优先级排序），逐一尝试而不是只试一个
DOMS=""
if [ -n "$DOM" ]; then DOMS="$DOM"; fi
if [ -f "$MON/app_domains.tsv" ]; then
  EXTRA_DOMS=$(awk -F'|' -v id="$ID" '$1==id && ($2=="suffix" || $2=="exact") { d=tolower($3); sub(/^\*\./, "", d); if (d ~ /^[a-z0-9.-]+\.[a-z]+$/) printf "%04d\t%s\n", 1000-($4+0), d }' "$MON/app_domains.tsv" 2>/dev/null | sort -u -k1,1 -k2,2 | awk -F'\t' '!seen[$2]++{print $2; c++; if(c>=6) exit}' | tr '\n' ' ')
  DOMS="$DOMS $EXTRA_DOMS"
fi
# 对 dpdns.org 这类主域无官网图标的免费动态 DNS 域，补充 www. 前缀也试试
case "$DOMS" in *dpdns.org*) DOMS="$DOMS www.dpdns.org" ;; esac

AF_STORE="官网"; AF_KEY="域名"; af_live "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true
for dd in $DOMS; do
  case "$dd" in *[!A-Za-z0-9.-]*|"") continue ;; esac
  # 3a 官网 favicon.ico 直连（HTTPS -k + HTTP 兜底）
  if dl_icon "https://$dd/favicon.ico" "$TMP.icon" 40; then save_ok fav && exit 0; fi
  if dl_icon "http://$dd/favicon.ico" "$TMP.icon" 40; then save_ok fav && exit 0; fi
  if dl_icon "https://$dd/apple-touch-icon.png" "$TMP.icon" 40; then save_ok fav && exit 0; fi
  # 3b 首页 HTML link[rel=icon] 提取（HTTPS 失败再 HTTP）
  for scheme in https http; do
    for cpx in "" "$PX"; do
      rm -f "$TMP.html"
      page_out=$(curl $cpx -k -sL -m 7 -A "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15" -w '\n%{url_effective}' "$scheme://$dd/" </dev/null 2>/dev/null)
      [ -z "$page_out" ] && continue
      base_url=$(printf '%s' "$page_out" | tail -1)
      case "$base_url" in http://*|https://*) ;; *) base_url="$scheme://$dd/" ;; esac
      printf '%s' "$page_out" > "$TMP.html"
      links=$(lua "$MON/siteicon.lua" "$TMP.html" "$base_url" 2>/dev/null)
      rm -f "$TMP.html"
      n=0
      for u in $links; do
        u=$(printf '%s' "$u" | tr -d " \r\n\t\"'<>")
        u=$(printf '%s' "$u" | tr -cd 'A-Za-z0-9:/?&=._~%+-')
        case "$u" in http://*|https://*) ;; *) continue ;; esac
        if dl_icon "$u" "$TMP.icon" 40; then save_ok fav && exit 0; fi
        n=$((n + 1)); [ "$n" -ge 3 ] && break
      done
    done
  done
  # 3c Google s2
  if dl_icon "https://www.google.com/s2/favicons?domain=$dd&sz=64" "$TMP.icon" 40; then save_ok fav && exit 0; fi
done

af_done fail "$ID" "$NAME" "$CAT" "$AF_STORE" "$AF_KEY" 2>/dev/null || true
exit 1
