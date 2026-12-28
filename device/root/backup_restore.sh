#!/bin/sh
# BE7000 Console 备份恢复器（随每套备份一起分发，自带校验）
#
#   ./restore.sh --check      只校验备份是否完整（默认动作）
#   ./restore.sh --dry-run    解包到临时目录并对比目标机现状，不写任何目标路径
#   ./restore.sh --apply      执行恢复（换机迁移就用这个）
#
# 选项：
#   --set DIR      备份集目录（默认：本脚本所在目录的上一级）
#   --data DIR     目标机 /data（默认 /data）
#   --usb DIR      目标机 USB 根（默认自动探测 /mnt/usb-*）
#   --docker BIN   docker 可执行文件（默认自动探测）
#   --skip-docker  不重建容器（只恢复文件）
#   --skip-images  跳过 docker load 镜像
#   --skip-data    不恢复流量账本/日志（p-userdata）
#   --engine       强制重新解包备份里的 Docker 引擎（默认已有则跳过）
#   --force        目标机已有面板时仍然覆盖（会先做快照）
#   --quiet        只输出结论
#
# 迁移到另一台带 Docker 的小米路由器：
#   1) 把整套备份目录拷到新机的 U 盘（保持目录名）
#   2) sh restore.sh --check   先确认包完整
#   3) sh restore.sh --apply   自动探测环境并恢复
#   脚本会自行处理：USB 挂载点差异、docker 可执行文件位置、静态资源软链、crontab 合并。

VER=2.0
SET=""
DATA=/data
USB=""
DOCKER=""
MODE=check
SKIP_DOCKER=0
SKIP_IMAGES=0
SKIP_DATA=0
SKIP_ENGINE=0
FORCE=0
QUIET=0

say() { [ "$QUIET" = 1 ] || printf '%s\n' "$*"; }
warn() { printf '[warn] %s\n' "$*" >&2; }
die() { printf '[fail] %s\n' "$*" >&2; exit 1; }
now() { date '+%F %T'; }

src=$0
while [ $# -gt 0 ]; do
  case "$1" in
    --check) MODE=check ;;
    --dry-run) MODE=dry ;;
    --apply) MODE=apply ;;
    --set) shift; SET=$1 ;;
    --data) shift; DATA=$1 ;;
    --usb) shift; USB=$1 ;;
    --docker) shift; DOCKER=$1 ;;
    --skip-docker) SKIP_DOCKER=1 ;;
    --skip-images) SKIP_IMAGES=1 ;;
    --skip-data) SKIP_DATA=1 ;;
    --engine) SKIP_ENGINE=1 ;;
    --force) FORCE=1 ;;
    --quiet) QUIET=1 ;;
    -h|--help) sed -n '2,30p' "$src"; exit 0 ;;
    *) die "未知参数: $1" ;;
  esac
  shift
done

