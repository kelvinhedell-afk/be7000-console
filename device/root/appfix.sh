#!/bin/sh
# appfix.sh — 特征库「适配进度」埋点（被 ifetch.sh / icon_auto.sh / appsearch 引入）
# 由主控脚本 `. /data/monitor/appfix.sh` 后调用：
#   af_live <id> <name> <cat> <store> <key>           当前进程正在适配（/tmp/appfix/p<pid>.live）
#   af_live_as <filekey> <id> <name> <cat> <store> <key>  指定文件名的 live（appimp 后台工人用 id_<id>）
#   af_log <result> <id> <name> <cat> <store> <key>  追加一条最近适配记录（保留最近 200 条）
#   af_done <result> <id> <name> <cat> <store> <key> 同上并清掉 p<pid>.live
# 字段：store=匹配商店（应用宝/Google Play/App Store/官网/人工），key=适配键（包名/应用名/域名/trackid/图标地址）

AF_DIR=/tmp/appfix
AF_LOG=/data/monitor/appfix_log.tsv
AF_MAX=200

af__clean() {
  printf '%s' "$1" | tr '|\t\r\n' '    '
}

af__write() { # filekey id name cat store key
  _fk=$1; shift
  mkdir -p "$AF_DIR" 2>/dev/null
  _lid=$(af__clean "$1"); _lnm=$(af__clean "$2"); _lcat=$(af__clean "$3"); _lst=$(af__clean "$4"); _lky=$(af__clean "$5")
  printf '%s|%s|%s|%s|%s|%s\n' "$(date +%s)" "$_lid" "$_lnm" "$_lcat" "$_lst" "$_lky" > "$AF_DIR/$_fk.live.t" 2>/dev/null || return 0
  mv -f "$AF_DIR/$_fk.live.t" "$AF_DIR/$_fk.live" 2>/dev/null || true
}

af_live() {
  af__write "p$$" "$1" "$2" "$3" "$4" "$5"
}

af_live_as() {
  _ak=$1; shift
  af__write "$_ak" "$1" "$2" "$3" "$4" "$5"
}

af_log() { # result id name cat store key
  _lr=$(af__clean "$1"); _lid=$(af__clean "$2"); _lnm=$(af__clean "$3"); _lcat=$(af__clean "$4"); _lst=$(af__clean "$5"); _lky=$(af__clean "$6")
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$_lid" "$_lnm" "$_lcat" "$_lst" "$_lky" "$_lr" >> "$AF_LOG" 2>/dev/null || return 0
  if [ "$(wc -l < "$AF_LOG" 2>/dev/null || echo 0)" -gt "$AF_MAX" ]; then
    tail -n "$AF_MAX" "$AF_LOG" > "$AF_LOG.t" 2>/dev/null && cat "$AF_LOG.t" > "$AF_LOG" 2>/dev/null
    rm -f "$AF_LOG.t" 2>/dev/null
  fi
}

af_done() {
  af_log "$@"
  rm -f "$AF_DIR/p$$.live" "$AF_DIR/p$$.live.t" 2>/dev/null || true
}
