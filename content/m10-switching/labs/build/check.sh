#!/usr/bin/env bash
# Verifier for m10.lab.build
source "${NC_LIB:?}" "$@"
export -f n _S

OCT="${NC_VAR_octet:?}"
PRIO="${NC_VAR_prio:?}"
NET="10.${OCT}.0"

brg() { n "$1" cat "/sys/class/net/br0/bridge/$2" 2>/dev/null; }
has_bridge() { n "$1" ip -o link show type bridge 2>/dev/null | grep -q ' br0[:@]'; }
enslaved() { n "$1" ip -o link show dev "$2" 2>/dev/null | grep -q 'master br0'; }
admin_up() { n "$1" ip -o link show dev "$2" 2>/dev/null | grep -qE '<[^>]*\bUP\b'; }
blocking_count() {
  local c=0 s
  for s in sw1 sw2; do
    c=$((c + $(n "$s" bridge link show 2>/dev/null | grep -c 'state blocking')))
  done
  printf '%s' "$c"
}

BOTH=0
if has_bridge sw1 && has_bridge sw2; then BOTH=1; fi

# Never assert on a spanning tree that has not converged. Poll, do not sleep.
if [ "$BOTH" = "1" ]; then
  export -f blocking_count
  wait_for '[ "$(blocking_count)" = "1" ]' 60
  wait_for "n h1 ping -c1 -W1 ${NET}.12" 45
fi

# ---- both bridges exist and are up ------------------------------------------
UPFAIL=""
for s in sw1 sw2; do
  if ! has_bridge "$s"; then UPFAIL="$UPFAIL ${s}(no br0)"
  elif ! admin_up "$s" br0; then UPFAIL="$UPFAIL ${s}(br0 down)"; fi
done
if [ -z "$UPFAIL" ]; then
  emit ok bridges 2 "sw1 and sw2 both have br0 and both are up"
else
  emit fail bridges 2 "missing or down:$UPFAIL"
  hint bridges "On each switch: ip link add br0 type bridge stp_state 1 forward_delay 400 ; ip link set br0 up"
fi

# ---- NEGATIVE: STP must be running on both. Turning it off is not a fix -----
STPBAD=""
for s in sw1 sw2; do
  [ "$(brg "$s" stp_state)" = "1" ] || STPBAD="$STPBAD $s"
done
if [ -z "$STPBAD" ]; then
  emit ok stp 3 "spanning tree is running on both bridges"
else
  emit fail stp 3 "spanning tree is off on:$STPBAD . With a loop in the cabling that is a broadcast storm"
  hint stp "ip link set br0 type bridge stp_state 1 . Never break a loop by disabling the protocol that manages it."
fi

# ---- NEGATIVE: both cables stay in the bridge, and both stay up -------------
# Removing a redundant link, or shutting the port, breaks the loop and passes a
# naive reachability test while leaving no redundancy at all.
LINKBAD=""
for pair in "sw1 eth1" "sw1 eth2" "sw2 eth0" "sw2 eth1"; do
  set -- $pair
  if ! enslaved "$1" "$2"; then LINKBAD="$LINKBAD $1/$2(not in br0)"
  elif ! admin_up "$1" "$2"; then LINKBAD="$LINKBAD $1/$2(down)"; fi
done
if [ -z "$LINKBAD" ]; then
  emit ok both-cables 3 "both switch to switch cables are in br0 on both ends and both are up"
else
  emit fail both-cables 3 "the redundant path is not intact:$LINKBAD"
  hint both-cables "Put every port back in the bridge and bring it up. Let spanning tree block one of them for you."
fi

# ---- the host ports are switch ports too ------------------------------------
HOSTBAD=""
enslaved sw1 eth0 || HOSTBAD="$HOSTBAD sw1/eth0"
enslaved sw2 eth2 || HOSTBAD="$HOSTBAD sw2/eth2"
if [ -z "$HOSTBAD" ]; then
  emit ok host-ports 2 "the ports facing h1 and h2 are members of br0"
else
  emit fail host-ports 2 "these host-facing ports are not in br0:$HOSTBAD"
  hint host-ports "ip link set eth0 master br0 on sw1, and ip link set eth2 master br0 on sw2."
fi

# ---- sw1 carries the priority you were given --------------------------------
GOTP=$(brg sw1 priority)
if [ "$GOTP" = "$PRIO" ]; then
  emit ok priority 2 "sw1 bridge priority is ${PRIO}"
else
  emit fail priority 2 "sw1 bridge priority is '${GOTP}', it must be ${PRIO}"
  hint priority "ip link set br0 type bridge priority ${PRIO} on sw1."
fi

# ---- NEGATIVE: exactly one root, and it is sw1 ------------------------------
R1=$(brg sw1 root_id); B1=$(brg sw1 bridge_id)
R2=$(brg sw2 root_id); B2=$(brg sw2 bridge_id)
if [ -n "$B1" ] && [ "$R1" = "$B1" ] && [ "$R2" = "$B1" ] && [ "$B2" != "$B1" ]; then
  emit ok root 3 "sw1 is the root bridge (${B1}) and sw2 agrees"
else
  emit fail root 3 "root is wrong: sw1 sees root=${R1:-none} self=${B1:-none}, sw2 sees root=${R2:-none} self=${B2:-none}"
  hint root "The bridge with the lowest bridge id wins, and priority is the first half of that id. Lower sw1's priority until root_id and bridge_id match on sw1 and sw2 names the same root."
fi

# ---- the loop is managed, not removed: exactly one blocked port -------------
NB=$(blocking_count)
if [ "$NB" = "1" ]; then
  emit ok blocking 3 "exactly one port is blocking, so the loop is broken by protocol"
else
  emit fail blocking 3 "${NB} ports are blocking, expected exactly 1"
  hint blocking "Run bridge link show on both switches. Zero blocked ports means there is no loop left for STP to break, which means you removed the redundancy."
fi

# ---- and it still carries traffic -------------------------------------------
if reachable h1 "${NET}.12"; then
  emit ok reach 3 "h1 reaches h2 across the switched core"
else
  emit fail reach 3 "h1 cannot reach ${NET}.12"
  hint reach "Every port must be in br0 and up on both switches. If STP came up moments ago, give it another forward delay."
fi

# ---- NEGATIVE: switches switch, they do not route ---------------------------
ROUTES=""
for pair in "sw1 eth0" "sw1 eth1" "sw1 eth2" "sw2 eth0" "sw2 eth1" "sw2 eth2"; do
  set -- $pair
  n "$1" ip -o -4 addr show dev "$2" 2>/dev/null | grep -q 'inet ' && ROUTES="$ROUTES $1/$2"
done
for s in sw1 sw2; do
  [ "$(n "$s" sysctl -n net.ipv4.ip_forward 2>/dev/null || echo 0)" = "1" ] && ROUTES="$ROUTES ${s}(forwarding)"
done
if [ -n "$ROUTES" ]; then
  emit fail no-route 3 "these are routing, not switching:$ROUTES"
  hint no-route "Both hosts are in one subnet, so nothing here needs a router. Take the addresses back off the switch ports."
else
  emit ok no-route 3 "both switches forward frames at L2 only"
fi

finish
