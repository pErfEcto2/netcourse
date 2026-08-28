#!/usr/bin/env bash
# CI only. Repairs whichever of the six faults was injected.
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

PORT="${NC_VAR_port:?}"
NAME="${NC_VAR_host:?}.lab.internal"
D="${LAB_DIR:?}"

cat > "$D/_solve_srv.sh" <<EOS
set -e
cd /lab/ca

# the extension file may name the wrong host, so write the correct one back
printf '%s\\n' \\
  "basicConstraints = critical, CA:FALSE" \\
  "keyUsage = critical, digitalSignature, keyEncipherment" \\
  "extendedKeyUsage = serverAuth" \\
  "subjectAltName = DNS:${NAME}" > leaf.ext

# reissue from the original CSR with correct dates
openssl x509 -req -in leaf.csr -CA issuing.crt -CAkey issuing.key -CAcreateserial \\
  -days 397 -extfile leaf.ext -out leaf.crt 2>/dev/null

# serve leaf then issuing CA, so a client holding only the root can close it
cat leaf.crt issuing.crt > /lab/srv/fullchain.crt
chmod 644 /lab/srv/fullchain.crt /lab/ca/leaf.crt

# verify client certificates against the root, not against a retired CA
sed -i "s#ssl_client_certificate .*;#ssl_client_certificate /lab/ca/root.crt;#" /lab/nginx.conf

/lab/restart-nginx.sh
EOS

dsh srv "bash /lab/_solve_srv.sh" >/dev/null 2>&1
poll "docker exec ${LAB_NS_PREFIX}-srv ss -ltn 2>/dev/null | grep -q ':${PORT} '" 30

dsh h1 "cp /lab/ca/root.crt /usr/local/share/ca-certificates/lab-root.crt && update-ca-certificates" >/dev/null 2>&1
poll "docker exec ${LAB_NS_PREFIX}-h1 curl -q -s -o /dev/null --max-time 5 https://${NAME}:${PORT}/" 20
exit 0
