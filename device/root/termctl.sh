#!/bin/sh
# termctl.sh — 终端断网 / 一键限速 / 自定义限速 / 智能限速 执行引擎（小米 BE7000，绕过 NSS 硬件卸载）
# 配置（全部在 /data/monitor，持久）：
#   qos.conf          ip|up_kbps|down_kbps|tag   tag 为 custom（自定义）或 onekey（一键限速），0 表示该方向不限
#   qos_preset.conf   key=value：onekey_down / onekey_up（一键限速档位 Kbps）、smart（0/1）、smart_down / smart_up（总带宽预算 Kbps）
#   blocked_clients   每行一个 IPv4（断网，同时封 FORWARD 与 INPUT 以覆盖 Clash REDIRECT 本地转发）
# 用法:
#   termctl.sh apply | guard | status
#   termctl.sh set <ip> <up_kbps> <down_kbps> [custom|onekey]
#   termctl.sh clear <ip> | reset_limits
#   termctl.sh onekey <ip> | onekey_all
#   termctl.sh preset <onekey_up_kbps> <onekey_down_kbps> [smart_down_kbps smart_up_kbps]
#   termctl.sh smart 0|1 [smart_down_kbps smart_up_kbps]
#   termctl.sh block <ip> | unblock <ip>

export PATH=/sbin:/usr/sbin:/bin:/usr/bin:$PATH
MON=/data/monitor
CONF="$MON/qos.conf"
PSET="$MON/qos_preset.conf"
BF="$MON/blocked_clients"
SMARTF=/tmp/qos_smart.tsv
LOCK=/tmp/.termctl.lock
LAN_IF=${TERMCTL_LAN_IF:-br-lan}
MIOT_IF=${TERMCTL_MIOT_IF:-br-miot}
LAN_H=1:
MIOT_H=2:
TAB=$(printf '\t')

mkdir -p "$MON"
touch "$CONF" "$BF" "$SMARTF" 2>/dev/null

valid_ip() {
  printf '%s\n' "$1" | awk -F. 'NF != 4 { exit 1 } { for (i = 1; i <= 4; i++) if ($i !~ /^[0-9]+$/ || length($i) > 3 || $i + 0 > 255 || (length($i) > 1 && substr($i, 1, 1) == "0")) exit 1 }' >/dev/null 2>&1
}
num_or() {
  case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac
}

get_pset() {
  v=$(sed -n "s/^$1=//p" "$PSET" 2>/dev/null | tail -1 | tr -cd '0-9')
  if [ -z "$v" ]; then printf '%s' "$2"; else printf '%s' "$v"; fi
}

set_pset_kv() {
  t=/tmp/.pset.$$
  : > "$t"
  for kv in "$@"; do
    k=${kv%%=*}
    v=$(printf '%s' "${kv#*=}" | tr -cd '0-9')
    [ -n "$v" ] && printf '%s=%s\n' "$k" "$v" >> "$t"
  done
  awk -F= -v nf="$t" 'BEGIN{ while((getline l < nf)>0){ split(l,a,"="); keep[a[1]]=1 } } !keep[$1]' "$PSET" 2>/dev/null > "$t.m"
  cat "$t.m" "$t" > "$PSET.n" 2>/dev/null
  cat "$PSET.n" > "$PSET" 2>/dev/null
  rm -f "$t" "$t.m" "$PSET.n"
}

lock_take() {
  i=0
  while ! mkdir "$LOCK" 2>/dev/null; do
    lt=$(date -r "$LOCK" +%s 2>/dev/null || echo 0)
    nw=$(date +%s)
    if [ "$lt" -gt 0 ] && [ $((nw - lt)) -gt 30 ]; then rmdir "$LOCK" 2>/dev/null; continue; fi
    i=$((i + 1))
    [ $i -gt 15 ] && return 1
    sleep 1
  done
  return 0
}
lock_free() { rmdir "$LOCK" 2>/dev/null || true; }

router_ips() {
  ip -4 addr show 2>/dev/null | awk '/inet /{ split($2, a, "/"); print a[1] }'
}

is_router_ip() {
  router_ips | grep -qx "$1"
}

