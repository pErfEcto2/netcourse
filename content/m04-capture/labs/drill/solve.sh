#!/usr/bin/env bash
# CI only. Capture the run, then write the fault the capture shows.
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

PORT="${NC_VAR_port:?}"
UPPORT="${NC_VAR_upport:?}"
FAULT="${NC_VAR_fault:?}"
CAP="$LAB_DIR/evidence.pcap"

poll "n h2 ss -ltn 2>/dev/null | grep -q ':${PORT}'" 30
poll "n h2 ss -ltn 2>/dev/null | grep -q ':${UPPORT}'" 30
n h1 ethtool -K eth0 gso off tso off gro off >/dev/null 2>&1

rm -f "$CAP" "$CAP.log"
n h1 timeout 120 tcpdump -U -s0 -w "$CAP" -i eth0 -nn \
  "tcp port ${PORT} or tcp port ${UPPORT}" 2>"$CAP.log" &
CAPPID=$!
poll "grep -q 'listening on' '$CAP.log'" 20

for _ in 1 2; do
  dsh h1 'sh /lab/reproduce.sh' >/dev/null 2>&1
  sleep 1
  [ "$(pk "$CAP" "tcp.port==${PORT} || tcp.port==${UPPORT}")" -ge 20 ] && break
done

n h1 pkill -INT -f "tcpdump.*${CAP}" >/dev/null 2>&1
wait "$CAPPID" 2>/dev/null

echo "$FAULT" > "$LAB_DIR/verdict.txt"
exit 0
