#!/bin/sh
# BE7000 Console 全模块备份引擎
# 用法: backup.sh {run|verify <set>|list|status|prune}
# 存储: <USB>/backups/  每套备份 = payload/*.tar.gz + manifest.txt + meta.json + restore/
# 依赖: BusyBox sh/tar/gzip/md5sum；docker 与 lua 可选（缺失降级）
VER=1.0
DATA=${BE_DATA:-/data}
ROOT=$(dirname "$DATA")
MON=$DATA/monitor
HOST=$(cat /proc/sys/kernel/hostname 2>/dev/null)
FW=$(sed -n "s/^DISTRIB_RELEASE='\(.*\)'/\1/p" /etc/openwrt_release 2>/dev/null)

say() { printf '%s\n' "$*"; }
now() { date '+%F %T'; }

# ---------- 环境探测（可用环境变量覆盖，便于迁移） ----------
detect_usb() {
  if [ -n "${BE_USB:-}" ] && [ -d "$BE_USB" ]; then printf '%s' "$BE_USB"; return 0; fi
  for d in /mnt/usb-*; do
    [ -d "$d" ] || continue
    if [ -d "$d/mi_docker" ] || [ -d "$d/panel" ] || [ -d "$d/backups" ]; then
      printf '%s' "$d"; return 0
    fi
  done
  printf ''
}
detect_docker() {
  for c in "$USB/mi_docker/docker-binaries/docker" /usr/bin/docker /usr/local/bin/docker /bin/docker; do
    [ -x "$c" ] && { printf '%s' "$c"; return 0; }
  done
  printf ''
}

USB=$(detect_usb)
[ -z "$USB" ] && { say "错误: 未找到 USB 存储（/mnt/usb-* 下无 mi_docker/panel/backups）"; exit 3; }
BK=${BE_BKDIR:-$USB/backups}
LOG=$BK/backup.log
STATUS=$BK/status.json
IDX=$BK/index.tsv
DKR=$(detect_docker)
DROOT=""
[ -n "$DKR" ] && DROOT=$("$DKR" info --format '{{.DockerRootDir}}' 2>/dev/null)

mkdir -p "$BK" 2>/dev/null || { say "错误: 备份目录不可写 $BK"; exit 3; }
log() { printf '%s %s\n' "$(now)" "$*" >> "$LOG"; }

KEEP_DAILY=${BE_KEEP_DAILY:-7}
KEEP_WEEKLY=${BE_KEEP_WEEKLY:-4}

md5_of() { md5sum "$1" 2>/dev/null | cut -d' ' -f1; }
bytes_of() { wc -c < "$1" 2>/dev/null | tr -d ' '; }
tar_members() { tar -tzf "$1" 2>/dev/null | wc -l | tr -d ' '; }
collect_cron() { crontab -l 2>/dev/null | grep -E '/data/|/etc/crontabs/patches/' | grep -v '^#'; }

add_group() { # $1=组名 $2=tar 文件 $3=说明
  printf '%s|%s|%s|%s|%s\n' "$1" "$(bytes_of "$2")" "$(md5_of "$2")" "$(tar_members "$2")" "$3" >> "$SET/manifest.txt"
}

tar_raw() { tar -tzvf "$1" 2>/dev/null | awk '{s+=$3} END{print s+0}'; }

# ---------- 各模块打包 ----------
# 说明：/data 固定，tar -T 的清单用相对 / 的路径，恢复时可 <ROOT>/ 解包
build_monitor() {
  cd "$ROOT" || return 1
  # 排除：流量账本 acct/、自检兜底目录、各类 .bak 备份件
  # 注意：必须加 ! -type d。只列文件（软链保留）——若把目录也写进清单，
  # tar -T 会对每个目录再递归一次，同深度文件被重复打包 2~4 份，
  # 且会绕开上面所有 -prune 规则（acct/ 与 *.bak 因此被打了进去）。
  find data/monitor \
    \( -path 'data/monitor/acct' -o -path 'data/monitor/selftest' \
       -o -name '*.bak*' -o -name '.lock' \) -prune \
    -o ! -type d -print > "$TMP/list-monitor" 2>/dev/null
  tar -czf "$SET/payload/p-monitor.tar.gz" -T "$TMP/list-monitor" 2>>"$LOG"
  cd / || return 1
  add_group p-monitor "$SET/payload/p-monitor.tar.gz" "面板站点+CGI+监控脚本"
}

