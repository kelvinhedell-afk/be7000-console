#!/bin/sh
# ============================================================================
#  BE7000 Console 一键安装脚本
#
#  适用：小米路由器（BE7000 / BE6500 Pro 等）OpenWrt 18.06 + 原厂 Docker
#  用法：先把整个仓库放进路由器（U 盘或 /tmp），再执行
#          sh install.sh                 # 交互式，按提示确认
#          sh install.sh --dry-run       # 只打印计划，不改动任何东西
#          sh install.sh --usb /mnt/usb-xxxx --lan 192.168.31 -y
#
#  设计原则：
#   1. 只往这三处写：/data（持久分区）、/etc/crontabs/root（UBIFS 持久）、/etc/rc.local（ramfs，仅当次运行期有效）
#   2. 幂等：重复执行不会重复追加 cron、不会覆盖你已改过的 nas.conf / notify.conf
#   3. 可回滚：uninstall.sh 删干净
# ============================================================================
set -u

VERSION="1.0.0"
BASE=$(cd "$(dirname "$0")" && pwd)

# 这三个可以用环境变量覆盖，用于「沙箱安装」自测（不碰真实系统）：
#   BE_MONITOR=/tmp/fake/monitor BE_CRON=/tmp/fake/crontab sh install.sh -y --no-docker
MONITOR=${BE_MONITOR:-/data/monitor}
CRON=${BE_CRON:-/etc/crontabs/root}
RCLOCAL=${BE_RCLOCAL:-/etc/rc.local}

# 沙箱模式：目标不是 /data/monitor 时，跳过所有会影响真实系统的动作
SANDBOX=0
[ "$MONITOR" != "/data/monitor" ] && SANDBOX=1

USB=""
PANEL=""
LAN=""
ROUTER_IP=""
ADMIN_PASS=""
DO_DOCKER=1
WITH_SSH_PERSIST=0
DRY=0
YES=0

say()  { printf '%s\n' "$*"; }
note() { printf '  %s\n' "$*"; }
warn() { printf '[警告] %s\n' "$*" >&2; }
die()  { printf '[错误] %s\n' "$*" >&2; exit 1; }

run() {
	if [ "$DRY" = 1 ]; then
		printf '  [dry-run] %s\n' "$*"
		return 0
	fi
	eval "$@"
}

usage() {
	cat <<'EOF'
用法: sh install.sh [选项]

  --usb DIR          U 盘挂载点（默认自动探测 /mnt/usb-*，取含 mi_docker 的那个）
  --panel DIR        面板静态资源目录（默认 <USB>/panel）
  --lan PREFIX       局域网网段前缀，三段（默认按 br-lan 自动推导，回退 192.168.31）
  --admin-pass PW    面板管理员密码（默认 admin，装完请立刻改）
  --no-docker        跳过 Docker 镜像与容器（只装面板与脚本）
  --with-ssh-persist 同时安装 SSH 持久化（重启后仍能 ssh 登录）
  --dry-run          只打印将要做的事，不改动任何文件
  -y, --yes          不交互确认
  -h, --help         显示本帮助

示例：
  sh install.sh                       # 最常见，全自动
  sh install.sh --dry-run             # 先看看它要干什么
  sh install.sh --usb /mnt/usb-abc123 --lan 192.168.1 -y
EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
		--usb) USB="$2"; shift 2 ;;
		--panel) PANEL="$2"; shift 2 ;;
		--lan) LAN="$2"; shift 2 ;;
		--admin-pass) ADMIN_PASS="$2"; shift 2 ;;
		--no-docker) DO_DOCKER=0; shift ;;
		--with-ssh-persist) WITH_SSH_PERSIST=1; shift ;;
		--dry-run) DRY=1; shift ;;
		-y|--yes) YES=1; shift ;;
		-h|--help) usage; exit 0 ;;
		*) die "未知参数：$1（用 --help 看用法）" ;;
	esac
done

# ---------------------------------------------------------------------------
# 0. 前置检查
# ---------------------------------------------------------------------------
say "=============================================="
say " BE7000 Console 安装程序 v$VERSION"
say "=============================================="

[ -d "$BASE/device/root" ] || die "找不到 device/root —— 请在仓库根目录执行本脚本"
[ -d "$BASE/device/www" ] || die "找不到 device/www —— 仓库不完整"

