#!/usr/bin/env bash
# Verifier for m02.lab.guided
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
SVC="${NC_VAR_svc:?}"
FW="10.${OCT}.1.1"
C1="10.${OCT}.1.10"

RS_J="$(n fw nft -j list ruleset 2>/dev/null || true)"
RS_T="$(n fw nft list ruleset 2>/dev/null || true)"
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

if ! { ensure_server fw "$SVC" && ensure_server fw 9999 && ensure_server c1 7777; }; then
  echo "lab services did not start" >&2
  exit 2
fi

# step 1: a base chain on the input hook, filtering, defaulting to drop
if jq_ok '[.nftables[]?|select(.chain).chain
           |select(.type=="filter" and .hook=="input" and .policy=="drop")]|length>0'; then
  emit ok policy 2 "fw has a filter base chain on the input hook with policy drop"
else
  emit fail policy 2 "fw has no input base chain with policy drop"
  hint policy "The chain line needs all four parts: type filter hook input priority filter; policy drop;"
fi

# step 2: loopback accepted
if printf '%s' "$RS_T" | grep -qE 'iif(name)? *"?lo"?.*accept'; then
  emit ok loopback 2 "loopback traffic is accepted"
else
  emit fail loopback 2 "no rule accepts traffic arriving on lo"
  hint loopback "Add: iif \"lo\" accept . Local services talk to each other over 127.0.0.1."
fi

# step 3: fw can still start its own connections, which needs the ct rule
if tcp_ok fw "$C1" 7777; then
  emit ok stateful 3 "fw reaches c1 on 7777, so replies to its own connections are accepted"
else
  emit fail stateful 3 "fw cannot reach c1 on 7777, so replies are being dropped on the input hook"
  hint stateful "The SYN leaves fine. The SYN-ACK comes back and hits this chain. One conntrack rule fixes it."
fi

# step 4: the published port answers
if tcp_ok c1 "$FW" "$SVC"; then
  emit ok service 3 "c1 reaches fw on ${SVC}"
else
  emit fail service 3 "c1 cannot reach fw on ${SVC}"
  hint service "Add an accept rule for tcp dport ${SVC} above the end of the chain."
fi

# NEGATIVE: everything else must be shut. An allow-all ruleset fails here.
if reachable c1 "$FW" 9999; then
  emit fail closed 3 "port 9999 on fw is still reachable from c1, so the policy is not really drop"
  hint closed "Remove whatever accepts that port. Only ${SVC} was asked for."
else
  emit ok closed 3 "port 9999 on fw is unreachable from c1"
fi

# NEGATIVE: no rule may accept without matching on anything.
if jq_ok '[.nftables[]?|select(.rule).rule
           |select(((.expr//[])|map(select(has("match")))|length)==0)
           |select(((.expr//[])|map(select(has("accept")))|length)>0)]|length==0'; then
  emit ok noblanket 3 "no rule accepts everything"
else
  emit fail noblanket 3 "a rule accepts with no match at all, which defeats the drop policy"
  hint noblanket "Find it with: nft list ruleset -a . Delete it by handle, then write a rule that names what it allows."
fi

finish
