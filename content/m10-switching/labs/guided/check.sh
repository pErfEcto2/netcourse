#!/usr/bin/env bash
# Verifier for m10.lab.guided
source "${NC_LIB:?}" "$@"
export -f n _S

OCT="${NC_VAR_octet:?}"
AGE="${NC_VAR_ageing:?}"
NET="10.${OCT}.0"

has_bridge() { n sw1 ip -o link show type bridge 2>/dev/null | grep -q ' br0[:@]'; }

# ---- step 1: the bridge exists and is administratively up -------------------
if has_bridge && n sw1 ip -o link show dev br0 2>/dev/null | grep -qE '<[^>]*\bUP\b'; then
  emit ok bridge 2 "sw1 has a bridge br0 and it is up"
else
  emit fail bridge 2 "sw1 has no bridge br0, or br0 is down"
  hint bridge "ip link add br0 type bridge ; ip link set br0 up"
fi

# ---- step 2: all three ports are members of br0 and up ----------------------
MISSING=""
for i in eth0 eth1 eth2; do
  if ! n sw1 ip -o link show dev "$i" 2>/dev/null | grep -q 'master br0'; then
    MISSING="$MISSING $i(not enslaved)"
  elif ! n sw1 ip -o link show dev "$i" 2>/dev/null | grep -qE '<[^>]*\bUP\b'; then
    MISSING="$MISSING $i(down)"
  fi
done
if [ -z "$MISSING" ]; then
  emit ok ports 2 "eth0, eth1 and eth2 are all enslaved to br0 and up"
else
  emit fail ports 2 "these ports are not switch ports yet:$MISSING"
  hint ports "ip link set eth0 master br0 (and eth1, eth2), then ip link set <iface> up. Confirm with bridge link show."
fi

# ---- step 3: the ageing time was set to the seeded value --------------------
GOT=$(n sw1 cat /sys/class/net/br0/bridge/ageing_time 2>/dev/null || echo -1)
case "$GOT" in (*[!0-9-]*|"") GOT=-1 ;; esac
if [ "$GOT" -ge $((AGE - 2)) ] && [ "$GOT" -le $((AGE + 2)) ]; then
  emit ok ageing 2 "br0 ageing time is ${GOT} centiseconds"
else
  emit fail ageing 2 "br0 ageing time is ${GOT}, it must be ${AGE} centiseconds"
  hint ageing "ip link set br0 type bridge ageing_time ${AGE} . The kernel may report one less, which is fine."
fi

# ---- step 4: traffic passes, which also fills the table ---------------------
# Poll rather than sleep: a port enslaved a moment ago is not yet
# forwarding, and a bridge built with STP on waits out its forward delay.
if has_bridge; then
  wait_for "n h1 ping -c1 -W1 ${NET}.12" 60
  wait_for "n h1 ping -c1 -W1 ${NET}.13" 60
  wait_for "n h3 ping -c1 -W1 ${NET}.11" 60
fi
if reachable h1 "${NET}.12" && reachable h1 "${NET}.13"; then
  emit ok reach 3 "h1 reaches h2 and h3 across sw1"
else
  emit fail reach 3 "h1 cannot reach both ${NET}.12 and ${NET}.13"
  hint reach "Frames only cross sw1 once every port is a member of the same bridge and that bridge is up."
fi

# ---- step 5: every host was LEARNED, on the right port ----------------------
# Generate one frame from each host so a table that works has something in it.
n h3 ping -c1 -W1 "${NET}.11" >/dev/null 2>&1
n h2 ping -c1 -W1 "${NET}.11" >/dev/null 2>&1
BAD=""
for pair in "h1 eth0" "h2 eth1" "h3 eth2"; do
  set -- $pair
  host="$1"; port="$2"
  mac=$(n "$host" cat /sys/class/net/eth0/address 2>/dev/null)
  if [ -z "$mac" ]; then BAD="$BAD ${host}(no mac)"; continue; fi
  line=$(n sw1 bridge fdb show br br0 2>/dev/null | grep -i "^${mac} " | grep -v -e permanent -e static)
  if [ -z "$line" ]; then
    BAD="$BAD ${host}(not learned)"
  elif ! printf '%s' "$line" | grep -q "dev ${port} "; then
    BAD="$BAD ${host}(learned on the wrong port)"
  fi
done
if [ -z "$BAD" ]; then
  emit ok fdb 3 "h1, h2 and h3 are all learned on eth0, eth1 and eth2"
else
  emit fail fdb 3 "the MAC table is wrong for:$BAD"
  hint fdb "Send one packet from each host, then read bridge fdb show br br0. Learned lines carry neither permanent nor static."
fi

# ---- learning must be left on, or the table empties again -------------------
if ! has_bridge; then
  emit fail learning 1 "there is no br0 on sw1, so no port can learn anything"
  hint learning "Create the bridge first. Learning is a property of a bridge port."
elif [ "$(n sw1 bridge -d link show 2>/dev/null | grep -c 'learning off')" = "0" ]; then
  emit ok learning 1 "every port on br0 still learns"
else
  emit fail learning 1 "a port on br0 has learning off, so it will never fill the table"
  hint learning "bridge -d link show names the port. Turn it back on with ip link set <iface> type bridge_slave learning on."
fi

# ---- NEGATIVE: the table must be learned, not typed in ----------------------
FAKE=""
for host in h1 h2 h3; do
  mac=$(n "$host" cat /sys/class/net/eth0/address 2>/dev/null)
  [ -z "$mac" ] && continue
  if n sw1 bridge fdb show br br0 2>/dev/null | grep -i "^${mac} " | grep -qe permanent -e static; then
    FAKE="$FAKE $host"
  fi
done
if [ -n "$FAKE" ]; then
  emit fail no-static 3 "static or permanent entries were added by hand for:$FAKE . The switch must learn them"
  hint no-static "Delete them with bridge fdb del <mac> dev <iface> master, then let traffic fill the table."
else
  emit ok no-static 3 "the MAC table was learned, not written by hand"
fi

# ---- NEGATIVE: sw1 must switch, not route -----------------------------------
ROUTES=0
[ "$(n sw1 sysctl -n net.ipv4.ip_forward 2>/dev/null || echo 0)" = "1" ] && ROUTES=1
for i in eth0 eth1 eth2; do
  n sw1 ip -o -4 addr show dev "$i" 2>/dev/null | grep -q 'inet ' && ROUTES=1
done
if [ "$ROUTES" = "1" ]; then
  emit fail no-route 3 "sw1 is routing: it has ip_forward on or an address on a port. It must switch at L2"
  hint no-route "Take the addresses back off eth0, eth1 and eth2. A switch needs no IP address of its own to forward a frame."
else
  emit ok no-route 3 "sw1 forwards frames at L2 and does not route"
fi

finish
