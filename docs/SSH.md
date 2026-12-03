# 第 0 步：拿到 root（开 SSH）

> **这一步是全项目的前置条件。** 没有 shell，后面所有模块都装不了——`install.sh` 本身也要在路由器的 shell 里跑。
>
> 本文分两条路：**路径 A（官方开关，1 分钟，多数固件可用）** 和 **路径 B（通过 Docker 容器逃逸拿 root，1.1.38 及之后实测可用）**。先试 A，不行再走 B。
>
> ⚠️ 本文所有操作都需要你**拥有这台设备**。开 SSH 等于拿到设备的最高权限，也能被用来干坏事——不要对别人的设备做。

---

## 0 先搞清楚你在做什么

| 概念 | 说明 |
| --- | --- |
| SSH 是什么 | 一个加密的远程命令行。开了它，你就能在自己电脑上用 `ssh root@192.168.31.1` 进路由器内部 |
| 为什么要开 | 小米原厂固件默认关掉 22 端口。不开就没法装任何第三方模块，也没法救砖 |
| 会不会变砖 | 本文做法**不改固件、不刷机、不动启动分区**。最坏情况是 SSH 没开起来，Web 后台照常能用 |
| 会不会被小米封 | 每次固件升级都会把 `/etc` 重置（`/etc` 是内存盘），所以要用**持久化**（第 4 节）让它每次开机自动重开 |
| 安全底线 | root 密码别设空的；22 端口**绝对不要**映射到公网；用完可以按第 7 节回滚 |

---

## 1 三分钟判定：你的设备属于哪一类

### 1.1 先看能不能进 shell

打开浏览器，进路由器后台 → 应用商店/插件中心 → **Docker**（或已安装的 **SimpleDocker** / **dockerCopilot**）。

- **能看到 Docker 容器列表** → 你有 root 级容器能力，**直接跳到第 3 节（路径 B）**，那是本机实测走通的路。
- **没有 Docker** → 走路径 A，或先装 Docker（BE7000/BE6500 Pro 原厂自带，一般在「应用」里可装）。

### 1.2 如果你已经能进 shell（比如用 ttyd / 串口）

```sh
uname -m                  # 期望 aarch64
cat /etc/openwrt_release  # 看固件版本
nvram get ssh_en          # 0 或空 = SSH 被关
netstat -ntl | grep ':22' # 没有任何输出 = 22 端口没监听
```

如果 `ssh_en` 已经是 `1`、22 端口也在监听，你**已经有 SSH**，直接跳到第 5 节配客户端。

### 1.3 本次实测的设备（本文的基线）

| 项 | 值 |
| --- | --- |
| 型号 | Xiaomi BE7000，硬件平台 **RC06** |
| 固件 | 官方 xiaoqiang **1.1.38**（OpenWrt 18.06-SNAPSHOT 内核 5.4.164，aarch64_cortex-a73） |
| 初始状态 | 22 端口关闭，`fac_info` 里 `ssh:false telnet:false`，`ssh_en=0` |
| 结论 | 路径 A 无效（见 2.2），路径 B 成功，两次整机重启后仍可用 |

---

## 2 路径 A：官方开关（先试这个）

部分固件（尤其 1.0.x 和部分 1.1.x）只差一个 NVRAM 标志位。

### 2.1 在能进 shell 的前提下（ttyd / 串口 / 已有 SSH）

```sh
nvram set ssh_en=1
nvram commit
/etc/init.d/dropbear enable
/etc/init.d/dropbear restart
netstat -ntl | grep ':22'     # 出现 0.0.0.0:22 就成了
```

### 2.2 如果 22 端口还是没起来

小米在 `/etc/init.d/dropbear` 的 `start_service()` 里加了个双重要求：

```sh
# 大致长这样（不同固件略有差异）
[ "$(nvram get ssh_en)" = "1" ] || return 0
[ "$channel" != "release" ] || return 0
```

也就是说：**只把 `ssh_en` 设成 1 还不够，`channel` 也必须是 `debug` 之类的非 release 值**。

```sh
sed -i 's/channel=.*/channel="debug"/g' /etc/init.d/dropbear
/etc/init.d/dropbear restart
```

> `/etc` 是**内存盘**（ramfs），重启就还原 → 这两行补丁每次开机都要重打。这就是第 4 节「持久化」存在的原因。

### 2.3 1.1.38 上为什么路径 A 不行

本机在 1.1.38 上验证过两件事：

1. **经典注入接口已被修补**：`/api/misystem/set_config_iotdev` 传合法参数仍返回 `{"code":0}`，但命令**不执行**（用 `nvram set telnet_en` 做可观测验证，值没变）。所以老教程里那种「调一个接口就把命令塞进去」的路子在新固件上失效了。
2. `ssh_en=1` 也能设，但 Dropbear 起来就退出（因为 `channel=release`），而**改 `/etc` 需要 root——死循环**。

