# 参考来源与引用文案

本项目的每个做法都有出处。这一页把**编写时真正参考过的资料**列清楚：它讲的是什么、我从里面取了哪一句、用在了哪个文件。

> 所有链接于 **2026-12-03** 复查可访问（HTTP 200）。第三方内容会变，链接失效时按标题搜索即可。

---

## 1 SSH / root 相关

### 1.1 Trail of Bits — Understanding Docker Container Escapes

- 链接：<https://blog.trailofbits.com/2019/07/19/understanding-docker-container-escapes/>
- 发布时间：2019-07-19
- **引用的内容**：Docker 默认给容器 `CAP_SYS_ADMIN`，配合 **cgroup v1 的 `release_agent`**，容器内 root 可让内核以**宿主机 root** 执行任意脚本。文章的原话大意是「cgroup 的 `release_agent` 特性会在 cgroup 内所有进程退出时，由内核以 root 执行指定程序，而容器内的 root 有能力设置这个路径」。
- **用在哪**：[SSH.md §3.0](SSH.md) 的原理说明；[`device/extra/ssh-escape.sh`](../device/extra/ssh-escape.sh) 的实现。
- 备注：这不是小米的漏洞，是 cgroup v1 的既有设计；cgroup v2 默认没有这个能力。

### 1.2 openwrt-xiaomi / xmir-patcher

- 链接：<https://github.com/openwrt-xiaomi/xmir-patcher>
- **引用的内容**：社区维护的小米路由器固件修补工具集，其 SSH 注入走 `/api/misystem/set_config_iotdev`。
- **本机的实测结论（重要）**：**1.1.38 上该接口已被修补**——传合法参数仍返回 `{"code":0}`，但命令**不执行**。验证方法：用该接口尝试 `nvram set telnet_en=1`，再读回 `nvram get telnet_en`，值没变 → 说明接口只回成功码、不干活。
- **用在哪**：[SSH.md §2.3](SSH.md)；也解释了为什么网上大量「一键开 SSH」教程在 1.1.38 上失效。

### 1.3 恩山无线论坛 · 1.1.38 实测方案

- 链接：<https://www.right.com.cn/forum/>
- **引用的内容**：本机走通的「容器逃逸拿 root」路线，最初来自恩山论坛上针对 1.1.38 的实测帖：用路由器自带 Docker 的 root 容器 + cgroup v1 `release_agent`，绕开被修补的官方接口。
- **诚实说明**：**原始对话里那个具体帖子的 URL 没有留存下来**（当时只记了结论与做法），这里只能给出论坛入口与标题线索。如果找不到原帖，本文 [SSH.md](SSH.md) 第 3 节已经是完整可复现的版本，不依赖原帖。
- **用在哪**：[SSH.md §1.3 / §3](SSH.md) 的整体路线选择。

### 1.4 OpenWrt · UCI 文档

- 链接：<https://openwrt.org/docs/guide-user/base-system/uci>
- **引用的内容**：`uci add/set/commit` 的语义，以及 `firewall` 的 `include` 段——`type=script` 的 include 会在防火墙重载/开机时执行，是「每次开机重打补丁」最省事的挂载点。
- **用在哪**：[SSH.md §4.2](SSH.md)；`install.sh` 的 `--with-ssh-persist`。

---

## 2 依赖的第三方组件

| 组件 | 链接 | 在本项目里的角色 |
| --- | --- | --- |
| SimpleDocker / dockerCopilot | <https://github.com/onlyLTY/dockerCopilot> | 容器管理界面（`:9001`）。它的「容器终端」是开 SSH 的入口，也是全项目的宿主 |
| ShellCrash | <https://github.com/juewuy/ShellCrash> | 代理内核（mihomo），Clash 页签的数据源 |
| AdGuard Home | <https://github.com/AdguardTeam/AdGuardHome> | DNS 与广告拦截，容器的 DNS 劫持目标 |
| OpenWrt | <https://openwrt.org/> | 小米固件的底座（18.06-SNAPSHOT 分支） |
| openwrt.ai | <https://openwrt.ai/> | **备用路线**：实在开不了 SSH 时，可以刷第三方固件（那样没有小米的 startup 限制）。本项目不依赖它 |

---

## 3 本项目自己的实测记录（第一手来源）

仓库里的结论不是抄来的，下面这些是**在真机上跑出来**的记录，原文在作者本机的长篇运维文档里，仓库内对应内容如下：

| 结论 | 仓库内出处 |
| --- | --- |
| 1.1.38 上 `set_config_iotdev` 已被修补 | [SSH.md §2.3](SSH.md) |
| 容器 `CapEff=0000003fffffffff`、cgroup v1 逃逸可行 | [SSH.md §3.2](SSH.md) |
| 两次整机重启后 SSH 自动恢复、主机密钥指纹不变 | [SSH.md §4.3](SSH.md) |
| 本机 SSH 会在 KEX 阶段卡死，故全部动作改走 HTTP | [SSH.md §8 Q1](SSH.md)、[TROUBLESHOOTING.md](TROUBLESHOOTING.md) |
| BusyBox `find` 无 `-mtime`，曾导致 14 天保留策略静默失效 | [TROUBLESHOOTING.md](TROUBLESHOOTING.md) |
| `uhttpd` 默认 `script_timeout=60` 会掐断大文件上传 | [BACKUP_RESTORE.md](BACKUP_RESTORE.md) |

---

## 4 引用规范

- 本仓库**不复述**第三方代码，只引用其行为描述与结论；涉及具体实现的，给出链接而不是复制。
- 第三方内容按其原许可使用（ShellCrash / AdGuard Home / SimpleDocker 各自许可见其仓库）。
- 若你发现本文某条引用与上游现状不符（版本升级导致的失效），欢迎提 Issue 或在 PR 里直接改这一页。
