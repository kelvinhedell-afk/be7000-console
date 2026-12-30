#!/bin/sh
# 逐设备流量计量（conntrack 字节计数）。
# 为什么不用 iptables XQ_UP/XQ_DOWN：小米原厂固件的硬件加速（qca_nss_sfe / qca_nss_ppe / ecm）会把
# 已建立的转发流卸载到硬件，绕过 netfilter，FORWARD 里的 XQ 链只数到慢路径首包（实测 WAN 今日 4.87 GB
# 而设备合计只有 84 MB）；Clash 的 REDIRECT 走本机 NAT，也不经过 FORWARD。
# conntrack 的 bytes 计数器由内核 / ECM 回写，本脚本每 3 秒遍历 /proc/net/nf_conntrack，
# 按连接五元组算增量，归属到设备（IPv4 取源地址；IPv6 经邻居表 MAC 映射回 IPv4），
# 累计写到 /tmp/ctmon/tot.tsv（ip<TAB>up<TAB>down，与 acct/cur.tsv 同格式），每 20 轮检查点到 acct/ct_tot.tsv。
# 只统计“设备 → 非私网”的连接：设备访问路由器自身 / 局域网 / docker 不算 WAN 流量。
# 优先 Rust 常驻采集器（device/root/bin/be7000-ctmon）：进程内读 conntrack，不再每 3 秒 fork awk；
# 二进制不存在时回退到下面的 shell 实现（日志/格式/pidfile 与 Rust 版一致）。
if [ -x /data/monitor/bin/be7000-ctmon ]; then
  exec /data/monitor/bin/be7000-ctmon
fi
ACC=/data/monitor/acct
T=/tmp/ctmon
PIDF=$T/ctmon.pid
mkdir -p "$T" "$ACC" 2>/dev/null
p=$(cat "$PIDF" 2>/dev/null)
if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then exit 0; fi
echo $$ > "$PIDF"
trap 'rm -f "$PIDF"' EXIT
TOT=$T/tot.tsv
PREV=$T/prev.tsv
M2I=$T/mac2ip.tsv
V6=$T/v6mac.tsv
CHECK=$ACC/ct_tot.tsv
if [ ! -s "$TOT" ] && [ -s "$CHECK" ]; then cp "$CHECK" "$TOT"; fi
touch "$TOT"
BASE=0
if [ ! -s "$PREV" ]; then BASE=1; fi