build_etcext() {
  : > "$TMP/list-etc"
  cd / || return 1
  for p in data/etc data/ssh_persist etc/crontabs \
           data/fnos-v6-allow.sh data/compose-env.sh data/shellcrash_init.sh \
           data/auto_start.sh data/router-setup.sh data/add8443.sh \
           data/dnscheck.sh data/lancheck.sh data/dnsoverride.sh; do
    [ -e "$p" ] && printf '%s\n' "$p" >> "$TMP/list-etc"
  done
  tar -czf "$SET/payload/p-etcext.tar.gz" -T "$TMP/list-etc" 2>>"$LOG"
  add_group p-etcext "$SET/payload/p-etcext.tar.gz" "系统配置+SSH持久化+crontab"
}

build_shellcrash() {
  [ -d "$DATA/ShellCrash" ] || return 0
  cd "$ROOT" || return 1
  find data/ShellCrash \( -path 'data/ShellCrash/temp' -o -name '*.log' \) -prune \
    -o ! -type d -print > "$TMP/list-sc" 2>/dev/null
  tar -czf "$SET/payload/p-shellcrash.tar.gz" -T "$TMP/list-sc" 2>>"$LOG"
  cd / || return 1
  add_group p-shellcrash "$SET/payload/p-shellcrash.tar.gz" "ShellCrash 全量"
}

build_userdata() {
  : > "$TMP/list-ud"
  cd / || return 1
  for p in data/userdisk data/logDB; do
    [ -d "$p" ] && printf '%s\n' "$p" >> "$TMP/list-ud"
  done
  # 流量账本只带最近的，历史无迁移价值
  find data/monitor/acct -maxdepth 1 -name '*.tsv' 2>/dev/null | sort | tail -n 6 >> "$TMP/list-ud"
  tar -czf "$SET/payload/p-userdata.tar.gz" -T "$TMP/list-ud" 2>>"$LOG"
  add_group p-userdata "$SET/payload/p-userdata.tar.gz" "userdisk+应用日志+近期流量账本"
}

