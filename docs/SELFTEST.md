# 每日自检系统设计

> 每天 06:10 跑 57 项检查，最终只回答一个问题：**这套系统现在还好吗？**
>
> 结论是一个百分比。人不需要读日志。

## 1 为什么要有它

路由器没有 `systemd`，没有监控，没有日志聚合。出问题时能做的事只有一件：SSH 进去，一条条 `ps` / `netstat` / `curl` / `df` 试。

问题是——**「我知道该怎么查」这件事本身就是经验**，而经验会忘、会漏、会在半夜三点想不起来。

于是把它固化成脚本：54 条检查，每条都对应一个「我知道它会坏」的地方。跑完给出一个数字，人只看数字。

## 2 三层探测

不同层的检查方式不一样，混着写会互相掩盖故障。

| 层 | 探测方式 | 能发现什么 | 不能发现什么 |
| --- | --- | --- | --- |
| **L0 本机** | 读 `/proc`、`df`、`cat 文件` | 磁盘满、文件丢了、进程没了 | 接口返回内容对不对 |
| **L1 直调** | 直接 `sh /cgi-bin/x` 并检查输出 | CGI 逻辑坏、字段改名 | 网络层/鉴权是否通 |
| **L2 链路** | `curl` 到 `127.0.0.1:9002/9001` 带 token | 端口、鉴权、HTTP 状态、JSON 结构 | 内容是「真数据」还是「空数据」 |

所以同一个模块可能同时有 L1 和 L2 两条检查（例如 `行为|apps` 与 `工具|appsearch`）。

判定契约：**不检查「有响应」，而检查「有正确的 key」**。返回 200 但 `{"ok":false}` 算失败；返回 200 但少了约定字段也算失败。

## 3 状态语义

四种结果，不是两种：

| 结果 | 含义 | 计入 |
| --- | --- | --- |
| `ok` | 通过 | 通过率分子 |
| `skip` | 前置条件不满足（如无 token、无 NAS 配置） | **不计入分母** |
| `warn`（P3 失败） | 功能降级但可用 | 通过率分母，算失败但不算故障 |
| `fail`（P0/P1/P2 失败） | 真故障 | 通过率分母，算失败 |

严重度分级：

- **P0**：核心通道断了（Docker API、面板首页、行为看板数据源）。
- **P1**：主功能受损（某个 CGI 契约坏、备份校验失败）。
- **P2**：体验受损（某条 cron 没在跑、某份数据文件缺失）。
- **P3**：可选功能（NAS 同步、微信通知、图标库、备注）——没配就是 `ok`，配了但坏才是失败。

这条设计很重要：**没配置不等于坏**。否则新装用户一上来就看到 70% 通过率，会以为系统是坏的。

## 4 57 项检查

### 4.1 基础设施（5）

| 模块 | 检查 | 严重度 | 说明 |
| --- | --- | --- | --- |
| infra | disk | P1 | `/data` 剩余空间 |
| infra | logdir | P1 | 自检日志目录可写（U 盘掉了会回落到 `/data`） |
| infra | docker | P0 | Docker API 可达 |
| infra | container:adguardhome | P1 | AdGuard 容器存在且运行 |
| infra | container:simple-docker | P1 | 面板容器存在且运行 |

### 4.2 数据文件（14）

| 模块 | 检查 | 严重度 | 说明 |
| --- | --- | --- | --- |
| data | wan_state | P1 | 外网状态采样文件新鲜 |
| data | acct | P1 | 流量账本当天有写入 |
| data | devnames | P2 | 终端名解析产物存在 |
| data | iconlib | P3 | 图标库目录可读 |
| data | remarks-key | P3 | 备注索引 |
| data | mioticons | P3 | 米家图标缓存 |
| data | devmodels | P2 | 型号库 |
| data | miot-matched | P3 | 型号匹配率（低于阈值降级） |
| data | apps | P1 | 特征库有效条目（apps + custom 去重后 ≥ 200） |
| data | icons | P2 | **真实图标覆盖率**（当前特征库 id 中有非空 PNG 的比例 ≥ 90%，不再拿历史孤儿图标总数充数） |
| data | links.tsv | P2 | 快捷链接表 |
| data | policies.conf | P2 | 代理策略文件 |
| data | blocked_clients | P2 | 封禁名单 |
| data | remarks.conf | P2 | 备注配置 |

### 4.3 定时任务（7）

`ensure.sh` / `wanstat.sh` / `devnames.sh` / `acct.sh` / `ctmon.sh` / `docker-guard.sh` / `miot.sh` 全部 P2：**检查它们是否还在 crontab 里**（固件升级后 crontab 会被重置，这是真实发生过的事）。

### 4.4 前端（2）

