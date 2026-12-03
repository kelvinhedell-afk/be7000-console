# 部署细节

`install.sh` 覆盖了 90% 的情况。本文讲：**它到底做了什么**，以及**手动部署要几步**（换个非小米设备、或想自己控制每一步时用）。

## 0 前置条件

| 项 | 要求 | 检查命令 |
| --- | --- | --- |
| 设备 | 小米路由器，aarch64（BE7000 / BE6500 Pro 等） | `uname -m` |
| 固件 | OpenWrt 18.06+（原厂 miwifi 亦可） | `cat /etc/openwrt_release` |
| 持久分区 | `/data` 可写，建议 ≥ 8 MB 空闲 | `df -k /data` |
| Docker | 原厂 Docker 已启用（`/mnt/usb-*/mi_docker`） | `ls /mnt/usb-*/mi_docker/docker-binaries/docker` |
| U 盘 | 已挂载，建议 ≥ 8 GB | `ls /mnt/usb-*` |
| Shell | 能进 shell（SSH 或 ttyd） | `ssh root@<ip>` |

没有 SSH？先在路由器后台开 SSH（部分固件需要 `nvram set ssh_en=1`，或用本项目 `--with-ssh-persist` 之便）。

## 1 install.sh 做了什么

按顺序 7 步：

1. **前置检查**：`/data` 存在且空闲 ≥ 8 MB、`device/` 完整、架构告警
2. **探测**：U 盘（优先挑含 `mi_docker` 的那个）、网段（`ip route` → `br-lan` 的 IPv4 → 取前三段）、面板目录（`$USB/panel`）
3. **备份原状**：`/etc/crontabs/root` 在改之前会被读入内存做去重判断（不覆盖已有行）
4. **部署**：`tar` 管道把 `device/{root,www,v2}` 解到 `/data/monitor/{,www,v2}`
5. **替换占位符**：把所有脚本文本里的 `@USB@` / `@LAN@` / `@ADMIN_PASS@` 换成真实值
6. **生成配置**：`.selftest_auth`、`links.tsv`、`nas.conf`（若不存在）、`notify.conf`（若不存在）
7. **Docker + cron + 启动 + 自检**

关键设计：**已存在的 `nas.conf` / `notify.conf` 不会被覆盖**，所以重复执行安装是安全的。

## 2 手动部署（不用 install.sh）

假设：U 盘 `/mnt/usb-abc123`，网段 `192.168.31`，本仓库在 `/mnt/usb-abc123/be7000-console`。

```sh
R=/mnt/usb-abc123
M=/data/monitor
SRC=$R/be7000-console

# 1) 建目录
mkdir -p $M $M/www $M/acct $M/v2

# 2) 拷文件
( cd $SRC/device/root && tar -cf - . ) | ( cd $M && tar -xf - )
( cd $SRC/device/www  && tar -cf - . ) | ( cd $M/www && tar -xf - )
( cd $SRC/device/v2   && tar -cf - . ) | ( cd $M/v2 && tar -xf - )

# 3) 替换占位符（注意用 | 作分隔符，避免路径里的 / 冲突）
for f in $M/*.sh $M/*.js; do
  sed -i -e "s|@USB@|$R|g" -e "s|@LAN@|192.168.31|g" \
         -e "s|@ADMIN_PASS@|admin|g" -e "s|@ADMIN_PASS_URLENC@|admin|g" "$f"
done
for f in $M/www/* $M/www/cgi-bin/*; do
  [ -f "$f" ] && sed -i -e "s|@USB@|$R|g" -e "s|@LAN@|192.168.31|g" \
                        -e "s|@ADMIN_PASS@|admin|g" "$f"
done

# 4) 权限
chmod 755 $M/*.sh $M/www/cgi-bin/*
chmod 644 $M/*.js $M/www/*.html $M/www/*.json

# 5) 图标软链
mkdir -p $R/panel/icons $R/panel/zash $R/panel/devicons-lib
ln -sfn $R/panel/icons        $M/www/icons
ln -sfn $R/panel/zash         $M/www/zash
ln -sfn $R/panel/devicons-lib $M/www/icons-lib

# 6) 凭据与配置
printf 'admin:%s\n' 'admin' > $M/.selftest_auth && chmod 600 $M/.selftest_auth
cp $SRC/config/nas.conf.example    $M/nas.conf    && chmod 600 $M/nas.conf
cp $SRC/config/notify.conf.example $M/notify.conf && chmod 600 $M/notify.conf

# 7) cron（追加，不覆盖）
cat >> /etc/crontabs/root <<'EOF'
*/10 * * * * /data/monitor/ensure.sh
*/5 * * * * /data/monitor/acct.sh
* * * * * /data/monitor/policy.sh
*/2 * * * * /data/monitor/ttyd-up.sh
* * * * * /data/monitor/wanstat.sh
*/10 * * * * /data/monitor/devnames.sh
*/5 * * * * /data/monitor/docker-guard.sh
20 4 * * * /data/monitor/yyb_crawl.sh
40 4 * * * /data/monitor/icon_audit.sh 40
*/5 * * * * /data/monitor/acct6.sh
30 5 * * * /data/monitor/audit_cats.sh 80
40 5 * * * /data/monitor/recat.sh custom
10 6 * * * /data/monitor/selftest.sh
*/15 * * * * /data/monitor/miot.sh 4
35 3 * * * /data/monitor/backup.sh run
EOF
/etc/init.d/cron reload

# 8) 启动
sh $M/start.sh
sh $M/ttyd-up.sh

# 9) 验证
netstat -ntl | grep -E ':900[123] '
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:9002/
sh $M/selftest.sh | tail -20
```

