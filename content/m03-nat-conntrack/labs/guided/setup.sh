#!/usr/bin/env bash
# Start the public server. It logs the address every completed connection came
# from, which is how the lab proves the source was rewritten.
source "${NC_LIB:?}"
SVC="${NC_VAR_svc:?}"

cat >"$LAB_DIR/handler.sh" <<'EOS'
#!/bin/bash
log="${1:-/dev/null}"
name="$(hostname)"
echo "${SOCAT_PEERADDR:-unknown}" >>"$log" 2>/dev/null
printf 'HTTP/1.0 200 OK\r\nConnection: close\r\nContent-Type: text/plain\r\n\r\n%s\n' "$name"
EOS

cat >"$LAB_DIR/serve.sh" <<'EOS'
#!/bin/bash
# serve.sh <port> [peerlog]
port="$1"; log="${2:-/dev/null}"
exec socat -T10 TCP-LISTEN:"$port",fork,reuseaddr EXEC:"/lab/handler.sh $log"
EOS

chmod 0755 "$LAB_DIR/handler.sh" "$LAB_DIR/serve.sh"
: >"$LAB_DIR/peers-srv.txt"
chmod 0666 "$LAB_DIR/peers-srv.txt"

start_server() {  # start_server <node> <port> [peerlog], retried until it listens
  local node="$1" port="$2" log="${3:-/dev/null}" deadline=$((SECONDS + 25))
  while ! n "$node" ss -ltn 2>/dev/null | grep -q ":${port} "; do
    dsh "$node" "setsid bash /lab/serve.sh ${port} ${log} >/dev/null 2>&1 </dev/null &" >/dev/null 2>&1
    [ "$SECONDS" -ge "$deadline" ] && return 1
    sleep 1
  done
  return 0
}

start_server srv "$SVC" /lab/peers-srv.txt
exit 0
