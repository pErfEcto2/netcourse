#!/usr/bin/env bash
# CI only. Bisects the path the way the learner is asked to.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"
H2="10.${OCT}.2.10"
CAP="$LAB_DIR/icmp.pcap"

rm -f "$CAP" "$CAP.log"
n h1 timeout 40 tcpdump -U -s0 -w "$CAP" -i eth0 -nn icmp 2>"$CAP.log" &
CAPPID=$!
wait_for "grep -q 'listening on' '$CAP.log'" 20

# provoke the router, then bisect for the edge
n h1 ping -M do -s 1472 -c2 -W2 "$H2" >/dev/null 2>&1
LO=100
HI=1473
while [ $((HI - LO)) -gt 1 ]; do
  MID=$(((LO + HI) / 2))
  if n h1 ping -M do -s "$MID" -c1 -W1 "$H2" >/dev/null 2>&1; then
    LO=$MID
  else
    HI=$MID
  fi
done
echo "$LO" > "$LAB_DIR/maxsize.txt"

wait_for "tshark -r '$CAP' -Y 'icmp.type==3 && icmp.code==4' -T fields -e frame.number 2>/dev/null | grep -q ." 10
n h1 pkill -INT -f "tcpdump.*${CAP}" >/dev/null 2>&1
wait "$CAPPID" 2>/dev/null
exit 0
