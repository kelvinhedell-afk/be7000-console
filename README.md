# BE7000 Console

> 小米路由器 BE7000 的容器控制台 · 网络行为看板 · 每日自检 · 全模块备份与恢复 · 飞牛 NAS（fnOS）应用

一套**完全不需要 SSH** 的网页控制台，装在一台小米路由器上，把「Docker 容器管理、网络行为分析、每日体检、整机备份归档与灾难恢复」四件事收进同一个界面。同时自带**飞牛 NAS（fnOS）应用包**：装到飞牛 NAS 上之后，飞牛桌面会多出一个「BE7000 控制台」入口，飞牛 App 里也能直接打开同一个面板（经统一网关 `/app/be7000console` 转发到路由器，NAS 不存数据、不占 9001/9002 端口）。

```
10 个功能页面 · 35 个单文件 CGI · 57 项每日自检 · 15 条定时任务 · 22 张真机截图
路由器 + 飞牛 NAS（fnOS）两端可装 · 16 个自研模块全部手写 · 13 个 Vue 页面与组件
设备侧零 Python · 零 Node · 单文件 CGI · 只依赖 BusyBox sh + lua + curl
```

> **⚠️ 第 0 步：先开 SSH。** 没有 shell 就装不了任何东西。小米原厂固件默认关着 22 端口，1.1.38 之后连「一键开 SSH」的接口也被封了——本仓库提供了**两条实测走通的路径**（官方开关 / 容器逃逸），含持久化、验收、回滚：
> **[→ docs/SSH.md 开 SSH 完整教程](docs/SSH.md)**（含小白向截图级步骤，10 分钟）
>
> **🤖 把链接丢给 AI 智能体？** 仓库根目录有 **[AGENTS.md](AGENTS.md)**：AI 读到它就会按「探测 → 开 SSH → 部署 → 验收 → 交付」阶段 0–5 自己跑，不用你再解释；部署完成后它会**主动问你要不要连同飞牛 NAS 应用一起部署**（可选的阶段 6：桌面入口 + 飞牛 App WebUI 入口）。人类只需要提供两样东西：路由器后台能登录、自己电脑上的一把 SSH 公钥。

> **📋 一句话让 AI 开始干活**（复制下面这段，把 IP 换成你的路由器地址；家里有飞牛 NAS 就把 NAS 地址也写上。丢给 Claude Code / Codex / Cursor / DeepSeek Harness 任意一个）：
>
> ```text
> 帮我在小米路由器 192.168.31.1 上部署：
> https://github.com/kelvinhedell-afk/be7000-console
>
> 先读仓库根的 AGENTS.md，按里面的阶段执行。
> 如果家里有飞牛 NAS（地址 http://<你的飞牛NAS地址>:5666），路由器端装完后请主动问我
> 要不要再把控制台部署成飞牛应用（桌面入口 + 飞牛 App 的 WebUI 入口）；
> 需要我配合的地方（登录路由器后台、复制公钥、确认重启）停下来告诉我，不要自己乱猜。
> ```
>
> 它会自己探测设备、判断要不要先开 SSH、跑 `install.sh`、用 `selftest.sh` 验收，最后给你一份「装了什么 / 怎么用 / 怎么退」的说明；**飞牛应用是自动部署的可选项**——装完路由器端后 AI 会先问你要不要装（不写 NAS 地址也会问），你确认了才动手，不确认就跳过、不影响路由器端。

> **🖥️ 飞牛 NAS（fnOS）用户**：本仓库自带 `fnos/` 应用包，可在飞牛 NAS 上把控制台变成一个**飞牛桌面入口**（桌面窗口内嵌打开）和**飞牛 App 的 WebUI 容器**入口（手机飞牛 App ≥ 1.36.0），经统一网关 `/app/be7000console` 转发到路由器，NAS 不存数据、不占 9001/9002 端口。Release 附件直接带未签名 fpk（应用中心 → 手动安装），安装向导里填路由器 IP 与 9001/9002 端口即可。
> 构建、安装、向导、验证记录与限制见 **[docs/FNOS.md](docs/FNOS.md)**。

![概览](docs/screenshots/01-overview.png)

---

## 这个项目是 AI 写的（人只给思路）

**本项目 100% 由 AI 编写**：全部源码、架构设计、Bug 定位与修复、界面设计与截图、文档与发布流程，均由 **DSH（DeepSeek Harness）AI 编程助手** 完成。

人类作者 kelvinhe 做的事只有三件：

1. **提需求**：想要什么、不好用在哪、什么场景会出事；
2. **给权限**：把路由器的访问通道开给 AI；
3. **验收**：用起来看效果，不满意就继续说哪里不对。

没有一行代码是手写的，也没有一条命令是人手敲的。

| 人类做了 | AI 做了 |
| --- | --- |
| 提出「官方 App 看不到谁在用网，想弄一个网页看板」 | 从 `/proc/net/nf_conntrack` 到前端图表，把整个行为管理模块设计并写完 |
| 提出「改完脚本怕丢，想要能一键备份恢复」 | 设计 7 组分片备份 + 三层校验 + 5 组灾难演练，写出 `backup.sh` 495 行 |
| 提出「出了问题不想敲命令，能不能自己体检」 | 写 57 项自检 + 前端页面 + 设计文档 |
| 提出「每周不想手动点，全部自动」 | 设计 15 条 cron 的触发关系与互相兜底 |
| 提出「我要上线 GitHub 给别人用」 | 写 install.sh 一键安装、脱敏、写文档、建仓库并发布 |
| 提出「能不能在飞牛 NAS、手机飞牛 App 里也直接打开，不用记路由器地址」 | 写 fnOS 应用包（`fnos/`）、统一网关、安装向导与 `tools/build-fnos.ps1`，在真机 NAS 上逐页验证；发版自动附 fpk |
| 提出「让 AI 自动部署时顺手也能把飞牛 App 一起装上」 | 在 AGENTS.md 加可选的阶段 6：部署完主动问人类是否连同飞牛应用一起部署，确认后才动手 |
| 指出「这样会出问题」 | 复现 → 定位根因 → 修代码 → 回归验证 → 写进踩坑记录 |
| 给路由器登录权限、给 GitHub 账号 | 全程通过 HTTP / REST API 操作，没用过一次 SSH 登录 |

> 人类给的是**问题**和**验收标准**；AI 给的是**代码**、**架构**和**修不完的 bug**。
> 这个仓库里的每一个文件，都是这条链路跑出来的产物。

---

## 截图

所有截图取自真机（小米 BE7000，固件 OpenWrt 18.06-SNAPSHOT / aarch64；飞牛应用取自家里的飞牛 NAS + 手机飞牛 App），非设计稿。v1.2.0 发布时全部重新拍摄。

### 核心模块

| 概览 | 容器 |
| :---: | :---: |
| ![概览](docs/screenshots/01-overview.png) | ![容器](docs/screenshots/02-containers.png) |
| **镜像** | **存储卷** |
| ![镜像](docs/screenshots/03-images.png) | ![存储卷](docs/screenshots/04-volumes.png) |
| **网络** | **Compose** |
| ![网络](docs/screenshots/05-networks.png) | ![Compose](docs/screenshots/07-compose.png) |
| **行为管理（自研核心）** | **Clash 内嵌** |
| ![行为管理](docs/screenshots/06-behavior.png) | ![Clash](docs/screenshots/08-clash.png) |
| **工具 · 系统自检** | **设置** |
| ![自检](docs/screenshots/09-selftest.png) | ![设置](docs/screenshots/13-settings.png) |

