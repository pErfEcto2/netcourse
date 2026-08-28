#!/usr/bin/env bash
# Verifier for m10.lab.drill
source "${NC_LIB:?}" "$@"
export -f n _S

OCT="${NC_VAR_octet:?}"
PRIO="${NC_VAR_prio:?}"
NET="10.${OCT}.0"

brg() { n "$1" cat "/sys/class/net/br0/bridge/$2" 2>/dev/null; }
enslaved() { n "$1" ip -o link show dev "$2" 2>/dev/null | grep -q 'master br0'; }
admin_up() { n "$1" ip -o link show dev "$2" 2>/dev/null | grep -qE '<[^>]*\bUP\b'; }
blocking_count() {
  local c=0 s
  for s in sw1 sw2; do
    c=$((c + $(n "$s" bridge link show 2>/dev/null | grep -c 'state blocking')))
  done
  printf '%s' "$c"
}
# True only when neither bridge is in the middle of a topology change. While one
# is, kernel STP reports an ageing time of twice the forward delay instead of the
# configured value, so reading it early would accuse the learner of a fault the
# kernel invented.
tc_clear() {
  local s
  for s in sw1 sw2; do
    [ "$(n "$s" cat /sys/class/net/br0/bridge/topology_change 2>/dev/null || echo 1)" = "0" ] || return 1
  done
  return 0
}
export -f blocking_count tc_clear

# A repaired port comes back through listening and learning. Poll for the tree
# to settle before judging any of it, and never sleep a fixed time for this.
wait_for '[ "$(blocking_count)" = "1" ]' 40
wait_for "n h1 ping -c1 -W1 ${NET}.12" 30

# ---- standard 1: NEGATIVE, spanning tree stays on ---------------------------
STPBAD=""
for s in sw1 sw2; do
  [ "$(brg "$s" stp_state)" = "1" ] || STPBAD="$STPBAD $s"
done
if [ -z "$STPBAD" ]; then
  emit ok stp 2 "spanning tree is on for both bridges"
else
  emit fail stp 2 "spanning tree is off on:$STPBAD . That is a storm waiting on a loop, not a repair"
  hint stp "ip link set br0 type bridge stp_state 1"
fi

# ---- standard 2: NEGATIVE, both cables stay in the bridge and stay up -------
LINKBAD=""
for pair in "sw1 eth1" "sw1 eth2" "sw2 eth0" "sw2 eth1"; do
  set -- $pair
  if ! enslaved "$1" "$2"; then LINKBAD="$LINKBAD $1/$2(not in br0)"
  elif ! admin_up "$1" "$2"; then LINKBAD="$LINKBAD $1/$2(down)"; fi
done
if [ -z "$LINKBAD" ]; then
  emit ok both-cables 3 "both switch to switch cables are in br0 at both ends and up"
else
  emit fail both-cables 3 "the redundant path is not intact:$LINKBAD"
  hint both-cables "Compare bridge link show on sw1 and sw2. Each must list three ports for the core, and the ports facing each other must be up."
fi

# ---- standard 3: exactly one blocking port ----------------------------------
NB=$(blocking_count)
if [ "$NB" = "1" ]; then
  emit ok blocking 2 "exactly one port is blocking"
else
  emit fail blocking 2 "${NB} ports are blocking, expected exactly 1"
  hint blocking "No blocked port means no loop, which means one of the two cables is not carrying. Zero redundancy looks healthy until a cable fails."
fi

# ---- standard 4: NEGATIVE, sw1 is root, by priority, and alone --------------
R1=$(brg sw1 root_id); B1=$(brg sw1 bridge_id)
R2=$(brg sw2 root_id); B2=$(brg sw2 bridge_id)
P1=$(brg sw1 priority)
if [ -n "$B1" ] && [ "$R1" = "$B1" ] && [ "$R2" = "$B1" ] && [ "$B2" != "$B1" ] \
   && [ "$P1" = "$PRIO" ]; then
  emit ok root 3 "sw1 is the root bridge at priority ${PRIO} and sw2 agrees"
