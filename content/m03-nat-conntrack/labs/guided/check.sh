#!/usr/bin/env bash
# Verifier for m03.lab.guided
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
SVC="${NC_VAR_svc:?}"
C1="10.${OCT}.1.10"
SRV="198.51.100.10"
OUTSIDE="198.51.100.1"
PEERS="${LAB_DIR}/peers-srv.txt"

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

if ! ensure_server srv "$SVC" /lab/peers-srv.txt; then
  echo "the public server did not start" >&2
  exit 2
fi

# step 2: the chain exists, on the right hook
if jq_ok '[.nftables[]?|select(.chain).chain
           |select(.type=="nat" and .hook=="postrouting")]|length>0'; then
  emit ok natchain 2 "r1 has a nat base chain on the postrouting hook"
else
  emit fail natchain 2 "r1 has no nat base chain on the postrouting hook"
  hint natchain "Source rewriting happens after the routing decision. The chain line is: type nat hook postrouting priority srcnat; policy accept;"
fi

# step 3 and 4: the client gets through
if http_says c1 "http://${SRV}:${SVC}/" srv || tcp_ok c1 "$SRV" "$SVC"; then
  emit ok masq 3 "c1 reaches srv on ${SVC}"
else
  emit fail masq 3 "c1 still cannot reach srv on ${SVC}"
  hint masq "Run tcpdump -nni eth1 on r1 while you try. If the request leaves with a 10.x source, nothing is rewriting it."
fi

# the server must have seen the router, not the client
PEER_DEADLINE=$((SECONDS + 8))
while ! grep -qE '^[0-9]+\.' "$PEERS" 2>/dev/null; do
  [ "$SECONDS" -ge "$PEER_DEADLINE" ] && break
  n c1 curl -s --max-time 3 "http://${SRV}:${SVC}/" >/dev/null 2>&1 || true
  sleep 0.5
done
SEEN="$(cat "$PEERS" 2>/dev/null || true)"
if printf '%s' "$SEEN" | grep -q "^${OUTSIDE}$"; then
  if printf '%s' "$SEEN" | grep -q "^${C1}$"; then
    emit fail natsrc 3 "srv saw requests from ${C1} as well, so some traffic is not being translated"
    hint natsrc "Something reaches srv untranslated. Check what your rule matches on, and check whether srv was given a route back."
  else
    emit ok natsrc 3 "srv sees the request coming from ${OUTSIDE}, so the source was rewritten"
  fi
elif printf '%s' "$SEEN" | grep -q "^${C1}$"; then
  emit fail natsrc 3 "srv sees the request coming from ${C1}, so nothing rewrote the source"
  hint natsrc "A route added on srv makes the connection work without NAT. That is not this exercise. Remove it and translate on r1."
else
  emit fail natsrc 3 "no connection has reached srv yet"
  hint natsrc "Get the connection working first. This check reads what the server logged about the sender."
fi

# step 4: conntrack holds the translation
CT="$(dsh r1 "conntrack -L -p tcp 2>/dev/null" 2>/dev/null || true)"
if printf '%s' "$CT" | grep "src=${C1} " | grep -q "dst=${OUTSIDE} "; then
  emit ok ctshow 2 "conntrack on r1 records the flow with a rewritten reply tuple"
else
  emit fail ctshow 2 "conntrack on r1 shows no flow from ${C1} whose reply comes back to ${OUTSIDE}"
  hint ctshow "Run conntrack -L -p tcp on r1 right after a request. Read the second tuple: its destination is the address the reply is expected at."
fi

# NEGATIVE: this must be solved with NAT on r1, not by teaching srv the way back
CHEAT=0
if n srv ip route show 2>/dev/null | grep -q "10\.${OCT}\."; then
  CHEAT=1
fi
if n c1 ip -o -4 addr show 2>/dev/null | grep -q "198\.51\.100\."; then
  CHEAT=1
fi
if [ "$CHEAT" -eq 1 ]; then
  emit fail nocheat 3 "the public side was taught about the private network, or the client was moved onto the public one"
  hint nocheat "Remove the route from srv and the extra address from c1. srv must stay unaware that 10.${OCT}.1.0/24 exists."
else
  emit ok nocheat 3 "srv still has no route to the private network and c1 stayed private"
fi

finish
