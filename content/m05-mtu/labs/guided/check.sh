#!/usr/bin/env bash
# Verifier for m05.lab.guided. The number has to be measured, not declared.
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
MTU="${NC_VAR_mtu:?}"
H2="10.${OCT}.2.10"
WANT=$((MTU - 28))
CAP="$LAB_DIR/icmp.pcap"

GOT=$(grep -oE '[0-9]+' "$LAB_DIR/maxsize.txt" 2>/dev/null | head -1)
if [ "${GOT:-0}" = "$WANT" ]; then
  emit ok maxsize 3 "maxsize.txt says ${GOT}, the largest DF payload this path carries"
else
  emit fail maxsize 3 "maxsize.txt should hold the largest -s value that crosses with DF set"
  hint maxsize "Bisect: ping -M do -s 1472 -c1 ${H2} , then narrow until one size replies and the next does not. Write that size alone into the file."
fi

if n h1 ip route get "$H2" 2>/dev/null | grep -q "mtu ${MTU}\b"; then
  emit ok cache 2 "h1 has learned path mtu ${MTU} for ${H2}"
else
  emit fail cache 2 "h1's route cache does not hold a learned path MTU for ${H2}"
  hint cache "Send something too big with DF set, then read it back: ip route get ${H2}"
fi

ICMPN=0
if [ -s "$CAP" ]; then
  ICMPN=$(tshark -r "$CAP" -Y "icmp.type==3 && icmp.code==4 && icmp.mtu==${MTU}" \
            -T fields -e frame.number 2>/dev/null | grep -c .)
fi
if [ "$ICMPN" -ge 1 ]; then
  emit ok icmp 2 "icmp.pcap holds the fragmentation needed message carrying mtu ${MTU}"
else
  emit fail icmp 2 "icmp.pcap does not hold an ICMP type 3 code 4 message with the path MTU in it"
  hint icmp "Capture while you probe: tcpdump -ni eth0 -s0 -w /lab/icmp.pcap icmp , then ping -M do -s 1472 -c2 ${H2}"
fi

# NEGATIVE: shrinking the local interface, or pinning an MTU on a route, makes
# the symptom go away without discovering anything. Both are rejected.
H1MTU=$(n h1 ip -o link show eth0 2>/dev/null | grep -oE 'mtu [0-9]+' | awk '{print $2}')
PINNED=$(n h1 ip route show 2>/dev/null | grep -c 'mtu ')
if [ "${H1MTU:-0}" = "1500" ] && [ "${PINNED:-0}" -eq 0 ]; then
  emit ok intact 3 "h1 still has a 1500 byte interface and no hand-pinned route MTU"
else
  emit fail intact 3 "h1 eth0 mtu is ${H1MTU:-unknown} and ${PINNED} routes carry a pinned mtu. Measure the path, do not redefine it"
  hint intact "Undo any 'ip link set eth0 mtu ...' and any 'ip route ... mtu ...'. The learned value belongs in the route cache, which ip route get shows and ip route show does not."
fi

finish