n=0
while :; do
  n=$((n + 1))
  if [ $((n % 5)) -eq 1 ] || [ ! -s "$M2I" ] || [ ! -s "$V6" ]; then
    { awk 'NR > 1 && $3 == "0x2" && $4 != "00:00:00:00:00:00" { print toupper($4), $1 }' /proc/net/arp 2>/dev/null
      awk 'NF >= 4 { print toupper($2), $3 }' /tmp/dhcp.leases 2>/dev/null
    } | awk '!seen[$1]++' > "$M2I.tmp" && mv -f "$M2I.tmp" "$M2I"
    ip -6 neigh show dev br-lan 2>/dev/null | awk '{
      a = $1; mac = ""
      for (i = 2; i <= NF; i++) if ($i == "lladdr") mac = $(i + 1)
      if (mac != "" && a ~ /^[23][0-9a-f]/) print a, mac
    }' > "$V6.tmp" && mv -f "$V6.tmp" "$V6"
  fi

  awk -v base="$BASE" -v prevf="$PREV" -v totf="$TOT" -v mac2ipf="$M2I" -v v6macf="$V6" \
      -v prevout="$T/prev.new.$$" -v totout="$T/tot.new.$$" '
  function pad4(s) { while (length(s) < 4) s = "0" s; return s }
  function norm6(a,  p, t, i, hc, tc, hp, tp, g, cnt, out) {
    sub(/%[^ ]*$/, "", a)
    a = tolower(a)
    cnt = 0
    if (index(a, "::") > 0) {
      p = a; sub(/::.*/, "", p)
      t = a; sub(/^.*::/, "", t)
      hc = (p == "" ? 0 : split(p, hp, ":"))
      tc = (t == "" ? 0 : split(t, tp, ":"))
      for (i = 1; i <= hc; i++) g[++cnt] = pad4(hp[i])
      for (i = 1; i <= 8 - hc - tc; i++) g[++cnt] = "0000"
      for (i = 1; i <= tc; i++) g[++cnt] = pad4(tp[i])
    } else {
      hc = split(a, hp, ":")
      for (i = 1; i <= hc; i++) g[++cnt] = pad4(hp[i])
    }
    out = ""
    for (i = 1; i <= cnt; i++) { if (i > 1) out = out ":"; out = out g[i] }
    return out
  }
  function local4(d) {
    return (d ~ /^10\./ || d ~ /^192\.168\./ || d ~ /^172\.(1[6-9]|2[0-9]|3[01])\./ || d ~ /^127\./ || d ~ /^0\./ || d ~ /^169\.254\./ || d ~ /^22[4-9]\./ || d ~ /^23[0-9]\./ || d ~ /^24[0-9]\./ || d ~ /^25[0-5]\./)
  }
  BEGIN {
    printf "" > prevout
    printf "" > totout
    while ((getline l < mac2ipf) > 0) { split(l, a, " "); if (a[2] != "") m2i[a[1]] = a[2] }
    while ((getline l < v6macf) > 0) { split(l, a, " "); if (a[2] != "") v6m[norm6(a[1])] = a[2] }
    while ((getline l < totf) > 0) { split(l, a, "\t"); if (a[1] != "") { tU[a[1]] = a[2] + 0; tD[a[1]] = a[3] + 0 } }
    while ((getline l < prevf) > 0) { split(l, a, "\t"); if (a[1] != "") { pU[a[1]] = a[2] + 0; pD[a[1]] = a[3] + 0 } }
  }
  {
    n = split($0, a, " ")
    key = a[1] "|" a[3] "|"
    src = ""; dst = ""; up = 0; dn = 0; b = 0; sn = 0; dnn = 0
    for (i = 1; i <= n; i++) {
      t = a[i]
      if (t ~ /^(src|dst|sport|dport|id)=/) {
        key = key t "|"
        if (t ~ /^src=/) { sn++; if (sn == 1) src = substr(t, 5) }
        else if (t ~ /^dst=/) { dnn++; if (dnn == 1) dst = substr(t, 5) }
      } else if (t ~ /^bytes=/) {
        b++
        if (b == 1) up = substr(t, 7) + 0
        else if (b == 2) dn = substr(t, 7) + 0
      }
    }
    ip = ""
    if (a[1] == "ipv4") {
      if (src ~ /^192\.168\.31\.[0-9]+$/ && src != "192.168.31.1" && !local4(dst)) ip = src
    } else if (a[1] == "ipv6") {
      if (src ~ /^[23][0-9a-f]/) {
        ns = norm6(src)
        if (ns in v6m) {
          mac = toupper(v6m[ns])
          if (mac in m2i) {
            nd = norm6(dst)
            if (substr(ns, 1, 19) != substr(nd, 1, 19)) ip = m2i[mac]
          }
        }
      }
    }
    if (ip == "") next
  printf "%s\t%.0f\t%.0f\n", key, up, dn > prevout
    if (base) next
    du = up - (key in pU ? pU[key] : up)
    dd = dn - (key in pD ? pD[key] : dn)
    if (du < 0) du = up
    if (dd < 0) dd = dn
    if (du > 0 || dd > 0) { tU[ip] += du; tD[ip] += dd }
  }
  END {
  for (k in tU) printf "%s\t%.0f\t%.0f\n", k, tU[k], tD[k] > totout
  }
  ' /proc/net/nf_conntrack

  [ -s "$T/tot.new.$$" ] && mv -f "$T/tot.new.$$" "$TOT"
  [ -s "$T/prev.new.$$" ] && mv -f "$T/prev.new.$$" "$PREV"
  BASE=0
  if [ $((n % 20)) -eq 0 ]; then
    cp "$TOT" "$CHECK.tmp" 2>/dev/null && mv -f "$CHECK.tmp" "$CHECK"
  fi
  sleep 3
done
