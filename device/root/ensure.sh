#!/bin/sh
# crond 健康守卫：清理 dow=7 解析错误源、补 procd respawn、异常退出后拉起（内部绝不用 SIGHUP）
if [ -x /data/monitor/crond_guard.sh ]; then
    /data/monitor/crond_guard.sh --force
elif ! pidof crond >/dev/null 2>&1; then
    /etc/init.d/cron restart >/dev/null 2>&1 || /etc/init.d/cron start >/dev/null 2>&1
fi

if ! netstat -ntl 2>/dev/null | grep -q ':9002 '; then
    /data/monitor/start.sh
fi

# 以下基础守护不依赖 Docker 二进制是否存在
/data/monitor/ttyd-up.sh 2>/dev/null
/data/monitor/ctmon.sh 2>/dev/null
/data/monitor/acct.sh 2>/dev/null
/data/monitor/policy.sh 2>/dev/null
if [ -x /data/monitor/domain_rules_sync.sh ]; then
    /data/monitor/domain_rules_sync.sh 2>/dev/null | grep -q '^synced:' && /data/monitor/policy.sh 2>/dev/null
fi

# 磁盘守门/资产软链/备份与 NAS 补跑在容器离线时也要继续执行（放到容器检查之前）
run_storage_and_backup_guards() {
  # --- /data 磁盘守门：空闲 < 2 MB 时先裁剪记账历史 ---
  # 注：本机 BusyBox find 无 -mtime，只能按文件名日期序裁剪（ISO 日期文件名排序即时间序）
  FREEM=$(df -k /data | awk 'NR==2{print $4}')
  if [ -n "$FREEM" ] && [ "$FREEM" -lt 2048 ]; then
      A=/data/monitor/acct
      prune_keep() {
          n=$(ls $A/$1 2>/dev/null | wc -l)
          [ "$n" -le "$2" ] && return 0
          ls $A/$1 2>/dev/null | sort | head -n $((n - $2)) | while read -r f; do rm -f "$A/$f"; done
      }
      prune_keep 'flow-*.tsv' 7
      prune_keep 'hist-*.tsv' 7
  fi

  # --- 资产软链守卫：icons / zash / fav 已迁 USB，软链丢失或目标目录不存在时重建 ---
  for a in icons zash fav; do
      src=/data/monitor/www/$a
      dst=/mnt/usb-179149d7/panel/$a
      if [ -L "$src" ]; then
          # 软链指向的 USB 目录丢了也补上目录
          [ -d "$src" ] || mkdir -p "$src" 2>/dev/null
          continue
      fi
      [ -d "$dst" ] || mkdir -p "$dst" 2>/dev/null || continue
      [ "$(ls -A "$src" 2>/dev/null | head -n 1)" != "" ] && continue
      rm -rf "$src"
      ln -s "$dst" "$src"
  done

  # --- 备份守门：日备缺失/过期/校验失败时自动补跑（每小时最多重试一次） ---
  BK=/mnt/usb-179149d7/backups
  mkdir -p "$BK" 2>/dev/null
  if [ -d "$BK" ] && [ -x /data/monitor/backup.sh ]; then
      last=$(ls -1d "$BK"/set-* 2>/dev/null | sort -r | head -1)
      good=0
      if [ -n "$last" ]; then
          h=$(( ( $(date +%s) - $(date -r "$last" +%s 2>/dev/null || echo 0) ) / 3600 ))
          [ "$h" -lt 26 ] && good=1
          vf=$(sed -n 's/.*"ok":\(true\|false\).*/\1/p' "$last/verify.json" 2>/dev/null | head -1)
          if [ "$vf" = "false" ]; then
              /data/monitor/backup.sh verify "$last" >/dev/null 2>&1
              vf=$(sed -n 's/.*"ok":\(true\|false\).*/\1/p' "$last/verify.json" 2>/dev/null | head -1)
              [ "$vf" = "true" ] || good=0
          fi
      fi
      stamp=/tmp/backup-retry.stamp
      cur=$(date +%Y%m%d%H)
      if [ "$good" = 0 ] && [ "$(cat "$stamp" 2>/dev/null)" != "$cur" ]; then
          if ! ps w 2>/dev/null | grep -q '[b]ackup.sh'; then
              echo "$cur" > "$stamp"
              ( BE_TAG=auto /data/monitor/backup.sh run >/tmp/backup-auto.log 2>&1 & )
          fi
      fi
  fi

  # --- NAS 同步守门：最新一套没同步成功就补推（每小时最多一次，且当前无备份/同步在跑） ---
  if [ -f /data/monitor/nas.conf ] && grep -q '^ENABLED=1' /data/monitor/nas.conf 2>/dev/null \
     && [ -x /data/monitor/nas_sync.sh ]; then
      latest=$(readlink -f "$BK/latest" 2>/dev/null)
      need=1
      if [ -n "$latest" ] && [ -f "$latest/nas.state" ]; then
          if grep -q '"ok":true' "$latest/nas.state" 2>/dev/null \
             && grep -q "\"set\":\"$(basename "$latest")\"" "$latest/nas.state" 2>/dev/null; then
              need=0
          fi
      fi
      stamp=/tmp/nas-retry.stamp
      cur=$(date +%Y%m%d%H)
      if [ "$need" = 1 ] && [ -n "$latest" ] && [ "$(cat "$stamp" 2>/dev/null)" != "$cur" ] \
         && ! ps w 2>/dev/null | grep -q '[b]ackup.sh' && ! ps w 2>/dev/null | grep -q '[n]as_sync.sh'; then
          echo "$cur" > "$stamp"
          ( /data/monitor/nas_sync.sh "$latest" </dev/null >/tmp/nas-retry.log 2>&1 & )
      fi
  fi
}

