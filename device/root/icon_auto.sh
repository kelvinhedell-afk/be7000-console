#!/bin/sh
# icon_auto.sh — 自动补缺失图标引擎（特征库缺图标卡片 + 未归类网站/域名 favicon 双通道）
# 默认开启：除非用户显式点击关闭（写入 /data/monitor/.icon_auto_manual_off），否则 /data/monitor/icon_auto 始终存在。
# 特性：
#   1. 缺图标卡片按「失败次数少/从未尝试优先」排序，并发 6 路调 ifetch.sh（精确包名/服务自身图标），失败次数记 .icon_fail.tsv 指数退避，绝不死磕同 4 个失败项
#   2. 域名 favicon 预热：从最近访问 out.json 与今日流量表提取 Top 域名，本地 HTTP 调 /cgi-bin/fav 让 uhttpd 抓并落盘缓存（并发 6），浏览器打开即秒出图标
#   3. 全程单实例互斥锁 + 180s 死锁清理；临时文件用完即删；原子写状态文件，绝不改任何已有好图标
# 用法:
#   icon_auto.sh            # 常规自动补缺（卡片最多 16 张 + 域名 favicon 预热最多 24 个），供 cron/ensure 调用
#   icon_auto.sh --full     # 全量补缺（所有缺图标卡片并发补齐 + 60 个高频未缓存域名预热，同步更新 iconfix/progress.json）

MON=/data/monitor
ICONS="$MON/www/icons"
SRC="$MON/icons_src.tsv"
FAILF="$MON/.icon_fail.tsv"
AUTO_FLAG="$MON/icon_auto"
MANUAL_OFF="$MON/.icon_auto_manual_off"
LOCK=/tmp/.icon_auto_sh.lock

# 开关状态：手动关闭优先；否则默认自动开启
if [ -f "$MANUAL_OFF" ]; then
  rm -f "$AUTO_FLAG" 2>/dev/null
  exit 0
fi
[ -f "$AUTO_FLAG" ] || touch "$AUTO_FLAG" 2>/dev/null
[ -f "$AUTO_FLAG" ] || exit 0

touch "$FAILF" "$SRC" 2>/dev/null

if ! mkdir "$LOCK" 2>/dev/null; then
  lt=$(date -r "$LOCK" +%s 2>/dev/null || echo 0)
  nw=$(date +%s)
  if [ "$lt" -gt 0 ] && [ $((nw - lt)) -gt 180 ]; then
    rm -rf "$LOCK" 2>/dev/null
    mkdir "$LOCK" 2>/dev/null || exit 0
  else
    exit 0
  fi
fi

W=/tmp/iauto.$$
rm -rf "$W"; mkdir -p "$W"
# 注意：BusyBox ash 会把 EXIT trap 继承给子 shell 与 $(...)；这里只用父 shell 的 $$ 才清理，
# 否则预热循环里 ( curl ... ) & 的子 shell 一退出就把 $W 删掉，后面的「网站名预热」拿不到候选（空列表）。
MAIN_PID=$$
cleanup() { [ "$$" = "$MAIN_PID" ] || return 0; rm -rf "$W"; rmdir "$LOCK" 2>/dev/null || true; }
trap cleanup EXIT INT TERM

MODE=${1:-auto}
AFTER=/data/monitor/appfix_auto.tsv
( umask 022; printf '%s\t%s\t0\t0\t0\t1\n' "$(date +%s)" "$MODE" > "$AFTER.t" && mv -f "$AFTER.t" "$AFTER" ) 2>/dev/null || true
PROGDIR="$MON/iconfix"
[ -d "$PROGDIR" ] || mkdir -p "$PROGDIR" 2>/dev/null
if [ ! -d "$PROGDIR" ]; then PROGDIR=/tmp/iconfix; mkdir -p "$PROGDIR" 2>/dev/null; fi
PROGF="$PROGDIR/progress.json"

if [ "$MODE" = "--full" ]; then
  CARD_BATCH=9999
  FAV_BATCH=60
  echo '{"running":true,"done":0,"total":0,"changed":0,"same":0,"fail":0}' > "$PROGF.tmp" 2>/dev/null
  mv -f "$PROGF.tmp" "$PROGF" 2>/dev/null || true
else
  CARD_BATCH=16
  FAV_BATCH=24
fi

now=$(date +%s)

# 1) 找出所有缺图标的卡片 id（复用 icon_ids.sh），排除 manual 与退避期内的失败项
if [ -x "$MON/icon_ids.sh" ] || [ -f "$MON/icon_ids.sh" ]; then
  sh "$MON/icon_ids.sh" 2>/dev/null > "$W/allids"
