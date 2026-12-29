# 兼容入口：只构建 metrics（见 scripts/build-rust.ps1，默认构建 metrics + ctmon）
param([string]$Target = 'aarch64-unknown-linux-musl')
& (Join-Path $PSScriptRoot 'build-rust.ps1') -Crates metrics -Target $Target
