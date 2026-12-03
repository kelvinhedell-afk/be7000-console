#!/bin/sh
# 米家产品库匹配：设备 oname -> home.miot-spec.com 产品（型号/品类/厂商/产品ID）
# 输出 /data/monitor/devmodels.tsv : mac|model|产品名|品类|厂商|产品ID
CACHE=/data/monitor/miot_cache.tsv
OUT=/data/monitor/devmodels.tsv
LOG=/data/monitor/miot.log
LIMIT=${1:-12}
touch "$CACHE" 2>/dev/null

T=$(curl -s -m 8 -d 'username=admin&password=@ADMIN_PASS_URLENC@&logtype=2' \
    http://127.0.0.1/cgi-bin/luci/api/xqsystem/login 2>/dev/null | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')
[ -z "$T" ] && { echo "$(date '+%F %T') login failed" >> "$LOG"; exit 1; }
DL=/tmp/miot_dl.$$
curl -s -m 12 "http://127.0.0.1/cgi-bin/luci/;stok=$T/api/misystem/devicelist" -o "$DL" 2>/dev/null
[ -s "$DL" ] || { echo "$(date '+%F %T') devicelist empty" >> "$LOG"; rm -f "$DL"; exit 2; }

ICONDIR=/data/monitor/www/devicons
mkdir -p "$ICONDIR" 2>/dev/null
grab_icon() { # $1=model $2=icon url
  m=$1
  # JSON 里斜杠被转义成 \/ ，先还原
  u=$(printf '%s' "$2" | sed 's|\\/|/|g')
  case "$u" in http://*|https://*) ;; *) return ;; esac
  tgt="$ICONDIR/$m.png"
  [ -s "$tgt" ] && return
  curl -s -m 15 -o "$tgt.tmp" "$u" 2>/dev/null
  if [ -s "$tgt.tmp" ]; then mv "$tgt.tmp" "$tgt"; else rm -f "$tgt.tmp"; fi
}

fetch_product() {
  m=$1
  page=/tmp/mp.$$
  code=$(curl -s -m 15 -o "$page" -w '%{http_code}' "https://home.miot-spec.com/p/$m" 2>/dev/null)
  if [ "$code" != "200" ]; then rm -f "$page"; return 1; fi
  out=$(awk '
    { buf = buf $0 }
    END {
      # 取最后一次出现的 "product":{ —— 第一次在 i18n 翻译块里
      pos = 0; st = 1
      while (1) {
        p = index(substr(buf, st), "\"product\":{")
        if (p == 0) break
        pos = st + p - 1
        st = pos + 1
      }
      if (pos == 0) exit 1
      seg = substr(buf, pos, 1400)
      pn = ""; pb = ""; pp = ""
      q = index(seg, "\"name\":\"")
      if (q > 0) { v = substr(seg, q + 8);  e = index(v, "\""); if (e > 0) pn = substr(v, 1, e - 1) }
      q = index(seg, "\"brand\":\"")
      if (q > 0) { v = substr(seg, q + 9);  e = index(v, "\""); if (e > 0) pb = substr(v, 1, e - 1) }
      q = index(seg, "\"pdId\":")
      if (q > 0) { v = substr(seg, q + 7);  e = 0; w = v; if (match(w, /[^0-9]/) > 0) e = RSTART - 1; else e = length(w); pp = substr(v, 1, e) }
      pc = ""
      # 品类：attributeGroups 里出现「品类」后紧跟的 value
      j = 0; st2 = 1
      while (1) {
        p2 = index(substr(buf, st2), "\"attributeGroups\":[")
        if (p2 == 0) break
        j = st2 + p2 - 1
        st2 = j + 1
      }
      if (j > 0) {
        s2 = substr(buf, j, 4000)
        k = index(s2, "品类")
        if (k > 0) {
          v2 = substr(s2, k)
          q2 = index(v2, "\"value\":\"")
          if (q2 > 0) { v2 = substr(v2, q2 + 9); e2 = index(v2, "\""); if (e2 > 0) pc = substr(v2, 1, e2 - 1) }
        }
      }
      ic = ""
      q = index(seg, "\"icon\":\"")
      if (q > 0) { v = substr(seg, q + 8);  e = index(v, "\""); if (e > 0) ic = substr(v, 1, e - 1) }
      if (pn == "") exit 1
      printf "%s|%s|%s|%s|%s\n", pn, pc, pb, pp, ic
    }' "$page" 2>/dev/null)
  rm -f "$page"
  [ -z "$out" ] && return 1
  printf '%s\n' "$out"
  return 0
}

lookup() {
  on=$1
  row=$(awk -F'|' -v k="$on" '$1==k{print substr($0, length($1)+2); exit}' "$CACHE" 2>/dev/null)
  if [ -n "$row" ]; then printf '%s\n' "$row"; return; fi
  base=$(printf '%s' "$on" | tr 'A-Z' 'a-z' | sed 's/_mibt[0-9a-z]*$//; s/_miap[0-9a-z]*$//')
  c1=$(printf '%s' "$base" | sed 's/-/./g; s/_/./g')
  c2=$(printf '%s' "$base" | sed 's/-/./g')
  for c in "$c1" "$c2"; do
    case "$c" in ''|*[!a-z0-9.]*) continue ;; esac
    case "$c" in *.*.*) ;; *) continue ;; esac
    r=$(fetch_product "$c")
    if [ -n "$r" ]; then
      icu=$(printf '%s' "$r" | cut -d'|' -f5)
      grab_icon "$c" "$icu"
      printf '%s|%s|%s\n' "$on" "$c" "$r" >> "$CACHE"
      printf '%s|%s\n' "$c" "$r"
      return
    fi
  done
  printf '%s||||\n' "$on" >> "$CACHE"
  printf '\n'
}

