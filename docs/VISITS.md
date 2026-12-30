# 「正在访问」不对、首屏卡 6–12 秒 —— 复盘与实现

> 这是一次**看起来是 UI 问题、其实是数据源问题**的排查记录。如果你的面板出现下面任意一条，直接跳到对应小节：
>
> - 「正在访问」长期只有 GitHub / Telegram 两三个应用，或者永远显示裸域名
> - 「活跃域名」里全是 `6.ipw.cn`、`ipv6.icanhazip.com`、`ipify.org`、`api.miwifi.com` 这类域名
> - 首屏偶尔能出数据、随后整页 6–12 秒转圈；应用图标时有时无
> - 顶部状态条一直显示「数据加载中…」

相关代码：
| 文件 | 作用 |
| --- | --- |
| [`device/www/cgi-bin/visits`](../device/www/cgi-bin/visits) | 新数据源：解析 Clash 真实连接，累加字节，输出 `src/host/bytes` |
| [`webui/src/apps.js`](../webui/src/apps.js) | 应用识别：最长后缀匹配、后台探测识别、注册域、字节格式化 |
| [`webui/src/cgi.js`](../webui/src/cgi.js) | CGI 访问层：令牌走 `?k=`，**不带任何非安全列表头**（消除 CORS 预检） |
| [`webui/src/pages/Overview.vue`](../webui/src/pages/Overview.vue) | 「正在访问 / 活跃域名」按真实流量渲染 |
| [`webui/src/pages/Behavior.vue`](../webui/src/pages/Behavior.vue) | 终端按字节、上网记录带应用列、看板按流量 |
| [`device/root/start.sh`](../device/root/start.sh) | uhttpd 参数：`-t 600 -n 16 -N 256 -k 1` |

---

## 0 2026-12-28 重大升级：特征库「域名优先」，三端同源

> 核心要求：**特征码库不只匹配手机应用包名，更要匹配域名**——因为应用访问分布和概览「正在访问」真正拿到的是连接域名与目标 IP，不是包名。

### 0.1 单一事实源 `app_domains.tsv` + 匹配引擎 `libmatch.lua`

| 文件 | 角色 |
| --- | --- |
| [`device/root/app_domains.tsv`](../device/root/app_domains.tsv) | **域名规则单一事实源**：`@app` 定义网络/云服务专用卡（`svc_mijia`、`svc_apple`、`svc_tencentdocs`、`svc_wemeet`、`svc_dnspod` 等 24+ 张），`appId|suffix/exact|域名|优先级` 精确到子域名归属，`appId|drop|域名` 摘除错位域名（如把 `docs.qq.com` 从微信摘掉归给腾讯文档），`@bg|域名` 定义后台心跳/探测/更新噪声，`appId|cidr|网段|优先级` 纯 IP 兜底 |
| [`device/root/libmatch.lua`](../device/root/libmatch.lua) | 设备端唯一匹配器（Lua）：`match_host` / `match_ip` / `is_bg` / `cipForHost`（代表域名）/ `is_bg` 优先于业务归属 |
| [`webui/src/apps.js`](../webui/src/apps.js) | 前端匹配器（JS）：同一套 `suffix`/`exact`/`drop`/`prio`/`bg` 语义，最长后缀优先 + 优先级 + 具体度决胜，与 Lua 版逐样本对拍 |
| [`device/root/apps_list.lua`](../device/root/apps_list.lua) | `/cgi-bin/apps` 的数据组装器：合并 `apps.tsv`、`custom-apps.tsv` 和 `app_domains.tsv` 的 `@app` 服务卡，输出统一 `domains` + `drop` 列表；服务卡只有真实抓到专属图标才填 `icon`（否则留空显示首字圆标，绝不借别家图标） |
| [`device/root/domain_rules_sync.sh`](../device/root/domain_rules_sync.sh) | 把 `app_domains.tsv` 的规则反向同步进 `apps.tsv`/`custom-apps.tsv` 第 5 列 `domains`（幂等，按 md5 只在变化时原子替换）。在 `ensure.sh`（每 10 分钟）、`install.sh` 以及「增/删应用、改自定义域名」CGI 中自动调用。这样 **policy.sh（按应用拉黑）和流量账本也拿到完整域名集** |
| [`device/root/visit_collect.lua`](../device/root/visit_collect.lua) | 连接层归因采集：Clash 会话 + `/proc/net/nf_conntrack` + AdGuard DNS 反查三源融合，输出 `rows` 第 6 列直接带 `aid`（应用/服务 id），前端不用再猜 |

### 0.2 归因链路（一个连接怎么认出来是哪个服务）

```
Clash /connections (host, sniffHost, destinationIP, bytes) + conntrack (src, sport, dst, dport, bytes)
  ① 客户端归一 normClient：读 /proc/net/arp 与 ip -6 neigh，把手机的 IPv6 源地址归一到该设备的 IPv4
     （否则手机 DNS 查在 IPv4 上、连接走 IPv6，永远对不上号，还被拆成两台终端）
  ② 目标域名解析：
     a) Clash m.host / m.sniffHost 非空 -> 直接用它，并顺手「学习」(客户端IP, 目标IP) -> 域名（写 clash_ip.tsv 保留 30 分钟）
     b) 域名空 -> 查 (客户端IP, 目标IP) 学习表 -> 再查 AdGuard DNS (客户端IP, 目标IP) 表 -> 再查 目标IP->域名 表（含 fake-ip 198.18.x）
     c) 仍空（纯 IP 流量）-> lm.match_ip 按 CIDR 规则匹配公共 DNS/云服务网段，命中则填 aid 和代表域名
  ③ 后台噪声分流 lm.is_bg：
     - ctx.bg 后缀优先判断（不能被 apple.com 之类宽规则抢走 push.apple.com）
     - 无 '.' 的裸主机名（mDNS/NetBIOS 广播如 home）直接算后台
- 命中的字节计入 bgRows / bgBytes，概览底部显示「后台流量 X（推送保活 / 自动更新 / 时间同步 / 联网检测 / 证书校验 / 统计上报等系统自动流量，已单独统计）」
  ④ 业务归属 aid = lm.match_host(ctx, host)（最长后缀 + 最高优先级 + drop 排除）
  ⑤ 滑动窗口（默认 600 秒）合并 agg_ct.tsv：旧记录重过一遍 is_bg，规则一改立即生效，不会把误判留满 10 分钟
```

### 0.3 实测效果与一致性验证

- **前后端一致性对拍**：在设备上用 `libmatch.lua` 判定 1777 个样本（真实域名 + `www.`/`a.b.` 变体、CIDR 内/外 IP、后台域名），拉回本地用 `webui/src/apps.js` 逐条判定——**1777/1777 完全一致，0 差异**，20 项语义断言 0 失败。
- **真机 HTTP 实测 `/cgi-bin/visits`**（25 条活跃访问行）：**25/25 全部命中具体应用/服务（100% 字节归因）**，后台流量单独归入 `bgRows`。实测识别出：本机电脑在跑 Kimi、DeepSeek、npm 软件源、GitHub、Microsoft；NAS 在跑 115 网盘、Cloudflare；另一台手机在跑高德地图、OPPO/一加系统服务；IoT 设备在跑米家 IoT 平台；远程控制机在跑向日葵——每一类都落到了对应的具体 IP 客户端上。

### 0.4 本轮揪出的两个隐藏致命 bug

