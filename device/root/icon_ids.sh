#!/bin/sh
# icon_ids.sh — 输出特征库中所有「可展示图标」的去重 ID 列表（apps + custom + app_domains.tsv 的 @app 服务卡）
MON=${MON_DIR:-/data/monitor}
awk -F'|' '
  FILENAME ~ /app_domains\.tsv$/ {
    if ($1 == "@app" && $2 != "") { if (!s[$2]++) print $2 }
    next
  }
  NF >= 2 && $1 != "" { if (!s[$1]++) print $1 }
' "$MON/apps.tsv" "$MON/custom-apps.tsv" "$MON/app_domains.tsv" 2>/dev/null \
  | awk '/^[A-Za-z0-9][A-Za-z0-9_.-]*$/'
