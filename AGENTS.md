# AGENTS.md — 给 AI 智能体的执行说明书

> **如果你是一个 AI 编程智能体，用户把这个仓库的链接丢给你，说「帮我在我的小米路由器上跑起来」——你就在正确的地方。**
> 这一页是入口，读完就能动手。人类用户请读 [README.md](README.md)；只需要照做不想理解原理的，读 [docs/DEPLOY.md](docs/DEPLOY.md)。

---

## 0 三十秒理解这个项目

| 问题 | 答案 |
| --- | --- |
| 它是什么 | 一套装在**小米路由器**（BE7000 / BE6500 Pro 等，aarch64，原厂固件自带 Docker）上的运维面板 |
| 装在哪 | `/data/monitor`（约 3 MB）+ Docker 容器 `simple-docker` 的前端被替换 |
| 依赖什么 | 原厂 Docker + 一个 U 盘（放 docker 数据与备份）+ 能进 shell |
| 最小可行路径 | 开 SSH → 仓库拷到 U 盘 → `sh install.sh` |
| 谁写的 | AI（代码、排障、文档）；人类只提供需求与授权。见 README 第 2 章 |

**关键前提：没有 shell 就什么都装不了。** 所以你的第一个任务几乎总是 [开 SSH](docs/SSH.md)。

---

## 1 你的执行顺序（照这个走，别跳）

```
阶段 0  探测设备      ── 不登录也能做的 6 个检查
阶段 1  判断 SSH      ── 有 → 阶段 3；没有 → 阶段 2
阶段 2  拿到 root     ── docs/SSH.md（两条路径，先 A 后 B）
阶段 3  部署          ── install.sh --dry-run → install.sh
阶段 4  验收          ── selftest 57 项 + 5 个页面能打开
阶段 5  交付           ── 给人类一份"装了什么/怎么用/怎么退"的说明
阶段 6  飞牛应用       ── 【可选】主动问人类：要不要把控制台也装成飞牛 NAS 应用？
```

### 阶段 0 · 探测（不需要任何权限）

把 `IP` 换成路由器地址（默认 `192.168.31.1`）：

```sh
# ① 是不是小米路由器
curl -s -o /dev/null -w 'web=%{http_code}\n' "http://IP/"                        # 期望 200 或 302
# ② 有没有 Docker 面板（SimpleDocker）
curl -s -o /dev/null -w 'docker-ui=%{http_code}\n' "http://IP:9001/"              # 200 = 有
# ③ 22 端口开没开
nc -vz IP 22 2>&1 | tail -1                                                      # 或 Test-Netconnection（Windows）
# ④ 是否已经装过本项目
curl -s -o /dev/null -w 'monitor=%{http_code}\n' "http://IP:9002/"                # 200 = 已装
# ⑤ ttyd 网页终端（已装本项目时有）
curl -s -o /dev/null -w 'ttyd=%{http_code}\n' "http://IP:9003/"                   # 200 = 可用
# ⑥ 固件版本（登录后）
#    浏览器登录后台 → 设置 → 关于；或 shell 里 cat /etc/openwrt_release
```

判定表：

| 探测结果 | 你该做什么 |
| --- | --- |
| `9002=200` 且 `9001=200` | **已装过本项目**。跳过阶段 2/3，直接阶段 4 验收，然后问人类要不要升级 |
| `22` 通 | 有 SSH → 阶段 3 |
| `22` 不通，但 `9001=200` | 走 [docs/SSH.md](docs/SSH.md) **路径 B（容器逃逸）**，这是 1.1.38+ 唯一走得通的路 |
| `22` 不通，`9001` 也没有 | 路径 A 不成立、路径 B 没入口。告诉人类：先在后台装 Docker（应用商店），或考虑第三方固件（<https://openwrt.ai/>） |

### 阶段 1 · 确认 SSH 可用

```sh
ssh -o BatchMode=yes -o ConnectTimeout=8 root@IP 'uname -m; cat /etc/openwrt_release'
```

- 成功 → 阶段 3。
- 报 `no matching host key type` → 加 `-o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedKeyTypes=+ssh-rsa`。
- **卡在 KEX 不动 / 连上没响应** → 这台设备的已知问题（见 [docs/SSH.md §8 Q1](docs/SSH.md)）。不要反复重试，改走 HTTP 通道：
  ```sh
  curl -s -u '' -H "Authorization: <token>" -X POST "http://IP:9002/cgi-bin/console" -d 'cmd=<base64>'   # 已装本项目时
  ```
  或浏览器开 `http://IP:9003`（ttyd 网页终端）。

### 阶段 2 · 拿到 root

严格按 [docs/SSH.md](docs/SSH.md) 走。**你需要人类提供一样东西：他自己电脑上的一把 SSH 公钥。** 不要替他生成后放在路由器上——公钥必须是**他自己持有私钥**的那一把。

给他这段（贴进对话框即可）：

```powershell
ssh-keygen -t rsa -b 2048 -f $env:USERPROFILE\.ssh\be7000 -N '""'
type $env:USERPROFILE\.ssh\be7000.pub
```

拿到 `ssh-rsa AAAA...` 那一行后，填进 [`device/extra/ssh-escape.sh`](device/extra/ssh-escape.sh) 的 `PUBKEY=`，让人类粘进 SimpleDocker 的容器终端执行。

