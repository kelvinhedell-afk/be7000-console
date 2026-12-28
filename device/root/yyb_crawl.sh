#!/bin/sh
# yyb_crawl.sh — 已停用（保留文件仅为兼容旧 crontab 不报错）。
# 停用原因：应用宝 similar-app-list 接口会混入推广位 App，旧脚本把「种子应用分类」直接套到这些推广位包名上，
# 并向 apps.tsv 写入 domains 为空的包名 id 行（累计 746 行），造成特征库大面积分类错误与重复。
# 请使用 install.sh 更新后的 crontab（已移除本任务）；手动导入请走面板「特征库 → 搜索应用宝/Play 商店」，该入口按包名精确匹配分类与图标。
exit 0