ARCH=$(uname -m 2>/dev/null || echo unknown)
note "设备架构：$ARCH"
case "$ARCH" in
	aarch64|arm64) ;;
	*) warn "本项目的 Docker 引擎二进制是 aarch64 版本，当前架构 $ARCH 可能不兼容" ;;
esac

[ -d /data ] || die "/data 不存在 —— 这不是小米/OpenWrt 路由器？"
FREE=$(df -k /data 2>/dev/null | awk 'NR==2{print $4}')
note "/data 可用：${FREE:-?} KB（本套装完约需 4 MB）"
if [ -n "${FREE:-}" ] && [ "$FREE" -lt 8192 ]; then
	warn "/data 剩余空间不足 8 MB，建议先清理（参考 docs/TROUBLESHOOTING.md）"
fi

# ---------------------------------------------------------------------------
# 1. 探测 U 盘与面板目录
# ---------------------------------------------------------------------------
if [ -z "$USB" ]; then
	for d in /mnt/usb-*; do
		[ -d "$d" ] || continue
		if [ -x "$d/mi_docker/docker-binaries/docker" ] || [ -d "$d/mi_docker" ]; then
			USB="$d"
			break
		fi
	done
	[ -z "$USB" ] && USB=$(ls -1d /mnt/usb-* 2>/dev/null | head -1)
fi
[ -n "$USB" ] && [ -d "$USB" ] || die "没找到 U 盘挂载点（/mnt/usb-*）。请插好 U 盘，或用 --usb 指定"
note "U 盘：$USB"

[ -z "$PANEL" ] && PANEL="$USB/panel"
note "面板静态资源：$PANEL"

# ---------------------------------------------------------------------------
# 2. 探测网段
# ---------------------------------------------------------------------------
if [ -z "$LAN" ]; then
	# 注意：不能用 `ip route | grep default` 取接口 —— 那通常是 WAN（10.x），不是局域网。
	# 正确顺序：uci 的 lan 配置 → br-lan 的地址 → br-lan 的 uci 地址 → 兜底。
	ROUTER_IP=$(uci -q get network.lan.ipaddr 2>/dev/null)
	[ -z "${ROUTER_IP:-}" ] && ROUTER_IP=$(ip -4 addr show br-lan 2>/dev/null | grep -o 'inet [0-9.]*' | awk '{print $2}' | head -1)
	[ -z "${ROUTER_IP:-}" ] && ROUTER_IP=$(ip -4 addr show 2>/dev/null | grep -o 'inet [0-9.]*' | awk '{print $2}' | grep -v '^127\.' | head -1)
	[ -z "${ROUTER_IP:-}" ] && ROUTER_IP=192.168.31.1
	LAN=$(printf '%s' "$ROUTER_IP" | cut -d. -f1-3)
else
	ROUTER_IP="$LAN.1"
fi
note "路由器地址：$ROUTER_IP   局域网网段：$LAN.0/24"

# ---------------------------------------------------------------------------
# 3. 管理员密码
# ---------------------------------------------------------------------------
[ -z "$ADMIN_PASS" ] && ADMIN_PASS="admin"
if printf '%s' "$ADMIN_PASS" | grep -q '[[:cntrl:]]'; then
	die "管理员密码不能包含控制字符"
fi
urlencode() {
	printf '%s' "$1" | od -An -tu1 | awk '{
		for (i = 1; i <= NF; i++) {
			n = $i + 0
			if ((n >= 48 && n <= 57) || (n >= 65 && n <= 90) || (n >= 97 && n <= 122) || n == 45 || n == 46 || n == 95 || n == 126) printf "%c", n
			else printf "%%%02X", n
		}
	}'
}
sed_escape() { printf '%s' "$1" | sed 's/[\\&|]/\\&/g'; }
ADMIN_PASS_UE=$(urlencode "$ADMIN_PASS")
ADMIN_PASS_SED=$(sed_escape "$ADMIN_PASS")
USB_SED=$(sed_escape "$USB")
LAN_SED=$(sed_escape "$LAN")
note "面板管理员：admin（密码已设置，安装输出不显示）"

# ---------------------------------------------------------------------------
# 4. 确认
# ---------------------------------------------------------------------------
say ""
say "将执行以下操作："
note "1) 部署面板与脚本到 $MONITOR（$(find "$BASE/device/root" -type f | wc -l) 个脚本、$(find "$BASE/device/www" -type f | wc -l) 个 CGI/页面）"
note "2) 部署预构建前端到 $MONITOR/v2"
note "3) 生成配置：links.tsv / .selftest_auth / nas.conf / notify.conf"
note "4) 建立图标软链 $PANEL/{icons,zash,devicons-lib} → $MONITOR/www/"
if [ "$DO_DOCKER" = 1 ]; then
	note "5) 检查 Docker 与 simple-docker 容器（9001）、投放前端"