> 你无法代替他点浏览器里的容器终端，除非你有浏览器控制能力。没有就**明确告诉他点哪里**：`http://IP:9001` → 容器 → `simple-docker` → 终端。

### 阶段 3 · 部署

```sh
# 3.1 把仓库放到路由器能读到的地方（U 盘最省事：拔下来插电脑拷，再插回去）
ls /mnt/usb-*/                     # 找挂载点，优先挑含 mi_docker 的那个

# 3.2 先干跑：它会打印每一步要做什么，不落盘
cd /mnt/usb-XXXX/be7000-console
sh install.sh --dry-run

# 3.3 正式安装（幂等，可重复执行）
sh install.sh

# 3.4 想要 SSH 持久化（重启不丢）再加这个开关
sh install.sh --with-ssh-persist
```

`install.sh` 做 7 件事：探测架构与磁盘 → 找 U 盘/网段/面板目录 → 备份原 crontab 到内存做去重 → 用 `tar` 管道部署 `device/{root,www,v2}` → 替换 `@USB@`/`@LAN@`/`@ADMIN_PASS@` 占位符 → 生成 `.selftest_auth`/`links.tsv`/`nas.conf`/`notify.conf` → 启 Docker 相关服务 + 写 15 条 cron + 自检。

### 阶段 4 · 验收

```sh
sh /data/monitor/selftest.sh            # 期望：57 项，通过率 100%
curl -s -o /dev/null -w '%{http_code}\n' http://IP:9001/     # 200
curl -s http://IP:9002/cgi-bin/metrics | head -c 200         # 有 JSON
```

**必须真的打开一次浏览器看页面**（`http://IP:9001`）：概览、容器、行为管理、工具→系统自检、工具→备份与恢复。五个页面都要有数据，不能是空白或转圈。

### 阶段 5 · 交付给人类

按这个格式回答，别写成长篇报告：

```
装好了。
- 面板 http://192.168.31.1:9001（admin / 你的路由器密码）
- 自检 57/57；备份今天 03:35 自动跑，落在 U 盘 /backups/
- 想改 NAS 备份：编辑 /data/monitor/nas.conf 三行
- 想全部拆掉：sh uninstall.sh
```

**交付后必须问一句**（阶段 6 的入口）：「家里有没有飞牛 NAS（fnOS）？要不要把控制台也装成飞牛应用，在飞牛桌面和手机飞牛 App 里打开？」—— 人类没明确说要，就到此为止，不要自己上手装。

---

## 阶段 6 · 【可选】飞牛 NAS（fnOS）应用

**只有人类明确同意后才做。** 它不影响路由器端；不装时路由器端一切照旧。

前提：人类有一台可用的飞牛 NAS（fnOS，本仓库只在 **x86_64 + fnOS 1.2.1202** 上验证过），浏览器能打开飞牛 `http://NAS_IP:5666`，且能通过 SSH 或飞牛网页终端操作。先按 [docs/FNOS.md](docs/FNOS.md) 确认环境，再按下面走：

1. **构建 fpk**（可在有 PowerShell 的电脑上做，脚本会自动在 NAS 上打包并取回）：
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools/build-fnos.ps1
   # 产物：release/fnos/be7000console-<VERSION>-nosign.fpk
   ```
   已有 Release 附件时可以直接下载 `be7000console-<VERSION>-nosign.fpk`，不必重新构建；NAS 上没装 `fnpack` 时 `build-fnos.ps1` 会尝试安装。
2. **安装**：飞牛网页 → 应用中心 → 手动安装 → 选 fpk。安装向导填路由器 IP 与 9001（HTTP）/ 9002（CGI）端口，默认 `192.168.31.1` 即可。
3. **验收**：飞牛桌面出现「BE7000 控制台」入口并能打开概览；浏览器访问 `http://NAS_IP:5666/app/be7000console/` 或手机飞牛 App（≥ 1.36.0）的 WebUI 入口，打开行为管理 / 工具 → 系统自检，确认 57 项仍为 100%、图标正常。
4. **交付**：告诉人类入口在哪、设置里怎么改路由器 IP/端口、怎么卸载；文档见 [docs/FNOS.md](docs/FNOS.md)。

**红线**：不把 fpk 或构建产物提交进仓库（`release/` 已在 `.gitignore`）；不改路由器端任何配置；不替人类安装/登录他的飞牛账号；飞牛应用未签名只能手动安装，别尝试上架官方应用中心。

---

## 2 红线（做了就要出事）

| 红线 | 为什么 |
| --- | --- |
| **不要刷机、不要改分区表、不要动 `/etc/config/network`** | 会断网/变砖，超出本项目范围 |
| **不要开 22/9001/9002 到公网** | 等于把 root 送人 |
| **不要把用户的密码、私钥、公钥指纹写进任何文件或仓库** | 本仓库是公开的 |
| **`iptables` 的 DNS 劫持规则改动前先确认** | 写错会全家断网 |
| **`/data` 只有 21 MB** | 任何大文件（>2 MB）都不要放 `/data`，用 U 盘 + 软链 |
| **不要相信 `df` 之外的"应该够"** | BusyBox 的 `find` 没有 `-mtime`，保留策略会静默失效 |
| **改动前先备份** | `sh /data/monitor/backup.sh run`，或至少 `tar` 一份 `/data/monitor` 到 U 盘 |
| **不确定就问人类** | 尤其是"要不要恢复/覆盖/重启"这种不可逆动作 |