sed 's/},{/}\n{/g' "$DL" > /tmp/miot_lines.$$
rm -f "$DL"
: > /tmp/miot_out.$$
n=0
while read -r line; do
  case "$line" in *'"oname":"'*) ;; *) continue ;; esac
  mac=$(printf '%s' "$line" | sed -n 's/.*"mac":"\([^"]*\)".*/\1/p' | head -1)
  on=$(printf '%s' "$line" | sed -n 's/.*"oname":"\([^"]*\)".*/\1/p' | head -1)
  [ -z "$mac" ] && continue
  MACU=$(printf '%s' "$mac" | tr 'a-f' 'A-F')
  if [ -z "$on" ]; then printf '%s|||||\n' "$MACU" >> /tmp/miot_out.$$; continue; fi
  hitc=$(awk -F'|' -v k="$on" '$1==k{print 1; exit}' "$CACHE" 2>/dev/null)
  if [ -z "$hitc" ]; then
    if [ "$n" -ge "$LIMIT" ]; then printf '%s|||||\n' "$MACU" >> /tmp/miot_out.$$; continue; fi
    n=$((n + 1))
    lk=$(lookup "$on")
  else
    lk=$(awk -F'|' -v k="$on" '$1==k{print substr($0, length($1)+2); exit}' "$CACHE" 2>/dev/null)
  fi
  model=$(printf '%s' "$lk" | cut -d'|' -f1)
  if [ -n "$model" ]; then
    pn=$(printf '%s' "$lk" | cut -d'|' -f2)
    pc=$(printf '%s' "$lk" | cut -d'|' -f3)
    pb=$(printf '%s' "$lk" | cut -d'|' -f4)
    pp=$(printf '%s' "$lk" | cut -d'|' -f5)
    printf '%s|%s|%s|%s|%s|%s\n' "$MACU" "$model" "$pn" "$pc" "$pb" "$pp" >> /tmp/miot_out.$$
  else
    printf '%s|||||\n' "$MACU" >> /tmp/miot_out.$$
  fi
done < /tmp/miot_lines.$$

# 同名设备追加 MAC 后两位区分
awk -F'|' '
  { ln[NR] = $0; if ($3 != "") c[$3]++ }
  END {
    for (i = 1; i <= NR; i++) {
      split(ln[i], a, "|")
      nm = a[3]
      if (nm != "" && c[nm] > 1) {
        t = a[1]; gsub(/:/, "", t); t = substr(t, length(t) - 1)
        nm = nm "·" t
      }
      printf "%s|%s|%s|%s|%s|%s\n", a[1], a[2], nm, a[4], a[5], a[6]
    }
  }' /tmp/miot_out.$$ > "$OUT"

total=$(wc -l < "$OUT")
hit=$(awk -F'|' '$2!=""' "$OUT" | wc -l)
echo "$(date '+%F %T') devices=$total matched=$hit newlookups=$n" >> "$LOG"
tail -n 200 "$LOG" > "$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG"
rm -f /tmp/miot_out.$$ /tmp/miot_lines.$$
echo "miot: devices=$total matched=$hit new=$n"
