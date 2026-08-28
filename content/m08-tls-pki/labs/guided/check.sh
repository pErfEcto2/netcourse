#!/usr/bin/env bash
# Verifier for m08.lab.guided
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
NAME="${NC_VAR_host:?}.lab.internal"
WEB_IP="10.${OCT}.1.20"
D="${LAB_DIR:?}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Pull the chain the server actually serves, as h1 sees it, with SNI set.
n h1 timeout 10 openssl s_client -connect "${WEB_IP}:${PORT}" \
  -servername "$NAME" -showcerts </dev/null >"$TMP/chain.pem" 2>/dev/null
awk '/-----BEGIN CERTIFICATE-----/{c++} c==1{print} /-----END CERTIFICATE-----/{if(c==1) exit}' \
  "$TMP/chain.pem" >"$TMP/leaf.pem" 2>/dev/null
# Read the learner's root as root, so file modes cannot skew the verdict.
n web cat "$D/ca/root.crt" >"$TMP/root.pem" 2>/dev/null

# 1. the root CA exists and claims the right to sign
if [ -s "$TMP/root.pem" ] && \
   openssl x509 -in "$TMP/root.pem" -noout -ext basicConstraints 2>/dev/null | grep -q "CA:TRUE"; then
  emit ok ca 2 "/lab/ca/root.crt is a CA certificate"
else
  emit fail ca 2 "/lab/ca/root.crt is missing or does not carry basicConstraints CA:TRUE"
  hint ca "openssl req -x509 ... -addext 'basicConstraints=critical,CA:TRUE' writes that extension. Read it back with openssl x509 -noout -ext basicConstraints."
fi

# 2. something is serving TLS on the seeded port
if [ -s "$TMP/leaf.pem" ] && openssl x509 -in "$TMP/leaf.pem" -noout -subject >/dev/null 2>&1; then
  emit ok serve 2 "web returns a certificate on ${WEB_IP}:${PORT} for SNI ${NAME}"
else
  emit fail serve 2 "no certificate came back from ${WEB_IP}:${PORT}"
  hint serve "Run /lab/restart-nginx.sh on web and read what it prints. nginx -t -c /lab/nginx.conf names a bad path or an unreadable key."
fi

# 3. NEGATIVE: name validation must rest on a subjectAltName, not on the CN.
#    OpenSSL still falls back to the CN when no SAN exists, so a CN-only
#    certificate can pass curl. Read the extension itself.
SAN="$(openssl x509 -in "$TMP/leaf.pem" -noout -ext subjectAltName 2>/dev/null)"
if printf '%s' "$SAN" | grep -q "DNS:${NAME}"; then
  emit ok san 3 "the served certificate carries subjectAltName DNS:${NAME}"
else
  emit fail san 3 "the served certificate has no subjectAltName for ${NAME}"
  hint san "Extensions in a CSR are dropped at signing time unless you pass them. Put subjectAltName=DNS:${NAME} in a file and sign with -extfile."
fi

# 4. the served leaf chains to the learner's root, for this name, right now
if openssl verify -CAfile "$TMP/root.pem" -untrusted "$TMP/chain.pem" \
     -verify_hostname "$NAME" "$TMP/leaf.pem" >/dev/null 2>&1; then
  emit ok leaf 3 "the served certificate verifies against /lab/ca/root.crt for ${NAME}"
else
  emit fail leaf 3 "the served certificate does not verify against /lab/ca/root.crt for ${NAME}"
  hint leaf "Sign the leaf CSR with -CA /lab/ca/root.crt -CAkey /lab/ca/root.key, install the result at /lab/srv/fullchain.crt, then run /lab/restart-nginx.sh."
fi

# 5. NEGATIVE: reject the shortcut of keeping the self-signed certificate and
#    trusting it. A self-signed certificate is its own issuer.
SUBJ="$(openssl x509 -in "$TMP/leaf.pem" -noout -subject 2>/dev/null | sed 's/^subject=//')"
ISS="$(openssl x509 -in "$TMP/leaf.pem" -noout -issuer 2>/dev/null | sed 's/^issuer=//')"
if [ -n "$SUBJ" ] && [ "$SUBJ" != "$ISS" ]; then
  emit ok not-selfsigned 3 "the served certificate was issued by a CA, not by itself"
else
  emit fail not-selfsigned 3 "the served certificate is still self signed (issuer equals subject)"
  hint not-selfsigned "Issue a new leaf from the root instead of reusing the one that was already there. Its issuer must be your CA subject."
fi

# 6. the outcome that matters: plain curl on h1, no -k and no --cacert
CODE="$(dsh h1 "curl -q -sS -o /dev/null -w '%{http_code}' --max-time 10 https://${NAME}:${PORT}/" 2>/dev/null)"
if [ "$CODE" = "200" ]; then
  emit ok trust 3 "curl on h1 returns 200 using the system trust store"
else
  emit fail trust 3 "curl on h1 does not return 200 (got '${CODE:-no answer}')"
  hint trust "Copy the root to /usr/local/share/ca-certificates/ with a .crt suffix and run update-ca-certificates. Then read the curl error again."
fi

# 7. NEGATIVE: the trust anchor must be the root. Trusting the leaf itself also
#    silences the error and has to be rebuilt every time the service rekeys.
BUNDLE=/etc/ssl/certs/ca-certificates.crt
ROOT_LINE="$(sed -n 2p "$TMP/root.pem" 2>/dev/null)"
LEAF_LINE="$(sed -n 2p "$TMP/leaf.pem" 2>/dev/null)"
HAS_ROOT=1; HAS_LEAF=0
[ -n "$ROOT_LINE" ] && dsh h1 "grep -q -F '${ROOT_LINE}' ${BUNDLE}" >/dev/null 2>&1 || HAS_ROOT=0
[ -n "$LEAF_LINE" ] && dsh h1 "grep -q -F '${LEAF_LINE}' ${BUNDLE}" >/dev/null 2>&1 && HAS_LEAF=1
if [ "$HAS_ROOT" = "1" ] && [ "$HAS_LEAF" = "0" ]; then
  emit ok root-not-leaf 3 "h1 trusts the root CA and not the server leaf"
else
  if [ "$HAS_LEAF" = "1" ]; then
    emit fail root-not-leaf 3 "h1 trusts the server leaf certificate directly, which is the wrong anchor"
    hint root-not-leaf "Remove the leaf from /usr/local/share/ca-certificates/, rerun update-ca-certificates --fresh, and install /lab/ca/root.crt instead."
  else
    emit fail root-not-leaf 3 "h1 does not have the root CA in its trust bundle"
    hint root-not-leaf "Check that the copied file ends in .crt and that update-ca-certificates reported 1 added."
  fi
fi

finish