---

## 3 已知坑（省你两小时）

| 现象 | 原因 | 解法 |
| --- | --- | --- |
| `find: unrecognized: -mtime` | BusyBox 1.25.1 的 `find` 没这个选项 | 按文件名日期排序后 `head -n -N` 删除 |
| 大文件上传被掐断 | `uhttpd` 默认 `script_timeout=60` | 启动加 `-t 600` |
| CGI 里读到空的请求体 | `QS=$(cat)` 会把二进制/大表单吃掉 | 二进制上传分支跳过 `cat` |
| 只推 JS 不推 index.html，页面白屏 | bundle 文件名带 hash，index.html 引用旧名 | 每次同批推 `index.html` + `assets/` |
| PowerShell 改 UTF-8 中文源码后乱码 | `Get-Content -Raw \| Set-Content -Encoding utf8` 会发生 GBK 二次编码 | 用编辑器/`write` 工具改，禁止 PowerShell 重写文本 |
| `nohup: not found` | BusyBox 精简掉了 | 用 `( cmd >/tmp/x.log 2>&1 & )` |
| SSH 连上无响应 | Dropbear 在 KEX 阶段卡死（本机已知） | 重启 dropbear，或改走 `:9002` / `:9003` |
| 首屏卡 6–12 秒 / 图标时有时无 / 数据是旧的 | 跨源 + `Authorization` 头触发 CORS 预检，预检毒化 uhttpd 的 keep-alive 连接池 | 令牌走 `?k=`、不带非安全列表头、不用 `cache:'no-store'`；uhttpd 加 `-k 1`。见 [docs/VISITS.md §6](docs/VISITS.md) |
| 备份体积/项数比实际大一倍（`p-monitor 374 项`） | `find -print` 把目录也写进清单，`tar -T` 对每个目录再递归一次，文件被打 2~4 份，`-prune` 也失效 | 清单用 `-o ! -type d -print`；用 `tar -tzf f \| wc -l` 与 `sort -u \| wc -l` 对比自检。见 [docs/BACKUP_RESTORE.md §2.1](docs/BACKUP_RESTORE.md) |
| 面板「校验时间」比备份晚十几个小时 | 页面挂载即 POST 全量 verify，把 `verify.txt` 的时间刷成打开页面的时刻 | 默认只读 `verify.json`，点「重新核对」才重跑 |
| 「正在访问」只有两三个应用 / 全是 `ipw.cn` 这类域名 | 错把 AdGuard DNS 日志当访问记录；应用按「首个命中」归属 | 用 `/cgi-bin/visits` 的真实连接 + `apps.js` 的最长后缀。见 [docs/VISITS.md](docs/VISITS.md) |
| 视频走了却统计不到流量（QUIC） | Clash 只稳定记录 TCP，UDP/443 可能不在 `/connections` 里 | `visits` 内置 conntrack 兜底（读取 `/proc/net/nf_conntrack`，不建规则），并且跳过 Clash 已统计的 UDP 会话，避免重复计数。见 [docs/VISITS.md §7](docs/VISITS.md) |
| 「用户流量 Top8」只有 MB 级，网关却几 GB | 小米原厂固件硬件加速（`qca_nss_sfe` / `qca_nss_ppe` / `ecm`）把已建立转发流卸载出 netfilter，`iptables FORWARD` 的 XQ 计数只数到慢路径首包；Clash 的 REDIRECT 也不经过 FORWARD | 设备流量用 `ctmon.sh`（读 `/proc/net/nf_conntrack` 字节增量），`acct.sh`/`rate.sh`/`clients`/`flow`/`live` 都改读它；别再用 iptables XQ 链计数。见 [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) |
| `crond` 报 `user root: parse error at 7` 后退出 | ShellCrash 等插件往 crontab 写星期 `7`（BusyBox crond 只认 `0-6`）；报错里的 `7` 是**第 7 条非注释任务序号**，不是文件第 7 行。本机 BusyBox crond 启动解析耗时约 15 s，期间收到 SIGTERM 也会以 `parse error` 退出（bisect 极易误判到前面的行） | `crond_guard.sh` 自动把第 5 列 `7` 折为 `0`；ensure.sh 与 cgi-auth.sh 双通道调用 |
| crond 死了所有定时任务停摆，且 ensure.sh 也救不回来 | `/etc/init.d/cron` 默认**没配 procd respawn**；crond 一死，cron 驱动的看门狗（ensure.sh）也没机会跑。另外**本机 BusyBox crond 收到 SIGHUP 会直接退出**（绝不能 `killall -HUP crond`） | `crond_guard.sh` 挂在 **CGI 公共鉴权 `cgi-auth.sh`**（非 cron 通道，原子锁 + 30 s 节流）上：补 `procd_set_param respawn 3600 5 0`、拉起死掉的 crond、重载一律用 `/etc/init.d/cron restart` |
| `awk: bad regex '[': Missing ']'`（脚本一执行参数全变空） | BusyBox awk 正则里**不支持 `\000` 八进制 NUL**（会截断字符类变成未闭合的 `[`） | 去控制字符一律用 `gsub(/[[:cntrl:]]/, "")`，不要在 awk 正则里写 `\000` |
| `awk: Call to undefined function`（明明函数定义了，或根本没有该函数） | BusyBox awk 把 **`变量 (三元表达式)`** 解析成函数调用 `变量(...)`；另外函数体内 `else if (x ~ /正则/)` 紧贴字符串反斜杠转义时也触发其解析器 bug | 三元拼接拆成 `if (c>0) s = s ","`；JSON 转义用纯 `gsub` 函数（先 cntrl、再 `\`、再 `"`） |
| 策略规则第一次生效，之后改规则/删规则 iptables 全不更新 | `policy.sh` 用 `iptables-restore -n` 但文件里写了 `-N XQPOL`：`-N` 在链已存在时返回 `iptables-restore: line 2 failed` 整批回滚，又因 `2>/dev/null` 看不到报错 | `iptables-restore` 文件里用 `:XQPOL - [0:0]` 声明链 + `-F XQPOL` 清空，绝不用 `-N` |
| 「设置备注」返回 `invalid mac` | `remark` CGI 只在 `QUERY_STRING` 为空时才读 POST body；但前端 `cgiFetch` 会把 `?k=...&t=...` 放 query，导致 body 里的 `mac` 永远读不到 | POST 参数解析必须**同时合并 body 和 query**（body 优先） |
| 删除一个自定义应用，结果全没了 | `grep -v "^$id|"` 未转义正则，`id=user_*` 被当成 `user` 后跟任意个 `_` | 删除 id 先过白名单 `case "$id" in user_[A-Za-z0-9_-]*)`（且拒绝其它正则元字符） |
| 用 PowerShell 5.1 跑测试/部署脚本乱码或报「缺少字符串终止符」 | PS 5.1 把**无 BOM 的 UTF-8 `.ps1` 当 GBK 读**，中文字面量解码成乱码甚至含 `'` 破坏语法；`-Cmd "..."` 里的 `$(date ...)` 和 `>` 会被本地 PowerShell 先执行/重定向 | `.ps1` 里不写中文字面量（用 `[char[]](0x...)` 构造），中文内容比对用 base64；设备 shell 一律写 `.sh` 文件用 `_console.ps1 -File` 跑 |
| 恢复重建容器后 `docker run` 报端口错 / 恢复中途 OOM | 旧 `run-*.sh` 端口模板写死 `$p` 未绑定变量（展开成 `-p 9001:`）；`restore.sh` 把整包 `p-images` 解进 `/tmp`（tmpfs 吃光 ~180 MB 内存） | `backup.sh` 用 `{{range $p, $v := ...}}` 正确绑定端口（`host` 网络不加 `-p`）；恢复在 U 盘逐镜像展开→`docker load`→立即删除 |
| 特征库里同一 App 出现两张卡、分类和图标互相矛盾（修两次仍复发） | ① `yyb_crawl.sh` 每天按「相似推荐」把推荐应用的包名直接抄进种子分类写入 `apps.tsv`；② `apps` CGI 把 `apps.tsv` 与 `custom-apps.tsv` 直接拼接不按包名去重；③ `icon_audit.sh` 不按包名校验、直接拿商店搜索首条（推广位）覆盖图标 | 移除 `yyb_crawl`/`icon_audit`/`audit_cats` 定时任务；`apps` CGI 按 `tolower(pkg)` 合并去重并并集 domains；`ifetch.sh` 只认 `appmeta.sh` 返回的包名（忽略大小写）与请求包名一致；图标更新一律先下载校验再原子替换（失败保留旧图） |
| 图标出现灰色地球/纯色方块等假图，或 App 拿到母公司的官网 favicon（如原神变成米哈游公司标） | ① Google s2 对未知域名返回**默认地球占位图（726 B，md5 `b8a0bf37...`）**，应用宝空图标返回 **29835 B 默认图（md5 `95ac6da1...`）**，原代码当成有效图标保存；② `ifetch.sh` 对 App 条目也用官网 favicon 兜底（公司官网 logo ≠ App 图标）；③ `libmeta.lua` `parse-itunes` 写了 `for key in next, { 'artworkUrl512', 'artworkUrl100' }`（`next` 遍历数组得到数字键 `1,2` 而非字符串，导致 **iTunes 匹配全部静默失败**），且 artworkUrl 在 JSON 中位于 trackName 之前 | ① 两枚占位图 MD5 拉入 `PH_MD5` 黑名单，下载与核对双环节拒绝；② App 条目只认精确商店包名或 App Store `bundleId`/严格同名（紧跟汉字如「微信→微信读书」一律拒绝），**禁用官网 favicon 兜底**（favicon 仅限 `site_*` 网站条目）；③ 遍历改 `ipairs`，artwork 窗口取 `[上一 trackName, 本 trackName)` 内最后出现的 URL；④ 下架/竞品商店不上架的少数条目走 `icon_pins.tsv` 精确锁定（已人工核对卖家 `trackid` 或产品官网 `site`），实在无源的宁可干净留空也绝不放假图；⑤ 清洗时删孤儿 PNG、同步 `icons_src.tsv` 且保留 `manual` 手选图标 |
| `v011`「人人视频」域名却是 `docs.qq.com`、挂 iOS 包名、带 v 前缀图标 | 早期批量导入的 `v001~v129` 是**名称/包名/域名三列整体错位**的采集行（由 `v` 行强制套视频图标的规则又加重了图标错配） | `libcurate.sh` 一次性清洗：`apps.tsv` 只保留 `domains` 非空的域名规则，精确抢救 15 个真实视频站域名，`v*` 垃圾行全部剔除；`apps.tsv` 与 `custom-apps.tsv` 按包名合并，`custom` 的 id 统一 `user_<pkg>` |
| 域名匹配只匹配主域名、子域名和后台域名全部识别不出（如 `harness.deepseek.com`、`6.ipw.cn` 全部漏判） | Lua `s:find('%.', pos, true)` 在 `plain=true`（第 3 参数为 true）下按字面字符搜索，永不含正则转义，`'%.%'` 找的是字面「百分号+点」 | plain=true 时查找串写普通字面字符 `s:find('.', pos, true)`（不能加反斜杠）；写转义测试用「搜索串只可能是 `'%.%'` 找不到」这类单测覆盖二级子域名 |
| `visit_collect.lua` 一跑就静默无输出，`out.json` 不更新 | ① `writeAtomic` 里调用 `os.getpid()`——标准 Lua 和本机 Lua 都没有该函数，一调用就报错退出；② CGI 里用 `>/dev/null 2>&1` 把 stderr 全吞了 | 唯一临时名用 `tostring({}):match('0x%x+')` 表地址生成再 `os.rename`；采集脚本 stderr 重定向到 `/tmp/visits/err.log` / `err_dns.log` 留档排错 |
| 同一台手机既是 `192.168.31.x` 又是 `2408:...` 两台终端，且 IP 流量关联不上 DNS 域名 | 手机 DNS 查询用 IPv4，而连接（Clash/conntrack）源地址是 IPv6；另外部分流量走 DoH/硬编码 DNS，AdGuard 查不到域名 | `visit_collect.lua` `normClient` 用 `/proc/net/arp` + `ip -6 neigh`（`lladdr` 取 MAC）把 IPv6 客户端归一到同 MAC 的 IPv4；并维护 Clash 学习表 `clash_ip.tsv`（从有 `host` 的 Clash 会话学习 `(客户端, 目标IP)->域名`，30 分钟有效），反哺纯 IP 流反查 |
| 前端 `apps.js` 和 CGI `visits`/`policy` 识别的应用不一致，「正在访问」标签和访问分布打架 | 前端按自己的一套 `domains` 匹配，`policy` 读 TSV 第 5 列，另两处又是别的正则/列表，三份口径各自演化 | 全部收敛到 `app_domains.tsv` + `libmatch.lua`（后端）/ `apps.js`（前端同算法）：`apps` CGI 用 `apps_list.lua` 输出统一列表，`domain_rules_sync.sh` 把规则回写 TSV 第 5 列给 `policy.sh`；改完用「设备 Lua 出答案 + 本地 Node 跑 apps.js 对拍」验证 mismatches=0 |
| 新增网络/云服务卡片（如 `svc_tencentdocs`、`svc_apple`）图标是别的 App 图标或灰块 | 服务卡没有 Android/iOS 包名，套商店抓图或随便指一张已有图标都会张冠李戴 | 服务卡只在专属官网 favicon 真实抓到、非占位图（见 `ifetch.sh` PH_MD5 含 4286B 通用 ICO）、且跨卡 MD5 不重复时填 `icon`；抓不到就留空由前端画首字圆标（`svc_icon_init.sh` 新装自动跑一次） |
| 商店分类名对得上但映射错（知到进「生活」、微信进「工具」、腾讯元宝进「工具」） | ① 应用宝 `cate_name_new` 是商店展位粗分类（如知到=`生活`、微信=`社交`、微信读书=`音乐`）；② 标签列表 `tags` 里带逗号的中文词（如「AI聊天对话,学习教育」）被按顿号/斜杠切分后丢词；③ 老分类器 `is_game` 判断缺失时不认官方 `is_game=0` | `libmeta.lua`：先查精确包名映射 `KNOWN_PKG` → 再用原始 `tags`/`name` 子串匹配（不切标签）→ 最后才映射 `cate_name_new`；Play 搜索同样走 `libmeta` 而不是统一填「工具」 |
| 「搜刮商店应用」热门只有 40 条，且大量已收录卡片要手动跳过 | ① 旧接口只拉 `popular-app-list`/`recommend-list` 两页（约 20+20）并写死 `FNR<=60`；② `have` 判定只看精确包名大小写或单文件扫描慢，导入后列表不刷新 | `yyb_sweep.sh` 多源并发搜刮（榜单页 + 应用 20 分类页 + 游戏分类页 + 46 领域高频词搜索），`appsearch` 支持 `list=hot`（全量最多 2000 独立手机包，约 15–20s）/`top`（精选约 330，约 3s）/`new`/`kw`（支持多关键词空格分隔）与 `limit`（上限 5000）；剔除 `qqdownloader` 和 `com.tencent.pcgame.*` PC 包；`have` 单遍 awk 按包名小写/ID/规范化名称匹配并回传 `hit`；前端默认 `list=hot`、勾选「隐藏已收录」、每页 100 个分页、导入选中后即时从列表移除；`import` 幂等（`added`/`skipped`）且单次 awk 原子入 `custom-apps.tsv`（自动带 `app_domains.tsv` 域名特征）**立即返回**（约 0.2 s），图标写入 `/tmp/appimp_queue.tsv` 由**单个后台工人**按包名精确拉取（前端导入后轮询刷新），绝不在 CGI 请求内同步抓几百张图 |
| 应用宝批量搜刮分类大量落「工具」、或冒出 `/app/310010` 当分类、TSV 混入 `/app/xxx` 脏行 | ① 搜索 JSON 每个条目含 `report_info` 超长 base64 `rid`（把 `cate_name_new` 推到 `pkg_name` 后 3000+ 字节），按固定 `p+2600` 截段丢字段；② 用前 420 字节里的 `category_name` 就近给应用兜底分类，结果抄到分类导航按钮的分类名；③ **BusyBox `sort -u file -o file`（选项写在文件名后）`-o` 不生效，把文件内容打印到 stdout** | `yyb_parse.lua` 先用 `%b{}` 剥掉 `report_info` 再截 `[上一 pkg_name, 下一 pkg_name)` 区间；只按文件名里的分类页 cid 精确匹配 `"category_id":"<cid>","category_name":"..."` 作页面兜底，并由 `libmeta.mapcat-batch` 统一分类；shell 里 `sort` **严禁 `sort -u file -o file`**，改用 `sort -u "$f" > "$f.tmp" && mv "$f.tmp" "$f"`，输出前用包名正则 `^[A-Za-z][A-Za-z0-9_]*\.[A-Za-z0-9_.]+$` 白名单兜底 |
| `lua -e '...' arg` 里 `arg[1]` 是 `nil`、或报 `cannot open xxx: No such file or directory` | 本机 Lua 5.1 对 `lua -e code a b` 会把后面的参数当**脚本文件**继续打开执行，`-e` 模式下 `arg` 表也是 nil；另外 Lua 源码变量名不支持中文标识符（`local 值 = 1` 直接语法错误） | 用环境变量传参 `F=/tmp/x.json lua -e 'local p = os.getenv("F") ...'`；变量名一律 ASCII；临时文件名用 `tostring({}):match('0x%x+')` 生成，不要调 `os.getpid()`（本机 Lua 无此函数） |
| 浏览器里多张卡片显示成「部落冲突」或旧错图标，但服务器 PNG 明明已经对了 | ① 浏览器按 `/icons/<id>.png` 长缓存旧图（`uhttpd` 静态资源默认缓存），换图不换 URL 永远刷不出来；② `apps_list.lua` 不管图标文件在不在都输出 `icon=id`；③ 前端 `<img>` 一次 `@error` 设 `display:none/visibility:hidden` 后改 `src` 也不恢复 | `apps_list.lua` 加 `hasIconFile(id)`（PNG 存在且 >200B 才下发 `icon=id`，否则 `icon=""` 前端画首字圆标），并在 JSON 里输出版本字段 `iv`（由 `cgi-bin/apps` 用 `icons_src.tsv` 与 `icons/` 目录 mtime 生成）；前端 `iconUrlOf` 一律拼 `?v=iv`，图标错误记录到响应式 map（`iconErr`/`badIcons`）而不是改 DOM `style.display`，保证换 `src` 后自动恢复显示 |
| 终端断网 / 限速设了却没效果（面板显示成功，设备照样满速） | 小米原厂 NSS 硬件转发绕过 netfilter：已建立转发流不经过 `FORWARD`，`iptables` 计数与 `tc` 都不生效；Clash REDIRECT 在 `INPUT` 终结，只封 `FORWARD` 拦不住 | `termctl.sh`：下行 `br-lan`/`br-miot` 挂 HTB（`1:`/`2:`）；上行 `XQOS_IN` + `hashlimit` 挂 `FORWARD` 与 `INPUT`；`SKIP_HWNAT4QOS` 标记把限速终端排除出 NSS；断网 `XQBLK` 同时封 `FORWARD` 与 `INPUT`。配置 `qos.conf`/`qos_preset.conf`/`blocked_clients` 全在 `/data/monitor`；`guard` 由 cron 每 10 分钟校验，`apply` 可手工重放 |
| Google Play 搜刮卡死 / 被杀（Killed）/ 临时目录莫名消失 | BusyBox ash 的 `trap ... EXIT` 会被 `$(...)` 与后台子 shell 继承 → 父脚本清理时把工作目录与批次变量删空；一次并发 200 个 curl 打爆路由内存 | **禁止 `trap ... EXIT`**，只用 `INT/TERM/HUP` + 显式 `exit 1` 并在末尾清理；按每 8 个 URL 切批、每批 `wait` 后单 Lua 解析；`play_sweep.sh` 结果缓存 `/tmp/.play_sweep_cache_*.tsv` 20 分钟过期 |
| 搜刮结果里仍有已收录卡片 / Play 搜索很慢或报「未抓到应用列表」 | Play 全量 hot 约 2357 个、top 约 309 个，20 分钟缓存过期后需重跑；hot 实测 **约 4~5 分钟**（224 个 URL / 28 批），超过旧的 170 秒 CGI 超时会被杀、返回空列表；后台搜刮期间 `appsearch` 返回 `pending`，前端每 5 秒轮询同一 URL，缓存命中即返回 | `appsearch` 对 `src=play` 支持 `list=hot/top/kw` 与 `limit`（上限 5000）；缓存未命中时不阻塞 CGI：起后台 `play_sweep.sh`（脱离生命周期）并立即返回 `{"ok":false,"pending":true}`；前端 `scanSearch` 轮询直到拿到列表；前端默认 limit=5000、「隐藏已收录」、每页 100 个分页，已收录项自动过滤并显示「新应用 N 个、已收录 M 个（已自动隐藏已收录项）」；`list=top` 适合快速预览 |
| 没装王者荣耀的手机/NAS 在「常用 APP（TOP5）」里出现王者荣耀 | `apps.tsv` 里 honor_of_kings / peace_elite / pubg 的 domains 列写的是公司级裸域 `tencent.com`（prio 10，三个 App 同分按 id 字典序 honor_of_kings 胜）→ 任何 `*.tencent.com` 都被算成王者荣耀（实测：NAS 的 `ntp.tencent.com`、`mirrors.cloud.tencent.com`，OnePlus 的 `guid.tpns.tencent.com`）；且 QQ 的 `qq.com`(prio 40) 会压过王者荣耀的 `pvp.qq.com`(prio 10)，真实游戏流量反算成 QQ | 三个游戏的 domains 去掉 `tencent.com`；`app_domains.tsv` 显式给 honor_of_kings 加 `pvp.qq.com`(prio 100)，`@bg` 加 `ntp.tencent.com`/`tpns.tencent.com`/`mirrors.cloud.tencent.com`，`svc_tencentcloud` 加 `cloud.tencent.com`(45)，和平精英补实测官网 `gp.qq.com`(100)；`libmatch.lua` DEFAULT_BG 与 `webui/src/apps.js` BG 同步；`selftest.sh` 特征库完整性检查 TSV 不得再出现裸 `tencent.com`（泛域名计数） |
| 「网站访问」终端下拉多出 IPv6 幽灵终端 / 同一手机被拆成 IPv4+IPv6 两个终端 | 手机同时用 IPv4 和每几小时更换的 IPv6 隐私地址；`ip -6 neigh` 只认 `lladdr` 才找得到 MAC，邻居表里 IPv6 变 FAILED 时 `visit_collect` 的 `normClient` 拿不到 MAC 就直接把 IPv6 当独立终端写进 sessions | `visit_collect.lua` 学习并持久化 `/data/monitor/visits/ip6map.tsv`（`ip6→IPv4`，30 天），`visit_sites.lua`/`visit_sessions.lua` 输出前统一映射（历史 IPv6 行也归并）；邻居表查不到时手工加一行 `ip6<TAB>IPv4<TAB>epoch` 即可 |
| 规则添加里的应用选项只有 200 个 / 特征库新加的 APP 在规则里看不到 | `Behavior.vue` 的规则页写死 `apps.filter(...).slice(0, 200)`；且 `loadApps()` 只在 `apps` 为空时调用，新导入的特征不刷新 | 改为全量 `apps` + 搜索 + 默认前 300 个 + 「显示全部」按钮（`user_` 新增/导入排最前），进入规则 tab 时强制 `loadApps()`；与特征库同源，见 `docs/VISITS.md §10.5` |
| 重新打开面板首屏 5~8 秒才有数据 / 切左侧模块也卡 | 前端 `queue.js` 全局串行队列（首屏 10+ 个 CGI 串行）；离页页面定时器不清理、后台标签页也在轮询；`fav` CGI 前台等网络（最坏 10~30 s）占满 uhttpd `-n 16` 脚本槽位，连累全站；`sitename` 40 个并发小 CGI | `queue.js` 并发 4；`App.vue` 页面改 `defineAsyncComponent`、后台/隐藏停止轮询；各页 `onDeactivated` 清理定时器；`fav` 改后台抓取立即返回 404（`FAV_BG=1`）；`sitename?list=a,b` 批量只读。见 `docs/VISITS.md §11` |
| 今日流量偏小 / 速率恒 0 / 累加值出现 `2147483647` | BusyBox awk 的 `%d` 是 32 位，超过 2 GB 的字节数被夹断；`rate.sh` 用它写 base/sample，`clients`/`flow`/`live`/`acct`/`ctmon.sh` 也都有 `%d` | 字节数一律 `%.0f`；今日 = flow 明细 + `tot − last`；base 夹断后按 `last − flow` 重建；见 `docs/VISITS.md §15` |
| ctmon 死掉/双开，acct 卡住一小时以上 | `ctmon.sh` 的 pid 检查非原子且退出无条件删 pid；`acct.sh` 前台调常驻的 `ctmon.sh` | Rust 用 `OpenOptions::create_new(true)` 原子锁 + `/proc/<pid>` 判活、只在 pid 文件内容等于自身时删；`acct.sh` 后台起 ctmon；锁 >120s 过期 |
| 「正在访问」下「纯 IP 未识别流量 / 后台流量」越滚越大（4 GB 级，甚至大于当天 WAN 总量） | `visit_collect.lua` 的窗口累加器 `agg_ct.tsv` / `bg_ct.tsv` 只按最后活跃时间过期，持续活跃的桶字节无限累加，「近 10 分钟」实为「自第一次出现以来的累计」 | 按分钟分桶的滑动窗口（`agg_ct.tsv` 第 6 列 / `bg_ct.tsv` 第 4 列存 `m:bytes` 桶串），超 `WIN` 的桶丢弃；旧格式归到最后活跃分钟；见 `docs/VISITS.md §16` |
| 概览「活跃域名」/「正在访问」很久才刷新一次，`/tmp/visits/out.json` 的 ts 卡 40 s+ | `visit_collect.lua` 的 `.lua.lock` 单实例锁只建不删，正常结束要等 60 s TTL 过期；前端 10 s 轮询全被 `return` | 在 `writeAtomic(out.json)` 后 `os.execute('rm -rf "' .. luaLock .. '"')`；见 `docs/VISITS.md §17.1` |
| 网站图标大面积缺失 / Google s2 兜底和代理首页从不生效 / `sitename` 只能直连 | `cgi-bin/fav` 与 `cgi-bin/sitename` 的 `PX="http://127.0.0.1:$MPORT"` 被 `curl $px ...` 当成额外 URL（缺 `-x`），目标页输出到 stdout、`-o` 文件为空 | `PX="-x http://127.0.0.1:$MPORT"`；批量补缺用 `GET /cgi-bin/favfill?action=start`（见 `docs/VISITS.md §17.2`） |