## 3 Docker 与镜像

### 3.1 引擎从哪来

小米原厂的 `mi_docker` 服务会提供引擎二进制（`docker`、`dockerd`、`containerd`、`runc` 等，约 243 MB）和启动脚本。本项目**不自带引擎**，只用它。

如果你的设备没有原厂 Docker：

- 小米路由器：后台开启「Docker」开关，或装 `mi_docker` 服务
- 其他 OpenWrt：`opkg install dockerd` 或参考 [docs/TROUBLESHOOTING.md](TROUBLESHOOTING.md#没有原厂-docker-怎么办)

### 3.2 镜像

需要三个：

| 镜像 | 用途 | 大小 |
| --- | --- | --- |
| `simple-docker:0.0.7.3` | 9001 面板后端 | 67 MB |
| `adguard/adguardhome:latest` | 可选，DNS 去广告 | 78 MB |
| `alpine:3.20` | 可选，临时容器 | 9 MB |

两种来源：

```sh
# a) 联网拉（需要能访问 registry，或配好镜像加速）
docker pull <registry>/simple-docker:0.0.7.3
docker tag  <registry>/simple-docker:0.0.7.3 simple-docker:0.0.7.3

# b) 离线导入（推荐，包在项目 release 里）
docker load -i be7000-images.tar.gz
```

`be7000-images.tar.gz` 由 `backup.sh` 的周备产出（`p-images` 组，约 85 MB）。

### 3.3 起容器

```sh
docker run -d --name simple-docker --restart always \
  -p 9001:4050 \
  -v /var/run/docker.sock:/var/run/docker.sock \
  simple-docker:0.0.7.3
```

然后投放前端：

```sh
S=/app/SimpleDocker/static
docker exec simple-docker sh -c "rm -rf $S/assets $S/v2; mkdir -p $S/v2"
docker cp /data/monitor/v2/. simple-docker:$S/v2/
docker exec simple-docker sh -c "cp -r $S/v2/assets $S/assets; cp $S/v2/index.html $S/index.html"
```

## 4 端口一览

| 端口 | 服务 | 需要放行 |
| --- | --- | --- |
| 9001 | 面板（simple-docker） | 是 |
| 9002 | CGI 层（uhttpd） | 是 |
| 9003 | 终端（ttyd） | 可选（默认只允许内网） |
| 3000 | AdGuard Home | 可选 |
| 5353 | AdGuard DNS（被 nat 重定向） | 否（本机） |

防火墙放行（小米固件）：

```sh
# /etc/config/firewall 里加 include，或直接
iptables -I INPUT -p tcp --dport 9001 -j ACCEPT
iptables -I INPUT -p tcp --dport 9002 -j ACCEPT
```

注意 `/etc` 是 ramfs，重启丢失 —— 见 [TROUBLESHOOTING.md](TROUBLESHOOTING.md#重启后配置没了)。

## 5 卸载

```sh
sh uninstall.sh --dry-run    # 先看它要删什么
sh uninstall.sh              # 真删（保留 U 盘备份与图标库）
sh uninstall.sh --keep-docker --keep-monitor   # 只清 cron 与自启
```

## 6 跨机迁移

见 [BACKUP_RESTORE.md](BACKUP_RESTORE.md#5-换一台路由器)。核心：备份包里带着引擎二进制与恢复器，新机器只要有 `/data` 和 U 盘就能自举。
