# Rust 渐进迁移

本项目没有 Rust 运行时。设备侧仍由 uhttpd/BusyBox 提供 CGI 与 cron 编排，因此 Rust 按独立静态二进制逐个接入，保留原 shell 处理器作为回退。

## 已落地：metrics CGI（2026-12-30 实测）

- 源码 `rust/metrics/`（约 230 行，零第三方 crate）；预编译产物随仓库发布在 `device/root/bin/be7000-metrics`（aarch64 ELF 静态、无 interp，399,672 B，md5 `102d79db20a1b301510712c70096d15d`）。
- `device/www/cgi-bin/metrics` 由 shell 负责 CORS/OPTIONS/鉴权/响应头；二进制输出先收进变量、校验首尾为 `{`…`}` 再输出，不合格或二进制不存在时**回退 awk 实现**（实测把二进制换成 `echo garbage`，仍返回 874 B 的 awk JSON；只 `exec` 的话坏二进制会直接返回坏 JSON）。
- 实测（15 次 HTTP 采样，2026-12-30，路由器本机走 `:9002/cgi-bin/metrics?k=`）：
  - shell 版：min 98.0 / 中位 158.6 / max 176.1 ms
  - Rust 版：min 75.7 / 中位 79.7 / max 93.7 ms（≈2.0×，含 shell 外壳的 token 解码与鉴权 curl 开销）
  - 结构对拍：13 个顶层键、`cpu/mem/load/disk` 子键、`cores` 4 核、`temps` 13 个区、`ctr` 2 个容器 id 全部一致；`mem.total=804516`、`swap_total=262140` 等静态字段相等；`load` 保留两位小数、`temps` 按 shell glob 的字典序（0,1,10,11,12,2,…）输出，与 awk 版逐字段对齐。
- 体积 399,672 B，在 1.5 MB 预算内。

## 已落地：ctmon 常驻采集器（2026-12-30 实测）

- 源码 `rust/ctmon/`（零第三方 crate）；产物 `device/root/bin/be7000-ctmon`（aarch64 musl 静态、stripped，421,832 B，md5 `61c29325d78e8b6790b3cf7e0e3b5863`）。
- `device/root/ctmon.sh` 开头：二进制存在则 `exec /data/monitor/bin/be7000-ctmon`；否则走原 shell 实现（完整保留）。cron、`acct.sh`、`ensure.sh`、`rate.sh` 对 `ctmon.sh` 的调用方式不变。
- 行为对齐：`/tmp/ctmon/{tot,prev,mac2ip,v6mac}.tsv`、`/data/monitor/acct/ct_tot.tsv`（每 20 轮）、单实例（`/tmp/ctmon/ctmon.pid` + `/proc/<pid>`）、首次无 prev 的 baseline 轮、IPv6 经 `ip -6 neigh`→MAC→IPv4 归并、`%` zone 去掉、`::` 补全均与 shell 版逐字段一致。
- 对拍（设备本机，离线对比）：用相隔 3 秒的两份真实 `/proc/net/nf_conntrack` 快照 + 同一份 `mac2ip/v6mac/tot` 种子，分别跑 shell awk 与 Rust；第 2 轮 `prev.tsv` 排序后 md5 相同，`tot.tsv` 排序后 md5 相同（Rust 按 IP 排序，shell 为哈希序，内容一致）。测试钩子（仅测试用）：环境变量 `CTMON_DIR` / `CTMON_ACC` / `CTMON_CT` / `CTMON_NOREFRESH` / `CTMON_ONCE`。
- **顺带修复**：旧 shell 版 `awk printf "%d"` 在 BusyBox 上是 int32，单设备累计到 2,147,483,647 后被钳死（实测线上 `.94/.238/.194` 已饱和，之后增量全为 0）；Rust 用 u64，切换后数值继续增长（实测 `.194` 已到 `2147502484` 以上）。
- 实测（2026-12-30，路由器）：常驻进程 RSS 444 kB（shell 版 1008 kB）、单线程；90 秒窗口 CPU 0.17s user + 0.37s sys ≈ 0.6% 单核（另子进程 `ip` 约 10 ms）。旧 shell 版 21.6 小时统计：父子进程 CPU 合计 ≈ 3622 s → 平均 ≈ 4.6% 单核（其中子进程 awk 占 3583 s）。切换后无 awk 子进程，系统自检 57/57 仍通过。