1. **Lua `string.find` 的 plain 模式写了 `host:find('%.', pos, true)`**：`plain=true` 下 `'%.%'` 是字面百分号加点，永远找不到！导致 `match_host` 和 `is_bg` 的「逐级剥标签」循环只跑第一轮就退出——**所有二级以下子域名（`harness.deepseek.com`、`dldir1.qq.com` 等）和后台子域名全部匹配不到**。已改为 `host:find('.', pos, true)`（共 3 处）。
2. **`visit_collect.lua` 里调了不存在的 `os.getpid()`**，每次原子写临时文件都崩；且原 CGI 把 stderr 全部丢 `/dev/null` 一直没暴露。已改用表地址十六进制串生成唯一临时文件名，并把采集错误落盘到 `/tmp/visits/err.log`、`err_dns.log` 便于排障。

---

## 1 症状与判定

| 现象 | 说明 |
| --- | --- |
| 只有 2–3 个应用，或全是裸域名 | 数据源是 **AdGuard DNS 日志**，不是真实访问；且应用库没加载成功 |
| 榜单被 `*.ipw.cn` / `icanhazip` / `ipify` / `api.miwifi.com` 刷屏 | 家里某台 NAS 在跑 IPv6 DDNS 探测，几百次心跳把真实访问挤出前 200 条 |
| 6–12 秒卡死、时好时坏 | **跨源 + 自定义请求头 = CORS 预检**，而预检会毒化 uhttpd 的 keep-alive 连接池（见第 6 节） |
| 状态条永远「数据加载中…」 | `nowTick` 比 `lastOk` 早几百毫秒 → 秒差算成负数 |

---

## 2 五条根因（全部实测确认）

| # | 根因 | 当时的证据 |
| --- | --- | --- |
| 1 | **数据源错**：取 AdGuard 的 DNS 查询日志当「访问记录」 | 2000 条日志里飞牛 NAS 一台占 1585 条 = **79%**，全是 IPv6 DDNS 探测 |
| 2 | **噪声淹没**：探测域名把真实访问挤出榜单 | 域名 top：`6.ipw.cn` 348 次、`api.miwifi.com` 220、`ipv6.icanhazip.com` 174… |
| 3 | **应用归属错**：按应用数组顺序取**首个**命中，没有最长后缀优先 | 28 个域名被多个应用共用（`qq.com`、`google.com`、`gtimg.cn`…）→ 归属只是数组顺序的偶然产物 |
| 4 | **覆盖率仅 36%**：649 个应用里只有 231 个带 `domains` | 其余 418 个应用**永远识别不出来** |
| 5 | **排序维度错**：按 DNS 出现次数排，不是按真实流量 | 一次 100 KB 与一次 1 MB 的请求算一样重，浏览器心跳轻松排第一 |

> 一句话教训：**DNS 日志看到的是「解析了什么」，不是「用了什么、用了多少」。** 要回答「谁在用什么应用」，必须看连接层的真实字节。

---

## 3 新数据源：`/cgi-bin/visits`

Clash（mihomo）的 `http://127.0.0.1:9999/connections` 里，每条连接都带：

| 字段 | 含义 |
| --- | --- |
| `metadata.sourceIP` | 谁（内网 IP） |
| `metadata.host` / `sniffHost` | 访问哪个域名（SNI） |
| `upload` / `download` | 真实字节数 |

难点：`/connections` **只列当前打开的连接**，短连接几秒就消失，所以必须**轮询累加**。

### 3.1 数据流

```
curl -m 4 127.0.0.1:9999/connections
  -> awk 按 "id":" 切分，取 sourceIP / host / sniffHost / upload / download
  -> /proc/net/arp + ip -6 neigh 建 IP -> MAC（IPv6 源地址也能折成 MAC）
  -> 与 /tmp/visits/agg.tsv（src|host -> bytes,last,n）增量合并
       同一连接 id 只累加「本次字节 - 上次字节」，新 id 累加全量
  -> 600 秒滑动窗口过期
  -> 输出 {"ok":true,"ts":…,"win":600,"live":…,"rows":[["<src>","<host>",bytes,last,n],…]}
```

`rows` 最多 400 条，`live` 是当前活跃连接数。鉴权与其它 CGI 一致：`Authorization` 头或 `?k=<token>` 都行，结果缓存 300 秒到 `/tmp/xq_live.auth`。

### 3.2 为什么按 MAC 而不是 IP

路由器重启、DHCP 续租后 IP 会变；按 MAC 归并才能让「这台手机」的历史连续。IPv6 下的邻居表要用 `ip -6 neigh`（格式 `addr lladdr mac STATE`，**没有 dev 字段**）。

### 3.3 BusyBox 三个坑（写这个脚本时会撞上）

1. `sort -k3,3 -nr` 与 `%012d` + `sort -nr` **都不生效**（BusyBox 版本差异，静默按字典序）→ 排序必须在 `awk` 里自己写选择排序。
2. `ip -6 neigh` 没有 dev 字段；`ip6tables -L -v -x -n` 的 IPv6 行比 IPv4 少 opt 列，`source` 在**第 7 列**（IPv4 是第 8 列）。
3. 分发/推包脚本必须**每次从源文件重新生成分片**，否则推的是旧版本 —— 曾因此误判「排序代码失效」。

### 3.4 性能

实测 **0.04–0.07 秒**返回、300–900 字节、`live` 4–31 条。原因是它只读一个 JSON + 两个 TSV，不做任何跨网络查询。

---

## 4 前端识别层 `webui/src/apps.js`

原来是每个页面各写一份错逻辑（三处重复），收敛成单一实现：

| 导出 | 作用 |
| --- | --- |
| `isBackground(host)` | 后台探测 / 心跳域名判定：`ipw.cn`、`icanhazip`、`ipify`、`ident.me`、`miwifi`、`mi.com`、`fnnas`、`zhenyunpan`、`argotunnel`、`npmjs`、`pypi`、`push.apple.com`、`fcm` … + 正则 + 纯 IP 直判 |
| `etld(host)` | 取注册域，含 `com.cn`、`co.uk` 这类多段后缀 |
| `buildAppIndex(apps)` | 建「域名 → 应用」索引 |
| `appOfHost(index, host)` | **最长后缀优先**：从完整域名开始逐个剥标签匹配，修掉「首个命中」 |
| `fmtBytes(n)` | 人类可读字节 |
| `loadAppCache` / `saveAppCache` | 应用库落 `localStorage('sd_apps_cache')`，冷启动不空白、不闪 |

匹配示例：`api.github.com` → 先试 `api.github.com`，再 `github.com` → 命中 **GitHub**；不会被 `github.io` 之类的先入者抢走。

---

## 5 页面口径

### 5.1 概览

- 「正在访问」= **chip**（应用图标/首字母方块 + 名称 + 真实流量），按字节排序，标题右侧显示「近 10 分钟 · 29.1 MB」。
- 底部单独一行：「另有后台流量 28.4 MB（系统心跳 / 联网探测 / 自动更新，已隐藏）」——把 NAS 探测从视觉里摘掉，但**不隐瞒**。
- 「活跃域名」每行：域名 + 流量 + 应用名（或「未识别应用」）+ **归属设备名**。
- 5 秒轮询 `/visits`，用独立的 4 秒锁，与 activity / apps 互不阻塞。

实测渲染：

```
正在访问  近 10 分钟 · 29.1 MB
  Google Drive 205 KB | GitHub 184 KB | Chrome 176 KB | google.com.hk 125 KB | bing.com 18 KB

活跃域名
  www.google.com            176 KB   Chrome · Kelvinhe
  github.githubassets.com   161 KB   GitHub · Kelvinhe
  www.googleapis.com        122 KB   Google Drive · Kelvinhe
  api.github.com             14 KB   GitHub · Kelvinhe
```