bridge_for_ip() {
  case "$1" in
    192.168.32.*) [ -d /sys/class/net/"$MIOT_IF" ] && { echo "$MIOT_IF"; return; } ;;
  esac
  if [ -d /sys/class/net/"$LAN_IF" ]; then echo "$LAN_IF"; else echo "br-lan"; fi
}
handle_for_bridge() {
  case "$1" in "$LAN_IF") echo "$LAN_H" ;; "$MIOT_IF") echo "$MIOT_H" ;; *) echo "9:" ;; esac
}

ipset_sync() {
  # 维护被限速 IP 的硬加速绕过集合 SKIP_HWNAT4QOS（只增删本工具自己的 IP，绝不清空他人条目）
  ipset_bin=/usr/sbin/ipset
  [ -x "$ipset_bin" ] || ipset_bin=$(command -v ipset 2>/dev/null || echo "")
  [ -z "$ipset_bin" ] && return 0
  "$ipset_bin" -q create SKIP_HWNAT4QOS hash:ip 2>/dev/null || true
  ours="$MON/.qos_ours_ips"
  touch "$ours" 2>/dev/null
  iptables -t mangle -C PREROUTING -m set --match-set SKIP_HWNAT4QOS src -j MARK --set-mark 0x8000/0x8000 2>/dev/null || \
    iptables -t mangle -I PREROUTING 1 -m set --match-set SKIP_HWNAT4QOS src -j MARK --set-mark 0x8000/0x8000 2>/dev/null
  iptables -t mangle -C POSTROUTING -m set --match-set SKIP_HWNAT4QOS dst -j MARK --set-mark 0x8000/0x8000 2>/dev/null || \
    iptables -t mangle -I POSTROUTING 1 -m set --match-set SKIP_HWNAT4QOS dst -j MARK --set-mark 0x8000/0x8000 2>/dev/null

  want=/tmp/.qos_want_ips.$$
  awk -F'\t' 'NF>=3 && ($2+0>0 || $3+0>0) { print $1 }' "$1" 2>/dev/null | sort -u > "$want"
  awk 'FILENAME==ARGV[1]{w[$1]=1;next} !w[$1]{print $1}' "$want" "$ours" 2>/dev/null > "$want.del"
  while read -r ip; do
    [ -n "$ip" ] && "$ipset_bin" del SKIP_HWNAT4QOS "$ip" </dev/null >/dev/null 2>&1
  done < "$want.del"
  while read -r ip; do
    [ -n "$ip" ] && "$ipset_bin" add SKIP_HWNAT4QOS "$ip" </dev/null >/dev/null 2>&1
  done < "$want"
  cp "$want" "$ours" 2>/dev/null
  rm -f "$want" "$want.del"
}

block_apply() {
  # 断网封堵：XQBLK 链同时挂 INPUT 和 FORWARD（封堵 Clash REDIRECT 本地代理口），并兼容旧 xq-block 规则
  cnt=$(awk 'NF && $0 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { n++ } END { print n+0 }' "$BF" 2>/dev/null)
  if [ "${cnt:-0}" -gt 0 ]; then
    iptables -t filter -N XQBLK 2>/dev/null || true
    iptables -t filter -F XQBLK 2>/dev/null || true
    while read -r bip; do
      case "$bip" in ''|*[!0-9.]*) continue ;; esac
      iptables -t filter -A XQBLK -s "$bip" -j DROP 2>/dev/null || true
      iptables -t filter -C FORWARD -s "$bip" -m comment --comment xq-block -j DROP 2>/dev/null || \
        iptables -t filter -I FORWARD 1 -s "$bip" -m comment --comment xq-block -j DROP 2>/dev/null || true
    done < "$BF"
    iptables -t filter -C INPUT -j XQBLK 2>/dev/null || iptables -t filter -I INPUT 1 -j XQBLK 2>/dev/null
    iptables -t filter -C FORWARD -j XQBLK 2>/dev/null || iptables -t filter -I FORWARD 1 -j XQBLK 2>/dev/null
  else
    while iptables -t filter -D INPUT -j XQBLK 2>/dev/null; do :; done
    while iptables -t filter -D FORWARD -j XQBLK 2>/dev/null; do :; done
    iptables -t filter -F XQBLK 2>/dev/null || true
    iptables -t filter -X XQBLK 2>/dev/null || true
  fi
}

