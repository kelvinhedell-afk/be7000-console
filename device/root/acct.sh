#!/bin/sh
ACC=/data/monitor/acct
LOCK=/tmp/acct.lock
if ! mkdir "$LOCK" 2>/dev/null; then
  # 锁持有者被强杀时会留下目录（/tmp 只有重启才清），旧写法会永久卡死 acct：
  # 超过 120s 视为残留，清掉重抢。
  lt=$(date -r "$LOCK" +%s 2>/dev/null || echo 0)
  nw=$(date +%s)
  if [ "$lt" -gt 0 ] && [ $((nw - lt)) -gt 120 ]; then
    rmdir "$LOCK" 2>/dev/null
    mkdir "$LOCK" 2>/dev/null || exit 0
  else
    exit 0
  fi
fi
mkdir -p "$ACC"
DAY=$(date +%Y-%m-%d)
HOUR=$(date +%H)
BASE="$ACC/base-$DAY.tsv"
CUR="$ACC/cur.tsv"
LAST="$ACC/last.tsv"
FLOW="$ACC/flow-$DAY.tsv"

# ── 设备流量来源：ctmon.sh（conntrack 字节计数）───────────────────────────────
# 原 iptables XQ_UP/XQ_DOWN 在小米原厂固件下严重漏计：qca_nss_sfe / qca_nss_ppe / ecm 的
# 硬件加速会把已建立的转发流卸载出 netfilter，FORWARD 链只数到慢路径首包；Clash 的
# REDIRECT 走本机 NAT，也不经过 FORWARD。实测 WAN 今日 4.87 GB 而 XQ 合计只有 84 MB。
# ctmon.sh 每 3 秒遍历 /proc/net/nf_conntrack 按连接算字节增量，写入 /tmp/ctmon/tot.tsv
# （ip<TAB>up<TAB>down，IPv6 经邻居表 MAC 归并到 IPv4），这里直接读它作为累计计数。
# 计量源切换后旧的 XQ 基准（base/last）与 conntrack 计数不可比，清一次以免今日/速率错乱。
if [ ! -f "$ACC/.src-ct" ]; then
  rm -f "$LAST" "$BASE"
  : > "$ACC/.src-ct"
fi
if [ -x /data/monitor/ctmon.sh ]; then
  # ctmon 是常驻进程：必须后台起，前台调用会把 acct 卡死并占住 /tmp/acct.lock
  # （2026-12-30 曾因此导致 06:55 之后 17 小时没有任何 flow/hist）
  ( /data/monitor/ctmon.sh >/dev/null 2>&1 & )
fi
TOT=/tmp/ctmon/tot.tsv
if [ -s "$TOT" ]; then
  cp "$TOT" "$CUR.tmp" && mv -f "$CUR.tmp" "$CUR"
fi

if [ -s "$LAST" ] && [ -s "$CUR" ]; then
  awk -v lf="$LAST" -v cf="$CUR" -v d="$DAY" -v h="$HOUR" 'BEGIN {
    while ((getline l < lf) > 0) { split(l, a, "\t"); lu[a[1]] = a[2]; ld[a[1]] = a[3] }
    while ((getline l < cf) > 0) {
      split(l, a, "\t")
      du = a[2] - ((a[1] in lu) ? lu[a[1]] : a[2])
      dd = a[3] - ((a[1] in ld) ? ld[a[1]] : a[3])
      # 计数器被重置（规则重排/重启）时 cu < 上次值：这时的增量就是 cu 本身，
      # 直接丢弃会让整段流量凭空消失。
      if (du < 0) du = a[2]
      if (dd < 0) dd = a[3]
      # %.0f：BusyBox awk 的 %d 是 32 位，增量超过 2 GB 会被夹到 2147483647
      if (du > 0 || dd > 0) printf "%s\t%s\t%s\t%.0f\t%.0f\n", d, h, a[1], du, dd
    }
  }' >> "$FLOW"
fi
cp "$CUR" "$LAST" 2>/dev/null

# IP → MAC 当日映射（流量统计下钻按终端显示；租约/邻居表快照，去重追加）
M2I=/tmp/ctmon/mac2ip.tsv
if [ -s "$M2I" ]; then
  awk '{ mac=toupper($1); ip=$2; if (ip != "" && mac != "" && mac != "00:00:00:00:00:00") print ip "\t" mac }' "$M2I" > /tmp/ipmac.new.$$
  if [ -f "$ACC/ipmac-$DAY.tsv" ]; then
    cat "$ACC/ipmac-$DAY.tsv" /tmp/ipmac.new.$$ | sort -u > /tmp/ipmac.merge.$$
  else
    sort -u /tmp/ipmac.new.$$ > /tmp/ipmac.merge.$$
  fi
  if [ -s /tmp/ipmac.merge.$$ ]; then cp /tmp/ipmac.merge.$$ "$ACC/ipmac-$DAY.tsv"; fi
  rm -f /tmp/ipmac.new.$$ /tmp/ipmac.merge.$$
fi

if [ ! -f "$BASE" ] && [ -s "$CUR" ]; then
  for f in $(ls "$ACC"/base-*.tsv 2>/dev/null); do
    [ "$f" = "$BASE" ] && continue
    d=$(echo "$f" | sed 's|.*/base-||; s|\.tsv||')
    awk -v bf="$f" -v cf="$CUR" 'BEGIN {
      while ((getline l < bf) > 0) { split(l, a, "\t"); bu[a[1]] = a[2]; bd[a[1]] = a[3] }
      while ((getline l < cf) > 0) { split(l, a, "\t"); printf "%s\t%.0f\t%.0f\n", a[1], a[2] - bu[a[1]], a[3] - bd[a[1]] }
    }' > "$ACC/hist-$d.tsv"
    rm -f "$f"
  done
  cp "$CUR" "$BASE"
fi

# 注意：本机 BusyBox 1.25.1 的 find 不支持 -mtime（会直接报 unrecognized），
# 旧写法 `find -mtime +14 -delete 2>/dev/null` 一直静默失败，导致 flow 永不清理。
# 改为按文件名日期序裁剪：ISO 日期文件名排序即时间序，保留最新 N 个。
prune_keep() {
  pat=$1
  keep=$2
  n=$(ls $ACC/$pat 2>/dev/null | wc -l)
  [ "$n" -le "$keep" ] && return 0
  ls $ACC/$pat 2>/dev/null | sort | head -n $((n - keep)) | while read -r f; do
    rm -f "$f"
  done
}
prune_keep 'flow-*.tsv' 14
prune_keep 'hist-*.tsv' 30
prune_keep 'ipmac-*.tsv' 30
rmdir "$LOCK" 2>/dev/null
exit 0
