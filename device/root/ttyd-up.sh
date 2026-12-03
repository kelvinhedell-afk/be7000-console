#!/bin/sh
BIN=@USB@/docker/ttyd/ttyd
[ -x "$BIN" ] || exit 0
iptables -w 2 -C INPUT -p tcp --dport 9003 -s @LAN@.0/24 -j ACCEPT 2>/dev/null || iptables -w 2 -I INPUT 1 -p tcp --dport 9003 -s @LAN@.0/24 -j ACCEPT
iptables -w 2 -C INPUT -p tcp --dport 9003 -j DROP 2>/dev/null || iptables -w 2 -I INPUT 2 -p tcp --dport 9003 -j DROP
netstat -ntl 2>/dev/null | grep -q ':9003 ' && exit 0
start-stop-daemon -S -b -x "$BIN" -- -p 9003 -W /bin/sh
exit 0