apply_rules() {
  lock_take || return 1
  trap lock_free EXIT INT TERM

  eff=/tmp/.qos_eff.$$
  awk -F'|' '
    FILENAME=="'"$CONF"'" {
      ip=$1; u=$2+0; d=$3+0; tag=$4
      if (ip=="") next
      mo[ip]=u; md[ip]=d; mt[ip]=(tag=="onekey" ? "onekey" : "custom"); seen[ip]=1; next
    }
    {
      ip=$1; if (ip=="") next
      u=$2+0; d=$3+0
      if (!(ip in mo) || mo[ip]==0) so[ip]=u
      if (!(ip in md) || md[ip]==0) sd[ip]=d
      if (!(ip in seen)) { seen[ip]=1; mt[ip]="smart" }
    }
    END {
      for (ip in seen) {
        u=0; d=0
        if (ip in mo && mo[ip]>0) u=mo[ip]; else if (ip in so) u=so[ip]+0
        if (ip in md && md[ip]>0) d=md[ip]; else if (ip in sd) d=sd[ip]+0
        if (u>0 || d>0) printf "%s\t%d\t%d\t%s\n", ip, u, d, mt[ip]
      }
    }
  ' "$CONF" "$SMARTF" | sort > "$eff"

  rich=/tmp/.qos_rich.$$
  : > "$rich"
  while IFS="$TAB" read -r ip up dn tag; do
    [ -z "$ip" ] && continue
    is_router_ip "$ip" && continue
    br=$(bridge_for_ip "$ip")
    H=$(handle_for_bridge "$br")
    oct=${ip##*.}
    mh=$(printf '%x' $((256 + oct)))
    printf '%s%s%s%s%s%s%s%s%s%s%s%s%s%s\n' "$ip" "$TAB" "$up" "$TAB" "$dn" "$TAB" "$tag" "$TAB" "$br" "$TAB" "$H" "$TAB" "$mh" "" >> "$rich"
  done < "$eff"

  ipset_sync "$eff"

  # ---- 下行：br-lan / br-miot 的 HTB（1: 与 2:；不碰外来 qdisc）----
  for brh in "$LAN_IF $LAN_H" "$MIOT_IF $MIOT_H"; do
    br=${brh% *}; H=${brh#* }
    [ -d "/sys/class/net/$br" ] || continue
    st=/tmp/.qos_applied_${H%:}
    want=$st.want
    awk -F'\t' -v b="$br" '$5==b && $3+0>0 { print $1"\t"$3"\t"$7 }' "$rich" | sort > "$want"
    if [ ! -s "$want" ]; then
      if tc qdisc show dev "$br" 2>/dev/null | head -1 | grep -q "^qdisc htb $H"; then
        tc qdisc del dev "$br" root 2>/dev/null || true
      fi
      rm -f "$st" "$want"
      continue
    fi
    curq=$(tc qdisc show dev "$br" 2>/dev/null | head -1)
    case "$curq" in
      qdisc\ htb\ $H*) : ;;
      *noqueue*|"") tc qdisc add dev "$br" root handle "$H" htb default 1 2>/dev/null || true ;;
      *) rm -f "$want"; continue ;;
    esac
    tc class show dev "$br" classid "${H}1" 2>/dev/null | grep -q "class htb ${H}1" || \
      tc class add dev "$br" parent "${H}1" classid "${H}1" htb rate 1000mbit ceil 1000mbit 2>/dev/null || true

    if [ -f "$st" ]; then
      while IFS="$TAB" read -r oip odn omh; do
        [ -z "$oip" ] && continue
        if ! awk -F'\t' -v i="$oip" '$1==i{f=1} END{exit !f}' "$want"; then
          tc filter del dev "$br" parent "$H" pref "$((0x$omh))" 2>/dev/null || true
          tc class del dev "$br" classid "${H}${omh}" 2>/dev/null || true
        fi
      done < "$st"
    fi

    while IFS="$TAB" read -r ip dkb mh; do
      [ -z "$ip" ] && continue
      cid="${H}${mh}"
      cnum="$((0x$mh))"
      need=1
      if [ -f "$st" ] && awk -F'\t' -v i="$ip" -v d="$dkb" -v m="$mh" '$1==i && $2==d && $3==m { f=1 } END{ exit !f }' "$st"; then
        tc class show dev "$br" classid "$cid" 2>/dev/null | grep -q "class htb $cid" && need=0
      fi
      if [ "$need" = "1" ]; then
        if tc class show dev "$br" classid "$cid" 2>/dev/null | grep -q "class htb"; then
          tc class change dev "$br" parent "${H}1" classid "$cid" htb rate "${dkb}kbit" ceil "${dkb}kbit" 2>/dev/null || true
        else
          tc class add dev "$br" parent "${H}1" classid "$cid" htb rate "${dkb}kbit" ceil "${dkb}kbit" 2>/dev/null || true
        fi
        tc filter del dev "$br" parent "$H" pref "$cnum" 2>/dev/null || true
        tc filter add dev "$br" parent "$H" pref "$cnum" protocol ip u32 match ip dst "$ip/32" flowid "$cid" 2>/dev/null || true
      fi
    done < "$want"
    cp "$want" "$st" 2>/dev/null
    rm -f "$want"
  done

  # ---- 上行：XQOS_IN（INPUT + FORWARD 同时生效；kb/s 单位是 1000 字节/s，burst 必须 >= rate）----
  upcnt=$(awk -F'\t' '$2+0>0 {n++} END{print n+0}' "$rich")
  if [ "${upcnt:-0}" -gt 0 ]; then
    iptables -t filter -N XQOS_IN 2>/dev/null || true
    iptables -t filter -F XQOS_IN 2>/dev/null || true
    while IFS="$TAB" read -r ip up dn tag rest; do
      if [ -z "$ip" ] || [ "$up" -le 0 ]; then continue; fi
      ukb=$((up / 8))
      [ "$ukb" -lt 1 ] && ukb=1
      ub=$((ukb * 2))
      iptables -t filter -A XQOS_IN -s "$ip" -m hashlimit --hashlimit-above "${ukb}kb/s" --hashlimit-burst "${ub}kb" --hashlimit-mode srcip --hashlimit-name "xqu_${ip}" -j DROP 2>/dev/null || true
    done < "$rich"
    iptables -t filter -C INPUT -j XQOS_IN 2>/dev/null || iptables -t filter -I INPUT 1 -j XQOS_IN 2>/dev/null
    iptables -t filter -C FORWARD -j XQOS_IN 2>/dev/null || iptables -t filter -I FORWARD 1 -j XQOS_IN 2>/dev/null
  else
    while iptables -t filter -D INPUT -j XQOS_IN 2>/dev/null; do :; done
    while iptables -t filter -D FORWARD -j XQOS_IN 2>/dev/null; do :; done
    iptables -t filter -F XQOS_IN 2>/dev/null || true
    iptables -t filter -X XQOS_IN 2>/dev/null || true
  fi

  block_apply
  rm -f "$rich" "$eff"
  lock_free
  trap - EXIT INT TERM
}

