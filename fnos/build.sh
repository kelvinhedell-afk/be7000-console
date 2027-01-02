#!/bin/sh
# 在 fnOS 设备（已装 fnpack）上打包 BE7000 Console 应用：
#   sh fnos/build.sh            # 本地未签名包（仅本机/手动安装用）
# 产物：fnos/be7000console.fpk
# 前提：先在本机用 tools/build-fnos.ps1 构建前端并同步到 fnos/app/docker/html。
set -eu
cd "$(dirname "$0")"

# Windows 上编辑过的脚本统一去掉 CRLF，否则 fnOS 执行 cmd/* 会报 /bin/bash^M
find . -type f \( -name 'main' -o -name '*_init' -o -name '*_callback' -o -name '*.sh' \) \
    -exec sed -i 's/\r$//' {} + 2>/dev/null || true
chmod +x cmd/main cmd/*_init cmd/*_callback cmd/beconfig.sh 2>/dev/null || true

if [ ! -f app/docker/html/index.html ]; then
    echo "[错误] 缺少 app/docker/html/index.html；请先在本机运行 tools/build-fnos.ps1" >&2
    exit 1
fi

fnpack build --nosign
echo ""
echo "完成。安装示例（root）："
echo "  appcenter-cli install-fpk ./be7000console.fpk --env /path/config.env"
