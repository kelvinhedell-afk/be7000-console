#!/bin/sh
# Docker 守护：dockerd 不在就拉起（重启后 USB 挂载慢会错过开机启动）
if ps w | grep -q "[d]ockerd"; then exit 0; fi
logger -t docker-guard "dockerd down, starting mi_docker"
/etc/init.d/mi_docker start >/dev/null 2>&1
exit 0