ct_sample() {
  awk '
    {
      n = split($0, a, " bytes=")
      if (n < 3) next
      b1 = a[2]; sub(/ .*/, "", b1)
      b2 = a[3]; sub(/ .*/, "", b2)
      p = index($0, "src=")
      if (p == 0) next
      s = substr($0, p + 4)
      ip = substr(s, 1, index(s, " ") - 1)
      if (ip ~ /^192\.168\./) { u[ip] += b1; d[ip] += b2 }
    }
    END { for (k in u) printf "%s\t%.0f\t%.0f\n", k, u[k], d[k] }' /proc/net/nf_conntrack 2>/dev/null | sort
}

smart_tick() {
  sm=$(get_pset smart 0)
  [ "$sm" = "1" ] || return 0
  sdn=$(get_pset smart_down 200000)
  sup=$(get_pset smart_up 50000)
  [ "$sdn" -lt 1000 ] && sdn=1000
  [ "$sup" -lt 1000 ] && sup=1000

  s1=/tmp/.ct_s1.$$; s2=/tmp/.ct_s2.$$
  ct_sample > "$s1"
  sleep 3
  ct_sample > "$s2"

  awk -F'\t' -v sdn="$sdn" -v sup="$sup" '
    FILENAME==ARGV[1] { u1[$1]=$2; d1[$1]=$3; next }
    {
      ip=$1; if (ip ~ /\.1$/) next
      ru = ($2 - u1[ip]) / 3.0; rd = ($3 - d1[ip]) / 3.0
      if (ru < 0) ru = 0; if (rd < 0) rd = 0
      U[ip]=ru; D[ip]=rd
      sumU += ru; sumD += rd
      ips[++n] = ip
    }
    END {
      bdnB = sdn * 125.0; bupB = sup * 125.0
      thrD = bdnB * 0.12; thrU = bupB * 0.15
      if (sumD > bdnB * 0.75) {
        for (i=1;i<=n;i++) if (D[ips[i]] > thrD) nd++
        if (nd > 0) {
          capD = int(sdn * 0.80 / nd); if (capD < 1024) capD = 1024
          for (i=1;i<=n;i++) if (D[ips[i]] > thrD) printf "%s\t0\t%d\n", ips[i], capD
        }
      }
      if (sumU > bupB * 0.75) {
        for (i=1;i<=n;i++) if (U[ips[i]] > thrU) nu++
        if (nu > 0) {
          capU = int(sup * 0.80 / nu); if (capU < 256) capU = 256
          for (i=1;i<=n;i++) if (U[ips[i]] > thrU) printf "%s\t%d\t0\n", ips[i], capU
        }
      }
    }' "$s1" "$s2" | awk -F'\t' '$1!="" { u[$1]+=$2; d[$1]+=$3 } END { for (k in u) printf "%s\t%d\t%d\n", k, u[k], d[k] }' | sort > /tmp/.smart_new.$$
  rm -f "$s1" "$s2"

  oldm=$(md5sum "$SMARTF" 2>/dev/null | cut -d' ' -f1)
  newm=$(md5sum /tmp/.smart_new.$$ 2>/dev/null | cut -d' ' -f1)
  if [ "$oldm" != "$newm" ]; then
    cat /tmp/.smart_new.$$ > "$SMARTF"
    apply_rules
  fi
  rm -f /tmp/.smart_new.$$
}

