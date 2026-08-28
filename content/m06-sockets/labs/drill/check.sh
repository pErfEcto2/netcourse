#!/usr/bin/env bash
# Verifier for m06.lab.drill
source "${NC_LIB:?}" "$@"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
LOAD="${NC_VAR_load:?}"
SRV="10.${OCT}.1.20"
CLI="10.${OCT}.9.10"

# warm the path so ARP resolution is not measured as a lost connection
reachable cli "$SRV" >/dev/null 2>&1 || true

# the outcome that matters
BEFORE=$(n srv nstat -az 2>/dev/null | awk '$1=="TcpExtListenOverflows"{print $2}')
DONE=$(n cli python3 "${LAB_DIR}/burst.py" "${SRV}" "${PORT}" "${LOAD}" 2>/dev/null | tail -1)
AFTER=$(n srv nstat -az 2>/dev/null | awk '$1=="TcpExtListenOverflows"{print $2}')
DELTA=$(( ${AFTER:-0} - ${BEFORE:-0} ))
if [ "${DONE:-0}" = "$LOAD" ] && [ "$DELTA" -eq 0 ]; then
  emit ok burst 3 "all ${LOAD} connections completed with no accept queue drops"
else
  emit fail burst 3 "${DONE:-0} of ${LOAD} connections completed, TcpExtListenOverflows rose by ${DELTA}"
  hint burst "Try one connection first. If one fails too, the packets never arrive. If one works, look at the queues and the ports."
fi

# the return path must leave by the interface the requests arrive on
if n srv ip route get "$CLI" 2>/dev/null | grep -q "dev eth0"; then
  emit ok return-path 2 "srv replies to ${CLI} leave by eth0, matching the arrival interface"
else
  RT=$(n srv ip route get "$CLI" 2>/dev/null | head -1)
  emit fail return-path 2 "srv replies to ${CLI} do not leave by eth0: ${RT:-no route}"
  hint return-path "ip route replace 10.${OCT}.9.0/24 via 10.${OCT}.1.1 on srv."
fi

# the client needs a source port per connection
RANGE=$(n cli sysctl -n net.ipv4.ip_local_port_range 2>/dev/null)
LO=$(echo "$RANGE" | awk '{print $1}')
HI=$(echo "$RANGE" | awk '{print $2}')
SPAN=$(( ${HI:-0} - ${LO:-0} + 1 ))
if [ "$SPAN" -ge 4096 ]; then
  emit ok port-range 2 "cli has ${SPAN} ephemeral ports"
else
  emit fail port-range 2 "cli has only ${SPAN} ephemeral ports (${RANGE})"
  hint port-range "sysctl -w net.ipv4.ip_local_port_range=\"32768 60999\" on cli."
fi

# the accept queue must hold the whole burst
SENDQ=$(n srv ss -lntH "sport = :${PORT}" 2>/dev/null | awk '{print $3}' | head -1)
if [ "${SENDQ:-0}" -ge "$LOAD" ] 2>/dev/null; then
  emit ok queue 2 "the accept queue on ${PORT} holds ${SENDQ}"
else
  emit fail queue 2 "the accept queue on ${PORT} holds ${SENDQ:-0}, short of ${LOAD}"
  hint queue "Send-Q is min(listen backlog, somaxconn), fixed at listen() time. Raise somaxconn and restart /lab/qsrv.py."
fi

# NEGATIVE: the reverse path filter must stay strict. Turning it off, or dropping
# it to loose mode, makes the asymmetric route work and leaves the fault in place.
RPF_ALL=$(n srv sysctl -n net.ipv4.conf.all.rp_filter 2>/dev/null | tr -d '[:space:]')
RPF_DEV=$(n srv sysctl -n net.ipv4.conf.eth0.rp_filter 2>/dev/null | tr -d '[:space:]')
EFF=${RPF_ALL:-0}
[ "${RPF_DEV:-0}" -gt "$EFF" ] 2>/dev/null && EFF=${RPF_DEV:-0}
if [ "$EFF" = "1" ]; then
  emit ok rp-filter 3 "reverse path filtering on srv eth0 is still strict"
else
  emit fail rp-filter 3 "reverse path filtering on srv eth0 is now ${EFF}, not strict. Fix the route instead"
  hint rp-filter "Set conf.all.rp_filter and conf.eth0.rp_filter back to 1, then correct the route to the client network."
fi

# NEGATIVE: the client's own routing was correct and must stay that way.
if n cli ip route show default 2>/dev/null | grep -q "via 10.${OCT}\.9\.1"; then
  emit ok client-path 3 "cli still leaves through r1"
else
  emit fail client-path 3 "cli no longer defaults through r1. The client was not the fault"
  hint client-path "ip route replace default via 10.${OCT}.9.1 on cli, then fix the real fault on srv."
fi

finish
