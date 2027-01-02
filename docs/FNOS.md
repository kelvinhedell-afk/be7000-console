# 在飞牛 NAS（fnOS）上运行：BE7000 控制台 fnOS 应用

> 把路由器的 BE7000 Console 变成一个**飞牛桌面入口**：桌面双击图标，在飞牛桌面窗口里直接打开整套控制台；手机上的「飞牛 App」也能通过同一入口打开（WebUI 容器）。
> 本应用只做**转发**——页面、API、CGI 全部实时请求路由器（默认 `192.168.31.1:9001` / `:9002`），NAS 不存数据、不复制路由器的状态。

---

## 1 它是什么

`fnos/` 目录是一个标准 fnOS 应用包（Docker 应用 + 统一网关）：

```
fnos/
├── manifest                     # 应用元数据（appname=be7000console，版本 1.2.0，platform all）
├── ICON.PNG / ICON_256.PNG      # 应用中心图标（64 / 256）
├── config/
│   ├── privilege                # 以 docker-be7000console 用户运行（非 root）
│   └── resource                 # 声明 docker-project 资源
├── app/
│   ├── ui/config                # 桌面入口（仅管理员可见）+ feature.app（飞牛 App 的 WebUI 容器）
│   ├── ui/images/icon_64.png, icon_256.png
│   ├── docker/docker-compose.yaml   # nginx:1.27-alpine（容器名 be7000console-web）
│   └── docker/html/             # 前端构建产物（由 tools/build.sh 同步，勿手改）
├── cmd/                         # 生命周期脚本
│   ├── beconfig.sh              # 生成 config.js 与 nginx.conf（核心）
│   ├── main                     # start：生成配置；status：docker inspect；stop：空转
│   ├── install_callback         # 安装后生成配置（首次启动前就要有）
│   ├── config_callback          # 应用设置里改完向导值 → 重写配置 + docker restart
│   └── upgrade_callback 等      # 其余入口：exit 0 / 重写配置
├── wizard/install, wizard/config   # 向导：路由器 IP、面板端口、CGI 端口
└── build.sh                     # 在 NAS 上：去 CRLF → fnpack build --nosign
```

数据流：

```
浏览器 / 飞牛 App
   │  （飞牛统一网关：NAS 登录态校验）
   ▼
NAS 网关  /app/be7000console/...
   │  unix:/vol1/@appcenter/be7000console/app.sock
   ▼
nginx 容器 be7000console-web
   ├── /app/be7000console/api/      → http://192.168.31.1:9001/api/（SimpleDocker API）
   ├── /app/be7000console/cgi-bin/  → http://192.168.31.1:9002/cgi-bin/（行为管理/备份/自检等 CGI）
   ├── /app/be7000console/(icons/ icons-lib/ devicons/ fav/ zash/ apps.json agh.html) → :9002 静态
   ├── /app/be7000console/legacy/   → :9001/legacy/（旧版界面，可选）
   └── 其余 /app/be7000console/*    → 包内前端（dist）
```

前端通过运行时配置 `window.__BE_CONFIG__` 识别网关模式（`webui/src/runtime.js`）：

- **路由器直连**（`http://路由器:9001`）：没有 `config.js` 时 `__BE_CONFIG__ = {}`，行为与 1.1.8 及以前完全一致（CGI 在 `http://路由器:9002`）。
- **fnOS 网关**：nginx 精确匹配 `/app/be7000console/config.js`，内容由 `cmd/beconfig.sh` 写成
  `window.__BE_CONFIG__ = { base: '/app/be7000console', routerHost: '192.168.31.1' };`
  此时 API / CGI / 图标 / zash 全部走同源前缀。

> 登录态说明：网关下是**飞牛域名**，控制台用路由器面板账号（`admin` / 路由器密码）登录，token 存在该源的 `localStorage.sd_token`。这与直接访问 `路由器:9001` 的登录态互不影响；每次用路由器账号登录一次即可（与 115 自动备份等网关应用的体验一致）。

---

## 2 前置条件

