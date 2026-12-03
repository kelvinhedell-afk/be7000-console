#!/bin/sh
# BE7000 · 微信通知下发器
# 用途：备份/同步/自检等脚本失败时，把消息推到微信
# 用法：
#   notify.sh <标题> [正文] [--force]     发送（默认同标题 1 小时内只发一次）
#   notify.sh --test                      发一条测试消息
#   notify.sh --status                    打印配置与最近一次发送状态
# 配置：/data/monitor/notify.conf（600，只有 root 可读）
#   ENABLED=1
#   PROVIDER=pushplus|serverchan|wxpusher|wecom
#   TOKEN=<pushplus token / SendKey / appToken|uid / webhook key>
#   MIN_INTERVAL=3600      同一标题的最小发送间隔（秒）
#   NOTIFY_RECOVER=1       恢复时也发一条
#   LOG=/data/monitor/notify.log

CONF=${NOTIFY_CONF:-/data/monitor/notify.conf}
STATE=${NOTIFY_STATE:-/data/monitor/notify.state}
LOG=${NOTIFY_LOG:-/data/monitor/notify.log}

[ -f "$CONF" ] && . "$CONF"
ENABLED=${ENABLED:-0}
PROVIDER=${PROVIDER:-pushplus}
MIN_INTERVAL=${MIN_INTERVAL:-3600}
NOTIFY_RECOVER=${NOTIFY_RECOVER:-1}
NOTIFY_DAILY=${NOTIFY_DAILY:-0}
PREFIX=${PREFIX:-[BE7000]}

log() {
  mkdir -p "$(dirname "$LOG")" 2>/dev/null
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"
  n=$(wc -l < "$LOG" 2>/dev/null || echo 0)
  [ "$n" -gt 300 ] && tail -n 200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
}

urlenc() {
  printf '%s' "$1" | lua -e '
    local s = io.read("*a") or ""
    s = s:gsub("([^%w%-%._~])", function(c) return string.format("%%%02X", string.byte(c)) end)
    io.write(s)'
}

jsonesc() {
  printf '%s' "$1" | lua -e '
    local s = io.read("*a") or ""
    s = s:gsub("\\", "\\\\"):gsub("\"", "\\\""):gsub("\n", "\\n"):gsub("\r", "")
    io.write(s)'
}

send_pushplus() {
  body=$(printf '{"token":"%s","title":"%s","content":"%s","template":"txt"}' \
     "$(jsonesc "$TOKEN")" "$(jsonesc "$1")" "$(jsonesc "$2")")
  curl -s --max-time 15 -X POST -H 'Content-Type: application/json' -d "$body" \
       https://www.pushplus.plus/send
}

send_serverchan() {
  curl -s --max-time 15 -X POST \
       -d "title=$(urlenc "$1")&desp=$(urlenc "$2")" \
       "https://sctapi.ftqq.com/${TOKEN}.send"
}

send_wxpusher() {
  # TOKEN 形如 appToken:uid1,uid2（uid 可省略 → 发给该应用全部订阅者）
  appToken=${TOKEN%%:*}
  uids=""
  case "$TOKEN" in *:*) uids=${TOKEN#*:} ;; esac
  body=$(printf '{"appToken":"%s","content":"%s","summary":"%s","contentType":1%s}' \
     "$(jsonesc "$appToken")" "$(jsonesc "$2")" "$(jsonesc "$1")" \
     "$( [ -n "$uids" ] && printf ',"uids":[%s]' "$(printf '%s' "$uids" | sed 's/[^,]*/"&"/g')" )")
  curl -s --max-time 15 -X POST -H 'Content-Type: application/json' -d "$body" \
       https://wxpusher.zjiecode.com/api/send/message
}

send_wecom() {
  body=$(printf '{"msgtype":"text","text":{"content":"%s\\n%s"}}' \
     "$(jsonesc "$1")" "$(jsonesc "$2")")
  curl -s --max-time 15 -X POST -H 'Content-Type: application/json' -d "$body" \
       "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=${TOKEN}"
}

send() {
  case "$PROVIDER" in
    pushplus)   send_pushplus "$1" "$2" ;;
    serverchan) send_serverchan "$1" "$2" ;;
    wxpusher)   send_wxpusher "$1" "$2" ;;
    wecom)      send_wecom "$1" "$2" ;;
    *) printf '{"ok":false,"msg":"未知 PROVIDER: %s"}' "$PROVIDER"; return 1 ;;
  esac
}

# 判断服务商响应是否真的送达（各家的成功码不同）
resp_ok() {
  case "$1" in
    pushplus)   printf '%s' "$2" | grep -Eq '"code" *: *200' ;;
    serverchan) printf '%s' "$2" | grep -Eq '"code" *: *0([^0-9]|$)' ;;
    wxpusher)   printf '%s' "$2" | grep -Eq '"code" *: *1000' ;;
    wecom)      printf '%s' "$2" | grep -Eq '"errcode" *: *0([^0-9]|$)' ;;
    *) return 0 ;;
  esac
}

