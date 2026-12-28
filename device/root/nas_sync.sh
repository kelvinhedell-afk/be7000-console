#!/bin/sh
# BE7000 Console · 备份同步到 NAS（WebDAV 优先，FTP 回落）
# 用法:
#   nas_sync.sh <set目录|latest> [--transport webdav|ftp|auto] [--keep 0|1]
#   nas_sync.sh --status | --test | --list
# 远端布局: <根>/be7000/<set名>/{payload/,restore/,manifest.txt,...}
#           <根>/be7000/latest.txt 、 <根>/be7000/<set名>/UPLOAD.OK
# 校验: 每文件上传后比对大小；<=16MB 的再下载算 md5；全部通过才写 UPLOAD.OK
# 保留: 远端只留 KEEP_DAILY 个日备 + KEEP_WEEKLY 个周备（周备名以 -w 结尾）
set -u
CONF=${NAS_CONF:-/data/monitor/nas.conf}
BUNDLE=$(readlink -f "$0")
SELF_DIR=$(dirname "$BUNDLE")
NAS_LOG_DEFAULT=/tmp/nas-sync.log
NAS_LOG=${NAS_LOG:-$NAS_LOG_DEFAULT}
BK_ROOT=${BACKUPS_DIR:-@USB@/backups}
[ -d "$BK_ROOT" ] || for _d in /mnt/usb-*; do [ -d "$_d/backups" ] && BK_ROOT="$_d/backups" && break; done

jesc() { printf '%s' "$1" | tr '\n\r\t' '   ' | sed 's/\\/\\\\/g; s/"/\\"/g'; }

say() { echo "[$(date '+%H:%M:%S')] $*"; echo "[$(date '+%F %T')] $*" >> "$NAS_LOG"; }
NOTIFY_BIN=${NOTIFY_BIN:-/data/monitor/notify.sh}
notify() {
  [ -f "$NOTIFY_BIN" ] || return 0
  sh "$NOTIFY_BIN" "$1" "$2" >/dev/null 2>&1 || true
}
die() {
  say "FAIL: $*"
  notify "NAS 备份同步失败" "$* （$(date '+%F %T')）"
  # 记下失败状态，下一次成功同步才能识别「由失败转正常」并发出恢复通知
  _m=$(jesc "$*")
  [ -n "${STATE_FILE:-}" ] && printf '{"ok":false,"msg":"%s","at":"%s"}\n' "$_m" "$(date '+%F %T')" > "$STATE_FILE" 2>/dev/null
  [ -n "${STATE_FILE:-}" ] && [ "$STATE_FILE" != "$BK_ROOT/nas.state" ] && printf '{"ok":false,"msg":"%s","at":"%s"}\n' "$_m" "$(date '+%F %T')" > "$BK_ROOT/nas.state" 2>/dev/null
  printf '{"ok":false,"msg":"%s"}\n' "$_m"
  exit 1
}

load_conf() {
  [ -f "$CONF" ] || die "缺少配置 $CONF"
  . "$CONF"
  ENABLED=${ENABLED:-0}
  TYPE=${TYPE:-both}
  DAV_BASE=${DAV_BASE:-}
  DAV_USER=${DAV_USER:-}
  DAV_PASS=${DAV_PASS:-}
  FTP_HOST=${FTP_HOST:-}
  FTP_PORT=${FTP_PORT:-21}
  FTP_DIR=${FTP_DIR:-/}
  FTP_USER=${FTP_USER:-$DAV_USER}
  FTP_PASS=${FTP_PASS:-$DAV_PASS}
  KEEP_DAILY=${KEEP_DAILY:-14}
  KEEP_WEEKLY=${KEEP_WEEKLY:-4}
  PUSH=${PUSH:-all}
  REMOTE_ROOT=${REMOTE_ROOT:-be7000}
  [ "$ENABLED" = "1" ] || die "NAS 备份未启用（$CONF 的 ENABLED）"
}

