#!/bin/sh
# Shared authentication helpers for CGI scripts.
# The browser sends tokens as ?k=... to avoid uhttpd's broken OPTIONS keep-alive
# path; direct clients may still use Authorization: Bearer <token>.
umask 077

cgi_decode_query_value() {
  printf '%s' "$1" | awk '{
    out = ""
    n = length($0)
    for (i = 1; i <= n; i++) {
      c = substr($0, i, 1)
      if (c == "%") {
        h = toupper(substr($0, i + 1, 2))
        hi = index("0123456789ABCDEF", substr(h, 1, 1)) - 1
        lo = index("0123456789ABCDEF", substr(h, 2, 1)) - 1
        if (hi >= 0 && lo >= 0) { out = out sprintf("%c", hi * 16 + lo); i += 2 }
        else { out = out c }
      } else { out = out c }
    }
    printf "%s", out
  }'
}

cgi_token() {
  cgi_auth_token=${HTTP_AUTHORIZATION:-}
  case "$cgi_auth_token" in
    "Bearer "*) cgi_auth_token=${cgi_auth_token#Bearer } ;;
  esac
  if [ -z "$cgi_auth_token" ]; then
    cgi_auth_encoded=$(printf '%s' "&${QUERY_STRING:-}&" | sed -n 's/.*&k=\([^&]*\).*/\1/p')
    cgi_auth_token=$(cgi_decode_query_value "$cgi_auth_encoded")
  fi
  printf '%s' "$cgi_auth_token"
}

cgi_auth_valid() {
  cgi_auth_check_token=$1
  [ -n "$cgi_auth_check_token" ] || return 1
  cgi_auth_cache=/tmp/xq_live.auth
  cgi_auth_now=$(date +%s)
  if [ -f "$cgi_auth_cache" ]; then
    cgi_auth_at=$(cut -f1 "$cgi_auth_cache" 2>/dev/null)
    cgi_auth_cached=$(cut -f2 "$cgi_auth_cache" 2>/dev/null)
    case "$cgi_auth_at" in ""|*[!0-9]*) cgi_auth_at=0 ;; esac
    if [ "$cgi_auth_cached" = "$cgi_auth_check_token" ] &&
       [ $((cgi_auth_now - cgi_auth_at)) -ge 0 ] &&
       [ $((cgi_auth_now - cgi_auth_at)) -lt 300 ]; then
      return 0
    fi
  fi
  cgi_auth_code=$(curl -s -o /dev/null -m 5 -w '%{http_code}' \
    -H "Authorization: $cgi_auth_check_token" http://127.0.0.1:9001/api/system/info 2>/dev/null)
  [ "$cgi_auth_code" = "200" ] || return 1
  cgi_auth_tmp="$cgi_auth_cache.$$"
  (umask 077; printf '%s\t%s\n' "$cgi_auth_now" "$cgi_auth_check_token" > "$cgi_auth_tmp" && mv -f "$cgi_auth_tmp" "$cgi_auth_cache")
  return 0
}
