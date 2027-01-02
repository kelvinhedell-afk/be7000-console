# 架构说明

本文讲清楚：**谁在跑、跑在哪、数据怎么流、坏了看哪里**。

Rust 渐进迁移及当前 `metrics` 试点见 [RUST_MIGRATION.md](RUST_MIGRATION.md)。

## 1 运行时组件

| 组件 | 位置 | 谁启动 | 作用 |
| --- | --- | --- | --- |
| `simple-docker` 容器 | Docker（`simple-docker:0.0.7.3`） | `install.sh` 或原厂 | 9001 面板后端，代理 Docker socket；static 被换成本项目前端 |
| `dockerd` 20.10.17 | `$USB/mi_docker/`（原厂 mi_docker 服务提供） | `/etc/init.d/mi_docker` | 容器运行时 |
| `uhttpd` :9002 | `/usr/sbin/uhttpd` | `start.sh`（由 `ensure.sh` 每 10 分钟拉起） | 轻量 CGI 层，docroot `/data/monitor/www` |
| `ttyd` :9003 | `$USB/docker/ttyd/ttyd` | `ttyd-up.sh` | 浏览器终端，带 iptables 限制只允许内网 |
| 22 个 `*.sh` | `/data/monitor/` | cron | 采集、守护、备份、自检 |
| 28 个 CGI | `/data/monitor/www/cgi-bin/` | uhttpd | 供前端调用的 JSON 接口 |
| 10 个 `*.js` | `/data/monitor/` | `ensure.sh` 注入容器 | 早期扩展方案，逐步并入 webui |

## 2 两个端口的配合

```
浏览器
  │
  ├─ :9001 ──▶ simple-docker 容器 ──▶ /var/run/docker.sock ──▶ dockerd
  │            （前端 SPA 由本项目构建，直接替换容器内 static/）
  │
  └─ :9002 ──▶ uhttpd ──▶ cgi-bin/*  （业务数据：流量、设备、自检、备份）
```

前端在 `:9001` 的页面里直接 `fetch('http://<host>:9002/cgi-bin/xxx')`，用 `Authorization: <token>` 带 SimpleDocker 登录后的 token。CGI 统一输出 `Access-Control-Allow-Origin: *`，所以跨端口可用。

## 3 数据流

```
流量：ctmon.sh 每 3 秒读 /proc/net/nf_conntrack 按连接算增量 → /tmp/ctmon/tot.tsv → acct.sh（每 5 分钟）→ acct/flow-YYYY-MM-DD.tsv
                                              → acct/hist-YYYY-MM-DD.tsv（按域名聚合）
                         前端 flow/clients/apps → CGI 读 tsv 出 JSON

设备：dnsmasq 租约 + devnames.sh → devnames.json（MAC → 设备名）
                                  remarks.tsv（用户备注）

策略：policies.tsv（时间段规则）→ policy.sh（每分钟）→ iptables 规则

自检：selftest.sh（每天 06:10）→ /data/monitor/selftest/{daily.tsv,runs/*.jsonl}
                              → CGI selftest 出趋势与建议

备份：backup.sh run（每天 03:35）→ $USB/backups/set-YYYYMMDD-HHMM/
                                → verify（校验）→ nas_sync.sh → NAS
```

## 4 文件布局（路由器上）

```
/data/monitor/
├─ *.sh                 守护/采集/备份脚本（22 个）
├─ *.js                 注入面板的扩展脚本（10 个）
├─ *.tsv / *.json       数据表（应用目录、镜像源、设备名）
│   └─ app_domains.tsv  域名识别规则单一事实源（suffix/exact/drop/cidr/@bg/@app 服务卡）
├─ libmatch.lua         域名/IP/后台识别匹配器（与前端 apps.js 同规则同源）
├─ visit_collect.lua    「正在访问」三源归因采集（Clash + conntrack + AdGuard DNS 反查）
├─ domain_rules_sync.sh 把 app_domains.tsv 同步进 apps.tsv/custom-apps.tsv 第 5 列（供策略封禁与账本）
├─ nas.conf notify.conf 配置（600）
├─ .selftest_auth       自检用的面板凭据（600）
├─ acct/                流量账本（会自动裁剪，保 14/30 天）
├─ www/
│   ├─ cgi-bin/         28 个 CGI（POSIX sh，无扩展名）
│   ├─ agh.html         AdGuard 内嵌页
│   ├─ apps.json        应用目录（供前端搜索）
│   ├─ icons     -> $USB/panel/icons        图标库
│   ├─ zash      -> $USB/panel/zash         Clash 面板（第三方 zashboard 构建）
│   └─ icons-lib -> $USB/panel/devicons-lib 设备图标库
└─ v2/                  预构建前端（index.html + assets/）
```

