#!/usr/bin/env bash
# Stand up nginx on web with a self-signed certificate, so the learner meets a
# real verify failure before they build anything.
source "${NC_LIB:?}"

# lib.sh wait_for trips over `set -u` in this bash, so poll locally instead.
# Same contract: run the snippet until it succeeds or the deadline passes.
poll() {
  local snip="$1"
  local limit="${2:-20}"
  local deadline=$((SECONDS + limit))
  until bash -c "$snip" >/dev/null 2>&1; do
    [ "$SECONDS" -ge "$deadline" ] && return 1
    sleep 0.3
  done
  return 0
}

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
HOSTNAME_="${NC_VAR_host:?}"
NAME="${HOSTNAME_}.lab.internal"
WEB_IP="10.${OCT}.1.20"
D="${LAB_DIR:?}"

mkdir -p "$D/srv" "$D/ca"

# The certificate the learner finds in place: correct name, correct dates,
# signed by nobody. Verify return code 18, self signed certificate.
openssl req -x509 -newkey rsa:2048 -noenc \
  -keyout "$D/srv/server.key" -out "$D/srv/fullchain.crt" -days 397 \
  -subj "/CN=${NAME}/O=made in a hurry" \
  -addext "basicConstraints=critical,CA:FALSE" \
  -addext "keyUsage=critical,digitalSignature,keyEncipherment" \
  -addext "extendedKeyUsage=serverAuth" \
  -addext "subjectAltName=DNS:${NAME}" >/dev/null 2>&1
chmod 644 "$D/srv/server.key"

cat > "$D/nginx.conf" <<CONF
worker_processes 1;
error_log /lab/nginx-error.log warn;
pid       /lab/nginx.pid;
events { worker_connections 64; }
http {
  access_log off;
  default_type text/plain;
  server {
    listen ${PORT} ssl default_server;
    server_name ${NAME};

    ssl_certificate     /lab/srv/fullchain.crt;
    ssl_certificate_key /lab/srv/server.key;

    location / { return 200 "${NAME} is up\n"; }
  }
}
CONF

# No systemd in a container. This is the restart the learner is told to use.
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

# Both nodes resolve the service name. There is no DNS in this lab.
for node in h1 web; do
  dsh "$node" "grep -q ' ${NAME}\$' /etc/hosts || printf '%s %s\n' '${WEB_IP}' '${NAME}' >> /etc/hosts" >/dev/null 2>&1
done

dsh web "/lab/restart-nginx.sh" >/dev/null 2>&1
poll "docker exec ${LAB_NS_PREFIX}-web ss -ltn 2>/dev/null | grep -q ':${PORT} '" 30
exit 0
