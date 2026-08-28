#!/usr/bin/env bash
# CI only. Proves the verifier passes on a correct solution.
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
NAME="${NC_VAR_host:?}.lab.internal"
D="${LAB_DIR:?}"

cat > "$D/_solve_web.sh" <<EOS
set -e
mkdir -p /lab/ca /lab/srv
cd /lab/ca

openssl req -x509 -newkey rsa:2048 -noenc -keyout root.key -out root.crt -days 3650 \\
  -subj "/CN=Lab Root CA/O=netcourse" \\
  -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \\
  -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null

openssl req -new -newkey rsa:2048 -noenc -keyout leaf.key -out leaf.csr \\
  -subj "/CN=${NAME}" 2>/dev/null

cat > leaf.ext <<'EXT'
basicConstraints = critical, CA:FALSE
keyUsage         = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName   = DNS:${NAME}
EXT

openssl x509 -req -in leaf.csr -CA root.crt -CAkey root.key -CAcreateserial \\
  -days 397 -extfile leaf.ext -out leaf.crt 2>/dev/null

cp leaf.crt /lab/srv/fullchain.crt
cp leaf.key /lab/srv/server.key
chmod 644 /lab/ca/root.crt /lab/srv/fullchain.crt
/lab/restart-nginx.sh
EOS

dsh web "bash /lab/_solve_web.sh" >/dev/null 2>&1
poll "docker exec ${LAB_NS_PREFIX}-web ss -ltn 2>/dev/null | grep -q ':${PORT} '" 30

dsh h1 "cp /lab/ca/root.crt /usr/local/share/ca-certificates/lab-root.crt && update-ca-certificates" >/dev/null 2>&1
poll "docker exec ${LAB_NS_PREFIX}-h1 curl -q -s -o /dev/null --max-time 5 https://${NAME}:${PORT}/" 20
exit 0
