#!/usr/bin/env bash
# Verifier for m02.lab.build
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
WEB="${NC_VAR_web:?}"
T1="10.${OCT}.1.10"
D1="10.${OCT}.2.10"
W1="10.${OCT}.3.10"

RS_J="$(n fw nft -j list ruleset 2>/dev/null || true)"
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

if ! { ensure_server d1 "$WEB" && ensure_server d1 2222 \
    && ensure_server t1 3333 && ensure_server w1 9999; }; then
  echo "lab services did not start" >&2
  exit 2
fi

# 1. trust reaches the dmz web service
if tcp_ok t1 "$D1" "$WEB"; then
  emit ok trust-web 3 "trust reaches the dmz web service on ${WEB}"
else
  emit fail trust-web 3 "trust cannot reach the dmz web service on ${WEB}"
  hint trust-web "One flow needs two things to be allowed: the new connection out, and the replies back. Check both."
fi

# 1b. NEGATIVE: and nothing else in the dmz
if reachable t1 "$D1" 2222; then
  emit fail trust-admin 3 "trust reaches the dmz admin port 2222, so the trust rule is too wide"
  hint trust-admin "Match the destination port, not only the zone pair. Requirement 1 names one port."
else
  emit ok trust-admin 3 "the dmz admin port 2222 is closed to trust"
fi

# 2. NEGATIVE: dmz gets nothing toward trust
if reachable d1 "$T1" 3333; then
  emit fail dmz-tcp 3 "dmz reaches trust on 3333, which requirement 2 forbids"
  hint dmz-tcp "There should be no rule for this direction at all. If it works, something above is accepting too much."
else
  emit ok dmz-tcp 3 "dmz cannot open TCP to trust"
fi

if reachable d1 "$T1"; then
  emit fail dmz-icmp 3 "dmz can ping trust, which requirement 2 forbids"
  hint dmz-icmp "A rule that matches on interfaces alone lets every protocol through, ping included."
else
  emit ok dmz-icmp 3 "dmz cannot ping trust"
fi

# 3. egress from both inside zones. Either ping or TCP proves it.
if ping_ok t1 "$W1" || tcp_ok t1 "$W1" 9999 2; then
  emit ok egress-trust 3 "trust reaches wan"
else
  emit fail egress-trust 3 "trust cannot reach wan"
  hint egress-trust "Requirement 3 needs its own rule, from the trust interface out to the wan interface."
fi

if ping_ok d1 "$W1" || tcp_ok d1 "$W1" 9999 2; then
  emit ok egress-dmz 3 "dmz reaches wan"
else
  emit fail egress-dmz 3 "dmz cannot reach wan"
  hint egress-dmz "The dmz egress rule is a separate line from the trust one. Interface pairs do not combine."
fi

# 4. NEGATIVE: wan may not start anything inward
if reachable w1 "$D1" "$WEB"; then
  emit fail wan-in 3 "wan opened a connection into the dmz, which requirement 4 forbids"
  hint wan-in "Check the direction of your dmz rules. iifname and oifname are not interchangeable."
else
  emit ok wan-in 3 "wan cannot open connections into the dmz"
fi

# 5. NEGATIVE: the forward chain must default to drop
if jq_ok '[.nftables[]?|select(.chain).chain
           |select(.type=="filter" and .hook=="forward" and .policy=="drop")]|length>0'; then
  emit ok fwd-policy 3 "the forward base chain has policy drop"
else
  emit fail fwd-policy 3 "no filter base chain on the forward hook with policy drop"
  hint fwd-policy "nft list ruleset -a shows the chain line. It must read: type filter hook forward priority filter; policy drop;"
fi

# 5b. NEGATIVE: no chain anywhere may be left on accept
if jq_ok '[.nftables[]?|select(.chain).chain
           |select(.type=="filter" and .policy=="accept")]|length==0'; then
  emit ok no-accept-policy 3 "no filter chain uses policy accept"
else
  emit fail no-accept-policy 3 "a filter base chain still uses policy accept, which requirement 5 forbids"
  hint no-accept-policy "Every chain you create needs its own policy. A chain line with no policy defaults to accept."
fi

# 6. NEGATIVE: nothing may accept without matching on anything
if jq_ok '[.nftables[]?|select(.rule).rule
           |select(((.expr//[])|map(select(has("match")))|length)==0)
           |select(((.expr//[])|map(select(has("accept")))|length)>0)]|length==0'; then
  emit ok noblanket 3 "no rule accepts everything"
else
  emit fail noblanket 3 "a rule accepts with no match at all, which requirement 6 forbids"
  hint noblanket "Find it with nft list ruleset -a, delete it by handle, and replace it with a rule that names the flow."
fi

finish