### 行为管理（自研核心）

| 终端（筛选 / 排序 / 管控） | 终端行为详情（7 天访问会话 + 断网 / 限速） |
| :---: | :---: |
| ![终端](docs/screenshots/14-behavior-devices.png) | ![终端详情](docs/screenshots/20-terminal-detail.png) |
| **流量统计（24h / 7 天柱状图 + 下钻）** | **上网记录（按域名聚合）** |
| ![流量统计](docs/screenshots/15-behavior-flow.png) | ![上网记录](docs/screenshots/16-behavior-audit.png) |
| **网站访问（域名 → 应用 / 服务 + 网站图标）** | **特征库（搜刮 / 导入 / 分类 / 图标）** |
| ![网站访问](docs/screenshots/17-behavior-sites.png) | ![特征库](docs/screenshots/18-behavior-apps.png) |
| 规则添加（应用 / 域名 / 终端策略） |
| :---: |
| ![规则添加](docs/screenshots/19-behavior-rules.png) |

### 备份与恢复（自研核心）

| 备份总览 | 校验明细 |
| :---: | :---: |
| ![备份](docs/screenshots/10-backup.png) | ![校验](docs/screenshots/11-backup-verify.png) |

| NAS 同步 + 恢复入口 + 微信通知 |
| :---: |
| ![NAS](docs/screenshots/12-backup-nas.png) |

### 飞牛 NAS（fnOS）应用

| 飞牛桌面入口「BE7000 控制台」 | 手机飞牛 App（WebUI 入口，390×844 视口） |
| :---: | :---: |
| ![飞牛桌面](docs/screenshots/21-fnos-desktop.png) | <img src="docs/screenshots/22-fnos-app.png" width="260" alt="飞牛 App"> |

---

## 更新日志与发行版本

