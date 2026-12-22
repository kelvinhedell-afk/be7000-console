# 2026-12-18 全项目测试复核

## 范围与结论

初轮检查覆盖 be7000-console 可安装源码和已安装的 BE7000。源码侧检查了前端构建、设备脚本语法、安装器干跑、移动端预检、Rust 构建条件和打包前端；真机侧通过项目本机缓存令牌访问，未显示或记录令牌。SSH 主机公钥指纹与项目记录一致。之后按用户授权先备份、再部署 36 个目标文件并完成设备回归，详见文末部署后复测。

发现并处理了一个会让前端修复无法随安装包发布的问题：`webui/src` 的新代码与 `device/v2` 原有前端 bundle 不一致。本次将已构建的 `webui/dist` 同步到 `device/v2`，旧 bundle 留在被忽略的 `.build/device-v2-before-sync-20261218/`。

## 检查结果

| 检查 | 结果 | 说明 |
| --- | --- | --- |
| Vue 生产构建 | 通过 | 直接调用本地 Vite 5.4.21；27 个模块转换成功。 |
| `pnpm run build` | 环境阻塞 | pnpm 11 发现 `webui/node_modules` 实际指向包目录之外的 `D:\AI\be7000\webui\node_modules`，拒绝自动重装。直接调用 Vite 完成了源码构建。 |
| 设备 shell / CGI 语法 | 通过 | 对 57 个 `.sh` 和 CGI 文件运行 `sh -n`，没有语法错误。当前 `sh.exe` 实际是 GNU Bash，不能代替路由器上的 BusyBox `ash`。 |
| 卸载器干跑 | 通过 | `uninstall.sh --dry-run -y --keep-docker --keep-monitor` 返回成功，没有执行卸载。 |
| 安装器干跑 | 未完成 | 宿主机是 Windows x86_64，缺少路由器 `/data`；安装器在设备类型检查处退出。没有执行安装。 |
| 54 项设备自检 | 通过 | 在路由器上实际触发并完成：54/54 通过，0 失败、0 警告、0 跳过，100%。这是当前已安装版本的结果。 |
| Rust metrics 编译 | 未运行 | 当前环境没有 `rustc`、`cargo` 或 aarch64-musl 交叉链接器。 |
| 浏览器移动端布局审计 | 环境阻塞 | Chrome 157 无头模式的 GPU 子进程崩溃，调试端口无法稳定保持；没有得到各页面的布局审计结果。 |

## 发现的问题与数据差异

