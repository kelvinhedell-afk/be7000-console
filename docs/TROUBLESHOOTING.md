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
3. **应用识别用了「首个命中」而不是最长后缀** → 共用域名（`qq.com`、`google.com`、`gtimg.cn`）归错。检查是否已改用 `webui/src/apps.js` 的 `appOfHost`。

### 首屏卡 6–12 秒、图标时有时无、数据是旧的

**根因**：跨源 + `Authorization` 头 → 触发 CORS 预检 OPTIONS → uhttpd 的 CGI 模式在 OPTIONS 后保留 keep-alive 连接却不再响应 → Chrome 把毒化连接留在池里继续派发 → 整个 origin 卡死。

**自查**：DevTools Network 筛 `OPTIONS`。有就是它。

**修法**（两处都要）：

- 前端：令牌走 `?k=<token>`，不带任何非安全列表头，不用 `cache:'no-store'`（见 `webui/src/cgi.js`）。
- 服务端：uhttpd 加 `-n 16 -N 256 -k 1`（见 `device/root/start.sh`）。

### 「活跃域名」里全是 ipw.cn / icanhazip / api.miwifi.com

家里有设备在跑 IPv6 DDNS 探测或联网检测，几百次心跳把真实访问挤掉了。现在这些域名被 `isBackground()` 识别并折叠成一行「另有后台流量 x MB（已隐藏）」。如果还有新的噪声域名，往 `webui/src/apps.js` 的 `isBackground` 里加一条。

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