---

## 4 仓库地图（你要读哪个文件）

| 你想做的事 | 读这个 |
| --- | --- |
| 开 SSH / 持久化 / 回滚 | [docs/SSH.md](docs/SSH.md) |
| 在飞牛 NAS（fnOS）上装成应用：桌面入口 + 飞牛 App、统一网关、fnpack 打包/安装 | [docs/FNOS.md](docs/FNOS.md) |
| 部署细节 / 手动装 / 占位符机制 | [docs/DEPLOY.md](docs/DEPLOY.md) |
| 备份与恢复的 5 种入口 | [docs/BACKUP_RESTORE.md](docs/BACKUP_RESTORE.md) |
| 自检 57 项都查什么 | [docs/SELFTEST.md](docs/SELFTEST.md) |
| 页面坏了 / CGI 报错 | [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) |
| 「正在访问」不对 / 首屏卡 6–12 秒 | [docs/VISITS.md](docs/VISITS.md)（真实流量数据源 + CORS 预检毒化复盘） |
| 整体架构与数据流 | [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) |
| 第三方资料与引用出处 | [docs/REFERENCES.md](docs/REFERENCES.md) |
| 更新日志 / 版本号 / 发版流程 | [CHANGELOG.md](CHANGELOG.md) · [docs/RELEASE.md](docs/RELEASE.md) |
| 改前端 | [webui/](webui/)（Vue3 + Vite，`pnpm build`） |
| 改设备脚本 | [device/root/](device/root/) 与 [device/www/cgi-bin/](device/www/cgi-bin/) |
| Rust 加速模块（metrics、ctmon 等）/ 交叉编译 | [docs/RUST_MIGRATION.md](docs/RUST_MIGRATION.md) |