**为什么图标和 zash 放 U 盘？** `/data` 只有 21 MB（`ubi1:cfg` 分区），图标库 7.3 MB + zash 5.3 MB 会吃掉一半。迁到 U 盘并用软链指回来，`/data` 从 3.8 MB 用时降到 152 KB。

## 5 cron 表（15 条）

| 频率 | 脚本 | 作用 |
| --- | --- | --- |
| `*/10` | `ensure.sh` | 看门狗总控（见下） |
| `*/5` | `acct.sh` | 流量采集 + 账本裁剪 |
| `*` | `policy.sh` | 策略下发 |
| `*/2` | `ttyd-up.sh` | 保证 9003 在线 |
| `*` | `wanstat.sh` | 外网状态采样 |
| `*` | `visit_auto.sh` | 「正在访问」与 7 天会话自动采集（visit_collect / visit_sessions） |
| `*/10` | `devnames.sh` | 设备名刷新 |
| `*/10` | `icon_auto.sh` | 特征库图标按包名自动补齐（人工选定的不覆盖） |
| `*/5` | `docker-guard.sh` | 容器守护 |
| `*/5` | `ctmon.sh` | 逐设备流量计量（conntrack，含 IPv6；已取代 iptables XQ 链与 acct6.sh） |
| `*` | `termctl.sh guard` | 终端断网 / 限速规则校验重放 |
| `30 5` | `recat.sh all 120` | 特征库分类按包名校准（每日限量 120 项，`lib_overrides.tsv` 人工锁优先） |
| `10 6` | `selftest.sh` | 每日自检（57 项） |
| `*/15` | `miot.sh 4` | 米家设备同步 |
| `35 3` | `backup.sh run` | 每日备份 → U 盘 → NAS |

`ensure.sh` 是这个系统的"心跳"，它做 10 件事：起 uhttpd、起 ttyd、跑 acct/policy、把 10 个 js 注入容器并补 `<script>`、前端 md5 自愈、AdGuard DNS 劫持规则、封禁名单、图标抓取、`/data` 剩余空间守门、备份/NAS 补跑。

## 6 状态与可观测性

| 想知道 | 看哪里 |
| --- | --- |
| 服务是否正常 | 面板「工具 → 系统自检」，或 `sh /data/monitor/selftest.sh` |
| 最近一次备份 | 面板「工具 → 备份与恢复」，或 `cat $USB/backups/index.tsv` |
| NAS 同步 | `cat $USB/backups/nas.state`、`/data/monitor/nas.log` |
| 通知链路 | `/data/monitor/notify.log`、`sh /data/monitor/notify.sh --test` |
| 备份/恢复过程 | `/tmp/backup-*.log`、`/tmp/restore-live.log` |
| 看门狗抱怨 | `/tmp/backup-retry.log`、`/tmp/nas-retry.log` |

## 7 设计取舍（为什么是这样）

| 决定 | 原因 |
| --- | --- |
| 全部用 POSIX sh + BusyBox | 小米固件没有 Python、没有 jq；Node 也不能常驻 |
| 数据存 tsv/jsonl 而不是数据库 | `/data` 只有 21 MB，SQLite 的写入放大与 WAL 都扛不住 |
| 前端替换容器 static 而不是自己起服务 | 省内存（路由器 ~700 MB 可用），且沿用原厂登录 |
| 图标与 zash 软链到 U 盘 | `/data` 容量硬约束 |
| 备份用 tar.gz + 白名单清单 | BusyBox `tar` 的 `--exclude` 不可靠，用 `find` 生成清单更稳 |
| 恢复器随包分发 | 恢复时机器可能已经"什么都没有"，恢复器必须在包里而不在系统里 |