| 项目 | 要求 |
| --- | --- |
| 路由器 | 已按仓库 README 安装 BE7000 Console；`http://路由器:9001` 面板与 `:9002` CGI 正常（**NAS 能访问到这两个端口**） |
| 网络 | NAS 与路由器同一局域网（NAS 与路由器之间不能有 AP 隔离） |
| fnOS | 统一网关（`gatewayPrefix`/`gatewaySocket`）需要 **≥ 1.1.3100**；本机实测 **1.2.1202 / x86_64** |
| 飞牛 App | 手机端「应用入口 → WebUI 容器」需要 **飞牛 App ≥ 1.36.0**（`feature.app` 字段） |
| NAS 上的 Docker | fnOS 自带；应用使用 `nginx:1.27-alpine`（多架构，本机拉取正常） |
| 权限 | 安装/启动需要 NAS 管理员（root/`sudo`）；入口只对管理员显示（`allUsers: false` + `accessPerm: readonly`） |

---

## 3 构建与安装

### 3.1 本机：一条命令出包（推荐）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-fnos.ps1
# 需要：本机有 Node（跑 webui 里的 vite）+ tar.exe + ssh/scp；NAS 可 SSH 登录且装有 fnpack
# 可选参数：-SkipFrontend（只改了 fnOS 打包文件，不重建前端）
#           -NasHost 192.168.31.194 -NasUser kelvinhe -Key <私钥路径>
#           -OutDir release\fnos（默认）
```

它做的事：校验 `fnos/manifest` 的版本与 `VERSION` 一致 → 构建前端并同步到 `device/v2` 与 `fnos/app/docker/html`（去掉默认 `config.js`）→ 打包 `fnos/` 传到 NAS → 执行 `fnos/build.sh`（`fnpack build --nosign`）→ 把 fpk 取回本地 `release\fnos\be7000console-<版本>-nosign.fpk` 并打印大小 / MD5 / SHA256；远端临时目录自动清理。

只改了 fnOS 打包相关文件时加 `-SkipFrontend`，不重建前端。没有 PowerShell 时可用分步办法：本机 `sh tools/build.sh`（pnpm build → 同步 `device/v2` 与 `fnos/app/docker/html`），再执行 3.2。

### 3.2 NAS：打包（未签名，仅本机/手动安装）

把仓库（或至少 `fnos/` 目录）传到 NAS，`fnos/` 里的所有文件以 LF 换行保存：

```sh
cd /path/to/be7000-console
sudo sh fnos/build.sh
# 产物：fnos/be7000console.fpk
# 等价于：fnpack build --nosign
```

> `fnpack` 已随 fnOS 自带；未签名包只用于本机/手动安装，**不要发布**（fnpack 会打印警告）。

### 3.3 安装（测试时走的就是这条路）

**命令行（推荐，可重复/可升级）**：

```sh
# 向导值的环境变量文件（键名 = wizard 字段名 = 生命周期脚本里的环境变量名）
cat > /tmp/be7000_env.env <<'EOF'
router_ip=192.168.31.1
router_http_port=9001
router_cgi_port=9002
EOF

sudo appcenter-cli install-fpk /path/to/fnos/be7000console.fpk --env /tmp/be7000_env.env -v 1
# 注意：未签名包会提示 "Accepting package signature risk for local application [be7000console]"
# 安装完成会自动启动；也可手动：sudo appcenter-cli start be7000console
sudo appcenter-cli status be7000console        # running
```

**图形界面**：应用中心 → 手动安装 → 选择 `be7000console.fpk` → 填写向导（路由器 IP / 两个端口，默认值即可）→ 安装完成桌面出现「BE7000 控制台」。

### 3.4 首次进入

1. 飞牛桌面 → 点 **BE7000 控制台**（管理员账号可见）→ 桌面窗口内嵌打开控制台。
2. 首次显示「BE7000 Console / SimpleDocker 登录」→ 用路由器面板账号 `admin` + 路由器密码登录。
3. 直接 URL（已登录飞牛时）：`http://<NAS>:5666/app/be7000console/`。
4. 手机：飞牛 App（≥1.36.0）→ 应用入口里找「BE7000 控制台」。

### 3.5 发行物：未签名 fpk 与 GitHub Release 附件

