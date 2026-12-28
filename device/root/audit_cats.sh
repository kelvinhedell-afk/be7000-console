#!/bin/sh
# audit_cats.sh — 兼容入口：旧版这里用子串搜索猜分类，现统一委托给 recat.sh（按包名核对官方分类）
exec /data/monitor/recat.sh all "${1:-80}"
