# 踩坑记录（Troubleshooting）

这个项目的每一行都对应一个真实故障。下面按"症状 → 原因 → 解法"排列，方便你少走弯路。

---

## BusyBox 环境

### `find: unrecognized: -mtime`

**症状**：清理脚本跑了但文件一个没删，日积月累把 `/data` 撑满。

**原因**：小米固件的 BusyBox 1.25.1 编译时没开 `-mtime`。`find -mtime +14 -delete 2>/dev/null` 静默失败，没人看返回值。

**解法**：按**文件名日期序**裁剪，不要依赖 `-mtime`。

```sh
prune_keep() {
    n=$(ls $DIR/$1 2>/dev/null | wc -l)
    [ "$n" -le "$2" ] && return 0
    ls $DIR/$1 2>/dev/null | sort | head -n $((n - $2)) | while read -r f; do
        rm -f "$DIR/$f"
    done
}
prune_keep 'flow-*.tsv' 14
```

前提是文件名里带 ISO 日期（`flow-2026-12-03.tsv`），字典序即时间序。

### `nohup: not found`

**症状**：CGI 里想后台跑长任务，返回 200 但任务没跑。

**原因**：BusyBox 没有 `nohup`，也没有 `setsid`、`disown`。（`start-stop-daemon` 有，但需要指定 pidfile，不适合 CGI。）

**解法**：用双括号子 shell，实测在 CGI 父进程退出后子进程存活：

```sh
( /data/monitor/backup.sh run >/tmp/backup.log 2>&1 & )
```

### `sed -i` 的行为差异

BusyBox 的 `sed -i` 不支持 `-i.bak` 后缀，也不支持 GNU 的 `--follow-symlinks`。改软链目标时要注意：`sed -i` 会**替换软链本身为普通文件**，而不是修改目标。

解法：先 `readlink -f` 解析真实路径再改。

### 没有 `jq`

所有 JSON 拼装与解析都手写。解析用 `sed -n 's/.*"key":"\([^"]*\)".*/\1/p'`，拼装时记得转义 `"` 和 `\`。

中文 URL 编码用 `lua -e`（BusyBox 自带 lua 5.1.5）：

```sh
urlenc() {
    printf '%s' "$1" | lua -e '
        local s = io.read("*a")
        for c in s:gmatch(".") do
            if c:match("[%w%-%._~]") then io.write(c) else io.write(string.format("%%%02X", c:byte())) end
        end'
}
```

---

## uhttpd / CGI

### 大文件上传被掐断

**症状**：上传 170 MB 的周备，到 60 秒左右连接断掉，包不完整。

**原因**：uhttpd 默认 `script_timeout=60`。虽然下载不受限（实测 170 MB / 113 秒成功），但 CGI 处理时间超 60 秒会被杀。

**解法**：启动参数加长超时。

```sh
uhttpd -p 0.0.0.0:9002 -h /data/monitor/www -x /cgi-bin -I index.html -t 600 -n 4 -N 128
```

`-t 600` = script_timeout 600 秒，`-n 4` = 4 个 worker，`-N 128` = 每连接最多 128 个请求。

### CGI 收不到 POST 请求体

**症状**：`cat` 读到 0 字节，`CONTENT_LENGTH` 却是正确的。

**原因**（多数情况是自己的 bug）：CGI 顶部有一行 `QS=$(cat)` 在分支判断之前执行，把请求体提前消耗光了。

**解法**：先读 `QUERY_STRING` 判断 action，**只在不涉及上传的分支才 `cat`**。

```sh
act=$(printf '%s' "${QUERY_STRING:-}" | sed -n 's/.*action=\([^&]*\).*/\1/p')
case "$act" in
    upload) ;;                 # 不给 cat，留给 dd 流式读
    *) QS=$(cat) ;;
