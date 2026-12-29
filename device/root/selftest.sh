#!/bin/sh
# BE7000 Console 每日自检：探测每个模块的后端接口与后台数据，输出 JSONL 日志
# 由 cron 每日调用；也可由 /cgi-bin/selftest?action=run 触发
ST=/mnt/usb-179149d7/selftest
FALLBACK=/data/monitor/selftest
DATA=/data/monitor
BASE=http://127.0.0.1:9002
API=http://127.0.0.1:9001
DAY=$(date +%F)
TS=$(date '+%F %T')

if mkdir -p "$ST" 2>/dev/null && touch "$ST/.w" 2>/dev/null; then :; else
  ST=$FALLBACK; mkdir -p "$ST" 2>/dev/null
fi
LOG="$ST/run-$DAY.jsonl"
RUNS="$ST/runs.tsv"
LATEST="$ST/latest.json"
: > "$LOG"

fails=0; warns=0; oks=0; skips=0

esc() { printf '%s' "$1" | tr -d '"' | tr -d '\\' | tr -d '\001-\037' | cut -c1-160; }

emit() {
  mod=$1; chk=$2; sev=$3; ok=$4; ms=$5; note=$6
  case "$ok" in
    1) oks=$((oks + 1)) ;;
    skip) skips=$((skips + 1)) ;;
    *) if [ "$sev" = "P3" ]; then warns=$((warns + 1)); else fails=$((fails + 1)); fi ;;
  esac
  case "$ok" in 1) okj=true ;; skip) okj=null ;; *) okj=false ;; esac
  printf '{"t":"%s","mod":"%s","chk":"%s","sev":"%s","ok":%s,"ms":%s,"note":"%s"}\n' \
    "$TS" "$mod" "$chk" "$sev" "$okj" "${ms:-0}" "$(esc "$note")" >> "$LOG"
}

# ---- 取 token（用于 HTTP 探测）----
TOK=""
if [ -f /tmp/xq_live.auth ]; then
  ats=$(cut -f1 /tmp/xq_live.auth 2>/dev/null)
  atok=$(cut -f2 /tmp/xq_live.auth 2>/dev/null)
  if [ -n "$atok" ] && [ $(( $(date +%s) - ${ats:-0} )) -lt 240 ]; then TOK=$atok; fi
fi
if [ -z "$TOK" ] && [ -f "$DATA/.selftest_auth" ]; then
  cred=$(cat "$DATA/.selftest_auth" 2>/dev/null)
  if [ -n "$cred" ]; then
    TOK=$(curl -s -m 10 -H 'Content-Type: application/json' \
      -d "{\"username\":\"${cred%%:*}\",\"password\":\"${cred#*:}\"}" \
      "$API/api/system/login" 2>/dev/null | sed -n 's/.*"Data":"\([^"]*\)".*/\1/p')
    if [ -n "$TOK" ]; then
      (umask 077; printf '%s\t%s\n' "$(date +%s)" "$TOK" > /tmp/xq_live.auth.$$ && mv -f /tmp/xq_live.auth.$$ /tmp/xq_live.auth)
    fi
  fi
fi

# ---- 探测一个 CGI ----
probe() {
  mod=$1; chk=$2; sev=$3; path=$4; key=$5
  case "$path" in
    http*) url=$path ;;
    *)     url=$BASE$path ;;
  esac
  if [ -z "$TOK" ]; then emit "$mod" "$chk" "$sev" skip 0 "无可用 token"; return; fi
  hdr=/tmp/st.$$
  body=/tmp/sb.$$
  out=$(curl -s -m 15 -o "$body" -w '%{http_code} %{time_total}' -H "Authorization: $TOK" "$url" 2>/dev/null)
  code=$(echo "$out" | awk '{print $1}')
  secs=$(echo "$out" | awk '{print $2}')
  ms=$(echo "${secs:-0}" | awk '{printf "%d", $1*1000}')
  rm -f "$hdr"
  if [ "$code" != "200" ]; then
    emit "$mod" "$chk" "$sev" 0 "$ms" "HTTP $code"
    rm -f "$body"; return
  fi
  if ! head -c 1 "$body" 2>/dev/null | grep -qE '[\[{]'; then
    emit "$mod" "$chk" "$sev" 0 "$ms" "响应不是 JSON"
    rm -f "$body"; return
  fi
  if grep -q '"code":401' "$body" 2>/dev/null; then
    emit "$mod" "$chk" "$sev" 0 "$ms" "鉴权失败"
    rm -f "$body"; return
  fi
  if [ -n "$key" ] && ! grep -q "\"$key\"" "$body" 2>/dev/null; then
    emit "$mod" "$chk" "$sev" 0 "$ms" "缺少字段 $key"
    rm -f "$body"; return
  fi
  note=""
  [ "$ms" -gt 3000 ] && note="慢 ${ms}ms"
  emit "$mod" "$chk" "$sev" 1 "$ms" "$note"
  rm -f "$body"
  usleep 150000
}

