# 发版流程（版本号 · CHANGELOG · GitHub Release）

本项目的规矩：**每一次修复和更新都必须在 GitHub 上看得见**——
要么进当前版本的 `CHANGELOG.md`，要么发布一个新版本（tag + Release）。

## 1 版本号怎么定

语义化版本 `主.次.修`，`VERSION` 文件是唯一真源，以下三处必须一致：

| 文件 | 位置 |
| --- | --- |
| `VERSION` | 整个文件一行，例如 `1.1.0` |
| `install.sh` | 开头 `VERSION="1.1.0"` |
| `webui/package.json` | `"version": "1.1.0"` |

- **修**（`1.0.1`）：只修 bug、改文档、不改行为；
- **次**（`1.1.0`）：新增功能 / 新模块 / 明显的性能提升，向后兼容；
- **主**（`2.0.0`）：不兼容的架构或数据格式变化。

## 2 每次改动（日常）

1. 改完代码并验证（设备自检 `sh /data/monitor/selftest.sh` 必须 100%，前端改动要重新 `pnpm build` 并同步 `device/v2`）。
2. 把改动写进 `CHANGELOG.md` 顶部 **`## [未发布]`** 段（按「新增 / 修复 / 性能 / 文档与工程」归类，写清**现象 + 根因 + 怎么修**，不要只写「修复若干问题」）。
3. 提交并推送到 `main`。无 git 环境可用 REST API（本仓库发布历史即如此）。

## 3 发一个新版本

1. 把 `CHANGELOG.md` 的 `## [未发布]` 改成 `## [x.y.z] - YYYY-MM-DD`（保留顶部新的空 `## [未发布]`）。
2. 升级三处版本号（见上表）。**同时要确认 `device/v2` 里是这次构建的前端**（`index.html` 引用的 hash 与 `assets/` 一致）。
3. 提交推送（含 `CHANGELOG.md`、版本号、构建产物）。
4. 打 tag 并创建 GitHub Release（**发行说明正文 = CHANGELOG 对应版本段**）：

   方式 A（推荐，无需 git）：`tools/release.ps1`
   ```powershell
   # 读取 VERSION，提取 CHANGELOG 中该版本的正文，创建 tag + Release（已存在则更新正文）；
   # 同时构建并上传 fnOS 未签名安装包（Release 附件）并在正文追加下载段
   powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1
   # 只预览不发
   powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -DryRun
   # 用现成的 fpk 上传，或跳过 fpk
   powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -FnosFpk release\fnos\be7000console-1.2.0-nosign.fpk
   powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -SkipFnos
   ```
   fnOS 包由 `tools/build-fnos.ps1` 在 NAS 上用 `fnpack build --nosign` 生成并取回本地 `release/fnos/`（详见 [FNOS.md](FNOS.md) 第 3 节）。

   方式 B（有 git/gh 的机器）：
   ```sh
   git tag -a v1.1.0 -m "v1.1.0"
   git push origin v1.1.0
   gh release create v1.1.0 --title "v1.1.0" --notes-file <(sed -n '/^## \[1.1.0\]/,/^## \[/p' CHANGELOG.md)
   ```

5. **核对 GitHub 页面**：
   - `https://github.com/kelvinhedell-afk/be7000-console/releases` 能看到新版本，正文与 `CHANGELOG.md` 一致，标题下方 tag 为 `v1.1.0`；
   - 仓库首页（README 的「更新日志与发行版本」）显示的当前版本号正确；
   - `CHANGELOG.md` 在 GitHub 上渲染正常（链接、列表、代码块）。
6. 回到设备/仓库，确保 `device/` 里部署的是同一版本（`sh /data/monitor/selftest.sh` 通过）。

## 4 检查清单（发版前逐条勾）

- [ ] `CHANGELOG.md` 新版本段：改了什么、为什么、影响哪个模块
- [ ] `VERSION` == `install.sh` 的 `VERSION` == `webui/package.json` 的 `version`
- [ ] 前端已 `pnpm build`，`device/v2/index.html` + `device/v2/assets/*` 同批更新，无旧 bundle 残留
- [ ] 新二进制（`device/root/bin/*`）是本次构建，且 `rust/*/target` 没进仓库
- [ ] 自检 57/57；涉及设备脚本的改动已部署并验证
- [ ] tag `vx.y.z` 与 Release 已创建，Release 正文 = CHANGELOG 对应段
- [ ] `release/fnos/be7000console-<版本>-nosign.fpk` 已构建，并作为 Release 附件上传（正文末尾有 fnOS 下载段）；fnOS 相关改动必须重新出包
- [ ] README 当前版本号已更新
