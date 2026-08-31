#!/usr/bin/env bash
# Verifier for m04.lab.build. The wire is the evidence, so the wire is graded.
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
H2="10.${OCT}.2.10"
CLI="$LAB_DIR/client.pcap"
SRV="$LAB_DIR/server.pcap"
TTL="$LAB_DIR/ttl.txt"
VER="$LAB_DIR/verdict.txt"

pk() {
  [ -s "$1" ] || { echo 0; return 0; }
  tshark -r "$1" -Y "$2" -T fields -e frame.number 2>/dev/null | grep -c .
}

CFLOW=$(pk "$CLI" "tcp.port==${PORT}")
CSYN=$(pk "$CLI" "tcp.port==${PORT} && tcp.flags.syn==1 && tcp.flags.ack==0")
CRST=$(pk "$CLI" "tcp.port==${PORT} && tcp.flags.reset==1")
if [ "$CFLOW" -ge 4 ] && [ "$CSYN" -ge 1 ] && [ "$CRST" -ge 1 ]; then
  emit ok client-cap 2 "client.pcap holds the whole fetch, handshake through reset (${CFLOW} frames)"
else
  emit fail client-cap 2 "client.pcap must hold one fetch on port ${PORT} including the SYN and the reset"
  hint client-cap "Start tcpdump -ni eth0 -w /lab/client.pcap 'tcp port ${PORT}' on h1 before you run curl."
fi

CRSTSRC=$(pk "$CLI" "tcp.flags.reset==1 && ip.src==${H2}")
if [ "$CRSTSRC" -ge 1 ]; then
  emit ok rst-claim 2 "the reset in client.pcap wears the server's address ${H2}"
else
  emit fail rst-claim 2 "client.pcap holds no reset claiming to come from ${H2}"
  hint rst-claim "tshark -r /lab/client.pcap -Y 'tcp.flags.reset==1' -T fields -e ip.src -e ip.ttl"
fi

# NEGATIVE: the far side must be a real second capture. A copy of client.pcap
# carries the reset, and a capture taken on r1's inside interface does too.
SSYN=$(pk "$SRV" "tcp.port==${PORT} && tcp.flags.syn==1")
SRST=$(pk "$SRV" "tcp.flags.reset==1")
if [ "$SSYN" -ge 1 ] && [ "$SRST" -eq 0 ]; then
  emit ok server-cap 3 "server.pcap shows the connection reaching h2 and no reset leaving it"
else
  emit fail server-cap 3 "server.pcap must be taken past r1: it needs the handshake (${SSYN} SYN frames) and zero resets (${SRST} found)"
  hint server-cap "Capture on r1 eth1, the interface facing h2, during the same fetch. Do not copy the client file."
fi

WANT=$(tshark -r "$CLI" -Y '(tcp.flags.syn==1 && tcp.flags.ack==1) || tcp.flags.reset==1' \
        -T fields -e ip.ttl 2>/dev/null | sort -un | tr '\n' ' ')
GOT=$(grep -oE '[0-9]+' "$TTL" 2>/dev/null | sort -un | tr '\n' ' ')
if [ -n "$WANT" ] && [ "$WANT" = "$GOT" ]; then
  emit ok ttl 2 "ttl.txt gives ${GOT}, the two TTLs in your own capture"
else
  emit fail ttl 2 "ttl.txt must hold the TTL of the SYN-ACK and the TTL of the reset from client.pcap"
  hint ttl "tshark -r /lab/client.pcap -Y 'tcp.flags.reset==1 || (tcp.flags.syn==1 && tcp.flags.ack==1)' -T fields -e ip.src -e ip.ttl"
fi

if grep -qiw network "$VER" 2>/dev/null; then
  emit ok verdict 3 "verdict.txt names the network"
else
  emit fail verdict 3 "verdict.txt does not name the party the evidence convicts"
  hint verdict "The reset was born one hop from the client and the server never saw the request. Name the remaining party."
fi

# NEGATIVE: a verdict that lists every party is not a verdict.
if grep -qiwE 'client|server' "$VER" 2>/dev/null; then
  emit fail one-answer 3 "verdict.txt names more than one party. One word, or it decides nothing"
  hint one-answer "Write exactly one of client, server or network into /lab/verdict.txt."
else
  emit ok one-answer 3 "verdict.txt commits to a single party"
fi

finish
