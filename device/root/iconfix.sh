#!/bin/sh
# iconfix.sh — 核对/补齐特征库图标（覆盖 cards 含 apps + custom + app_domains.tsv 的 @app 服务卡）
# 用法:
#   iconfix.sh --restart [--missing]  清空进度游标并初始化进度显示
#   iconfix.sh --batch N [--missing]  本次最多处理 N 个尚未处理的图标
#   iconfix.sh --all [--missing]      后台顺序跑完队列（加 --missing 则只补缺，绝不重抓已有好图）
# 说明:
#   - manual 来源图标永不覆盖；
#   - --missing（补缺模式）只处理「当前无有效图标文件」的卡，且调用 ifetch.sh 时不带 force；
#   - 覆盖前若新图标下载失败或格式校验不通过，旧图标原样保留。

MON=/data/monitor
APPS=$MON/apps.tsv
CUSTOM=$MON/custom-apps.tsv
ICONS=$MON/www/icons
SRC=$MON/icons_src.tsv
STATEDIR=$MON/iconfix
DONE=$STATEDIR/done.txt
QUEUE=$STATEDIR/queue.txt
LOG=$MON/iconfix.log
BKFLAG=$STATEDIR/.icon_bk_done
MISSING=0
ARGS=""
for a in "$@"; do
  if [ "$a" = "--missing" ]; then MISSING=1; else ARGS="$ARGS $a"; fi
done
set -- $ARGS

mkdir -p "$STATEDIR"
touch "$DONE"

build_queue() {
  sh "$MON/icon_ids.sh" > "$QUEUE.tmp.$$"
  if [ "$MISSING" = "1" ]; then
    : > "$DONE.miss.$$"
    while read -r qid; do
      [ -z "$qid" ] && continue
      sz=$(wc -c < "$ICONS/$qid.png" 2>/dev/null || echo 0)
      if [ "$sz" -gt 40 ]; then echo "$qid" >> "$DONE.miss.$$"; else echo "$qid"; fi
    done < "$QUEUE.tmp.$$" > "$QUEUE.out.$$"
    wq_cnt=$(wc -l < "$QUEUE.out.$$" 2>/dev/null || echo 0)
    echo "$wq_cnt" > "$STATEDIR/miss0"
    cat "$DONE" >> "$DONE.miss.$$" 2>/dev/null
    awk '$1!="" && !s[$1]++' "$DONE.miss.$$" > "$DONE.n.$$"
    mv -f "$DONE.n.$$" "$DONE"
    mv -f "$QUEUE.out.$$" "$QUEUE.tmp.$$"
    rm -f "$DONE.miss.$$"
  fi
  mv -f "$QUEUE.tmp.$$" "$QUEUE"
}

if [ "$1" = "--restart" ]; then
  rm -f "$DONE" "$STATEDIR/miss0"
  if [ -f "$LOG" ]; then mv -f "$LOG" "$LOG.bak" 2>/dev/null; fi
  : > "$LOG"
  shift
  qt=$(sh "$MON/icon_ids.sh" 2>/dev/null | wc -l)
  printf '{"running":false,"done":0,"total":%s,"changed":0,"same":0,"fail":0}\n' "$qt" > "$STATEDIR/progress.json"
  build_queue
fi

if [ ! -f "$BKFLAG" ] && [ -d "$ICONS" ]; then
  USB=""
  for d in /mnt/usb-*; do [ -d "$d" ] && { USB="$d"; break; }; done
  if [ -n "$USB" ]; then
    mkdir -p "$USB/backups" 2>/dev/null
    tar -czf "$USB/backups/icons-pre-verify-$(date +%Y%m%d-%H%M%S).tar.gz" -C "$MON/www" icons >/dev/null 2>&1
  fi
  date +%s > "$BKFLAG"
fi

build_queue

write_progress() {
  w_run=false; [ "$1" = "running" ] && w_run=true
  w_c=$(awk -F'\t' '$3=="CHANGED"{c++} END{print c+0}' "$LOG" 2>/dev/null)
  w_s=$(awk -F'\t' '$3=="SAME"{c++} END{print c+0}' "$LOG" 2>/dev/null)
  w_f=$(awk -F'\t' '$3=="FAIL"{c++} END{print c+0}' "$LOG" 2>/dev/null)
  w_processed=$(awk -F'\t' '$2!=""{if(!s[$2]++)c++} END{print c+0}' "$LOG" 2>/dev/null)
  if [ "$MISSING" = "1" ]; then
    w_done="$w_processed"
    w_full=$(cat "$STATEDIR/miss0" 2>/dev/null || echo 0)
  else
    w_done="$w_processed"
    w_full=$(sh "$MON/icon_ids.sh" 2>/dev/null | wc -l)
  fi
  case "$w_full" in ''|*[!0-9]*) w_full=0 ;; esac
  printf '{"running":%s,"done":%s,"total":%s,"changed":%s,"same":%s,"fail":%s}\n' \
    "$w_run" "$w_done" "$w_full" "$w_c" "$w_s" "$w_f" > "$STATEDIR/progress.json"
}

