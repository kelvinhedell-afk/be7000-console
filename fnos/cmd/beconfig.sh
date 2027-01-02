#!/bin/bash
# 生成运行时配置：
#   $TRIM_PKGVAR/config.js   —— 前端 window.__BE_CONFIG__（网关前缀 + 路由器地址）
#   $TRIM_PKGVAR/nginx.conf  —— nginx 反向代理配置（nginx 容器挂载为 default.conf）
# 由 cmd/main、cmd/install_callback、cmd/config_callback source 后调用 be_write_config。
# 输入：环境变量 router_ip / router_http_port / router_cgi_port（来自安装/配置向导）
#       TRIM_PKGVAR（fnOS 运行数据目录）

be_write_config() {
    local RIP="${router_ip:-192.168.31.1}"
    local RHP="${router_http_port:-9001}"
    local RCP="${router_cgi_port:-9002}"
    case "$RIP" in
        *[!0-9A-Za-z.:-]*|"") RIP="192.168.31.1" ;;
    esac
    case "$RHP" in
        *[!0-9]*|"") RHP="9001" ;;
    esac
    case "$RCP" in
        *[!0-9]*|"") RCP="9002" ;;
    esac

    local dir="${TRIM_PKGVAR:-${TRIM_PKGTMP:-/tmp}}"
    mkdir -p "$dir" || return 1

    # 1) config.js —— 前端识别为网关模式（同源 /app/be7000console）
    printf "window.__BE_CONFIG__ = { base: '/app/be7000console', routerHost: '%s' };\n" "$RIP" > "$dir/config.js.tmp" || return 1
    mv -f "$dir/config.js.tmp" "$dir/config.js" || return 1

    # 2) nginx.conf —— 模板用 __RIP__/__RHP__/__RCP__ 占位，避免 shell 展开 nginx 的 $ 变量
    cat > "$dir/nginx.conf.tmp" <<'NGINX_EOF' || return 1
upstream be7000_http { server __RIP__:__RHP__; }
upstream be7000_cgi  { server __RIP__:__RCP__; }

server {
    listen unix:/app/target/app.sock;
    server_name _;

    # 入口无斜杠时补斜杠，保证 index.html 里的相对路径 ./assets/... 正确解析
    location = /app/be7000console { return 301 /app/be7000console/; }

    # 运行时注入的前端配置
    location = /app/be7000console/config.js {
        alias /app/data/config.js;
        default_type application/javascript;
        add_header Cache-Control "no-store";
    }

    # 路由器的 CGI（:9002）
    location ^~ /app/be7000console/cgi-bin/ {
        proxy_pass http://be7000_cgi/cgi-bin/;
        proxy_http_version 1.1;
        proxy_set_header Host __RIP__:__RCP__;
        proxy_set_header Connection "";
        client_max_body_size 0;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_read_timeout 900s;
        proxy_send_timeout 900s;
    }

    # 路由器 SimpleDocker 的 API（:9001）
    location ^~ /app/be7000console/api/ {
        proxy_pass http://be7000_http/api/;
        proxy_http_version 1.1;
        proxy_set_header Host __RIP__:__RHP__;
        proxy_set_header Connection "";
        client_max_body_size 0;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_read_timeout 900s;
        proxy_send_timeout 900s;
    }

    # 旧版 SimpleDocker 界面（:9001/legacy/，可选）
    location ^~ /app/be7000console/legacy/ {
        proxy_pass http://be7000_http/legacy/;
        proxy_http_version 1.1;
        proxy_set_header Host __RIP__:__RHP__;
        proxy_set_header Connection "";
        proxy_read_timeout 300s;
    }

    # 路由器 :9002 上的静态资源：应用图标、图标库、设备图标、favicon 缓存、ShellClash 面板
    location ~ ^/app/be7000console/(icons/|icons-lib/|devicons/|fav/|zash/|apps\.json|agh\.html) {
        rewrite ^/app/be7000console/(.*)$ /$1 break;
        proxy_pass http://be7000_cgi;
        proxy_http_version 1.1;
        proxy_set_header Host __RIP__:__RCP__;
        proxy_set_header Connection "";
        proxy_buffering off;
        proxy_read_timeout 120s;
    }

    # 应用自己的前端（dist 打进包里，挂在 docker/html）
    location /app/be7000console/ {
        rewrite ^/app/be7000console/(.*)$ /$1 break;
        root /app/html;
        try_files $uri $uri/index.html =404;
        add_header Cache-Control "no-cache";
    }

    location / { return 404; }
}
NGINX_EOF

    sed -e "s|__RIP__|$RIP|g" -e "s|__RHP__|$RHP|g" -e "s|__RCP__|$RCP|g" \
        "$dir/nginx.conf.tmp" > "$dir/nginx.conf" || return 1
    rm -f "$dir/nginx.conf.tmp"
    return 0
}