esac
```

### 401 响应没有 CORS 头，前端拿不到错误信息

**症状**：浏览器里只看到 `TypeError: Failed to fetch`，不知道是 401。

**解法**：401 分支也要输出完整 CORS 头 + `Status: 401 Unauthorized`：

```sh
printf 'Status: 401 Unauthorized\r\n'
printf 'Access-Control-Allow-Origin: *\r\n'
printf 'Access-Control-Allow-Headers: authorization,content-type\r\n'
printf 'Access-Control-Allow-Methods: GET,POST,OPTIONS\r\n'
printf 'Content-Type: application/json; charset=utf-8\r\n\r\n'
printf '{"ok":false,"code":401}\n'
```

### 大包上传时响应头漏进正文

**症状**：前端 `JSON.parse` 报错，返回内容开头是 `Content-Type: application/json`。

**原因**：CGI 在大文件流式读取前先 `printf` 了响应头，但 stdout 缓冲导致头被正文挤乱（尤其在有其他输出时）。

**解法**：上传分支不要自己发头，只输出纯 JSON，让外层统一发。

---

## 文件与软链

### 面板图标 404、Clash 页签空白

**症状**：面板能开，但图标全裂、Clash 页签白屏。

**原因**：`/data` 只有 21 MB，图标库（7.3 MB）与 zash（5.3 MB）被迁到 U 盘，`www/icons` 等是软链。U 盘没挂载或目录被删，软链就断了。

**解法**：`ensure.sh` 已有守卫（软链缺失时重建），但 U 盘本身没插就无解。检查：

```sh
ls -l /data/monitor/www/icons      # 应指向 $USB/panel/icons
ls /mnt/usb-*/panel/icons | head   # 目标是否存在
```

### 软链上的写入跑到 U 盘

这是预期行为（`www/icons` 是软链）。但要注意：某些 CGI 用 `sed -i` 改 `www/` 下的文件时，会把这个软链替换成真文件。改完要检查 `[ -L ]`。

### `tar` 打包时软链变成空文件

BusyBox `tar` 默认保存软链本身（不是跟随）。恢复后要重建。`restore.sh` 的 `fix_links` 阶段专门做这件事。

---

## 空间

### `/data` 只剩几百 KB

`/data` 是 `ubi1:cfg`，只有 **21,100 KB**。占用大头：

| 目录 | 大小 | 能否迁走 |
| --- | --- | --- |
| `/data/ShellCrash` | 6.8 MB | 可（但第三方依赖路径） |
| `/data/etc/config` | 4 MB | 否（预分配 ext4 卷） |
| `/data/monitor` | 3.3 MB | 部分（v2 可瘦身） |
| `/data/userdisk` | 2.3 MB | 可 |
| `/data/logDB` | 0.8 MB | 可 |

唯一安全的大动作：把 `www/icons`、`www/zash` 迁到 U 盘并软链（本项目已做，`/data` 从 3.8 MB 降到 152 KB 空余）。

**不要用 `find -mtime` 做清理**（见上）。

### 备份说"空间不足"但 `/data` 明明是空的

旧版用 tar 包体积 ×3 估算解包后占用，tar 会高估 60%（23 MB vs 实测 14 MB），在 21 MB 的 `/data` 上直接误判。

**解法**：用 `du -sk` 实测原机占用写进 `meta.json` 的 `raw_kb`，恢复时按 `raw_kb × 1.15` 判断。

---

## 网络与协议

### WebDAV 上传后文件名变成 `%E6%81%A2%E5%A4%8D...`

**原因**：飞牛/群晖的 WebDAV 服务不解码 URL 里的 UTF-8 文件名。

**解法**：远端用 ASCII 文件名，本地映射。

```sh
remote_name() {
    case "$1" in
        恢复说明.txt) echo "RESTORE-README.txt" ;;
        *) echo "$1" ;;
    esac
}
```

### FTP 写入根目录报 `533 Not Allow`

FTP 账号通常只能写**共享目录内**，不能写 `/`。用 `curl --ftp-create-dirs -T` 并指定完整目标路径。

### SMB 用不了

小米固件**没有 `smbclient`，也没有 cifs 内核模块**（`grep cifs /proc/filesystems` 为空）。想连 NAS 只能用 WebDAV（5005）或 FTP（21）。

### `/etc` 重启后配置没了

`/etc` 是 ramfs，重启即失。持久化靠：

- `/data/ssh_persist/init.sh`（每分钟 cron 重打 SSH 与 dropbear）
- `/data/etc/config`（ext4 卷，挂到 `/etc/config`）
- firewall 的 include 脚本
- **cron 本身**在 `/etc/crontabs/root` —— 这个文件在 `ubi1:cfg` 上，是持久的

所以：**任何开机要做的事，写成 `ensure.sh` 的一步，靠 cron 拉起来**，不要指望 `rc.local` 或 `init.d`。

---

## Docker

### 没有原厂 Docker 怎么办

小米原厂 `mi_docker` 提供的目录结构：

```
$USB/mi_docker/
├─ docker-binaries/   docker dockerd containerd runc ctr ...
├─ lib/docker/        data-root（镜像、容器层）
└─ system/            init.d_mi_docker、config_mi_docker、daemon.json
```

其他 OpenWrt 可以：

```sh
opkg update && opkg install dockerd
/etc/init.d/dockerd enable && /etc/init.d/dockerd start
```

然后 `ln -s /usr/bin/docker $USB/mi_docker/docker-binaries/docker` 之类，或改 `ensure.sh` 里的 `D` 变量。

### `docker inspect` 输出以 `[` 开头

所有 `docker inspect <name>` 返回的是**数组**（因为 name 可能匹配多个）。解析时要先剥掉外层 `[` `]`，或按"以 `{` 或 `[` 开头"都算合法 JSON。

### 容器重启后不自动起来

`--restart always` 只在 dockerd 起来后生效。**dockerd 本身**靠 `/etc/rc.d/S99mi_docker`。如果 `mi_docker` 服务没启用，容器永远起不来。

---

## 前端

### 改了页面但浏览器还是旧界面

前端 `index.html` 引用的是带 hash 的 bundle（`index-XXXX.js`）。如果只推了 JS 没推 `index.html`，页面会去请求一个已删除的旧 bundle → **403**。

**部署规则**：`index.html` 与 `assets/` 必须同批推送，推完立刻验证：

```sh
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:9002/
reference=$(grep -o 'assets/index-[^"]*' /data/monitor/v2/index.html)
for f in $reference; do curl -s -o /dev/null -w "$f %{http_code}\n" "http://127.0.0.1:9002/$f"; done
```

### `ensure.sh` 每次都在改容器里的 index.html

那是"前端自愈"：比较 `/data/monitor/v2/index.html` 与容器内 `static/index.html` 的 md5，不一致就重做 `docker cp`。如果你手工改过容器内文件，会被覆盖回去 —— 改源文件，别改容器。

---

## 编码

### 用 PowerShell 改 UTF-8 文件后中文变乱码

**症状**：`# 前端自愈` 变成 `# 鍓嶇鑷剤`，部分字变 `?`。

**原因**：`(Get-Content -Raw).Replace(...) | Set-Content -Encoding utf8` 会按系统 ANSI（中文 Windows 上是 GBK）解码 UTF-8 源文件，再以 UTF-8 写回 —— 双重编码。

**解法**：不要用 PowerShell 改含中文的源文件。用 VS Code / 编辑器，或：

```powershell
$t = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
[IO.File]::WriteAllText($path, $t, (New-Object Text.UTF8Encoding($false)))
```

同理，**在 PowerShell 里 `Get-Content` 查看 UTF-8 文件会显示成乱码**，那是显示问题，文件本身可能是好的。要看真实内容用 `[IO.File]::ReadAllText(..., UTF8)`。

---

## 通知

### pushplus 返回 `code:905 未实名认证`

pushplus 新账号必须先在 <https://verify.pushplus.plus> 完成实名（微信内，姓名+身份证，秒过）才能发消息。token 本身没问题。

不想实名可以换：

- WxPusher（关注公众号即可）
- 企业微信群机器人（`wecom`，只需 webhook key）

### pushplus 返回 `code:903 无效的用户token`

token 抄错，或复制时带了空格。`notify.conf` 里 `TOKEN=` 后面直接跟 32 位字符串，不要引号。

### 通知发不出去但没报错

旧版 `notify.sh` 只要 curl 成功就报成功，忽略了服务商返回的错误码。现在按各家成功码判定：pushplus `"code":200`、serverchan `"code":0`、wxpusher `"code":1000`、wecom `"errcode":0`。

排查：`sh /data/monitor/notify.sh --test`，看 `notify.log` 里的 `resp=`。

---

## 概览 / 行为管理显示不对

> 完整复盘（五条根因 + A/B 实验 + 数据流）见 [VISITS.md](VISITS.md)。

### 「正在访问」永远只有 GitHub、Telegram 两三个

三个可能，按概率排：

1. **应用库没加载到** → 页面退化成显示裸域名，图标也缺。DevTools Network 里看 `/apps` 是不是 6–12 秒才超时；如果是，见下一节「首屏卡 6–12 秒」。
2. **数据源仍是 DNS 日志** → 榜单被 `6.ipw.cn` 这类探测域名刷满，真实访问挤不进前 200 条。确认 `curl 'http://IP:9002/cgi-bin/visits?k=<token>'` 返回 `{"ok":true,…}`。
3. **应用识别错用「首个命中」或归属规则不一致** → 共用域名（`qq.com`、`google.com`、`gtimg.cn`）归错。现在统一走 `app_domains.tsv`（优先级 + 最长后缀 + `drop` 摘除错位域）与 `libmatch.lua` / `apps.js` 同一套匹配器，`/cgi-bin/visits` 直接输出每行 `aid`。

### 首屏卡 6–12 秒、图标时有时无、数据是旧的

**根因**：跨源 + `Authorization` 头 → 触发 CORS 预检 OPTIONS → uhttpd 的 CGI 模式在 OPTIONS 后保留 keep-alive 连接却不再响应 → Chrome 把毒化连接留在池里继续派发 → 整个 origin 卡死。

**自查**：DevTools Network 筛 `OPTIONS`。有就是它。

**修法**（两处都要）：

- 前端：令牌走 `?k=<token>`，不带任何非安全列表头，不用 `cache:'no-store'`（见 `webui/src/cgi.js`）。
- 服务端：uhttpd 加 `-n 16 -N 256 -k 1`（见 `device/root/start.sh`）。

### 「活跃域名」里全是 ipw.cn / icanhazip / api.miwifi.com

家里有设备在跑 IPv6 DDNS 查询（检查公网 IP）或联网状态检测，几百次重复查询把真实访问挤掉了。现在这些域名被 `isBackground()` 识别并折叠成一行「另有系统自动流量 x MB（已隐藏）」。如果还有新的自动流量域名，往 `device/root/app_domains.tsv` 加一行 `@bg|域名`，并同步在 `webui/src/apps.js` 的 `BG` 数组里加上同名后缀（`libmatch.lua` 也会自动读取 `@bg`）。

### 状态条永远停在「数据加载中…」

`nowTick` 每 1 秒采样，`lastOk` 在请求返回后才写，`nowTick` 常比 `lastOk` 早几百毫秒 → 秒差算成负数。修法：负值一律钳到 0，见 `webui/src/pages/Overview.vue` 的 `staleSec`。

### 看板圆环显示「x 次访问」而不是流量

看板没请求过 `/visits`，`visitRows` 为空就走了 DNS 回退。确认 `loadVisitsRows()` 在看板里被调用，且模板按 `appTraffic.bytes` 切换单位与标签。

### 视频流量不计入「正在访问」

Clash 只代理 TCP，UDP / QUIC 不走它。部分 YouTube / 抖音走 QUIC，所以字节数偏低——这是数据源限制，不是 bug。2026-12-23 起 QUIC 由 `visits` 的 conntrack 兜底统计（见 [VISITS.md](VISITS.md) §7）。

### 「用户流量 Top8」明显偏小、和网关流量差很多

**根因（两层，2026-12-23 查清）**：

1. Clash/ShellCrash 把 `-o utun -j ACCEPT` 插在 `FORWARD` 最前、代理流量 REDIRECT 到本机 NAT——这两类流量根本不经过 `XQ_UP/XQ_DOWN` 链。
2. 更关键的是**小米原厂固件的硬件加速**（`qca_nss_sfe` / `qca_nss_ppe` / `ecm`）：已建立的转发流会被卸载到硬件，**绕过 netfilter**，`FORWARD` 链只数到慢路径首包。实测网关今日 4.87 GB 而 `XQ` 合计只有 84 MB（差 60 倍），把 XQ 顶到最前也解决不了。conntrack 的 `bytes` 计数器由内核 / ECM 同步，是唯一能覆盖全部流量的来源。

**修法**：设备流量改由 `ctmon.sh` 计量——每 3 秒遍历 `/proc/net/nf_conntrack`，按连接五元组算字节增量（`/tmp/ctmon/prev.tsv` 存上一轮快照），归属到设备（IPv4 取源地址；IPv6 经邻居表 MAC 映射回 IPv4），累计写到 `/tmp/ctmon/tot.tsv`，每 20 轮检查点到 `acct/ct_tot.tsv`。之后 `acct.sh` / `rate.sh` / `clients` / `flow` / `live` 全部改读 `tot.tsv`，不再碰 `XQ` 链；`acct6.sh` 已删除（IPv6 已并入 `ctmon.sh`）。`ctmon.sh` 由 `ensure.sh`、`acct.sh` 和 `*/5` cron 三重拉起（自带 pid 锁）。实测 ctmon 合计与 pppoe-wan 计数器 30 秒增量一致（差 ~1%，即路由器自身流量）。

**注意**：`ctmon.sh` 上线（2026-12-23 03:57）之前的当日数据无法追溯，当天的「今日流量」只含 03:57 之后的量；次日开始是完整全天。

### 「活跃终端 Top8」被 0 B/s 的设备占满，或出现重复设备 / 172.17.x / 192.0.0.x

- `clients` 只收 `192.168.x.x` 且 ARP `Flags=0x2`（完整）的条目，`0x0` 失败条目、docker 网段、局域网外地址不再出现。
- 同一个 MAC 在 dhcp.leases / ARP 里可能有多个 IP（跨 192.168.31 / 32 两段）：按 MAC 合并成一条，展示 IP 取「在线优先、今日流量大」，今日流量和速率也按 MAC 求和。
- 活跃榜按「当前速率优先、今日流量兜底」排序，0 B/s 且今日 0 流量的设备不进榜；Top8 同样过滤 0 流量设备。

### 「正在访问」标题数字和下面 chip 之和对不上 / 出现几十 MB 的假峰值

- 标题原来把被隐藏的后台流量也算进去，改成 `total - bgBytes`，和 chip 之和一致；后台流量单独一行写在脚注。
- QUIC 的键从 `IP|源端口` 改成 `IP|源端口|目的地址`：浏览器复用同一个本地 UDP 端口连不同服务器时，旧实现会拿新会话的小计数减旧会话的大计数，一次爆出 410 MB 假峰值（详见 [VISITS.md](VISITS.md) §7）。

---

## 2026-12-28 全架构代码审计修复记录

这一节来自一次对全部后端脚本（`/data/monitor/*.sh`、`www/cgi-bin/*`）、`crontab`、前端 Vue 页面与 `install.sh` 的逐行审计，每条都附了真机复现/验证结论。

### 1. `crontab` 有非法 `dow=7`，`crond` 启动解析报错退出，且无法自恢复

- **症状**：`/etc/crontabs/root` 第 32 行是 ShellCrash 写的 `0 0 * * 7 .../task.sh 113`（每周数据库更新）。手工跑 `crond -f` 立刻报 `crond: user root: parse error at 7`。
- **误区**：报错里的 `7` **不是文件第 7 行**，而是 crond 解析到的**第 7 条非注释任务**的序号。而且本机 BusyBox crond 启动解析要 ~15 秒，若你用 `timeout 1 crond -f` 或过早 `kill` 去二分定位，会误以为「只有第 1~10 行没问题，但注释掉第 7 行也没用」。正确做法是把文件拷进隔离目录 `-c /tmp/ct` 跑，给足超时或按非注释行二分。
- **更大的坑**：crond 一旦退出，`/etc/init.d/cron` 的 procd 实例**没配 `respawn`**，procd 不会拉起它；而 `ensure.sh` 本身是靠 cron 每 10 分钟跑的——crond 死了，`ensure.sh` 就再也跑不起来。此外本机 BusyBox crond **收到 `SIGHUP` 会直接退出**，旧版 `install.sh`/`uninstall.sh` 里的 `killall -HUP crond` 反而会杀掉定时任务。
- **修复**：
  - 现网 `/etc/crontabs/root` 里的 `7` 已改为 `0`（周日），重启 crond 后隔离测试解析通过（零 `parse error`）。
  - 新增 `/data/monitor/crond_guard.sh`：原子 `mkdir` 锁 + 30 秒节流 → 把 crontab 第 5 列 `7` 折为 `0` → 给 `/etc/init.d/cron` 补 `procd_set_param respawn 3600 5 0` → 需要时用 `/etc/init.d/cron restart` 重载（永不发 SIGHUP）。
  - 双通道触发：`ensure.sh` 每次强制调用；`cgi-auth.sh`（25 个 CGI 都会 source）在非 cron 通道兜底——即使 crond 死了，任何一次面板/CGI 访问都能在几秒内把它拉起来。`/etc` 是 ramfs，重启后由这两处自动补回 procd respawn。

### 2. BusyBox awk 三个隐蔽解析坑（全部实测复现）

1. **正则里写 `\000` 直接报 `awk: bad regex '[': Missing ']'`**：原 `clients` 的 `param()` 用 `gsub(/[\000-\037]/, "")` 去控制字符 → 每次 `param` 调用都输出空串 → `clients?action=policy|remark` 的 `action` 变成空串，静默掉进默认分支（返回终端列表 JSON 而不是执行操作，前端只看到「没反应」）。已改为 `gsub(/[[:cntrl:]]/)`。
2. **`变量 (三元表达式)` 被当成函数调用**：`apps` 列表里写 `doms = doms (m > 0 ? "," : "") ...`，BusyBox awk 把 `doms (` 解析成调用名为 `doms` 的用户函数 → `awk: cmd. line:...: Call to undefined function`，脚本只输出 `[]`，自检「行为 apps 缺少字段 id」失败。已改成 `if (m > 0) doms = doms ","` 普通分支拼接。
3. **函数体内复杂 `for` 循环 + `else if (ch ~ /[[:cntrl:]]/)` 紧贴反斜杠字面量**会触发 BusyBox awk 词法解析问题；统一改成简单的 `jesc(s)`（依次 `gsub` 去控制字符、转义 `\`、转义 `"`），在真机 1211 个应用上验证通过。
4. 同理 `policy.sh` 的 `hexify` 原先依赖 `chars` 字符串里写 `\x27` 和字符位置偏移算 ASCII，若 BusyBox awk 不把 `\x27` 当单字符就会整体错位。现改为显式十六进制查表，真机验证 `bilibili.com` → `0862696c6962696c6903636f6d` 字节精确。

### 3. 行为策略规则「只能生效第一次」

- **原因**：`policy.sh` 每次生成新链规则文件，开头写 `-N XQPOL` / `-N XQPDNS` 再交给 `iptables-restore`。`-N` 在链已存在时报 `iptables-restore: line 2 failed` **整批回滚**，而脚本把 stderr 重定向到了 `/dev/null`。结果第一次建的规则一直留在 iptables 里，后续改规则、删规则全都不生效。
- **修复**：改用声明式链头 `:XQPOL - [0:0]`、`:XQPDNS - [0:0]` + `-F XQPOL` + `-F XQPDNS`（链不存在才建、存在只清空重建，且 `-n` 不碰其它链）。
- **顺带修**：`policy` CGI `tr -cd 'A-Za-z0-9.,_-,'` 中 `_-,` 被 `tr` 当成字符区间，导致网站域名里的连字符 `-` 被吃掉（`example-audit.invalid` → `exampleaudit.invalid`），且 `apps` 过滤丢了含 `.` 和 `-` 的应用 ID（如 `cn.com...`）。现把 `-` 放在字符表末尾，并允许 `.`。
- **真机端到端验证**（全部通过 HTTP 走 uhttpd，非本地直接调）：保存策略 → `XQPDNS` 出现对应 hex 规则并挂进 `FORWARD`/`INPUT`；同一 id 修改域名 → `XQPDNS` 旧 hex 消失、新 hex 出现；删除策略 → 链清空、钩子摘除。`clients` 的定时断网策略（`XQPOL` DROP）也能随时间窗生效与清除。

### 4. 备注保存接口漏读 POST body / 备注双写库

- `remark` CGI 原先只在 `QUERY_STRING` 为空时才读 POST body。前端 `cgiFetch` 会把 `k`、`t` 放在 query 里，`mac` 和 `name_b64` 放在 body 里 → 每次保存备注都返回 `invalid mac`。
- 现改为同时读取 `$body` 与 `$QUERY_STRING`（body 优先），并统一写入 `remarks.tsv`（MAC 大写为键），兼容清理旧的 `remarks.conf` IP 备注。已用中文字符串做 base64 往返比对，字节完全一致（`EXACT MATCH = True`）。

### 5. 自定义应用库 `apps` / `appsearch` 的安全与格式 bug

- **`apps?action=del&id=user_*` 删掉全部自定义应用**：旧代码 `grep -v "^$id|"` 把用户传的 `id` 直接塞进正则，`user_*` 匹配所有以 `user` 开头的行。现改为白名单字符校验 + `awk -F'|' -v id="$id" '$1 != id'` 精确比较字段（不走正则）。
- **TSV/JSON 注入与格式污染**：`add` 原先只删 `"\\|`，用户域名里的空格、换行、引号、反斜杠会污染 TSV 与 JSON 输出。现对 `name/pkg/cat/domains` 分别做字符白名单清洗与 `urldecode`（带 hex 校验，非法 `%ZZ` 原样保留），`id` 加 `$$` 后缀防同秒冲突，列表输出用稳定的 `jesc` 转义所有字段。
- `appsearch` 的 `urldecode` 同样加 hex 校验（`%ZZ` 不再算成乱码字符）；`emit` 对 `pkg` 做白名单、对输出字段统一 JSON 转义；Play 搜索改 `curl -G --data-urlencode "q=$kwq"`（关键词含中文/空格/`&` 不再破坏 URL），代理端口匹配改为精确匹配监听 `:7890`（原先 `grep '7890'` 会匹配到 `17890` 或外网地址含 7890）。

### 6. Compose 前端「创建项目」100% 失败 + 越权/误删防护

- **原因**：`Compose.vue` 点创建发的是 `proj` 和 `yaml`，而后端 `compose` CGI 的 `create` 分支只读 `name` 和 `dir` → 永远返回 `invalid name`。即便绕过前端，`create` 的 `start` 为空时只写 yml 不启动容器。
- **修复**：前端发 `name` + `start: '1'`，后端 `name` 兼容回退读 `proj`，并对 `proj`/`name`/`dir` 做 URL 解码与严格白名单；禁止 `delete` 使用 `proj=.` 等边界值导致 `rm -rf "$ROOT/."` 误删目录。
- `up/down/restart/pull/save/create/delete` 强制要求 `POST`（原先 `GET` 也能触发删除项目）；前端对 `up/pull/restart/create` 的超时从 30s 放宽到 180s（拉镜像 30s 根本不够）。

### 7. CGI 请求体读取与 curl 细节

- 多个 CGI 用 `body=$(cat)` 无上限读 stdin（大 body 或慢连接可拖垮 uhttpd 的 16 个脚本槽位），且 `param()` 用 `s/.*$1=\([^&]*\).*/\1/p` 不锚定参数名（查 `id` 会匹配到 `pid=`、`grid=` 的值）。
- 已统一改为按 `CONTENT_LENGTH` 限长 `head -c` 读取 + `tr '&' '\n' | sed -n "s/^KEY=//p"` 锚定取值（涉及 `apps`、`appsearch`、`compose`、`console`、`clients`、`policy` 等）。`agh` / `aghs` 转发 AdGuard JSON 请求时给 `curl` 加上 `-g`（`--globoff`），防止 URL 中的 `{}`、`[]` 被 curl 当 glob 展开成多次请求。

### 8. 面板「立即完整备份并同步」与「测试微信通知」的状态误报

- **同步按钮提前结束 + 可能读到上次日志**：`POST ?action=nas` 原先在后台子 shell 里用 `>` 异步截断 `/tmp/nas-live.log`，而前端轮询判断结束的条件是日志里出现「备份完成」——但 `backup.sh` 打印「备份完成」时，后面的 NAS 上传（`nas_sync.sh`）**才刚开始**。
  - 修复：CGI 先同步截断并写入 `=== START ... ===` 再后台执行；后台结束后写入 `=== EXIT=退出码 ... ===`。`nasstatus` 接口新增 `running`（当前是否有 `backup.sh run` / `nas_sync.sh` 在跑）字段，日志读取扩到 60 行。
  - 前端 `syncNas` 改为等 `=== EXIT=` 标记（或 `running:false` 兜底），单次轮询失败只跳过本次不中断整轮，结束后同时刷新备份列表与 NAS 状态，并根据退出码给出明确的成功/失败原因。
- **「测试消息」失败时只显示 `未送达：""`**：CGI `action=notify` 返回的 `result` 是 JSON 字符串，前端 `testNotify` 却把它当对象读 `r.resp`，结果拼出空字符串。现已兼容字符串型 `result`（二次 `JSON.parse`），并正确从返回体里提取 `msg` 字段。

### 9. 前端自愈与脚本同步的边界

- `ensure.sh` 原先只在容器里**缺某个 JS 文件**时才 `docker cp`，导致改了 `monitor.js` 等注入脚本后容器里一直是旧内容。现改为一次性拉取容器内 10 个 JS 的 md5 与 `/data/monitor/` 本地逐个比对，不一致才拷贝。
- 前端自愈原先 `static/v2/index.html` 匹配、`static/index.html` 过时也会被当成正常（只检查 `$want` 在拼接的 md5 字符串里出现一次）。现改为两个文件的 md5 都与基准一致（计数等于 2）且 bundle 文件存在才跳过，否则经 `v2.tmp` 原子切换并同步 `assets/`。
- 旧版遗留脚本 `sider.js` 在 `/data/monitor` 是孤儿文件（没有被任何页面引用），已从仓库 `device/root/` 与 `ensure.sh` 同步列表中移除，避免误注入改变菜单结构。
- 顺带精简了 `ensure.sh` 重复出现的磁盘/软链/备份/NAS 守门代码块（原先容器在线和离线各有一份维护困难且重复执行），统一到函数 `run_storage_and_backup_guards()` 并在两条路径上各执行一次。

### 10. 备份与恢复脚本 `backup.sh` / `backup_restore.sh` 的连锁隐患

审计时发现 `backup_restore.sh` 重建容器与恢复数据有多处会在真恢复时咬人的 bug（已一并修复）：

- **容器 `run-*.sh` 端口参数写成字面量 `$p`**：原 `ports` 的 Go template 写成 `{{.HostPort}}:$p`（在 `{{range}}` 外没加 `$` 变量绑定），生成出来是 `-p 9001:$p -p 7890:$p`，`sh` 执行时 `$p` 为空展开成 `-p 9001:` 导致 `docker run` 直接失败。现改为 `{{range $p, $v := .HostConfig.PortBindings}}{{range $v}}{{.HostPort}}:{{$p}}` 并逐行 `read`、去 `/tcp|/udp` 后缀、`host` 网络模式不输出 `-p`、`-v` 和 `-e` 做 shell 转义；同时生成 `network`、`privileged`，恢复端兼容修复旧备份里的 `:$p` 与缺失 `--network`。
- **`docker load` 把整包镜像解进 `/tmp`（tmpfs 内存盘）**：原代码把整个 `p-images.tar.gz`（85 MB 压缩，展开数百 MB）一次性解到 `/tmp`，本机可用内存只有 ~180 MB，恢复过程极易触发 OOM 杀掉 Docker。现改为在 U 盘 `$USB/backups/.restore-img.$$` 里**每次只展开一个 `.tar` → `docker load` → 立即删除**。
- **空间预估只看 `free` 不看可复用的现有占用，且压缩包×2 误差大**：原逻辑 `free < need` 直接拒绝恢复——而在原机恢复时 `/data` 已有十几 MB 同名文件会被覆盖替换、释放空间。现改为 `raw_kb`（源机 `/data` 实测 `du` 占用， `--skip-data` 时扣掉 `ud_kb`）或按落盘组真实未压缩字节和计算 `need`，可用容量按 `free + existing` 判断，并设总容量上限检查。
- **恢复前快照文件名精度到分钟**：`pre-YYYYmmdd-HHMM.tar.gz` 一分钟内做两次恢复会互相覆盖，现精确到秒并只保留最近 3 份；`p-etcext` 解包时**不再整文件覆盖 `etc/crontabs`**（原先会先用备份里的旧 crontab 覆盖当前机器全部定时任务，再合并，且整文件解包报错被当 warn 忽略），统一交给 `merge_cron` 按行合并并校验前 5 列时间字段合法（顺带拦截 `dow=7` 以外的坏行）。`init.sh` 等脚本恢复后强制 `chmod 700/+x`（否则 cron 每 5 分钟 Permission denied）。
- **并发与结果隐瞒**：`--apply` 加 `flock` 互斥防两次恢复同时覆盖 `/data`；关键解包失败、在线自检（`:9002` 与 `:9001` 非 200）不再只打印 warn 后报「完成」，而是累计 `apply_bad` 并以非零退出码明确报失败；`meta.raw_kb` 用 `awk '{print $1+0}'` 防 `du` 输出含空格时 `cut` 错位；同一分钟连续两次备份自动加 `-2` 后缀避免目录重名互写，`latest` 软链只在校验全过时才切换（失败保留上一份好备份）。

### 验证结论（2026-12-28 真机）

- 设备侧 `selftest.sh`：**54/54，通过率 100%**（修复过程中曾因 `apps` 输出 `[]` 短暂掉到 53/54，修好后回到 100%）。
- 新前端 bundle `index-CiLjJjRQ.js`（240,974 B）与 `index-B3DgKHHv.css` 已部署到 `/data/monitor/v2` 与容器 `static`/`static/v2`；三处 `index.html` md5 一致（`6c00632e1875eb0b97aab991dc5418e5`），公网侧 HTTP 200 拉取正常。
- 所有被测配置与测试策略/备注均已清理复原（`custom-apps.tsv` 行数不变、`policies.tsv` 回到测试前状态、`XQPOL/XQPDNS` 规则清空且钩子摘除）。

---

## 特征库分类与图标错配（为什么前两次修了还会复发）

### 前两次没根治的真正原因

前两次只改了「映射表」或「批量重抓一遍图标」，但**污染源每天还在跑**，且有四个结构性 bug：

1. **每天定时往库里倒脏分类（头号元凶）**
   - `20 4 yyb_crawl.sh`：抓种子应用的「相似推荐列表」，**把推荐应用直接塞进种子应用的分类**（例如游戏推荐列表里混进聊天 App，它就被写进 `apps.tsv` 并标成「游戏」或「工具」）。
   - `40 4 icon_audit.sh` + `ensure.sh` 里的图标兜底：按**名称搜索**应用宝/应用市场，**拿第一条结果的图标**——而搜索结果第一条是推广位广告或名字相近的别的 App！于是「元宝」配了别的图标、「知到」配了别的图标。
   - `recat.sh custom`（每天 05:40）：只校准 `custom-apps.tsv`，对占大头的 `apps.tsv` 完全不管。
2. **同一个 App 同时存在两张卡片，各配一套分类和图标**
   - `apps.tsv`（早期爬虫灌的 1091 行）和 `custom-apps.tsv`（用户手动导入的 120 行）里**同一个包名出现两次**（例如火影忍者在 `apps.tsv` 里是 `com.tencent.KiHan | 工具/聊天`，在 `custom-apps.tsv` 里是 `user_com.tencent.KiHan | 游戏`）。
   - 旧 `/cgi-bin/apps` **直接拼接两个文件、不按包名去重**，页面自然同一个 App 出现两个不同分类、两个不同图标。
3. **`v001~v129` 行是「名称 / 包名 / 域名」三列错位的坏数据**
   - 例：`v011` 名字写「人人视频」，`pkg` 却是 `com.taqingshe.app`，域名却是 `docs.qq.com`；`v065` YouTube 挂了 iOS 包名 `com.google.ios.youtube`；`v026` 挂着个人 GitHub Pages 域名 `tottixc912.github.io`。
   - 旧 `ensure.sh` 还有一条「`v*` 开头的 id 全部强制刷成视频图标」的规则，把这些错配图标一遍又一遍地盖上去。而且这 23 个错误域名会参与「正在访问」识别——用户访问 `docs.qq.com` 被认成「人人视频」。
4. **商店字段本身有坑**
   - 应用宝 `cate_name_new` 是展位粗分类：微信读书是 `音乐`、知到是 `生活`/`教育`、腾讯元宝是 `工具`、微信是 `社交`。
   - 应用宝 `tags` 字段混排中文逗号/顿号，老脚本先按分隔符切成标签再取第一个标签去映射，导致「AI聊天对话」被切碎后没匹配到 AI，落进「工具」。
   - 老 Play 商店搜索接口**根本不解析分类**，统一把结果写成 `cat="工具"`、图标留空。

### 本次根治方案（2026-12-28）

| 层面 | 改动 |
| --- | --- |
| 切断污染源 | 从 crontab 删除 `yyb_crawl.sh`、`icon_audit.sh`、`audit_cats.sh`、`recat.sh custom`；`ensure.sh` 删除「`v*` 强制覆盖图标」规则，只给缺图标的补图且同样走精确包名核对。定时任务只剩每天 `05:30 recat.sh all 120`（按包名校准分类，限量 120 项/天）。 |
| 清洗存量脏数据 | 新增 `libcurate.sh`（一次性、幂等、先备份到 U 盘再写回，含 `<100 行中止写回` 保险）：`apps.tsv` 只保留有真实业务域名的规则并剔除垃圾域名，从错位的 `v*` 行里抢救出 15 个真实站点（映客/他趣/六间房/YouTube/Vimeo/梨视频/猫耳FM/小影/Vidio/TVB/糖豆/埋堆堆/开眼/红果短剧/美食杰，各自修正为真实安卓包名或正确域名）；`custom-apps.tsv` 与 `apps.tsv` 按包名去重。清理结果：**216 条域名规则 + 120 条自定义应用 = 336 项，零 `v*` 脏 id**。 |
| 不再一 App 两卡 | `/cgi-bin/apps` 输出时按 `tolower(pkg)`（无包名按 `id`）合并：重复条目只保留一张卡，`domains` 取并集。 |
| 分类精确判定 | 新增 `libmeta.lua`：`mapcat(is_game, cate, tags, name, pkg)` ①先查精确包名映射表 `KNOWN_PKG` → ②`is_game` → ③在**未切分**的原始 `tags` 字符串和名称里匹配 AI/教育/阅读/网盘等关键词 → ④映射官方 `cate_name_new`。`recat.sh` 每天按包名重算两张表的分类，`lib_overrides.tsv` 记录的人工指定分类永不覆盖。 |
| 图标精确核对 | 新增 `appmeta.sh`（精确包名查应用宝详情页 → 失败回退 Google Play → 再回退 iTunes）与 `ifetch.sh` / `iconfix.sh`：**返回的包名必须等于请求的包名**才采用；新图标必须通过 PNG/JPEG/WebP 魔数校验且大小 ≥800 B，**原子替换**成功才更新 `icons_src.tsv`，任何一步失败保留旧图；`manual` 来源的图标永不自动覆盖。 |
| 页面可自助纠错 | 行为管理 → 特征库页新增：分类筛选条、每张卡片分类下拉框（改完写入 `lib_overrides.tsv` 永久锁定）、单卡「重拉图」按钮、「按包名全量核对图标」后台进度条，并在 `/cgi-bin/selftest.sh` 增加第 55 项「特征库 完整性」自检（检查分类合法、无 `vNNN` 残留、无已禁用的爬虫 cron），同时把 `data icons` 改为真实图标覆盖率。 |

### 手工回滚 / 重新整理命令

```sh
# 手工改过的分类存在 /data/monitor/lib_overrides.tsv（格式：id<TAB>pkg<TAB>cat）
# 想取消某条人工锁定，删掉对应行即可：
sed -i '\|user_com.tencent.hunyuan.app.chat|d' /data/monitor/lib_overrides.tsv

# 手动触发一次小批量分类校准（不会动图标）：
sh /data/monitor/recat.sh all 50

# 后台按包名全量重核图标（有进度文件 /data/monitor/iconfix/progress.json，可安全重入）：
( sh /data/monitor/iconfix.sh --restart >/dev/null 2>&1; sh /data/monitor/iconfix.sh --all >/dev/null 2>&1 & )

# 前次清洗前的原始表和脚本完整备份在：
#   /mnt/usb-*/backups/lib-clean-<时间戳>/
#   /mnt/usb-*/backups/scripts-before-libfix-<时间戳>/
#   /mnt/usb-*/backups/icons-pre-verify-<时间戳>.tar.gz
```

---

## 14. 搜刮商店只有 40 条 / 已收录卡片难跳过 / 多张卡片显示「部落冲突」图标（2026-12-29）

### 症状
1. 行为管理 → 特征库 → 搜刮商店应用，选「应用宝 → 热门应用」点搜索只出约 40 条；大量结果右上角显示「已收录」，要一个个挑，体验别扭。
2. 人民网、cnBeta、天涯社区、ChatGPT、Claude、Gemini、Google 同步、堡垒之夜、App Store、vivo 商店、拉勾等卡片，界面全部显示成「部落冲突」图标。

### 根因与验证
- **只有 40 条**：旧 `appsearch` 空关键词只拉 `https://sj.qq.com/popular-app-list` 与 `recommend-list` 两页（各约 20 条）且写死 `FNR<=60`。
- **「部落冲突」串图实际是浏览器缓存 + 空图标识**：清洗替换旧错误图标后，`/icons/<id>.png` URL 不变，`uhttpd` 对静态图片带缓存头，浏览器继续用内存/磁盘里早先那张错图；同时旧 `apps_list.lua` 不看 PNG 文件在不在都输出 `icon=id`，文件缺失时 `<img>` 失败后元素样式残留。用 md5 与 16×16 像素相关矩阵拉全库比对验证：当时服务器上**只有 `coc.png` 一个文件是部落冲突图（31268 B, md5 `c9c0a9a0…`）**，其余被点名的卡片在盘上已是各自官方图或已无图。

### 根治方案
- **多源搜刮 `yyb_sweep.sh` + `yyb_parse.lua`**：并发抓取排行榜页、20 个应用分类页、游戏分类页与 46 个高频领域词搜索（每页 JSON 先用 `yyb_parse.lua` 剥掉超长 base64 `report_info` 再按条目截段，避免 `cate_name_new` 丢失或把导航 `category_name` 错当应用分类）。实测：
  - `list=hot`（`limit` 默认 5000）：返回全池约 **2103** 个去重手机包（排除 `qqdownloader` 与 `com.tencent.pcgame.*` PC 包），约 **15 s**；其中约 190 个已收录会被**默认「隐藏已收录」**自动过滤，直接展示约 **1910** 个可勾选新应用（100 个/页分页）。
  - `list=top`（热门精选）：核心榜单约 **326** 个，约 **2–3 s**。
  - `kw`：支持空格分隔多个关键词。
- **导入零阻塞**：`import` 单次 awk 解析 + `mkdir` 锁原子写 `custom-apps.tsv`（自动补 `app_domains.tsv` 域名特征到第 5 列）后**立刻返回**（约 0.2 s，`added`/`skipped` 幂等）。图标写进 `/tmp/appimp_queue.tsv` 由**单个后台工人**先按精确包名 `ifetch.sh` 拉、失败再退商店直给图 URL（过 `imgcheck` ≥40 B + 占位图 md5 黑名单）；前端把已导入项立即标 `have=yes` 隐藏，并每 4 秒轮询刷新列表让图标自动长出来。
- **图标显示与缓存刷新**：`apps_list.lua` 仅在对应 PNG 存在且 >200 B 时下发 `icon=<id>`（否则 `icon=""` 让前端画首字圆标），`cgi-bin/apps` 额外下发版本字段 `iv`（含 `.icons_seq` 计数与目录 mtime，图标变动时递增）；前端所有卡片图 URL 一律 `iconUrlOf` 拼 `?v=<iv>`，图片加载失败只记入响应式 `badIcons` 映射（不改 DOM `display:none`），换图后 URL 变化立即自动恢复。

## 15. 终端断网 / 限速：规则写了却不生效（2026-12-29）

### 症状
- 给某台终端设了限速或「一键断网」，面板显示成功，但设备实际照常满速上网。

### 根因
- 小米原厂固件开了 NSS 硬件转发加速（`qca_nss_sfe` / `qca_nss_ppe` / `ecm`）。已建立的转发流被卸到 NSS，根本不经过 netfilter 的 `FORWARD` 链，`iptables` 计数与 `tc` 限速都看/拦不到；Clash 的 REDIRECT 也在本机 `INPUT` 路径上终结，只封 `FORWARD` 拦不住走 Clash 的设备。

### 根治方案
- 后端引擎 `device/root/termctl.sh`：
  - 下行：`br-lan` / `br-miot` 上挂 HTB（句柄 `1:` / `2:`），按目的 IP 分类限速。
  - 上行：`XQOS_IN` 链配合 `hashlimit`，挂在 `FORWARD` 与 `INPUT`；同时用 `SKIP_HWNAT4QOS` 标记把被限速终端的流排除出 NSS 硬件加速，保证进入 `tc`。
  - 断网：`XQBLK` 链同时封 `FORWARD` 与 `INPUT`（覆盖 Clash 本地转发）。
  - 持久配置在 `/data/monitor/qos.conf`、`qos_preset.conf`、`blocked_clients`；`termctl.sh guard` 每 10 分钟由 cron 拉起校验，`apply` 可手工重放规则。
- 接口 `device/www/cgi-bin/qos` 与前端「行为管理 → 终端」的「断网 / 一键限速 / 自定义限速 / 智能限速 / 清除」按钮对接。
- 实测（192.168.31.238，限 2560/10240 Kbps）：下行 1.26 MB/s、上行 330 KB/s；清除后恢复 46.7 MB/s。

## 16. Google Play 搜刮 / 大图批次：卡死、OOM 与误删工作目录（2026-12-29）

### 症状
- `play_sweep.sh` 跑起来没多久被杀（Killed），或搜刮中途报找不到临时目录；`appsearch` 一次全量返回很慢。
- 日志显示 `play_sweep.sh: line ...: can't cd` 之类，随后批次计数全空。

### 根因
- BusyBox ash 的 `trap ... EXIT` 会被 `$(...)` 子 shell 与后台子 shell 继承：父脚本删除临时目录时，后台子进程也会再次触发，导致工作目录（缓存/中间文件）被提前删掉，批次循环变量失效。
- 一次并发 200 个 `curl` 下载 Play 列表/详情，把路由内存打爆（OOM）。

### 根治方案
- **禁止 `trap ... EXIT`**：只用 `trap ... INT TERM HUP` + 显式 `exit 1`，并在脚本末尾显式清理临时目录。
- 预先把查询按每 8 个 URL 切批，每批 `wait` 后用单次 Lua 解析，避免大批量并发 curl；结果缓存 `/tmp/.play_sweep_cache_*.tsv`（20 分钟过期，过期自动重跑）。
- `play_parse.lua` 解析 Play 搜索页（zh_CN），列表页从 `<a href="/store/apps/details?id=...">` 取包名、标题、图标 URL；名称去掉前缀 `Icon image `。
- 搜刮入口：`device/www/cgi-bin/appsearch`（`src=play` 支持 `list=hot` 全量约 2357 个、`list=top` 精选约 309 个、`kw` 关键词；`limit` 上限 5000），`device/root/play_sweep.sh` 可独立运行（`top` 实测约 36 s，`hot` 约 75–196 s）。
