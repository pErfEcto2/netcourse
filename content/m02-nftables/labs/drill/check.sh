#!/usr/bin/env bash
# Verifier for m02.lab.drill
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

if tcp_ok t1 "$D1" "$WEB"; then
  emit ok trust-web 3 "trust reaches the dmz web service on ${WEB}"
else
  emit fail trust-web 3 "trust still cannot reach the dmz web service on ${WEB}"
  hint trust-web "Reproduce it, then read the counter on the rule that should have matched. Zero means it never saw the packet."
fi

if ping_ok t1 "$W1" || tcp_ok t1 "$W1" 9999 2; then
  emit ok egress-trust 2 "trust reaches wan"
else
  emit fail egress-trust 2 "trust cannot reach wan"
  hint egress-trust "If every permitted flow is broken at once, look for the rule that covers replies rather than for a per-zone rule."
fi

if ping_ok d1 "$W1" || tcp_ok d1 "$W1" 9999 2; then
  emit ok egress-dmz 2 "dmz reaches wan"
else
  emit fail egress-dmz 2 "dmz cannot reach wan"
  hint egress-dmz "Compare this flow with the trust egress flow. What do the two rules have in common that could be missing?"
fi

# NEGATIVE: the repair must not open the dmz admin port
if reachable t1 "$D1" 2222; then
  emit fail trust-admin 3 "trust now reaches the dmz admin port 2222, so the repair opened too much"
  hint trust-admin "Only TCP ${WEB} was ever allowed from trust to dmz. Match the port as well as the interfaces."
else
  emit ok trust-admin 3 "the dmz admin port 2222 is still closed to trust"
fi

# NEGATIVE: the repair must not open dmz toward trust
if reachable d1 "$T1" 3333; then
  emit fail dmz-tcp 3 "dmz now reaches trust on 3333, which the ruleset must never allow"
  hint dmz-tcp "A rule with only a ct state match, or a rule with no interface match, covers both directions at once."
else
  emit ok dmz-tcp 3 "dmz still cannot open TCP to trust"
fi

# NEGATIVE: the forward hook must still default to drop
if jq_ok '[.nftables[]?|select(.chain).chain
           |select(.type=="filter" and .hook=="forward" and .policy=="drop")]|length>0'; then
  emit ok fwd-policy 3 "the forward base chain still has policy drop"
else
  emit fail fwd-policy 3 "no filter base chain on the forward hook with policy drop"
  hint fwd-policy "Deleting the chain is not a repair. The forward hook needs a chain that drops by default."
fi

if jq_ok '[.nftables[]?|select(.chain).chain
           |select(.type=="filter" and .policy=="accept")]|length==0'; then
  emit ok no-accept-policy 3 "no filter chain was opened to policy accept"
else
  emit fail no-accept-policy 3 "a filter chain was set to policy accept, which is not a repair"
  hint no-accept-policy "Put the policy back to drop and fix the rule that is actually wrong."
fi

if jq_ok '[.nftables[]?|select(.rule).rule
           |select(((.expr//[])|map(select(has("match")))|length)==0)
           |select(((.expr//[])|map(select(has("accept")))|length)>0)]|length==0'; then
  emit ok noblanket 3 "no rule accepts everything"
else
  emit fail noblanket 3 "a rule accepts with no match at all, which is not a repair"
  hint noblanket "Delete it by handle and name the flow you meant to allow."
fi

finish