- 本地路径：`release/fnos/be7000console-<版本>-nosign.fpk`（`.gitignore` 已忽略 `release/` 与 `*.fpk`，**不进仓库**）。
- `tools/release.ps1` 发版时**默认**：先调用 `build-fnos.ps1 -SkipFrontend` 为该版本出包 → 上传为对应 GitHub Release 的附件 `be7000console-<版本>-nosign.fpk` → 在 Release 正文末尾追加下载段（文件名、大小、MD5、安装文档链接）。
- 只要改动了 fnOS 相关内容（`fnos/`、`webui/`、`docs/FNOS.md`），发版就按此流程走：先在本地用 `build-fnos.ps1` 重建前端并同步 `device/v2` 与 `fnos/app/docker/html` 后提交，再跑 `release.ps1` 出包并上传。
- 复用/跳过：`-FnosFpk <路径>` 用现成包上传（不重新构建）；`-SkipFnos` 完全不处理 fpk。
- 未签名包只用于本机 / 手动安装；官方应用中心上架另见第 7 节。

---

## 4 配置（改路由器地址/端口）

- 安装时向导会生成 `/vol1/@appdata/be7000console/config.js` 与 `nginx.conf`（`$TRIM_PKGVAR` 即 `/vol1/@appdata/be7000console`）。
- 更换路由器 IP / 端口：在应用中心对 **BE7000 控制台** 点「设置/配置」，修改向导值并保存 → `cmd/config_callback` 重新生成两个文件并 `docker restart be7000console-web`。
- 备选：直接改 `/vol1/@appdata/be7000console/config.js` 里的 `routerHost` 与 `nginx.conf` 顶部的两个 `upstream`，然后 `docker restart be7000console-web`。改完 `curl --unix-socket /vol1/@appcenter/be7000console/app.sock http://localhost/app/be7000console/config.js` 可验证。

向导字段：

| 字段 | 默认 | 说明 |
| --- | --- | --- |
| `router_ip` | `192.168.31.1` | 路由器局域网 IP（IPv4） |
| `router_http_port` | `9001` | SimpleDocker 面板/API 端口 |
| `router_cgi_port` | `9002` | CGI 与静态资源（行为管理/备份/自检）端口 |

端口冲突说明：网关方式**不在 NAS 上暴露固定端口**（只监听 `app.sock`），所以 NAS 的 9001/9002 被别的应用占用无影响。

---

## 5 验证记录（2027-01-03，fnOS 1.2.1202）

安装并启动后实测（headless Chrome 经统一网关、未走局域网直连）：

- **桌面图标**：「BE7000 控制台」出现在飞牛桌面应用列表；点击后桌面窗口内出现 iframe 页面（登录框可见），网关转发正常。
- **十个模块全部有数据**（无网关导致的 401/404/空页）：
  概览（WAN 实时 3.6 / 45 MB/s、今日下行 21.89 GB、在线终端 27、连接数 1790…）、容器（adguardhome、simple-docker 运行中）、镜像、存储卷、网络、Compose（adguardhome 项目）、ShellClash、行为管理（看板/终端/流量统计/上网记录/网站访问/规则添加/特征库 全部可用）、工具（系统自检/备份与恢复）、设置。
- **网站访问**：136 张图标全部加载成功（0 破图）；域名/图标走 `/app/be7000console/icons/…`、`fav?d=…` 正常（首次 404 是后台抓取占位，符合直连行为）。
- **ShellClash（Zashboard iframe）**：经 `/app/be7000console/zash/index.html` 加载成功，iframe 内容为真实规则/节点列表（加载约 5 秒，因 zash 的 JS 有 2.1 MB）。
- **登录**：在网关源下用 `admin` + 路由器密码登录成功，`sd_token` 写入该源 localStorage，所有 API 带上 token 正常。
- **移动端视口**：390×844 模拟，`scrollWidth = clientWidth = 390`（无横向溢出），概览数据完整、导航为移动端布局。
- **网关校验**：未登录飞牛会话访问 `/app/be7000console/` 返回 `invalid token`（由飞牛网关拦截）；未带路由 token 访问 API 返回 403 JSON、CGI 返回 401 属正常透传。
- **容器运行时**：`nginx:1.27-alpine`，容器名 `be7000console-web`；socket 在 `/vol1/@appcenter/be7000console/app.sock`（`srw-rw-rw-`），由入口 `umask 000` 保证网关可连。
- **应用状态**：`appcenter-cli status be7000console` → `running`。

