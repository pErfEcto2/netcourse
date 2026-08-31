#!/usr/bin/env bash
# Give the learner name resolution and a restart helper. Nothing else: the CA,
# the certificates and the server config are the work.
source "${NC_LIB:?}"

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
H="${NC_VAR_host:?}"
SRV_IP="10.${OCT}.1.20"
D="${LAB_DIR:?}"

mkdir -p "$D/ca"

cat > "$D/restart-nginx.sh" <<'HELPER'
#!/bin/sh
# Restart nginx with /lab/nginx.conf and wait until it is listening.
CONF=/lab/nginx.conf
PORT=__PORT__
nginx -t -c "$CONF" || exit 1
if [ -f /lab/nginx.pid ]; then
  nginx -s stop -c "$CONF" 2>/dev/null
  i=0
  while [ -f /lab/nginx.pid ] && [ "$i" -lt 80 ]; do i=$((i+1)); sleep 0.1; done
fi
nginx -c "$CONF" || exit 1
i=0
while [ "$i" -lt 100 ]; do
  ss -ltn 2>/dev/null | grep -q ":${PORT} " && { echo "nginx is listening on ${PORT}"; exit 0; }
  i=$((i+1)); sleep 0.1
done
echo "nginx did not start listening on ${PORT}" >&2
exit 1
HELPER
sed -i "s/__PORT__/${PORT}/" "$D/restart-nginx.sh"
chmod 755 "$D/restart-nginx.sh"

for node in h1 srv; do
  dsh "$node" "grep -q ' www.${H}.lab.internal\$' /etc/hosts || printf '%s www.%s.lab.internal\n%s admin.%s.lab.internal\n' '${SRV_IP}' '${H}' '${SRV_IP}' '${H}' >> /etc/hosts" >/dev/null 2>&1
done
exit 0