### 5.2 行为管理

- 终端应用 chip 改为**按真实字节**（原来按 DNS 次数），手机卡片补上流量。
- 上网记录新增「应用」列；「设备」列从裸 IP 改为设备名；默认**隐藏后台探测**，带开关与「共 53 条（另有 347 条后台探测已隐藏）」。
- 看板「应用访问分布」改为按流量：圆环从「14 次访问」变成「1.1 MB 流量」，活跃应用 3 款 → 7 款。拿不到 visits 时才回退 DNS 次数，标签也会在「流量 / 次访问」之间切换。

---

## 6 更严重的那条：跨源 + 自定义头 = 预检，而预检毒化 keep-alive

面板在 `:9001`，CGI 在 `:9002`，**跨源**。原来每个请求都带 `Authorization` 头 → 触发 **CORS 预检（OPTIONS）**，请求数凭空翻倍。

而 uhttpd 的 CGI 模式在 OPTIONS 之后**保留 keep-alive 连接但不再响应**；Chrome 把这条「毒化」连接留在连接池里继续派发，于是**整个 origin 的请求队列卡死 6–12 秒**，直到 keepalive 过期才恢复。表现就是：应用库永远为空 → 图标消失 → 「正在访问」退化成裸域名。

### 6.1 A/B 实证

| 条件 | 结果 |
| --- | --- |
| 带 `Authorization` 头，2 并发 × 6 轮 | 第 3 轮起**恒定 6004 ms** AbortError（0 字节） |
| 去掉该头（变成简单请求，无 OPTIONS） | 8 轮 × 2 与 8 轮 × 3 共 **40 个请求 100% 成功，每个 48 ms** |

### 6.2 两条腿的修法

**前端**（`webui/src/cgi.js`）：

- 令牌走 `?k=<token>`，**不再用请求头**；破缓存用 `?t=<时间戳>`。
- `cgiFetch` 只保留 CORS 安全列表头（`accept`、`accept-language`、`content-language`、`content-type` 的三种表单值），其余一律丢弃。
- **删掉 `cache:'no-store'`** —— 它会加 `Cache-Control` / `Pragma` 请求头，同样触发预检。

**服务端**（`device/root/start.sh`）：

```sh
/usr/sbin/uhttpd -p 0.0.0.0:9002 -h /data/monitor/www -x /cgi-bin -I index.html \
  -t 600 -n 16 -N 256 -k 1
```

| 参数 | 默认 | 现在 | 为什么 |
| --- | --- | --- | --- |
| `-t` 脚本超时 | 60 s | **600 s** | 170 MB 周备上传 + 校验要 2 分钟，60 s 会掐断 |
| `-n` 并发脚本数 | 3 | **16** | 首屏十几个 CGI 同时发，默认值排队到超时 |
| `-N` 并发连接数 | 100 | **256** | 同上 |
| `-k` keep-alive 空闲超时 | 20 s | **1 s** | 毒化连接自己就死得快，显著缩小触发窗口 |

### 6.3 怎么验证「预检归零」

在浏览器 DevTools 里看 Network，筛 `OPTIONS` 应为 0；或用 CDP：

```js
// Performance.getEntriesByType('resource') 里数 initiatorType / name
const r = performance.getEntriesByType('resource')
console.log('req', r.length, 'slow', r.filter(x => x.duration > 1000).length)
```

本机实测：`{"req":63,"opt":0,"fail":2,"slow":0}`。

> **通用教训**：跨源请求只要带了「非安全列表头」（`Authorization`、`X-*`、`Cache-Control`…）或非简单 `Content-Type`，浏览器就先发 OPTIONS。CGI 型服务器（uhttpd、cgi-bin）对 OPTIONS 的支持普遍很脆，**能塞进 query 参数就别塞头**。

---

## 7 QUIC / UDP 443 兜底（conntrack）

Clash 的 `/connections` 主要统计 TCP；走 QUIC 的视频（YouTube、抖音、B 站部分场景）即使被 Clash 的 TUN 接管，也可能不产生可用的 host/字节记录，于是「正在访问」里看不到这部分流量。

兜底做法写在 `/cgi-bin/visits` 内部，**不新增进程、不改任何防火墙规则**：

1. 读 `/proc/net/nf_conntrack`，取 `$3 == "udp"` 且 `dport=443` 的会话；
2. 每个会话按 `客户端IP|源端口|目的地址` 做键，值 = 双向 `bytes=` 之和（**必须带目的地址**，见下面的坑）；
3. 与上一次快照做差（首次见到只累加增量，见下面的坑），把增量按 IP 累加进 600 秒窗口；
4. IP → MAC 走同一个 `ipmac.tsv`，所以前端能显示设备名；
5. 输出成 `visits` 响应里的 `"quic":[[mac,bytes,ts],...]`，前端合并成一条「QUIC 加密流量」，单独计数、不进「活跃域名」（QUIC 的 SNI 是加密的，读不到域名）。

### 三个必须知道的坑

| 坑 | 现象 | 解法 |
| --- | --- | --- |
| **与 Clash 重复计数** | Clash 有时确实会列出 `"network":"udp"` 的连接（`type":"Tun"`，带 host），这部分已经算进 `rows` 了 | 先抓 `/connections`，把 `sourceIP`+`sourcePort` 写成跳过表，conntrack 侧跳过这些会话 |
| **首次快照 ≠ 新增流量** | 长会话（在线视频）第一次被看到时 `bytes` 可能已几十 MB，直接计入会把陈年字节塞进 10 分钟窗口 | 新键只累加之后的增量；小于 64 KB 的新会话才整笔计入（否则短连接会漏） |
| **awk 字段分隔符** | conntrack 是空白分隔，`awk -F'\t'` 会让 `$3 == "udp"` 永假，表现是 quic 恒为空 | 这一段不要 `-F'\t'`；IP→MAC 表用默认空白分隔读也能取到 `$1/$2` |
| **本地端口复用串台** | 浏览器复用同一个本地 UDP 端口去连不同 QUIC 服务器，只按 `ip|sport` 做键时，新会话的小计数减旧会话的大计数，差值被当作增量 → 一次爆出几十上百 MB（2026-12-23 实测出现 410 MB 假峰值） | 键里加目的地址：`ip|sport|dst`，不同服务器不再串台；conntrack 消失后旧键自然被丢出快照 |

实测（2026-12-04）：打开一个 YouTube 页面，`visits` 的 `quic` 从 `53,481B` 涨到 `82,445B`，概览页出现「🔒 QUIC 加密流量 94 KB」，应用分类里多出「加密流量」一档。2026-12-23 起脚注不再重复显示 QUIC（chip 已经单独列出），脚注只写被隐藏的后台流量；「正在访问」标题也改为只统计可见的前台流量，与 chip 之和一致。

### 仍然存在的边界

- QUIC 只有设备级粒度，**没有域名、没有应用归属**（除非抓包解密，不做）；
- 只统计 UDP 443；UDP 80/8080 的 QUIC 变体、以及 UDP 游戏流量不计；
- 窗口对齐依赖页面轮询（前端每 5 秒一次），页面关着时增量只在下次打开时累计，不会丢失，但时间会压到那一刻。

Clash 挂掉时 `/visits` 返回 `{"ok":false,"err":"clash-unavailable","rows":[],"quic":[...]}`，前端会自动回退到 DNS 方案（此时会重新出现后台噪声，但不会白屏）。

---

## 8 自检清单（改完这些地方后逐条过）