| 检查 | 严重度 | 说明 |
| --- | --- | --- |
| web | index | P0 | 面板首页 200 |
| web | bundle | P0 | `index.html` 引用的 JS/CSS 真实可访问（**防「引用了已删除的旧 bundle」这种事故**） |

### 4.5 十个功能模块（26）

| 模块 | 检查项 | 严重度 |
| --- | --- | --- |
| 概览 | metrics / sysinfo / wan / conn | P0/P1/P1/P2 |
| 容器 | container | P1 |
| 镜像 | image | P1 |
| 存储卷 | volume | P1 |
| 网络 | network | P1 |
| 行为 | activity / flow / clients / policy / apps / iconfetch / iconsrc / devnames / remark / qos | P1/P2/**P0**/P2/P1/P2/P3/P2/P3/P2 |
| Compose | list | P1 |
| 工具 | links / appsearch / 特征库完整性 | P2/P3/P2（分类合法、无 `vNNN` 脏 id、无残留爬虫 cron） |
| 设置 | systeminfo | P1 |
| 备份 | 新鲜度 / 校验 / 体积 / NAS同步 / 微信通知 | P1/**P0**/P3/P3/P3 |
| 功能脚本 | 完整性（`termctl.sh` / `icon_auto.sh` / `play_sweep.sh` / `cgi-bin/qos` / `cgi-bin/fav` 存在且可执行、`sh -n` 通过，`play_parse.lua` 可加载） | P2 |

## 5 调度

### 5.1 为什么定在 06:10

要同时满足六条：

1. 备份（03:35）已经跑完 → 能检查「今天的备份」；
2. 周日备份会多跑两组（178 MB / 285 秒）→ 06:10 离得够远；
3. 05:30 的特征库分类校准（`recat.sh all 120`）已结束；
4. 不跟 `acct.sh`（每 5 分钟）、`ensure.sh`（每 10 分钟）抢 `/data` IO；
5. 人起床前出结果，一眼能看到；
6. 不与固件自带的凌晨任务（`run-parts -a daily` 01:06）重叠。

### 5.2 预算与超时

单条检查最长 10 秒（`curl -m 10`），全套目标 60 秒内完成，实测 12–20 秒。

`uhttpd` 的 `script_timeout` 默认 60 秒，自检是脚本直跑（cron 里调 `selftest.sh`），不受它限制；从网页点「立即体检」时走 CGI 后台任务 + 轮询，也不占 CGI 时间。

### 5.3 幂等与锁

一天只允许一份 `run-YYYY-MM-DD.jsonl`，重跑会覆盖（`> "$LOG"`）。网页触发时若无 `latest.json` 的今日记录则重跑，否则提示「今天已体检过」。

## 6 存储与容量

```
/mnt/usb-*/selftest/            ← 首选（/data 只有 21 MB）
  run-YYYY-MM-DD.jsonl          明细：每行一个 JSON
  runs.tsv                      汇总：日期 / 时间 / 通过率 / 通过数 / 失败数
  latest.json                   最新一次的结构化结果
```

U 盘不在时自动回落到 `/data/monitor/selftest/`。

保留：明细 30 天（按文件名日期序删），汇总只留最后 90 行。容量：一年约 260 KB。

行格式固定前缀，便于 `grep`：

```
{"t":"2026-12-03 08:20:11","mod":"备份","chk":"校验","sev":"P0","ok":true,"ms":1203,"note":"..."}
```

## 7 连续失败与建议

`?action=suggest` 读最近 N 天，对同一 `(mod,chk)`：

- 连续失败 ≥ 3 天 → 升级为「持续故障」，给出排查方向；
- 断断续续失败 → 标「不稳定」，提示检查网络/负载；
- 从未失败 → 不提。

建议文案是**写死的**，不是模型生成——因为它的读者是在救火，需要的是一条明确的命令，而不是一段话。

## 8 安全

- 自检日志**不含**任何密码、token、MAC 全串（备注与日志字段都过 `esc()` 白名单截断）；
- 文件权限 600；
- 目录**不在 docroot 下**（否则 `/selftest/run-*.jsonl` 可被直接下载）；
- 面板鉴权用容器账号，自检复用 `/tmp/xq_live.auth` 的短期 token（4 分钟有效）。

## 9 这套系统自己被谁验收

`docs/TROUBLESHOOTING.md` 的清单 + 作者手工回归：

- 把 `/data` 写满 → disk 项应报 P1；
- 停掉 AdGuard 容器 → container 项应报 P1；
- 删掉 `index.html` 引用的 JS → bundle 项应报 P0；
- 把 NAS 地址改错 → NAS同步 项应报 P3、微信应收到告警；
- 全部正常时 → 57/57 · 100%。

## 10 一句话总结

> 自检的价值不在「发现问题」，而在「**让人不必每天检查**」。