# ---------- 环境探测 ----------
detect_usb() {
  for d in /mnt/usb-* /mnt/*; do
    [ -d "$d" ] || continue
    case "$d" in /mnt/usb-*) ;; *) continue ;; esac
    if [ -d "$d/mi_docker" ] || [ -d "$d/panel" ] || [ -d "$d/backups" ] || [ -d "$d/docker" ]; then
      printf '%s' "$d"; return 0
    fi
  done
  printf ''
}
[ -z "$USB" ] && USB=$(detect_usb)

# 备份集目录：优先用 --set；否则看脚本是否在 <set>/restore/restore.sh；
# 若从 /data/monitor/backup_restore.sh 直接调用，则自动回落到最新一套合格备份 latest
if [ -z "$SET" ]; then
  up=$(cd "$(dirname "$src")/.." 2>/dev/null && pwd)
  if [ -n "$up" ] && [ -d "$up/payload" ]; then
    SET=$up
  elif [ -n "$USB" ] && [ -e "$USB/backups/latest/payload" ]; then
    SET=$(cd "$USB/backups/latest" 2>/dev/null && pwd -P)
    say "未指定 --set，使用最新合格备份: $SET"
  else
    SET=$up
  fi
fi
[ -d "$SET/payload" ] || die "找不到备份主体: $SET/payload（可用 --set DIR 指定备份集）"
NAME=$(basename "$SET")
ROOT=$(dirname "$DATA")
md5_of() { md5sum "$1" 2>/dev/null | cut -d' ' -f1; }
bytes_of() { wc -c < "$1" 2>/dev/null | tr -d ' '; }
pay_bytes() { total=0; for f in "$SET"/payload/*.tar.gz; do [ -f "$f" ] && total=$((total + $(bytes_of "$f"))); done; printf '%s' "$total"; }

# ---------- 1. 校验 ----------
do_check() {
  say "备份集: $NAME"
  [ -f "$SET/meta.json" ] && say "元数据: $(cat "$SET/meta.json")"
  [ -f "$SET/manifest.txt" ] || die "manifest.txt 缺失，备份不可用"
  bad=0; n=0; all=""
  while IFS='|' read -r g b m c note; do
    [ -n "$g" ] || continue
    n=$((n + 1))
    f="$SET/payload/$g.tar.gz"
    if [ ! -f "$f" ]; then warn "$g 缺失"; bad=$((bad + 1)); continue; fi
    if [ "$(md5_of "$f")" != "$m" ]; then warn "$g md5 不符（文件损坏或被改）"; bad=$((bad + 1)); fi
    gzip -t "$f" 2>/dev/null || { warn "$g gzip 损坏"; bad=$((bad + 1)); }
    cnt=$(tar -tzf "$f" 2>/dev/null | wc -l | tr -d ' ')
    [ "$cnt" = "$c" ] || { warn "$g 成员数 $cnt≠$c"; bad=$((bad + 1)); }
    tar -tzf "$f" 2>/dev/null >> /tmp/.rst-list.$$ 
    say "  [$g] $(bytes_of "$f")B / ${cnt}项  $note"
  done < "$SET/manifest.txt"
  for p in data/monitor/dashboard.js data/monitor/www/agh.html data/monitor/www/cgi-bin/live data/ssh_persist/init.sh etc/crontabs/root; do
    grep -qx "$p" /tmp/.rst-list.$$ 2>/dev/null || { warn "结构缺失: $p"; bad=$((bad + 1)); }
  done
  rm -f /tmp/.rst-list.$$
  [ "$bad" = 0 ] && { say "校验通过：$n 个组、$(pay_bytes)B"; return 0; }
  say "校验失败：$bad 处问题"
  return 1
}

# ---------- 2. 试运行 ----------
do_dry() {
  do_check || die "备份本身不完整，先修备份"
  tmp=${TMPDIR:-/tmp}/be7000-dry.$$
  rm -rf "$tmp"; mkdir -p "$tmp"
  say "解包到试运行目录 $tmp ..."
  fail=0
  for g in p-monitor p-etcext p-docker-meta; do
    f="$SET/payload/$g.tar.gz"
    [ -f "$f" ] || continue
    tar -xzf "$f" -C "$tmp" 2>/dev/null || { warn "$g 解包失败"; fail=$((fail + 1)); }
  done
  [ "$fail" = 0 ] || die "解包失败，备份不可恢复"
  add=0; chg=0
  for f in $(cd "$tmp" && find . -type f | sed 's|^\./||'); do
    if [ ! -e "$ROOT/$f" ]; then add=$((add + 1))
    elif [ "$(md5_of "$tmp/$f")" != "$(md5_of "$ROOT/$f")" ]; then chg=$((chg + 1)); fi
  done
  say "将新增 $add 个文件，覆盖 $chg 个文件（目标根: $ROOT）"
  for s in $(find "$tmp/data/monitor" -maxdepth 2 -name '*.sh' 2>/dev/null); do
    sh -n "$s" 2>/dev/null || warn "语法可疑: $(basename "$s")"
  done
  rm -rf "$tmp"
  say "试运行结束（未写入任何目标路径）"
  return 0
}

# ---------- 3. 实际恢复 ----------
meta_key() { sed -n "s/.*\"$1\":\"\\([^\"]*\\)\".*/\\1/p" "$SET/meta.json" 2>/dev/null | head -1; }

pre_snapshot() {
  bk="$USB/backups/pre-restore"
  mkdir -p "$bk" 2>/dev/null || return 0
  f="$bk/pre-$(date +%Y%m%d-%H%M%S).tar.gz"
  say "恢复前快照: $f"
  ( cd "$ROOT" && tar -czf "$f" data/monitor data/ssh_persist data/etc etc/crontabs 2>/dev/null ) || warn "恢复前快照未完整写入 USB（继续恢复）"
  # 只保留最近 3 份快照
  ls -1t "$bk"/pre-*.tar.gz 2>/dev/null | tail -n +4 | while IFS= read -r old; do rm -f "$old"; done
  return 0
}

fix_perms() {
  chmod +x "$DATA"/monitor/*.sh 2>/dev/null
  chmod +x "$DATA"/monitor/www/cgi-bin/* 2>/dev/null
  chmod 700 "$DATA/ssh_persist" 2>/dev/null
  chmod 600 "$DATA"/ssh_persist/* 2>/dev/null
  # init.sh 必须可执行（crontab 里直接执行 /data/ssh_persist/init.sh），否则 cron 每 5 分钟 Permission denied
  chmod 700 "$DATA"/ssh_persist/init.sh 2>/dev/null
  chmod +x "$DATA"/ssh_persist/*.sh 2>/dev/null
  chmod +x "$USB"/mi_docker/docker-binaries/* 2>/dev/null
}

# 备份里若有 Docker 引擎（周备），解到当前 U 盘的 mi_docker 下
restore_engine() {
  f="$SET/payload/p-docker-engine.tar.gz"
  if [ ! -f "$f" ]; then
    # 日备不带引擎；U 盘上有一份共享副本（周备留下），临时借用
    shared="$(dirname "$SET")/engine/p-docker-engine.tar.gz"
    [ -f "$shared" ] && f="$shared"
  fi
  [ -f "$f" ] || { say "备份未包含 Docker 引擎（该套非周备，且 U 盘无共享副本），容器需要目标机自备 docker"; return 0; }
  if [ -x "$USB/mi_docker/docker-binaries/docker" ] && [ "$SKIP_ENGINE" != 1 ]; then
    say "目标 U 盘已有 Docker 引擎，跳过引擎解包（--engine 可强制覆盖）"
  else
    say "解包 Docker 引擎 → $USB/mi_docker"
    mkdir -p "$USB/mi_docker/docker-binaries" 2>/dev/null
    tar -xzf "$f" -C "$USB" 2>/dev/null || warn "Docker 引擎解包有告警"
    chmod +x "$USB"/mi_docker/docker-binaries/* 2>/dev/null
  fi
  # 引擎配套：把 mi_docker 的 init/config 留在 U 盘，供 ensure.sh 在 /etc 被重置后自愈
  [ -d "$USB/mi_docker/system" ] && say "引擎配套文件: $USB/mi_docker/system"
  install_docker_init
}

# /etc 是 ramfs，系统崩溃/重启后 mi_docker 的 init 会丢；能从 U 盘补就补上
install_docker_init() {
  [ "$DATA" = "/data" ] || return 0
  for p in init.d_mi_docker config_mi_docker; do
    src="$USB/mi_docker/system/$p"
    [ -f "$src" ] || continue
    if [ "$p" = "init.d_mi_docker" ]; then
      dst=/etc/init.d/mi_docker
      [ -f "$dst" ] && continue
      cp "$src" "$dst" 2>/dev/null && chmod +x "$dst" && ln -sf ../init.d/mi_docker /etc/rc.d/S99mi_docker 2>/dev/null && say "已恢复 /etc/init.d/mi_docker"
    else
      dst=/etc/config/mi_docker
      [ -f "$dst" ] && continue
      cp "$src" "$dst" 2>/dev/null && say "已恢复 /etc/config/mi_docker"
    fi
  done
}

# 备份来自另一台 U 盘/另一台机器时，把文本文件里的旧 USB 根路径改成本机路径
rewrite_paths() {
  old=$(meta_key usb)
  [ -n "$old" ] || return 0
  [ "$old" = "$USB" ] && return 0
  [ -z "$USB" ] && return 0
  say "路径改写：$old → $USB"
  n=0
  # 跳过二进制文件（grep -I），防止误改图片/二进制；同时改写 data/etc 下的配置
  old_s=$(printf '%s' "$old" | sed 's/[\\&#]/\\&/g')
  new_s=$(printf '%s' "$USB" | sed 's/[\\&#]/\\&/g')
  dirs="$DATA/monitor $DATA/ssh_persist"
  [ -d "$DATA/etc" ] && dirs="$dirs $DATA/etc"
  for f in $(grep -rlI "$old" $dirs 2>/dev/null | head -300); do
    sed -i "s#$old_s#$new_s#g" "$f" 2>/dev/null && n=$((n + 1))
  done
  say "已改写 $n 个文件"
}

fix_links() {
  # 面板静态资源在 USB 上，/data 侧放软链（与出厂部署一致）
  for pair in "icons:panel/icons" "zash:panel/zash" "icons-lib:panel/icons-lib"; do
    lname=${pair%%:*}; tname=${pair#*:}
    [ -e "$USB/$tname" ] || continue
    if [ -d "$DATA/monitor/www/$lname" ] && [ ! -L "$DATA/monitor/www/$lname" ]; then
      rm -rf "$DATA/monitor/www/$lname" 2>/dev/null
    fi
    ln -sfn "$USB/$tname" "$DATA/monitor/www/$lname" 2>/dev/null
  done
}

merge_cron() {
  if [ "$DATA" != "/data" ]; then
    say "目标不是 /data（演练模式），跳过 crontab 合并"
    return 0
  fi
  [ -f "$SET/cron.lines" ] || return 0
  cur=$(crontab -l 2>/dev/null)
  added=0
  while IFS='' read -r line; do
    case "$line" in ''|\#*) continue ;; esac
    # 只接受时间字段合法的行，防止残缺行/注释后缀污染 crontab
    printf '%s\n' "$line" | awk 'NF<6{exit 1} {for(i=1;i<=5;i++) if($i !~ /^[0-9*,\/-]+$/) exit 1; exit 0}' || { warn "跳过非法 crontab 行: $line"; continue; }
    printf '%s\n' "$cur" | grep -Fqx "$line" && continue
    cur="$cur
$line"
    added=$((added + 1))
  done < "$SET/cron.lines"
  if [ "$added" -gt 0 ]; then
    printf '%s\n' "$cur" > /tmp/.cron.$$
    crontab /tmp/.cron.$$ 2>/dev/null && say "crontab 合并 $added 条" || warn "crontab 写入失败（可手动 crontab -e）"
    rm -f /tmp/.cron.$$
  fi
}

start_services() {
  if [ "$DATA" != "/data" ]; then
    say "目标不是 /data（演练模式），跳过服务启动"
    return 0
  fi
  say "启动面板服务..."
  [ -x "$DATA/monitor/start.sh" ] && "$DATA/monitor/start.sh" >>/tmp/restore-start.log 2>&1
  [ -x "$DATA/monitor/ensure.sh" ] && "$DATA/monitor/ensure.sh" >>/tmp/restore-start.log 2>&1
  [ -f /etc/init.d/mi_docker ] && { /etc/init.d/mi_docker restart >>/tmp/restore-start.log 2>&1; say "mi_docker 已重启"; }
}

restore_docker() {
  [ "$SKIP_DOCKER" = 1 ] && { say "按要求跳过容器重建"; return 0; }
  if [ "$DATA" != "/data" ]; then
    say "目标不是 /data（演练模式），跳过容器重建"
    return 0
  fi
  [ -n "$DOCKER" ] || DOCKER=$(detect_docker)
  if [ -z "$DOCKER" ]; then
    for c in "$USB/mi_docker/docker-binaries/docker" /usr/bin/docker /usr/local/bin/docker; do
      [ -x "$c" ] && DOCKER=$c && break
    done
  fi
  [ -n "$DOCKER" ] || { warn "未找到 docker，跳过容器重建"; return 1; }
  say "docker: $DOCKER"
  i=0
  while [ $i -lt 30 ]; do
    "$DOCKER" info >/dev/null 2>&1 && break
    i=$((i + 1)); sleep 2
  done
  if [ "$SKIP_IMAGES" != 1 ] && [ -f "$SET/payload/p-images.tar.gz" ]; then
    # 关键：/tmp 是 tmpfs（吃内存，本机可用内存仅约 180MB），不能把整包镜像解到 /tmp 导致 OOM。
    # 改在 U 盘上每次只临时展开 1 个镜像 → docker load → 立即删除，再处理下一个。
    tmpi="$USB/backups/.restore-img.$$"
    rm -rf "$tmpi"; mkdir -p "$tmpi"
    tar -tzf "$SET/payload/p-images.tar.gz" 2>/dev/null | grep '\.tar$' > "$tmpi/list"
    while IFS= read -r m; do
      [ -n "$m" ] || continue
      case "$m" in *../*|/*) warn "跳过可疑归档路径 $m"; continue ;; esac
      say "load $(basename "$m")"
      if tar -xzf "$SET/payload/p-images.tar.gz" -C "$tmpi" "$m" 2>/dev/null; then
        if [ -f "$tmpi/$m" ]; then
          "$DOCKER" load -i "$tmpi/$m" >/dev/null 2>&1 || warn "load 失败 $(basename "$m")"
          rm -f "$tmpi/$m"
        else
          warn "归档内缺少 $m"
        fi
      else
        warn "解出镜像失败 $(basename "$m")"
      fi
    done < "$tmpi/list"
    rm -rf "$tmpi"
  fi
  tmpm=${TMPDIR:-/tmp}/be7000-meta.$$
  rm -rf "$tmpm"; mkdir -p "$tmpm"
  tar -xzf "$SET/payload/p-docker-meta.tar.gz" -C "$tmpm" 2>/dev/null
  for r in "$tmpm"/docker/run-*.sh; do
    [ -f "$r" ] || continue
    cn=$(basename "$r" .sh | sed 's/^run-//')
    say "重建容器 $cn"
    sed "s#@@USB@@#$USB#g" "$r" > "$tmpm/run.tmp"
    # 兼容旧备份生成的 run 脚本：修正 -p 9001:$p（变量未展开）与多余 /tcp；网络模式缺失时按 inspect JSON 补 --network
    sed -i 's#/tcp##g; s#/udp##g' "$tmpm/run.tmp" 2>/dev/null
    if grep -q ':\$p' "$tmpm/run.tmp" 2>/dev/null && [ -f "$tmpm/docker/containers/$cn.json" ]; then
      cpnum=$(sed -n 's/.*"\([0-9][0-9]*\)\/\(tcp\|udp\)":\[.*"HostPort":"[0-9][0-9]*".*/\1/p' "$tmpm/docker/containers/$cn.json" 2>/dev/null | head -1)
      [ -n "$cpnum" ] && sed -i "s#:\\\$p#$cpnum#g" "$tmpm/run.tmp"
    fi
    if ! grep -q -- '--network' "$tmpm/run.tmp" 2>/dev/null && [ -f "$tmpm/docker/containers/$cn.json" ]; then
      nmode=$(sed -n 's/.*"NetworkMode":"\([^"]*\)".*/\1/p' "$tmpm/docker/containers/$cn.json" 2>/dev/null | head -1)
      [ -n "$nmode" ] && [ "$nmode" != "default" ] && sed -i "s# run -d --name # run -d --network $nmode --name #" "$tmpm/run.tmp"
    fi
    DOCKER="$DOCKER" USB="$USB" sh "$tmpm/run.tmp" >>/tmp/restore-docker.log 2>&1 \
      || warn "容器重建失败: $cn，详见 /tmp/restore-docker.log"
  done
  rm -rf "$tmpm"
  "$DOCKER" ps -a --format '{{.Names}}|{{.Status}}' 2>/dev/null | while IFS='|' read -r n s; do say "  $n  $s"; done
  return 0
}

switch_ui() {
  [ "$SKIP_DOCKER" = 1 ] && return 0
  [ "$DATA" = "/data" ] || return 0
  v2="$DATA/monitor/v2"
  [ -f "$v2/index.html" ] || { say "备份里没有前端产物 v2，跳过前端切换"; return 0; }
  [ -n "$DOCKER" ] || DOCKER=$(detect_docker)
  [ -n "$DOCKER" ] || return 0
  "$DOCKER" ps --format '{{.Names}}' 2>/dev/null | grep -qx simple-docker || { warn "simple-docker 未运行，跳过前端切换"; return 0; }
  say "切换到备份里的面板前端..."
  "$DOCKER" exec simple-docker sh -c 'S=/app/SimpleDocker/static; rm -rf $S/assets $S/v2; mkdir -p $S/v2' >/dev/null 2>&1
  "$DOCKER" cp "$v2/." simple-docker:/app/SimpleDocker/static/v2/ >/dev/null 2>&1
  if "$DOCKER" exec simple-docker sh -c 'S=/app/SimpleDocker/static; cp -r $S/v2/assets $S/assets; cp $S/v2/index.html $S/index.html' >/dev/null 2>&1; then
    say "前端已切换为备份内版本"
  else
    warn "前端切换失败，可手工执行 tools_deploy 流程"
  fi
  return 0
}

verify_live() {
  if [ "$DATA" != "/data" ]; then
    say "目标不是 /data（演练模式），跳过在线自检"
    return 0
  fi
  say "在线自检..."
  c1=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:9002/" 2>/dev/null)
  c2=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:9001/" 2>/dev/null)
  say "  面板 :9002 → ${c1:-timeout}   控制台 :9001 → ${c2:-timeout}"
  [ "$c1" = 200 ] && [ "$c2" = 200 ] && return 0
  printf '[fail] 在线自检未通过（:9002=%s :9001=%s），服务未全部就绪，查看 /tmp/restore-start.log\n' "${c1:-timeout}" "${c2:-timeout}" >&2
  return 1
}

do_apply() {
  do_check || die "备份不完整，拒绝恢复（先修备份或换一套）"
  [ -n "$USB" ] || die "未探测到 USB 存储，请用 --usb 指定"
  if [ ! -d "$DATA" ]; then
    mkdir -p "$DATA" 2>/dev/null || die "--data 指定的目录不存在且无法创建: $DATA"
    say "目标 $DATA 不存在，已创建（系统重装/恢复出厂场景）"
  fi
  if [ -f "$DATA/monitor/dashboard.js" ] && [ "$FORCE" != 1 ]; then
    die "目标机已存在面板（$DATA/monitor/dashboard.js）。确认要覆盖请加 --force"
  fi
  # 空间估算：meta.raw_kb 是源机 /data 的 du 实测占用；--skip-data 时扣除 ud_kb。
  # 覆盖式解包会原地替换同名文件并释放旧块，因此可用容量 = 空闲空间 + 现有目录占用（而不是只比 free）。
  raw=$(sed -n 's/.*"raw_kb":\([0-9][0-9]*\).*/\1/p' "$SET/meta.json" 2>/dev/null | head -1)
  if [ -n "$raw" ] && [ "$raw" -gt 0 ] 2>/dev/null; then
    if [ "$SKIP_DATA" = 1 ]; then
      ud=$(sed -n 's/.*"ud_kb":\([0-9][0-9]*\).*/\1/p' "$SET/meta.json" 2>/dev/null | head -1)
      [ -n "$ud" ] && raw=$((raw - ud)); [ "$raw" -lt 0 ] && raw=0
    fi
    need=$((raw * 115 / 100))
  else
    # 兜底：按目标会落盘的组的真实未压缩字节数求和（而不是压缩包大小×2，文本压缩比常达 3~5 倍）
    grps="p-monitor p-etcext p-shellcrash"
    [ "$SKIP_DATA" != 1 ] && grps="$grps p-userdata"
    need=0
    for g in $grps; do
      [ -f "$SET/payload/$g.tar.gz" ] || continue
      kb=$(tar -tzvf "$SET/payload/$g.tar.gz" 2>/dev/null | awk '$6 ~ /^data\// {s+=$3} END{printf "%d", int(s/1024)}')
      need=$((need + ${kb:-0}))
    done
    need=$((need * 115 / 100))
    [ "$need" -gt 0 ] || need=$(( $(pay_bytes) * 2 / 1024 ))
  fi
  dfline=$(df -k "$DATA" 2>/dev/null | awk 'NR==2{print $2" "$4}')
  tot=${dfline%% *}; free=${dfline#* }
  existing=$(du -sk "$DATA" 2>/dev/null | awk '{print $1+0}')
  if [ -n "$tot" ] && [ "$need" -gt "$tot" ] 2>/dev/null; then
    die "备份解包所需约 ${need}KB，超过目标分区总容量 ${tot}KB（无法装入）"
  fi
  if [ -n "$free" ] && [ "$free" -lt "$need" ] 2>/dev/null; then
    avail=$((free + existing))
    if [ "$avail" -ge "$need" ]; then
      say "空间检查通过：当前空闲 ${free}KB + 可被覆盖复用的现有占用 ${existing}KB = ${avail}KB ≥ 需求约 ${need}KB"
    else
      die "目标分区空间不足: 空闲 ${free}KB（含覆盖复用后 ${avail}KB），需约 ${need}KB（可用 --skip-data 跳过量账本）"
    fi
  fi

  pre_snapshot
  say "开始恢复 → $ROOT   (USB=$USB)"
  apply_bad=0
  # 顺序：配置 → 面板 → ShellCrash → 数据 → 静态资源(app/panel) → Docker 引擎
  # 注意：p-etcext 里的 etc/crontabs 不直接整文件覆盖（否则目标机原有的定时任务会被旧备份冲掉，后面的 merge_cron 也成了摆设），
  # 统一由 merge_cron 逐行合并。
  for g in p-etcext p-monitor p-shellcrash; do
    [ -f "$SET/payload/$g.tar.gz" ] || continue
    say "  解包 $g → $ROOT"
    if [ "$g" = "p-etcext" ]; then
      tar --exclude='etc/crontabs' --exclude='etc/crontabs/*' -xzf "$SET/payload/$g.tar.gz" -C "$ROOT" 2>/dev/null || { warn "$g 解包失败"; apply_bad=$((apply_bad + 1)); }
    else
      tar -xzf "$SET/payload/$g.tar.gz" -C "$ROOT" 2>/dev/null || { warn "$g 解包失败"; apply_bad=$((apply_bad + 1)); }
    fi
  done
  if [ "$SKIP_DATA" != 1 ] && [ -f "$SET/payload/p-userdata.tar.gz" ]; then
    say "  解包 p-userdata → $ROOT"
    tar -xzf "$SET/payload/p-userdata.tar.gz" -C "$ROOT" 2>/dev/null || { warn "p-userdata 解包失败"; apply_bad=$((apply_bad + 1)); }
  fi
  for g in p-docker-app p-panel; do
    [ -f "$SET/payload/$g.tar.gz" ] || continue
    say "  解包 $g → $USB"
    tar -xzf "$SET/payload/$g.tar.gz" -C "$USB" 2>/dev/null || warn "$g 解包有告警"
  done

  if [ ! -f "$DATA/monitor/dashboard.js" ]; then
    printf '[fail] 提取结果不在 %s/monitor（备份内路径前缀是 data/）\n' "$DATA" >&2
    apply_bad=$((apply_bad + 1))
  fi
  fix_perms
  rewrite_paths
  restore_engine
  fix_links
  merge_cron
  start_services
  restore_docker
  switch_ui
  verify_live || apply_bad=$((apply_bad + 1))
  if [ "$apply_bad" -gt 0 ]; then
    die "恢复失败：有 $apply_bad 处关键步骤未成功，详见上方 [warn]/[fail] 与 /tmp/restore-*.log"
  fi
  say "恢复完成。若浏览器仍显示旧界面，请强刷（Ctrl+F5）。"
  say "备份里的 crontab 行已合并，定时任务会在下一个触发点生效。"
  return 0
}

case "$MODE" in
  check) do_check ;;
  dry)   do_dry ;;
  apply)
    # 防止两次并发 --apply 同时覆盖 /data、crontab 与重建容器
    if command -v flock >/dev/null 2>&1; then
      exec 9>/tmp/.restore-apply.lock
      flock -n 9 || die "已有恢复任务正在执行，请等它完成后再试"
    fi
    do_apply
    ;;
esac