age_min() { # 文件 -> 分钟
  [ -f "$1" ] || { echo 999999; return; }
  now=$(date +%s)
  mt=$(date -r "$1" +%s 2>/dev/null || echo 0)
  echo $(( (now - mt) / 60 ))
}

# ================= 基础设施 ==================
use=$(df -k /data 2>/dev/null | awk 'NR==2{printf "%d", $3*100/$2}')
if [ "${use:-0}" -ge 95 ]; then emit infra disk P0 0 0 "根分区 ${use}% 已满";
elif [ "${use:-0}" -ge 85 ]; then emit infra disk P3 0 0 "根分区 ${use}% 偏高";
else emit infra disk P1 1 0 "${use}%"; fi

[ -w "$ST" ] && emit infra logdir P1 1 0 "$ST" || emit infra logdir P1 0 0 "日志目录不可写"

D=/mnt/usb-179149d7/mi_docker/docker-binaries/docker
if [ -x "$D" ] && "$D" ps >/dev/null 2>&1; then
  emit infra docker P0 1 0 "daemon ok"
  for c in adguardhome simple-docker; do
    if "$D" ps --format '{{.Names}}' 2>/dev/null | grep -qx "$c"; then
      emit infra "container:$c" P1 1 0 running
    else emit infra "container:$c" P1 0 0 "not running"; fi
  done
else emit infra docker P0 0 0 "daemon 无响应"; fi

# ================= 数据新鲜度 ==================
m=$(age_min "$DATA/wan_state")
[ "$m" -le 5 ] && emit data wan_state P1 1 0 "${m}min" || emit data wan_state P1 0 0 "${m}min 未更新"
m=$(age_min "$DATA/acct/cur.tsv")
[ "$m" -le 15 ] && emit data acct P1 1 0 "${m}min" || emit data acct P1 0 0 "${m}min 未更新"
m=$(age_min "$DATA/devnames.json")
[ "$m" -le 1440 ] && emit data devnames P2 1 0 "${m}min" || emit data devnames P2 0 0 "${m}min 未更新"