else
  awk -F'|' '$1!=""{print $1}' "$MON/apps.tsv" "$MON/custom-apps.tsv" 2>/dev/null | sort -u > "$W/allids"
fi
# 上面 awk 内 shell 执行慢，改用纯 shell 一次 stat 循环写入候选行（卡片总数仅几百，ls -ln 一次读完更快）
ls -ln "$ICONS"/*.png 2>/dev/null | awk '{ s=$NF; sub(/^.*\//,"",s); sub(/\.png$/,"",s); print s"\t"$5 }' > "$W/sizes.tsv"
awk -F'|' -v now="$now" '
  FILENAME=="'"$W"'/sizes.tsv" { sz[$1]=$2+0; next }
  FILENAME=="'"$SRC"'" { ms[$1]=$2; next }
  FILENAME=="'"$FAILF"'" { fc[$1]=$2+0; nt[$1]=$3+0; next }
  {
    id=$1; if (id=="") next
    if (ms[id]=="manual") next
    if ((id in sz) && sz[id] >= 60) next
    if ((id in nt) && nt[id] > now) next
    f = (id in fc) ? fc[id] : 0
    printf "%d\t%s\n", f, id
  }' "$W/sizes.tsv" "$W/allids" 2>/dev/null | sort -n -k1,1 | head -n "$CARD_BATCH" > "$W/cand.tsv"

total_cards=$(wc -l < "$W/cand.tsv" | tr -d ' ')
done_c=0; ok_c=0; fail_c=0
if [ "$MODE" = "--full" ]; then
  echo '{"running":true,"done":0,"total":'"$total_cards"',"changed":0,"same":0,"fail":0}' > "$PROGF.tmp"
  mv -f "$PROGF.tmp" "$PROGF" 2>/dev/null || true
fi

# 并发 6 补齐候选卡片
: > "$W/attempted_ids"
j=0
while IFS="$(printf '\t')" read -r fcnt cid; do
  [ -z "$cid" ] && continue
  printf '%s\n' "$cid" >> "$W/attempted_ids"
  j=$((j + 1))
  (
    # 有人工锁定 pin 的条目强制重试（不受旧的失败退避缓存影响）
    if awk -F'\t' -v i="$cid" '$1==i{f=1} END{exit !f}' "$MON/icon_pins.tsv" 2>/dev/null; then
      timeout -t 35 sh "$MON/ifetch.sh" "$cid" force >/dev/null 2>&1 || true
    else
      timeout -t 30 sh "$MON/ifetch.sh" "$cid" >/dev/null 2>&1 || true
    fi
  ) &
  [ $((j % 6)) -eq 0 ] && wait
done < "$W/cand.tsv"
wait

# 统计本轮成功/失败，生成 ok_ids 与 fail_ids（供 awk 读取，文件必须存在）
: > "$W/ok_ids"
: > "$W/fail_ids"
ok_c=0; fail_c=0
while read -r cid; do
  [ -z "$cid" ] && continue
  sz=$(wc -c < "$ICONS/$cid.png" 2>/dev/null || echo 0)
  if [ "${sz:-0}" -gt 60 ]; then
    echo "$cid" >> "$W/ok_ids"
    ok_c=$((ok_c + 1))
  else
    echo "$cid" >> "$W/fail_ids"
    fail_c=$((fail_c + 1))
  fi
done < "$W/attempted_ids"
done_c=$((ok_c + fail_c))

# 更新失败退避表（单遍 awk 合并旧表 + 本轮成功/失败集合）
awk -F'\t' -v now="$now" -v okf="$W/ok_ids" -v failf="$W/fail_ids" '
  FILENAME==okf { ok[$1]=1; next }
  FILENAME==failf { fl[$1]=1; next }
  NF>=1 && $1!="" { fc[$1]=$2+0; nt[$1]=$3+0 }
  END {
    for (id in fc) {
      if (id in ok) { print id "\t0\t0"; continue }
      if (id in fl) {
        n = fc[id] + 1
        delay = 600
        if (n >= 8) delay = 86400
        else if (n >= 4) delay = 7200
        else if (n >= 2) delay = 1800
        printf "%s\t%d\t%d\n", id, n, now + delay
      } else {
        printf "%s\t%d\t%d\n", id, fc[id], nt[id]
      }
    }
    for (id in fl) {
      if (!(id in fc)) printf "%s\t1\t%d\n", id, now + 600
      else if (id in ok) printf "%s\t0\t0\n", id
    }
  }' "$FAILF" "$W/ok_ids" "$W/fail_ids" > "$FAILF.tmp" && cat "$FAILF.tmp" > "$FAILF" && rm -f "$FAILF.tmp" "$W/fail_raw"

if [ "$MODE" = "--full" ]; then
  echo '{"running":false,"done":'"$done_c"',"total":'"$total_cards"',"changed":'"$ok_c"',"same":0,"fail":'"$fail_c"'}' > "$PROGF.tmp"
  mv -f "$PROGF.tmp" "$PROGF" 2>/dev/null || true
fi

# 2) 网站/域名 favicon 与网站名预热：从 /tmp/visits/out.json 与最近 7 天会话 sessions/*.tsv
#    提取域名（归并成 etld 主域去重），调用本地 127.0.0.1:9002/cgi-bin/fav、/cgi-bin/sitename
#    让 uhttpd 自己的 CGI 抓取并原子写缓存，天然复用单域锁，零重复下载；「网站访问」页打开即秒出图标与网站名
OUTJ=/tmp/visits/out.json
SD=/data/monitor/visits/sessions
if [ -f "$MON/libmeta.lua" ]; then
  # 用 Lua 抽取 top 域名：过滤纯 IP、.local、后台探测域、已在 cards 有图标的包域名（未分类/网站域优先，已分类网站也顺带预热不冲突）
  OUTJ="$OUTJ" OUT_TSV="$W/dom.tsv" MON="$MON" lua - <<'LUA'
local ok, cjson = pcall(require, 'cjson')
local raw = io.open(os.getenv('OUTJ'), 'rb')
if not raw then os.exit(0) end
local s = raw:read('*a') or ''
raw:close()
local data = ok and cjson.decode(s) or nil
if type(data) ~= 'table' or type(data.rows) ~= 'table' then os.exit(0) end
local agg, aidmap = {}, {}
for _, r in ipairs(data.rows) do
  local host = type(r) == 'table' and tostring(r[2] or '') or ''
  local b = type(r) == 'table' and tonumber(r[3]) or 0
  local aid = type(r) == 'table' and tostring(r[6] or '') or ''
  host = host:lower():gsub('%.+$', '')
  if host:find('%.') and not host:match('^[%d%.]+$') and host:match('^[a-z0-9.-]+$') and not host:match('%.local$') and not host:match('%.lan$') then
    agg[host] = (agg[host] or 0) + (b > 0 and b or 1000)
    if aid ~= '' then aidmap[host] = aid end
  end
end
local arr = {}
for h, b in pairs(agg) do arr[#arr + 1] = { h = h, b = b, a = aidmap[h] or '' } end
table.sort(arr, function(x, y) return x.b > y.b end)
local out = io.open(os.getenv('OUT_TSV'), 'w')
if out then
  local n = 0
  for _, e in ipairs(arr) do
    n = n + 1
    if n > 400 then break end
    -- 已有卡且卡片本身有图标的不需要域名 favicon；未匹配到卡或 site_ 网站卡或卡片缺图标的都预热
    out:write(e.h, '\t', e.a, '\n')
  end
  out:close()
end
LUA
  # 合并最近 7 天会话的主机（页面没打开过也能预热），归并成 etld 主域去重（每行 host \t aid）
  for f in "$SD"/*.tsv; do [ -f "$f" ] && awk -F'\t' '{if ($2 != "") print $2 "\t" $3}' "$f"; done > "$W/sess.dom" 2>/dev/null
  cat "$W/dom.tsv" "$W/sess.dom" 2>/dev/null | awk -F'\t' '
    BEGIN { split("com.cn net.cn org.cn gov.cn edu.cn ac.cn com.hk com.tw com.mo co.uk co.jp co.kr com.au com.sg com.br co.nz com.my com.vn co.in", L, " "); for (i in L) two[L[i]] = 1 }
    function etld(h, p, n) { n = split(h, p, "."); if (n >= 3 && ((p[n-1] "." p[n]) in two)) return p[n-2] "." p[n-1] "." p[n]; if (n >= 2) return p[n-1] "." p[n]; return h }
    { h = tolower($1); a = $2; if (h == "" || h !~ /\.[a-z]/ || h ~ /^[0-9.]+$/) next; if (a != "") aid[h] = a; all[h] = 1 }
    END { for (h in all) { e = etld(h); if (aid[h] != "" && !(e in aid_e)) aid_e[e] = aid[h]; eall[e] = 1 } for (e in eall) print e "\t" aid_e[e] }
  ' | sort > "$W/dom_etld.tsv"
  [ -s "$W/dom_etld.tsv" ] || cp "$W/dom.tsv" "$W/dom_etld.tsv" 2>/dev/null
  # 用 apps_list 结果检查已有图标的 App id（避免给有图标的微信等白抓 favicon）
  MON_DIR="$MON" lua "$MON/apps_list.lua" 2>/dev/null > "$W/appsj.json"
  if [ -s "$W/appsj.json" ]; then
    WAPPS="$W/appsj.json" IN="$W/dom_etld.tsv" OUT="$W/favtodo.txt" lua - <<'LUA'
local ok, cjson = pcall(require, 'cjson')
local hasicon = {}
if ok then
  local s = io.open(os.getenv('WAPPS'), 'rb')
  local txt = s and s:read('*a') or ''
  if s then s:close() end
  local list = cjson.decode(txt)
  if type(list) == 'table' then
    for _, a in ipairs(list) do
      if type(a) == 'table' and a.icon and a.icon ~= '' and a.icon ~= cjson.null then hasicon[tostring(a.id)] = true end
    end
  end
end
local out = io.open(os.getenv('OUT'), 'w')
local f = io.open(os.getenv('IN'), 'r')
if f and out then
  for line in f:lines() do
    local d, aid = line:match('^([^\t]+)\t(.*)$')
    if d then
      if not (aid ~= '' and hasicon[aid]) then
        out:write(d, '\n')
      end
    end
  end
  f:close(); out:close()
end
LUA
  else
    cut -f1 "$W/dom_etld.tsv" 2>/dev/null | head -n 80 > "$W/favtodo.txt"
  fi

  # 单遍 shell 过滤已有正缓存/新鲜负缓存，取前 FAV_BATCH 个并发触发本地 fav CGI
  [ -f "$W/favtodo.txt" ] || : > "$W/favtodo.txt"
  nf=0
  for dom in $(cat "$W/favtodo.txt" 2>/dev/null); do
    [ $nf -ge "$FAV_BATCH" ] && break
    case "$dom" in ''|*[!a-z0-9.-]*) continue ;; esac
    if [ -s "/data/monitor/www/fav/$dom.bin" ] && [ -s "/data/monitor/www/fav/$dom.ct" ]; then continue; fi
    if [ -f "/tmp/fav_neg/$dom" ]; then
      fnt=$(date -r "/tmp/fav_neg/$dom" +%s 2>/dev/null || echo 0)
      nn=$(date +%s)
      if [ "$fnt" -gt 0 ] && [ $((nn - fnt)) -lt 900 ]; then continue; fi
    fi
    nf=$((nf + 1))
    (
      curl -s -o /dev/null -m 20 "http://127.0.0.1:9002/cgi-bin/fav?d=$dom" 2>/dev/null || true
    ) &
    [ $((nf % 6)) -eq 0 ] && wait
  done
  wait

  # 3) 网站名预热：给未归类（aid 为空）的 etld 抓网页 <title>（缓存 7 天、失败负缓存 15 分钟）
  if [ "$MODE" = "--full" ]; then TB_TITLE=24; else TB_TITLE=6; fi
  nt=0
  title_cand=$(awk -F'\t' '$2 == "" {print $1}' "$W/dom_etld.tsv" 2>/dev/null)
  for dom in $title_cand; do
    [ $nt -ge "$TB_TITLE" ] && break
    case "$dom" in ''|*[!a-z0-9.-]*) continue ;; esac
    if [ -s "/data/monitor/www/fav/$dom.name" ]; then continue; fi
    if [ -f "/tmp/fav_neg/t_$dom" ]; then
      tnt=$(date -r "/tmp/fav_neg/t_$dom" +%s 2>/dev/null || echo 0)
      tnn=$(date +%s)
      if [ "$tnt" -gt 0 ] && [ $((tnn - tnt)) -lt 900 ]; then continue; fi
    fi
    nt=$((nt + 1))
    (
      curl -s -o /dev/null -m 40 "http://127.0.0.1:9002/cgi-bin/sitename?d=$dom&f=1" 2>/dev/null || true
    ) &
    [ $((nt % 4)) -eq 0 ] && wait
  done
  wait
fi

( umask 022; printf '%s\t%s\t%s\t%s\t%s\t0\n' "$(date +%s)" "$MODE" "${ok_c:-0}" "${fail_c:-0}" "${nf:-0}" > "$AFTER.t" && mv -f "$AFTER.t" "$AFTER" ) 2>/dev/null || true
rm -rf "$W"
rmdir "$LOCK" 2>/dev/null || true
trap - EXIT INT TERM
exit 0
