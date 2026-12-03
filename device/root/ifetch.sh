#!/bin/sh
ID="$1"
APPS=/data/monitor/apps.tsv
CUSTOM=/data/monitor/custom-apps.tsv
touch "$CUSTOM" 2>/dev/null
ICONS=/data/monitor/www/icons
SRC=/data/monitor/icons_src.tsv
[ -z "$ID" ] && exit 2
[ -f "$ICONS/$ID.png" ] && [ "$2" != "force" ] && exit 0
NAME=$(awk -F'|' -v id="$ID" '$1==id{print $2; exit}' "$APPS" "$CUSTOM")
PKG=$(awk -F'|' -v id="$ID" '$1==id{print $3; exit}' "$APPS" "$CUSTOM")
[ -z "$NAME" ] && exit 3
TMP=/tmp/ifetch.$$
mark() {
  grep -v "^$ID|" "$SRC" > /tmp/src.$$ 2>/dev/null
  echo "$ID|$1" >> /tmp/src.$$
  cat /tmp/src.$$ > "$SRC" 2>/dev/null
  rm -f /tmp/src.$$
}
# 1) App Store（直连）——必须校验 trackName 包含应用名
curl -s -m 12 -G --data-urlencode "term=$NAME" --data "country=cn&entity=software&limit=1" https://itunes.apple.com/search -o "$TMP.json" 2>/dev/null
URL=$(sed -n 's/.*"artworkUrl512":"\([^"]*\)".*/\1/p' "$TMP.json" 2>/dev/null | head -1)
TN=$(sed -n 's/.*"trackName":"\([^"]*\)".*/\1/p' "$TMP.json" 2>/dev/null | head -1)
if [ -n "$URL" ]; then
  case "$TN" in *"$NAME"*) MATCH=1 ;; *) MATCH=0 ;; esac
  if [ "$MATCH" = "1" ]; then
    U128=$(printf '%s' "$URL" | sed 's/512x512bb/128x128bb/')
    curl -s -m 15 -o "$TMP.img" "$U128" 2>/dev/null
    if [ -s "$TMP.img" ]; then mv "$TMP.img" "$ICONS/$ID.png"; rm -f "$TMP.json"; mark itunes; echo itunes; exit 0; fi
    rm -f "$TMP.img"
  fi
fi
# 2) 腾讯应用宝（按包名）
if [ -n "$PKG" ]; then
  curl -s -m 15 -A "Mozilla/5.0" "https://sj.qq.com/appdetail/$PKG" -o "$TMP.yyb" 2>/dev/null
  U=$(grep -o 'https://pp\.myapp\.com/ma_icon/0/icon_[0-9]*_[0-9]*' "$TMP.yyb" 2>/dev/null | head -1)
  if [ -n "$U" ]; then
    curl -s -m 15 -A "Mozilla/5.0" -o "$TMP.img" "$U/128" 2>/dev/null
    if [ -s "$TMP.img" ]; then mv "$TMP.img" "$ICONS/$ID.png"; rm -f "$TMP.json" "$TMP.yyb"; mark yyb; echo yyb; exit 0; fi
    rm -f "$TMP.img"
  fi
fi
# 3) Google Play（走 Clash 7890）
PROXY=""
if netstat -lnt 2>/dev/null | grep -q '7890'; then PROXY="-x http://127.0.0.1:7890"; fi
curl $PROXY -s -m 25 -A "Mozilla/5.0" -G --data-urlencode "q=$NAME" --data "c=apps&hl=zh_CN&gl=CN" https://play.google.com/store/search -o "$TMP.html" 2>/dev/null
U=$(grep -o 'https://play-lh\.googleusercontent\.com/[A-Za-z0-9_-]*=s64' "$TMP.html" 2>/dev/null | head -1)
if [ -n "$U" ]; then
  U128=$(printf '%s' "$U" | sed 's/=s64/=s128/')
  curl $PROXY -s -m 15 -A "Mozilla/5.0" -o "$TMP.img" "$U128" 2>/dev/null
  if [ -s "$TMP.img" ]; then mv "$TMP.img" "$ICONS/$ID.png"; rm -f "$TMP.json" "$TMP.html" "$TMP.yyb"; mark play; echo play; exit 0; fi
  rm -f "$TMP.img"
fi
rm -f "$TMP.json" "$TMP.html" "$TMP.yyb"
exit 1