else
	note "5) 跳过 Docker（--no-docker）"
fi
note "6) 写入计划任务（$CRON，共 15 条，已存在的不重复）"
note "7) 启动面板（uhttpd :9002）并自检"
say ""
if [ "$YES" != 1 ] && [ "$DRY" != 1 ]; then
	printf '确认继续？[y/N] '
	read -r ans
	case "$ans" in y|Y|yes|YES) ;; *) die "已取消" ;; esac
fi

# ---------------------------------------------------------------------------
# 5. 部署文件
# ---------------------------------------------------------------------------
say ""
say "[1/7] 部署文件 ..."
run "mkdir -p '$MONITOR' '$MONITOR/www' '$MONITOR/v2' '$MONITOR/acct'"
if [ "$DRY" = 0 ]; then
	( cd "$BASE/device/root" && tar -cf - . ) | ( cd "$MONITOR" && tar -xf - ) || die "部署 device/root 失败"
	( cd "$BASE/device/www" && tar -cf - . ) | ( cd "$MONITOR/www" && tar -xf - ) || die "部署 device/www 失败"
	if [ -d "$BASE/device/v2" ]; then
		( cd "$BASE/device/v2" && tar -cf - . ) | ( cd "$MONITOR/v2" && tar -xf - ) || warn "部署 device/v2 失败（面板前端可能缺失）"
	fi
else
	note "[dry-run] tar 管道拷贝 device/{root,www,v2} → $MONITOR"
fi