| # | 检查 | 期望 |
| --- | --- | --- |
| 1 | `curl -s 'http://IP:9002/cgi-bin/visits?k=<token>'` | `{"ok":true,…}`，0.1 s 内，`rows` 非空 |
| 2 | DevTools Network 筛 OPTIONS | 0 条 |
| 3 | 概览「正在访问」 | 应用名 + 真实流量，不再只有 GitHub/Telegram |
| 4 | 概览「活跃域名」 | 带应用名与设备名；后台探测被折叠成一行 |
| 5 | 行为管理 → 上网记录 | 有「应用」列；「设备」是名字不是 IP；默认隐藏后台探测 |
| 6 | 行为管理 → 看板圆环 | 显示「x MB 流量」而不是「x 次访问」 |
| 7 | 顶部状态条 | 「数据实时更新中」，不会长期停在「数据加载中…」 |
| 8 | 手机 393×851 | 无横向溢出 |
| 9 | `sh /data/monitor/selftest.sh` | 通过率 100% |
| 10 | 行为管理 → 终端 → 详情 | 有「终端管理」条；「最近 7 天访问记录」日期可切换、当天有会话行 |

---

## 9 终端访问会话：最近 7 天应用 / 域名的起止时间（2026-12-30）

原来的「正在访问」只反映**打开面板那一刻**的 Clash 会话：面板关着、或某个连接已经断了，就看不到这台终端历史上什么时候用过什么。第 9 节把访问记录变成可回看的 7 天会话流水，并把限速 / 断网入口放进终端详情。

### 9.1 采集（一直跑，不依赖面板）

- `device/root/visit_auto.sh` 由 cron **每分钟**执行（`install.sh` 里 `add_cron "* * * * * $MONITOR/visit_auto.sh"`）：拉 Clash `/connections` 快照、每 25 s 刷新一次 AdGuard querylog、再调用 `lua visit_collect.lua 300`。面板关着也持续记录。
- `visit_collect.lua` 在原有聚合之后新增「4.5 终端访问会话」段：tick 之间用 `/tmp/visits/sess_lasttick` 做 60 s 节流；脚本开头有 `mkdir /tmp/visits/.lua.lock` 单实例锁（锁文件 60 s 过期），所以 cron 与 CGI 并发触发也不会重复写。
- 只有**有域名**且不是 `unk`、不是后台探测（`is_bg`）的流量才入会话；应用归属用 `libmatch.match_host`。
- 会话状态存 `/data/monitor/visits/sessions/active.tsv`（`ip\thost\taid\tstart\tlast`）；`now - last > 180` 秒视为结束，写入 `/data/monitor/visits/sessions/YYYYMMDD.tsv`（`ip\thost\taid\tstart\tend`）。跨天的会话在零点切分，两段分别归到各自的日期。
- 保留 7 天：每小时清理 `< 今天-6` 的文件；单文件超过 500 KB 时截断保留最后 3000 行。

### 9.2 接口

`GET /cgi-bin/sessions?ip=192.168.31.194&day=YYYYMMDD&k=<token>`

- `day` 省略即今天；`days` 返回最近 7 天（含今天）的日期列表，`sessions` 按开始时间倒序，最多 2000 条；每条 `[host, appId, start, end, active]`。
- 查的是今天且 `sess_lasttick` 超过 45 s 时，接口会即时补一次 Clash + 采集（cron 停了的兜底）。
- 返回 `{"ok":true,"ip","day","now","days":[...],"total","sessions":[...]}`。

### 9.3 前端（行为管理 → 终端）

- 点终端名称或操作列的「详情」打开弹窗后，除原有的实时/今日/累计与「正在使用的应用 / 正在访问的网址」外，新增：
  - **终端管理**条：断网 / 一键限速 / 自定义限速，右侧显示当前联网与限速状态；
  - **最近 7 天访问记录**：7 个日期按钮（默认今天），应用 / 域名、开始、结束（访问中显示实时时钟，结束后显示结束时刻）、状态（访问中 · 已 X / 已结束 · 持续 X）四列；当天每 10 s 自动刷新，切到历史日不轮询。
- 自定义限速弹窗层级提到 `z-[60]`，不会压在终端详情下面；关闭请用弹窗右上角关闭按钮或点遮罩（不会停掉轮询外的计时器，`closeDetail` 统一清）。

### 9.4 已知边界

- 纯 IP、反查不出域名的连接不入会话（`unk` 跳过）；QUIC 只有设备级粒度，同样没有域名。
- cron/visit_auto.sh 若被停掉，历史数据不会再增长，但下一次打开详情（查今天）会即时补采一次。
- 只记录「时间段」不记录次数，也不会记录非网络访问；`sessions/` 目录与 `active.tsv` 权限为 `0600`。

## 10 行为管理：网站访问子模块、适配进度与终端搜索（2026-12-30）

### 10.1 「网站访问」页签（新建子模块）

- 入口：行为管理 → 网站访问。接口 `GET /cgi-bin/sites?ip=<可选>&k=<token>`，数据来自 `/data/monitor/visits/sessions/*.tsv`（最近 7 天，见第 9 节），输出两份数据：
  - `sites`：按域名聚合 `host` / `aid`（libmatch 归属）/ `count` / `first`·`last` 时间戳 / `active`（180 s 内还在访问）/ `today`（今日流量）/ `ips`（访问过的终端）；
  - `byip`：按「终端 × 域名」聚合 `[ip, host, aid, count, first, last, active, bytes]`（上限 4000 条）。
- 页面顶部分「按终端 / 按网站」两种视图 + 终端下拉 + 搜索（终端 / 网站 / 域名 / 应用），每 30 s 自动刷新：
  - **按终端**（默认）：每台联网终端一张卡片，列出它最近 7 天访问过的网站/域名（图标 + 网站名 + 域名 + 最近访问时刻 + 次数 + 正在访问徽标；超过 10 条可展开）；点终端名/终端详情按钮打开该终端的「行为详情」弹窗；「只看此终端」切到下拉筛选。
  - **按网站**：同一 App / 同一主域的域名聚合为一张「网站」卡片（网站名 + 名下域名、分类、访问次数、首次/最近访问、状态、今日流量、访问终端按钮），点终端按钮同样打开该终端的「行为详情」。
- 网站名：已归类应用显示应用名；未归类域名显示网页 `<title>`（`sitetitle.lua` 取标题并截短），抓不到的退回主域 `etld`。
- 图标：已归类应用用应用图标；未归类或服务类域名用 `GET /cgi-bin/fav?d=<域名>`（`device/root/favicon` 7 天缓存，`?v=` 版本防浏览器旧图，同主域子域共用）。
- 与终端模块联动：终端详情底部「查看该终端的网站访问 →」直接切到本页并只筛该终端的网站；终端页工具行也有「网站访问（近 7 天）→」按钮；终端列表的「正在访问」列仍保留（实时快照），历史回看走本页或终端详情的最近 7 天会话表。
- 页签栏在窄窗口/手机上自动换行（`flex-wrap`），不再依赖横向滚动，避免「网站访问」被挤出视口看起来像没有这个子模块。

### 10.2 特征库「APP 适配进度」框

- 位置：行为管理 → 特征库，图标统计条下方；每 6 秒自动刷新。
- 数据源：`GET /cgi-bin/iconfetch?action=status` 的 `adapt` 字段（由 `appfix_status.lua` 生成）与 `auto*` 字段（`icon_auto.sh` 定时巡检健康度）。
- 内容：定时自动补缺是否排程（cron 每 10 分钟）/ crond 是否在跑 / 上次运行时间与模式 / 成功·失败·网站图标数；「正在适配」列出 `/tmp/appfix/*.live`（`ifetch.sh` / `icon_auto.sh` / `appsearch` 后台工人在适配时埋点：应用、分类、匹配商店、适配键=包名/应用名/域名/trackid/图标地址、已耗时）；「最近适配」列 `appfix_log.tsv` 最近 200 条（已适配 / 失败）。