# 图标库（USB 软链）
if [ -d /mnt/usb-179149d7/devicons-lib ] && [ -f /mnt/usb-179149d7/devicons-lib/manifest.tsv ]; then
  lic=$(ls /mnt/usb-179149d7/devicons-lib/*.png 2>/dev/null | wc -l)
  emit data iconlib P3 1 0 "${lic} 个图标"
else
  emit data iconlib P3 0 0 "图标库缺失（USB 未挂载？）"
fi

# 备注键必须是明文 MAC（曾被 URL 编码成 %3A 导致前端读不到）
if [ -f /data/monitor/remarks.tsv ]; then
  bad=$(awk -F'\t' 'NF>=2 && $1 ~ /%/' /data/monitor/remarks.tsv 2>/dev/null | wc -l)
  rn=$(awk -F'\t' 'NF>=2 && $2 != ""' /data/monitor/remarks.tsv 2>/dev/null | wc -l)
  if [ "${bad:-0}" -gt 0 ]; then emit data remarks-key P2 0 0 "${bad} 条键被 URL 编码"; else emit data remarks-key P3 1 0 "${rn:-0} 条人工备注"; fi
fi

# 米家图标库元数据
MIC=/mnt/usb-179149d7/devicons-lib/miot_icons.tsv
if [ -f "$MIC" ]; then
  micn=$(wc -l < "$MIC")
  emit data mioticons P3 1 0 "${micn} 个产品图标"
else
  emit data mioticons P3 0 0 "miot 图标库缺失"
fi

m=$(age_min "$DATA/devmodels.tsv")
if [ "$m" -le 60 ]; then emit data devmodels P2 1 0 "${m}min"; else emit data devmodels P2 0 0 "${m}min 未更新"; fi

nm=$(awk -F"|" '$2!=""' "$DATA/devmodels.tsv" 2>/dev/null | wc -l)
nt=$(wc -l < "$DATA/devmodels.tsv" 2>/dev/null || echo 0)
if [ "${nt:-0}" -gt 0 ]; then emit data miot-matched P3 1 0 "${nm:-0}/${nt} 台已识别型号"; else emit data miot-matched P3 0 0 "尚无设备型号数据"; fi

n=$(cat "$DATA/apps.tsv" "$DATA/custom-apps.tsv" 2>/dev/null | awk -F'|' '$1!="" && !seen[$1]++ {c++} END{print c+0}')
[ "${n:-0}" -ge 200 ] && emit data apps P1 1 0 "$n 条" || emit data apps P1 0 0 "仅 $n 条"

# 真实图标覆盖率：当前特征库 id 中有非空 PNG 的比例（不再拿历史遗留孤儿 png 总数除以行数充数）
ico=$(awk -F'|' -v d="$DATA/www/icons" '
  $1!="" && !seen[$1]++ {
    t++; f = d "/" $1 ".png"
    r = (getline l < f); close(f)
    if (r > 0) ok++
  } END { print t+0, ok+0 }' "$DATA/apps.tsv" "$DATA/custom-apps.tsv" 2>/dev/null)
tot=${ico%% *}; have=${ico##* }
if [ "${tot:-0}" -gt 0 ]; then
  pct=$(( have * 100 / tot ))
  [ "$pct" -ge 90 ] && emit data icons P2 1 0 "$have/$tot ($pct%)" || emit data icons P2 0 0 "仅 $have/$tot ($pct%)"
fi

for f in links.tsv policies.conf blocked_clients remarks.conf; do
  if [ -f "$DATA/$f" ]; then emit data "$f" P2 1 0 ok; else emit data "$f" P3 0 0 缺失; fi
done

# ================= Cron 完整性 ==================
CRON=$(crontab -l 2>/dev/null)
for s in ensure.sh wanstat.sh devnames.sh acct.sh ctmon.sh docker-guard.sh miot.sh; do
  case "$CRON" in *"$s"*) emit cron "$s" P2 1 0 ok ;; *) emit cron "$s" P2 0 0 "未在 crontab" ;; esac
done

# ================= 前端 ==================
if [ -n "$TOK" ]; then
  fh=/tmp/idx.$$
  code=$(curl -s -m 15 -o "$fh" -w '%{http_code}' "$API/" 2>/dev/null)
  if [ "$code" = "200" ] && grep -q '/assets/' "$fh" 2>/dev/null; then
    emit web index P0 1 0 ok
    asset=$(grep -o '/assets/index-[A-Za-z0-9_-]*\.js' "$fh" 2>/dev/null | head -1)
    if [ -n "$asset" ]; then
      ac=$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$API$asset" 2>/dev/null)
      [ "$ac" = "200" ] && emit web bundle P0 1 0 "$asset" || emit web bundle P0 0 0 "$asset HTTP $ac"
    else emit web bundle P0 0 0 "index.html 未引用 bundle"; fi
  else
    emit web index P0 0 0 "HTTP $code"
  fi
  rm -f "$fh"
else
  emit web index P0 skip 0 "无 token"
fi

# ================= 各模块接口 ==================
probe 概览 metrics      P0 '/cgi-bin/metrics' 'cpu'
probe 概览 sysinfo      P1 '/cgi-bin/sysinfo' 'host'
probe 概览 wan          P1 '/cgi-bin/wan' 'day'
probe 概览 conn         P2 '/cgi-bin/conn' 'total'
probe 容器 container    P1 "$API/api/container" 'Id'
probe 镜像 image        P1 "$API/api/image" 'Id'
probe 存储卷 volume     P1 "$API/api/volume" 'Volumes'
probe 网络 network      P1 "$API/api/network" 'Name'
probe 行为 activity     P1 '/cgi-bin/activity' 'answer'
probe 行为 flow         P2 '/cgi-bin/flow' 'today'
probe 行为 clients      P0 '/cgi-bin/clients?action=clients' 'ip'
probe 行为 policy       P2 '/cgi-bin/policy?action=list' ''
probe 行为 apps         P1 '/cgi-bin/apps' 'id'
probe 行为 iconfetch    P2 '/cgi-bin/iconfetch?action=status' 'have'
probe 行为 qos          P2 '/cgi-bin/qos?action=status' 'smart'
probe 行为 iconsrc      P3 '/cgi-bin/iconsrc' 'src'
probe 行为 devnames     P2 '/cgi-bin/devnames' 'devices'
probe 行为 remark       P3 '/cgi-bin/remark?action=list' 'remarks'
probe Compose list      P1 '/cgi-bin/compose?action=list' ''
probe 工具 links        P2 '/cgi-bin/links?action=get' 'links'
probe 工具 appsearch    P3 '/cgi-bin/appsearch?action=search&src=yyb&list=top' 'items'

# 特征库数据卫生自检（本地检查，不请求外网）：分类必须在合法集合内、无残留推广采集垃圾 id、无坏 cron 污染
lib_chk=$(awk -F'|' '
  BEGIN { n = split("常用网站 聊天 AI 工具 游戏 视频 音乐 金融 购物 生活 教育 阅读 下载 招聘", arr, " "); for (i=1;i<=n;i++) okc[arr[i]]=1 }
  $1 != "" {
    t++
    if (!($4 in okc)) badc++
    if ($1 ~ /^v[0-9][0-9][0-9]$/) junk++
    nn = split($5, dm, ",")
    for (i = 1; i <= nn; i++) if (tolower(dm[i]) == "tencent.com") wide++
  }
  END { printf "%d %d %d %d", t+0, badc+0, junk+0, wide+0 }
' /data/monitor/apps.tsv /data/monitor/custom-apps.tsv 2>/dev/null)
set -- $lib_chk
if [ "${1:-0}" -gt 100 ] && [ "${2:-0}" = "0" ] && [ "${3:-0}" = "0" ] && [ "${4:-0}" = "0" ] && ! grep -qE '(yyb_crawl|icon_audit|audit_cats)\.sh' /etc/crontabs/root 2>/dev/null; then
  emit 特征库 完整性 P2 1 0 "条目 $1，分类非法 0，垃圾 0，泛域名 0，无后台污染任务"
else
  emit 特征库 完整性 P2 0 0 "条目 ${1:-0}，非法分类 ${2:-0}，垃圾 ${3:-0}，泛域名 ${4:-0} 或残留采集 cron"
fi
st_ok=1
for sf in /data/monitor/termctl.sh /data/monitor/icon_auto.sh /data/monitor/play_sweep.sh /data/monitor/www/cgi-bin/qos /data/monitor/www/cgi-bin/fav; do
  [ -x "$sf" ] || st_ok=0
  sh -n "$sf" 2>/dev/null || st_ok=0
done
F=/data/monitor/play_parse.lua lua -e 'assert(loadfile(os.getenv("F")))' >/dev/null 2>&1 || st_ok=0
if [ "$st_ok" = "1" ]; then
  emit 功能脚本 完整性 P2 1 0 "限速/断网、自动图标、商店搜刮、站点图标脚本语法正常"
else
  emit 功能脚本 完整性 P2 0 0 "功能脚本缺失或语法错误"
fi
probe 设置 systeminfo   P1 "$API/api/system/info" 'HostName'

# ================= 备份健康（工具页「备份」模块） =================
BKD=/mnt/usb-179149d7/backups
blast=$(ls -1d "$BKD"/set-* 2>/dev/null | sort -r | head -1)
if [ -n "$blast" ]; then
  bh=$(( ( $(date +%s) - $(date -r "$blast" +%s 2>/dev/null || echo 0) ) / 3600 ))
  if [ "$bh" -le 26 ]; then emit 备份 新鲜度 P1 1 0 "${bh}h 前"; else emit 备份 新鲜度 P1 0 0 "${bh}h 前，已过期"; fi
  bvf=$(sed -n 's/.*"ok":\(true\|false\).*/\1/p' "$blast/verify.json" 2>/dev/null | head -1)
  case "$bvf" in
    true) emit 备份 校验 P0 1 0 ok ;;
    false) emit 备份 校验 P0 0 0 "完整性校验失败" ;;
    *) emit 备份 校验 P1 skip 0 "尚无校验结果" ;;
  esac
  bsz=$(du -sk "$blast" 2>/dev/null | cut -f1)
  emit 备份 体积 P3 1 0 "${bsz}KB $(basename "$blast")"