# ---------------------------------------------------------------------------
# 6. 占位符替换 + 权限
# ---------------------------------------------------------------------------
say ""
say "[2/7] 替换本机参数（USB 路径 / 网段 / 管理员密码）..."
subst() {
	f=$1
	[ -f "$f" ] || return 0
	if [ "$DRY" = 1 ]; then
		printf '  [dry-run] sed 替换 %s\n' "$f"
		return 0
	fi
	sed -i \
		-e "s|@@USB@@|@@__USB_MARK__@@|g" \
		-e "s|@USB@|$USB_SED|g" \
		-e "s|@LAN@|$LAN_SED|g" \
		-e "s|@ADMIN_PASS_URLENC@|$ADMIN_PASS_UE|g" \
		-e "s|@ADMIN_PASS@|$ADMIN_PASS_SED|g" \
		-e "s|@@__USB_MARK__@@|@@USB@@|g" \
		"$f"
}
if [ "$DRY" = 0 ]; then
	for f in "$MONITOR"/*.sh "$MONITOR"/*.js; do subst "$f"; done
	for f in "$MONITOR"/www/*; do
		[ -f "$f" ] && subst "$f"
	done
	for f in "$MONITOR"/www/cgi-bin/*; do
		[ -f "$f" ] && subst "$f"
	done
fi
run "chmod 755 '$MONITOR'/*.sh '$MONITOR'/www/cgi-bin/* 2>/dev/null"
run "chmod 644 '$MONITOR'/*.js '$MONITOR'/www/*.html '$MONITOR'/www/*.json 2>/dev/null"
if [ -f "$MONITOR/bin/be7000-metrics" ]; then
	run "chmod 755 '$MONITOR/bin/be7000-metrics'"
fi

# ---------------------------------------------------------------------------
# 7. 生成配置
# ---------------------------------------------------------------------------
say ""
say "[3/7] 生成配置 ..."

# 3a. 图标软链
if [ "$DRY" = 0 ]; then
	mkdir -p "$PANEL/icons" "$PANEL/zash" "$PANEL/devicons-lib" "$PANEL/fav"
	ln -sfn "$PANEL/icons"        "$MONITOR/www/icons"
	ln -sfn "$PANEL/zash"         "$MONITOR/www/zash"
	ln -sfn "$PANEL/devicons-lib" "$MONITOR/www/icons-lib"
	ln -sfn "$PANEL/fav"          "$MONITOR/www/fav"
	if [ -z "$(ls -A "$PANEL/icons" 2>/dev/null)" ]; then
		warn "图标库为空：$PANEL/icons —— 面板图标会 404，可从备份的 panel/icons 恢复"
	fi
else
	note "[dry-run] 建软链 + mkdir $PANEL/{icons,zash,devicons-lib}"
fi

# 3b. 面板登录凭据（自检模块用）
if [ "$DRY" = 0 ]; then
	printf 'admin:%s\n' "$ADMIN_PASS" > "$MONITOR/.selftest_auth"
	chmod 600 "$MONITOR/.selftest_auth"
fi

# 3c. links.tsv（首页快捷入口）
if [ "$DRY" = 0 ] && [ ! -f "$MONITOR/links.tsv" ]; then
	{
		printf 'adguardhome|http://%s:3000\n' "$ROUTER_IP"
		printf 'simple-docker|http://%s:9001\n' "$ROUTER_IP"
	} > "$MONITOR/links.tsv"
fi

# 3d. NAS / 通知配置（已存在则不覆盖，保护用户改动）
if [ "$DRY" = 0 ]; then
	if [ ! -f "$MONITOR/nas.conf" ] && [ -f "$BASE/config/nas.conf.example" ]; then
		cp "$BASE/config/nas.conf.example" "$MONITOR/nas.conf"
		chmod 600 "$MONITOR/nas.conf"
		note "已生成 nas.conf（ENABLED=1，但地址是示例值 —— 要生效请改成你的 NAS）"
	fi
	if [ ! -f "$MONITOR/notify.conf" ] && [ -f "$BASE/config/notify.conf.example" ]; then
		cp "$BASE/config/notify.conf.example" "$MONITOR/notify.conf"
		chmod 600 "$MONITOR/notify.conf"
		note "已生成 notify.conf（ENABLED=0，填 TOKEN 后改成 1 即启用微信通知）"
	fi
else
	note "[dry-run] 写 .selftest_auth / links.tsv，从 config/ 复制 nas.conf、notify.conf"
fi

# ---------------------------------------------------------------------------
# 8. Docker
# ---------------------------------------------------------------------------
say ""
say "[4/7] Docker ..."
if [ "$DO_DOCKER" = 0 ]; then
	note "已跳过（--no-docker）"
else
	DOCKER="$USB/mi_docker/docker-binaries/docker"
	[ -x /usr/bin/docker ] && DOCKER=/usr/bin/docker
	if [ ! -x "$DOCKER" ]; then
		warn "没找到 Docker 可执行文件（$USB/mi_docker/docker-binaries/docker）"
		warn "→ 面板的「容器/镜像/卷/网络」页会不可用；请先在路由器后台启用原厂 Docker 后重跑"
	else
		note "Docker：$DOCKER（$("$DOCKER" version --format '{{.Server.Version}}' 2>/dev/null || echo 未运行)）"
		if "$DOCKER" ps --format '{{.Names}}' 2>/dev/null | grep -qx simple-docker; then
			note "simple-docker 容器已在运行"
		elif "$DOCKER" images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -q '^simple-docker:'; then
			IMG=$("$DOCKER" images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep '^simple-docker:' | head -1)
			note "启动容器 $IMG ..."
			run "'$DOCKER' run -d --name simple-docker --restart always -p 9001:4050 -v /var/run/docker.sock:/var/run/docker.sock '$IMG'"
		else
			warn "没有 simple-docker 镜像。二选一："
			warn "  a) 联网拉取： docker pull <registry>/simple-docker:0.0.7.3 && docker tag ... simple-docker:0.0.7.3"
			warn "  b) 离线导入： docker load -i be7000-images.tar.gz（可从本项目 release 下载）"
		fi

		# 投放前端到容器
		if [ "$DRY" = 0 ] && [ "$SANDBOX" = 0 ] && "$DOCKER" ps --format '{{.Names}}' 2>/dev/null | grep -qx simple-docker; then
			note "投放前端到容器 static ..."
			"$DOCKER" exec simple-docker sh -c 'S=/app/SimpleDocker/static; rm -rf $S/assets $S/v2; mkdir -p $S/v2' 2>/dev/null
			"$DOCKER" cp "$MONITOR/v2/." simple-docker:/app/SimpleDocker/static/v2/ 2>/dev/null
			"$DOCKER" exec simple-docker sh -c 'S=/app/SimpleDocker/static; cp -r $S/v2/assets $S/assets 2>/dev/null; cp $S/v2/index.html $S/index.html' 2>/dev/null
			note "完成（若浏览器仍是旧界面，Ctrl+F5 强刷）"
		fi
	fi
fi

# ---------------------------------------------------------------------------
# 9. 计划任务
# ---------------------------------------------------------------------------
say ""
say "[5/7] 计划任务 ..."
add_cron() {
	line="$1"
	key="$2"
	[ -f "$CRON" ] || touch "$CRON"
	if grep -qF "$key" "$CRON" 2>/dev/null; then
		return 0
	fi
	if [ "$DRY" = 1 ]; then
		printf '  [dry-run] + %s\n' "$line"
	else
		printf '%s\n' "$line" >> "$CRON"
	fi
}
if [ "$DRY" = 0 ]; then
	mkdir -p "$(dirname "$CRON")"
	touch "$CRON"
fi
add_cron "*/10 * * * * $MONITOR/ensure.sh"        "monitor/ensure.sh"
add_cron "*/5 * * * * $MONITOR/acct.sh"            "monitor/acct.sh"
add_cron "* * * * * $MONITOR/policy.sh"            "monitor/policy.sh"
add_cron "*/2 * * * * $MONITOR/ttyd-up.sh"         "monitor/ttyd-up.sh"
add_cron "* * * * * $MONITOR/wanstat.sh"           "monitor/wanstat.sh"
add_cron "*/10 * * * * $MONITOR/devnames.sh"       "monitor/devnames.sh"
add_cron "*/5 * * * * $MONITOR/docker-guard.sh"    "monitor/docker-guard.sh"
add_cron "*/5 * * * * $MONITOR/ctmon.sh"           "monitor/ctmon.sh"
# 特征库分类每天校准一次（recat 只按包名核对官方分类，绝不动图标；旧 yyb_crawl/强制 icon_audit 已停用）
add_cron "30 5 * * * $MONITOR/recat.sh all 120"    "monitor/recat.sh"
if [ "$DRY" = 0 ] && [ -f "$CRON" ]; then
	# 清理历史遗留的错误图标覆盖 / 应用宝相似推荐灌库任务
	TMPC="$CRON.clean.$$"
	grep -v -e 'yyb_crawl.sh' -e 'icon_audit.sh' -e 'audit_cats.sh' -e 'recat.sh custom' "$CRON" > "$TMPC" 2>/dev/null
	cat "$TMPC" > "$CRON"
	rm -f "$TMPC"
