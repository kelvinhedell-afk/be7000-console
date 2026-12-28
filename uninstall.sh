#!/bin/sh
# ============================================================================
#  BE7000 Console 卸载脚本
#
#  做的事：
#   1. 从 /etc/crontabs/root 删掉本项目写入的计划任务
#   2. 从 /etc/rc.local 删掉开机启动那一行
#   3. 停掉 simple-docker 容器（可选，--keep-docker 保留）
#   4. 删掉 /data/monitor
#
#  不会动：你的备份（U 盘 backups/）、面板静态资源（U 盘 panel/）、
#          其他容器、ShellCrash、系统配置。
#
#  用法： sh uninstall.sh [--dry-run] [-y] [--keep-docker] [--keep-monitor]
# ============================================================================
set -u

MONITOR=/data/monitor
CRON=/etc/crontabs/root
RCLOCAL=/etc/rc.local
DRY=0
YES=0
KEEP_DOCKER=0
KEEP_MONITOR=0

say()  { printf '%s\n' "$*"; }
note() { printf '  %s\n' "$*"; }
warn() { printf '[警告] %s\n' "$*" >&2; }
die()  { printf '[错误] %s\n' "$*" >&2; exit 1; }
run() {
	if [ "$DRY" = 1 ]; then printf '  [dry-run] %s\n' "$*"; return 0; fi
	eval "$@"
}

while [ $# -gt 0 ]; do
	case "$1" in
		--dry-run) DRY=1; shift ;;
		-y|--yes) YES=1; shift ;;
		--keep-docker) KEEP_DOCKER=1; shift ;;
		--keep-monitor) KEEP_MONITOR=1; shift ;;
		-h|--help) sed -n '3,20p' "$0"; exit 0 ;;
		*) die "未知参数：$1" ;;
	esac
done

say "=============================================="
say " BE7000 Console 卸载程序"
say "=============================================="
say "将执行："
note "1) 删除 $CRON 里本项目写入的 15 条计划任务"
note "2) 删除 $RCLOCAL 里的开机启动行"
if [ "$KEEP_DOCKER" = 1 ]; then
	note "3) 保留 simple-docker 容器"
else
	note "3) 停止并删除 simple-docker 容器"
fi
if [ "$KEEP_MONITOR" = 1 ]; then
	note "4) 保留 $MONITOR"
else
	note "4) 删除 $MONITOR（脚本、前端、日志）"
fi
note "不动的：U 盘 backups/、panel/、其他容器、ShellCrash、系统配置"
say ""
if [ "$YES" != 1 ] && [ "$DRY" != 1 ]; then
	printf '确认卸载？[y/N] '
	read -r ans
	case "$ans" in y|Y|yes|YES) ;; *) die "已取消" ;; esac
fi

# 1. cron
say ""
say "[1/3] 清理计划任务 ..."
if [ -f "$CRON" ]; then
	if [ "$DRY" = 1 ]; then
		note "[dry-run] grep -v '$MONITOR/' $CRON"
	else
		cp "$CRON" "/tmp/crontab.bak.$$"
		grep -v "$MONITOR/" "$CRON" > "/tmp/crontab.new.$$" 2>/dev/null
		cat "/tmp/crontab.new.$$" > "$CRON"
		rm -f "/tmp/crontab.new.$$"
		note "已删除（原文件备份在 /tmp/crontab.bak.$$）"
		# 本机 BusyBox crond 收到 SIGHUP 会退出，绝不能用 kill -HUP
		/etc/init.d/cron restart >/dev/null 2>&1 || /etc/init.d/cron reload >/dev/null 2>&1
	fi
fi

# 2. rc.local
if [ -f "$RCLOCAL" ] && grep -qF "$MONITOR/start.sh" "$RCLOCAL" 2>/dev/null; then
	if [ "$DRY" = 1 ]; then
		note "[dry-run] 从 $RCLOCAL 删除 start.sh 行"
	else
		grep -vF "$MONITOR/start.sh" "$RCLOCAL" > "$RCLOCAL.new" && cat "$RCLOCAL.new" > "$RCLOCAL" && rm -f "$RCLOCAL.new"
		note "已清理 $RCLOCAL"
	fi
fi

# 3. docker 容器
if [ "$KEEP_DOCKER" != 1 ]; then
	DOCKER=""
	for d in /mnt/usb-*/mi_docker/docker-binaries/docker; do
		[ -x "$d" ] && DOCKER="$d" && break
	done
	[ -z "$DOCKER" ] && [ -x /usr/bin/docker ] && DOCKER=/usr/bin/docker
	if [ -n "$DOCKER" ] && "$DOCKER" ps -a --format '{{.Names}}' 2>/dev/null | grep -qx simple-docker; then
		run "'$DOCKER' rm -f simple-docker"
		note "已删除 simple-docker 容器"
	fi
fi

# 4. /data/monitor
if [ "$KEEP_MONITOR" != 1 ] && [ -d "$MONITOR" ]; then
	run "rm -rf '$MONITOR'"
	note "已删除 $MONITOR"
fi

say ""
say "卸载完成。U 盘上的备份与图标库都还在，重装时会被重新使用。"