D=/mnt/usb-179149d7/mi_docker/docker-binaries/docker
if [ ! -x "$D" ]; then
    for cand in /mnt/usb-*/mi_docker/docker-binaries/docker; do
        [ -x "$cand" ] && { D="$cand"; break; }
    done
fi
run_storage_and_backup_guards
[ -x "$D" ] || exit 0

if ! "$D" ps --format '{{.Names}}' 2>/dev/null | grep -qx simple-docker; then
    exit 0
fi

# --- 注入脚本同步：按内容 md5 比对，内容更新也会下发（旧版只补缺失文件，改了脚本永远不进容器） ---
JS_FILES="monitor.js compose.js console.js behavior.js theme.js dashboard.js clash.js pagehost.js coui.js ghmirror.js sider.js"
C_MD5=$("$D" exec simple-docker sh -c 'cd /app/SimpleDocker/static && md5sum monitor.js compose.js console.js behavior.js theme.js dashboard.js clash.js pagehost.js coui.js ghmirror.js sider.js 2>/dev/null' 2>/dev/null)
for f in $JS_FILES; do
    [ -f "/data/monitor/$f" ] || continue
    want=$(md5sum "/data/monitor/$f" 2>/dev/null | cut -d' ' -f1)
    have=$(printf '%s\n' "$C_MD5" | awk -v fn="$f" '$2 == fn { print $1 }')
    if [ -n "$want" ] && [ "$want" != "$have" ]; then
        "$D" cp "/data/monitor/$f" "simple-docker:/app/SimpleDocker/static/$f" 2>/dev/null
    fi
done

