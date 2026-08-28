#!/usr/bin/env bash
# Verifier for m04.lab.guided. Grades the captures, not the commands.
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
H1="10.${OCT}.1.10"
R1OUT="10.${OCT}.2.1"
IN="$LAB_DIR/inside.pcap"
OUT="$LAB_DIR/outside.pcap"
MSSFILE="$LAB_DIR/mss.txt"

# count frames in a capture that match a display filter
pk() {
  [ -s "$1" ] || { echo 0; return 0; }
  tshark -r "$1" -Y "$2" -T fields -e frame.number 2>/dev/null | grep -c .
}

OFF=$(n h1 ethtool -k eth0 2>/dev/null | grep -cE '^(generic-segmentation-offload|tcp-segmentation-offload): off')
if [ "${OFF:-0}" -ge 2 ]; then
  emit ok offloads 2 "h1 eth0 has gso and tso off, so the capture shows wire-sized frames"
else
  emit fail offloads 2 "h1 eth0 still has segmentation offload on"
  hint offloads "On h1: ethtool -K eth0 gso off tso off gro off , then confirm with ethtool -k eth0."
fi

INFLOW=$(pk "$IN" "tcp.port==${PORT} && ip.addr==${H1}")
INSYN=$(pk "$IN" "tcp.port==${PORT} && tcp.flags.syn==1 && tcp.flags.ack==0")
if [ "$INFLOW" -ge 8 ] && [ "$INSYN" -ge 1 ]; then
  emit ok inside 2 "inside.pcap holds the flow with the pre-NAT source ${H1} (${INFLOW} frames)"
else
  emit fail inside 2 "inside.pcap does not hold a captured fetch from ${H1} on port ${PORT}"
  hint inside "Start tcpdump -ni eth0 -w /lab/inside.pcap 'tcp port ${PORT}' on h1 first, then run curl from a second shell."
fi

INNOISE=$(pk "$IN" "!(tcp.port==${PORT})")
if [ -s "$IN" ] && [ "$INNOISE" -eq 0 ]; then
  emit ok filtered 2 "inside.pcap contains the flow and nothing else"
else
  emit fail filtered 2 "inside.pcap contains ${INNOISE} frames that are not TCP port ${PORT}"
  hint filtered "Give tcpdump a capture filter as its last argument: 'tcp port ${PORT}'. Without it you also record the background pings."
fi

OUTFLOW=$(pk "$OUT" "tcp.port==${PORT} && ip.addr==${R1OUT}")
if [ "$OUTFLOW" -ge 8 ]; then
  emit ok outside 3 "outside.pcap holds the same flow after NAT, sourced from ${R1OUT}"
else
  emit fail outside 3 "outside.pcap does not hold the translated flow from ${R1OUT}"
  hint outside "Capture on r1, interface eth1, while the fetch runs: tcpdump -ni eth1 -w /lab/outside.pcap 'tcp port ${PORT}'"
fi

# NEGATIVE: the outside interface is past the masquerade, so h1's own address
# can never appear there. This rejects capturing on the wrong side, and it
# rejects copying inside.pcap over the top of outside.pcap.
OUTPRE=$(pk "$OUT" "ip.addr==${H1}")
if [ -s "$OUT" ] && [ "$OUTPRE" -eq 0 ]; then
  emit ok post-nat 3 "outside.pcap has no trace of ${H1}, which is what being past the NAT means"
else
  emit fail post-nat 3 "outside.pcap contains ${OUTPRE} frames carrying ${H1}, so it was not taken on the outside interface"
  hint post-nat "eth1 is the outside interface on r1. A capture there shows r1's own address as the source, never the client's."
fi

WANT=$(tshark -r "$IN" -Y 'tcp.flags.syn==1 && tcp.flags.ack==0' -T fields -e tcp.options.mss_val 2>/dev/null | head -1)
GOT=$(grep -oE '[0-9]+' "$MSSFILE" 2>/dev/null | head -1)
if [ -n "$WANT" ] && [ "$WANT" = "$GOT" ]; then
  emit ok mss 2 "mss.txt says ${GOT}, which matches the SYN in your own capture"
else
  emit fail mss 2 "mss.txt does not match the MSS in the client SYN of inside.pcap"
  hint mss "tshark -r /lab/inside.pcap -Y 'tcp.flags.syn==1 && tcp.flags.ack==0' -T fields -e tcp.options.mss_val"
fi

finish
