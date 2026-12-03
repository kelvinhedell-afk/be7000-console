#!/bin/sh
POL=/data/monitor/policies.tsv
APPS=/data/monitor/apps.tsv
CUSTOM=/data/monitor/custom-apps.tsv
NOW=$(date +%H%M)
DOW=$(date +%w)
[ -f "$POL" ] || : > "$POL"
ACTIVE=" "

dnshex() {
  printf '%s' "$1" | awk -F. '{ for (i = 1; i <= NF; i++) { printf "%c%s", length($i), $i } }' \
    | hexdump -v -e '1/1 "%02x"'
}

inwin() {
  oldIFS=$IFS; IFS=';'
  for w in $1; do
    s=${w%%-*}
    e=${w##*-}
    s=$(printf '%s' "$s" | tr -d ':')
    e=$(printf '%s' "$e" | tr -d ':')
    case "$s" in ""|*[!0-9]*) continue ;; esac
    case "$e" in ""|*[!0-9]*) continue ;; esac
    if [ "$s" -le "$e" ]; then
      if [ "$NOW" -ge "$s" ] && [ "$NOW" -lt "$e" ]; then IFS=$oldIFS; return 0; fi
    else
      if [ "$NOW" -ge "$s" ] || [ "$NOW" -lt "$e" ]; then IFS=$oldIFS; return 0; fi
    fi
  done
  IFS=$oldIFS
  return 1
}

inday() {
  case "$1" in ""|ALL) return 0 ;; esac
  oldIFS=$IFS; IFS=','
  for d in $1; do
    if [ "$d" = "$DOW" ]; then IFS=$oldIFS; return 0; fi
  done
  IFS=$oldIFS
  return 1
}

while IFS='|' read -r id name users apps sites windows days action; do
  [ -z "$id" ] && continue
  case "$id" in \#*) continue ;; esac
  inday "$days" || continue
  inwin "$windows" || continue
  ACTIVE="$ACTIVE$id "

  if [ "$action" = "net" ]; then
    for u in $(printf '%s' "$users" | tr ',' ' '); do
      [ "$u" = "ALL" ] && continue
      iptables -C FORWARD -s "$u" -m comment --comment "xq-polnet-$id" -j DROP 2>/dev/null ||
        iptables -I FORWARD 1 -s "$u" -m comment --comment "xq-polnet-$id" -j DROP
    done
    continue
  fi

  DOMS=""
  for a in $(printf '%s' "$apps" | tr ',' ' '); do
    [ -z "$a" ] && continue
    d=$(awk -F'|' -v id="$a" '$1 == id { print $5 }' "$APPS" 2>/dev/null)
    [ -z "$d" ] && d=$(awk -F'|' -v id="$a" '$1 == id { print $5 }' "$CUSTOM" 2>/dev/null)
    DOMS="$DOMS,$d"
  done
  DOMS="$DOMS,$sites"
  DOMS=$(printf '%s' "$DOMS" | tr ',' '\n' | sed '/^$/d' | awk '!s[$0]++' | head -n 150)

  for u in $(printf '%s' "$users" | tr ',' ' '); do
    for d in $DOMS; do
      h=$(dnshex "$d")
      [ -z "$h" ] && continue
      if [ "$u" = "ALL" ]; then
        iptables -C INPUT -p udp --dport 5353 -m string --hex-string "|$h|" --algo bm -m comment --comment "xq-pol-$id" -j DROP 2>/dev/null ||
          iptables -I INPUT 1 -p udp --dport 5353 -m string --hex-string "|$h|" --algo bm -m comment --comment "xq-pol-$id" -j DROP
      else
        iptables -C INPUT -s "$u" -p udp --dport 5353 -m string --hex-string "|$h|" --algo bm -m comment --comment "xq-pol-$id" -j DROP 2>/dev/null ||
          iptables -I INPUT 1 -s "$u" -p udp --dport 5353 -m string --hex-string "|$h|" --algo bm -m comment --comment "xq-pol-$id" -j DROP
      fi
    done
  done
done < "$POL"

# cleanup inactive rules
cleanup_chain() {
  CHAIN=$1
  PREFIX=$2
  iptables -S "$CHAIN" 2>/dev/null | grep "$PREFIX" | while read -r line; do
    cid=$(printf '%s' "$line" | sed -n "s/.*--comment \"\\{0,1\\}\\($PREFIX[A-Za-z0-9_-]*\\)\"\\{0,1\\}.*/\\1/p")
    [ -z "$cid" ] && continue
    short=${cid#$PREFIX}
    case "$ACTIVE" in
      *" $short "*) continue ;;
    esac
    spec=$(printf '%s' "$line" | sed "s/^-A $CHAIN//")
    eval iptables -D "$CHAIN" $spec 2>/dev/null
  done
}
cleanup_chain INPUT xq-pol-
cleanup_chain FORWARD xq-polnet-
exit 0
