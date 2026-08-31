#!/usr/bin/env bash
# Verifier for m05.lab.build. The tunnel MTU must be right, and the wire must show it.
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
UNDER="${NC_VAR_under:?}"
WANT=$((UNDER - 24))
FAR="10.${OCT}.9.2"
CAP="$LAB_DIR/tunnel.pcap"

ifmtu() { n "$1" ip -o link show "$2" 2>/dev/null | grep -oE 'mtu [0-9]+' | awk '{print $2}'; }
pk() {
  [ -s "$1" ] || { echo 0; return 0; }
  tshark -r "$1" -Y "$2" -T fields -e frame.number 2>/dev/null | grep -c .
}

R1MTU=$(ifmtu r1 gre1)
if [ "${R1MTU:-0}" = "$WANT" ]; then
  emit ok gre-r1 3 "r1 gre1 mtu is ${WANT}, the underlay minus the GRE header"
else
  emit fail gre-r1 3 "r1 gre1 mtu is ${R1MTU:-missing}, which does not match the measured path"
  hint gre-r1 "Measure the underlay from r1 with ping -M do -s to 10.${OCT}.4.10, add 28 to the largest size that crosses, then subtract 24 for GRE."
fi

H2MTU=$(ifmtu h2 gre1)
if [ "${H2MTU:-0}" = "$WANT" ]; then
  emit ok gre-h2 2 "h2 gre1 mtu is ${WANT} as well, so the return direction is sized too"
else
  emit fail gre-h2 2 "h2 gre1 mtu is ${H2MTU:-missing}. Each endpoint sizes what it sends"
  hint gre-h2 "The far end needs the same value: ip link set gre1 mtu ${WANT} on h2."
fi

if n h1 ping -M do -s $((WANT - 28)) -c1 -W2 "$FAR" >/dev/null 2>&1; then
  emit ok inner 2 "h1 fills the tunnel exactly and the reply comes back"
else
  emit fail inner 2 "h1 cannot pass a full-size packet through the tunnel to ${FAR}"
  hint inner "Once both tunnel MTUs are right, ping -M do -s $((WANT - 28)) ${FAR} must succeed from h1."
fi

FULL=$(pk "$CAP" "ip.proto==47 && ip.len==${UNDER}")
if [ "$FULL" -ge 1 ]; then
  emit ok proof-frame 2 "tunnel.pcap holds a tunnelled packet of exactly ${UNDER} bytes"
else
  emit fail proof-frame 2 "tunnel.pcap does not show a full-size encapsulated packet on the underlay"
  hint proof-frame "Capture on the underlay interface with 'proto gre or icmp', then send an inner ping of $((WANT - 28)) bytes from h1 with DF set."
fi

# NEGATIVE: a correct MTU means nothing on the path ever has to complain, and
# nothing gets fragmented. Either would mean the number is still wrong.
BAD=$(pk "$CAP" "icmp.type==3 && icmp.code==4")
FRAG=$(pk "$CAP" "ip.flags.mf==1 || ip.frag_offset>0")
if [ -s "$CAP" ] && [ "$BAD" -eq 0 ] && [ "$FRAG" -eq 0 ]; then
  emit ok proof-clean 3 "no fragmentation needed messages and no fragments in the capture"
else
  if [ -s "$CAP" ]; then
    emit fail proof-clean 3 "the capture still shows ${BAD} fragmentation needed messages and ${FRAG} fragments"
  else
    emit fail proof-clean 3 "there is no capture at /lab/tunnel.pcap to prove anything with"
  fi
  hint proof-clean "Set both tunnel MTUs first, then take the proof capture. A file recorded while you were still probing holds the old evidence."
fi

# NEGATIVE: only the two tunnel interfaces were yours to change.
H1MTU=$(ifmtu h1 eth0)
H2LINK=$(ifmtu h2 eth0)
P1LINK=$(ifmtu p1 eth1)
if [ "${H1MTU:-0}" = "1500" ] && [ "${H2LINK:-0}" = "$UNDER" ] && [ "${P1LINK:-0}" = "$UNDER" ]; then
  emit ok untouched 3 "every physical link is as you found it"
else
  emit fail untouched 3 "a link MTU changed: h1 eth0 ${H1MTU:-?}, h2 eth0 ${H2LINK:-?}, p1 eth1 ${P1LINK:-?}"
  hint untouched "Put the physical MTUs back. The fix belongs on gre1, not on the hosts and not on the provider's link."
fi

finish