# 组装「每日备份正常」正文：读最近一套的索引行 + NAS 状态 + /data 余量
compose_daily() {
  bk=""
  for d in /mnt/usb-*/backups /data/monitor/backups; do
    [ -f "$d/index.tsv" ] && bk="$d"
  done
  set_name="未知"; bytes=""; dur=""; vok=""
  if [ -n "$bk" ]; then
    line=$(tail -n 1 "$bk/index.tsv" 2>/dev/null)
    if [ -n "$line" ]; then
      set_name=$(printf '%s' "$line" | cut -f1)
      bytes=$(printf '%s' "$line" | cut -f4)
      vok=$(printf '%s' "$line" | cut -f6)
      dur=$(printf '%s' "$line" | cut -f7)
    fi
  fi
  sz="?"
  [ -n "$bytes" ] && sz=$(awk -v b="$bytes" 'BEGIN{printf "%.1f MB", b/1048576}')
  nas="未启用"
  if [ -f "$CONF" ] && grep -q '^ENABLED=1' "$CONF" 2>/dev/null; then
    nas="本次未同步"
    if [ -n "$bk" ] && [ -f "$bk/nas.state" ]; then
      if grep -q '"ok":true' "$bk/nas.state" 2>/dev/null; then
        nt=$(sed -n 's/.*"transport":"\([^"]*\)".*/\1/p' "$bk/nas.state" | head -1)
        nf=$(sed -n 's/.*"files":\([0-9]*\).*/\1/p' "$bk/nas.state" | head -1)
        nas="已同步（${nt:-?}，${nf:-?} 个文件）"
      else
        nas="未同步（已单独告警）"
      fi
    fi
  fi
  avail="?"
  [ -d /data ] && avail=$(df -k /data 2>/dev/null | awk 'NR==2{printf "%d MB", $4/1024}')
  printf '备份 %s\n体积 %s，用时 %s 秒，校验 %s\nNAS %s\n/data 剩余 %s\n下次 明天 03:35（周日 03:35 升为周备）\n（%s）' \
    "$set_name" "$sz" "${dur:-?}" "$([ "$vok" = "ok" ] && echo 通过 || echo 失败)" "$nas" "$avail" "$(date '+%F %T')"
}

case "$1" in
  --status)
    printf 'enabled=%s provider=%s token=%s min_interval=%s recover=%s daily=%s\n' \
      "$ENABLED" "$PROVIDER" "$( [ -n "$TOKEN" ] && echo set || echo empty )" \
      "$MIN_INTERVAL" "$NOTIFY_RECOVER" "$NOTIFY_DAILY"
    [ -f "$STATE" ] && printf 'last: %s\n' "$(cat "$STATE")"
    [ -f /data/monitor/notify.daily.state ] && printf 'last_daily: %s\n' "$(cat /data/monitor/notify.daily.state)"
    [ -f "$LOG" ] && printf 'log_tail:\n%s\n' "$(tail -n 3 "$LOG")"
    exit 0
    ;;
  --daily-body)   # 只打印日报正文（调试用，不发送）
    compose_daily
    exit 0
    ;;
  --test)
    TITLE="${PREFIX} 通知测试"
    BODY="这是一条测试消息。收到即说明微信通知通道可用。发送时间 $(date '+%Y-%m-%d %H:%M:%S')"
    if [ "$ENABLED" != 1 ] || [ -z "$TOKEN" ]; then
      printf '{"ok":false,"msg":"未启用或未配置 TOKEN"}'
      exit 1
    fi
    out=$(send "$TITLE" "$BODY")
    log "TEST provider=$PROVIDER resp=$out"
    if resp_ok "$PROVIDER" "$out"; then
      printf '{"ok":true,"provider":"%s","resp":%s}' "$PROVIDER" "$(printf '%s' "$out" | sed 's/^/"/;s/$/"/')"
      exit 0
    else
      printf '{"ok":false,"provider":"%s","msg":"服务商拒绝或未送达","resp":%s}' "$PROVIDER" "$(printf '%s' "$out" | sed 's/^/"/;s/$/"/')"
      exit 1
    fi
    ;;
esac

DAILY=0
if [ "$1" = "--daily" ]; then
  DAILY=1
  TITLE="${PREFIX} 每日备份正常"
  BODY=$(compose_daily)
  FORCE=0
else
  TITLE="$1"; BODY="$2"; FORCE=0
  [ "$3" = "--force" ] && FORCE=1
fi
[ -z "$TITLE" ] && { printf '{"ok":false,"msg":"缺少标题"}'; exit 2; }

if [ "$ENABLED" != 1 ]; then printf '{"ok":false,"msg":"通知未启用"}'; exit 0; fi
if [ -z "$TOKEN" ]; then printf '{"ok":false,"msg":"未配置 TOKEN"}'; exit 0; fi

# 同标题节流：避免 NAS 反复失败刷屏
now=$(date +%s)
if [ -f "$STATE" ] && [ "$FORCE" = 0 ]; then
  sig=$(sed -n '1p' "$STATE"); ts=$(sed -n '2p' "$STATE")
  if [ "$sig" = "$TITLE" ] && [ -n "$ts" ] && [ $((now - ts)) -lt "$MIN_INTERVAL" ]; then
    log "SKIP title=$TITLE 距上次 $((now - ts))s 小于 $MIN_INTERVAL s"
    printf '{"ok":false,"msg":"已节流","last":%s}' "$((now - ts))"
    exit 0
  fi
fi

out=$(send "$TITLE" "$BODY")
if resp_ok "$PROVIDER" "$out"; then
  printf '%s\n%s\n' "$TITLE" "$now" > "$STATE"
  if [ "$DAILY" = 1 ]; then
    printf '%s %s\n' "$(date '+%F %T')" "$(printf '%s' "$BODY" | head -1)" > /data/monitor/notify.daily.state
  fi
fi
log "SEND title=$TITLE provider=$PROVIDER resp=$out"
if resp_ok "$PROVIDER" "$out"; then
  printf '{"ok":true,"provider":"%s","resp":"%s"}' "$PROVIDER" "$(printf '%s' "$out" | tr -d '\n' | sed 's/"/\\"/g')"
  exit 0
else
  printf '{"ok":false,"provider":"%s","msg":"服务商拒绝或未送达","resp":"%s"}' "$PROVIDER" "$(printf '%s' "$out" | tr -d '\n' | sed 's/"/\\"/g')"
  exit 1
fi
