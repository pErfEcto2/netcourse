#!/usr/bin/env bash
# Build the batch job, then inject exactly one fault chosen by the learner's seed.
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

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
UPPORT="${NC_VAR_upport:?}"
FAULT="${NC_VAR_fault:?}"
H2="10.${OCT}.2.10"

mkdir -p "$LAB_DIR/www"
head -c 1100000 /dev/urandom > "$LAB_DIR/www/report.bin"
head -c 520000 /dev/urandom > "$LAB_DIR/payload.bin"

cat > "$LAB_DIR/nginx-lab.conf" <<CONF
server {
    listen ${PORT} default_server;
    root /lab/www;
    access_log off;
}
CONF
dsh h2 'cp /lab/nginx-lab.conf /etc/nginx/conf.d/lab.conf && nginx' >/dev/null 2>&1

# the collector on h2. In stall mode it accepts and never reads its socket.
cat > "$LAB_DIR/sink.py" <<'PY'
import socket, sys, time
mode, port = sys.argv[1], int(sys.argv[2])
srv = socket.socket()
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
if mode == "stall":
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
srv.bind(("0.0.0.0", port))
srv.listen(8)
while True:
    conn, _ = srv.accept()
    if mode == "stall":
        time.sleep(180)
    else:
        while conn.recv(65536):
            pass
    conn.close()
PY

MODE=read
[ "$FAULT" = "zerowin" ] && MODE=stall
docker exec -d "${LAB_NS_PREFIX}-h2" python3 /lab/sink.py "$MODE" "$UPPORT" >/dev/null 2>&1

cat > "$LAB_DIR/reproduce.sh" <<REPRO
#!/bin/sh
# nightly batch: push the batch file to the collector, then pull the report
echo "push  -> ${H2}:${UPPORT}"
timeout 15 nc -w 5 ${H2} ${UPPORT} < /lab/payload.bin
echo "pull  <- ${H2}:${PORT}"
curl -s -o /dev/null -m 25 -w 'report: %{size_download} bytes in %{time_total}s\n' \
  http://${H2}:${PORT}/report.bin
echo "done"
REPRO
chmod 0755 "$LAB_DIR/reproduce.sh"

poll "n h2 ss -ltn 2>/dev/null | grep -q ':${PORT}'" 15
poll "n h2 ss -ltn 2>/dev/null | grep -q ':${UPPORT}'" 15

case "$FAULT" in
  rst)
    dsh r1 "nft add table inet mb
            nft add chain inet mb forward '{ type filter hook forward priority filter; policy accept; }'
            nft add rule inet mb forward tcp dport ${PORT} tcp flags '&' psh == psh reject with tcp reset" >/dev/null 2>&1
    ;;
  loss)
    n r1 tc qdisc add dev eth0 root netem delay 10ms loss 12% >/dev/null 2>&1
    ;;
  reorder)
    n r1 tc qdisc add dev eth0 root netem delay 20ms reorder 50% 50% >/dev/null 2>&1
    ;;
  zerowin)
    : # the collector is already running in stall mode
    ;;
esac
exit 0
