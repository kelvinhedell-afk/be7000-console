#!/bin/sh
# 启动面板用的轻量 HTTP 服务（uhttpd，监听 9002）。
#
# 各参数为什么这么设（踩过坑，别随手改回默认）：
#   -t 600   脚本超时 600 秒。备份包上传/导入需要长连接（170MB 周备约 2 分钟 + 校验），
#            默认 60s 会在大包传到一半时被掐断。
#   -n 16    最多 16 个并发脚本请求（默认 3）。首屏十几个 CGI 同时发，默认值会排队到超时。
#   -N 256   最多 256 个并发连接（默认 100）。
#   -k 1     HTTP keep-alive 空闲超时 1 秒。CGI 模式下连接在 OPTIONS / 异常响应之后会被毒化，
#            浏览器把死连接放回池子继续派发 → 整站 6-12 秒卡死。缩短空闲回收能显著降低触发窗口。
#            根治手段是前端不再发 Authorization 头（考古见 docs/VISITS.md 第 3 节）。
#   -h/-x/-I 文档根 / CGI 前缀 / 默认首页。
[ -x /usr/sbin/uhttpd ] || exit 0
netstat -ntl 2>/dev/null | grep -q ':9002 ' && exit 0
/usr/sbin/uhttpd -p 0.0.0.0:9002 -h /data/monitor/www -x /cgi-bin -I index.html -t 600 -n 16 -N 256 -k 1
exit 0