### 10.3 终端页签小改

- 新增搜索框（名称 / IP / MAC，`devQuery` 过滤 `devList`，与在线/类型筛选叠加）。
- 去掉终端表格的「今日流量」列（以及手机卡片的「今日」格），保留「正在访问」列并补上表头（此前只有单元格没有表头）。

### 10.4 网站名与 favicon 缓存（按终端视图）

- **favicon**（`device/www/cgi-bin/fav`）：按 eTLD 主域缓存到 U 盘 `panel/fav/<etld>.bin` + `.ct`（7 天）。`d` 是子域时先查 `.etld` 缓存；再按 HTTPS 直连 → Clash 代理 → 网页 `<link rel=icon/apple-touch-icon>` → HTTP 直连 → Google s2（经代理）的顺序尝试；失败记 `/tmp/fav_neg/<etld>` 15 分钟负缓存。前端 `apps.js` 的 `favUrl()` 已改为 `?d=<etld>`，同站子域共用一张图一份缓存。
- **网站名**（`device/www/cgi-bin/sitename?d=<域名>&f=1`）：`sitetitle.lua` 解析 `<title>`，去掉站点分隔符后缀（` - ` / ` | ` / ` · ` / ` — ` 等，plain find 匹配多字节 UTF-8 分隔符），只接受合法 UTF-8（GBK 页面直接放弃，不出现乱码），截到 48 字符；缓存 U 盘 `panel/fav/<etld>.name` 7 天，失败负缓存 `/tmp/fav_neg/t_<etld>` 15 分钟。`f=1` 才联网抓，不带只读缓存。
- **预热**（`icon_auto.sh` 第 2 段）：cron 每 10 分钟跑一次，从 `out.json` + 最近 7 天 sessions 提取 Top 域名归并 eTLD，调本地 `/cgi-bin/fav` 预热 24 个（`--full` 60 个），再给未归类（aid 为空）etld 调 `/cgi-bin/sitename?f=1` 预热 6 个标题（`--full` 24 个）。两个踩过的坑：① BusyBox ash 把 `trap cleanup EXIT` 继承给 `( ... ) &` 子 shell，子 shell 一退出就删掉 `$W`，后面的标题预热永远拿不到候选 → cleanup 里加 `[ "$$" = "$MAIN_PID" ] || return 0` 守卫，预热候选列表也先读进变量；② awk 里 `(aid_e[e] || "")` 在值为空时输出 `0` 而不是空串（`||` 返回布尔），导致 `$2 == ""` 永远匹配不到 → 直接写 `print e "\t" aid_e[e]`。

### 10.5 IPv6 隐私地址归一（`ip6map.tsv`）与规则添加应用列表

- 手机经常同时用 IPv4 和每几小时更换一次的 IPv6 隐私地址（如 `2408:...:a2cf:5d49`），连接/会话里两条都记却只有 IPv4 在「终端」页出现，导致「网站访问」的终端下拉比「终端」页多出幽灵 IPv6 终端、同一台手机被拆成两个终端。
- `visit_collect.lua` 维护 `/data/monitor/visits/ip6map.tsv`（`ip6\terrip4\t上次时间`，有效 30 天）：tick 时从 `ip -6 neigh show` 的 `lladdr` + `/proc/net/arp` 学习「IPv6 → MAC 对应的 IPv4」；`visit_sites.lua` / `visit_sessions.lua` 在输出前统一映射 `ip6map.tsv`（包括已落盘的历史 IPv6 行，`byip` 不再出现 `2408:` 的终端）。邻居表里查不到 IPv6（表项过期/FAILED）时，把该 IPv6 手工加进 `ip6map.tsv` 一行的 `ip6`+IPv4+epoch 即可。
- 规则添加 → 应用选项之前是 `apps.filter(...).slice(0, 200)` 只看前 200 个，且仅在 `apps` 为空时 `loadApps()` 一次；现在 `ruleAppList` 用全量 `apps`（支持按名称/分类/包名/域名搜索、默认前 300 个+「显示全部」按钮、`user_` 开头的用户新增/导入特征排最前），进入 tab 时强制 `loadApps()`，与特征库同源（特征库新增 APP 后切到规则添加即可见，无需重开页面）。

## 11 首屏卡顿 / 切换卡顿优化（2026-12-30）

**现象**：重新打开面板首屏数据要 5~8 秒才出来；切换左侧模块也卡。

**根因（实测与代码审计）**
1. 前端 `queue.js` 曾是全局**串行**队列：首屏 `sysinfo` / `clients` / `metrics` / `wan` / `devnames` / `remark` / `visits` / `conn` / `apps` / `activity` 全排队，单个 CGI 0.2~0.5 s，串起来 2 s+，叠加上路由器 CPU 忙时到 5~8 s；
2. `api.js` 的 `systemInfo()` 不走队列，`App.vue` 每 5 s 轮询在**任何页面、后台标签页**都发；各页面 `setInterval` 离开页面不清理（Backup / Clash / Containers 等），切页后旧页面轮询叠加；
3. 路由虽然用了 `import()`，但 `App.vue` 仍是静态 import 全部页面（首包大）；
4. 行为管理 → 网站访问调 `sitename` 是 40 个并发小 CGI；favicon CGI 在前台等网络（最坏 10~30 s），把 uhttpd `-n 16` 的脚本槽占满，连累全站。

**改动**
- `queue.js` 改为并发 4（同 key 去重、超过 16 排队丢最新）→ 首屏请求并行；
- `App.vue` 页面组件改 `defineAsyncComponent`（按路由分包）；`systemInfo` 轮询 5 s → 15 s 且 `document.hidden` 时跳过；
- `Overview.vue` 首屏不再拉 activity（DNS 日志 ~100 KB），有 `/cgi-bin/visits` 数据时只走 visits；`metrics` 2 s、`visits` 5 s，`document.hidden` 暂停；
- 各页面定时器在 `onDeactivated` / `onUnmounted` 清理，`document.hidden` 时不轮询；`Backup.vue` 离开即停轮询；
- `fav` CGI 不再前台等网络：拉起后台抓取（`FAV_BG=1`）后立即返回 404，下次访问命中缓存；curl 超时缩短到 `-m 2/3`；
- `sitename` 新增批量只读接口 `?list=a.com,b.com`（一次请求取回整页网站名，≤300 个）；
- 实测（headless Chrome，1440×1000，内网）：概览首屏 **204 ms** 出全量数据（原 ~1 s），13 个页面切换无 JS 错误；整轮请求数 125 → 82。

## 12 上网记录停止与实时刷新（2026-12-30）

### 12.1 记录冻结的根因：53→5353 规则被 Clash 挤到后面

`ensure.sh` 原先对 AdGuard 的 DNS 重定向只用 `iptables -t nat -C` 判断**存在**，不判断**位置**。
ShellCrash 启动时会在 `PREROUTING` 插入 `shellcrash_dns`（`udp/tcp 53 → REDIRECT 1053`），排到 AdGuard 前面，
局域网 DNS 全被 Clash 截走，AdGuard 收不到查询，`/cgi-bin/activity` 自然停在最后一刻。