else
  emit 备份 新鲜度 P1 0 0 "尚无备份"
fi

# NAS 同步健康（nas.conf 里 ENABLED=1 才判定；失败只算 P3 警告，不影响本地备份判定）
if [ -f /data/monitor/nas.conf ] && grep -q '^ENABLED=1' /data/monitor/nas.conf 2>/dev/null; then
  if [ -n "$blast" ] && [ -f "$blast/nas.state" ] && grep -q '"ok":true' "$blast/nas.state" 2>/dev/null; then
    nt=$(sed -n 's/.*"transport":"\([^"]*\)".*/\1/p' "$blast/nas.state" | head -1)
    nb=$(sed -n 's/.*"bytes":\([0-9]*\).*/\1/p' "$blast/nas.state" | head -1)
    emit 备份 NAS同步 P3 1 0 "${nt} ${nb}B $(basename "$blast")"
  else
    nh=999
    [ -n "$blast" ] && [ -f "$blast/nas.state" ] && \
      nh=$(( ( $(date +%s) - $(date -r "$blast/nas.state" +%s 2>/dev/null || echo 0) ) / 3600 ))
    if [ "$nh" -le 26 ]; then
      emit 备份 NAS同步 P3 0 0 "尚未同步到 NAS"
    else
      emit 备份 NAS同步 P3 0 0 "NAS 同步失败已 ${nh}h"
    fi
  fi
