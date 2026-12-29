#!/bin/sh
# 兼容入口：只构建 metrics（见 scripts/build-rust.sh，默认构建 metrics + ctmon）
exec "$(dirname "$0")/build-rust.sh" metrics
