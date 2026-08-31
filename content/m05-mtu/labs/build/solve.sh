#!/usr/bin/env bash
# CI only. Measures the underlay, sizes the tunnel, then captures the proof.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"
FARUNDER="10.${OCT}.4.10"
FAR="10.${OCT}.9.2"
CAP="$LAB_DIR/tunnel.pcap"

# bisect the underlay between the tunnel endpoints
LO=100
HI=1473
while [ $((HI - LO)) -gt 1 ]; do
  MID=$(((LO + HI) / 2))
  if n r1 ping -M do -s "$MID" -c1 -W1 "$FARUNDER" >/dev/null 2>&1; then
    LO=$MID
  else
    HI=$MID
  fi
done
UNDER=$((LO + 28))
TMTU=$((UNDER - 24))

dsh r1 "ip link set gre1 mtu ${TMTU}" >/dev/null 2>&1
dsh h2 "ip link set gre1 mtu ${TMTU}" >/dev/null 2>&1

rm -f "$CAP" "$CAP.log"
n r1 timeout 30 tcpdump -U -s0 -w "$CAP" -i eth1 -nn 'proto gre or icmp' 2>"$CAP.log" &
CAPPID=$!
wait_for "grep -q 'listening on' '$CAP.log'" 20

for _ in 1 2 3; do
  n h1 ping -M do -s $((TMTU - 28)) -c2 -W2 "$FAR" >/dev/null 2>&1
  [ "$(tshark -r "$CAP" -Y "ip.proto==47 && ip.len==${UNDER}" -T fields -e frame.number 2>/dev/null | grep -c .)" -ge 1 ] && break
done

n r1 pkill -INT -f "tcpdump.*${CAP}" >/dev/null 2>&1
wait "$CAPPID" 2>/dev/null
exit 0
