#!/usr/bin/env bash
# Start the services, then load a NAT and filter ruleset carrying exactly one
# fault, chosen by the learner's seed.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"
WEB="${NC_VAR_web:?}"
PUB="${NC_VAR_pub:?}"
FAULT="${NC_VAR_fault:?}"

cat >"$LAB_DIR/handler.sh" <<'EOS'
#!/bin/bash
log="${1:-/dev/null}"
name="$(hostname)"
echo "${SOCAT_PEERADDR:-unknown}" >>"$log" 2>/dev/null
printf 'HTTP/1.0 200 OK\r\nConnection: close\r\nContent-Type: text/plain\r\n\r\n%s\n' "$name"
EOS

cat >"$LAB_DIR/serve.sh" <<'EOS'
#!/bin/bash
port="$1"; log="${2:-/dev/null}"
exec socat -T10 TCP-LISTEN:"$port",fork,reuseaddr EXEC:"/lab/handler.sh $log"
EOS

chmod 0755 "$LAB_DIR/handler.sh" "$LAB_DIR/serve.sh"
: >"$LAB_DIR/peers-web.txt"
chmod 0666 "$LAB_DIR/peers-web.txt"

start_server() {  # start_server <node> <port> [peerlog], retried until it listens
  local node="$1" port="$2" log="${3:-/dev/null}" deadline=$((SECONDS + 25))
  while ! n "$node" ss -ltn 2>/dev/null | grep -q ":${port} "; do
    dsh "$node" "setsid bash /lab/serve.sh ${port} ${log} >/dev/null 2>&1 </dev/null &" >/dev/null 2>&1
    [ "$SECONDS" -ge "$deadline" ] && return 1
    sleep 1
  done
  return 0
}

start_server web "$WEB" /lab/peers-web.txt
start_server web 2222
start_server out 9999

# ---- the ruleset, assembled with one fault -------------------------------

HAIRPIN="		oifname \"eth0\" ip saddr 10.${OCT}.1.0/24 ip daddr 10.${OCT}.1.20 tcp dport ${WEB} counter snat to 10.${OCT}.1.1"
MASQ='		oifname "eth1" counter masquerade'
DNATOK='		ct status dnat counter accept'

case "$FAULT" in
  noforward)  DNATOK="" ;;
  wrongif)    MASQ='		oifname "eth0" counter masquerade' ;;
  nohairpin)  HAIRPIN="" ;;
  ctports)    MASQ='		oifname "eth1" meta l4proto tcp counter masquerade to :2000' ;;
esac

{
  printf 'flush ruleset\n\n'
  printf 'table ip nat {\n'
  printf '\tchain prerouting {\n'
  printf '\t\ttype nat hook prerouting priority dstnat; policy accept;\n'
  printf '\t\tip daddr 198.51.100.1 tcp dport %s counter dnat to 10.%s.1.20:%s\n' "$PUB" "$OCT" "$WEB"
  printf '\t}\n\n'
  printf '\tchain postrouting {\n'
  printf '\t\ttype nat hook postrouting priority srcnat; policy accept;\n'
  [ -n "$HAIRPIN" ] && printf '%s\n' "$HAIRPIN"
  printf '%s\n' "$MASQ"
  printf '\t}\n'
  printf '}\n\n'
  printf 'table inet fw {\n'
  printf '\tchain forward {\n'
  printf '\t\ttype filter hook forward priority filter; policy drop;\n'
  printf '\t\tct state invalid drop\n'
  printf '\t\tct state established,related counter accept\n'
  [ -n "$DNATOK" ] && printf '%s\n' "$DNATOK"
  printf '\t\tiifname "eth0" oifname "eth1" counter accept\n'
  printf '\t}\n'
  printf '}\n'
} >"$LAB_DIR/edge.nft"

n r1 nft -f "$LAB_DIR/edge.nft"
exit 0
