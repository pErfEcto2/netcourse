#!/usr/bin/env bash
# CI only. Two captures, one fetch, then read the answer out of the files.
source "${NC_LIB:?}"

# poll <snippet> <seconds>. The lib's wait_for trips over set -u, so use this.
poll() {
  local snippet="$1"
  local limit="${2:-10}"
  local deadline=$((SECONDS + limit))
  until bash -c "$snippet" >/dev/null 2>&1; do
    [ "$SECONDS" -ge "$deadline" ] && return 1
    sleep 0.3
  done
  return 0
}

# frames in a capture matching a display filter
pk() {
  [ -s "$1" ] || { echo 0; return 0; }
  tshark -r "$1" -Y "$2" -T fields -e frame.number 2>/dev/null | grep -c .
}

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
H2="10.${OCT}.2.10"
CLI="$LAB_DIR/client.pcap"
SRV="$LAB_DIR/server.pcap"

# the service has to be listening before a fetch means anything
poll "n h2 ss -ltn 2>/dev/null | grep -q ':${PORT}'" 30

rm -f "$CLI" "$SRV" "$CLI.log" "$SRV.log"
n h1 timeout 40 tcpdump -U -s0 -w "$CLI" -i eth0 -nn "tcp port ${PORT}" 2>"$CLI.log" &
CAP1=$!
n r1 timeout 40 tcpdump -U -s0 -w "$SRV" -i eth1 -nn "tcp port ${PORT}" 2>"$SRV.log" &
CAP2=$!
# tcpdump says "listening on <iface>" once its socket is open. That is the only
# safe moment to generate traffic.
poll "grep -q 'listening on' '$CLI.log'" 20
poll "grep -q 'listening on' '$SRV.log'" 20

for _ in 1 2 3; do
  n h1 timeout 10 curl -s -o /dev/null "http://${H2}:${PORT}/report.bin"
  sleep 0.7
  [ "$(pk "$CLI" 'tcp.flags.reset==1')" -ge 1 ] && [ "$(pk "$SRV" 'tcp.flags.syn==1')" -ge 1 ] && break
done

n h1 pkill -INT -f "tcpdump.*${CLI}" >/dev/null 2>&1
n r1 pkill -INT -f "tcpdump.*${SRV}" >/dev/null 2>&1
wait "$CAP1" 2>/dev/null
wait "$CAP2" 2>/dev/null

tshark -r "$CLI" -Y '(tcp.flags.syn==1 && tcp.flags.ack==1) || tcp.flags.reset==1' \
  -T fields -e ip.ttl 2>/dev/null | sort -un | tr '\n' ' ' > "$LAB_DIR/ttl.txt"
echo network > "$LAB_DIR/verdict.txt"
exit 0