## 构建

Windows 主机（无需 MSVC / 交叉 gcc；用 rustup 自带 rust-lld + rust-std 的 self-contained musl libc 静态链接）：

```powershell
rustup target add aarch64-unknown-linux-musl
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-rust.ps1              # 默认 metrics + ctmon
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-rust.ps1 -Crates ctmon
```

Linux/macOS/WSL：

```sh
rustup target add aarch64-unknown-linux-musl
sh scripts/build-rust.sh               # 默认 metrics ctmon
sh scripts/build-rust.sh ctmon
```

`build-rust.sh` 的链接器选择顺序：环境变量 `BE7000_RUST_LINKER`（如 `aarch64-linux-musl-gcc`）→ PATH 里的 `aarch64-linux-musl-gcc` → `rust-lld` + `-C linker-flavor=ld.lld -C link-self-contained=yes`。旧的 `build-rust-metrics.sh/.ps1` 仍可用，等价于只构建 `metrics`。

构建脚本把产物写到 `device/root/bin/`（`be7000-metrics`、`be7000-ctmon`，均随仓库入库，不再 gitignore；`install.sh` 会随 `device/root` 部署并 `chmod 755`）。

本机工具链备注（2026-12-30）：本机原先没有 cargo/rustc/VS Build Tools；rustup-init 安装的 stable 1.101.0 以 `CARGO_HOME`/`RUSTUP_HOME` 放在工作区 `D:\AI\be7000\tools`（用户目录 `.cargo` 不可写）；`aarch64-unknown-linux-musl` 目标走 rsproxy 镜像下载（static.rust-lang.org 连接被对端中断）；`musl.cc` 的 `aarch64-linux-musl-cross` 是 Linux 主机二进制，Windows 上不可执行，未使用。

## 后续顺序（按 2026-12-30 评估修订）

1. **已完成** metrics 试点：回退守卫、预编译入库、对拍与延迟实测。
2. **已完成** ctmon.sh → Rust 常驻采集器（见上节）。
3. **只读热 CGI**：`clients`、`apps`、`flow`、`live`（建议做成一个多调用二进制 `be7000ctl <subcommand>`，避免多份 std 体积）；`appsearch` 只迁“缓存读取 + 合并 + 输出”，sweeps 后台工人留 shell。
4. 可选、按 profiling 决定：`selftest` 展示层、`sysinfo`、`conn`、`activity`、`wan`、`devnames`。
5. **明确保留 shell**：install/uninstall/start/ensure、cgi-auth、crond_guard、policy/termctl/qos、backup/backup_restore/nas_sync、compose、docker-guard、ttyd-up、icon_auto/iconfix/ifetch/yyb/play/recat、fav/iconfetch/ghfetch/sitename/agh 等网络拉取、selftest.sh 的编排；Vue 与 10 个注入 JS 不迁；`visit_collect.lua` 暂不迁（libmatch 已前后端双实现，不再添第三份）。

## 约束（评估结论）

- 只迁数据路径；不引入 tokio/axum；禁 TLS/DNS crate（网络继续交给 curl）。
- JSON/TSV 字段、数值格式、排序与 shell 版保持一致；先 golden fixtures + 影子对比再切换；不确定的语义不要顺手“修正”。
- 体积预算：单二进制 stripped ≤ 1.5 MB；`/data/monitor/bin` 总量 ≤ 2 MB。
- 二进制放在 `/data/monitor`（21 MB UBI 分区），备份包含 `/data/monitor`，**不会降低 U 盘占用**；不要为“省 U 盘”做 Rust 迁移。
- 不引入常驻 Web 服务替代 uhttpd CGI；每个迁移保留 shell 回退直到稳定运行一个发布周期，再决定是否删除旧实现。
