#!/usr/bin/env bash
# Serve the file, then put a device in the middle that answers for the server.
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

PORT="${NC_VAR_port:?}"

mkdir -p "$LAB_DIR/www"
head -c 300000 /dev/urandom > "$LAB_DIR/www/report.bin"

cat > "$LAB_DIR/nginx-lab.conf" <<CONF
server {
    listen ${PORT} default_server;
    root /lab/www;
    access_log off;
}
CONF
dsh h2 'cp /lab/nginx-lab.conf /etc/nginx/conf.d/lab.conf && nginx' >/dev/null 2>&1
poll "n h2 ss -ltn 2>/dev/null | grep -q ':${PORT}'" 15

# the middlebox: it eats the request and answers with a forged reset
dsh r1 "nft add table inet mb
        nft add chain inet mb forward '{ type filter hook forward priority filter; policy accept; }'
        nft add rule inet mb forward tcp dport ${PORT} tcp flags '&' psh == psh reject with tcp reset" >/dev/null 2>&1
exit 0
