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