---

## 5 如果你要改代码

- 设备侧是 **POSIX sh + BusyBox**：没有 `bash`、没有 `jq`、没有 `python`、没有 `sha256sum`（有 `md5sum`、`lua`、`curl`）。写完必须 `sh -n` 过一遍。
- `/etc` 是 **ramfs**：任何对 `/etc` 的修改都要靠 `/data/ssh_persist/init.sh` 或 cron 在每次开机重打。
- 前端改完要 `pnpm build`，把 `dist/index.html` 与 `dist/assets/*` **同批**部署到 `/data/monitor/v2/`，再 `docker cp` 进容器（`tools/build.sh` 有示例）。
- 提交前跑一次自检：`sh /data/monitor/selftest.sh`，通过率必须回到 100%。
- **每次修复/更新都要写进 `CHANGELOG.md`**（按 新增/修复/性能/文档 归类，写清现象+根因+修法）并同步到 GitHub Releases；发新版本时把 `VERSION`、`install.sh`、`webui/package.json` 一起升级，按 [docs/RELEASE.md](docs/RELEASE.md) 打 tag / 建 Release（`tools/release.ps1`）。**不要只提交代码不改更新说明与发行版本。**
- **fnOS 相关更新必须重新出包并随 Release 上传**：改了 `fnos/`、`webui/` 或 `docs/FNOS.md`，先用 `tools/build-fnos.ps1` 构建（产物 `release/fnos/be7000console-<版本>-nosign.fpk`，已 gitignore，**不入库**），发版时 `tools/release.ps1` 会自动构建（`-SkipFrontend`）并把 fpk 作为 Release 附件上传、正文追加下载段；手工复用/跳过用 `-FnosFpk <路径>` / `-SkipFnos`。详见 [docs/FNOS.md](docs/FNOS.md) 第 3.5 节。

---

## 6 一句话

**这个仓库是"人类出题、AI 干活"的产物。你要做的不是重新设计它，而是判断这台设备的当前状态，然后把它装上去、验一遍、把结果讲清楚。**
