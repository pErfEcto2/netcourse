#!/usr/bin/env bash
# Start the services the lab talks about. No firewall state is created here:
# the learner builds all of it.
source "${NC_LIB:?}"
SVC="${NC_VAR_svc:?}"

cat >"$LAB_DIR/handler.sh" <<'EOS'
#!/bin/bash
# One HTTP reply, naming the node that answered, plus a log of who called.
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

start_server() {  # start_server <node> <port> [peerlog], retried until it listens
  local node="$1" port="$2" log="${3:-/dev/null}" deadline=$((SECONDS + 25))
  while ! n "$node" ss -ltn 2>/dev/null | grep -q ":${port} "; do
    dsh "$node" "setsid bash /lab/serve.sh ${port} ${log} >/dev/null 2>&1 </dev/null &" >/dev/null 2>&1
    [ "$SECONDS" -ge "$deadline" ] && return 1
    sleep 1
  done
  return 0
}

start_server fw "$SVC"
start_server fw 9999
start_server c1 7777




exit 0