fi

# —— 微信通知（只核对配置：开关 + token，不发消息）——
if [ -f /data/monitor/notify.conf ]; then
  nen=$(sed -n 's/^ENABLED=\(.*\)/\1/p' /data/monitor/notify.conf | head -1)
  npr=$(sed -n 's/^PROVIDER=\(.*\)/\1/p' /data/monitor/notify.conf | head -1)
  ntk=$(sed -n 's/^TOKEN=\(.*\)/\1/p' /data/monitor/notify.conf | head -1)
  if [ "$nen" = "1" ] && [ -n "$ntk" ]; then
    emit 备份 微信通知 P3 1 0 "${npr} 已配置"
  elif [ "$nen" = "1" ]; then
    emit 备份 微信通知 P3 0 0 "已启用但 TOKEN 为空"
  else
    emit 备份 微信通知 P3 1 0 "未启用"
  fi
fi

# ================= 汇总 ==================
total=$((oks + fails + warns + skips))
rate=0
[ "$total" -gt 0 ] && rate=$(( (oks + skips) * 100 / total ))

printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  "$DAY" "$(date '+%T')" "$total" "$oks" "$fails" "$warns" "$rate" >> "$RUNS"

printf '{"day":"%s","at":"%s","total":%s,"ok":%s,"fail":%s,"warn":%s,"skip":%s,"rate":%s}\n' \
  "$DAY" "$TS" "$total" "$oks" "$fails" "$warns" "$skips" "$rate" > "$LATEST"

# 保留 30 天
ls -1t "$ST"/run-*.jsonl 2>/dev/null | tail -n +31 | while read -r old; do rm -f "$old"; done
tail -n 120 "$RUNS" > "$RUNS.tmp" 2>/dev/null && mv "$RUNS.tmp" "$RUNS"

echo "selftest: total=$total ok=$oks fail=$fails warn=$warns skip=$skips rate=$rate%"
