#!/bin/sh
# iconfix.sh — 按「精确包名/严格同名」重拉并核对特征库图标（绝不拿推广位/子串首条替换）
# 用法:
#   iconfix.sh --restart        清空进度游标，重新全量核对
#   iconfix.sh --batch N        本次最多处理 N 个尚未核对的图标（供 CGI / 定时小批量调用）
#   iconfix.sh --all            后台顺序跑完全部待核对图标（等价于循环 --batch）
# 说明:
#   - manual 来源图标永不覆盖；
#   - 覆盖前若新图标下载失败或格式校验不通过，旧图标原样保留；
#   - 首次运行前把现有 icons 目录打包备份到 U 盘（可回滚）。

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
mkdir -p "$STATEDIR"
touch "$DONE"

if [ "$1" = "--restart" ]; then
  rm -f "$DONE"
  # 重开一轮时归档旧日志，避免 changed/same/fail 统计累加历史轮次
  if [ -f "$LOG" ]; then mv -f "$LOG" "$LOG.bak" 2>/dev/null; fi
  : > "$LOG"
  shift
  # 立即重置进度显示（不用等第一批跑完页面还停在上一轮的 336/336）
  qt=0
  [ -f "$APPS" ] && qt=$(cat "$APPS" "$CUSTOM" 2>/dev/null | awk -F'|' '$1!="" && !s[$1]++{c++} END{print c+0}')
  printf '{"running":false,"done":0,"total":%s,"changed":0,"same":0,"fail":0}\n' "$qt" > "$STATEDIR/progress.json"
fi

build_queue() {
  cat "$APPS" "$CUSTOM" 2>/dev/null | awk -F'|' '$1!="" && !seen[$1]++ { print $1 }' > "$QUEUE.tmp.$$"
  mv -f "$QUEUE.tmp.$$" "$QUEUE"
}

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
  w_done=$(wc -l < "$DONE" 2>/dev/null || echo 0)
  w_total=$(wc -l < "$QUEUE" 2>/dev/null || echo 0)
  w_run=false; [ "$1" = "running" ] && w_run=true
  w_c=$(awk -F'\t' '$3=="CHANGED"{c++} END{print c+0}' "$LOG" 2>/dev/null)
  w_s=$(awk -F'\t' '$3=="SAME"{c++} END{print c+0}' "$LOG" 2>/dev/null)
  w_f=$(awk -F'\t' '$3=="FAIL"{c++} END{print c+0}' "$LOG" 2>/dev/null)
  printf '{"running":%s,"done":%s,"total":%s,"changed":%s,"same":%s,"fail":%s}\n' \
    "$w_run" "$w_done" "$w_total" "$w_c" "$w_s" "$w_f" > "$STATEDIR/progress.json"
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
  oldmd5="-"
  [ -f "$ICONS/$id.png" ] && oldmd5=$(md5sum "$ICONS/$id.png" 2>/dev/null | cut -d' ' -f1)
  res=$(/data/monitor/ifetch.sh "$id" force 2>/dev/null)
  rc=$?
  if [ "$rc" -ne 0 ] && [ -f "$ICONS/$id.png" ]; then
    # 若残留旧图是已知通用占位图（默认地球/商店空图标），删掉假图标以免冒充真实图标
    om=$(md5sum "$ICONS/$id.png" 2>/dev/null | cut -d' ' -f1)
    case "$om" in
      b8a0bf372c762e966cc99ede8682bc71|95ac6da14da2b32a759491d0197c8181)
        rm -f "$ICONS/$id.png"
        ;;
    esac
  fi
  newmd5="-"
  [ -f "$ICONS/$id.png" ] && newmd5=$(md5sum "$ICONS/$id.png" 2>/dev/null | cut -d' ' -f1)
  st="FAIL"
  [ "$rc" -eq 0 ] && { [ "$oldmd5" = "$newmd5" ] && st="SAME" || st="CHANGED"; }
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
  echo "=== iconfix all start $(date '+%F %T') ===" >> "$LOG"
  total=$(wc -l < "$QUEUE")
  write_progress running
  while :; do
    batch=$(next_batch 15)
    [ -z "$batch" ] && break
    for id in $batch; do run_one "$id"; done
    write_progress running
  done
  write_progress done
  rmdir "$LOCKD" 2>/dev/null
  echo "=== iconfix all done $(date '+%F %T') total=$total processed=$(wc -l < "$DONE") ===" >> "$LOG"
  echo "done total=$total processed=$(wc -l < "$DONE")"
  exit 0
fi

done_n=0
batch=$(next_batch "$LIM")
for id in $batch; do run_one "$id"; done_n=$((done_n + 1)); done

# 统计剩余（非 manual 且未进 DONE）
remaining=$(awk -v donef="$DONE" -v srcf="$SRC" '
  BEGIN {
    while ((getline line < srcf) > 0) {
      p = index(line, "|")
      if (p > 1 && substr(line, p + 1) == "manual") manual[substr(line, 1, p - 1)] = 1
    }
    close(srcf)
    while ((getline line < donef) > 0) if (line != "") done[line] = 1
    close(donef)
  }
  $1 != "" && !($1 in done) && !($1 in manual) { c++ }
  END { print c + 0 }
' FS='|' "$QUEUE")

# 当前仍被特征库引用的图标里，有效文件个数与总条目数
total=$(awk -F'|' '$1!="" && !seen[$1]++{c++} END{print c+0}' "$APPS" "$CUSTOM")
have=0
for id in $(awk -F'|' '$1!="" && !seen[$1]++{print $1}' "$APPS" "$CUSTOM"); do
  [ -s "$ICONS/$id.png" ] && have=$((have + 1))
done

printf '{"ok":true,"updated":%s,"remaining":%s,"have":%s,"total":%s}\n' "$done_n" "$remaining" "$have" "$total"
