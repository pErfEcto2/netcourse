#!/usr/bin/env bash
# CI only. Proves the verifier passes on a correct solution.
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
WWW="www.${H}.lab.internal"
ADM="admin.${H}.lab.internal"
D="${LAB_DIR:?}"

cat > "$D/_solve_srv.sh" <<EOS
set -e
mkdir -p /lab/ca
cd /lab/ca

openssl req -x509 -newkey rsa:2048 -noenc -keyout root.key -out root.crt -days 3650 \\
  -subj "/CN=${H} Lab Root CA/O=netcourse" \\
  -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \\
  -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null

issue() {
  openssl req -new -newkey rsa:2048 -noenc -keyout "\$1.key" -out "\$1.csr" -subj "/CN=\$2" 2>/dev/null
  printf '%s\\n' \\
    "basicConstraints = critical, CA:FALSE" \\
    "keyUsage = critical, digitalSignature, keyEncipherment" \\
    "extendedKeyUsage = \$3" \\
    "subjectAltName = DNS:\$2" > "\$1.ext"
  openssl x509 -req -in "\$1.csr" -CA root.crt -CAkey root.key -CAcreateserial \\
    -days 397 -extfile "\$1.ext" -out "\$1.crt" 2>/dev/null
}

issue www    ${WWW} serverAuth
issue admin  ${ADM} serverAuth
issue client h1.${H}.lab.internal clientAuth
chmod 644 /lab/ca/*.crt /lab/ca/client.key

cat > /lab/nginx.conf <<'CONF'
worker_processes 1;
error_log /lab/nginx-error.log warn;
pid       /lab/nginx.pid;
events { worker_connections 64; }
http {
  access_log off;
  default_type text/plain;

  server {
    listen ${PORT} ssl default_server;
    server_name ${WWW};
    ssl_certificate     /lab/ca/www.crt;
    ssl_certificate_key /lab/ca/www.key;
    location / { return 200 "public\\n"; }
  }

  server {
    listen ${PORT} ssl;
    server_name ${ADM};
    ssl_certificate     /lab/ca/admin.crt;
    ssl_certificate_key /lab/ca/admin.key;
    ssl_client_certificate /lab/ca/root.crt;
    ssl_verify_client on;
    location / { return 200 "staff\\n"; }
  }
}
CONF

/lab/restart-nginx.sh
EOS

dsh srv "bash /lab/_solve_srv.sh" >/dev/null 2>&1
poll "docker exec ${LAB_NS_PREFIX}-srv ss -ltn 2>/dev/null | grep -q ':${PORT} '" 30

dsh h1 "cp /lab/ca/root.crt /usr/local/share/ca-certificates/lab-root.crt && update-ca-certificates" >/dev/null 2>&1
poll "docker exec ${LAB_NS_PREFIX}-h1 curl -q -s -o /dev/null --max-time 5 https://${WWW}:${PORT}/" 20
exit 0
