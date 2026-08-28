#!/usr/bin/env bash
# The partner's server, and the provider box that swallows the ICMP.
source "${NC_LIB:?}"
PORT="${NC_VAR_port:?}"

mkdir -p "$LAB_DIR/www"
head -c 1048576 /dev/urandom > "$LAB_DIR/www/big.bin"
head -c 1024 /dev/urandom > "$LAB_DIR/www/small.bin"

cat > "$LAB_DIR/nginx-lab.conf" <<CONF
server {
    listen ${PORT} default_server;
    root /lab/www;
    access_log off;
}
CONF
dsh h2 'cp /lab/nginx-lab.conf /etc/nginx/conf.d/lab.conf && nginx' >/dev/null 2>&1
wait_for "n h2 ss -ltn 2>/dev/null | grep -q ':${PORT}'" 20

# r2's policy: no ICMP unreachables leave it towards the partner network.
# This is the piece the learner is not allowed to touch.
dsh r2 "nft add table inet provider
        nft add chain inet provider output '{ type filter hook output priority filter; policy accept; }'
        nft add rule inet provider output oifname eth1 icmp type destination-unreachable drop" >/dev/null 2>&1
exit 0