# --- 前端自愈：以未被改动的 static/v2/index.html 为基准比对；同时检查 bundle 引用是否真实存在 ---
V2=/data/monitor/v2
if [ -f "$V2/index.html" ]; then
    want=$(md5sum "$V2/index.html" 2>/dev/null | cut -d' ' -f1)
    have_both=$("$D" exec simple-docker sh -c 'md5sum /app/SimpleDocker/static/v2/index.html /app/SimpleDocker/static/index.html 2>/dev/null | cut -d" " -f1' 2>/dev/null | awk -v w="$want" '$0 == w { c++ } END { print (c == 2) ? 1 : 0 }')
    bundle=$(sed -n 's/.*src="\([^"]*\.js\)".*/\1/p' "$V2/index.html" | head -1 | sed 's#^/##')
    asset_ok=$("$D" exec simple-docker sh -c "test -n '$bundle' && test -f /app/SimpleDocker/static/$bundle && echo 1" 2>/dev/null)
    if [ -n "$want" ] && { [ "$have_both" != "1" ] || [ "$asset_ok" != "1" ]; }; then
        "$D" exec simple-docker sh -c 'S=/app/SimpleDocker/static; rm -rf $S/v2.tmp; mkdir -p $S/v2.tmp' 2>/dev/null
        if "$D" cp "$V2/." simple-docker:/app/SimpleDocker/static/v2.tmp/ 2>/dev/null; then
            "$D" exec simple-docker sh -c 'S=/app/SimpleDocker/static; rm -rf $S/assets $S/v2; mv $S/v2.tmp $S/v2; cp -r $S/v2/assets $S/assets; cp $S/v2/index.html $S/index.html' 2>/dev/null
        fi
    fi
fi

if "$D" ps --format '{{.Names}}' 2>/dev/null | grep -qx adguardhome; then
    # 必须排在 shellcrash_dns 之前（-C 只检查存在、不检查位置；ShellCrash 重启会把自身规则插到最前，
    # 旧规则被挤到后面后 AdGuard 收不到查询，上网记录就会"停止更新"）。每次都删掉重插到最前。
    while iptables -t nat -D PREROUTING -s 192.168.31.0/24 -p udp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null; do :; done
    while iptables -t nat -D PREROUTING -s 192.168.31.0/24 -p tcp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null; do :; done
    iptables -t nat -I PREROUTING 1 -s 192.168.31.0/24 -p udp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null
    iptables -t nat -I PREROUTING 1 -s 192.168.31.0/24 -p tcp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null
    # IPv6 DNS 同理：手机的 DNS 查询走 IPv6 时会被 ShellCrash 的 shellcrashv6_dns 劫到 Clash 1053，
    # 绕过 AdGuard 导致上网记录整台设备缺失；在 PREROUTING 最前按 LAN 网桥重定向到 AdGuard 5353。
    for b in /sys/class/net/br-*; do
        [ -e "$b" ] || continue
        bi=${b##*/}
        for p in udp tcp; do
            while ip6tables -t nat -D PREROUTING -i "$bi" -p "$p" --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null; do :; done
        done
    done
    for bi in br-lan br-miot; do
        [ -e "/sys/class/net/$bi" ] || continue
        for p in udp tcp; do
            ip6tables -t nat -I PREROUTING 1 -i "$bi" -p "$p" --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null
        done
    done
else
    while iptables -t nat -D PREROUTING -s 192.168.31.0/24 -p udp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null; do :; done
    while iptables -t nat -D PREROUTING -s 192.168.31.0/24 -p tcp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null; do :; done
    for b in /sys/class/net/br-*; do
        [ -e "$b" ] || continue
        bi=${b##*/}
        for p in udp tcp; do
            while ip6tables -t nat -D PREROUTING -i "$bi" -p "$p" --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null; do :; done
        done
    done
fi

# 终端断网 / 限速规则恢复（termctl.sh 管理 XQBLK/XQOS_IN 及 SKIP_HWNAT4QOS 与 br-lan/br-miot HTB，重刷幂等）
if [ -f /data/monitor/termctl.sh ]; then
    sh /data/monitor/termctl.sh apply >/dev/null 2>&1 || true
fi

# 自动补缺失图标默认开启（未被用户手动关闭时维持 icon_auto 标志），后台跑不阻塞 ensure
if [ ! -f /data/monitor/.icon_auto_manual_off ]; then
    touch /data/monitor/icon_auto 2>/dev/null
    if [ -f /data/monitor/icon_auto.sh ]; then
        ( sh /data/monitor/icon_auto.sh >/tmp/icon_auto_ensure.log 2>&1 & )
    fi
fi
