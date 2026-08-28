#!/usr/bin/env bash
# Verifier for m01.lab.guided
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
NET1="10.${OCT}.1"
NET2="10.${OCT}.2"

# step 1: the address exists, on the right interface, in the right subnet
if n h1 ip -o -4 addr show dev eth0 2>/dev/null | grep -q "${NET1}\.10/24"; then
  emit ok addr 2 "h1 eth0 has ${NET1}.10/24"
else
  emit fail addr 2 "h1 eth0 does not have ${NET1}.10/24"
  hint addr "Add it with: ip addr add ${NET1}.10/24 dev eth0 . Check with ip -br addr."
fi

# step 2: a default route, pointing at r1
if n h1 ip route show default 2>/dev/null | grep -q "via ${NET1}\.1"; then
  emit ok route 2 "h1 has a default route via ${NET1}.1"
else
  emit fail route 2 "h1 has no default route via ${NET1}.1"
  hint route "Add it with: ip route add default via ${NET1}.1 . Check with ip route."
fi

# step 3: the near side works
if reachable h1 "${NET1}.1"; then
  emit ok gw 2 "h1 reaches r1 at ${NET1}.1"
else
  emit fail gw 2 "h1 cannot reach r1 at ${NET1}.1"
  hint gw "If the address is set, check the interface is up: ip -br link show eth0."
fi

# step 4: the far side works, which needs the router
if reachable h1 "${NET2}.10"; then
  emit ok through 3 "h1 reaches h2 at ${NET2}.10 through the router"
else
  emit fail through 3 "h1 cannot reach h2 at ${NET2}.10"
  hint through "Reaching another subnet needs the default route, not just the address."
fi

# NEGATIVE: h1 must sit on its own segment only. Putting h1 directly on h2's
# subnet would make the ping work for the wrong reason.
if n h1 ip -o -4 addr show 2>/dev/null | grep -q "${NET2}\."; then
  emit fail own-segment 3 "h1 has an address in ${NET2}.0/24, it must only be on ${NET1}.0/24"
  hint own-segment "Remove the extra address. h1 should reach ${NET2}.0/24 by routing, not by being on it."
else
  emit ok own-segment 3 "h1 is only on its own segment"
fi

finish