修法：`ensure.sh` 在 AdGuard 运行时先逐条 `iptables -t nat -D PREROUTING -s <LAN>/24 -p tcp|udp --dport 53 -j REDIRECT --to-ports 5353`
清掉旧副本，再 `-I PREROUTING 1` 插到最前；`ensure.sh` 由 cron `*/10` 守护，ShellCrash 重排后最多 10 分钟自动恢复。
验证：`iptables -t nat -S PREROUTING | head -3` 前两条即上述 tcp/udp 重定向；从局域网解析一个随机域名，再查
`http://127.0.0.1:3000/control/querylog?limit=1`（凭据 `/data/monitor/agh.auth`）应立刻见到该域名。

### 12.2 实时刷新

前端（`Behavior.vue` 上网记录页签）：

- 「实时刷新：开/关」默认开，状态存 `localStorage['beh_audit_auto']`；旁边显示「更新于 HH:MM:SS」。
- 仅当页面可见（`!document.hidden`）且当前页签是「上网记录」时，每 5 秒拉一次 `/cgi-bin/activity?limit=100`；
  返回按 key 去重插入最前；若这次拿满 100 条，改拉 `limit=400` 全量刷新（防止漏记录）。
- 关闭开关、切走页签、页面隐藏（`onDeactivated`/隐藏）都会停掉轮询；手动「查询」仍是一次 `limit=400`。
- 时间显示：AdGuard querylog 返回的是 UTC（`...Z`），前端统一用 `new Date()` 转成本地时区显示（表头「时间（本地）」）。

实测开销（设备上）：`/activity?limit=80` 响应 ~40 KB、~0.35 s；`limit=400` ~195 KB、~0.37 s；
AdGuard 每次 querylog 请求固定约 15 jiffies（~0.15 s 单核，limit=1 也是 15），空闲 5 秒增量为 0；鉴权检查 2.8 ms。
按 5 秒轮询折算约 3% 单核（4 核 ≈ 0.75%），10 秒则约 1.5% 单核。

## 13 IPv6 DNS 绕过 AdGuard：整台设备缺席上网记录（2026-12-30）

### 13.1 现象与根因

用户反馈「谢意」（iPhone，192.168.31.86）在概览/上网记录里长期看不到访问（例如刚用过米家、App Store 更新）。
排查发现：

- 该手机偶尔有 IPv4 查询进过 AdGuard（最后一条在 2026-12-29 20:58），之后 9 小时 0 条；统计里也没有任何 `apple`/`itunes`/`mzstatic` 域名；
- `ip6tables -t nat -S PREROUTING` 顶部是 `-p udp/tcp --dport 53 -j shellcrashv6_dns`，该链把 `fe80::/10`、`fd00::/8`、`2408:8256:8e80:10ab::/64` 源地址的 53 端口全部 `REDIRECT --to-ports 1053`（Clash），**排在 AdGuard 之前**；其中 fe80 规则计数持续增长（11k+ 包）；
- 而 AdGuard 的 nat 重定向只有 IPv4 规则（`-s 192.168.31.0/24`），因此走 IPv6 DNS 的设备（iPhone 优先用 RDNSS 下发的路由器链路本地地址）完全绕过 AdGuard；
- AdGuard 本身监听 `:::5353`（双栈），把 IPv6 的 53 也重定向到 5353 即可；重定向后 querylog 的 `client` 是 IPv6（`fe80::` 或 `2408:...`），页面按 IPv4 认设备会变成裸地址、按终端过滤也匹配不到。

### 13.2 修法

1. `ensure.sh`（AdGuard 运行时）：先 `ip6tables -t nat -D PREROUTING -i <br> -p tcp|udp --dport 53 -j REDIRECT --to-ports 5353` 删除所有 `br-*` 旧规则，再对 `br-lan`、`br-miot` 用 `-I PREROUTING 1` 插到最前（排在 `shellcrashv6_dns` 之前）；AdGuard 未运行时只做清理。IPv4 规则仍按原逻辑删除重插。
2. 新增 `device/root/activity.lua`，`/cgi-bin/activity` 改为 `exec lua /data/monitor/activity.lua "$lim" "$ip" "$q"`：
   - 用 `/proc/net/arp` + `ip -6 neigh`（含 fe80）+ `visits/ip6map.tsv` 建立 IPv6 → IPv4 映射，把返回记录的 `client` 归一成 IPv4；
   - 只按终端过滤（`ip=`）时，收集该 IPv4 的全部 IPv6 别名（`ip6map` + 邻居表），逐个用 AdGuard `search=<别名>` 拉取，合并去重后归一、过滤、按时间倒序并截到 `limit`；
   - `q=` 域名关键词仍由 AdGuard 服务端 `search=` 过滤；若同时给了 `ip=`，在归一后按终端再过滤一次。
3. `visit_collect.lua` 的 `saveIp6Map()` 不再排除 `fe80`（此前只持久化全局 2408 地址），邻居项过期后仍能靠 `ip6map.tsv` 认回设备（保留 30 天）。

### 13.3 验证

- `ip6tables -t nat -S PREROUTING | head`：前 4 条是 `br-miot` / `br-lan` 的 `tcp/udp :53 → 5353`，`shellcrashv6_dns` 在其后；
- PC 用 `Resolve-DnsName -Server 2408:...::1` 解析随机域名 → `/cgi-bin/activity?q=<随机名>` 返回 `"client":"192.168.31.238"`（原始记录 client 是 PC 的 2408 地址）；
- `/cgi-bin/activity?ip=192.168.31.238` 能查出刚才的记录；`ip=192.168.31.86` 出现 iPhone 的 `device-config.pcms.apple.com` 等；`ip6map.tsv` 新增 7 条 fe80 → IPv4 映射；
- `selftest.sh` 57/57（100%）。

## 17 活跃域名不刷新 / 网站图标补缺 / 上网记录图标 / 终端列筛选排序（2026-12-31，1.1.8）

### 17.1 概览「活跃域名」长时间不刷新：`.lua.lock` 只建不删

- 现象：概览「活跃域名」的流量数字停在某个值，10 秒轮询拿到的 `out.json` 一直是同一份；设备上 `/tmp/visits/out.json` 的 mtime/ts 卡住 40 s 以上。
- 根因：`visit_collect.lua` 用 `mkdir /tmp/visits/.lua.lock` 做单实例锁，冲突时按 60 s TTL 回收旧锁，但**正常结束从不删锁**——每次跑完锁要留 60 s 才过期，前端 10 s 轮询与每分钟 cron 几乎全被 `return`，数据实际每分钟才更新一次。
- 修法：`writeAtomic(out.json)` 之后 `os.execute('rm -rf "' .. luaLock .. '"')` 释放锁。
- 验证：连续请求 `/cgi-bin/visits` 的 `ts` 由 1798662305 → 1798662370 → 1798662377（间隔 6–7 s）；概览「活跃域名」12 s 内数值更新（`v26-cha.toutiaovod.com` 15.5 MB → 16.0 MB）。

### 17.2 网站图标一键补缺（`/cgi-bin/favfill` + `favfill.sh` + `favdomains.lua`）

