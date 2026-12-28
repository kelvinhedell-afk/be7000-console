#!/bin/sh
# crond_guard.sh — crond 健康守卫（由 ensure.sh 强制调用，也由 cgi-auth.sh 在非 cron 通道节流调用）
# 为什么需要它：
#   1. 本机 BusyBox 1.25.1 crond 启动时解析到星期 7（如 ShellCrash 写的 "0 0 * * 7"）会直接报错退出：
#      "crond: user root: parse error at 7"（7 是第 7 条非注释任务序号，不是行号）。
#   2. 本机 BusyBox crond 收到 SIGHUP 会直接退出，不能用 kill -HUP 重载！
#   3. /etc/init.d/cron 默认没配 procd respawn，crond 一旦退出 procd 不会拉起；而 crond 一死，
#      cron 里的看门狗（ensure.sh）也再没机会运行。因此必须挂到非 cron 通道（CGI 请求）上兜底。
# 行为（稳态 < 5ms）：原子锁 + 30 秒节流 -> 清理 dow=7 -> 补 procd respawn -> 需要时 restart / start。
LOCK=/tmp/.crond_guard.lock
STAMP=/tmp/.crond_guard.stamp
FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

if ! mkdir "$LOCK" 2>/dev/null; then
  # 锁超过 60 秒未释放视为陈旧锁（例如持锁进程被 SIGKILL）
  now0=$(date +%s 2>/dev/null || echo 0)
  mt0=$(date -r "$LOCK" +%s 2>/dev/null || echo 0)
  if [ "$mt0" -gt 0 ] && [ $((now0 - mt0)) -gt 60 ]; then
    rmdir "$LOCK" 2>/dev/null
    mkdir "$LOCK" 2>/dev/null || exit 0
  else
    exit 0
  fi
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

now=$(date +%s 2>/dev/null || echo 0)
mt=$(date -r "$STAMP" +%s 2>/dev/null || echo 0)
if [ "$FORCE" = "0" ] && [ "$mt" -gt 0 ] && [ $((now - mt)) -ge 0 ] && [ $((now - mt)) -lt 30 ]; then
  exit 0
fi
printf '%s\n' "$now" > "$STAMP" 2>/dev/null

CRONTAB=${BE_CRON:-/etc/crontabs/root}
INITD=${BE_CRON_INIT:-/etc/init.d/cron}
restart=0

# 1) 星期 7 折叠为 0（周日），避免 crond 解析失败退出
if [ -f "$CRONTAB" ] && awk -F' ' '$0 !~ /^#/ && NF>=6 && $5=="7" { f=1 } END { exit !f }' "$CRONTAB" 2>/dev/null; then
  if awk -F' ' 'BEGIN{OFS=" "} $0 !~ /^#/ && NF>=6 && $5=="7" { $5="0" } { print }' "$CRONTAB" > /tmp/cg.cron.$$ 2>/dev/null; then
    cat /tmp/cg.cron.$$ > "$CRONTAB" && restart=1
  fi
  rm -f /tmp/cg.cron.$$
fi

# 2) 给 procd 的 cron 实例加 respawn（注意 /etc 是 ramfs，重启后由本脚本重新补回）
if [ -f "$INITD" ] && grep -q 'procd_set_param command' "$INITD" 2>/dev/null \
   && ! grep -q 'procd_set_param respawn' "$INITD" 2>/dev/null; then
  sed -i '/procd_set_param command/a procd_set_param respawn 3600 5 0' "$INITD" 2>/dev/null && restart=1
fi

# 3) 重载配置或拉起进程：一律走 /etc/init.d/cron restart，绝不用 kill -HUP（本机 SIGHUP 会杀掉 crond）
if [ "$restart" = "1" ] && [ -x "$INITD" ]; then
  "$INITD" restart >/dev/null 2>&1
elif ! pidof crond >/dev/null 2>&1 && ! ps w 2>/dev/null | grep -q '[c]rond'; then
  if [ -x "$INITD" ]; then
    "$INITD" start >/dev/null 2>&1
  fi
  sleep 1
  if ! pidof crond >/dev/null 2>&1 && ! ps w 2>/dev/null | grep -q '[c]rond'; then
    ( /usr/sbin/crond -f -c /etc/crontabs -l 9 >/dev/null 2>&1 & )
  fi
fi

exit 0
