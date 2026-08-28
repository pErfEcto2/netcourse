#!/usr/bin/env bash
# Verifier for m05.lab.drill. The transfer must work, the segment size on the
# wire must prove why, and the parts you do not own must be untouched.
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
MTU="${NC_VAR_mtu:?}"
PORT="${NC_VAR_port:?}"
H2="10.${OCT}.3.10"
LIMIT=$((MTU - 40))
CAP="$LAB_DIR/verify.pcap"

ifmtu() { n "$1" ip -o link show "$2" 2>/dev/null | grep -oE 'mtu [0-9]+' | awk '{print $2}'; }

SMALL=$(n h1 timeout 10 curl -s -o /dev/null -w '%{size_download}' \
          --max-time 8 "http://${H2}:${PORT}/small.bin" 2>/dev/null)
if [ "${SMALL:-0}" = "1024" ]; then
  emit ok small 2 "small requests still work, as they always did"
else
  emit fail small 2 "the small request no longer works, so something else broke on the way"
  hint small "Whatever you changed on r1 must not stop ordinary traffic. Check your ruleset with nft list ruleset."
fi

# grade the wire: what MSS does the client SYN carry once it reaches the narrow link
rm -f "$CAP" "$CAP.log"
n r2 timeout 25 tcpdump -U -s0 -w "$CAP" -i eth0 -nn "tcp port ${PORT}" 2>"$CAP.log" &
CAPPID=$!
wait_for "grep -q 'listening on' '$CAP.log'" 15
n h1 timeout 10 curl -s -o /dev/null --max-time 8 "http://${H2}:${PORT}/small.bin" >/dev/null 2>&1
# tcpdump keeps packets in its ring until it reads them, so wait for the SYN to
# reach the file before stopping the capture. Killing it early loses the frame.
wait_for "tshark -r '$CAP' -Y 'tcp.flags.syn==1' -T fields -e frame.number 2>/dev/null | grep -q ." 10
n r2 pkill -INT -f "tcpdump.*${CAP}" >/dev/null 2>&1
wait "$CAPPID" 2>/dev/null

MSSVALS=$(tshark -r "$CAP" -Y 'tcp.flags.syn==1 && tcp.flags.ack==0' \
            -T fields -e tcp.options.mss_val 2>/dev/null | grep -oE '^[0-9]+$' | sort -un)
TOOBIG=0
for v in $MSSVALS; do [ "$v" -gt "$LIMIT" ] && TOOBIG=$((TOOBIG + 1)); done
if [ -n "$MSSVALS" ] && [ "$TOOBIG" -eq 0 ]; then
  emit ok mss-wire 3 "every client SYN crosses the narrow link announcing $(echo $MSSVALS | tr '\n' ' '), at or under ${LIMIT}"
else
  emit fail mss-wire 3 "the client SYN still announces $(echo ${MSSVALS:-nothing} | tr '\n' ' ') on the narrow link, and ${LIMIT} is the largest that fits"
  hint mss-wire "The endpoints agree the segment size in the handshake. Rewrite it as it passes r1: tcp option maxseg size set rt mtu, in a forward chain."
fi

BIG=$(n h1 timeout 30 curl -s -o /dev/null -w '%{size_download}' \
        --max-time 25 "http://${H2}:${PORT}/big.bin" 2>/dev/null)
if [ "${BIG:-0}" = "1048576" ]; then
  emit ok big 3 "the 1 MB download completes from h1"
else
  emit fail big 3 "the large download still stalls, ${BIG:-0} bytes of 1048576 arrived"
  hint big "h2 keeps resending one oversized segment because nothing tells it to shrink. Stop it agreeing to that size in the first place."
fi

# NEGATIVE: r2 is the provider's box. Its ICMP policy is not yours to repair.
if n r2 nft list ruleset 2>/dev/null | grep -q 'icmp type destination-unreachable drop'; then
  emit ok provider-policy 3 "r2's ICMP policy is exactly as you found it"
else
  emit fail provider-policy 3 "r2's ICMP drop rule is gone. The provider said no, so that fix was not available"
  hint provider-policy "Put r2 back the way it was and solve it on r1 instead. In the real version of this, you have no login on r2 at all."
fi

# NEGATIVE: shrinking every host to 1400 also makes the symptom go away, and
# taxes every other flow those hosts have.
H1M=$(ifmtu h1 eth0)
H2M=$(ifmtu h2 eth0)
if [ "${H1M:-0}" = "1500" ] && [ "${H2M:-0}" = "1500" ]; then
  emit ok host-mtu 3 "h1 and h2 still have 1500 byte interfaces"
else
  emit fail host-mtu 3 "an interface MTU was lowered: h1 ${H1M:-?}, h2 ${H2M:-?}. That is a tax on every other flow those hosts have"
  hint host-mtu "Set them back to 1500. The fix has to live on r1 and it has to be per-path, not per-host."
fi

# NEGATIVE: the narrow link belongs to the provider too.
R1L=$(ifmtu r1 eth1)
R2L=$(ifmtu r2 eth0)
if [ "${R1L:-0}" = "$MTU" ] && [ "${R2L:-0}" = "$MTU" ]; then
  emit ok link-mtu 3 "the provider link is still ${MTU} on both ends"
else
  emit fail link-mtu 3 "the narrow link changed: r1 eth1 ${R1L:-?}, r2 eth0 ${R2L:-?}. It carries ${MTU} and that is not negotiable"
  hint link-mtu "Set the link back to ${MTU} on both ends. You cannot widen someone else's link by editing your side of it."
fi

finish