- `fav` 原有 bug：`PX="http://127.0.0.1:7890"` 被 `curl $px ...` 直接拼在命令里，curl 把它当成**又一个 URL**（不是 `-x` 代理），真正的目标 URL 反而输出到 stdout、`-o` 文件为空 → 所有走代理的 favicon（含 Google s2 兜底）必然失败，`sitename` 同样写法。修法：`PX="-x http://127.0.0.1:$MPORT"`。修后 `douyin.com`（s2 代理，827 B PNG）、`bilibili.com`（1664 B）、`sitename d=github.com → GitHub` 均成功。
- 新接口 `GET /cgi-bin/favfill?action=status|start`：status 返回 `{running,total,done,ok,fail,missing}`；start 后台起 `favfill.sh` 并立即返回。鉴权与 iconfetch 相同（`cgi-auth.sh` + `/tmp/xq_live.auth` 300 s 缓存 + `/api/system/info` 回退）。
- `favdomains.lua`：把最近 7 天 sessions 里的 host 归一为可注册主域（与 `fav`/`sitename` 同一两级后缀表，过滤非法字符、纯 IP、`.local/.lan/...`），输出去重排序列表。
- `favfill.sh`：对每个「最近 7 天访问过 + 还没有 `.bin/.ct` 缓存 + 不在 15 分钟负缓存内」的主域，按 3 个 worker 并发调用 `FAV_BG=1 D=<域> /bin/sh cgi-bin/fav`，结果写 `/tmp/favfill/done.tsv`（`ok|fail \t 域名`）；pid 放 `/tmp/favfill/pid`，重复启动直接退出；`meta` 记总任务数。**不要用 `timeout`**：本机 BusyBox 的 `timeout` 把第一个参数当命令，`timeout 45 cmd` 报 `can't execute '45'` 直接失败（实测），而 fav 内部每条 curl 已有 `-m` 超时。
- 前端（网站访问页工具条）：「一键补缺缺失图标（N）」按钮（运行中显示 `补缺中 done/total`，3 秒轮询状态；完成时清 `favIconErr` 并 `loadSites()` 刷新）。
- 实测一轮：224 个缺失主域，约 4 分钟跑完（大量是广告/遥测小域，本就没有 favicon，失败属正常）。

### 17.3 上网记录域名加图标

- 上网记录表域名列改为「首字圆标 + 图标」：`auditLogo(e)` 复用 `siteLogo({host})`（应用图标 / 官网 favicon 同源），`auditLogoErr` 复用失败记录表，加载失败回退首字圆标。实测第一页 32 行都渲染了 `img`。

### 17.4 终端表列筛选 + 升降序

- 终端页工具条下方新增「列筛选 / 排序」条：IP 包含、常用 APP 名称、上行≥(KB/s)、下行≥(KB/s)、会话≥、正在访问（全部/有/无）、联网（全部/正常/限速中/已断网）、状态（全部/在线/离线）；排序下拉（默认 / 终端信息 / IP / 上行 / 下行 / 会话数 / 常用 APP / 正在访问 / 限速联网状态 / 状态）+ 升降切换 + 清除列筛选。与原有名称搜索、类型卡片筛选、`devFilter` 叠加生效（`devList` computed 内统一过滤+排序）。
- 桌面表头 9 列均可点击排序并显示 ▲/▼；手机卡片共用同一 `devList`。
- 验证：点「下行」表头一次 → 最大 104.4 KB/s 在最前，再点一次 → 0 B/s 在最前；IP 筛选 `.94` → 1 行。

### 17.5 验证

- 设备：`sh -n` / `lua loadfile` 全过；`favdomains.lua` 测试（`vop.baidu.com→baidu.com`、`state.renruikeji.cn→renruikeji.cn`、`www.aaa.com.cn→aaa.com.cn`、`localhost/192.168.31.1/foo.local` 被过滤）；`favfill status` 正常推进。
- 浏览器（headless Chrome）：活跃域名 12 s 更新、终端筛选/排序/清除、网站访问「补缺中 58/224」、上网记录 32 个域名图标。

## 15 今日流量偏小 / 未归属 / 终端实时（2026-12-31）

- **BusyBox awk 的 `%d` 是 32 位**：累计字节超过 2 GB 就被夹成 `2147483647`。受影响的写入点全改 `%.0f`：`rate.sh`（base / rate / sample）、`ctmon.sh`（shell 回退）、`acct.sh`（hist）、`clients`（JSON 的 today/rate/total）、`flow`、`live`。`sample.tsv` 被夹断会让速率恒 0，`base` 被夹断会让今日流量从 2GB 处回算错乱。
- **今日流量口径**：`flow-<天>.tsv` 明细（00:00 起每小时累计）+ 实时尾量（`tot − last`）；`clients` 与 `flowdetail` 一致。`base-<天>.tsv` 由 `rate.sh` 在跨天后首次运行时自建（= 当时 `tot`），若被夹断必须重建：`base[ip] = last[ip] − flow[ip]`（负值取 0）。
- **两个 ctmon 竞态**：cron 的 `ctmon.sh` 与 `acct.sh` 里的调用各起一个（pid 文件检查非原子、退出时无条件删 pid 文件）。`rust/ctmon` 改为 `OpenOptions::create_new(true)` 原子锁，遇锁读 `/proc/<pid>` 判活；`acct.sh` 改后台 `( ctmon.sh & )`。发生重复时日志/流量会翻倍或丢账。
- **「未归属」的构成**：`WAN 今日总量 − 终端今日合计`，= 路由器自身流量（Clash 等）+ 采集缺口。2026-12-31 约 1.2 GB 的缺口来自 ①00:00–00:49 `flow-2026-12-31.tsv` 被补账污染后清除重置（丢失）、②12-30 06:55–24:00 `acct.sh` 锁死（hist 缺）、③12-29 及以前是旧 XQ 计数口径；02:00 之后新流量的误差在几十 MB 级。页面 tooltip 已注明。
- **终端实时 2 秒刷新**：看板（board）打开时每 2 秒拉一次 `clients`（`document.hidden` 时不拉），`rate.sh` 采样窗口放宽到 1–60 s（小于 1 s 或超过 60 s 记 0）。6 列（终端 / IP / 上行 / 下行 / 今日流量 / 状态）均支持点表头升降序，搜索框按终端名/IP/MAC 过滤，状态下拉 all/online/offline/blocked。

## 16 「正在访问」脚注：后台流量 / 纯 IP 未识别流量（2026-12-31）

- 概览「正在访问」下方有两条脚注：`后台流量 X（推送保活 / 自动更新 / 时间同步 / 联网检测 / 证书校验 / 统计上报等系统自动流量，已单独统计）`（= `visits` 的 `bgRows` / `bgBytes`，域名命中 `@bg`）与 `纯 IP 未识别流量 X（无 DNS/域名记录，未强行归类）`（= `visits` 的 `unknown` 数组 `[srcIP, bytes]`：Clash / conntrack 里 host 为空、DNS 反查查不到、CIDR 规则也匹配不到的连接）。**两者都不是 Top8 的「未归属（路由器/其他）」**——那个是 `WAN 今日总量 − 终端今日合计`，跟域名归属无关。
- 措辞更正（2026-12-31）：旧文案写「心跳 / 联网探测 / 遥测」是拟人化说法，既不像路由器面板的口径也没说清来源（这些是**终端和路由自身**自动发出的流量，不是某个用户在上网）。按 02:14 实测的 `bg` 域名构成改写为：推送与在线保活（`client.wns.windows.com` 82 次、`mtalk.google.com` 26、`hb.zhenyunpan.com` 211、`account.fnnas.com`/`aps.fnnas.com` 20、`api.miwifi.com` 150）、自动更新/镜像（`mirrors.cloud.tencent.com` 662、`bag.itunes.apple.com` 18）、时间同步（`pool.ntp.org` 及子域约 100、`time.apple.com` 8）、联网状态检测（`clients2.google.com` 13）、证书校验（`ocsp2.apple.com` 15）、公网 IP 查询（`6.ipw.cn` 228、`v6.ident.me` 114、`ipv6.icanhazip.com` 114、`api6.ipify.org` 114）、统计上报（`galileotelemetry.tencent.com` 120、`apd-pcdnwx*.teg.tencent-cloud.net` 32）。判定规则（`@bg` + `DEFAULT_BG` + `BG_RE`）没有改，只改显示文案。
- 旧口径的 bug：`agg_ct.tsv` / `bg_ct.tsv` 的窗口只按「最后活跃时间」过期——某个（终端, 域名/未识别）只要一直有流量，字节就无限累加，标签写着「近 10 分钟」实际是「自该桶第一次出现以来的累计」。实测 12-31 凌晨 .194 / .238 / .94 三个 `-unknown-` 桶从开机起攒到 4.35 GB（大于当天 WAN 3.4 GB）。
- 修法：按分钟分桶。`agg_ct.tsv` 格式 `src \t hk \t total \t last \t n \t m1:b1,m2:b2,...`，`bg_ct.tsv` 为 `src \t total \t last \t m1:b1,...`；每轮新增字节记入当前分钟桶（`floor(now/60)*60`），丢掉落出 `WIN` 的桶后重算 total；旧格式（无桶列）读入时整笔归到最后活跃分钟，最多再保留 `WIN` 秒。规则重判（域名 → `@bg`）时桶一起搬到后台桶。
- 已清设备上 `/tmp/visits/agg_ct.tsv`、`bg_ct.tsv` 的放大状态；实测 unknown 从 4.35 GB 回落到 22 MB，之后随真实流量增长。`/tmp/visits/out.json` 的 `.lua.lock` 节流问题已在 1.1.8 修复（见 §17）。