→ 所以 1.1.38 必须走路径 B。

---

## 3 路径 B：通过 Docker 容器逃逸拿 root（1.1.38 实测）

### 3.0 原理（30 秒版，不想看可以跳过）

小米自带的 Docker 里跑的容器是 **root 身份**，且带着 `CAP_SYS_ADMIN`（本机实测 `CapEff=0000003fffffffff`）。在 Linux 5.4 的 **cgroup v1** 下，有一个内核特性叫 `release_agent`：**cgroup 里的进程全部退出时，内核会以宿主机 root 身份执行 `release_agent` 指向的脚本**。容器里的 root 有权设置这个路径 → 于是容器里的操作变成了宿主机上的 root 命令。

这不是小米的漏洞，而是 cgroup v1 的既有设计（Docker 官方在 2019 年就建议关掉它）。参考：[Trail of Bits: Understanding Docker container escapes](https://blog.trailofbits.com/2019/07/19/understanding-docker-container-escapes/)。

### 3.1 准备

1. **生成一把你自己的 SSH 密钥**（在你自己的电脑上，不是路由器上）

   Windows（PowerShell）：
   ```powershell
   ssh-keygen -t rsa -b 2048 -f $env:USERPROFILE\.ssh\be7000 -N '""'
   type $env:USERPROFILE\.ssh\be7000.pub
   ```
   macOS / Linux：
   ```sh
   ssh-keygen -t rsa -b 2048 -f ~/.ssh/be7000 -N ''
   cat ~/.ssh/be7000.pub
   ```
   把输出的**一整行**（以 `ssh-rsa ` 开头）复制下来，下一步要用。

   > 为什么用 RSA 2048？小米固件里的 Dropbear 版本较老，默认只认 `ssh-rsa` 签名。用 ed25519 会连不上（除非你在客户端加参数，见第 5 节）。

2. **打开 SimpleDocker 的容器终端**

   浏览器 → `http://192.168.31.1:9001` → 登录（账号 `admin`，密码＝路由器 Web 管理密码）→ 左侧「容器」→ 找到 `simple-docker`（或任意一个基于 alpine 的容器）→ 右侧「终端」。

   看到 `#` 提示符就对了。先确认自己在容器里：

   ```sh
   id            # uid=0(root) 说明容器内是 root
   grep CapEff /proc/self/status
   ```

   `CapEff` 里要有 `a80425fb` 或更宽（本机是 `0000003fffffffff`）。

### 3.2 执行

只有两步，**不需要往路由器上传任何文件**：

1. 用记事本 / VS Code 打开仓库里的 [`device/extra/ssh-escape.sh`](../device/extra/ssh-escape.sh)，把第 16 行

   ```sh
   PUBKEY="ssh-rsa AAAAB3NzaC1yc2E_REPLACE_ME your@your-pc"
   ```

   换成 3.1 复制的那**一整行**公钥（保留 `ssh-rsa ` 前缀和引号）。

2. 全选 → 复制 → 粘进 SimpleDocker 的**容器终端** → 回车。

脚本自己会拒绝没有替换公钥的运行（会提示 `请先把本文件里的 PUBKEY 换成你自己的公钥`），所以不怕贴错版本。

> 想先确认脚本到底会做什么、又不想真的执行？在这段脚本第一行前面加 `BE7000_DRYRUN=1 ` 再粘进容器终端，它只会生成 payload 并把内容打印出来，不挂 cgroup、不触发。

脚本做四件事（每一步都会打日志，方便你核对）：

| 步骤 | 动作 | 你能看到的证据 |
| --- | --- | --- |
| 1 | 容器内挂 cgroup v1 到 `/tmp/cgrp_rw`，建子组并开 `notify_on_release` | `挂载 cgroup v1 OK` |
| 2 | 从 `/proc/mounts` 取 overlay 的 `upperdir`（宿主机路径） | `upperdir=/mnt/...` |
| 3 | 把 payload 写进容器 `/be7000-payload.sh`（宿主上就是 `$upperdir/be7000-payload.sh`），并把它设为 `release_agent` | `payload 就位` |
| 4 | 往 `cgroup.procs` 写一个短命进程，触发内核回调 → payload 以**宿主 root** 执行 | `已触发，等待宿主执行…` |

payload 在宿主机上做的事：

```sh
nvram set ssh_en=1 && nvram commit
sed -i 's/channel=.*/channel="debug"/g' /etc/init.d/dropbear
mkdir -p /data/ssh_persist && chmod 700 /data/ssh_persist
# 写入你的公钥 + 备份 dropbear 主机密钥
# 注册 UCI firewall include + 每分钟 cron 兜底（重启自动重开）
/etc/init.d/dropbear restart
```

### 3.3 验证成功

在**容器终端里**（不用退出容器）执行：

```sh
# 宿主机上的证据文件，payload 会把结果写在这里
cat /tmp/be7000-escape.log 2>/dev/null
```

或者更直接——回到你自己的电脑：

```powershell
Test-NetConnection 192.168.31.1 -Port 22
```

`TcpTestSucceeded : True` 就说明 22 端口开了。

> 如果 `TcpTestSucceeded : False`：看容器里的 `/tmp/be7000-escape.log`；日志常落在宿主机的 `/tmp`，容器里看不到属正常——那就看 `/data/ssh_persist/` 有没有被创建出来（在 SimpleDocker 的「文件」里能浏览宿主机目录时）。

---

## 4 持久化：重启后仍然能连

**为什么必须做**：`/etc` 是 ramfs（重启清空），小米开机时用原厂逻辑启动 Dropbear → 你不打补丁它就是关的。真正持久的是 `/data`（ubifs 分区）。

### 4.1 目录布局（`install.sh --with-ssh-persist` 会自动建好）

```
/data/ssh_persist/                  700
├── authorized_keys                 600   你的公钥（一把就够）
├── dropbear_rsa_host_key           600   Dropbear 主机密钥（固定它，客户端不报指纹变化）
└── init.sh                         700   每次开机重打补丁的脚本
```

`init.sh` 的工作（源码见 `device/extra/ssh_persist_init.sh`，64 行）：

1. 校验两个密钥文件非空；
2. 把 `/etc/dropbear/{dropbear_rsa_host_key,authorized_keys}` 换成指向 `/data/ssh_persist/` 的**软链**；
3. `nvram set ssh_en=1`；
4. `sed -i 's/channel=.*/channel="debug"/g' /etc/init.d/dropbear`；
5. `restart` 并最多轮询 10 秒确认 22 端口在听；
6. 成功 touch `/tmp/ssh_persist.ready`，失败写 `/tmp/ssh_persist.log`。

### 4.2 两个触发点（双保险）

```sh
# ① UCI firewall include：开机时 procd 会执行它（此时 /data 已挂载）
uci add firewall include >/dev/null
uci set firewall.@include[-1].type='script'
uci set firewall.@include[-1].path='/data/ssh_persist/init.sh'
uci set firewall.@include[-1].enabled='1'
uci commit firewall

# ② crontab 兜底：就算 include 没跑，1 分钟内也会被拉起来
echo '* * * * * /data/ssh_persist/init.sh' >> /etc/crontabs/root
/etc/init.d/cron restart
```

> `/etc/crontabs` 在持久分区（`ubi1:cfg`），所以这条 cron 重启不丢。

### 4.3 验证持久化（**必做**）

```sh
# 记下当前 boot_id
cat /proc/sys/kernel/random/boot_id

reboot
# 等 2 分钟，路由器起来后：
ssh -o BatchMode=yes root@192.168.31.1 'cat /proc/sys/kernel/random/boot_id'
```

`boot_id` 变了（确实重启过）、SSH 还能免密进来 → 持久化成立。

本机实测结果（两次整机重启）：

| 检查项 | 结果 |
| --- | --- |
| 第一次重启后 boot_id | `a3471d87` → `13c44274`（确实重启）✅ |
| 第二次重启后 boot_id | `13c44274` → `6b7f0808` ✅ |
| 重启后 22 端口 | 自动监听 `0.0.0.0:22` 与 `[::]:22` ✅ |
| 免密登录 | `BatchMode=yes` 直接成功 ✅ |
| 主机密钥指纹 | `SHA256:Hh8iRT83fGfuJ98OMIYH+MzBBJi4GcsXp6lrtNPvwV8` 两次重启均未变 ✅ |
| UCI 钩子 | 重启后仍在 `/etc/config/firewall` ✅ |

---

## 5 客户端配置（连上去）

### 5.1 `~/.ssh/config`

```
Host be7000
    HostName 192.168.31.1
    User root
    Port 22
    IdentityFile ~/.ssh/be7000
    IdentitiesOnly yes
    HostKeyAlgorithms +ssh-rsa
    PubkeyAcceptedKeyTypes +ssh-rsa
    PreferredAuthentications publickey,password
```

配好后：`ssh be7000`。

- **Windows 自带 OpenSSH 7.7** 只认 `PubkeyAcceptedKeyTypes`；升到 8.5+ 后新名字是 `PubkeyAcceptedAlgorithms`（旧名仍兼容）。
- `+ssh-rsa` 是**必须的**：新客户端默认禁用 `ssh-rsa`（SHA-1）签名，而老 Dropbear 只会这个。

### 5.2 安卓 / iOS

用 Termius、JuiceSSH 等，填 IP `192.168.31.1`、端口 22、用户 `root`、私钥导入。同样要允许 `ssh-rsa`。

---

## 6 验收清单（装完照这个打勾）

```sh
netstat -ntl | grep ':22'                    # ① 22 在监听
nvram get ssh_en                             # ② 输出 1
ls -l /etc/dropbear/                         # ③ 两个文件都是软链 → /data/ssh_persist/
ls -l /data/ssh_persist/                     # ④ 三个文件都在，权限 600/600/700
uci show firewall | grep ssh_persist         # ⑤ include 存在且 enabled=1
grep ssh_persist /etc/crontabs/root          # ⑥ cron 兜底行在
/etc/init.d/dropbear status                  # ⑦ 显示 running
```

客户端侧：

```sh
ssh -o BatchMode=yes root@192.168.31.1 'uname -a; df -k /data'
```

八项全过 → 这一步完成，**可以回到 README 走 `install.sh`**。

---

## 7 回滚（不想开 SSH 了）

```sh
uci -q delete firewall.ssh_persist && uci commit firewall
sed -i '/ssh_persist/d' /etc/crontabs/root
nvram set ssh_en=0 && nvram commit
mv /data/ssh_persist /data/ssh_persist.disabled
/etc/init.d/dropbear stop
```

恢复：目录改回原名 → 重新注册 UCI include → 手动跑一次 `/data/ssh_persist/init.sh`。

> 回滚前先确认 Web 后台（`192.168.31.1`）能正常登录——别把自己关在门外。

---

## 8 常见问题

**Q1：`ssh` 卡在 `expecting SSH2_MSG_KEX_ECDH_REPLY` / 连上没反应？**
本机确实遇到过：22 端口开着，但 KEX 阶段卡死（dropbear 只有一个实例、熵池 3400+、`9001/9002/3000` 服务都正常）。**这跟本文的开关无关**，是 Dropbear 自身在特定状态下的问题。三条应对：
1. 重启 Dropbear：`/etc/init.d/dropbear restart`；
2. 换用 ttyd：浏览器开 `http://192.168.31.1:9003`（本项目装好后就有），是等价的 shell；
3. 用本项目自带的 HTTP 通道：`POST /cgi-bin/console`（见 [TROUBLESHOOTING.md](TROUBLESHOOTING.md)）。
本项目的所有部署动作都**不依赖 SSH**，卡住不影响使用。

**Q2：客户端报 `no matching host key type found` 或 `Permission denied (publickey)`？**
在 `~/.ssh/config` 里加 `HostKeyAlgorithms +ssh-rsa` 与 `PubkeyAcceptedKeyTypes +ssh-rsa`；确认公钥是 RSA 2048、并且整行（含 `ssh-rsa ` 前缀）写进了 `authorized_keys`。

**Q3：连上后提示 `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!`？**
固件升级或恢复出厂会重新生成 Dropbear 主机密钥。确认是你自己的设备后：`ssh-keygen -R 192.168.31.1`。做了持久化并固定了 `dropbear_rsa_host_key` 的机器不会再出现。

**Q4：固件升级后会失效吗？**
大概率不会：密钥、`init.sh`、UCI include、cron 都在 `/data`。**恢复出厂 / 清除数据 / 刷第三方 OpenWrt 会失效**，需要重做本文。升级后自查三项：`ls /data/ssh_persist`、`uci show firewall | grep ssh_persist`、`nvram get ssh_en`。

**Q5：容器逃逸失败，`release_agent` 写不进去？**
说明该容器的 cgroup 是 v2 或没有 `CAP_SYS_ADMIN`。换一个基于 alpine 的容器试试（`docker run -it --privileged alpine sh` 在小米 Docker 里通常可用）；或者在 SimpleDocker 里新建一个带 `--privileged` 的容器再执行本文第 3 节。

**Q6：会不会被小米远程禁用？**
没有这种机制。但每次 OTA 升级都可能改 Dropbear 的启动条件，所以持久化脚本里对 `channel` 的处理是「无条件改成 debug」，比写死某个版本更耐升级。

---

## 9 安全红线

- 路由器 `root` 密码**不能为空**（Dropbear 默认开着密码登录，空密码等于门开着）；
- **22 端口不要映射到公网**，本项目也不做端口转发；
- `authorized_keys` 里只放你自己的公钥，用完即删；
- 私钥不要提交到任何仓库（本仓库 `.gitignore` 已排除 `*.pem`/`id_*`）；
- 开 SSH 之后，登录路由器的人等于拿到全部能力 —— 这也是本项目 README 里「**能登录 SimpleDocker 的人就拥有 root**」那句警告的由来。

---

## 10 参考来源

完整链接清单（含当时引用了什么、核实状态）见 [REFERENCES.md](REFERENCES.md)。
