#!/usr/bin/env bash
# Stand up the service, the NAT and the background noise. The learner captures.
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
H2="10.${OCT}.2.10"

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

# r1 hides the client network behind its outside address
dsh r1 "nft add table ip nat
        nft add chain ip nat postrouting '{ type nat hook postrouting priority srcnat; policy accept; }'
        nft add rule ip nat postrouting oifname eth1 masquerade" >/dev/null 2>&1

# noise, so an unfiltered capture contains something it should not
docker exec -d "${LAB_NS_PREFIX}-h1" sh -c \
  "while true; do ping -c1 -W1 ${H2} >/dev/null 2>&1; sleep 1; done" >/dev/null 2>&1
exit 0
