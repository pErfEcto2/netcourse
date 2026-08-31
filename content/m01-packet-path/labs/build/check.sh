#!/usr/bin/env bash
# Verifier for m01.lab.build
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
NET1="10.${OCT}.1"
NET2="10.${OCT}.2"

if n h1 ip -o -4 addr show dev eth0 2>/dev/null | grep -q "${NET1}\.10/24"; then
  emit ok h1-addr 2 "h1 has ${NET1}.10/24"
else
  emit fail h1-addr 2 "h1 does not have ${NET1}.10/24"
  hint h1-addr "ip addr add ${NET1}.10/24 dev eth0"
fi

if n h1 ip route show default 2>/dev/null | grep -q "via ${NET1}\.1"; then
  emit ok h1-route 2 "h1 has a default route via r1"
else
  emit fail h1-route 2 "h1 has no default route via ${NET1}.1"
  hint h1-route "ip route add default via ${NET1}.1"
fi

if n h2 ip -o -4 addr show dev eth0 2>/dev/null | grep -q "${NET2}\.10/24"; then
  emit ok h2-addr 2 "h2 has ${NET2}.10/24"
else
  emit fail h2-addr 2 "h2 does not have ${NET2}.10/24"
  hint h2-addr "Switch to h2, then: ip addr add ${NET2}.10/24 dev eth0"
fi

if n h2 ip route show default 2>/dev/null | grep -q "via ${NET2}\.1"; then
  emit ok h2-route 2 "h2 has a default route via r1"
else
  emit fail h2-route 2 "h2 has no default route via ${NET2}.1"
  hint h2-route "ip route add default via ${NET2}.1"
fi

FWD=$(n r1 sysctl -n net.ipv4.ip_forward 2>/dev/null || echo 0)
if [ "$FWD" = "1" ]; then
  emit ok forwarding 3 "r1 has ip_forward enabled"
else
  emit fail forwarding 3 "r1 has ip_forward=${FWD}, so it drops transit traffic silently"
  hint forwarding "sysctl -w net.ipv4.ip_forward=1 on r1"
fi

if reachable h1 "${NET2}.10"; then
  emit ok h1-to-h2 3 "h1 reaches h2 across the router"
else
  emit fail h1-to-h2 3 "h1 cannot reach h2"
  hint h1-to-h2 "Check all three parts: both hosts addressed and routed, and forwarding on."
fi

if reachable h2 "${NET1}.10"; then
  emit ok h2-to-h1 2 "h2 reaches h1 across the router"
else
  emit fail h2-to-h1 2 "h2 cannot reach h1"
  hint h2-to-h1 "Traffic must work in both directions. Check h2's default route."
fi

# NEGATIVE: it must route, not bridge. Bridging the two interfaces would make
# the pings pass while teaching the opposite lesson.
if n r1 ip -o link show type bridge 2>/dev/null | grep -q .; then
  emit fail no-bridge 3 "r1 has a bridge. It must route between the subnets, not bridge them"
  hint no-bridge "Delete the bridge and enable ip_forward instead."
else
  emit ok no-bridge 3 "r1 routes rather than bridges"
fi

# NEGATIVE: the hosts must stay on their own segments.
if n h1 ip -o -4 addr show 2>/dev/null | grep -q "${NET2}\."; then
  emit fail segments 3 "h1 has an address in ${NET2}.0/24, it must reach it by routing"
else
  emit ok segments 3 "each host is only on its own segment"
fi

finish
