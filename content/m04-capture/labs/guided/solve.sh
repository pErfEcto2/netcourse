#!/usr/bin/env bash
# CI only. Does what the learner is asked to do.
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

pk() {
  [ -s "$1" ] || { echo 0; return 0; }
  tshark -r "$1" -Y "$2" -T fields -e frame.number 2>/dev/null | grep -c .
}

# capture <node> <iface> <file>, fetch until the flow is in the file, stop cleanly
capture_fetch() {
  local node="$1" iface="$2" file="$3"
  rm -f "$file" "$file.log"
  n "$node" timeout 40 tcpdump -U -s0 -w "$file" -i "$iface" -nn "tcp port ${PORT}" 2>"$file.log" &
  local cap=$!
  poll "grep -q 'listening on' '$file.log'" 20
  local try
  for try in 1 2 3; do
    n h1 timeout 10 curl -s -o /dev/null "$URL"
    sleep 0.7
    [ "$(pk "$file" "tcp.port==${PORT}")" -ge 8 ] && break
  done
  n "$node" pkill -INT -f "tcpdump.*${file}" >/dev/null 2>&1
  wait "$cap" 2>/dev/null
}

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
H2="10.${OCT}.2.10"
URL="http://${H2}:${PORT}/report.bin"

poll "n h2 ss -ltn 2>/dev/null | grep -q ':${PORT}'" 30
n h1 ethtool -K eth0 gso off tso off gro off >/dev/null 2>&1

capture_fetch h1 eth0 "$LAB_DIR/inside.pcap"
capture_fetch r1 eth1 "$LAB_DIR/outside.pcap"

tshark -r "$LAB_DIR/inside.pcap" -Y 'tcp.flags.syn==1 && tcp.flags.ack==0' \
  -T fields -e tcp.options.mss_val 2>/dev/null | head -1 > "$LAB_DIR/mss.txt"
exit 0
