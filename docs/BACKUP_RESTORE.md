# 备份与恢复

设计目标：**无人值守、可校验、能在另一台路由器上从零恢复**。

## 1 备份集结构

一次备份产出一个目录（U 盘 `$USB/backups/set-YYYYMMDD-HHMM`，周备带 `-w` 后缀）：

```
set-20261203-0345/
├─ manifest.txt       每组的大小/md5/成员数（校验依据）
├─ meta.json          本机硬件信息、USB 路径、组清单、原始体积
├─ cron.lines         当时的面板 cron 行（恢复时合并）
├─ verify.json        校验结果（机器可读）
├─ verify.txt         校验结果（人读）
├─ 恢复说明.txt       ← 下载后第一眼看到的东西
├─ payload/
│   ├─ p-monitor.tar.gz       面板与脚本（含 v2 前端）
│   ├─ p-etcext.tar.gz        系统配置（/data/etc、ssh_persist、crontabs）
│   ├─ p-shellcrash.tar.gz    ShellCrash
│   ├─ p-userdata.tar.gz      用户数据（userdisk、logDB）
│   ├─ p-docker-meta.tar.gz   容器定义（inspect + run 脚本）
│   ├─ p-docker-app.tar.gz    容器应用数据（AdGuard conf、ttyd）
│   ├─ p-restore.tar.gz       恢复器（restore.sh + 说明）
│   ├─ p-panel.tar.gz         图标库 + zash        （仅周备）
│   └─ p-docker-engine.tar.gz Docker 引擎二进制    （仅周备，67 MB）
└─ restore/
    ├─ restore.sh      恢复器（自包含，可在任何 sh 下跑）
    ├─ 恢复说明.txt
    └─ cron.lines
```

日备约 4.1 MB（不含 panel/images/engine），周备约 170 MB。