- **当前版本：`v1.2.0`（2027-01-03）** —— 新增飞牛 NAS（fnOS）应用包（桌面入口 + 飞牛 App WebUI 入口 + 统一网关 + 安装向导 + 前端运行时地址配置），发版自动随 Release 附 fpk；自 v1.1.0 以来的更新还包括「网站访问」子模块、终端 7 天访问记录、APP 适配进度、终端搜索/管控、IPv6 归一、Rust 加速模块（metrics + ctmon），以及应用误识别、备份重复打包、流量账本与网关不一致等修复。
- **每次都写清楚**：所有修复与更新按版本记录在 **[CHANGELOG.md](CHANGELOG.md)**；每个版本同时发布到 GitHub **[Releases](https://github.com/kelvinhedell-afk/be7000-console/releases)**（发行说明 = CHANGELOG 对应版本段）。
- 版本号遵循语义化版本；`VERSION`、`install.sh`、`webui/package.json` 三处保持一致。发版流程见 **[docs/RELEASE.md](docs/RELEASE.md)**（改了什么 → 写 CHANGELOG → 升版本 → 提交推送 → 打 tag / 建 Release → 核对页面）。

---

## 它解决什么问题

小米 BE7000 自带 Docker，是这几代小米路由器里少见的「能跑容器」的型号。但官方 App 只给你「容器开关」，其余全没有；社区里的 SimpleDocker 能管容器，却只有容器管理本身。

于是这台机器上实际存在三块彼此割裂的东西：

- **Docker 容器**：要在 A 界面管；
- **网络代理（ShellCrash）**：要在 B 界面管，且面板还经常被路由器的 Web 服务挡住；
- **网络行为**：官方 App 只给一个死板的设备列表，看不到「谁在连哪个域名、这个月用了多少」。

**BE7000 Console 把这三块焊成一个入口**，并补上了路由器系统本身完全缺失的三件事：**持久化的流量账本**、**每日自检**、**整机备份与恢复**。

适合谁：

- 家里有小米路由器、开了 Docker、想要一个像样的家庭网络看板；
- 被运营商/家庭共享网络里的「流量大户」困扰，想知道到底是谁；
- 折腾过头、怕把路由器折腾坏，需要一个「一键回到昨天」的兜底；
- 手头有第二台小米路由器（或以后换机），希望整套东西能搬过去。
- 家里有飞牛 NAS（fnOS），想在飞牛桌面或手机飞牛 App 里直接打开控制台，不用记路由器地址。

---

## 功能一览（能做什么）

| 板块 | 功能 | 在哪 |
| --- | --- | --- |
| Docker 容器 | 容器 / 镜像 / 存储卷 / 网络 / Compose 的查看与启停、容器终端、GitHub 镜像加速 | 容器、镜像、存储卷、网络、Docker Compose |
| 行为管理 · 看板 | 联网状态、实时 WAN 上下行、在线用户、在线 APP、活跃域名、「正在访问」连接级明细、应用分类占比、用户/终端流量排行 | 行为管理 → 看板 |
| 行为管理 · 终端 | 终端搜索（名称 / IP / MAC）、分类筛选、在线优先 / 时间 / 流量排序、批量勾选；**详情弹窗**：实时 / 今日 / 累计流量、MAC / IP、**最近 7 天应用与域名的访问会话**、**断网 / 一键限速 / 自定义限速** | 行为管理 → 终端 |
| 行为管理 · 流量统计 | 24 小时 WAN 上下行柱状图、近 7 天用量柱状图（柱顶总计），点柱子下钻到逐终端 / 逐小时明细 | 行为管理 → 流量统计 |
| 行为管理 · 上网记录 | 按域名聚合的访问记录，按终端筛选 | 行为管理 → 上网记录 |
| 行为管理 · 网站访问 | 域名 → 应用 / 服务归属（域名优先识别 + 网站图标补全 + IPv6 终端归一），按终端筛选 | 行为管理 → 网站访问 |
| 行为管理 · 特征库 | 2000+ 应用 / 服务卡片；应用宝 + Google Play 多源搜刮（热门 / 精选 / 新应用 / 关键词）、勾选导入即入库、分类每天校准、图标按包名补齐（人工选定的永不覆盖） | 行为管理 → 特征库 |
| 行为管理 · 规则添加 | 按应用 / 域名 / 终端下发代理或直连策略（与特征库同源） | 行为管理 → 规则添加 |
| 代理 | ShellCrash / Zashboard 内嵌面板、策略下发、Docker 守卫 | ShellCrash |
| 每日自检 | 57 项检查（通道 / 契约 / 存储 / 容器 / 备份 / 通知）+ 近 14 天趋势 + 改进建议 | 工具 → 系统自检 |
| 备份与恢复 | 日备 7 组 + 周备 2 组、三层校验、U 盘 + NAS（WebDAV / FTP）双目的地、微信通知、从备份包恢复（浏览器直传 / U 盘 / NAS / 命令行） | 工具 → 备份与恢复 |
| 飞牛 NAS 应用 | 飞牛桌面入口「BE7000 控制台」、手机飞牛 App WebUI 入口、统一网关 /app/be7000console、安装向导可改路由器 IP / 端口 | 飞牛桌面 / 飞牛 App |
| 智能体友好 | AGENTS.md 阶段 0–5 执行说明 + 可选阶段 6（飞牛应用）；「一句话」让 AI 自动部署并主动询问是否连同飞牛 App 一起部署 | 仓库根 AGENTS.md |

---

## 自研模块详解

下面 16 个模块是**自己写的**，不是套壳、不是现成方案改的。每个都说明：它做什么、当时为什么非得自己写。

### 1. 行为管理 —— 整个项目的起点

**做什么**

一个页面回答三个问题：**谁在用网、用了多少、连到哪**。

- 实时速率（上下行）与在线终端数；
- 22/26 台终端清单，带品牌图标与识别出的型号名（`ESP-32F4A1` → `米家台灯`）；
- 357 条实时连接：内网 IP:端口 → 目标 IP、域名、协议、状态；
- 今日 / 本月流量按终端排行；
- 上网记录（按域名聚合，直接给出每个 IP 客户端访问的应用/服务）、规则添加、特征库（域名优先识别 + 按应用封禁联动）。

**当时为什么自研**

小米官方 App 的数据粒度是「设备 + 一个粗略速率」，没有连接级明细，没有域名，没有历史累计，重启清零。而现成方案各自缺一块：

| 现成方案 | 为什么没用 |
| --- | --- |
| 官方 App | 只有设备列表，无连接/域名/历史 |
| Portainer | 只管容器，不碰网络 |
| ntopng / nProbe | 要额外一个容器，BE7000 只有 1 GB 内存，跑起来整机卡 |
| AdGuard Home 统计 | 只有 DNS 视角，UDP/TCP 直连 IP 的流量看不见，且它自己就是个容器 |

结论：**数据源其实都在本机**——`/proc/net/nf_conntrack` 有连接表，`/proc/net/dev` 有字节计数，ShellCrash 有域名解析日志。缺的只是「把它们拼起来并持久化」的胶水。于是用 BusyBox 能跑的 `awk` 把这些解析成 TSV，前端画图。

**怎么实现的**

```
/proc/net/nf_conntrack ─┐
/proc/net/dev ──────────┼→ acct.sh (每 5 分钟) → flow-YYYY-MM-DD.tsv
ShellCrash dns log ─────┘                     └→ hist-YYYY-MM-DD.tsv
                                                     ↓
                       CGI: live / conn / clients / flow / activity
                                                     ↓
                                       Behavior.vue（原生 SVG 画图）
```

零额外进程常驻、零额外内存、零 Python 依赖：每次 cron 起一个 sh 跑几百毫秒就退出。

---

### 2. 流量账本与历史归档 —— 「这个月谁偷跑流量」

**做什么**

按 5 分钟粒度给每台终端记账，落成两个文件族：

- `flow-YYYY-MM-DD.tsv`：当天明细，保留 14 天；
- `hist-YYYY-MM-DD.tsv`：按天汇总，保留 30 天。

能直接回答「上周三晚上谁在下东西」「这个月哪台设备流量涨了 10 倍」。

页面上在 **行为管理 → 流量统计** 看：24 小时 WAN 上下行柱状图、近 7 天用量柱状图（柱顶显示当天总计），点柱子下钻到该小时/该天的逐终端流量；终端表支持搜索、当日/7 天/日均/高峰时段排序与四类条件筛选。详见 [docs/VISITS.md §14](docs/VISITS.md)。

**当时为什么自研**

路由器原生的字节计数器是**易失的**：重启归零，跨天不累计。运营商账单按月算，家庭共享网络也按月吵架，需要一个能持久化的账本。市面上的流量统计要么依赖 netflow 采集器（要额外机器），要么就是易失的瞬时值。

**踩过的坑（值得单独说）**

清理策略原本写的是 `find -mtime +14 -delete`。跑了一个月才发现 **`/data` 被撑爆**——因为本机 BusyBox 1.25.1 的 `find` **根本不支持 `-mtime`**，报 `find: unrecognized: -mtime`，而错误被 `2>/dev/null` 吞了，于是**一个文件都没删过**，流量文件堆到 22 个、3.2 MB，把 21 MB 的 `/data` 吃掉 84%。

修复方式是换成**按文件名日期序保留最新 N 个**（文件名本身含 ISO 日期，`ls | sort | head -n -N`），并加了两道守门：`/data` 剩余 < 2 MB 时把保留数砍到 7；`ensure.sh` 每 10 分钟检查一次空间。

---

### 3. 终端识别、图标库与分类

**做什么**

把 MAC 表里的一串十六进制变成看得懂的东西：

- MAC 前缀 → 厂商（`Xiaomi Communications`）；
- 小米 IoT 型号库（`chuangmi.camera.039c01` → `小白摄像头`）；
- 每台设备一个图标（从应用商店抓取，缓存在 U 盘）；
- 手动改备注、改分类（手机/电脑/摄像头/音箱/网络设备）。

**当时为什么自研**

小米 App 的设备名常是 `lumi.acpartner.mcn02` 这种型号串，肉眼不可读；而「家里到底有几个摄像头」这种问题，换成图标一眼就清楚。型号库由 `miot.sh` 定时解析米家设备接口与型号映射表增量更新到 `devmodels.tsv`，配合 `/cgi-bin/devicon` 显示对应设备图标。

图标体积不小（641 个文件 7.3 MB），`/data` 只有 21 MB，所以图标实体放在 U 盘，`www/icons` 用**软链接**指过去 —— 路由器重启后 uhttpd 照常跟随软链，页面无感。

---

### 4. 每日自检 —— 57 项，一个百分比

**做什么**

每天 06:10 自动跑 57 项检查，覆盖：

| 层 | 检查什么 |
| --- | --- |
| 通道 | uhttpd / ttyd / Docker API 端口是否在听 |
| 契约 | 28 个 CGI 是否返回约定结构（不是「有响应」而是「有正确的 key」） |
| 存储 | `/data` 剩余、`/mnt/usb-*` 挂载、软链指向、备份是否新鲜 |
| 容器 | 容器数、镜像数、`docker inspect` 可解析 |
| 备份 | 最近一套的 md5 / 成员数 / 校验状态、NAS 同步是否 ok |
| 通知 | 微信通道是否已配置且能发 |

输出：今日通过率、近 14 天趋势、逐项明细（模块/检查项/严重度/耗时/结论/备注）、以及**改进建议**（连续失败的项会升级为建议）。

**当时为什么自研**

路由器没有 `systemd`，没有监控，出问题只能 SSH 进去一条条 `ps`/`netstat`/`curl` 试。而「我知道该怎么查」这件事本身就是经验——把经验写成脚本，人只需要看一个数字：**57/57 · 100%**。

设计文档在 [`docs/SELFTEST.md`](docs/SELFTEST.md)（原架构分册），讲了判定语义、三层探测、定档 06:10 的推理、日志保留与容量算术。

---

### 5. 全模块备份 —— 定时、分片、可校验、双目的地

**做什么**

每天 03:35 自动把整台路由器的「自建部分」打成 7 个分片包：

| 组 | 内容 | 日备大小 |
| --- | --- | --- |
| `p-monitor` | 面板前端、28 个 CGI、23 个脚本 | ~3 MB |
| `p-etcext` | `/data/etc/config`、SSH 持久化、crontab、mi_docker 配置 | ~1 MB |
| `p-shellcrash` | ShellCrash 全部配置与规则 | ~6.8 MB |
| `p-userdata` | 应用库、备注、图标索引 | ~2.3 MB |
| `p-docker-meta` | 每个容器的 `inspect` JSON + 生成的 `run-<容器>.sh` | 几 KB |
| `p-docker-app` | AdGuard 配置、ttyd | 几 KB |
| `p-restore` | 恢复器自身 + 恢复说明 | 几 KB |

周日额外打两组：

| 组 | 内容 | 周备大小 |
| --- | --- | --- |
| `p-images` | `docker save` 全部镜像 | ~85 MB |
| `p-docker-engine` | dockerd/containerd/runc 等 10 个引擎二进制 + `mi_docker` 服务脚本 | ~68 MB |

总计：**日备 7.6 MB / 10 秒**，**周备 178 MB / 285 秒**。

**三层校验**（任何一层不过就标记失败、不写 `UPLOAD.OK`、并微信报警）

1. 每个分片：`md5` + 成员数 + 实际解包测试；
2. 结构清单：20 个必须存在的关键路径（面板入口、CGI、软链、crontab、引擎二进制…）；
3. 内容校验：所有 shell 脚本 `sh -n` 语法检查、所有 JSON 可解析。

**双目的地**

- **U 盘**：`/mnt/usb-*/backups/set-YYYYMMDD-HHMM[-w]/`，保留日备 7 + 周备 4；
- **NAS（WebDAV 优先，失败自动回落 FTP）**：同步同样的目录结构，局域网约 20 MB/s，日备 1–2 秒、周备 9–12 秒；保留日备 14 + 周备 4 + 整包 6。

面板「立即完整备份并同步」= 先做一次**周备**（含镜像、Docker 引擎、静态资源，约 180 MB，约 6 分钟），校验通过后自动推 NAS；只补传某一套时用 `nas_sync.sh <set>`。

另附一层「整包」：`packs/<set>.tar.gz`，一个文件就能拷走全套。

**当时为什么自研**

这是作者最痛的地方。以前每次改脚本都是「我知道我改了三个文件，但记不清哪三个」，一旦换机或 U 盘坏了，等于**从零重建**。市面上的备份工具（rsync/tar 脚本）只负责「拷」，不负责「拷得对不对」和「能不能装回去」——而这两件事才是备份的全部意义。

要求是「**全过程无需人工干预**」，所以它必须自己判断成败、自己报警、自己重试：

- 备份失败 → `ensure.sh` 每小时补跑一次；
- 校验失败 → 微信推送「本地备份校验失败」；
- NAS 同步失败 → 微信推送，成功后自动补推并再发一条「已恢复」；
- 每天成功 → 发一条「每日备份正常」日报（含体积/校验/NAS/剩余空间）。

---

### 6. 恢复器 —— 三种灾难，一套脚本

**做什么**

`backup_restore.sh` 随每个备份包分发（`--check` / `--dry-run` / `--apply`），能处理：

| 场景 | 脚本自动做什么 |
| --- | --- |
| **A. `/data` 被格式化 / 固件重刷** | 自动 `mkdir` 目标、解 7 组包、重建软链、合并 crontab、起服务、自检 |
| **B. 换了一块新 U 盘**（挂载点从 `usb-179149d7` 变成别的） | 改写 9 个文件里硬编码的旧 USB 路径 → 当前路径；从备份包里还原 Docker 引擎（68 MB）到新盘；重建图标/面板软链 |
| **C. 换一台带 Docker 的小米路由器** | 探测新机架构与磁盘、安装 `mi_docker` 服务脚本与 10 个引擎二进制、`docker load` 全部镜像、按 `run-<容器>.sh` 重建容器与端口绑定 |

**当时为什么自研**

因为**没做恢复验证的备份等于没有备份**。市面上没有为「小米路由器 + U 盘 + Docker」这个组合准备的恢复工具，而这三件事恰恰是这个环境里最容易坏的三样：`/data` 是 UBI 卷（会满会坏）、U 盘会被拔会坏、路由器会被刷机。

所以作者要求「假设这三种都发生，你能不能拉回来」，于是有了 5 组隔离演练（不碰真机，全在 `/mnt/usb/.../_drill/` 下跑）：

| 演练 | 场景 | 结果 |
| --- | --- | --- |
| A | `/data` 清空、无面板、无 Docker | 13 项断言全过；引擎还原 223,728 KB；旧路径残留 0 |
| B | 换新盘，挂载点不同、盘是空的 | 引擎就位、9 个文件路径改写、软链指向新盘 |
| C | `/data` 目录都不存在 | 自动创建后恢复成功 |
| D | 只有日备、没有引擎包 | 自动借用 `/backups/engine/` 共享副本 |
| E | 把备份集拷到另一个目录再恢复 | 全过 |

关键数字：**`/data` 空盘恢复后实际占用 14,020 KB**，而真机 `/data` 总量 21,100 KB —— 装得下，没有算错空间。

（早期这里踩过一个坑：按 tar 求和估算需要 23 MB，会比真实占用高 60%，导致在空盘上误判「空间不足」而拒绝恢复；改用 `du -sk` 实测后修正。）

---

### 7. 浏览器直传备份包 —— 没有 HTTP 服务也能救

**做什么**

在「备份与恢复」页把 `be7000-*.tar.gz` **直接拖进浏览器**，路由器端接收 → 解包 → 全量校验 → 一键恢复。不需要 FTP、不需要 SMB、不需要 `scp`、不需要开 SSH。

**当时为什么自研**

作者提了一个很实际的场景：**"万一哪天没有能通过 HTTP 访问我电脑的位置，SSH 又不方便，怎么办？"**

现有的三条恢复路径（从 U 盘恢复、从 NAS 拉、让路由器 `curl` 一个 URL）全都依赖「路由器能访问到包」。而人在外地、只带着笔记本和一根网线时，最自然的动作就是「把文件拖进网页」。

技术上要过两道坎：

1. uhttpd 默认 `script_timeout=60`，170 MB 的周备上传必然被掐断 → 启动参数改 `-t 600`；
2. CGI 若把上传流整个读进内存，1 GB 的路由器会 OOM → 用 `dd bs=64k` 流式落盘，实测上传 68 MB 时 `free` 只掉 25 MB。

前端不做假进度：用 `XMLHttpRequest.upload.onprogress` 显示真实百分比，传完再显示「正在解包并校验」。

---

### 8. 整套前端重写

**做什么**

10 个模块的单页应用：`overview / containers / images / volumes / networks / behavior / compose / clash / tools / settings`。

- Vue 3 + Tailwind，无 vue-router（自研 hash 路由，省 20 KB）；
- `<keep-alive>` 保活页面，切页不重新拉数据；
- 手机端底部 Tab + 抽屉导航；
- 产物 **236 KB**（一个 JS + 一个 CSS），直接塞进 `simple-docker` 容器的 static 目录；
- 「工具」页拆成两个横栏二级菜单：**系统自检** / **备份与恢复**（`#/tools/selftest`、`#/tools/backup`）。

**当时为什么自研**

SimpleDocker 原界面是 Vue2 + Ant Design，中文缺、体积大、没有任何监控页；而这台机器只有 1 GB 内存，容器里跑一个重前端是浪费。自己写 13 个文件 4148 行，换来一个 236 KB、能塞进容器、能上手机的界面。

---

### 9. 看门狗 `ensure.sh` —— 没有 systemd 的自愈

**做什么**

每 10 分钟检查并修复 10 件事：

1. `uhttpd` 9002 没在听 → 拉起；
2. `ttyd` 9003 没在听 → 拉起；
3. crontab 被固件重置 → 补回 15 条；
4. 容器 static 里的 10 个注入 JS 丢了 → 重新 `docker cp` + 注入 `<script>`；
5. 前端版本不一致（宿主 vs 容器）→ 自动重切；
6. AdGuard DNS 劫持规则丢失 → 补 `iptables`；
7. 封禁名单（`xq-block`）丢失 → 补规则；
8. 图标抓取队列 → 继续跑；
9. `/data` 剩余 < 2 MB → 砍流量文件保留数、守卫软链；
10. 备份超过 26 小时没成功 / NAS 没同步 → 后台补跑（每小时一次限流）。

**当时为什么自研**

小米路由器的 `/etc` 是 **ramfs**（重启即失），`/data` 是 UBI 卷（会满），容器重启后 static 会被镜像内容覆盖。三件事叠加的结果是：**任何「改完就完」的配置都会在某个重启后消失**。

没有 systemd、没有 supervisord，只能自己写一个「把机器拉回应有状态」的脚本，让 cron 定时喂它。

---

### 10. 一屏三用：Clash 内嵌 · 策略下发 · Docker 守卫

**做什么**

- **Clash 内嵌**：ShellCrash 的 Web 面板作为一个页签嵌进 SPA（`iframe` + 同源代理），不用另开网址、不用记第二个密码；
- **策略下发** `policy.sh`（每分钟）：把策略文件写进 shellcrash 的规则目录，保证「哪个终端走代理、哪个直连」始终生效；
- **Docker 守卫** `docker-guard.sh`（每 5 分钟）：dockerd 挂了就重启，`mi_docker` 服务脚本缺失就从 U 盘补。

**当时为什么自研**

这三块原本是三个彼此不知道对方存在的系统。作者的原话大意是：**每次想看代理状态要开一个网址，想看容器要开另一个，密码还不一样，手机上更难受。**

把它们收进一个入口的代价是必须自己处理跨域、iframe 鉴权与容器生命周期——但收益是「手机上点两下就能看」。

---

### 11. 终端管控与行为详情 —— 看得见，也管得住

**做什么**

- 终端表：搜索（名称 / IP / MAC）、分类筛选、在线优先 / 时间 / 流量排序、批量勾选；
- 每台终端一个「行为详情」：实时 / 今日 / 累计流量、MAC / IP / 类型，**最近 7 天的应用与域名访问会话**（开始 / 结束时间、访问中、时长），以及对这台终端的**断网 / 一键限速 / 自定义限速**；
- 断网与限速同时挂到 `FORWARD` 和 `INPUT`（Clash 的 REDIRECT 在 INPUT 终结，只封 FORWARD 拦不住），并用 `SKIP_HWNAT4QOS` 标记把被限速终端排除出 NSS 硬件转发；配置 `qos.conf` / `blocked_clients` 在 `/data/monitor`，`termctl.sh guard` 每分钟校验重放（`termctl.sh apply` 可手工重放）。

**当时为什么自研**

官方 App 只看得到一个设备名，限速与封禁更无从谈起；而小米原厂 NSS 硬件转发会绕过 netfilter，普通 `iptables` / `tc` 对已经建立的转发流不生效 —— 只能自己写「下行 HTB + 上行 hashlimit + NSS 标记」这套组合。

---

### 12. 网站访问与上网记录 —— 域名视角的两种看法

**做什么**

- **网站访问**：把连接流按「目标域名 → 应用 / 服务」归属，给出服务卡片、域名排行与网站图标（缺失时 `favfill` 批量补齐）；同一台手机的 IPv6 地址经 ARP / IPv6 邻居表与 `ip6map.tsv` 归一到同一个终端；
- **上网记录**：按域名聚合的访问清单，按终端筛选；
- 访问记录分两层：**聚合计数**（`visit_collect.lua` 每分钟采集，按分钟分桶的滑动窗口，只保留近 10 分钟）与**最近 7 天会话**（`visit_sessions.lua`，带起止时间与「访问中」状态，面板关着也由 `visit_auto.sh` 每分钟持续记录）。

**当时为什么自研**

小米路由器没有「哪个设备访问了哪些网站、访问了多久」这层数据；AdGuard 只有 DNS 视角，Clash 只有代理视角，而真正经过网关的是 conntrack + DNS 日志 + 邻居表的组合。把三者对齐（同一套域名规则、IPv6 归并、滑动窗口）之后，「正在访问」才从一堆 IP 变成看得懂的应用和网站。

---

### 13. 特征库与识别引擎 —— 域名优先，前后端同源

**做什么**

- `app_domains.tsv` 是域名规则的**单一事实源**（后缀 / 精确域名、优先级、`drop` 摘除错位域、`@bg` 系统自动流量分流、`cidr` 纯 IP 兜底、`@app` 网络 / 云服务卡）；
- 后端 `libmatch.lua`、前端 `webui/src/apps.js` 使用**同一套匹配算法**（1777 个样本对拍 0 差异），`/cgi-bin/visits` 每行直接带应用 / 服务 `aid`；
- 特征库页面：应用宝 + Google Play 多源搜刮（`appsearch` 支持 hot / top / new / kw，后台 `play_sweep.sh` / `yyb_sweep.sh` 运行、前端轮询 pending）、勾选导入幂等入库、后台单个工人按包名精确抓图、分类每天由 `recat.sh` 按商店元数据校准、图标由 `ifetch.sh` / `iconfix.sh` 按包名核对（手工选定的 `manual` 图标永不覆盖）。

**当时为什么自研**

商店没有「给我一份能直接做域名归属的库」的接口；而 `apps.tsv`、前端列表、策略脚本、图标系统各自演化就会互相打架（同一个 App 两张卡、两个分类、不同图标）。收敛到一张表 + 一个匹配器之后，识别、展示、封禁说的才是同一件事。

---

### 14. Rust 加速模块 —— 在 1 GB 内存的路由器上做对账

**做什么**

- `rust/metrics`：给自检 / 监控提供更快的指标计算；
- `rust/ctmon`：常驻读 `/proc/net/nf_conntrack`，按连接字节增量给每台终端记账 —— 取代 iptables XQ 链计数（NSS 硬件转发会绕过 netfilter，XQ 只数到慢路径首包，导致「用户流量 Top8 只有 MB 级、网关却几 GB」）；
- `ctmon.sh` 负责守护与原子锁（`create_new(true)` + `/proc/<pid>` 判活 + 120 s 过期），`acct.sh` 后台拉起它，Rust 不可用时自动回退到 shell 采集。

**当时为什么自研**

设备上只有 BusyBox sh / awk，实时遍历 conntrack 并做增量聚合太慢，用 C 交叉工具链又太重。Rust 静态交叉编译成一个几 MB 的二进制放到 U 盘、`/data` 只放启动脚本与回退守卫，是这台机器上能接受的折中。

---

### 15. 飞牛 NAS（fnOS）应用 —— 从路由器到家庭入口

**做什么**

- `fnos/` 是标准 fnOS 应用包（appname `be7000console`）：装好后飞牛桌面出现「BE7000 控制台」入口（仅管理员可见），点击在桌面窗口中内嵌打开整套控制台；飞牛 App（≥ 1.36.0）里也作为 WebUI 容器入口出现；
- 容器用 `nginx:1.27-alpine` 监听 `app.sock`，按 `/app/be7000console` 前缀把 API / legacy 转发到路由器 `:9001`、CGI / 图标 / zash / 静态转发到 `:9002`，保留 query（`?k=&t=&tk=`）、`Authorization`、请求体与 900 s 长超时；
- 安装向导可配路由器 IP 与 9001 / 9002 端口，应用设置里改完自动重写 `config.js` / `nginx.conf` 并重启容器；
- 前端新增 `webui/src/runtime.js`：有 `window.__BE_CONFIG__` 时全部走同源网关前缀（`api.js` / `cgi.js` / `apps.js` / `links.js` 与各页面运行时拼地址），没有 `config.js` 的路由器直连保持原行为；
- 工具：`tools/make-fnos-icon.py` 生成图标、`tools/build.sh` 同时同步 `fnos/app/docker/html`、`tools/build-fnos.ps1` 在 NAS 上 `fnpack build --nosign` 并取回 fpk、`tools/release.ps1` 发版自动附 fpk。

**当时为什么自研**

路由器面板只能在家里、记住 IP 才能开；飞牛 NAS 是家里的 7×24 入口，飞牛 App 又支持 WebUI 容器。把控制台挂到飞牛网关后面，等于给路由器面板加了一个从手机也能用的入口，同时 NAS 不存数据、不占端口、不做第二次鉴权 —— 登录与状态仍然只在路由器上。

---

### 16. 给 AI 的部署说明书 —— 「一句话让 AI 开始自动部署」

**做什么**

- 仓库根 `AGENTS.md` 是给 AI 智能体的执行说明：**阶段 0 探测 → 阶段 1 判断 SSH → 阶段 2 拿 root → 阶段 3 部署 → 阶段 4 验收 → 阶段 5 交付**，加一条**可选的阶段 6：飞牛 NAS（fnOS）应用**；
- 「一句话」提示词（README 顶部、llms.txt）让用户把仓库链接丢给任意编码智能体，AI 按 AGENTS.md 执行，需要人类配合（登录后台 / 复制公钥 / 确认重启）时停下来问；
- 阶段 6 的约定：路由器端装完并验收通过后，AI **主动问人类**「家里有没有飞牛 NAS？要不要把控制台也装成飞牛应用（桌面入口 + 飞牛 App 的 WebUI 入口）？」—— 只有人类确认后才按 `docs/FNOS.md` 构建 / 安装 fpk；不确认则跳过，不影响路由器端。

**当时为什么自研**

这个项目本身就是「人类出题、AI 干活」跑出来的：需求、排障、发版都要让 AI 能复用。把部署经验写成可执行的阶段（含红线、已知坑、验收数字、什么时候该停下来问人），另一台路由器 / 另一位用户只要一句提示词就能复刻，而不是靠口头传授。

---

### 附：其它自研小件

| 文件 | 作用 |
| --- | --- |
| `ghmirror.js` + `ghmirror` CGI | GitHub 加速镜像管理（给容器拉镜像用） |
| `compose.js` + `compose` CGI | Compose 项目列表与启停 |
| `pagehost.js` | 把外部页面挂到 SPA 内（同源代理） |
| `ttyd-up.sh` | 网页终端看守（:9003） |
| `rate.sh` | 限速规则下发 |
| `dedupe.sh` | 去重工具（历史遗留，已被 `recat.sh` 吸收） |

---

## 架构

```
                      ┌──────────────────── 浏览器 ────────────────────┐
                      │  http://路由器IP:9001                          │
                      └───────────────┬───────────────────────────────┘
                                      │
                     ┌────────────────▼─────────────────┐
                     │  Docker 容器 simple-docker :9001  │
                     │  （static 被替换为本项目前端产物） │
                     └────────────────┬─────────────────┘
                                      │ 读 Docker API /var/run/docker.sock
        ┌─────────────────────────────┴──────────────────────────────┐
        │                        路由器系统                            │
        │                                                            │
        │  uhttpd :9002 ── docroot /data/monitor/www ── CGI /cgi-bin  │
        │       │                  27 个单文件 sh CGI                 │
        │       └── 静态：面板自研页 / AdGuard / 图标库(软链→U盘)      │
        │                                                            │
        │  cron（15 条）                                              │
        │    */5  acct.sh        流量账本                             │
        │    */10 ensure.sh      看门狗（自愈 10 件事）               │
        │    10 6 selftest.sh    57 项自检                            │
        │    35 3 backup.sh run  全模块备份 → USB + NAS               │
        │                                                            │
        │  ttyd :9003  网页终端                                      │
        └─────────────────────────────┬──────────────────────────────┘
                                      │
                     ┌────────────────▼─────────────────┐
                     │  USB /mnt/usb-*/                  │
                     │   backups/  set-*/ payload/       │
                     │   mi_docker/ 引擎二进制 + 镜像库   │
                     │   panel/ 图标库（/data 只放软链）  │
                     └──────────────────────────────────┘
                                      │
                     ┌────────────────▼─────────────────┐
                     │  NAS（WebDAV :5005 / FTP :21）    │
                     │   路由器备份/be7000/<set>/…       │
                     └──────────────────────────────────┘
```

**设计原则**

1. **单文件 CGI**：每个功能一个 sh 文件，没有框架、没有守护进程，请求来了跑几百毫秒就退。1 GB 内存的机器上，这是最省的做法。
2. **状态用文件**：没有数据库。`index.tsv` 是备份台账、`nas.state` 是同步状态、`flow-*.tsv` 是流量账本。坏了一个文件只坏一个功能。
3. **大文件放 U 盘**：`/data` 只有 21 MB，图标、镜像、备份、引擎二进制全在 U 盘，`/data` 里只留软链和脚本。
4. **一切可校验**：备份有三层校验、自检有 57 项、恢复有 `--check`/`--dry-run`。
5. **一切可自愈**：任何「必须存在的状态」都有一个 cron 去检查它、并把它拉回来。

---

## 快速开始

### 第 0 步：开 SSH（绕不过去）

原厂固件默认关闭 22 端口。**先按 [docs/SSH.md](docs/SSH.md) 把 shell 拿到**，再回来做下面任选一种方式。

两条路，按顺序试：

| 路径 | 适用 | 耗时 | 做法 |
| --- | --- | --- | --- |
| **A 官方开关** | 1.0.x 与部分 1.1.x | 1 分钟 | `nvram set ssh_en=1` + 把 dropbear 的 `channel` 改成 `debug` |
| **B 容器逃逸** | **1.1.38 及之后实测可用** | 10 分钟 | 借原厂 Docker 容器内 root，通过 cgroup v1 `release_agent` 以宿主 root 执行脚本 |

两条路都附带**持久化**（重启自动重开）、**8 项验收清单**、**一键回滚**，见 [docs/SSH.md](docs/SSH.md)。

### 方式一：一键安装（推荐）

```sh
# 1. 把仓库放到路由器上（U 盘最省事）
#    U 盘插到电脑，拷进 be7000-console 目录，再插回路由器
# 2. 先干跑一遍，看看它要做什么
sh /mnt/usb-*/be7000-console/install.sh --dry-run
# 3. 正式安装
sh /mnt/usb-*/be7000-console/install.sh
```

`install.sh` 会自己完成 7 步：探测架构与磁盘 → 找 U 盘 → 检查/启动 Docker → 部署脚本与 CGI → 部署前端 → 写 15 条 cron → 起服务并自检。装完打开 `http://路由器IP:9001`。

> 详细参数、依赖说明、失败回滚见 [`docs/DEPLOY.md`](docs/DEPLOY.md)。

### 方式二：从现有备份恢复（换机/重装最省事）

```sh
# 解包后进 restore 目录
tar -xzf be7000-set-XXXX.tar.gz -C /tmp/x
sh /tmp/x/*/restore/restore.sh --check     # 只检查，不动手
sh /tmp/x/*/restore/restore.sh --dry-run   # 演练，列出要动哪些文件
sh /tmp/x/*/restore/restore.sh --apply --force
```

### 方式三：只有网线和浏览器

打开面板 →「工具 → 备份与恢复」→「从备份包恢复」→ 把 `be7000-*.tar.gz` 拖进虚线框 → 等校验显示「通过」→ 点「正式恢复到本机」。

### 方式四：飞牛 NAS（fnOS）应用 —— 在飞牛桌面 / 飞牛 App 里打开

路由器端已装好之后，如果家里有飞牛 NAS（fnOS 1.2.1202、x86_64 已验证），可以把控制台装成飞牛应用：飞牛桌面出现「BE7000 控制台」窗口入口，手机飞牛 App（≥ 1.36.0）里也能直接打开，**不用记路由器 IP**。

```sh
# 1. 构建未签名 fpk（本机 PowerShell，会自动上传到 NAS 在 NAS 上 fnpack 打包并取回）
powershell -ExecutionPolicy Bypass -File tools/build-fnos.ps1
# 产物：release/fnos/be7000console-<版本>-nosign.fpk

# 2. 在飞牛网页（默认 http://NAS_IP:5666）→ 应用中心 → 手动安装，选这个 fpk
#    安装向导里填路由器 IP 与 9001 / 9002 端口（默认即 http://192.168.31.1）
```

- 手机飞牛 App 里作为「WebUI」容器入口出现；访问网关是 `http://NAS_IP:5666/app/be7000console/`。
- 应用设置里可以改路由器 IP / HTTP 端口 / CGI 端口，改完自动重写配置并重启容器。
- 或者从 GitHub Release 的 Assets 里直接下载 `be7000console-<版本>-nosign.fpk`（v1.2.0 起每个 Release 都附）。
- 详细步骤、配置对照表与故障排查见 [`docs/FNOS.md`](docs/FNOS.md)。**飞牛应用是可选项**：不装它，路由器端一切照旧。

> 让 AI 自动做：把本仓库链接丢给一个编码智能体，它按 AGENTS.md 执行；路由器端验收通过后，它会主动问你要不要连同飞牛应用一起部署，你同意后再按阶段 6 执行。

---

## 定时任务一览

装完之后，路由器的 crontab 里会有这 15 条（`install.sh` 负责写入，`ensure.sh` 负责被固件清掉后补回；`--with-ssh-persist` 会再加 1 条 ssh 持久化）：

| 时间 | 脚本 | 作用 |
| --- | --- | --- |
| `*/5 * * * *` | `acct.sh` | 流量账本：5 分钟粒度记账 |
| `* * * * *` | `wanstat.sh` | 外网状态与速率采样 |
| `* * * * *` | `policy.sh` | 代理策略下发 |
| `* * * * *` | `visit_auto.sh` | 「正在访问」自动采集（`visit_collect.lua` + 7 天会话采集） |
| `*/2 * * * *` | `ttyd-up.sh` | 网页终端看守 |
| `*/10 * * * *` | `ensure.sh` | **看门狗**：10 件事自愈 |
| `*/10 * * * *` | `devnames.sh` | 终端名解析 |
| `*/10 * * * *` | `icon_auto.sh` | 特征库图标按包名自动补齐（人工选定的不覆盖） |
| `*/15 * * * *` | `miot.sh 4` | 米家设备型号增量更新 |
| `*/5 * * * *` | `ctmon.sh` | 逐设备流量计量（conntrack，替代 XQ/iptables 计数） |
| `*/5 * * * *` | `docker-guard.sh` | dockerd 守卫 |
| `* * * * *` | `termctl.sh guard` | 终端断网 / 限速规则校验重放 |
| `30 5 * * *` | `recat.sh all 120` | **特征库分类按包名校准**（每天限量 120 个，人工指定分类永不覆盖） |
| `10 6 * * *` | `selftest.sh` | **57 项自检** |
| `35 3 * * *` | `backup.sh run` | **全模块备份**（周日自动升级为周备） |

> **域名优先识别架构（2026-12-28 升级）**：特征码库新增 `app_domains.tsv` 作为域名规则单一事实源（后缀/精确域名、优先级、`drop` 摘除错位域、`@bg` 系统自动流量分流、`cidr` 纯 IP 兜底、`@app` 网络/云服务专用卡）。后端统一走 `libmatch.lua`，前端 `apps.js` 与它同规则同源（1777 个样本对拍 **0 差异**）；`/cgi-bin/visits` 输出每行直接带应用/服务 `aid`，并通过 ARP/IPv6 邻居表把同一台手机的 IPv6 地址归一到其 IPv4、用 Clash 会话学习 `(客户端, 目标IP)→域名` 反哺纯 IP 流量。`domain_rules_sync.sh` 还会把规则同步进 `apps.tsv` 第 5 列，保证「按应用拉黑策略」和「流量归属」用的是同一套域名。实测 `/cgi-bin/visits` **100% 流量字节归入具体应用/服务**（系统自动流量单独统计：推送保活 / 自动更新 / 时间同步 / 证书校验 / 统计上报等）。
>
> 特征库与图标分工：`apps.tsv` 只放**有真实业务域名**的应用规则（负责「正在访问」归属），`custom-apps.tsv` 放按包名收录的应用；`/cgi-bin/apps` 输出时按包名合并去重，保证同一个 App 只出现一张卡片。分类每天由 `recat.sh` 按包名查应用宝/Google Play 官方元数据校准（`libmeta.lua` 内置精确包名映射表兜底）；图标由 `ifetch.sh` / `iconfix.sh` **按精确包名**核对（手工选定的 `manual` 图标永不覆盖，新图标下载失败绝不动旧图）。原来的 `yyb_crawl.sh`（相似推荐反推分类并每天污染 `apps.tsv`）与 `icon_audit.sh` / `audit_cats.sh` 已从定时任务中移除。

---

## 日常维护

### 每天看什么

打开面板 →「工具 → 系统自检」，看那个百分比。

- **100%**：什么都不用做；
- **有 P3 项失败**：功能降级但可用（例如某次 NAS 没连上），页面会给建议；
- **有 P0 项失败**：核心通道断了，按建议修，或直接恢复最近备份。

### 备份在哪、怎么找回来

| 位置 | 路径 | 保留 |
| --- | --- | --- |
| U 盘 | `/mnt/usb-*/backups/set-*` | 日备 7 + 周备 4 |
| NAS | `路由器备份/be7000/` | 日备 14 + 周备 4 + 整包 6 |
| 微信 | 每天一条「每日备份正常」日报 | — |

恢复的完整流程（含三种场景、命令行、浏览器上传）见 [`docs/BACKUP_RESTORE.md`](docs/BACKUP_RESTORE.md)。

### 出问题先做什么

1. 跑一次自检：`sh /data/monitor/selftest.sh`；
2. 看 `ensure.sh` 有没有把东西拉回来：`cat /data/monitor/*.log`；
3. 看备份状态：`sh /data/monitor/backup.sh --status`、`sh /data/monitor/nas_sync.sh --status`；
4. 还不行就恢复最近一套备份（`--dry-run` 先看一眼）。

更多见 [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md)。

> **两个「看起来像 UI 问题、其实是数据/连接层问题」的经典故障**，复盘写在 [`docs/VISITS.md`](docs/VISITS.md)：
> 「正在访问」长期只有 GitHub / Telegram（错把 DNS 日志当访问记录 + 应用按首个命中归属），
> 以及首屏偶发 6–12 秒卡死（跨源 + `Authorization` 头触发 CORS 预检，预检毒化 uhttpd 的 keep-alive 连接池）。

### 升级

```sh
# 改前端
cd webui && pnpm install && pnpm build      # 产物在 webui/dist
sh tools/build.sh                            # 同步到 device/v2 并给出部署命令
# 改设备脚本
# 直接改 device/root/*.sh，然后重跑 install.sh（幂等）
```

升级前建议手动跑一次备份：`sh /data/monitor/backup.sh run`。

**发版（维护者）**：每次修复/更新都要写进 [CHANGELOG.md](CHANGELOG.md)，升 `VERSION` 后提交推送，再按 [docs/RELEASE.md](docs/RELEASE.md) 打 tag 并创建 GitHub Release（`tools/release.ps1` 可一键完成）。

### 想改配置

| 要改什么 | 改哪里 |
| --- | --- |
| NAS 地址/账号 | `/data/monitor/nas.conf`（首次从 `config/nas.conf.example` 复制） |
| 微信通知 | `/data/monitor/notify.conf`（`PROVIDER` + `TOKEN` 两行） |
| 保留策略 | `nas.conf` 的 `KEEP_DAILY` / `KEEP_WEEKLY`；U 盘侧在 `backup.sh` 的 `PRUNE_*` |
| 面板登录 | 面板用的是 `simple-docker` 容器的账号，改容器环境变量 |

---

## 目录结构

```
be7000-console/
├── README.md                 # 本文件
├── AGENTS.md                 # 给 AI 智能体的执行说明书（把它丢给 AI，自己跑起来）
├── llms.txt                  # 给 LLM 的极简索引
├── install.sh                # 一键安装（7 步，支持 --dry-run）
├── uninstall.sh              # 卸载（保留 /data 里的用户数据）
├── VERSION
├── device/                   # 要部署到路由器的东西
│   ├── root/                 #   → /data/monitor/   23 个 shell 脚本 + 10 个注入 JS + 数据模板
│   ├── www/                  #   → /data/monitor/www/
│   │   └── cgi-bin/          #       27 个单文件 CGI
│   ├── v2/                   #   → /data/monitor/v2/  前端构建产物（塞进容器）
│   └── extra/                #   ssh_persist_init.sh（SSH 持久化）+ ssh-escape.sh（开 SSH 用）
├── webui/                    # 前端源码（Vue3 + Tailwind + Vite）
│   └── src/pages/tools/      #   自检页 / 备份页
├── fnos/                     # 飞牛 NAS（fnOS）应用包（Docker + 统一网关，fnpack 打包）
│   ├── manifest              #   appname=be7000console，版本与 VERSION 同步
│   ├── app/docker/           #   nginx 容器与前端产物（html/）
│   ├── cmd/                  #   生命周期脚本（生成 config.js / nginx.conf、启停、状态）
│   └── wizard/install|config #   安装向导：路由器 IP、9001/9002 端口
├── config/                   # 配置模板（*.example，不含真实凭据）
├── docs/
│   ├── SSH.md                # 【第 0 步】开 SSH 两条路径 + 持久化 + 回滚
│   ├── FNOS.md               # 在飞牛 NAS 上运行：fnOS 应用构建、安装、配置、验证与上架说明
│   ├── DEPLOY.md             # 安装与升级
│   ├── ARCHITECTURE.md       # 架构与设计决策
│   ├── BACKUP_RESTORE.md     # 备份与恢复手册
│   ├── SELFTEST.md           # 自检系统设计
│   ├── TROUBLESHOOTING.md    # 排障
│   ├── REFERENCES.md         # 参考来源与引用文案（每个做法的出处）
│   ├── RELEASE.md            # 版本号与发版流程（CHANGELOG → tag → GitHub Release）
│   └── screenshots/          # 真机截图
├── CHANGELOG.md              # 更新日志（每个版本的修复与更新，与 Releases 同步）
└── tools/
    ├── build.sh              # 前端构建 + 同步到 device/v2 与 fnos/app/docker/html
    ├── build-fnos.ps1        # 在飞牛 NAS 上用 fnpack 打 fpk 并取回
    ├── make-fnos-icon.py     # 生成 fnOS 应用图标
    └── release.ps1           # 发版：写 CHANGELOG 段、打 tag、建 Release 并附 fpk
```

---

## 已知限制与技术债（欢迎 PR）

诚实列出，这些是下一版该改的：

1. **只在一台 BE7000 上验证过**。理论上其它能跑 Docker 的小米路由器（万兆版、AX 系列）都行，但没实测；`install.sh` 里的磁盘/网段探测写得比较保守。
2. **硬编码仍在**：`/mnt/usb-*` 有几处写死，换盘靠恢复器改写，不是彻底路径无关。
3. **`ensure.sh` 中文注释有不可逆损坏**（早期一次编码事故，部分注释变成问号或错字），功能不受影响，但读起来碍眼，欢迎重写。
4. **前端没有单元测试**，靠 `selftest.sh` 的契约检查兜底。
5. **`docker load` 的完整恢复只在演练里跑过**，没在真实换机上验证过（演练用的是隔离目录）。
6. **看门狗逻辑较集中**：`ensure.sh` 一个文件做 10 件事，应该拆成 `ensure.d/` 下的小脚本。
7. **没有多用户/权限模型**：面板就是单管理员，适合家用，不适合多人。
8. **飞牛应用只在 x86_64 + fnOS 1.2.1202 上验证**：ARM 架构 fnOS 未测；fpk 目前是**未签名**（`fnpack build --nosign`），只能手动安装，上架官方应用中心要走签名与审核（见 [docs/FNOS.md](docs/FNOS.md) §7）；手机飞牛 App 需 ≥ 1.36.0；经 NAS 外网访问时，内嵌的 Clash 面板因是同源 iframe 不可用，其余模块正常。

---

## 许可

MIT，见 [LICENSE](LICENSE)。

## 致谢

- [SimpleDocker](https://github.com/onlyLTY/dockerCopilot) 提供容器管理的基础镜像；
- [ShellCrash](https://github.com/juewuy/ShellCrash) 提供代理能力；
- [AdGuard Home](https://github.com/AdguardTeam/AdGuardHome) 提供 DNS 与拦截；
- [Trail of Bits](https://blog.trailofbits.com/2019/07/19/understanding-docker-container-escapes/) 把 cgroup v1 `release_agent` 逃逸讲清楚了 —— 开 SSH 的路径 B 基于这个原理；
- [xmir-patcher](https://github.com/openwrt-xiaomi/xmir-patcher) 与 [恩山无线论坛](https://www.right.com.cn/forum/) 的实测帖，是「哪条路走得通、哪条已经被封」的判断依据；
- 小米 BE7000 的 Docker 支持是官方给的，本项目只是把它用满。

每个做法具体引用了哪一句、用在哪，见 **[docs/REFERENCES.md](docs/REFERENCES.md)**。

---

<p align="center">
  <sub>本项目由 <b>DSH（DeepSeek Harness）</b> 编写 —— 人给思路，AI 写代码。</sub>
</p>