1. **README 文件统计过期，已修正。** 实际安装包当前有 23 个 `device/root/*.sh`（2833 行）、28 个 CGI（2942 行）、13 个 Vue 文件（4148 行）。README 原先写 22/2555、27/2444、17/3839；已更新到实际统计。shell 脚本数增加包含本轮新增的共享鉴权 helper。
2. **前端测试脚本没有随安装包源码一起放入。** `webui/package.json` 声明了 `mobile:preflight`、`mobile:audit`、`mobile:verify`，但规范包的 `webui/scripts/` 目录不存在；对应脚本只在工作区外层 `D:\AI\be7000\webui\scripts\` 找到。因此包内这几个命令会因脚本缺失而失败。本次借用外层预检脚本，通过 `--root` 检查了规范包构建产物。
3. **移动端预检的一个阻断项是静态误报。** 它报 `.input` 字体 13px，但源码 [style.css](../webui/src/style.css) 的基础样式确为 13px；窄屏 `@media (max-width: 767px)` 和 `html.phone` 规则随后将输入框字号覆盖为 16px。预检脚本只扫描单条 CSS 规则，未计算媒体查询与覆盖顺序。实际手机布局仍需真机或可用的浏览器审计确认。
4. **移动端预检另外报告三条警告。** 未固定 browserslist 目标；`100vh` 警告来自 `Clash.vue` 的 `md:` 桌面高度规则；未检测到显式 touch/pointer 事件。它们是预检启发式提示，不等同于已复现的功能故障。
5. **本地包已更新，但路由器仍运行旧版前端。** 本地 `device/v2` 已同步到本轮构建产物，引用 `index-2UGnHM5v.js` 和 `index-B3DgKHHv.css`。真机仍引用 `index-C0_7eG0A.js`，其中不含本轮“请求超时”处理。
6. **pnpm 11 忽略当前写在 `package.json` 的 `pnpm.onlyBuiltDependencies` 配置。** 它给出配置迁移警告。此次既有依赖可直接构建；全新安装环境的依赖安装行为尚未验证。

## 真机检查结果（部署前基线）

- `/cgi-bin/metrics` 在没有令牌时返回 HTTP 200 和 JSON；`wan`、`devnames`、`remark`、`clients` 的未认证 HEAD 请求也返回 HTTP 200。设备上没有 `/data/monitor/cgi-auth.sh`，这些脚本也没有 `cgi_auth_valid` 检查。它们仍是旧版部署，和本地修复模板不一致。
- WAN 默认路由当前使用 `pppoe-wan`，设备的 `/data/monitor/wan_state` 只有 7 个字段，接口字段为空。已安装 `wanstat.sh` 能按默认路由选接口，但没有把接口名写入状态，因此接口切换后的累计修复尚未生效。
- 自检当日结果为 54/54，但该自检检查的是当前已安装版本的响应契约和数据新鲜度；它不会检测未认证访问，也不能证明本地新改动已经部署。
- `/cgi-bin/console` 的只读检查已确认上述安装差异。全程没有安装/升级、改写设备文件、修改防火墙或重启路由器。

## 尚未完成的验收项

- 在具备 Rust stable、aarch64-unknown-linux-musl 和交叉链接器的构建机上编译 metrics，再与 shell 输出逐字段比较。
- 将规范包中缺少的 webui/scripts/mobile-*.mjs 补齐，再运行移动端预检和各页面布局审计。
- 完成可用浏览器上的页面视觉回归；当前 Windows Chrome 无头模式 GPU 子进程崩溃，未取得可靠的页面检查结果。

## 鉴权状态码问题：根因与修复

CGI 规范要求在响应头与响应体之间输出空行。20 个 CGI 在令牌检查前已输出这行空行；uhttpd 随即采用默认 HTTP 200。其后的鉴权分支虽输出 unauthorized/code 401 JSON，HTTP 状态已无法修改。另 5 个 CGI 原本把响应头结束符放在鉴权之后，所以能返回 HTTP 401。

本次对 20 个受影响的 CGI 延后结束响应头，并在拒绝分支中先输出 Status: 401 Unauthorized，再输出原有拒绝 JSON。改动只涉及响应头时序和状态码，未改变鉴权判断、业务响应或 OPTIONS 分支。aghs 的缺失/非法路径响应补为 HTTP 400；合法 /control/status 路径仍受令牌保护。

## 部署后回归（2026-12-18）

- 第一轮部署前完整备份：/mnt/usb-179149d7/backups/codex-predeploy-20261218-025803。data-monitor.tar.gz 820.6 KB，MD5 0fced3d12c19477761aad1b9197efa96；container-static.tar.gz 4.9 MB，MD5 bfaef25753be8fec97a05fa0d6662d18。
- 本次状态码修复前再次完整备份：/mnt/usb-179149d7/backups/codex-preauthstatus-20261218-114414。data-monitor.tar.gz 921.4 KB，MD5 fb1dd74cfb838e512f38ad780ac66f8e；container-static.tar.gz 5.1 MB，MD5 77e305dd269412cada6771c5792555b7。两份备份均通过 gzip -t 与 tar -tzf 校验。
- 部署了 20 个修复后的 CGI；BusyBox sh -n 在待部署文件和设备实际安装文件上均通过。
- 未认证 GET 和无效令牌 GET：25 个受保护 CGI 均全部返回 HTTP 401；aghs 使用合法 /control/status 路径验证。此前 20 个返回 HTTP 200 的状态码不一致已消除。
- OPTIONS：同 25 个 CGI 全部返回 HTTP 200，Authorization 与 Content-Type 预检头保持可用。
- 有效令牌：metrics、wan、devnames、remark、clients、apps 共 6 个代表接口均返回 HTTP 200。
- 设备自检仍为 54/54，通过率 100%，失败、警告、跳过均为 0。前轮修复的 WAN 字段和 9001 新前端继续正常。
- 未修改配置、计划任务、防火墙、网络设置；没有重启路由器。清理部署临时文件后 /data 可用空间约 6.7 MB。

## 发布前补丁（2026-12-23）

- **补齐 `webui/scripts/`**：把工作区外层的 `mobile-audit.mjs`、`mobile-preflight.mjs`、`README.md` 收入包内，`package.json` 里的 `mobile:*` 命令不再因脚本缺失失败。预检仍报 `.input` 13px 阻断，经核对 `style.css` 的 `@media (max-width:767px)` 与 `html.phone` 已覆写为 16px，属静态扫描误报，未改样式。
- **`install.sh` 保护 `@@USB@@` 标记**：`subst()` 的 `@USB@` 替换会把 `backup.sh`、`backup_restore.sh` 里的 `@@USB@@` 改成 `@<usb>@`，导致新装机的恢复标记与老备份不一致。现在替换前先换成哨兵、替换后还原。已在路由器 BusyBox sh 下验证：新逻辑保留 `@@USB@@`，`sh -n` 通过。

## 概览 Top8 与「正在访问」修复（2026-12-23）

**根因与改动**

| 问题 | 根因 | 改动 |
| --- | --- | --- |
| 用户流量 Top8 偏小（当日设备合计 48.9 MB vs 网关 4.46 GiB） | Clash/ShellCrash 的 `-o utun -j ACCEPT` 插在 `FORWARD` 最前，`XQ_UP/XQ_DOWN` 只统计直连流量 | `acct.sh`/`acct6.sh` 每轮把 XQ 计数链顶到 `FORWARD` 1/2，**检查前两条已是 XQ 就不重排**（避免计数器被清零）；计数器真的重置时按「当前值即增量」处理（acct/rate/clients 三处） |
| 活跃终端 Top8 被 0 B/s 设备占满、重复设备、172.17.x/192.0.0.x 混入 | `clients` 的 ARP 不筛 Flags 与网段、按 IP 不按 MAC 去重；前端按瞬时速率排、不过滤 0 | `clients` 只收 `192.168.x` + `0x2` 的 ARP，按 MAC 合并（展示 IP 在线优先/流量大者，流量与速率求和）；`Overview.vue` 过滤 0 流量设备，活跃榜速率优先/今日兜底 |
| 正在访问标题 57.9 MB 与 chip 之和 18.3 MB 对不上 | 标题用了含后台流量的 total | 标题改为 `total - bgBytes`；脚注只留后台流量，不再重复 QUIC |
| QUIC 假峰值 410 MB | 会话键只用 `IP|源端口`，本地端口复用到别的服务器后新计数减旧计数 | 键加目的地址：`IP|源端口|目的地址` |
| 「正在访问」应用图标全不加载 | chip 用 `a.id` 拼图标 URL，但条目里只有 `a.app.id` | 图标取 `(a.app && a.app.id) || a.id` |

**验证（2026-12-23 03:26–03:31，路由器实测）**
- `sh -n`：acct.sh、acct6.sh、rate.sh、clients、visits 全部通过。
- `iptables -L FORWARD -n --line-numbers`：第 1、2 条为 `XQ_UP`/`XQ_DOWN`；`ip6tables` 同（`XQ6_UP`/`XQ6_DOWN`）。
- 连续跑两次 `acct.sh`，XQ 计数器值完全不变（未再清零）；插入一条临时规则制造「不在最前」后跑 `acct.sh`，XQ 被顶回 1/2，且该轮 flow 仍记录了增量。
- `/cgi-bin/clients`：28 条，无重复 MAC、无 `192.168.32.x`/`172.17.x`/`192.0.0.x`；间隔 9 秒请求两次，速率非零（如 MiWiFi-RD18 116/50 B/s、OnePlus-Ace 11/6 B/s），今日流量持续累加（OnePlus-Ace 7.85/37.12 MB）。
- `/cgi-bin/visits`：`ok=true`，quic 无 410 MB 峰值（19.3 MB 属手机真实 QUIC 流量）。
- 无头 Chrome 渲染概览：正在访问 23.0 MB（QUIC 19.3 + GitHub 2.4 + …，与 chip 之和一致），脚注「另有后台流量 64.3 MB」；用户流量 Top8 全部为真实设备、无 0 流量项；活跃终端 Top8 无幽灵设备。
- 设备自检 54/54（100%）。
- 新前端 `index-Hvedz7SQ.js`（240113 B）+ `index-B3DgKHHv.css` 已同步到 `/data/monitor/v2` 并 `docker cp` 进 `simple-docker`，容器内 `index.html` md5 与 v2 一致（6a070cc69a7dac573996768fcf45e167）。旧 bundle 已从 v2 清理。
- 文档：VISITS.md §7（QUIC 键与端口复用坑）、TROUBLESHOOTING.md 新增三节、本报告。

## 二次修复：Top8 仍只显示 MB 级——硬件加速导致 XQ 计数漏计（2026-12-23 03:55）

**现象**：上一轮把 XQ 链顶到 `FORWARD` 最前、过滤 0 流量设备之后，用户仍反馈「用户流量 Top8 / 活跃终端 Top8 末端还是只显示 MB」。实测：WAN 今日 rx 5.22 GB，设备合计 84 MB（差 60 倍）。

**根因**
- 小米原厂固件带硬件加速（`qca_nss_sfe` / `qca_nss_ppe` / `ecm`）：已建立的转发流被卸载到硬件，**绕过 netfilter**，`FORWARD` 上的 XQ 链只数到慢路径首包。证据：`FORWARD` 里 `XQ_UP` 规则 6005 pkts / 1.7 MB，而排在后面的 `ipt_compiler_14` 有 609453 pkts / 210.9 MB；conntrack 里单条连接已达 78 MB。
- Clash/ShellCrash 的 REDIRECT 走本机 NAT，也不经过 `FORWARD`。
- 结论：iptables 计数不可作为设备流量来源；conntrack 的 `bytes` 计数器由内核 / ECM 回写，是唯一覆盖全部流量的来源。

**改动**
- 新增 `device/root/ctmon.sh`：每 3 秒遍历 `/proc/net/nf_conntrack`，按连接五元组（proto/源/目的/端口/id）算字节增量，归属到设备（IPv4 取 `192.168.31.x` 源地址且目的非私网；IPv6 取 `[23]` 开头地址，经 `ip -6 neigh` MAC → IPv4 映射，排除同 /64），写入 `/tmp/ctmon/tot.tsv`（ip / up / down）。每 20 轮检查点 `acct/ct_tot.tsv`，重启自动恢复。
- `acct.sh`：删除 XQ 链维护与对账，改读 `tot.tsv`；首次切换用 `acct/.src-ct` 标记清一次旧 `base`/`last`（XQ 与 conntrack 不可比）。
- `rate.sh`、`clients`、`flow`、`live`：全部改读 `tot.tsv`，不再碰 XQ 链。
- `ensure.sh` 增加 `ctmon.sh` 拉起；`install.sh` cron `acct6.sh` → `ctmon.sh`；`selftest.sh` 检查项同步替换；`backup.sh` 的 need 清单加 `data/monitor/ctmon.sh`；**删除 `acct6.sh`**（IPv6 已并入 ctmon）。
- 清理路由器上已无用的 `XQ_UP/XQ_DOWN/XQ6_UP/XQ6_DOWN` 链与 FORWARD 跳转，crontab 去掉 `acct6.sh`。

**验证（2026-12-23 03:55–04:00）**
- BusyBox awk 踩坑：`out (i > 1 ? ":" : "") g[i]` 被解析为函数调用报 `Call to undefined function`，改成 `if (i > 1) out = out ":"; out = out g[i]`。
- 30 秒对拍：pppoe `rx +6,172,236 / tx +677,939`，ctmon 合计 `up +614,344 / down +6,136,057`（差 ~1%，即路由器自身流量）。
- `acct.sh` 连续两次运行：第二次写入 flow 增量行；`rate.tsv` 出现非零速率（OnePlus-Ace 910/259 B/s 等）；`clients` 28 条、Top8 数据持续增长。
- `sh -n` 全部通过（acct/rate/ensure/selftest/backup/ctmon/clients/flow/live）；自检 54/54。
- 注意：ctmon 上线（03:57）前的当日数据不可追溯；次日开始为完整全天。