# ---------------- WebDAV ----------------
dav_probe() {
  local c
  c=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 8 --max-time 25 -u "$DAV_USER:$DAV_PASS" -X PROPFIND -H 'Depth: 0' "$DAV_BASE/" 2>/dev/null)
  [ "$c" = "207" ] || [ "$c" = "200" ]
}
dav_mkcol() {
  local c
  c=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 10 --max-time 60 -u "$DAV_USER:$DAV_PASS" -X MKCOL "$DAV_BASE/$1")
  case "$c" in 201|200|405) return 0;; *) say "MKCOL $1 -> $c"; return 1;; esac
}
dav_put() { curl -sS --fail --connect-timeout 10 --max-time 3600 -u "$DAV_USER:$DAV_PASS" -T "$1" "$DAV_BASE/$2" 2>&1; }
dav_get() { curl -sS --fail --connect-timeout 10 --max-time 600 -u "$DAV_USER:$DAV_PASS" "$DAV_BASE/$1"; }
dav_size() { curl -sI --connect-timeout 10 --max-time 60 -u "$DAV_USER:$DAV_PASS" "$DAV_BASE/$1" | tr -d '\r' | awk 'tolower($1)=="content-length:"{print $2; exit}'; }
dav_del() { local c; c=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 10 --max-time 180 -u "$DAV_USER:$DAV_PASS" -X DELETE "$DAV_BASE/$1"); say "DELETE $1 -> $c"; }
dav_list() {
  curl -s --connect-timeout 10 --max-time 90 -u "$DAV_USER:$DAV_PASS" -X PROPFIND -H 'Depth: 1' "$DAV_BASE/$1" \
    | tr '<' '\n' | sed -n 's#^[^>]*href>.*'"$REMOTE_ROOT"'/\(.*\)$#\1#p' | sed 's#/$##'
}

# ---------------- FTP（curl，可自动建目录）----------------
ftp_url() { echo "ftp://$FTP_HOST:$FTP_PORT${FTP_DIR%/}/$1"; }
ftp_put() { curl -sS --fail --connect-timeout 10 --max-time 3600 -u "$FTP_USER:$FTP_PASS" --ftp-create-dirs -T "$1" "$(ftp_url "$2")" 2>&1; }
ftp_get() { curl -sS --fail --connect-timeout 10 --max-time 600 -u "$FTP_USER:$FTP_PASS" "$(ftp_url "$1")" 2>&1; }
ftp_download_size() { curl -s -o /dev/null -w '%{size_download}' --connect-timeout 10 --max-time 1800 -u "$FTP_USER:$FTP_PASS" "$(ftp_url "$1") 2>/dev/null"; }
ftp_del_file() { curl -s -o /dev/null --connect-timeout 10 --max-time 60 -u "$FTP_USER:$FTP_PASS" -Q "DELE ${FTP_DIR%/}/$1" "ftp://$FTP_HOST:$FTP_PORT/" 2>/dev/null; }
ftp_list() {
  curl -s --connect-timeout 10 --max-time 90 -u "$FTP_USER:$FTP_PASS" --list-only "$(ftp_url "$1/")" 2>/dev/null
}
ftp_probe() { curl -s -o /dev/null --connect-timeout 8 --max-time 25 -u "$FTP_USER:$FTP_PASS" --list-only "$(ftp_url '.')" >/dev/null 2>&1 ; }

# ---------------- 状态 ----------------
STATE_FILE=$BK_ROOT/nas.state
write_state() {
  echo "$1" > "$STATE_FILE"
  [ -n "${SET:-}" ] && [ -d "$SET" ] && echo "$1" > "$SET/nas.state" 2>/dev/null
}
status_json() { if [ -s "$STATE_FILE" ]; then cat "$STATE_FILE"; echo; else echo '{"ok":true,"never":true}'; fi }

