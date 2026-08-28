#!/usr/bin/env bash
# Verifier for m01.lab.drill
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
NET1="10.${OCT}.1"
NET2="10.${OCT}.2"

# The outcome that matters: end to end, both directions.
if reachable h1 "${NET2}.10"; then
  emit ok h1-to-h2 3 "h1 reaches h2"
else
  emit fail h1-to-h2 3 "h1 still cannot reach h2"
  hint h1-to-h2 "Move your test point. Can r1 reach h2? Can h2 reach r1? The first hop that fails names the fault."
fi

if reachable h2 "${NET1}.10"; then
  emit ok h2-to-h1 2 "h2 reaches h1"
else
  emit fail h2-to-h1 2 "h2 cannot reach h1, so the return path is still broken"
  hint h2-to-h1 "A reply needs a route home. Check h2's routing table."
fi

# The three underlying conditions must all be true, whichever one was broken.
if [ "$(n r1 sysctl -n net.ipv4.ip_forward 2>/dev/null || echo 0)" = "1" ]; then
  emit ok forwarding 2 "r1 forwards"
else
  emit fail forwarding 2 "r1 has ip_forward=0"
  hint forwarding "sysctl -w net.ipv4.ip_forward=1"
fi

if n r1 ip -br link show eth1 2>/dev/null | grep -qE '\bUP\b'; then
  emit ok r1-eth1 2 "r1 eth1 is up"
else
  emit fail r1-eth1 2 "r1 eth1 is down"
  hint r1-eth1 "ip link set eth1 up"
fi

if n h2 ip route show default 2>/dev/null | grep -q "via ${NET2}\.1"; then
  emit ok h2-route 2 "h2 has its default route"
else
  emit fail h2-route 2 "h2 has no default route via ${NET2}.1"
  hint h2-route "ip route add default via ${NET2}.1"
fi

# NEGATIVE: no bridging the problem away.
if n r1 ip -o link show type bridge 2>/dev/null | grep -q .; then
  emit fail no-bridge 3 "r1 has a bridge. Fix the routing fault, do not bridge around it"
else
  emit ok no-bridge 3 "no bridge was added to r1"
fi

# NEGATIVE: no extra addresses to short-circuit the router.
if n h1 ip -o -4 addr show 2>/dev/null | grep -q "${NET2}\."; then
  emit fail no-shortcut 3 "h1 was given an address in ${NET2}.0/24, which hides the real fault"
else
  emit ok no-shortcut 3 "h1 stayed on its own segment"
fi

finish
