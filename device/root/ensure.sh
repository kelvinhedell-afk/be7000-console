#!/bin/sh
if ! netstat -ntl 2>/dev/null | grep -q ':9002 '; then
    /data/monitor/start.sh
fi
D=@USB@/mi_docker/docker-binaries/docker
[ -x "$D" ] || exit 0

/data/monitor/ttyd-up.sh 2>/dev/null
/data/monitor/ctmon.sh 2>/dev/null
/data/monitor/acct.sh 2>/dev/null
/data/monitor/policy.sh 2>/dev/null

"$D" ps --format '{{.Names}}' 2>/dev/null | grep -qx simple-docker || exit 0

for f in monitor.js compose.js console.js behavior.js theme.js dashboard.js clash.js pagehost.js coui.js ghmirror.js; do
    "$D" exec simple-docker sh -c "test -f /app/SimpleDocker/static/$f" 2>/dev/null || \
        "$D" cp "/data/monitor/$f" "simple-docker:/app/SimpleDocker/static/$f" 2>/dev/null
    "$D" exec simple-docker sh -c "grep -q $f /app/SimpleDocker/static/index.html" 2>/dev/null || \
        "$D" exec simple-docker sh -c "sed -i 's#</body>#<script src=\"/$f\"></script></body>#' /app/SimpleDocker/static/index.html" 2>/dev/null
done

# --- 前端自愈：容器里的 index.html 与 /data/monitor/v2 不一致时重新切换 ---
V2=/data/monitor/v2
if [ -f "$V2/index.html" ]; then
    want=$(md5sum "$V2/index.html" 2>/dev/null | cut -d' ' -f1)
    have=$("$D" exec simple-docker sh -c 'md5sum /app/SimpleDocker/static/index.html 2>/dev/null | cut -d" " -f1' 2>/dev/null)
    if [ -n "$want" ] && [ "$want" != "$have" ]; then
        "$D" exec simple-docker sh -c 'S=/app/SimpleDocker/static; rm -rf $S/assets $S/v2; mkdir -p $S/v2' 2>/dev/null
        "$D" cp "$V2/." simple-docker:/app/SimpleDocker/static/v2/ 2>/dev/null
        "$D" exec simple-docker sh -c 'S=/app/SimpleDocker/static; cp -r $S/v2/assets $S/assets; cp $S/v2/index.html $S/index.html' 2>/dev/null
    fi
fi

if "$D" ps --format '{{.Names}}' 2>/dev/null | grep -qx adguardhome; then
    iptables -t nat -C PREROUTING -s @LAN@.0/24 -p udp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null || \
        iptables -t nat -I PREROUTING 1 -s @LAN@.0/24 -p udp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null
    iptables -t nat -C PREROUTING -s @LAN@.0/24 -p tcp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null || \
        iptables -t nat -I PREROUTING 1 -s @LAN@.0/24 -p tcp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null
else
    iptables -t nat -D PREROUTING -s @LAN@.0/24 -p udp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null
    iptables -t nat -D PREROUTING -s @LAN@.0/24 -p tcp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null
fi

if [ -f /data/monitor/blocked_clients ]; then
    while read ip; do
        [ -z "$ip" ] && continue
        iptables -C FORWARD -s "$ip" -m comment --comment xq-block -j DROP 2>/dev/null || \
            iptables -I FORWARD 1 -s "$ip" -m comment --comment xq-block -j DROP 2>/dev/null
    done < /data/monitor/blocked_clients
fi

if [ -f /data/monitor/icon_auto ]; then
    OKF=/data/monitor/icons_ok.txt
    ICONS=/data/monitor/www/icons
    APPS=/data/monitor/apps.tsv
    touch "$OKF" 2>/dev/null
    n=0
    for id in $(awk -F'|' '{print $1}' "$APPS"); do
        grep -qx "$id" "$OKF" 2>/dev/null && continue
        if [ -f "$ICONS/$id.png" ]; then
            case "$id" in
                v*) /data/monitor/ifetch.sh "$id" force >/dev/null 2>&1 && echo "$id" >> "$OKF" ;;
                *) echo "$id" >> "$OKF" ;;
            esac
        else
            /data/monitor/ifetch.sh "$id" >/dev/null 2>&1 && echo "$id" >> "$OKF"
        fi
        n=$((n+1))
        [ $n -ge 6 ] && break
    done
fi

# --- /data 磁盘守门：空闲 < 2 MB 时先裁剪记账历史 ---
# 注：本机 BusyBox find 无 -mtime，只能按文件名日期序裁剪（ISO 日期文件名排序即时间序）
FREEM=$(df -k /data | awk 'NR==2{print $4}')
if [ -n "$FREEM" ] && [ "$FREEM" -lt 2048 ]; then
    A=/data/monitor/acct
    prune_keep() {
        n=$(ls $A/$1 2>/dev/null | wc -l)
        [ "$n" -le "$2" ] && return 0
        ls $A/$1 2>/dev/null | sort | head -n $((n - $2)) | while read -r f; do rm -f "$f"; done
    }
    prune_keep 'flow-*.tsv' 7
    prune_keep 'hist-*.tsv' 7
fi

# --- 资产软链守卫：icons / zash 已迁 USB，软链丢失或本地被还原成空目录时重建 ---
for a in icons zash; do
    src=/data/monitor/www/$a
    dst=@USB@/panel/$a
    [ -L "$src" ] && continue
    [ -d "$dst" ] || continue
    [ "$(ls -A "$src" 2>/dev/null | head -n 1)" != "" ] && continue
    rm -rf "$src"
    ln -s "$dst" "$src"
done

# --- 备份守门：日备缺失/过期/校验失败时自动补跑（每小时最多重试一次） ---
BK=@USB@/backups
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
        if ! ps w 2>/dev/null | grep -q '[b]ackup.sh run'; then
            echo "$cur" > "$stamp"
            ( BE_TAG=auto /data/monitor/backup.sh run >/tmp/backup-auto.log 2>&1 & )
        fi
    fi
fi

# --- NAS 同步守门：最新一套没同步成功就补推（每小时最多一次） ---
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
       && ! ps w 2>/dev/null | grep -q '[b]ackup.sh run'; then
        echo "$cur" > "$stamp"
        ( /data/monitor/nas_sync.sh "$latest" >/tmp/nas-retry.log 2>&1 & )
    fi
fi
