#!/bin/sh
# Start the lightweight metrics HTTP server used by the SimpleDocker monitor panel.
# -t 600: 备份包上传/导入需要长连接（170MB 周备约 2 分钟 + 校验），默认 60s 会被掐断
[ -x /usr/sbin/uhttpd ] || exit 0
netstat -ntl 2>/dev/null | grep -q ':9002 ' && exit 0
/usr/sbin/uhttpd -p 0.0.0.0:9002 -h /data/monitor/www -x /cgi-bin -I index.html -t 600 -n 4 -N 128
exit 0