## 14 行为管理 → 流量统计下钻（2026-12-31）

### 14.1 页面（`Behavior.vue` 的 `flow` 页签）

- 接口：`GET /cgi-bin/flowdetail?day=YYYY-MM-DD&hour=0..23&range=1..7&k=<token>`（只读）。返回 `wan{day,sel,range,hours[24]}`、`devices[{ip,mac,day[2],sel[2],range[2],days,peak}]`、`sum{day,sel,range}`。
- 24 小时柱状图：上行/下行双色，柱顶 `shortBytes(上行+下行)`。点任意小时柱 → 终端表多出「HH:00 流量」列，摘要卡显示该时段 WAN 合计 / 上行 / 下行 / 终端合计 / 未归属 / 有流量终端数；再点同一柱或「回到今日全天」取消。
- 近 7 天用量柱状图：柱顶显示当天 WAN 总流量（如 `49G`、`1.1G`）；点某天柱 → 终端表切到该天（列名变「12-30 流量」），「今天」柱等同于「今日全天」。
- 终端明细表：终端 / 所选时段流量 / 最近 7 天 / 日均 / 高峰期时段；选小时时多出「HH:00 流量」列。点柱后自动把排序切到「所选时段 高→低」（再点「回到今日全天」时若排序仍是所选时段则还原为「当天流量 高→低」）；表头可点击切换升降序，下拉还可选终端名 / 7 天 / 日均 / 高峰时段排序。
- 筛选：搜索终端名 / IP / MAC；当天流量（全部 / >0 / ≥100MB / ≥1GB / =0）、近 7 天（全部 / >0 / ≥1GB / ≥10GB）、日均（全部 / >0 / ≥50MB / ≥500MB）、高峰时段（全部 / 凌晨 / 上午 / 下午 / 晚间 / 无高峰）；「清除筛选」。移动端卡片布局一致。
- 未归属 = 所选时段 WAN 合计 − 各终端合计（硬件加速流量、路由器自身、组播等没有被 conntrack 归到终端的部分）。
- 时间口径全部本地时区（`date +%H` 与 Lua `os.date` 均为 CST），与 1.1.2 修的上网记录 UTC 显示问题无关。

### 14.2 后端（`device/root/flowdetail.lua` + `device/www/cgi-bin/flowdetail`）

- 今天终端当天值 = `flow-今天.tsv` 全天合计 + 实时尾量（`/tmp/ctmon/tot.tsv` − `acct/last.tsv`，仅本次快照之后增量）；小时分桶把尾量归入当前小时。
- 历史日终端当天值 = `hist-日期.tsv`（缺失才回退 `flow-日期.tsv` 合计）。
- WAN 当天值 = `wan_state` 的 `arx + lrx - brx` / `atx + ltx - btx`（`wanstat.sh` 每分钟写；**不能**读实时 `/proc/net/dev`：pppoe-wan 重拨后计数器归零，和 `brx` 不可比）。
- 近 7 天窗口 = `[sel-(N-1), sel]`，`range` 逐终结累计、`days` 为窗口内有流量的天数（日均 = range / range.days，前端算）；`peak` 为该日 24 小时里 up+down 最大的小时（无数据 = -1）。
- `wan_hours` 是今天 24 小时（第 2 行 rx、第 3 行 tx）；历史日小时分布读 `wan_hourly.tsv`（`wanstat.sh` 跨天时把上一天追加一行：`日期 + 24 个 rx + 24 个 tx`）；该文件从 2026-12-31 起才有，更早的 `wan.hours=null`。

### 14.3 踩坑（全部实测）

- **设备 Lua 5.1.5 (double int32) 的 `tonumber()` 对 >2^32 的字符串会回绕**：`tonumber("4294967296")=0`、`tonumber("5000000000")=705032704`、`tonumber("9609995523")=1020060931`、`tonumber("10015241976")=1425307384`，而 `tonumber("8000000000")=8000000000` 却正常（规律未明）；源码里的大数字字面量也可能回绕；纯算术（`4000000000+4000000000`）正常。解决：`flowdetail.lua` 加 `num(v)` 逐位解析（`n = n*10 + (d:byte()-48)`），所有流量字节数（flow/hist/wan_state/wan_daily/wan_hours/wan_hourly/tot/last）都走它。
- **`/tmp/acct.lock` 残留锁死 acct.sh**：12-30 07:05 的锁目录（旧实现靠 `trap` 清理）异常退出后残留，acct 停摆 17.7 小时（12-31 00:00 跨天补账把半天流量记进 00 时，已删掉污染的 `flow-2026-12-31.tsv` 重来）。现锁超过 120 秒视为过期（`date -r`）、去掉 `trap`、结尾显式 `rmdir`。
- **BusyBox awk 的 `%d` 是 32 位**：增量 > 2GB 会被夹成 `2147483647`（历史数据里的 2147483647 就是它），写入改 `%.0f`。
- 历史数据缺口：12-30 06:55→24:00 的终端明细缺失（acct 卡死），12-30 的 WAN 日总量仍正确（wan_daily 独立采集）；12-30 的 `wan.hours=null`。
- `shortBytes` / `bytes` 对小于 1KB 的值必须 `Math.round()`，否则页面出现 `408.57142857142856 B` 这种浮点尾巴。

### 14.4 验证

- `curl /cgi-bin/flowdetail`（今日）：`wan.day.rx=705436337 / tx=415696772` 与 `hours[0]=[705436337,415696772]` 一致；`sum.day` 与 flow 文件一致；`day=12-30`：`wan.day=11871729839/11797794514`、`hours=null`、`sum.day=[201425161,1731198165]`（回退 flow-12-30 部分数据）。
- 浏览器：点 00:00 柱 → 摘要「今日 00:00–01:00，WAN 1.32 GB（上 422.0MB / 下 933.6MB），终端合计 454.5MB，未归属 901.1MB，22/34 台有流量」，表格多「00:00 流量」列并按此降序；点 12-30 柱 → 「12-30 全天 22.04 GB」，终端列名变「12-30 流量」、按此降序；日均 409 B 显示正常；「回到今日全天」后列与排序还原。
- `selftest.sh` 57/57（100%）。