smart_loop() {
  while true; do
    sm=$(get_pset smart 0)
    [ "$sm" = "1" ] || break
    smart_tick >/dev/null 2>&1
    sleep 6
  done
}

start_smart_loop() {
  if [ -f /tmp/.smartqos.pid ]; then
    old=$(cat /tmp/.smartqos.pid 2>/dev/null)
    if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then return 0; fi
    rm -f /tmp/.smartqos.pid
  fi
  ( sh "$MON/termctl.sh" smart_loop >/tmp/smartqos.log 2>&1 & echo $! > /tmp/.smartqos.pid )
}

stop_smart_loop() {
  if [ -f /tmp/.smartqos.pid ]; then
    p=$(cat /tmp/.smartqos.pid 2>/dev/null)
    [ -n "$p" ] && kill "$p" 2>/dev/null || true
    rm -f /tmp/.smartqos.pid
  fi
  : > "$SMARTF"
}

cmd=${1:-status}
case "$cmd" in
  apply)
    apply_rules
    ;;
  guard)
    sm=$(get_pset smart 0)
    if [ "$sm" = "1" ]; then start_smart_loop; fi
    cur=$(cat "$CONF" "$BF" "$SMARTF" 2>/dev/null; tc qdisc show dev "$LAN_IF" 2>/dev/null | head -1; iptables -t filter -S XQOS_IN 2>/dev/null | head -1; iptables -t filter -S XQBLK 2>/dev/null | head -1; echo "$sm")
    cm=$(printf '%s' "$cur" | md5sum | cut -d' ' -f1)
    lm=$(cat /tmp/.termctl_guard.md5 2>/dev/null || echo "")
    if [ "$cm" != "$lm" ]; then
      apply_rules
      printf '%s\n' "$cm" > /tmp/.termctl_guard.md5
    fi
    ;;
  set)
    ip="$2"; u=$(num_or "$3" 0); d=$(num_or "$4" 0); tag="${5:-custom}"
    [ "$tag" = "onekey" ] || tag="custom"
    valid_ip "$ip" || { echo '{"ok":false,"msg":"invalid ip"}'; exit 0; }
    if is_router_ip "$ip"; then echo '{"ok":false,"msg":"不能限速路由器自身"}'; exit 0; fi
    [ "$u" -gt 1000000 ] && u=1000000
    [ "$d" -gt 1000000 ] && d=1000000
    t="$CONF.t.$$"
    awk -F'|' -v i="$ip" '$1 != i' "$CONF" 2>/dev/null > "$t"
    if [ "$u" -gt 0 ] || [ "$d" -gt 0 ]; then printf '%s|%s|%s|%s\n' "$ip" "$u" "$d" "$tag" >> "$t"; fi
    cat "$t" > "$CONF"; rm -f "$t"
    apply_rules
    echo '{"ok":true}'
    ;;
  clear)
    ip="$2"
    valid_ip "$ip" || { echo '{"ok":false,"msg":"invalid ip"}'; exit 0; }
    t="$CONF.t.$$"
    awk -F'|' -v i="$ip" '$1 != i' "$CONF" 2>/dev/null > "$t"
    cat "$t" > "$CONF"; rm -f "$t"
    apply_rules
    echo '{"ok":true}'
    ;;
  reset_limits)
    : > "$CONF"
    stop_smart_loop
    set_pset_kv smart=0    apply_rules
    echo '{"ok":true}'
    ;;
  onekey)
    u=$(get_pset onekey_up 1000); d=$(get_pset onekey_down 2000)
    if [ "$u" -le 0 ] && [ "$d" -le 0 ]; then u=1024; d=2048; fi
    ip="$2"
    if [ -n "$ip" ]; then
      valid_ip "$ip" || { echo '{"ok":false,"msg":"invalid ip"}'; exit 0; }
      sh "$0" set "$ip" "$u" "$d" onekey
    else
      sh "$0" onekey_all
    fi
    ;;
  onekey_all)
    u=$(get_pset onekey_up 1000); d=$(get_pset onekey_down 2000)
    if [ "$u" -le 0 ] && [ "$d" -le 0 ]; then u=1024; d=2048; fi
    t="$CONF.t.$$"
    cp "$CONF" "$t" 2>/dev/null || : > "$t"
    rmap=/tmp/.rmap.$$
    router_ips > "$rmap" 2>/dev/null
    for ip in $(awk 'NR>1 && $3=="0x2" && $1 ~ /^192\.168\./ {print $1}' /proc/net/arp 2>/dev/null | sort -u); do
      grep -qx "$ip" "$rmap" && continue
      awk -F'|' -v i="$ip" '$1 != i' "$t" > "$t.b" 2>/dev/null && cat "$t.b" > "$t"
      printf '%s|%s|%s|onekey\n' "$ip" "$u" "$d" >> "$t"
    done
    rm -f "$rmap"
    cat "$t" > "$CONF"; rm -f "$t" "$t.b"
    apply_rules
    echo '{"ok":true}'
    ;;
  onekey_ips)
    # 批量对指定 IP 列表（逗号或空格分隔）应用一键档位：一次合并写配置再 apply，只需一次锁与一次 iptables/tc 提交
    u=$(get_pset onekey_up 1000); d=$(get_pset onekey_down 2000)
    if [ "$u" -le 0 ] && [ "$d" -le 0 ]; then u=1000; d=2000; fi
    lock_take || { echo '{"ok":false,"msg":"busy"}'; exit 0; }
    t="$CONF.t.$$"
    cp "$CONF" "$t" 2>/dev/null || : > "$t"
    iplist=$(printf '%s' "$2" | tr ',' ' ')
    for ip in $iplist; do
      valid_ip "$ip" || continue
      is_router_ip "$ip" && continue
      awk -F'|' -v i="$ip" '$1 != i' "$t" > "$t.b" 2>/dev/null && cat "$t.b" > "$t"
      printf '%s|%s|%s|onekey\n' "$ip" "$u" "$d" >> "$t"
    done
    cat "$t" > "$CONF"; rm -f "$t" "$t.b"
    lock_free
    apply_rules
    echo '{"ok":true}'
    ;;
  preset)
    u=$(num_or "$2" 1024); d=$(num_or "$3" 2048)
    args="onekey_up=$u onekey_down=$d"
    if [ -n "${4:-}" ] && [ -n "${5:-}" ]; then
      sd=$(num_or "$4" 200000); su=$(num_or "$5" 50000)
      args="$args smart_down=$sd smart_up=$su"
    fi
    set_pset_kv $args
    echo '{"ok":true}'
    ;;
  smart)
    on="${2:-0}"
    [ "$on" = "1" ] || on="0"
    args="smart=$on"
    if [ -n "${3:-}" ] && [ -n "${4:-}" ]; then
      sd=$(num_or "$3" 200000); su=$(num_or "$4" 50000)
      [ "$sd" -lt 1000 ] && sd=1000
      [ "$su" -lt 1000 ] && su=1000
      args="$args smart_down=$sd smart_up=$su"
    fi
    set_pset_kv $args
    if [ "$on" = "1" ]; then
      start_smart_loop
    else
      stop_smart_loop
      apply_rules
    fi
    echo '{"ok":true,"smart":'"$on"'}'
    ;;
  smart_loop)
    smart_loop
    ;;
  smart_tick)
    smart_tick
    ;;
  block)
    ip="$2"
    valid_ip "$ip" || { echo '{"ok":false,"msg":"invalid ip"}'; exit 0; }
    if is_router_ip "$ip"; then echo '{"ok":false,"msg":"不能断网路由器自身"}'; exit 0; fi
    grep -qx "$ip" "$BF" 2>/dev/null || printf '%s\n' "$ip" >> "$BF"
    block_apply
    echo '{"ok":true,"blocked":true}'
    ;;
  block_ips)
    on="${3:-1}"
    iplist=$(printf '%s' "$2" | tr ',' ' ')
    if [ "$on" = "1" ]; then
      for ip in $iplist; do
        valid_ip "$ip" || continue
        is_router_ip "$ip" && continue
        grep -qx "$ip" "$BF" 2>/dev/null || printf '%s\n' "$ip" >> "$BF"
      done
    else
      t="$BF.t.$$"; : > "$t"
      for ip in $iplist; do valid_ip "$ip" || continue; grep -vx "$ip" "$BF" >> "$t" 2>/dev/null || true; done
      cat "$t" > "$BF"; rm -f "$t"
      for ip in $iplist; do
        while iptables -t filter -D FORWARD -s "$ip" -m comment --comment xq-block -j DROP 2>/dev/null; do :; done
      done
    fi
    block_apply
    echo '{"ok":true,"count":'"$(echo $iplist | wc -w)"'}'
    ;;
  unblock)
    ip="$2"
    valid_ip "$ip" || { echo '{"ok":false,"msg":"invalid ip"}'; exit 0; }
    t="$BF.t.$$"
    grep -vx "$ip" "$BF" > "$t" 2>/dev/null || : > "$t"
    cat "$t" > "$BF"; rm -f "$t"
    while iptables -t filter -D FORWARD -s "$ip" -m comment --comment xq-block -j DROP 2>/dev/null; do :; done
    block_apply
    echo '{"ok":true,"blocked":false}'
    ;;
  status)
    printf '{"smart":%s,"onekey_up":%s,"onekey_down":%s,"smart_down":%s,"smart_up":%s}\n' \
      "$(get_pset smart 0)" "$(get_pset onekey_up 1000)" "$(get_pset onekey_down 2000)" "$(get_pset smart_down 200000)" "$(get_pset smart_up 50000)"
    ;;
  *)
    echo "usage: $0 apply|guard|status|set <ip> <up> <down>|clear <ip>|onekey [ip]|onekey_all|preset|smart 0|1|block <ip>|unblock <ip>" >&2
    exit 2
    ;;
esac
exit 0