# ---------------- 单文件上传+校验 ----------------
# NAS 不按 UTF-8 解码百分号编码，中文名会被存成 %E6.. 字符串 → 远端统一用 ASCII 名
remote_name() {
  case "$1" in
    恢复说明.txt) echo "RESTORE-README.txt" ;;
    restore/恢复说明.txt) echo "restore/RESTORE-README.txt" ;;
    *) echo "$1" ;;
  esac
}
FAIL_N=0
one_file() { # $1=相对路径（在 set 内），远端名走 remote_name
  local rel="$1" rn size sz md5l md5r
  rn=$(remote_name "$rel")
  size=$(wc -c < "$SET/$rel" | tr -d ' ')
  if [ "$TRANSPORT" = "webdav" ]; then
    dav_put "$SET/$rel" "$R/$rn" >"${TMPD:-/tmp}/up.err" 2>&1 || { say "PUT 失败 $rel: $(cat "${TMPD:-/tmp}/up.err")"; FAIL_N=$((FAIL_N+1)); return 1; }
    sz=$(dav_size "$R/$rn")
    if [ "$sz" != "$size" ]; then say "大小不符 $rel: 本地 $size 远端 ${sz:-?}"; FAIL_N=$((FAIL_N+1)); return 1; fi
    if [ "$size" -le 16777216 ]; then
      md5l=$(md5sum < "$SET/$rel" | awk '{print $1}')
      md5r=$(dav_get "$R/$rn" | md5sum | awk '{print $1}')
      [ "$md5l" = "$md5r" ] || { say "md5 不符 $rel"; FAIL_N=$((FAIL_N+1)); return 1; }
    fi
  else
    ftp_put "$SET/$rel" "$R/$rn" >"${TMPD:-/tmp}/up.err" 2>&1 || { say "FTP 上传失败 $rel: $(cat "${TMPD:-/tmp}/up.err")"; FAIL_N=$((FAIL_N+1)); return 1; }
    if [ "$size" -le 16777216 ]; then
      md5l=$(md5sum < "$SET/$rel" | awk '{print $1}')
      md5r=$(ftp_get "$R/$rn" | md5sum | awk '{print $1}')
      [ "$md5l" = "$md5r" ] || { say "FTP md5 不符 $rel"; FAIL_N=$((FAIL_N+1)); return 1; }
    else
      sz=$(ftp_download_size "$R/$rn")
      [ "$sz" = "$size" ] || { say "FTP 大小不符 $rel: $size vs ${sz:-0}"; FAIL_N=$((FAIL_N+1)); return 1; }
    fi
  fi
  UP_BYTES=$((UP_BYTES + size)); UP_N=$((UP_N + 1))
}

