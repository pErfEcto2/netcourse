#!/usr/bin/env bash
# Start the services, then load a ruleset that reads correctly and is not.
# Exactly one fault, chosen by the learner's seed.
source "${NC_LIB:?}"
WEB="${NC_VAR_web:?}"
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

start_server() {  # start_server <node> <port> [peerlog], retried until it listens
  local node="$1" port="$2" log="${3:-/dev/null}" deadline=$((SECONDS + 25))
  while ! n "$node" ss -ltn 2>/dev/null | grep -q ":${port} "; do
    dsh "$node" "setsid bash /lab/serve.sh ${port} ${log} >/dev/null 2>&1 </dev/null &" >/dev/null 2>&1
    [ "$SECONDS" -ge "$deadline" ] && return 1
    sleep 1
  done
  return 0
}

start_server d1 "$WEB"
start_server d1 2222
start_server t1 3333
start_server w1 9999



# ---- the ruleset, assembled with one fault -------------------------------

CT='		ct state established,related counter accept'
HTTP="		iifname \"eth0\" oifname \"eth1\" tcp dport ${WEB} counter accept"
BLOCK='		iifname "eth0" oifname "eth1" counter drop'
IN_HTTP=""
EXTRA_CHAIN=""

case "$FAULT" in
  order) HTTP="${BLOCK}
${HTTP}" ;;
  noct)  CT="" ;;
  chain) IN_HTTP="		iifname \"eth0\" tcp dport ${WEB} counter accept"
         HTTP="" ;;
  prio)  EXTRA_CHAIN='
	chain maint {
		type filter hook forward priority -150; policy drop;
	}' ;;
esac

{
  printf 'flush ruleset\n\ntable inet edge {\n'
  printf '\tchain forward {\n'
  printf '\t\ttype filter hook forward priority filter; policy drop;\n'
  printf '\t\tct state invalid drop\n'
  [ -n "$CT" ] && printf '%s\n' "$CT"
  [ -n "$HTTP" ] && printf '%s\n' "$HTTP"
  printf '\t\tiifname "eth0" oifname "eth2" counter accept\n'
  printf '\t\tiifname "eth1" oifname "eth2" counter accept\n'
  printf '\t}\n\n'
  printf '\tchain input {\n'
  printf '\t\ttype filter hook input priority filter; policy drop;\n'
  printf '\t\tiif "lo" accept\n'
  printf '\t\tct state established,related accept\n'
  [ -n "$IN_HTTP" ] && printf '%s\n' "$IN_HTTP"
  printf '\t}\n'
  [ -n "$EXTRA_CHAIN" ] && printf '%s\n' "$EXTRA_CHAIN"
  printf '}\n'
} >"$LAB_DIR/edge.nft"

n fw nft -f "$LAB_DIR/edge.nft"
exit 0
