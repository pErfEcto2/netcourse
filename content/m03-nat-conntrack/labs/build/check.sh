#!/usr/bin/env bash
# Verifier for m03.lab.build
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
WEB="${NC_VAR_web:?}"
PUB="${NC_VAR_pub:?}"
PUBLIC="198.51.100.1"
INSIDE="10.${OCT}.1.1"
PEERS="${LAB_DIR}/peers-web.txt"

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

# http_says <node> <url> <wanted text> [tries]
http_says() {
  local node="$1" url="$2" want="$3" tries="${4:-3}" i=0 body
  while [ "$i" -lt "$tries" ]; do
    body="$(n "$node" curl -s --max-time 5 "$url" 2>/dev/null || true)"
    printf '%s' "$body" | grep -q "$want" && return 0
    i=$((i + 1))
  done
  return 1
}

if ! { ensure_server web "$WEB" /lab/peers-web.txt && ensure_server web 2222; }; then
  echo "the internal services did not start" >&2
  exit 2
fi

# 1. published to the outside world
if http_says out "http://${PUBLIC}:${PUB}/" web; then
  emit ok pub-out 3 "out reaches the web service at ${PUBLIC}:${PUB}"
else
  emit fail pub-out 3 "out cannot reach the web service at ${PUBLIC}:${PUB}"
  hint pub-out "Rewriting the destination has to happen before the routing decision. Check the hook your chain is on and the counter on the rule."
fi

# 2. and reachable from inside by the same public address
if http_says cli "http://${PUBLIC}:${PUB}/" web; then
  emit ok pub-in 3 "cli reaches the web service at ${PUBLIC}:${PUB}"
else
  emit fail pub-in 3 "cli cannot reach the web service at the public address, which is the hairpin case"
  hint pub-in "Run tcpdump -nni eth0 on r1 while cli tries. The request is translated and forwarded. Ask yourself where the reply goes."
fi

# 3. the server must see the router for internal requests
PEER_DEADLINE=$((SECONDS + 8))
while ! grep -qE '^[0-9]+\.' "$PEERS" 2>/dev/null; do
  [ "$SECONDS" -ge "$PEER_DEADLINE" ] && break
  n cli curl -s --max-time 3 "http://${PUBLIC}:${PUB}/" >/dev/null 2>&1 || true
  sleep 0.5
done
SEEN="$(cat "$PEERS" 2>/dev/null || true)"
if printf '%s' "$SEEN" | grep -q "^${INSIDE}$"; then
  emit ok hairpin-src 3 "web sees internal requests coming from ${INSIDE}"
else
  emit fail hairpin-src 3 "web has not seen a request from ${INSIDE}, so nothing is rewriting the source of hairpinned requests"
  hint hairpin-src "The reply must be forced back through the router. That means rewriting the source of the request as well as its destination."
fi

# 4. NEGATIVE: publishing one port must not publish the neighbouring one
if reachable out "$PUBLIC" 2222; then
  emit fail no-admin 3 "the admin port 2222 answers on ${PUBLIC}, so the dnat rule is too wide"
  hint no-admin "A dnat rule with no destination port match publishes every port at once. Name the port you meant."
else
  emit ok no-admin 3 "the admin port 2222 is not published"
fi

# 5. NEGATIVE: it must be NAT on r1, not a proxy and not a second address
CHEAT=""
if n r1 ss -ltn 2>/dev/null | grep -q ":${PUB} "; then
  CHEAT="r1 is listening on ${PUB} itself, so this is a proxy rather than NAT"
fi
if n web ip -o -4 addr show 2>/dev/null | grep -q "198\.51\.100\."; then
  CHEAT="web was given a public address"
fi
if n cli ip -o -4 addr show 2>/dev/null | grep -q "198\.51\.100\."; then
  CHEAT="cli was given a public address"
fi
if n web ip route show 2>/dev/null | grep ' via ' | grep -qv '^default '; then
  CHEAT="web was given an extra route, so the hairpin was solved on the server"
fi
if n cli ip route show 2>/dev/null | grep ' via ' | grep -qv '^default '; then
  CHEAT="cli was given an extra route to reach the server directly"
fi
if [ -n "$CHEAT" ]; then
  emit fail no-proxy 3 "$CHEAT"
  hint no-proxy "Undo the change on the host and do the work on r1. The requirement is a published service, not a second path."
else
  emit ok no-proxy 3 "the hosts are unchanged and r1 publishes nothing of its own"
fi

# 6. the mechanism has to be destination NAT before routing
if jq_ok '[.nftables[]?|select(.chain).chain
           |select(.type=="nat" and .hook=="prerouting")]|length>0'; then
  emit ok dnat-chain 2 "r1 has a nat base chain on the prerouting hook"
else
  emit fail dnat-chain 2 "r1 has no nat base chain on the prerouting hook"
  hint dnat-chain "The chain line is: type nat hook prerouting priority dstnat; policy accept;"
fi

finish