# ---------------- 同步一套 ----------------
do_sync() {
  SET=$(readlink -f "$1" 2>/dev/null)
  [ -d "$SET/payload" ] || die "不是备份集: $1"
  SETN=$(basename "$SET")
  # 导入历史备份集时 SET 在 $BK/imported/up-xxx/set-xxx 下，状态仍写回主备份目录
  case "$SET" in */imported/*) BK=$(printf '%s' "$SET" | sed 's#/imported/.*##');; *) BK=$(dirname "$SET");; esac
  [ -d "$BK" ] || BK=$(dirname "$SET")
  TMPD="$BK/.nas-tmp.$$"
  mkdir -p "$TMPD" 2>/dev/null && trap 'rm -rf "$TMPD"' EXIT || TMPD=/tmp
  rm -f "$BK"/.nas-pack-*.tgz 2>/dev/null
  STATE_FILE="$BK/nas.state"; [ "${NAS_LOG}" = "$NAS_LOG_DEFAULT" ] && NAS_LOG="$BK/nas.log"
  PREV_OK=0; [ -f "$STATE_FILE" ] && grep -q '"ok":true' "$STATE_FILE" 2>/dev/null && PREV_OK=1
  [ "$PUSH" = "weekly" ] && case "$SETN" in *-w) :;; *) say "PUSH=weekly，跳过日备 $SETN"; return 0;; esac
  R="$REMOTE_ROOT/$SETN"; UP_BYTES=0; UP_N=0; T0=$(date +%s)
  if [ "$TRANSPORT" = "auto" ]; then
    if [ "$TYPE" = "ftp" ]; then TRANSPORT=ftp
    elif [ "$TYPE" = "webdav" ]; then dav_probe || die "WebDAV 不可达（$DAV_BASE）"; TRANSPORT=webdav
    else
      if dav_probe; then TRANSPORT=webdav; else TRANSPORT=ftp; say "WebDAV 不可达 -> 回落 FTP"; fi
    fi
  fi
  say "开始 $SETN -> $TRANSPORT ($R)"
  if [ "$TRANSPORT" = "webdav" ]; then
    dav_mkcol "$REMOTE_ROOT" || die "无法创建 $REMOTE_ROOT"
    dav_mkcol "$R" || die "无法创建 $R"
    dav_mkcol "$R/payload" || die "无法创建 $R/payload"
    dav_mkcol "$R/restore" || die "无法创建 $R/restore"
    for f in manifest.txt meta.json cron.lines verify.txt verify.json 恢复说明.txt; do
      [ -f "$SET/$f" ] && one_file "$f"
    done
    for f in "$SET"/payload/*.tar.gz; do [ -f "$f" ] && one_file "payload/$(basename "$f")"; done
    for f in "$SET"/restore/*; do [ -f "$f" ] && one_file "restore/$(basename "$f")"; done
  else
    for f in manifest.txt meta.json cron.lines verify.txt verify.json 恢复说明.txt; do
      [ -f "$SET/$f" ] && one_file "$f"
    done
    for f in "$SET"/payload/*.tar.gz; do [ -f "$f" ] && one_file "payload/$(basename "$f")"; done
    for f in "$SET"/restore/*; do [ -f "$f" ] && one_file "restore/$(basename "$f")"; done
  fi
  DUR=$(($(date +%s) - T0))
  if [ "$FAIL_N" -gt 0 ]; then
    say "同步不完整：$UP_N 成功 / $FAIL_N 失败"
    notify "NAS 备份同步失败" "$SETN 经 $TRANSPORT 推送，成功 $UP_N / 失败 $FAIL_N。请检查飞牛 NAS 是否在线、磁盘是否写满。（$(date '+%F %T')）"
    write_state "{\"ok\":false,\"set\":\"$SETN\",\"transport\":\"$TRANSPORT\",\"files\":$UP_N,\"fail\":$FAIL_N,\"bytes\":$UP_BYTES,\"dur\":$DUR,\"at\":\"$(date '+%F %T')\"}"
    printf '%s\t%s\t%s\t%s\t%s\n' "$SETN" "$TRANSPORT" "$UP_BYTES" "$(date '+%F %T')" "partial($FAIL_N)" >> "$BK/nas-state.tsv" 2>/dev/null || true
    return 1
  fi
  # 可选：再传一个整包 <set>.tar.gz，方便"从 NAS 一键拉回来恢复"
  # 注意：整包约 180 MB，写到 U 盘临时文件而不是 /tmp（tmpfs，避免吃满内存）
  PACKINFO=""
  PK=""
  if [ "${PACK_TAR:-0}" = "1" ]; then
    PK="packs/$SETN.tar.gz"
    say "打包整包 ${SETN}.tar.gz ..."
    local_tgz="$BK/.nas-pack-$$.tgz"
    if tar -czf "$local_tgz" -C "$BK" "$SETN" 2>/dev/null; then
      psz=$(wc -c < "$local_tgz" | tr -d ' ')
      if [ "$TRANSPORT" = "webdav" ]; then
        dav_mkcol "$REMOTE_ROOT/packs" >/dev/null 2>&1
        if dav_put "$local_tgz" "$REMOTE_ROOT/$PK" >"$TMPD/up.err" 2>&1; then
          got=$(dav_size "$REMOTE_ROOT/$PK")
          if [ "$got" = "$psz" ]; then say "整包已上传（$psz B）"; else say "整包大小不符 ${got:-?} vs $psz"; FAIL_N=$((FAIL_N+1)); fi
        else say "整包上传失败: $(cat "$TMPD/up.err")"; FAIL_N=$((FAIL_N+1)); fi
      else
        if ftp_put "$local_tgz" "$REMOTE_ROOT/$PK" >"$TMPD/up.err" 2>&1; then
          got=$(ftp_download_size "$REMOTE_ROOT/$PK")
          if [ "$got" = "$psz" ]; then say "整包已上传（$psz B）"; else say "整包大小不符 ${got:-?} vs $psz"; FAIL_N=$((FAIL_N+1)); fi
        else say "整包上传失败: $(cat "$TMPD/up.err")"; FAIL_N=$((FAIL_N+1)); fi
      fi
      if [ "$FAIL_N" -eq 0 ]; then
        PACKINFO="pack=$PK
pack_bytes=$psz"
        UP_BYTES=$((UP_BYTES + psz))
      else
        PK=""
      fi
    else
      say "整包打包失败（U 盘剩余空间不足）"
      PK=""
      FAIL_N=$((FAIL_N + 1))
    fi
    rm -f "$local_tgz"
  fi

  if [ "$FAIL_N" -gt 0 ]; then
    say "同步不完整：$UP_N 文件 + ${PACKINFO:+整包} / $FAIL_N 失败"
    notify "NAS 备份同步失败" "$SETN 经 $TRANSPORT 推送，成功 $UP_N 文件 / 失败 $FAIL_N。请检查飞牛 NAS 是否在线、磁盘是否写满。（$(date '+%F %T')）"
    write_state "{\"ok\":false,\"set\":\"$SETN\",\"transport\":\"$TRANSPORT\",\"files\":$UP_N,\"fail\":$FAIL_N,\"bytes\":$UP_BYTES,\"dur\":$DUR,\"at\":\"$(date '+%F %T')\"}"
    printf '%s\t%s\t%s\t%s\t%s\n' "$SETN" "$TRANSPORT" "$UP_BYTES" "$(date '+%F %T')" "partial($FAIL_N)" >> "$BK/nas-state.tsv" 2>/dev/null || true
    return 1
  fi
  {
    printf 'set=%s\ntransport=%s\nfiles=%s\nbytes=%s\nat=%s\ndur=%ss\nverify=size+md5(<=16MB)\n' \
      "$SETN" "$TRANSPORT" "$UP_N" "$UP_BYTES" "$(date '+%F %T')" "$DUR"
    printf 'note=若 FTP 中文文件名乱码，请直接用 restore/ 下文件或整包 packs/*.tar.gz\n'
    [ -n "$PACKINFO" ] && printf '%s\n' "$PACKINFO"
  } > "$TMPD/upload.ok"
  printf '%s\n' "$SETN" > "$TMPD/latest.txt"
  if [ "$TRANSPORT" = "webdav" ]; then
    dav_put "$TMPD/upload.ok" "$R/UPLOAD.OK" >/dev/null 2>&1 || say "UPLOAD.OK 写入失败"
    dav_put "$TMPD/latest.txt" "$REMOTE_ROOT/latest.txt" >/dev/null 2>&1 || say "latest.txt 更新失败"
  else
    ftp_put "$TMPD/upload.ok" "$R/UPLOAD.OK" >/dev/null 2>&1 || say "UPLOAD.OK 写入失败"
    ftp_put "$TMPD/latest.txt" "$REMOTE_ROOT/latest.txt" >/dev/null 2>&1 || true
  fi
  say "完成 $SETN：$UP_N 个文件 / $UP_BYTES B / ${DUR}s"
  if [ "$PREV_OK" = 0 ] && [ "${NOTIFY_RECOVER:-1}" = "1" ]; then
    notify "NAS 同步已恢复" "$SETN 已完整推送（$UP_N 个文件 / $UP_BYTES B / 通道 $TRANSPORT）。（$(date '+%F %T')）"
  fi
  write_state "{\"ok\":true,\"set\":\"$SETN\",\"transport\":\"$TRANSPORT\",\"files\":$UP_N,\"bytes\":$UP_BYTES,\"dur\":$DUR,\"at\":\"$(date '+%F %T')\",\"pack\":\"${PK:-}\"}"
  printf '%s\t%s\t%s\t%s\t%s\n' "$SETN" "$TRANSPORT" "$UP_BYTES" "$(date '+%F %T')" "ok" >> "$BK/nas-state.tsv" 2>/dev/null || true
  return 0
}

# ---------------- 远端保留 ----------------
prune_remote() {
  local list daily weekly nd nw
  if [ "$TRANSPORT" = "webdav" ]; then
    list=$(dav_list "$REMOTE_ROOT" | grep '^set-' | sort)
    # 只把带 UPLOAD.OK 的完整集计入配额，防止半截失败上传挤掉最老的好备份
    oklist=""
    for s in $list; do
      c=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 6 --max-time 20 -u "$DAV_USER:$DAV_PASS" -I "$DAV_BASE/$REMOTE_ROOT/$s/UPLOAD.OK" 2>/dev/null)
      [ "$c" = "200" ] && oklist="$oklist $s"
    done
    list=$(printf '%s\n' $oklist | sed '/^$/d')
    daily=$(echo "$list" | grep -v -- '-w$'); weekly=$(echo "$list" | grep -- '-w$')
    nd=$(echo "$daily" | grep -c .); nw=$(echo "$weekly" | grep -c .)
    if [ "$nd" -gt "$KEEP_DAILY" ]; then
      echo "$daily" | head -n $((nd - KEEP_DAILY)) | while read -r s; do [ -n "$s" ] && dav_del "$REMOTE_ROOT/$s"; done
    fi
    if [ "$nw" -gt "$KEEP_WEEKLY" ]; then
      echo "$weekly" | head -n $((nw - KEEP_WEEKLY)) | while read -r s; do [ -n "$s" ] && dav_del "$REMOTE_ROOT/$s"; done
    fi
    [ "$nd" -gt "$KEEP_DAILY" ] && kd=$KEEP_DAILY || kd=$nd
    [ "$nw" -gt "$KEEP_WEEKLY" ] && kw=$KEEP_WEEKLY || kw=$nw
    say "远端保留: 日备 $kd/$KEEP_DAILY 周备 $kw/$KEEP_WEEKLY（完整集）"
    # 整包也按数量保留（默认 6 个）
    pl=$(dav_list "$REMOTE_ROOT/packs" 2>/dev/null | grep '\.tar\.gz$' | sed 's#^packs/##; s#\.tar\.gz$##' | sort)
    pn=$(echo "$pl" | grep -c .)
    kp=${KEEP_PACKS:-6}
    if [ "$pn" -gt "$kp" ]; then
      echo "$pl" | head -n $((pn - kp)) | while read -r s; do [ -n "$s" ] && dav_del "$REMOTE_ROOT/packs/$s.tar.gz"; done
      say "远端整包: $pn/$kp"
    fi
  else
    say "FTP 模式只清理文件级旧套（目录需手工清）"
  fi
}

# ---------------- 入口 ----------------
load_conf
TRANSPORT=auto; KEEP_FLAG=1
case "${1:-}" in
  --status) status_json; exit 0;;
  --list)
    TRANSPORT=webdav; dav_list "$REMOTE_ROOT" | sort; exit 0;;
  --test)
    echo "webdav: $(dav_probe && echo OK || echo FAIL)  $DAV_BASE"
    echo "ftp:    $(ftp_probe && echo OK || echo FAIL)  $FTP_HOST:$FTP_PORT$FTP_DIR"
    exit 0;;
  ""|-*) die "用法: nas_sync.sh <set目录>|--status|--test|--list";;
esac
SETARG="$1"; shift || true
while [ $# -gt 0 ]; do
  case "$1" in
    --transport) [ $# -ge 2 ] || die "--transport 缺少参数（webdav/ftp/auto）"; TRANSPORT="$2"; shift 2;;
    --keep) [ $# -ge 2 ] || die "--keep 缺少参数（0/1）"; KEEP_FLAG="$2"; shift 2;;
    *) shift;;
  esac
done
if [ "$SETARG" = "latest" ]; then
  SETARG=$(readlink -f "$BK_ROOT/latest" 2>/dev/null)
  [ -d "$SETARG" ] || die "找不到 latest（$BK_ROOT/latest）"
elif [ ! -d "$SETARG" ] && [ -d "$BK_ROOT/$SETARG" ]; then
  SETARG="$BK_ROOT/$SETARG"
fi
# 并发互斥：与 cron/手动/ensure 重试同时跑时，只有一个真正执行；锁文件在 /tmp 仅 0 字节
(
  exec 9>/tmp/.nas-sync.lock
  if command -v flock >/dev/null 2>&1 && ! flock -n 9; then
    echo '{"ok":false,"busy":true,"msg":"已有 NAS 同步任务在运行"}'
    exit 0
  fi
  do_sync "$SETARG" || exit 1
  [ "$KEEP_FLAG" = "1" ] && prune_remote
  echo "{\"ok\":true,\"set\":\"$SETN\",\"transport\":\"$TRANSPORT\",\"files\":$UP_N,\"bytes\":$UP_BYTES,\"dur\":${DUR:-0}}"
)
