#!/bin/sh
# Remove duplicate RETURN rules in XQ_UP / XQ_DOWN, keeping the first (counter-bearing) one.
for CH in XQ_UP XQ_DOWN; do
  case "$CH" in
    XQ_UP) FLAG="-s" ;;
    XQ_DOWN) FLAG="-d" ;;
  esac
  SEEN=" "
  iptables -w 2 -S "$CH" 2>/dev/null | grep -- '-j RETURN' | while read -r line; do
    ip=$(printf '%s' "$line" | sed -n "s/.*$FLAG \([0-9.]*\).*/\1/p")
    [ -z "$ip" ] && continue
    case "$SEEN" in
      *" $ip "*) iptables -w 2 -D "$CH" $FLAG "$ip/32" -j RETURN 2>/dev/null ;;
      *) SEEN="$SEEN$ip " ;;
    esac
  done
done
exit 0