else
  emit fail root 3 "root is wrong: sw1 priority=${P1:-none} root=${R1:-none} self=${B1:-none}, sw2 root=${R2:-none} self=${B2:-none}"
  hint root "The standard names the value: sw1 must carry bridge priority ${PRIO}. Set it on sw1, then read root_id and bridge_id on both switches."
fi

# ---- standard 5a: every port learns -----------------------------------------
OFF=$(( $(n sw1 bridge -d link show 2>/dev/null | grep -c 'learning off') \
      + $(n sw2 bridge -d link show 2>/dev/null | grep -c 'learning off') ))
if [ "$OFF" = "0" ]; then
  emit ok learning 3 "every port on both bridges learns source addresses"
else
  emit fail learning 3 "${OFF} port(s) have learning off, so the host behind them is flooded to forever"
  hint learning "bridge -d link show on each switch names the port. Repair with ip link set <iface> type bridge_slave learning on."
fi

# ---- standard 5b: entries survive long enough to be useful ------------------
wait_for 'tc_clear' 40
AGEBAD=""
for s in sw1 sw2; do
  a=$(brg "$s" ageing_time)
  case "$a" in (*[!0-9]*|"") a=0 ;; esac
  [ "$a" -ge 6000 ] || AGEBAD="$AGEBAD ${s}(${a})"
done
if [ -z "$AGEBAD" ]; then
  emit ok ageing 3 "both bridges hold learned entries for at least 60 seconds"
else
  emit fail ageing 3 "ageing time is far too short on:$AGEBAD centiseconds. The table empties between packets"
  hint ageing "Read /sys/class/net/br0/bridge/ageing_time. The Linux default is 30000 centiseconds, which is 300 seconds."
fi

# ---- the table really does hold the host behind eth0 ------------------------
n h1 ping -c1 -W1 "${NET}.12" >/dev/null 2>&1
H1MAC=$(n h1 cat /sys/class/net/eth0/address 2>/dev/null)
if [ -n "$H1MAC" ] && n sw1 bridge fdb show br br0 2>/dev/null \
     | grep -i "^${H1MAC} " | grep -v -e permanent -e static | grep -q 'dev eth0 '; then
  emit ok fdb 3 "sw1 has learned h1 on eth0"
else
  emit fail fdb 3 "sw1 has no learned entry for h1 (${H1MAC:-unknown}) on eth0, so traffic to h1 floods"
  hint fdb "Send one packet from h1, then run bridge fdb show br br0 on sw1. If the line never appears, the port is not learning."
fi

# ---- traffic still works in every direction ---------------------------------
if reachable h1 "${NET}.12" && reachable h1 "${NET}.13"; then
  emit ok reach 3 "h1 reaches h2 and h3 across the core"
else
  emit fail reach 3 "h1 cannot reach both ${NET}.12 and ${NET}.13"
  hint reach "Whatever you changed, the core still has to carry traffic. Re-check port membership on both switches."
fi

# ---- NEGATIVE: switches switch, they do not route ---------------------------
ROUTES=""
for pair in "sw1 eth0" "sw1 eth1" "sw1 eth2" "sw2 eth0" "sw2 eth1" "sw2 eth2" "sw2 eth3"; do
  set -- $pair
  n "$1" ip -o -4 addr show dev "$2" 2>/dev/null | grep -q 'inet ' && ROUTES="$ROUTES $1/$2"
done
for s in sw1 sw2; do
  [ "$(n "$s" sysctl -n net.ipv4.ip_forward 2>/dev/null || echo 0)" = "1" ] && ROUTES="$ROUTES ${s}(forwarding)"
done
if [ -n "$ROUTES" ]; then
  emit fail no-route 3 "these are routing around the fault instead of fixing it:$ROUTES"
  hint no-route "All three hosts are in one subnet, so nothing here needs a router. Take the addresses back off the switch ports."
else
  emit ok no-route 3 "both switches still forward frames at L2 only"
fi

finish
