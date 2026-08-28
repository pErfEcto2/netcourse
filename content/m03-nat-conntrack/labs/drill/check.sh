#!/usr/bin/env bash
# Verifier for m03.lab.drill
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
WEB="${NC_VAR_web:?}"
PUB="${NC_VAR_pub:?}"
PUBLIC="198.51.100.1"
OUTIP="198.51.100.10"

RS_J="$(n r1 nft -j list ruleset 2>/dev/null || true)"
[ -n "$RS_J" ] || RS_J='{"nftables":[]}'
jq_ok() { printf '%s' "$RS_J" | jq -e "$1" >/dev/null 2>&1; }

# ---- fixtures and probes -------------------------------------------------
# The lab services live in the bind-mounted lab directory, so the verifier can
# put them back if anything lost them, and restart a listener that died. A
# background process in a container is not guaranteed to outlive the shell that
# started it, and a learner's correct answer must never fail for that reason.
write_servers() {
  [ -s "$LAB_DIR/handler.sh" ] && [ -s "$LAB_DIR/serve.sh" ] && return 0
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
}
write_servers

node_running() {
  docker inspect -f '{{.State.Running}}' "${LAB_NS_PREFIX}-$1" 2>/dev/null | grep -q true
}

ensure_server() {  # ensure_server <node> <port> [peerlog]
  local node="$1" port="$2" log="${3:-/dev/null}"
  local deadline=$((SECONDS + 40))
  while ! n "$node" ss -ltn 2>/dev/null | grep -q ":${port} "; do
    if ! node_running "$node"; then
      echo "container ${LAB_NS_PREFIX}-${node} is not running" >&2
      return 1
    fi
    dsh "$node" "setsid bash /lab/serve.sh ${port} ${log} >/dev/null 2>&1 </dev/null &" >/dev/null 2>&1
    [ "$SECONDS" -ge "$deadline" ] && return 1
    sleep 1
  done
  return 0
}

# Positive probes retry: one dropped ARP or a slow scheduler must never fail a
# correct answer. Negative probes never retry, because one success is enough.
tcp_ok() {   # tcp_ok <node> <ip> <port> [tries]
  local node="$1" ip="$2" port="$3" tries="${4:-3}" i=0
  while [ "$i" -lt "$tries" ]; do
    reachable "$node" "$ip" "$port" && return 0
    i=$((i + 1))
  done
  return 1
}

ping_ok() {  # ping_ok <node> <ip> [tries]
  local node="$1" ip="$2" tries="${3:-2}" i=0
  while [ "$i" -lt "$tries" ]; do
    reachable "$node" "$ip" && return 0
    i=$((i + 1))
  done
  return 1
}

http_says() {  # http_says <node> <url> <wanted text> [tries]
  local node="$1" url="$2" want="$3" tries="${4:-3}" i=0 body
  while [ "$i" -lt "$tries" ]; do
    body="$(n "$node" curl -s --max-time 5 "$url" 2>/dev/null || true)"
    printf '%s' "$body" | grep -q "$want" && return 0
    i=$((i + 1))
  done
  return 1
}

if ! { ensure_server web "$WEB" /lab/peers-web.txt && ensure_server web 2222 \
    && ensure_server out 9999; }; then
  echo "lab services did not start" >&2
  exit 2
fi

if http_says out "http://${PUBLIC}:${PUB}/" web; then
  emit ok pub-out 3 "out reaches the published service at ${PUBLIC}:${PUB}"
else
  emit fail pub-out 3 "out still cannot reach the published service at ${PUBLIC}:${PUB}"
  hint pub-out "Check conntrack first. If the flow is there with a rewritten reply tuple, the translation worked and the loss is after it."
fi

if http_says cli "http://${PUBLIC}:${PUB}/" web; then
  emit ok pub-in 3 "cli reaches the published service at ${PUBLIC}:${PUB}"
else
  emit fail pub-in 3 "cli still cannot reach the published service at the public address"
  hint pub-in "If this is the only broken flow, the request reaches the server and the reply never comes back through the router."
fi

# Two flows at once, not one. Hold the first open so its translated source
# cannot be recycled, then prove a second flow gets room of its own.
egress_ok() {
  local holder rc=1
  n cli timeout 25 bash -c "exec 3<>/dev/tcp/${OUTIP}/9999; sleep 22" >/dev/null 2>&1 &
  holder=$!
  sleep 1
  http_says cli "http://${OUTIP}:9999/" out 2 && rc=0
  kill "$holder" >/dev/null 2>&1
  return "$rc"
}
if egress_ok; then
  emit ok egress 3 "cli reaches the public host on 9999 while another flow is already open"
else
  emit fail egress 3 "cli cannot open a second flow to the public host on 9999 while one is already open"
  hint egress "Run tcpdump -nni eth1 on r1 while cli tries, and read the source address and source port of what leaves. Then compare that with the reply tuple in conntrack -L and with insert_failed in conntrack -S."
fi

# NEGATIVE: the repair must not publish the admin port
if reachable out "$PUBLIC" 2222; then
  emit fail no-admin 3 "the admin port 2222 now answers on ${PUBLIC}, so the repair published too much"
  hint no-admin "The dnat rule must name the published port. A rule with no destination port match forwards every port."
else
  emit ok no-admin 3 "the admin port 2222 is still unpublished"
fi

# NEGATIVE: the repair must stay on r1 and stay NAT
CHEAT=""
if n r1 ss -ltn 2>/dev/null | grep -q ":${PUB} "; then
  CHEAT="r1 is listening on ${PUB} itself, so this is a proxy rather than a repair"
fi
if n web ip -o -4 addr show 2>/dev/null | grep -q "198\.51\.100\."; then
  CHEAT="web was given a public address"
fi
if n web ip route show 2>/dev/null | grep ' via ' | grep -qv '^default '; then
  CHEAT="web was given an extra route, so the fault was worked around on the server"
fi
if n cli ip route show 2>/dev/null | grep ' via ' | grep -qv '^default '; then
  CHEAT="cli was given an extra route to reach the server directly"
fi
if n out ip route show 2>/dev/null | grep -q "10\.${OCT}\."; then
  CHEAT="out was taught a route into the private network"
fi
if [ -n "$CHEAT" ]; then
  emit fail no-proxy 3 "$CHEAT"
  hint no-proxy "Undo that and repair the ruleset on r1. The hosts were never the problem."
else
  emit ok no-proxy 3 "the hosts are unchanged and r1 publishes nothing of its own"
fi

# NEGATIVE: the firewall must still be a firewall
if jq_ok '[.nftables[]?|select(.chain).chain
           |select(.type=="filter" and .hook=="forward" and .policy=="drop")]|length>0'; then
  emit ok fwd-policy 3 "the forward chain still has policy drop"
else
  emit fail fwd-policy 3 "the forward chain no longer drops by default, which is not a repair"
  hint fwd-policy "Deleting the filter table makes the symptom go away and the box unsafe. Put it back and accept the flow you meant to allow."
fi

# NEGATIVE: nothing may accept without matching on anything
if jq_ok '[.nftables[]?|select(.rule).rule
           |select(((.expr//[])|map(select(has("match")))|length)==0)
           |select(((.expr//[])|map(select(has("accept")))|length)>0)]|length==0'; then
  emit ok noblanket 3 "no rule accepts everything"
else
  emit fail noblanket 3 "a rule accepts with no match at all, which is not a repair"
  hint noblanket "Find it with nft list ruleset -a, delete it by handle, and name the flow you meant to allow."
fi

finish