fi
add_cron "10 6 * * * $MONITOR/selftest.sh"         "monitor/selftest.sh"
add_cron "*/15 * * * * $MONITOR/miot.sh 4"         "monitor/miot.sh"
add_cron "35 3 * * * $MONITOR/backup.sh run"       "monitor/backup.sh"
add_cron "* * * * * $MONITOR/termctl.sh guard"     "monitor/termctl.sh"
add_cron "*/10 * * * * $MONITOR/icon_auto.sh"      "monitor/icon_auto.sh"
# 终端访问会话（最近 7 天）：每分钟无头采集一次，面板关着也持续记录
add_cron "* * * * * $MONITOR/visit_auto.sh"          "monitor/visit_auto.sh"
if [ "$DRY" = 0 ] && [ "$SANDBOX" = 0 ]; then
	[ -f "$MONITOR/domain_rules_sync.sh" ] && sh "$MONITOR/domain_rules_sync.sh" >/dev/null 2>&1
	[ -f "$MONITOR/svc_icon_init.sh" ] && ( sh "$MONITOR/svc_icon_init.sh" >/dev/null 2>&1 & )
	[ -f "$MONITOR/termctl.sh" ] && sh "$MONITOR/termctl.sh" apply >/dev/null 2>&1
	if [ ! -f "$MONITOR/.icon_auto_manual_off" ]; then touch "$MONITOR/icon_auto" 2>/dev/null; fi
fi
if [ "$DRY" = 0 ] && [ "$SANDBOX" = 0 ]; then
	# 本机 BusyBox crond 收到 SIGHUP 会退出，绝不能用 kill -HUP；统一走 init.d restart + crond_guard
	/etc/init.d/cron restart >/dev/null 2>&1 || /etc/init.d/cron reload >/dev/null 2>&1
	[ -x "$MONITOR/crond_guard.sh" ] && "$MONITOR/crond_guard.sh" --force
	note "已写入 $CRON 并重启 crond（含 procd respawn 守卫）"
elif [ "$SANDBOX" = 1 ]; then
	note "沙箱模式：跳过 crond 重载（cron 行已写入 $CRON）"
fi