已知非问题：

- 设置页「Docker 版本 / 内核版本」为空 —— 路由器 `/api/system/info` 只返回 `OS/Arch/HostName/Core`（内核 4 项），直连时也一样。
- `legacy` 旧版 SimpleDocker 界面与 ttyd 终端不在本应用范围；`legacy` 链接指向路由器 LAN 地址，仅局域网可用。
- ShellClash 面板使用路由器 Clash 控制器 `hostname=路由器IP:9999`，这是 ShellClash 自身取数方式：**手机在外网通过飞牛 App 打开时 Zashboard 面板会连不上 `9999`**（其余模块仍走 NAS 网关可用）。

---

## 6 故障排查

| 现象 | 原因 / 处理 |
| --- | --- |
| 应用窗口打开后显示 `BE7000 Console / SimpleDocker` 但登录失败 | 用 `admin` + **路由器**密码；不是 NAS 密码。登录一次后该源会记住 token |
| 页面上出现 403 `无效的Token` / CGI 401 | 控制台未登录或 token 过期（路由器重启过）。在应用窗口内重新登录；或网关窗口里点退出登录再登 |
| 页面空白 / 502 / `Not Found` | 路由器地址或端口不对：确认 NAS 能访问 `http://<路由器IP>:9001/api/system/info` 与 `:9002/cgi-bin/metrics`（可在 NAS 上用 `curl -s -o /dev/null -w '%{http_code}'` 试）；改向导或用备选方法改 `config.js`/`nginx.conf` 后重启容器 |
| 桌面没有「BE7000 控制台」 | 入口只对管理员显示；刷新桌面（或退出飞牛重新登录）；确认 `appcenter-cli status be7000console` 为 running |
| 手机飞牛 App 找不到入口 | 需要飞牛 App ≥ 1.36.0 且 fnOS ≥ 1.1.3100；在 App 的「应用」里找「BE7000 控制台」；局域网/外网（fnID）都走网关 |
| 图标/网站访问图片 404 很多 | 与直连相同：第一将被抓到的域名 404 占位，后台抓取后刷新即可；网关上没有额外差异 |
| 更新 fpk 后页面还是旧的 | 浏览器按 hash 加载资源；确认 fpk 是重新打包的（`fnos/app/docker/html/index.html` 的 asset hash 变了），安装后用 `appcenter-cli start be7000console` 或重启容器 |
| `fnpack build` 报 / 容器起不来 | `cmd/*` 必须 LF 换行（`fnos/build.sh` 会自动 sed）；`app/docker/html/index.html` 必须存在（先跑 `tools/build.sh`）；`nginx.conf` 不存在时容器会挂载成目录 → 先 `install_callback`/`main start` 生成（安装流程会自动处理） |

---

## 7 官方应用中心上架（尚未进行）

本仓库目前**不含签名 fpk，也未提交应用中心**。上架不是纯技术步骤，需要人类参与：

1. 注册/激活**飞牛开发者账号**（平台审核，需实名），在开发者平台创建应用（appname `be7000console`）。
2. 生成密钥对与 CSR，上传 CSR 获取**平台签名证书**（`fnpack cert import` 类流程，具体以开发者中心向导为准），再 `fnpack build` 出签名包。
3. 准备应用说明、**真机截图**、更新日志、审核备注（说明依赖一台同局域网、已装 BE7000 Console 的小米 BE7000 路由器；本应用只是 Web 入口，不采集数据、不监听端口、非 root）。
4. 上传 fpk 与截图 → 提交审核 → 平台技术检测 + 人工审核 → 通过后手动「发布上线」。审核轮次与时长无 SLA；**纯入口/反向代理类应用有被拒风险**（审核员无法在没有 BE7000 路由器的环境下完整体验功能）。

所以推荐路径：先用本页的 `fnpack build --nosign` + `appcenter-cli install-fpk` 本地装好（上面已验证）；确定长期维护后再投入上架流程。
