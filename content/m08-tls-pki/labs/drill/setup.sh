#!/usr/bin/env bash
# Build a working two tier PKI and an mTLS endpoint, then break exactly one
# thing, chosen by the learner's seed.
source "${NC_LIB:?}"

# lib.sh wait_for trips over `set -u` in this bash, so poll locally instead.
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
H="${NC_VAR_host:?}"
FAULT="${NC_VAR_fault:?}"
NAME="${H}.lab.internal"
SRV_IP="10.${OCT}.1.20"
D="${LAB_DIR:?}"

mkdir -p "$D/ca" "$D/srv"
cd "$D/ca" || exit 2

# ---- a two tier PKI: root signs an issuing CA, the issuing CA signs the leaf --
openssl req -x509 -newkey rsa:2048 -noenc -keyout root.key -out root.crt -days 3650 \
  -subj "/CN=${H} Lab Root CA/O=netcourse" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:1" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" >/dev/null 2>&1

openssl req -new -newkey rsa:2048 -noenc -keyout issuing.key -out issuing.csr \
  -subj "/CN=${H} Lab Issuing CA/O=netcourse" >/dev/null 2>&1
printf '%s\n' \
  "basicConstraints = critical, CA:TRUE, pathlen:0" \
  "keyUsage = critical, keyCertSign, cRLSign" > issuing.ext
openssl x509 -req -in issuing.csr -CA root.crt -CAkey root.key -CAcreateserial \
  -days 1825 -extfile issuing.ext -out issuing.crt >/dev/null 2>&1

openssl req -new -newkey rsa:2048 -noenc -keyout leaf.key -out leaf.csr \
  -subj "/CN=${NAME}" >/dev/null 2>&1
printf '%s\n' \
  "basicConstraints = critical, CA:FALSE" \
  "keyUsage = critical, digitalSignature, keyEncipherment" \
  "extendedKeyUsage = serverAuth" \
  "subjectAltName = DNS:${NAME}" > leaf.ext
openssl x509 -req -in leaf.csr -CA issuing.crt -CAkey issuing.key -CAcreateserial \
  -days 397 -extfile leaf.ext -out leaf.crt >/dev/null 2>&1

openssl req -new -newkey rsa:2048 -noenc -keyout client.key -out client.csr \
  -subj "/CN=h1.${NAME}" >/dev/null 2>&1
printf '%s\n' \
  "basicConstraints = critical, CA:FALSE" \
  "keyUsage = critical, digitalSignature" \
  "extendedKeyUsage = clientAuth" \
  "subjectAltName = DNS:h1.${NAME}" > client.ext
# Client certificates come from the root directly, so the server verifies them
# against one file at the default depth.
openssl x509 -req -in client.csr -CA root.crt -CAkey root.key -CAcreateserial \
  -days 397 -extfile client.ext -out client.crt >/dev/null 2>&1

cp leaf.key "$D/srv/server.key"
cat leaf.crt issuing.crt > "$D/srv/fullchain.crt"
chmod 644 "$D"/ca/*.crt "$D"/ca/*.key "$D/srv/fullchain.crt" "$D/srv/server.key"

# The grader pins the root that was in service, so a wholesale PKI rebuild does
# not count as a repair.
openssl x509 -in root.crt -noout -fingerprint -sha256 | sed 's/.*=//' > "$D/.nc-root-pin"

# ---- the service ------------------------------------------------------------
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

    ssl_client_certificate /lab/ca/root.crt;
    ssl_verify_client optional;

    location / { return 200 "${NAME} public\n"; }

    location /admin/ {
      if (\$ssl_client_verify != SUCCESS) { return 403 "client certificate required\n"; }
      return 200 "${NAME} staff\n";
    }
  }
}
CONF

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
  dsh "$node" "grep -q ' ${NAME}\$' /etc/hosts || printf '%s %s\n' '${SRV_IP}' '${NAME}' >> /etc/hosts" >/dev/null 2>&1
done
dsh h1 "cp /lab/ca/root.crt /usr/local/share/ca-certificates/lab-root.crt && update-ca-certificates" >/dev/null 2>&1

# ---- break exactly one thing ------------------------------------------------
case "$FAULT" in
  chain)
    # the intermediate is dropped from what the server serves
    cp leaf.crt "$D/srv/fullchain.crt"
    ;;
  san)
    printf '%s\n' \
      "basicConstraints = critical, CA:FALSE" \
      "keyUsage = critical, digitalSignature, keyEncipherment" \
      "extendedKeyUsage = serverAuth" \
      "subjectAltName = DNS:legacy.${NAME}" > leaf.ext
    openssl x509 -req -in leaf.csr -CA issuing.crt -CAkey issuing.key -CAcreateserial \
      -days 397 -extfile leaf.ext -out leaf.crt >/dev/null 2>&1
    cat leaf.crt issuing.crt > "$D/srv/fullchain.crt"
    ;;
  expired)
    NB="$(date -u -d '400 days ago' +%y%m%d%H%M%SZ)"
    NA="$(date -u -d '3 days ago' +%y%m%d%H%M%SZ)"
    openssl x509 -req -in leaf.csr -CA issuing.crt -CAkey issuing.key -CAcreateserial \
      -extfile leaf.ext -not_before "$NB" -not_after "$NA" -out leaf.crt >/dev/null 2>&1
    cat leaf.crt issuing.crt > "$D/srv/fullchain.crt"
    ;;
  notyet)
    NB="$(date -u -d '21 days' +%y%m%d%H%M%SZ)"
    NA="$(date -u -d '400 days' +%y%m%d%H%M%SZ)"
    openssl x509 -req -in leaf.csr -CA issuing.crt -CAkey issuing.key -CAcreateserial \
      -extfile leaf.ext -not_before "$NB" -not_after "$NA" -out leaf.crt >/dev/null 2>&1
    cat leaf.crt issuing.crt > "$D/srv/fullchain.crt"
    ;;
  roottrust)
    dsh h1 "rm -f /usr/local/share/ca-certificates/lab-root.crt && update-ca-certificates --fresh" >/dev/null 2>&1
    ;;
  clientca)
    openssl req -x509 -newkey rsa:2048 -noenc -keyout retired.key -out retired.crt \
      -days 3650 -subj "/CN=${H} Retired CA/O=netcourse" \
      -addext "basicConstraints=critical,CA:TRUE" \
      -addext "keyUsage=critical,keyCertSign,cRLSign" >/dev/null 2>&1
    chmod 644 retired.crt
    sed -i "s#ssl_client_certificate .*;#ssl_client_certificate /lab/ca/retired.crt;#" "$D/nginx.conf"
    ;;
esac
chmod 644 "$D"/ca/*.crt "$D/srv/fullchain.crt" 2>/dev/null

dsh srv "/lab/restart-nginx.sh" >/dev/null 2>&1
poll "docker exec ${LAB_NS_PREFIX}-srv ss -ltn 2>/dev/null | grep -q ':${PORT} '" 30
exit 0