next_batch() {
  nlim="$1"
  awk -v donef="$DONE" -v srcf="$SRC" -v lim="$nlim" '
    BEGIN {
      while ((getline line < srcf) > 0) {
        p = index(line, "|")
        if (p > 1) { k = substr(line, 1, p - 1); if (substr(line, p + 1) == "manual") manual[k] = 1 }
      }
      close(srcf)
      while ((getline line < donef) > 0) { if (line != "") done[line] = 1 }
      close(donef)
    }
    $1 != "" && !($1 in done) && !($1 in manual) {
      print $1
      c++
      if (c >= lim) exit
    }
  ' FS='|' "$QUEUE"
}

run_one() {
  id="$1"
  # 补缺模式下若刚被别人补上图标，直接跳过，绝不覆盖
  if [ "$MISSING" = "1" ] && [ -f "$ICONS/$id.png" ] && [ "$(wc -c < "$ICONS/$id.png" 2>/dev/null || echo 0)" -gt 40 ]; then
    return 0
  fi
  oldmd5="-"
  [ -f "$ICONS/$id.png" ] && oldmd5=$(md5sum "$ICONS/$id.png" 2>/dev/null | cut -d' ' -f1)
  if [ "$MISSING" = "1" ]; then
    res=$(timeout -t 25 /data/monitor/ifetch.sh "$id" 2>/dev/null)
  else
    res=$(timeout -t 35 /data/monitor/ifetch.sh "$id" force 2>/dev/null)
  fi
  rc=$?
  if [ "$rc" -ne 0 ] && [ -f "$ICONS/$id.png" ]; then
    om=$(md5sum "$ICONS/$id.png" 2>/dev/null | cut -d' ' -f1)
    case "$om" in
      b8a0bf372c762e966cc99ede8682bc71|95ac6da14da2b32a759491d0197c8181|5415af037bee87454c6b18b243bfa8fb)
        rm -f "$ICONS/$id.png"
        ;;
    esac
  fi
  newmd5="-"
  [ -f "$ICONS/$id.png" ] && newmd5=$(md5sum "$ICONS/$id.png" 2>/dev/null | cut -d' ' -f1)
  st="FAIL"
  [ -n "$newmd5" ] && [ "$newmd5" != "-" ] && {
    if [ "$oldmd5" = "$newmd5" ]; then st="SAME"; else st="CHANGED"; fi
  }
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date '+%H:%M:%S')" "$id" "$st" "${res:-none}" "$oldmd5" "$newmd5" >> "$LOG"
  echo "$id" >> "$DONE"
}

MODE=${1:---batch}
LIM=${2:-10}
case "$LIM" in ''|*[!0-9]*) LIM=10 ;; esac

if [ "$MODE" = "--all" ]; then
  LOCKD=/tmp/.iconfix_all.lock
  if ! mkdir "$LOCKD" 2>/dev/null; then
    echo '{"ok":false,"msg":"iconfix already running"}'
    exit 0
  fi
  trap 'rmdir /tmp/.iconfix_all.lock 2>/dev/null' EXIT INT TERM
  echo "=== iconfix all start $(date '+%F %T') missing=$MISSING ===" >> "$LOG"
  write_progress running
  while :; do
    batch=$(next_batch 12)
    [ -z "$batch" ] && break
    for id in $batch; do run_one "$id"; done
    write_progress running
  done
  write_progress done
  rmdir "$LOCKD" 2>/dev/null
  echo "=== iconfix all done $(date '+%F %T') ===" >> "$LOG"
  echo "done"
  exit 0
fi

done_n=0
batch=$(next_batch "$LIM")
for id in $batch; do run_one "$id"; done_n=$((done_n + 1)); done
write_progress running

total=$(sh "$MON/icon_ids.sh" 2>/dev/null | wc -l)
remaining=0; have=0
for id in $(sh "$MON/icon_ids.sh"); do
  sz=$(wc -c < "$ICONS/$id.png" 2>/dev/null || echo 0)
  if [ "$sz" -gt 40 ]; then have=$((have + 1)); else remaining=$((remaining + 1)); fi
done
printf '{"ok":true,"updated":%s,"remaining":%s,"have":%s,"total":%s}\n' "$done_n" "$remaining" "$have" "$total"
