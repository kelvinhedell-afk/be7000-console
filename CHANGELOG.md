# 更新日志（CHANGELOG）

本项目的版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)（`主版本.次版本.修订号`）。
每个版本对应 GitHub **Releases** 页面上的一个发行版，正文与本文件一致；最新发行版见
[Releases](https://github.com/kelvinhedell-afk/be7000-console/releases)。

> 维护约定：**每次修复或更新都要写进本文件并同步到 Releases**。
> 下一次改动先写进下面的「未发布」段，发版时把它改成版本号、升 `VERSION`、打 tag 并发布（步骤见 [docs/RELEASE.md](docs/RELEASE.md)）。

## [未发布]

（下一次改动写在这里，发版时移入对应版本段。）

### 文档与工程

- **README 重写为「功能 + 飞牛应用」介绍**：顶部统计与「一句话让 AI 自动部署」更新（15 条定时任务、22 张真机截图、可选的飞牛应用部署）；新增「功能一览（能做什么）」与自研模块详解第 11–16 节（终端管控与行为详情、网站访问与上网记录、特征库与识别引擎、Rust 加速模块、飞牛 NAS 应用、给 AI 的部署说明书）；快速开始新增「方式四：飞牛 NAS（fnOS）应用」；定时任务表补齐 15 条；已知限制补充飞牛应用限制；全部截图在 v1.2.0 上线前重拍（新增终端 / 流量统计 / 上网记录 / 网站访问 / 特征库 / 规则添加 / 终端详情 / 飞牛桌面 / 飞牛 App 共 9 张，合计 22 张）。
- **让 AI 自动部署时主动询问飞牛应用**：`AGENTS.md` 新增「阶段 6 · 【可选】飞牛 NAS（fnOS）应用」——阶段 5 交付后主动问人类是否连同飞牛应用一起部署，明确同意才构建/安装 fpk，不确认则跳过；`llms.txt` 同步 57 项自检、22 张截图、16 个自研模块与阶段 6。
- **fnOS 应用包本地留存 + 随 Release 自动发布**：新增 `tools/build-fnos.ps1`——校验 `fnos/manifest` 版本与 `VERSION` 一致，可选重建前端并同步 `device/v2` 与 `fnos/app/docker/html`，把 `fnos/` 传到 NAS 跑 `fnpack build --nosign`，取回 `release/fnos/be7000console-<版本>-nosign.fpk`（打印大小 / MD5 / SHA256，远端临时目录自动清理）。`tools/release.ps1` 新增 `-SkipFnos` / `-FnosFpk` / `-NasHost` / `-NasUser` / `-Key`：发版默认先出包，删同名旧资产后上传到 `uploads.github.com`，并按 `fnos/RELEASE_SECTION.md` 模板在 Release 正文末尾追加 fnOS 下载段；所有 GitHub API 调用加重试（直连/路由器代理交替）。`.gitignore` 新增 `release/`、`*.fpk`；已给 v1.2.0 Release 补挂 `be7000console-1.2.0-nosign.fpk` 并更新正文。`docs/FNOS.md`（§3.1、§3.5）、`docs/RELEASE.md`、`AGENTS.md` 同步。

## [1.2.0] - 2027-01-03

### 新增

- **飞牛 NAS（fnOS）应用**：新增 `fnos/` 标准 fnOS 应用包（Docker 应用 + 统一网关，appname `be7000console`）。装好后飞牛桌面出现「BE7000 控制台」入口（仅管理员可见），点击在桌面窗口中打开整套控制台；飞牛 App（≥1.36.0）里也作为 WebUI 容器入口出现。容器用 `nginx:1.27-alpine`，在 `app.sock`（`$TRIM_APPDEST/app.sock`）上按 `/app/be7000console` 前缀转发到路由器 `:9001`（API / legacy）与 `:9002`（CGI、图标、zash、静态），保留 query（`?k=&t=&tk=`）、Authorization、请求体和 900 s 长超时；安装向导可配 `router_ip` / `router_http_port` / `router_cgi_port`，应用设置里改完自动重写 `config.js`/`nginx.conf` 并重启容器。递增 900 s 大超时适配备份上传/下载。
- **前端运行时地址配置**：新增 `webui/src/runtime.js`；nginx 生成的 `config.js` 设置 `window.__BE_CONFIG__ = { base: '/app/be7000console', routerHost }`。`api.js`、`cgi.js`、`apps.js`、`links.js`、`runtime.js` 与概览/行为管理/Clash/Compose/容器/自检/备份页改为运行时拼地址：网关模式全部同源前缀（再无跨源 CORS），没有 `config.js` 的路由器直连保持原行为。
- **工具**：`tools/make-fnos-icon.py`（生成 64/256 图标到 `fnos/`）；`tools/build.sh` 构建后同时同步 `fnos/app/docker/html`。

### 文档

- 新增 [`docs/FNOS.md`](docs/FNOS.md)：原理与数据流、前置条件、构建/安装（CLI 与命令行）、配置、真机验证记录、故障排查、官方上架说明与风险；README、AGENTS.md、llms.txt 增加 fnOS 入口。

### 验证

- fnOS 1.2.1202（x86_64）真机：`fnpack build --nosign` → `appcenter-cli install-fpk` 安装并运行（容器 `be7000console-web`）；经统一网关 + headless Chrome 实测 10 个模块全部有数据、网站访问 136 张图标 0 破图、Zashboard 经网关加载成功、390×844 移动视口无横向溢出、未登录飞牛会话被网关 `invalid token` 拦截。

### 限制

- 手机飞牛 App 需 ≥1.36.0（WebUI 容器）；应用只做转发，状态仍在路由器上；ShellClash 的 Zashboard 面板取数走路由器 `9999`，外网访问时不可用（其余模块可用）；官方应用中心上架未进行（需开发者账号、平台签名证书与平台审核，纯入口类应用有被拒风险）。

## [1.1.8] - 2026-12-31

### 修复

- **概览「活跃域名」长时间不刷新**：`visit_collect.lua` 单实例锁 `/tmp/visits/.lua.lock` 只建不删，正常结束后要等 60 s TTL 才自动回收，前端 10 秒轮询与每分钟 cron 全被拒，`out.json` 实际每分钟才更新一次（实测 ts 卡 40 s+，手动跑 1 秒完成）。现在 `writeAtomic(out.json)` 后显式删除锁目录；实测 `visits` 的 `ts` 6–7 秒一跳、概览活跃域名 12 秒内数值更新。
- **网站图标抓取走代理必失败（`cgi-bin/fav`、`cgi-bin/sitename`）**：`PX="http://127.0.0.1:7890"` 被 `curl $px ...` 直接当成额外 URL，没有 `-x`，真正的目标页输出到 stdout、`-o` 文件为空，Google s2 兜底和代理首页全部失效。改为 `PX="-x http://127.0.0.1:$MPORT"`；修后 `douyin.com` / `bilibili.com` favicon、`sitename d=github.com` 均成功。

### 新增

- **网站访问：一键补缺缺失图标**。新接口 `GET /cgi-bin/favfill?action=status|start`（返回 `{running,total,done,ok,fail,missing}`）；`favdomains.lua` 把最近 7 天 sessions 的 host 归一为主域；`favfill.sh` 用 3 个 worker 后台调用 `FAV_BG=1 D=<域> cgi-bin/fav`（结果记 `/tmp/favfill/done.tsv`，重复启动自动退出）；页面工具条新增「一键补缺缺失图标（N）」按钮，运行中显示 `补缺中 done/total`、3 秒轮询、完成后刷新列表。实测 224 个缺失主域约 4 分钟跑完（广告/遥测小域本无 favicon，失败属正常）。
- **上网记录域名加图标**：域名列改为「首字圆标 + 图标」，复用网站访问的 `siteLogo`（应用图标 / 官网 favicon）；加载失败回退首字圆标。
- **终端表列筛选 + 升降序**：筛选条支持 IP 包含、常用 APP 名称、上行≥/下行≥（KB/s）、会话≥、正在访问（有/无）、联网（正常/限速中/已断网）、状态（在线/离线）；排序支持默认/终端信息/IP/上行/下行/会话数/常用 APP/正在访问/限速联网状态/状态 + 升/降切换 + 清除；桌面 9 个表头可点击并显示 ▲/▼，手机卡片共用同一结果。

### 文档

- `docs/VISITS.md` 新增 §17（锁不释放 / fav 代理 bug / favfill 组成与用法 / 上网记录图标 / 终端筛选排序 / 验证记录）；更正 §16 中「out.json 仍受 60 s 节流」的旧描述。
- `AGENTS.md` 已知坑表补「活跃域名不刷新（锁不释放）」「网站图标抓取走代理失败（PX 缺 -x）」两行。

## [1.1.7] - 2026-12-31

### 修复

- **概览「正在访问」脚注的措辞不准确**：旧文案写「后台流量 X（心跳 / 联网探测 / 遥测，已单独统计）」——「心跳 / 遥测」是拟人化说法，也没说清这些流量是谁发出的。按实测（12-31 02:14 的 `@bg` 查询构成：`mirrors.cloud.tencent.com` 662 次、`6.ipw.cn` 228、`hb.zhenyunpan.com` 211、`api.miwifi.com` 150、`galileotelemetry.tencent.com` 120、`client.wns.windows.com` 82、`mtalk.google.com` 26、`pool.ntp.org` 约 100、`bag.itunes.apple.com` 18、`ocsp2.apple.com` 15、`time.apple.com` 8、`clients2.google.com` 13、`account.fnnas.com`/`aps.fnnas.com` 20、`apd-pcdnwx*.teg.tencent-cloud.net` 32）改写为「推送保活 / 自动更新 / 时间同步 / 联网检测 / 证书校验 / 统计上报等**系统自动流量**」，并加 `title` 提示说明这是终端和路由自身在无人操作时自动发出的系统流量、不归入应用访问排行。判定规则（`@bg` + `DEFAULT_BG` + `BG_RE`）不变，只改显示文案。
- 行为管理 → 上网记录里的同类文案同步改：开关「已隐藏系统自动流量 / 显示系统自动流量」、计数「另有 N 条系统自动流量已隐藏」、应用列标记「系统自动流量」。
- `README.md`、`docs/VISITS.md` §16、`docs/TROUBLESHOOTING.md` 的相关描述同步更正；`docs/VISITS.md` §16 补记实测构成。

## [1.1.6] - 2026-12-31

### 修复

- **概览「正在访问」脚注里的「纯 IP 未识别流量」越滚越大（4.00 GB），甚至大于当天 WAN 总量**：`visit_collect.lua` 的窗口累加器（`agg_ct.tsv` / `bg_ct.tsv`）只按「最后活跃时间」过期——只要某个（终端, 域名/未识别）一直有流量，字节就永远往上涨，「近 10 分钟」实际是「自该桶第一次出现以来的累计」。持续活跃的 .194 / .238 / .94 三个 `-unknown-` 桶从开机起攒到了 4.35 GB（已知域名行同样被放大）。现在改为按分钟分桶的滑动窗口：每轮把新增字节记入当前分钟的桶，超过 `WIN` 秒的桶直接丢弃后再求和；`agg_ct.tsv` 第 6 列、`bg_ct.tsv` 第 4 列保存桶串，旧格式读入时整笔归到最后活跃分钟自然老化。已清掉设备上被放大的旧状态，实测 unknown 从 4.35 GB 回落到 22 MB 量级，之后只随真实流量增长。后台流量、正在访问标题的 `近 10 分钟 · X` 与已知域名行同口径修正。
- 这两条脚注与 Top8 的「未归属（路由器/其他）」不是一回事：前者是「已归属到终端、但没有域名/应用归属的字节」，后者是「WAN 今日总量 − 终端今日合计」。

### 文档

- `docs/VISITS.md` 新增第 16 节：正在访问滑动窗口（分桶）口径、与「未归属」的区别。
- `AGENTS.md` 已知坑加一行「正在访问窗口累加器不滑动」。

## [1.1.5] - 2026-12-31

### 修复

- **今日流量普遍偏小、终端实时里上行/下行经常是 0、Top8「未归属」偏大**：根因是 BusyBox awk 的 `%d` 只有 32 位，累计字节超过 2 GB 后被夹到 `2147483647`——`rate.sh` 用被夹断的 `base` 算今日流量、`sample.tsv` 存了夹断值导致速率恒 0，`ctmon.sh`（shell 回退）、`acct.sh`、`clients`、`flow`、`live` 的 `%d` 也都在夹断。现在累加/字节输出一律 `%.0f`；今日流量 = 当天 `flow-*.tsv` 明细 + 实时尾量（`tot − last`），速率由 `last`/`base` 差值算。12-31 被夹断的 `base-2026-12-31.tsv` 已按 `last − flow` 重建。实测 .94/.238 今日流量恢复为几十 MB 到 1 GB 级，速率每秒都有值。
- **今日流量比 WAN 少一截（约 1.1 GB）**：12-31 00:00 跨天时 `last.tsv` 还停在 12-30 07:05（acct.sh 卡死），补账把 12-30 的差额记进了 12-31 00 时，随后已清掉 `flow-2026-12-31.tsv` 的污染行重跑；但 12-31 00:00–00:49 重置期间的流量无法补回，表现为当天「未归属（路由器/其他）」约 1.2 GB。02:00 之后新流量的归属误差实测只有几十 MB 级。
- **两个 ctmon 同时跑导致账目重复/丢失**：`ctmon.sh` 的 pid 文件检查非原子（cron 与 `acct.sh` 各起一个），且 Rust 进程退出时无条件删 pid 文件。`rust/ctmon/src/main.rs` 改为 `OpenOptions::create_new(true)` 原子锁：遇已存在就查 `/proc/<pid>`，活着直接退出、已死清掉重试；只在 pid 文件内容等于自身 pid 时才删；采样 3s→2s。`acct.sh` 改后台 `( ctmon.sh & )` 不再被常驻进程卡住；`rate.sh` 窗口放宽到 1–60s。设备上已杀掉重复进程，只保留一个 ctmon。
- **看板「终端实时」不是实时**：原来只在 5/10 秒轮询 `clients` 时更新，`rate.sh` 只在页面请求时才被调用且 `dt<3s` 记 0。现在看板打开时每 2 秒拉一次 `clients`（后台标签页不拉），`rate.sh` 允许 1 秒窗口，实测每 2 秒上行/下行/今日流量都有变化。
- **终端实时表不能筛选/排序**：6 列（终端 / IP / 上行 / 下行 / 今日流量 / 状态）都支持点表头切换升/降序；新增按终端名/IP/MAC 搜索、按状态（全部/在线/离线/已拉黑）筛选；去掉只显示 12 台的限制。

### 文档

- `docs/VISITS.md` 新增第 15 节：`%d` 夹断、双 ctmon 竞态、未归属构成、终端实时 2 秒刷新。
- `AGENTS.md` 已知坑新增一行 `%d` / 双 ctmon。

## [1.1.4] - 2026-12-31

### 新增

- **行为管理 → 流量统计**（新页签 + `device/www/cgi-bin/flowdetail` + `device/root/flowdetail.lua`）：24 小时 WAN 上下行柱状图与近 7 天用量柱状图（柱顶显示当天 WAN 总流量）都可点击下钻——点小时柱后终端明细表多出「HH:00 流量」列，摘要卡显示该时段 WAN 合计 / 上行 / 下行 / 终端合计 / 未归属 / 有流量终端数；点某天柱查看该天各终端流量，再点一次或「回到今日全天」取消。终端表可按所选时段、当天、最近 7 天、日均、高峰时段排序（点柱后自动切到「所选时段 高→低」），支持终端名/IP/MAC 搜索与当天/7天/日均/高峰四类条件筛选；移动端卡片同步。数据来自 `acct/flow-*.tsv`、`hist-*.tsv`、`wan_state`/`wan_hours`/`wan_daily` 与实时尾量。`wanstat.sh` 跨天时追加 `wan_hourly.tsv`（每天一行 24 小时上/下行），供历史日按小时查看。
- `docs/VISITS.md` 新增第 14 节「流量统计下钻」，记录接口、口径与踩坑。

### 修复

- **今日 WAN 流量显示为 0 / 错值**：设备 Lua 5.1.5（`double int32`）的 `tonumber()` 对大于 2^32 的字符串会回绕（实测 `tonumber("9609995523")=1020060931`、`"4294967296"→0`，但 `"8000000000"` 正常；源码里的大数字字面量也可能回绕）。`flowdetail.lua` 改用逐位解析的 `num()`（`n = n*10 + digit`），所有流量字节数都经它转换；WAN 当天值也改为读 `wan_state` 的 `arx + lrx - brx`（pppoe-wan 重拨后实时 `/proc/net/dev` 计数器会归零，不能直接用）。
- **`acct.sh` 从 12-30 07:05 卡死约 17.7 小时**：`/tmp/acct.lock` 残留导致后续每次 `mkdir` 失败退出；12-31 跨天恢复后，旧的 `last.tsv` 让补账把半天流量计入 12-31 00 时。现锁超过 120 秒视为过期（`date -r`），去掉 `trap`，结尾显式 `rmdir`；`flow-2026-12-31.tsv` 已清除污染行重跑。另：BusyBox awk 的 `%d` 是 32 位，增量超过 2GB 会被夹到 2147483647，改 `%.0f`。
- 12-30 06:55→24:00 的终端流量明细缺失（acct 卡死期间），12-30 的 WAN 日总量与 12-31 起的新数据不受影响；`wan_hourly.tsv` 从 12-31 起才有（此前 wanstat.sh 未落盘小时分布）。
- **自检「行为 / iconfetch」项 15 秒超时失败**：`iconfetch?action=status` 的 `count_stats` 对 3945 个图标逐个 `wc -c`（3900+ 次 fork），实测耗时 14 秒，正好吃满自检的 15 秒 curl 超时；改为 `icon_ids.sh | wc -l` + `ls -l icons/*.png | awk '$5 > 40'` 统计，响应 0.32 秒。

## [1.1.3] - 2026-12-30

### 修复

- **行为管理 → 上网记录整台设备缺失（如 iPhone「谢意」）**：设备优先用 IPv6 DNS 时，查询在 `ip6tables nat PREROUTING` 就被 ShellCrash 的 `shellcrashv6_dns` 链（`fe80::/10`、`fd00::/8`、`2408:...::/64` 的 53 端口）劫持到 Clash `1053`，绕过 AdGuard；AdGuard 的 `LAN:53 → 5353` 重定向此前只匹配 IPv4（`-s 192.168.31.0/24`），所以这类设备的查询完全不会进 querylog。现在 `ensure.sh` 在 AdGuard 运行时额外把 `br-lan` / `br-miot` 的 IPv6 `tcp/udp :53` 用 `ip6tables -t nat -I PREROUTING 1` 重定向到 AdGuard `5353`（每次先逐条 `-D` 再 `-I` 到最前，排在 `shellcrashv6_dns` 之前；AdGuard 未运行时清理这些规则）。
- **IPv6 客户端在上网记录里显示成裸地址、按终端筛选漏记录**：新增 `device/root/activity.lua`，`/cgi-bin/activity` 改由它取 AdGuard querylog——用 `/proc/net/arp` + `ip -6 neigh` + `visits/ip6map.tsv` 把 IPv6 客户端（`fe80::` 链路本地 / `2408:...` 隐私地址）归一成 IPv4 设备；按终端过滤时合并该 IPv4 与该终端学到的全部 IPv6 别名分别查询、合并去重后再过滤。`visit_collect.lua` 的 `ip6map.tsv` 同时持久化 `fe80` 映射（此前排除 fe80），邻居项过期也能认回设备。
- 实测（2026-12-30）：`ensure.sh` 后 `ip6tables -t nat -S PREROUTING` 前 4 条为 `br-miot`/`br-lan` 的 `tcp/udp :53 → 5353`；从 PC 走 IPv6 解析随机域名后 `/cgi-bin/activity?ip=192.168.31.238` 能查到该记录且 client 已归一为 `192.168.31.238`；iPhone 的 `fe80::183e:...` 查询归一为 `192.168.31.86`；`selftest.sh` 57/57（100%）。

## [1.1.2] - 2026-12-30

### 修复

- **行为管理 → 上网记录停止更新（长期停在同一时刻）**：`ensure.sh` 原先只用 `iptables -t nat -C` 判断 AdGuard 的 `LAN:53 → 5353` 重定向规则**是否存在**，不检查它在 `PREROUTING` 中的位置。ShellCrash 启动/重排时会把自己的 `shellcrash_dns`（`udp/tcp 53`）插到前面，把局域网 DNS 查询截走，AdGuard 收不到查询，记录随即冻结。现在 `ensure.sh` 在 AdGuard 运行时先逐条 `-D` 删掉旧规则，再 `-I PREROUTING 1` 插到最前；`ensure.sh` 由 cron 每 10 分钟守护，ShellCrash 重排后最多 10 分钟自动恢复。
- **上网记录时间显示比本地慢 8 小时**：AdGuard querylog 返回 UTC 时间（`2026-12-29T21:54:00Z`），前端 `clock()` 直接截字符串显示成 21:54；现用浏览器时区转本地时间显示，表头标明「时间（本地）」。

### 新增

- **上网记录实时刷新**：上网记录页新增「实时刷新：开/关」按钮（默认开，状态持久化在 `localStorage` `beh_audit_auto`）与「更新于 HH:MM:SS」。只在页面可见且停留在上网记录页签时每 5 秒增量拉取 `/cgi-bin/activity?limit=100`，按 key 去重插到最前（命中 100 条则改拉 `limit=400` 全量）；关闭开关、离开页签或隐藏窗口即停。实测开销：`/activity?limit=80` 约 40 KB / 0.35 s，AdGuard 每次 querylog 请求约 15 jiffies（0.15 s 单核，limit=1 也是这个数）+ 鉴权 2.8 ms，空闲为 0；5 秒轮询约合 3% 单核（4 核约 0.75%）。

## [1.1.1] - 2026-12-30

### 修复

- **概览页内存占用与小米路由器系统页对不上**：原实现用 Linux `MemAvailable` 口径（已用 = 总内存 − 可用），显示约 80%；小米系统页用 `总内存 − MemFree − Buffers − Cached`（实测同一时刻小米接口 `mem.usage=0.72`，该公式算出 71.7%），两者相差 8 个百分点左右。现 `metrics`（shell 与 Rust 两套实现）在 `mem` 中补充 `free` / `buffers` / `cached` 字段，页面前端改为与小米系统页同口径计算已用内存与百分比（缺字段的旧数据回退 `available`）；`available` 字段保持不变。

## [1.1.0] - 2026-12-30

自 v1.0.0（2026-12-03 首发）以来的全部更新。**新增**：网站访问子模块、终端 7 天访问记录、APP 适配进度、终端搜索/管控、IPv6 归一、Rust 加速模块；**修复**：应用误识别、备份重复打包、流量账本与网关不一致、一批脚本缺陷；**优化**：首屏和切页卡顿、采集器 CPU 占用。

### 新增

- **行为管理 →「网站访问」子模块**：最近 7 天各终端访问的网站与域名，按域名聚合（次数、首次/最近访问时间、正在访问状态、今日流量、访问过的终端），支持按终端筛选、搜索、每 30 秒自动刷新；与终端模块联动（终端列表「正在访问」、终端详情「查看该终端的网站访问 →」）。
- **「网站访问」双视图**：按终端（每台终端一张卡，列出其访问的网站）与按网站（每个网站列出访问过它的终端）两种视图切换；内置标题页缓存与 favicon 缓存（后台异步抓取、7 天过期，支持手动刷新），修复网站名缺失与图标旧缓存。
- **终端详情 →「最近 7 天访问记录」**：按日期（最近 7 天，默认当天）查看该终端的应用/域名会话（开始/结束时间、状态、应用归属、流量），10 秒自动刷新；详情内新增「终端管理」（断网 / 一键限速 / 自定义限速）。
- **终端页搜索**：按名称 / IP / MAC 过滤终端；终端页加「网站访问（近 7 天）→」入口按钮；窄屏下行为管理页签自动换行。
- **特征库 →「APP 适配进度」框**：显示定时自动补缺是否在跑、上次运行时间、成功/失败数，正在适配的 APP（应用、分类、匹配商店、适配键、已耗时）与最近适配记录，每 6 秒自动刷新。
- **规则添加的应用列表**：改为全量特征库（可搜索、默认前 300 个 + 显示全部，`user_` 新增/导入排最前），与特征库同源；进入页面时强制刷新。
- **IPv6 隐私地址归并**：`visit_collect.lua` 学习并持久化 `/data/monitor/visits/ip6map.tsv`（`ipv6 → IPv4`，30 天），`visit_sites.lua` / `visit_sessions.lua` 输出前统一映射（含历史行），同一台手机不再被拆成 IPv4 + IPv6 两台终端（网站访问终端下拉不再出现 `2408:` 幽灵终端）。
- **Rust 加速模块**（`rust/`，零第三方 crate，静态 `aarch64-unknown-linux-musl`，随 `device/root/bin/` 入库）：
  - `be7000-metrics`：`/cgi-bin/metrics`（2 秒轮询 / 系统监控）的高频采集后端，CGI 优先 exec 二进制、失败回退 Lua；实测冷/热延迟 30ms 级、无 CPU 峰值。
  - `be7000-ctmon`：`ctmon.sh` 常驻采集器迁到 Rust（去掉每 3 秒 fork awk）；`ctmon.sh` 有二进制则 exec，否则走原 shell 实现。实测 RSS 444 kB（旧 1008 kB）、CPU ≈0.6% 单核（旧 ≈4.6%）。
  - 统一构建：`scripts/build-rust.sh` / `build-rust.ps1`（默认 `metrics ctmon`）；说明见 [docs/RUST_MIGRATION.md](docs/RUST_MIGRATION.md)。

### 修复

- **「常用 APP（TOP5）」误显示王者荣耀**：移除三个游戏条目里的公司级裸域 `tencent.com`；`pvp.qq.com`（prio 100）归 `honor_of_kings`、`gp.qq.com` 归和平精英、`cloud.tencent.com` 归 `svc_tencentcloud`；`ntp/tpns/mirrors.cloud.tencent.com` 列入后台域名；自检增加「TSV 不得出现裸 `tencent.com`」检查；`apps.js` 后台域名同步。
- **ctmon 流量累计饱和**：BusyBox awk 的 `printf %d` 为 int32，单设备累计到 2,147,483,647 后增量恒为 0；Rust 版用 u64，切换后数值继续增长（修复前 `.194/.238/.94` 已饱和漏算）。
- **备份重复打包**：`tar -T` 清单不再包含目录（`find -o ! -type d -print`），修复文件被重复打包 2~4 份、`p-monitor 374 项` 虚高；校验改为 `tar -tzf | wc -l` 与 `sort -u | wc -l` 对比。
- **面板「校验时间」被刷新**：备份页默认只读 `verify.json`，点「重新核对」才重跑 12 项校验；修复页面挂载即 POST 全量校验导致时间跳到打开页面的时刻。
- **QUIC 视频流量漏统计**：`visits` 兜底读 `/proc/net/nf_conntrack` 统计 UDP/443，并跳过 Clash 已统计的 UDP 会话避免重复；QUIC 以 `ip|sport|dst` 为键避免端口复用产生假峰值。
- **「用户流量 Top8」只有 MB 级、网关却几 GB**：小米原厂硬件转发（`qca_nss_sfe/ppe/ecm`）绕过 netfilter；`acct.sh`/`rate.sh`/`clients`/`flow`/`live` 改读 `ctmon.sh` 的 conntrack 字节增量，`acct6.sh` 并入 `acct.sh` 后移除；Top8 与网关计数一致。
- **「正在访问」只有 GitHub/Telegram / 全是 `ipw.cn`**：改用真实连接流量作访问记录（非 AdGuard DNS 日志），应用到域名的归属改为最长后缀（`apps.js` 与 `libmatch.lua` 同算法对拍 0 差异）；修复 CORS 预检毒化 uhttpd keep-alive 连接池导致的首屏 6–12 秒卡死（令牌走 `?k=`、不带头部、uhttpd `-k 1`）。
- **crond 解析 `user root: parse error at 7` 后退出**：第 5 列星期 `7` 折为 `0`（`crond_guard.sh`），ensure.sh 与 cgi-auth.sh 双通道调用；为 `/etc/init.d/cron` 补 procd respawn；禁止 `killall -HUP crond`。
- **策略规则改完不生效**：`policy.sh` 的 `iptables-restore` 文件不再用 `-N XQPOL`（已存在即整批回滚），改用 `:XQPOL -` 声明 + `-F` 清空。
- **「设置备注」报 `invalid mac`**：`remark` CGI 同时合并 POST body 与 query 参数（body 优先）。
- **删除自定义应用变成全删**：`user_*` 的 id 先过白名单再 `grep -v`，不再当正则执行。
- **应用库分类/图标错乱根因**：移除 `yyb_crawl`/`icon_audit`/`audit_cats` 定时任务（抄相似推荐 / 推广位覆盖图标）；`apps` CGI 按包名合并去重并并集域名；`ifetch.sh` 只认精确包名；`libmeta.lua` 修复 `for key in next` 导致 iTunes 匹配全部静默失败、应用宝分类名映射错、搜索 JSON 里 `report_info` 超长 base64 撑爆截段、`/app/xxx` 脏行等问题；占位图 MD5 拉黑、`apps_list.lua` 检查 PNG 存在与 `iv` 版本号防旧图缓存。
- **特征库搜索/导入**：Play 搜刮改为后台 sweep + 前端 `pending` 轮询（避免超时被杀）；支持 `list=hot/top/new/kw`；导入幂等、立即返回，图标走后台单工人队列；自检探针改用 `yyb top`（15 秒超时）。
- **网站访问模块系列修复**（2026-12-29/30）：IPv6 终端合并、网站名与 favicon（fav CGI 后台抓取 + 域名级缓存 + 负缓存）、`sitename` 批量只读、站点 favicon 版本 `v=` 防旧图、规则添加特征同步。
- **备份/恢复加固**：面板立即完整备份改为「先做周备再推 NAS」；修正 NAS 清理路径 `packs/packs` 404；恢复脚本端口模板、`docker run` 变量绑定、按 U 盘逐镜像展开防 OOM；备份/恢复审计修复 20+ 项；`@@USB@@` 标记保护。
- **CGI 鉴权统一**：新增 `cgi-auth.sh`，25 个 CGI 未授权返回 401；修复 401 状态码与移动端脚本。
- **一批架构审计修复**（2026-12-28）：备份/恢复加固、备份页同步状态、Crond 守卫、BusyBox awk/iptables-restore 兼容、policy/remark/apps/compose CGI、图标库清洗与分类修复。

### 性能

- **首屏 5~8 秒卡顿 / 切换左侧模块卡顿**：前端 `queue.js` 全局串行改为并发 4；`App.vue` 页面定义改为 `defineAsyncComponent`（按路由分包加载）；页面隐藏/切走时停止轮询（`onDeactivated` 清理定时器、`visibilitychange` 停 5 秒心跳并降频）；活动记录不再在概览常驻拉取；`fav` 改为后台抓取立即返回 404（`FAV_BG=1`），`sitename?list=a,b` 批量只读，避免慢 CGI 占满 uhttpd `-n 16` 槽位。
- **Rust 化高频采集**：`metrics` 与 `ctmon` 迁 Rust（见上「Rust 加速模块」），常驻内存与 CPU 显著下降。

### 文档与工程

- 新增 `docs/RUST_MIGRATION.md`（迁移可行性、阶段记录、对拍与实测数据）、`docs/VISITS.md` §10/§11（网站访问、适配进度、首屏卡顿复盘）、`AGENTS.md` 已知坑表新增 8 条（应用误识别、IPv6 幽灵终端、规则添加、首屏卡顿等）。
- 新增 `CHANGELOG.md`（本文件）、`docs/RELEASE.md`（发版流程）、`tools/release.ps1`（一键从 CHANGELOG 创建 GitHub Release）；`VERSION` / `install.sh` / `webui/package.json` 版本号统一为 `1.1.0`。

## [1.0.0] - 2026-12-03

首次发布。

- 小米路由器（BE7000 等，aarch64，原厂 Docker）运维面板：容器/镜像/卷/网络/Compose、行为管理（终端、流量、上网记录、规则、特征库）、Clash 内嵌、工具（系统自检 57 项、备份与恢复）、设置。
- 设备侧：POSIX sh + BusyBox + Lua + curl 单文件 CGI 与脚本；10 个功能模块、57 项每日自检、12 条定时任务；全模块分片备份 + 校验 + NAS/微信同步 + 三种恢复路径。
- 文档：`AGENTS.md`（AI 入口、五阶段执行）、`docs/SSH.md`（开 SSH 两条路径）、`DEPLOY.md`、`ARCHITECTURE.md`、`BACKUP_RESTORE.md`、`SELFTEST.md`、`TROUBLESHOOTING.md`、`REFERENCES.md`。
- 仓库说明：由 DSH（DeepSeek Harness）AI 编写，人只提供需求与授权。
