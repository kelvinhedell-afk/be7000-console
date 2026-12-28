#!/bin/sh
# domain_rules_sync.sh — 把 app_domains.tsv 里的域名规则同步进 apps.tsv / custom-apps.tsv 第 5 列（逗号分隔 domains）
# 目的：
#   1) policy.sh（按应用拉黑）与 Activity 读取的都是 TSV 第 5 列，补齐后策略才真正覆盖精确规则里的域名；
#   2) drop 规则把错位域名（如挂在微信里的 docs.qq.com）从 TSV 第 5 列移除；
#   3) 幂等：多次执行结果完全一致；只改第 5 列，绝不改 id/name/pkg/cat，不新增 TSV 行（避免稀释图标率/改变自检口径）。
# 用法：domain_rules_sync.sh [--dry-run]

set -u
MON=${MON_DIR:-/data/monitor}
RULES=$MON/app_domains.tsv
APPS=$MON/apps.tsv
CUSTOM=$MON/custom-apps.tsv
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1
[ -f "$RULES" ] || exit 0

sync_one() {
  src="$1"
  [ -f "$src" ] || return 0
  out="/tmp/.drsync.$$"
  awk -F'|' -v RULES="$RULES" '
  BEGIN {
    # 读取 app_domains.tsv（注意：awk 处理含中文 UTF-8 字节安全，只按 ASCII 分隔符切）
    while ((getline rl < RULES) > 0) {
      sub(/\r$/, "", rl)
      if (rl == "" || rl ~ /^#/) continue
      n = split(rl, f, "|")
      if (n < 4 || f[1] ~ /^@/) continue
      t = f[1]; kind = f[2]; val = f[3]
      gsub(/^[ \t]+|[ \t]+$/, "", val)
      if (kind == "suffix") {
        d = tolower(val); sub(/^\*\./, "", d); sub(/\.+$/, "", d)
        if (d != "") addRules[t] = (addRules[t] == "" ? "" : addRules[t] ",") d
      } else if (kind == "drop") {
        d = tolower(val); sub(/\.+$/, "", d)
        if (d != "") dropRules[t] = (dropRules[t] == "" ? "" : dropRules[t] ",") d
      }
    }
    close(RULES)
  }
  function has_in_list(csv, d,   i, m, a) {
    m = split(csv, a, ",")
    for (i = 1; i <= m; i++) if (tolower(a[i]) == tolower(d)) return 1
    return 0
  }
  function apply_rules(id, pkg, doms,   out, i, m, a, d, changed, t) {
    # 先收集当前行所有归属 key（id 与 pkg）
    # 1) 执行 drop（针对 id 或 pkg 的）
    m = split(doms, a, ",")
    out = ""
    for (i = 1; i <= m; i++) {
      d = a[i]
      gsub(/^[ \t]+|[ \t]+$/, "", d)
      if (d == "") continue
      if (has_in_list(dropRules[id], d) || (pkg != "" && has_in_list(dropRules[pkg], d))) { changed = 1; continue }
      if (has_in_list(out, d)) { changed = 1; continue }  # 去重
      out = (out == "" ? "" : out ",") d
    }
    # 2) 执行 suffix add（针对 id 或 pkg 的）
    # 注意：drop 优先级最高 —— 若某域被该 target drop，跳过 add
    if (addRules[id] != "") {
      n = split(addRules[id], a, ",")
      for (i = 1; i <= n; i++) {
        d = a[i]; gsub(/^[ \t]+|[ \t]+$/, "", d)
        if (d == "") continue
        if (has_in_list(dropRules[id], d) || (pkg != "" && has_in_list(dropRules[pkg], d))) continue
        if (!has_in_list(out, d)) { out = (out == "" ? "" : out ",") d; changed = 1 }
      }
    }
    if (pkg != "" && addRules[pkg] != "") {
      n = split(addRules[pkg], a, ",")
      for (i = 1; i <= n; i++) {
        d = a[i]; gsub(/^[ \t]+|[ \t]+$/, "", d)
        if (d == "") continue
        if (has_in_list(dropRules[id], d) || has_in_list(dropRules[pkg], d)) continue
        if (!has_in_list(out, d)) { out = (out == "" ? "" : out ",") d; changed = 1 }
      }
    }
    return out
  }
  NF >= 4 && $1 !~ /^#/ {
    $5 = apply_rules($1, $3, $5)
    # 保留原始 5 列结构（第 6 列若存在原样保留）
    line = $1 "|" $2 "|" $3 "|" $4 "|" $5
    for (i = 6; i <= NF; i++) line = line "|" $i
    print line
    next
  }
  { print }
  ' OFS='|' "$src" > "$out"
  h1=$(md5sum "$src" 2>/dev/null | cut -d' ' -f1)
  h2=$(md5sum "$out" 2>/dev/null | cut -d' ' -f1)
  if [ "$h1" != "$h2" ]; then
    if [ "$DRY" = 1 ]; then
      nchg=$(diff "$src" "$out" 2>/dev/null | grep -c '^<')
      echo "[dry-run] $src will change $nchg lines"
    else
      cat "$out" > "$src.tmp" && chmod 644 "$src.tmp" && mv -f "$src.tmp" "$src"
      echo "synced: $src"
    fi
  fi
  rm -f "$out" "$src.tmp"
}

sync_one "$APPS"
sync_one "$CUSTOM"
exit 0