> 2026-12-04 之前的日备是 7.3 MB：打包清单里混进了目录项，`tar -T` 会对每个目录再递归一次，同一个文件被打成 2~4 份，`acct/` 与 `*.bak` 也绕过了排除规则。修法见 [§2.1](#21-一个把体积抬高一倍的坑)。

另外 `$USB/backups/` 下还有：

- `index.tsv` — 所有备份的索引（名称/类型/时间/大小/校验/耗时）
- `latest` — 指向最新一套的软链
- `engine/p-docker-engine.tar.gz` — 引擎包的共享副本（供日备借用）
- `pre-restore/pre-*.tar.gz` — 恢复前自动拍的快照

## 2 校验（verify）

每次备份完成后跑 `backup.sh verify <set>`。**项数固定**：日备 12 项（7 组 + 5 类检查），周备 15 项（10 组 + 5 类）。

| # | 检查 | 失败含义 |
| --- | --- | --- |
| 1-N | 每组 tar 的 md5 / gzip 完整性 / 成员数 | 包损坏、被截断，或与 manifest 不一致 |
| N+1 | `structure`（20 个关键文件，显示 `20/20`） | 漏打包，恢复会缺东西 |
| N+2 | `engine` | 周备：包里没有 `mi_docker/docker-binaries/docker`（换盘后起不来）；日备：`/backups/engine/` 共享副本是否就位 |
| N+3 | `extract` | **全部** payload 解包失败 |
| N+4 | `syntax` | `monitor` / `cgi-bin` / ShellCrash 的脚本过不了 `sh -n` |
| N+5 | `json` | 容器定义 JSON 读不出来（无 `lua` 时该行仍出现，标「跳过」） |

结果写 `verify.json`（机器读，`checks[]`）与 `verify.txt`（人读，每行「组名 通过 细节」）。**校验失败会发微信**（若配了通知）。

面板上「最近一次完整性核对」默认只读 `verify.json` 里已有的结果——**核对时间就是备份生成时间**；只有点「重新核对」才会重跑全量校验。

`ensure.sh` 每 10 分钟会检查最新一套：超过 26 小时没备份、或 verify 失败 → 自动补跑（每小时最多一次）。

### 2.1 一个把体积抬高一倍的坑

```sh
# ✗ 错误：find -print 把目录也写进清单，tar -T 对每个目录再递归一次
find data/monitor \( ...排除... \) -prune -o -print > list
tar -czf p-monitor.tar.gz -T list

# ✓ 正确：只列非目录（软链保留）
find data/monitor \( ...排除... \) -prune -o ! -type d -print > list
```

症状：`p-monitor` 显示 `1304619B/374项`、`p-shellcrash` 显示 `4565614B/572项`（真实应为 `321049B/113项`、`2023747B/165项`），整包 7.62 MB → 4.09 MB。

为什么 `verify` 没报错：manifest 与 tar 是同一次写入算出来的（自证式校验），只能证明「包与清单一致」，不能证明「包内容对」。用第三方口径复核：

```sh
for f in /mnt/usb-*/backups/latest/payload/*.tar.gz; do
  t=$(tar -tzf "$f" | wc -l); u=$(tar -tzf "$f" | sort -u | wc -l)
  printf '%-22s %s/%s %s\n' "$(basename "$f")" "$t" "$u" "$([ "$t" = "$u" ] && echo ok || echo DUP)"
done
```

## 3 三条恢复通道

### 3.1 面板上传（最方便）

浏览器打开 `http://<IP>:9001` → 工具 → 备份与恢复 → 把 `be7000-*.tar.gz` 拖进虚线框。

流程：浏览器 XHR 上传 → CGI 流式落盘（`dd`）→ 比对字节数 → 解包到 `backups/imported/up-*` → 跑全量校验 → 通过后出现「预演 / 正式恢复」按钮。

适合：手上有包、路由器还活着、能连浏览器。

### 3.2 让路由器自己拉（没有浏览器上传能力时）

面板同一个卡片下方：「从地址导入」。填一个 HTTP 地址（你的电脑、NAS、任何静态服务器）或本机路径（`/mnt/usb-xxx/xxx.tar.gz`）。

```sh
curl "http://<IP>:9002/cgi-bin/backup?action=import&src=http%3A%2F%2F192.168.1.10%3A8129%2Fpkg.tar.gz&tk=<token>"
```

也支持带认证：

```sh
...&src=http://nas/share/pkg.tar.gz&usr=user&pwd=pass
```

### 3.3 命令行（最可靠）

```sh
cd /mnt/usb-xxx/set-20261203-0345/restore

sh restore.sh --check            # 只验包，不动系统
sh restore.sh --dry-run          # 预演：列出将新增/覆盖哪些文件、会重启什么
sh restore.sh --apply --force    # 正式恢复
```

`--apply` 的执行顺序：

```
探测（USB / DATA / DOCKER）
  → 解包各 p-* 组
  → 修权限
  → 改写路径（meta 里的旧 USB 根 → 当前 USB）
  → 还原 Docker 引擎（若目标没有）
  → 重建图标/Clash 软链
  → 合并 cron.lines
  → 起服务（uhttpd / ttyd / mi_docker）
  → 重建容器（按 p-docker-meta 里的 run 脚本）
  → 切换前端（docker cp）
  → 在线自检（9002 / 9001）
```

**演练模式**：加 `--data /tmp/xxx --usb /tmp/yyy --skip-docker` 可以在一台机器上把整套恢复流程跑一遍而不碰真实系统。`--apply` 时若 `DATA != /data`，所有"起服务/装 cron/重建容器"的步骤自动跳过。

## 4 四种极端场景怎么走

### 4.1 系统崩了、`/data` 空了

```sh
# U 盘插着，从任意 shell（甚至 recovery）：
mkdir -p /data
cd /mnt/usb-xxx/set-*/restore
sh restore.sh --apply --force
```

恢复器会自动 `mkdir -p /data`、把路径改写成当前 U 盘、重建软链、装 cron、起服务。
验证过：`/data` 实际恢复到 **14.0 MB / 21.1 MB**（50%），13 项断言全过。

### 4.2 换了一块新 U 盘（挂载点变了）

```sh
sh restore.sh --apply --force
# 恢复器会：把 meta 里的旧 USB 根 /mnt/usb-<旧> sed 成当前 /mnt/usb-<新>
```

硬编码 USB 路径的 9 个文件会被自动改写。验证过：新挂载点 `usb-new` 下引擎就位、软链指向新盘、9 个文件改写成功。

### 4.3 换一台小米路由器

新机器前提：`/data` 可写、U 盘插着。

```sh
sh restore.sh --apply --force
```

会从备份里还原 Docker 引擎（`p-docker-engine`）到新 U 盘的 `mi_docker/`，并补充 `/etc/init.d/mi_docker` 与 `/etc/config/mi_docker`，再重建容器。

前提是新机器的原厂 Docker 目录结构一致（都是 `/mnt/usb-*/mi_docker`）。不一致时恢复器会告警而不是硬来。

### 4.4 只剩一个下载的 `.tar.gz`（机器已经没有恢复器）

这时用**方式 3.1（面板上传）**，或在一台 Linux 上手工：

```sh
tar -xzf be7000-20261203-0345.tar.gz
# 把 set-* 整个目录拷到 U 盘 backups/ 下，然后：
cd /mnt/usb-xxx/backups/set-20261203-0345/restore
sh restore.sh --apply --force
```

## 5 换一台路由器

完整迁移清单：

| 要带走的 | 在哪 | 不带会怎样 |
| --- | --- | --- |
| 备份集 `set-*/` | `$USB/backups/` | 没法恢复 |
| 图标库 `panel/` | `$USB/panel/` | 图标全 404、Clash 页签空白 |
| Docker 引擎（周备里有） | `$USB/mi_docker/` | 新机没 Docker 就起不来 |
| 镜像（周备 `p-images` 里） | `$USB/mi_docker/lib/docker` | 要重新 `docker load` |

最省事的做法：**整个 U 盘拔下来插到新机器**，然后跑 `restore.sh --apply`。

## 6 同步到 NAS

`nas_sync.sh` 在每次备份后自动推送（`backup.sh` 的 `phase nas`）：

- 目标：`<DAV_BASE>/<REMOTE_ROOT>/<set名>/`，另写 `latest.txt`
- 上传后**逐文件比对大小**，≤16 MB 的再下载回来算 md5
- 全部通过才写 `UPLOAD.OK`；失败发微信
- 保留：日备 14 套 / 周备 4 套 + 整包 6 个
- 通道：WebDAV 优先（PROPFIND 探测），`TYPE=both` 时不可达自动回落 FTP

配置见 `config/nas.conf.example`。改完不用重启。

面板「立即完整备份并同步」= 先做一次**周备**（`BE_WEEKLY=1`，含镜像 / Docker 引擎 / 静态资源，约 180 MB），校验通过后自动推 NAS（约 6 分钟）；只同步已有某套时用 `nas_sync.sh <set>` 或 `POST ?action=nas&set=NAME`。

从 NAS 恢复：面板「从地址导入」填 NAS 的 WebDAV 直链，或命令行。

## 7 保留与容量

| 位置 | 日备 | 周备 | 说明 |
| --- | --- | --- | --- |
| U 盘 | 7 套 | 4 套 | `backup.sh` 的 `prune` |
| NAS | 14 套 | 4 套 | `nas.conf` 的 `KEEP_DAILY/KEEP_WEEKLY` |
| NAS 整包 | 6 个 | — | `KEEP_PACKS` |
| 导入缓存 | 5 个 | — | `backups/imported/up-*` |

USB 60 GB 上，周备 170 MB × 4 + 日备 7 MB × 7 ≈ 730 MB，可长期运行。

## 8 恢复前你会想知道

1. **恢复会覆盖 `/data/monitor` 与 `/data/ssh_persist`**。恢复器会先拍 `pre-restore/pre-*.tar.gz` 快照，但 `/data` 只有 21 MB，**快照可能不完整**——保险起见先手动 `tar` 一份到 U 盘。
2. **恢复不会删除多出来的文件**，只新增/覆盖。
3. **恢复后需要 Ctrl+F5**（浏览器缓存了旧前端）。
4. **cron 是合并不是替换**：包里 15 条会被加进去，你后来手动加的不会被删。
5. **容器是重建不是恢复运行状态**：按 `p-docker-meta` 里的 `run-*.sh` 重新 `docker run`，卷挂载路径会按当前 USB 改写。