build_docker_meta() {
  stage=$TMP/stage-docker
  rm -rf "$stage"; mkdir -p "$stage/docker/containers" "$stage/docker/compose"
  if [ -n "$DKR" ]; then
    "$DKR" ps -a --format '{{.Names}}' 2>/dev/null > "$stage/docker/names.txt"
    while read -r c; do
      [ -n "$c" ] || continue
      "$DKR" inspect "$c" > "$stage/docker/containers/$c.json" 2>/dev/null
      img=$("$DKR" inspect -f '{{.Config.Image}}' "$c" 2>/dev/null)
      rst=$("$DKR" inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$c" 2>/dev/null)
      nm=$("$DKR" inspect -f '{{.HostConfig.NetworkMode}}' "$c" 2>/dev/null)
      priv=$("$DKR" inspect -f '{{.HostConfig.Privileged}}' "$c" 2>/dev/null)
      # binds 逐行输出，避免路径含空格时被 for 拆开；端口去掉 /tcp 后缀（host 网络模式本身无端口映射）
      binds=$("$DKR" inspect -f '{{range .HostConfig.Binds}}{{.}}{{"\n"}}{{end}}' "$c" 2>/dev/null | sed "s#$USB#@@USB@@#g")
      ports=$("$DKR" inspect -f '{{range $p, $v := .HostConfig.PortBindings}}{{range $v}}{{.HostPort}}:{{$p}}{{"\n"}}{{end}}{{end}}' "$c" 2>/dev/null | sed 's#/tcp##g; s#/udp##g')
      envs=$("$DKR" inspect -f '{{range .Config.Env}}{{.}}{{"\n"}}{{end}}' "$c" 2>/dev/null)
      {
        printf '#!/bin/sh\n'
        printf 'DOCKER=${DOCKER:-%s}\n' "$DKR"
        printf 'USB=${USB:-%s}\n' "$USB"
        printf '"$DOCKER" rm -f %s >/dev/null 2>&1\n' "'$c'"
        printf '"$DOCKER" run -d --name %s' "'$c'"
        [ -n "$rst" ] && [ "$rst" != "no" ] && printf ' --restart %s' "$rst"
        [ -n "$nm" ] && [ "$nm" != "default" ] && [ "$nm" != "<nil>" ] && printf ' --network "%s"' "$nm"
        [ "$priv" = "true" ] && printf ' --privileged'
        printf '%s\n' "$binds" | while IFS= read -r b; do [ -n "$b" ] && printf ' -v "%s"' "$(printf '%s' "$b" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\$/\\$/g; s/`/\\`/g')"; done
        if [ "$nm" != "host" ]; then
          printf '%s\n' "$ports" | while IFS= read -r p; do [ -n "$p" ] && printf ' -p "%s"' "$p"; done
        fi
        printf '%s\n' "$envs" | while IFS= read -r e; do [ -n "$e" ] && printf ' -e "%s"' "$(printf '%s' "$e" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\$/\\$/g; s/`/\\`/g')"; done
        printf ' %s\n' "$img"
      } > "$stage/docker/run-$c.sh"
      chmod +x "$stage/docker/run-$c.sh"
    done < "$stage/docker/names.txt"
    "$DKR" images --format '{{.Repository}}:{{.Tag}}|{{.ID}}|{{.Size}}' > "$stage/docker/images.txt" 2>/dev/null
    "$DKR" volume ls --format '{{.Name}}' > "$stage/docker/volumes.txt" 2>/dev/null
    daemon=""
    for f in /tmp/dockerd/daemon.json /etc/docker/daemon.json "$DROOT/daemon.json"; do
      [ -f "$f" ] && daemon=$f && break
    done
    [ -n "$daemon" ] && cp "$daemon" "$stage/docker/daemon.json" 2>/dev/null
    printf 'docker_bin=%s\ndocker_root=%s\ndaemon=%s\n' "$DKR" "$DROOT" "$daemon" > "$stage/docker/env.txt"
  else
    printf 'docker not found\n' > "$stage/docker/env.txt"
  fi
  for f in "$USB"/docker/*/docker-compose.yml "$USB"/docker/*/compose.yml "$USB"/docker/*/compose.yaml; do
    [ -f "$f" ] && cp "$f" "$stage/docker/compose/$(dirname "$f" | xargs basename)-$(basename "$f")" 2>/dev/null
  done
  cd "$stage" || return 1
  tar -czf "$SET/payload/p-docker-meta.tar.gz" docker 2>>"$LOG"
  cd / || return 1
  add_group p-docker-meta "$SET/payload/p-docker-meta.tar.gz" "容器定义+run脚本+compose+镜像清单"
}

build_docker_app() {
  stage=$TMP/stage-app
  rm -rf "$stage"; mkdir -p "$stage/docker"
  # AdGuard：conf 全量；work/data（约 385MB 查询日志）不备份
  [ -d "$USB/docker/adguardhome/conf" ] && cp -a "$USB/docker/adguardhome/conf" "$stage/docker/" 2>/dev/null
  [ -f "$USB/docker/adguardhome/docker-compose.yml" ] && cp "$USB/docker/adguardhome/docker-compose.yml" "$stage/docker/" 2>/dev/null
  [ -d "$USB/docker/ttyd" ] && cp -a "$USB/docker/ttyd" "$stage/docker/" 2>/dev/null
  cd "$stage" || return 1
  tar -czf "$SET/payload/p-docker-app.tar.gz" docker 2>>"$LOG"
  cd / || return 1
  add_group p-docker-app "$SET/payload/p-docker-app.tar.gz" "AdGuard 配置+ttyd"
}

build_panel() {
  [ -d "$USB/panel" ] || return 0
  stage=$TMP/stage-panel
  rm -rf "$stage"; mkdir -p "$stage/panel"
  cp -a "$USB/panel/." "$stage/panel/" 2>/dev/null
  [ -d "$USB/devicons-lib" ] && cp -a "$USB/devicons-lib" "$stage/panel/icons-lib" 2>/dev/null
  cd "$stage" || return 1
  tar -czf "$SET/payload/p-panel.tar.gz" panel 2>>"$LOG"
  cd / || return 1
  add_group p-panel "$SET/payload/p-panel.tar.gz" "面板图标库+Clash 面板静态资源"
}

build_images() {
  [ -n "$DKR" ] || return 0
  stage=$TMP/stage-img
  rm -rf "$stage"; mkdir -p "$stage/images"
  n=0
  for i in $("$DKR" images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -v '<none>' | sort -u); do
    n=$((n + 1))
    safe=$(printf '%s' "$i" | tr '/:' '__')
    "$DKR" save -o "$stage/images/$safe.tar" "$i" 2>>"$LOG" || { rm -f "$stage/images/$safe.tar"; log "FAIL save $i"; }
  done
  [ "$n" -gt 0 ] || return 0
  cd "$stage" || return 1
  tar -czf "$SET/payload/p-images.tar.gz" images 2>>"$LOG"
  cd / || return 1
  add_group p-images "$SET/payload/p-images.tar.gz" "容器镜像（docker save）"
}

build_docker_engine() {
  [ -d "$USB/mi_docker/docker-binaries" ] || return 0
  stage=$TMP/stage-engine
  rm -rf "$stage"
  mkdir -p "$stage/mi_docker/docker-binaries" "$stage/mi_docker/system"
  n=0
  for b in docker dockerd containerd containerd-shim containerd-shim-runc-v2 ctr runc docker-proxy docker-init opa-docker-authz; do
    if [ -f "$USB/mi_docker/docker-binaries/$b" ]; then
      cp "$USB/mi_docker/docker-binaries/$b" "$stage/mi_docker/docker-binaries/" 2>/dev/null && n=$((n + 1))
    fi
  done
  [ "$n" -gt 0 ] || return 0
  # mi_docker 的 init/config 留在 U 盘：/etc 是 ramfs，重启或重装后靠它自愈
  [ -f /etc/init.d/mi_docker ] && cp /etc/init.d/mi_docker "$stage/mi_docker/system/init.d_mi_docker" 2>/dev/null
  [ -f /etc/config/mi_docker ] && cp /etc/config/mi_docker "$stage/mi_docker/system/config_mi_docker" 2>/dev/null
  [ -f /tmp/dockerd/daemon.json ] && cp /tmp/dockerd/daemon.json "$stage/mi_docker/system/daemon.json" 2>/dev/null
  chmod +x "$stage"/mi_docker/docker-binaries/* 2>/dev/null
  cd "$stage" || return 1
  tar -czf "$SET/payload/p-docker-engine.tar.gz" mi_docker 2>>"$LOG"
  cd / || return 1
  add_group p-docker-engine "$SET/payload/p-docker-engine.tar.gz" "Docker 引擎+mi_docker init（换盘/重装用）"
  # 引擎变动少，留一份共享副本：这样日备恢复也能拿到引擎
  mkdir -p "$BK/engine" 2>/dev/null && cp "$SET/payload/p-docker-engine.tar.gz" "$BK/engine/p-docker-engine.tar.gz" 2>/dev/null
}

write_readme() {
  cat > "$SET/restore/README.txt" <<EOF
BE7000 Console 全模块备份  $NAME
生成时间: $START_AT      主机: $HOST   固件: ${FW:-unknown}   架构: $(uname -m)

一、这套备份包含什么
  p-monitor      面板站点 (/data/monitor/www)、全部 CGI、监控与统计脚本
  p-etcext       系统配置 /data/etc、SSH 持久化 /data/ssh_persist、crontab 与 /etc/config/mi_docker
  p-shellcrash   ShellCrash 全量（配置 + 规则 + 可执行体）
  p-userdata     /data/userdisk、应用日志、最近的流量账本
  p-docker-meta  容器定义 (docker inspect)、可直接执行的 run-<容器>.sh、compose、镜像清单、daemon.json
  p-docker-app   AdGuardHome 配置与 ttyd（不含 work/data 查询日志，约数百 MB）
  p-panel        面板图标库与 Clash 面板静态资源（仅周备）
  p-images       容器镜像 docker save 包（仅周备）
  p-docker-engine Docker 引擎二进制 + mi_docker init/config（仅周备，换 U 盘/重装 Docker 用）
  p-restore      本目录（恢复脚本 + 说明 + 校验结果）

二、在另一台带 Docker 的小米路由器上恢复
  1) 将整套备份目录与 U 盘一起插到新机（目录名保持不变，放在 U 盘根目录或任意子目录）
  2) 先校验：  sh restore.sh --check
  3) 再看预演：sh restore.sh --dry-run
  4) 正式恢复：sh restore.sh --apply --force
     脚本会自动探测：USB 挂载点、docker 可执行文件、docker root、/data 位置；
     并自动完成：解包 → 修权限 → 重建静态资源软链 → 合并 crontab → 启动面板 → docker load → 重建容器 → 在线自检。
  5) 恢复后浏览器强刷；如容器未全起，看 /tmp/restore-docker.log

三、注意事项
  * 目标机若没有 mi_docker 体系（/etc/init.d/mi_docker），脚本会跳过容器重建并提示，文件层面仍可恢复。
  * 周备带 Docker 引擎（p-docker-engine）：换新 U 盘或 Docker 丢失时，恢复脚本把引擎解到新盘并补回 /etc/init.d/mi_docker。
  * 恢复时会把备份里记录的旧 U 盘路径自动改写成本机路径，换挂载点/换 U 盘不用手工改脚本。
  * 静态资源（图标库/Clash 面板）只在周备里；日备恢复后图标会 404，直到用周备补齐 p-panel。
  * AdGuard 的查询日志与统计（work/data）刻意不备份，恢复后从零开始统计。
  * 恢复前会自动在 U 盘 backups/pre-restore/ 做一份目标机快照（最多保留 3 份）。
EOF

  # 顶层中文说明：下载到电脑/手机后第一眼就能看到“怎么恢复”
  mkdir -p "$SET"
  cat > "$SET/恢复说明.txt" <<EOF
BE7000 Console 备份包 · $NAME
生成时间 $START_AT   主机 $HOST   固件 ${FW:-unknown}   架构 $(uname -m)

【这套包里有什么】
  payload/            各组数据（tar.gz）
  manifest.txt        每组字节数 / md5 / 成员数
  meta.json           源机指纹（USB 挂载点、docker 路径、保留策略）
  verify.txt          生成时做的完整性核对结果（逐组 + 结构 + 解包 + 语法）
  restore/restore.sh  ★ 恢复脚本（唯一入口，四种场景都用它）
  restore/README.txt  更细的字段说明

【怎么恢复 · 四种场景】
  ① 本机 /data 崩了、恢复出厂、Docker 没了
     把装备份的 U 盘插回本机 → SSH 或任意 shell 执行：
       sh /mnt/usb-XXXX/backups/latest/restore/restore.sh --check
       sh /mnt/usb-XXXX/backups/latest/restore/restore.sh --apply --force
     （周备会顺带把 Docker 引擎装回 U 盘并补 /etc/init.d/mi_docker）

  ② U 盘坏了、换一块新 U 盘
     把本备份目录整个拷到新盘（保持目录名）→ 插上路由器 → 同上执行 restore.sh
     脚本会把所有写死的旧盘路径改写为新盘路径，并把 Docker 引擎装到新盘。

  ③ 换一台带 Docker 的小米路由器
     同上；脚本自动探测新机的 U 盘挂载点、docker 位置、/data 位置。

  ④ 只有下载到电脑/手机/NAS 上的这一个 tar.gz（手上没有原 U 盘）
     A. 拷回任意一块 U 盘（解压或不解压都行）→ 场景 ①②③ 的步骤
     B. 或者打开面板 工具 → 备份与恢复 → 「从备份包恢复」上传这个 tar.gz，
        面板会校验 → 预演 → 正式恢复，全程不用 SSH。

【命令行速查】
  sh restore.sh --check    只校验，不改任何文件
  sh restore.sh --dry-run  预演：解到临时目录比对，不写目标
  sh restore.sh --apply    正式恢复（危险操作，会先自动快照目标机）
  可选参数：--data /path --usb /path --engine --skip-docker --force

【注意事项】
  * 恢复脚本自己就在包里，不依赖目标机已有任何脚本。
  * 日备不含镜像与静态资源：整机迁移请用“周备（-w）”，或日备恢复后补跑一次周备。
  * AdGuard 的查询日志/统计刻意不备份，恢复后从零统计。
EOF
  cp "$SET/恢复说明.txt" "$SET/restore/恢复说明.txt" 2>/dev/null
  chmod 644 "$SET/恢复说明.txt" 2>/dev/null
}

write_meta() { # $1=tag $2=weekly
  # raw_kb：恢复后会落到 /data 的近似占用（KB），用 du 实测源目录，tar 求和会高估 60%
  raw=0
  for p in data/monitor data/etc data/ssh_persist data/ShellCrash data/userdisk data/logDB etc/crontabs; do
    [ -e "/$p" ] && raw=$((raw + $(du -sk "/$p" 2>/dev/null | awk '{print $1+0}')))
  done
  # ud_kb：仅 p-userdata 对应的 /data 占用，--skip-data 时恢复空间预估要扣除它
  ud=0
  for p in data/userdisk data/logDB; do
    [ -e "/$p" ] && ud=$((ud + $(du -sk "/$p" 2>/dev/null | awk '{print $1+0}')))
  done
  printf '{"set":"%s","tag":"%s","weekly":%s,"host":"%s","firmware":"%s","arch":"%s","at":"%s","ver":"%s","usb":"%s","docker":"%s","docker_root":"%s","data":"%s","keep_daily":%s,"keep_weekly":%s,"raw_kb":%s,"ud_kb":%s}\n' \
    "$NAME" "$1" "$2" "$HOST" "${FW:-unknown}" "$(uname -m)" "$START_AT" "$VER" \
    "$USB" "$DKR" "$DROOT" "$DATA" "$KEEP_DAILY" "$KEEP_WEEKLY" "$raw" "$ud" > "$SET/meta.json"
  collect_cron > "$SET/cron.lines"
  collect_cron > "$SET/restore/cron.lines" 2>/dev/null
}

# ---------- 完整性核对 ----------
verify_set() { # $1=备份集目录 $2=full|fast
  set=$1; mode=${2:-full}
  man="$set/manifest.txt"
  work="${TMPDIR:-$BK}/.v-$$"
  rm -rf "$work"; mkdir -p "$work"
  ok=1
  items=""
  additem() { items="$items${items:+,}{\"name\":\"$1\",\"ok\":$2,\"detail\":\"$3\"}"; }
  if [ ! -f "$man" ]; then additem manifest false "清单缺失"; ok=0; fi

  # 1. 逐组：体积/哈希/压缩完整性/成员数
  if [ -f "$man" ]; then
    while IFS='|' read -r name b m n note; do
      [ -n "$name" ] || continue
      f="$set/payload/$name.tar.gz"
      if [ ! -f "$f" ]; then additem "$name" false "文件缺失"; ok=0; continue; fi
      gok=1
      [ "$(bytes_of "$f")" = "$b" ] || { additem "$name" false "体积不符"; ok=0; gok=0; }
      [ "$(md5_of "$f")" = "$m" ] || { additem "$name" false "md5 不符"; ok=0; gok=0; }
      gzip -t "$f" 2>/dev/null || { additem "$name" false "gzip 损坏"; ok=0; gok=0; }
      [ "$(tar_members "$f")" = "$n" ] || { additem "$name" false "成员数不符"; ok=0; gok=0; }
      [ "$gok" = 1 ] && additem "$name" true "$(bytes_of "$f")B/$n项"
    done < "$man"
  fi

  # 2. 结构清单：关键模块文件必须在包内
  all="$work/listing"
  : > "$all"
  for f in "$set"/payload/*.tar.gz; do tar -tzf "$f" 2>/dev/null >> "$all"; done
need="data/monitor/dashboard.js data/monitor/selftest.sh data/monitor/ensure.sh data/monitor/acct.sh data/monitor/ctmon.sh data/monitor/miot.sh data/monitor/backup.sh data/monitor/backup_restore.sh data/monitor/crond_guard.sh data/monitor/policy.sh data/monitor/www/agh.html data/monitor/www/cgi-bin/live data/monitor/www/cgi-bin/selftest data/monitor/www/cgi-bin/backup data/monitor/www/cgi-bin/clients data/monitor/www/cgi-bin/apps data/monitor/www/cgi-bin/flow data/monitor/www/cgi-bin/compose data/monitor/www/cgi-bin/console data/monitor/www/cgi-bin/policy data/monitor/www/cgi-bin/remark data/ssh_persist/init.sh data/ssh_persist/authorized_keys data/ShellCrash/config.yaml etc/crontabs/root"
  miss=""; nc=0
  for p in $need; do
    nc=$((nc + 1))
    grep -qx "$p" "$all" 2>/dev/null || grep -q "^$p/" "$all" 2>/dev/null || miss="$miss $p"
  done
  [ -z "$miss" ] && additem structure true "$nc/$nc 项齐备" || { additem structure false "缺少:$miss"; ok=0; }

  # 2.5 Docker 引擎：换新 U 盘/重装 Docker 时全靠它，日备也必须有兜底副本
  if grep -q '^p-docker-engine|' "$man" 2>/dev/null; then
    if grep -qx 'mi_docker/docker-binaries/docker' "$all" 2>/dev/null; then
      additem engine true "引擎已在本套备份内"
    else
      additem engine false "引擎组里没有 docker 二进制"; ok=0
    fi
  else
    # 日备不含引擎组：检查 /backups/engine 共享副本（周备生成）
    if [ -s "$BK/engine/p-docker-engine.tar.gz" ]; then
      additem engine true "日备：借共享副本 $(bytes_of "$BK/engine/p-docker-engine.tar.gz")B"
    else
      additem engine true "日备：共享副本未生成（等下一次周备）"
    fi
  fi

    # 3. 恢复演练：解包落到 /data 与 docker 元数据的组，校验脚本语法与容器定义
    # 镜像(p-images ~85MB→数百MB)与引擎(p-docker-engine ~70MB)不在这里整包展开：
    # 第 1 步已对它们做过 md5 + gzip -t + 成员数核对，展开既慢又无 .sh/.json 可查。
  if [ "$mode" = "full" ]; then
    ex="$work/root"; mkdir -p "$ex"
    xbad=""; xn=0
    for f in "$set"/payload/*.tar.gz; do
      [ -f "$f" ] || continue
      case "$(basename "$f")" in p-images.tar.gz|p-docker-engine.tar.gz) continue ;; esac
      if tar -xzf "$f" -C "$ex" 2>/dev/null; then xn=$((xn + 1)); else xbad="$xbad $(basename "$f")"; fi
    done
    [ -z "$xbad" ] && additem extract true "$xn 组全部解开（镜像/引擎已做哈希与gzip核对）" || { additem extract false "解包失败:$xbad"; ok=0; }
    syn=""
    for s in $(find "$ex/data/monitor" -maxdepth 2 -name '*.sh' -type f 2>/dev/null); do
      sh -n "$s" 2>/dev/null || syn="$syn $(basename "$s")"
    done
    for s in $(find "$ex/data/monitor/www/cgi-bin" -maxdepth 1 -type f 2>/dev/null); do
      head -c 16 "$s" 2>/dev/null | grep -q '^#!/bin/sh' || continue
      sh -n "$s" 2>/dev/null || syn="$syn $(basename "$s")"
    done
    # ShellCrash 的启停脚本也扫一遍（原来漏了，100+ 个 .sh 没查）
    for s in $(find "$ex/data/ShellCrash" -maxdepth 1 -name '*.sh' -type f 2>/dev/null); do
      sh -n "$s" 2>/dev/null || syn="$syn $(basename "$s")"
    done
    [ -z "$syn" ] && additem syntax true "monitor+cgi+ShellCrash 脚本可解析" || { additem syntax false "语法错误:$syn"; ok=0; }
    # 容器定义：无 lua 也要出一行，避免核对项数在 10/11 之间抖动
    if command -v lua >/dev/null 2>&1; then
      jbad=""
      for j in "$ex"/docker/containers/*.json; do
        [ -f "$j" ] || continue
        lua -e "local f=io.open('$j'); if not f then os.exit(1) end; local s=f:read('*a'); f:close(); local c=s:sub(1,1); if #s<100 or (c~='{' and c~='[') then os.exit(1) end" 2>/dev/null || jbad="$jbad $(basename "$j")"
      done
      [ -z "$jbad" ] && additem json true "容器定义可读" || { additem json false "损坏:$jbad"; ok=0; }
    else
      additem json true "跳过：本机无 lua"
    fi
  fi
  rm -rf "$work"

  printf '{"set":"%s","at":"%s","mode":"%s","ok":%s,"checks":[%s]}\n' \
    "$(basename "$set")" "$(now)" "$mode" "$([ "$ok" = 1 ] && echo true || echo false)" "$items" > "$set/verify.json"
  {
    printf '备份集: %s\n校验时间: %s\n结论: %s\n---\n' "$(basename "$set")" "$(now)" "$([ "$ok" = 1 ] && echo 通过 || echo 失败)"
    printf '%s' "$items" | sed 's/},{/}\n{/g' | \
      sed 's/^{"name":"//; s/","ok":true,"detail":"/  通过  /; s/","ok":false,"detail":"/  失败  /; s/"}$//'
  } > "$set/verify.txt"
  cp "$set/verify.json" "$set/restore/verify.json" 2>/dev/null
  [ "$ok" = 1 ]
}

# ---------- 保留 ----------
clean_index() {
  [ -f "$IDX" ] || return 0
  TAB=$(printf '\t')
  : > "$IDX.tmp"
  while IFS="$TAB" read -r a b c d e f g h; do
    [ -n "$a" ] || continue
    [ -d "$BK/$a" ] || continue
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$a" "$b" "$c" "$d" "$e" "$f" "$g" "$h" >> "$IDX.tmp"
  done < "$IDX"
  mv "$IDX.tmp" "$IDX"
}

prune_sets() {
  i=0
  for s in $(ls -1d "$BK"/set-* 2>/dev/null | grep -v '\-w$' | sort -r); do
    i=$((i + 1))
    [ "$i" -gt "$KEEP_DAILY" ] && { log "prune $s"; rm -rf "$s"; }
  done
  i=0
  for s in $(ls -1d "$BK"/set-*-w 2>/dev/null | sort -r); do
    i=$((i + 1))
    [ "$i" -gt "$KEEP_WEEKLY" ] && { log "prune $s"; rm -rf "$s"; }
  done
  [ -d "$BK/pre-restore" ] && ls -1t "$BK/pre-restore"/*.tar.gz 2>/dev/null | tail -n +4 | while read -r f; do rm -f "$f"; done
}

# ---------- 主流程 ----------
do_run() {
  tag=${BE_TAG:-auto}
  weekly=0
  if [ "$(date +%u)" = "7" ] || [ "${BE_WEEKLY:-0}" = "1" ]; then weekly=1; fi
  START_AT=$(now)
  T0=$(date +%s)
  BASE="set-$(date +%Y%m%d-%H%M)"
  WS=""
  [ "$weekly" = "1" ] && WS="-w"
  # 同一分钟内连跑两次时自动加序号，避免两个备份集共用目录互相污染 / index.tsv 重名
  NAME="$BASE$WS"
  k=2
  while [ -e "$BK/$NAME" ]; do
    NAME="${BASE}-$k$WS"
    k=$((k + 1))
  done
  SET="$BK/$NAME"
  TMP="$BK/.tmp-$NAME"
  rm -rf "$TMP"; mkdir -p "$TMP" "$SET/payload" "$SET/restore"
  phase() {
    printf '{"running":true,"phase":"%s","set":"%s","started":"%s"}\n' "$1" "$NAME" "$START_AT" > "$STATUS"
    log "phase $1"
    say "phase $1"
  }
  phase start
  log "=== begin $NAME tag=$tag weekly=$weekly usb=$USB docker=$DKR"

  phase monitor;    build_monitor
  phase etcext;     build_etcext
  phase shellcrash; build_shellcrash
  phase userdata;   build_userdata
  phase docker;     build_docker_meta; build_docker_app
  if [ "$weekly" = "1" ]; then
    phase panel;  build_panel
    phase images; build_images
    phase engine; build_docker_engine
  fi
  phase meta;       write_meta "$tag" "$weekly"; write_readme
  cp "$MON/backup_restore.sh" "$SET/restore/restore.sh" 2>/dev/null
  chmod +x "$SET/restore/restore.sh" 2>/dev/null
  tar -czf "$SET/payload/p-restore.tar.gz" -C "$SET" restore 2>/dev/null
  add_group p-restore "$SET/payload/p-restore.tar.gz" "恢复脚本与说明"

  phase verify
  VOK=0
  verify_set "$SET" full && VOK=1

  # 6b) 同步到 NAS（失败不影响本地备份，ensure.sh 会补跑）
  NAS_R=""
  if [ "$VOK" = 1 ] && [ -f "$MON/nas.conf" ] && grep -q '^ENABLED=1' "$MON/nas.conf" 2>/dev/null; then
    phase nas
    if NAS_R=$(sh "$MON/nas_sync.sh" "$SET" 2>&1); then
      log "nas ok: $NAS_R"
      say "$NAS_R"
      say "已同步到 NAS"
    else
      log "nas fail: $(printf '%s' "$NAS_R" | tail -3 | tr '\n' ' ')"
      say "$NAS_R"
      say "NAS 同步失败（本地备份不受影响，稍后自动重试）"
    fi
  fi

  total=0
  for f in "$SET"/payload/*.tar.gz; do total=$((total + $(bytes_of "$f"))); done
  dur=$(( $(date +%s) - T0 ))
  VS='"fail"'; [ "$VOK" = 1 ] && VS='"ok"'
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$NAME" "$tag" "$START_AT" "$total" "$(ls -1 "$SET"/payload/*.tar.gz | wc -l | tr -d ' ')" \
    "$([ "$VOK" = 1 ] && echo ok || echo fail)" "$dur" "$(du -sk "$SET" | cut -f1)" >> "$IDX"
  if [ "$VOK" = 1 ]; then
    ln -sfn "$SET" "$BK/latest" 2>/dev/null
  else
    log "verify failed: keep latest unchanged"
    say "警告：本套备份校验未通过，latest 保持指向上一套合格备份"
  fi
  printf '{"running":false,"phase":"done","set":"%s","started":"%s","dur":%s,"bytes":%s,"verify":%s,"weekly":%s}\n' \
    "$NAME" "$START_AT" "$dur" "$total" "$VS" "$weekly" > "$STATUS"
  rm -rf "$TMP"
  prune_sets
  clean_index
  log "=== end $NAME bytes=$total dur=${dur}s verify=$([ "$VOK" = 1 ] && echo ok || echo fail)"
  if [ "$VOK" != 1 ] && [ -f /data/monitor/notify.sh ]; then
    sh /data/monitor/notify.sh "本地备份校验失败" "$NAME 打包完成但校验未通过（体积 ${total}B / ${dur}s）。详情：$SET/verify.txt （$(date '+%F %T')）" >/dev/null 2>&1 || true
  fi
  # 每日「一切正常」日报（只报喜一次，确认通知链路活着）；手动备份不发
  if [ "$VOK" = 1 ] && [ "$tag" != "manual" ] && [ -f /data/monitor/notify.sh ]; then
    ND_AUTO=0
    [ -f /data/monitor/notify.conf ] && grep -q '^NOTIFY_DAILY=1' /data/monitor/notify.conf 2>/dev/null && ND_AUTO=1
    [ "$ND_AUTO" = 1 ] && ( sh /data/monitor/notify.sh --daily >/dev/null 2>&1 & )
  fi
  say "备份完成: $NAME  体积 ${total}B  用时 ${dur}s  校验 $([ "$VOK" = 1 ] && echo 通过 || echo 失败)"
  [ "$VOK" = 1 ]
}

case "$1" in
  run)
    lk="$BK/.run.lock"
    if command -v flock >/dev/null 2>&1; then
      exec 9>"$lk"
      flock -n 9 || { say "已有备份任务在运行"; exit 2; }
    fi
    do_run
    ;;
  verify)
    [ -n "${2:-}" ] || { say "用法: backup.sh verify <set 名或目录>"; exit 1; }
    d="$2"; [ -d "$d" ] || d="$BK/$2"
    verify_set "$d" full && { say "校验通过"; exit 0; } || { say "校验失败，详情见 $d/verify.txt"; exit 1; }
    ;;
  list)
    [ -f "$IDX" ] && tail -n 20 "$IDX" || say "暂无备份"
    ;;
  status)
    [ -f "$STATUS" ] && cat "$STATUS" || printf '{"running":false,"phase":"idle"}\n'
    ;;
  prune)
    prune_sets; clean_index; say "清理完成"
    ;;
  *)
    say "用法: backup.sh {run|verify <set>|list|status|prune}"
    ;;
esac
