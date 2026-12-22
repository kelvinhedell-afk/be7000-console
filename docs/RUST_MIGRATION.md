# Rust 渐进迁移

本项目没有 Rust 运行时。设备侧仍由 uhttpd/BusyBox 提供 CGI 与 cron 编排，因此 Rust 按独立静态二进制逐个接入，保留原 shell 处理器作为回退。

## 首个试点：metrics CGI

- 源码位于 `rust/metrics/`，不依赖第三方 crate。
- Rust 程序只读取 `/proc`、`/sys` 并生成 JSON；CORS、请求鉴权和 CGI 响应头仍由 `device/www/cgi-bin/metrics` 处理。
- 若 `/data/monitor/bin/be7000-metrics` 存在且可执行，CGI 将执行它；否则继续运行原 awk 实现。
- 不要把 Vue 浏览器界面迁成 Rust。它仍依赖浏览器 DOM 与 Vue。

## 构建和部署

在安装包构建机上准备 Rust stable、`aarch64-unknown-linux-musl` 标准库和 `aarch64-linux-musl-gcc` 交叉链接器，然后运行：

```sh
sh scripts/build-rust-metrics.sh
```

构建脚本会生成 `device/root/bin/be7000-metrics`。该路径被 `.gitignore` 排除；打包或运行 `install.sh` 前需在目标包中生成该文件。安装脚本会随 `device/root` 一起部署它。没有生成二进制时仍使用 shell 版本。

当前工作环境没有 Rust 工具链和 aarch64-musl 交叉链接器，所以 Rust 试点源码尚未编译；不要把它视为已启用的设备端实现。

## 后续迁移顺序

确认试点二进制体积、启动开销和设备数据口径后，再考虑移植低频、只读 CGI。保留 Vue、shell 服务编排、cron、iptables 和 Docker 命令边界，逐个迁移解析逻辑，保持现有 URL、JSON 字段、TSV 文件格式和鉴权约定。