# rc.local 自启（可选，让面板重启后立刻起来，不用等下一个 10 分钟）
if [ "$DRY" = 0 ] && [ "$SANDBOX" = 0 ] && [ -f "$RCLOCAL" ] && ! grep -qF "$MONITOR/start.sh" "$RCLOCAL"; then
	sed -i "1i $MONITOR/start.sh >/dev/null 2>&1 &" "$RCLOCAL" 2>/dev/null && note "已在 /etc/rc.local 加入开机启动"
fi

# ---------------------------------------------------------------------------
# 10. 启动服务
# ---------------------------------------------------------------------------
say ""
say "[6/7] 启动服务 ..."
if [ "$SANDBOX" = 1 ]; then
	note "沙箱模式：不启动 uhttpd/ttyd（避免占用真实 9002/9003 端口）"
else
	run "sh '$MONITOR/start.sh'"
	run "sh '$MONITOR/ttyd-up.sh' 2>/dev/null"
fi

# ---------------------------------------------------------------------------
# 11. 验证
# ---------------------------------------------------------------------------
say ""
say "[7/7] 自检 ..."
sleep 2
ok=0
if [ "$SANDBOX" = 1 ]; then
	note "沙箱模式：跳过在线自检。检查落盘结果："
	for p in "$MONITOR/ensure.sh" "$MONITOR/backup.sh" "$MONITOR/www/cgi-bin/backup" "$MONITOR/v2/index.html" "$MONITOR/.selftest_auth"; do
		[ -e "$p" ] && printf '  %-45s OK\n' "$p" || warn "缺失 $p"
	done
	[ -s "$CRON" ] && note "cron 行数：$(grep -c 'monitor/' "$CRON" 2>/dev/null)"
	ok=1
elif [ "$DRY" = 0 ]; then
	if netstat -ntl 2>/dev/null | grep -q ':9002 '; then
		note "面板 :9002 已监听 ✓"
		ok=1
	else
		warn "面板 :9002 未监听 —— 看 /data/monitor/start.sh 是否有执行权限"
	fi
	for p in / /apps.json /cgi-bin/metrics; do
		code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:9002$p" 2>/dev/null)
		printf '  %-20s %s\n' "$p" "${code:-n/a}"
	done
	if [ "$DO_DOCKER" = 1 ] && "$DOCKER" ps --format '{{.Names}}' 2>/dev/null | grep -qx simple-docker; then
		code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:9001/" 2>/dev/null)
		printf '  %-20s %s\n' "docker 面板 :9001" "${code:-n/a}"
	fi
fi

# SSH 持久化（可选）
if [ "$WITH_SSH_PERSIST" = 1 ] && [ "$DRY" = 0 ] && [ "$SANDBOX" = 0 ]; then
	say ""
	say "安装 SSH 持久化 ..."
	mkdir -p /data/ssh_persist
	if [ -f /etc/dropbear/dropbear_rsa_host_key ] && [ ! -f /data/ssh_persist/dropbear_rsa_host_key ]; then
		cp /etc/dropbear/dropbear_rsa_host_key /data/ssh_persist/
	fi
	if [ ! -f /data/ssh_persist/init.sh ] && [ -f "$BASE/device/extra/ssh_persist_init.sh" ]; then
		cp "$BASE/device/extra/ssh_persist_init.sh" /data/ssh_persist/init.sh
		chmod 755 /data/ssh_persist/init.sh
	fi
	add_cron "* * * * * /data/ssh_persist/init.sh" "ssh_persist/init.sh"
	note "完成（把公钥放进 /data/ssh_persist/authorized_keys）"
fi

say ""
say "=============================================="
if [ "$DRY" = 1 ]; then
	say " dry-run 结束：没有改动任何文件"
	say " 去掉 --dry-run 即可正式安装"
	say "=============================================="
	exit 0
fi
if [ "$SANDBOX" = 1 ]; then
	say " 沙箱安装完成 ✓（未改动真实系统）"
	say " 校验方式：检查上面列出的文件与 cron 行即可"
elif [ "$ok" = 1 ]; then
	say " 安装完成 ✓"
	say " 打开浏览器：http://$ROUTER_IP:9001"
	say " 登录：admin / 已设置的密码（请立刻修改；密码未回显）"
else
	say " 安装基本完成，但自检未全部通过"
	say " 请看上面的告警，参考 docs/TROUBLESHOOTING.md"
fi
say " 备份：每天 03:35 自动 -> $USB/backups"
say " 自检：每天 06:10 自动 -> 面板「工具 → 系统自检」"
say "=============================================="
