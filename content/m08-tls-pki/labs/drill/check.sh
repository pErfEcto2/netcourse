#!/usr/bin/env bash
# Verifier for m08.lab.drill. The same checks run whichever fault was seeded.
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
NAME="${NC_VAR_host:?}.lab.internal"
SRV_IP="10.${OCT}.1.20"
D="${LAB_DIR:?}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

n h1 timeout 10 openssl s_client -connect "${SRV_IP}:${PORT}" \
  -servername "$NAME" -showcerts </dev/null >"$TMP/chain.pem" 2>/dev/null
awk '/-----BEGIN CERTIFICATE-----/{c++} c==1{print} /-----END CERTIFICATE-----/{if(c==1) exit}' \
  "$TMP/chain.pem" >"$TMP/leaf.pem" 2>/dev/null
n srv cat "$D/ca/root.crt"    >"$TMP/root.pem"    2>/dev/null
n srv cat "$D/ca/issuing.crt" >"$TMP/issuing.pem" 2>/dev/null

code() { dsh h1 "curl -q -sS -o /dev/null -w '%{http_code}' --max-time 10 $*" 2>/dev/null; }

# 1. the public path, from h1, with the system trust store and no -k
if [ "$(code "https://${NAME}:${PORT}/")" = "200" ]; then
  emit ok public 3 "curl on h1 gets 200 from https://${NAME}:${PORT}/"
else
  emit fail public 3 "curl on h1 still fails on https://${NAME}:${PORT}/"
  hint public "Read the curl error word for word, then compare it with what the server sends: openssl s_client -connect ${SRV_IP}:${PORT} -servername ${NAME} -showcerts </dev/null"
fi

# 2. the guarded path, with the client certificate that already exists
if [ "$(code "--cert /lab/ca/client.crt --key /lab/ca/client.key https://${NAME}:${PORT}/admin/")" = "200" ]; then
  emit ok admin 3 "curl on h1 gets 200 from /admin/ with the client certificate"
else
  emit fail admin 3 "curl on h1 does not get 200 from /admin/ with the client certificate"
  hint admin "Ask the server which CA it will accept clients from: openssl s_client -connect ${SRV_IP}:${PORT} -servername ${NAME} </dev/null 2>&1 | grep -A2 'Acceptable client certificate CA names'"
fi

# 3. the server sends the issuing CA as well as the leaf
CERTS="$(grep -c 'BEGIN CERTIFICATE' "$TMP/chain.pem" 2>/dev/null)"
[ -z "$CERTS" ] && CERTS=0
if [ "$CERTS" -ge 2 ]; then
  emit ok chain-served 2 "the server sends ${CERTS} certificates, so the issuing CA travels with the leaf"
else
  emit fail chain-served 2 "the server sends ${CERTS} certificate(s); clients holding only the root cannot close the chain"
  hint chain-served "cat /lab/ca/leaf.crt /lab/ca/issuing.crt > /lab/srv/fullchain.crt, then /lab/restart-nginx.sh. Leaf first."
fi

# 4. replay the client decision offline: chain, name and dates, against the root
if openssl verify -CAfile "$TMP/root.pem" -untrusted "$TMP/chain.pem" \
     -verify_hostname "$NAME" "$TMP/leaf.pem" >/dev/null 2>&1; then
  emit ok chain-verifies 3 "the served certificate chains to the root, matches ${NAME} and is inside its validity window"
else
  DETAIL="$(openssl verify -CAfile "$TMP/root.pem" -untrusted "$TMP/chain.pem" \
             -verify_hostname "$NAME" "$TMP/leaf.pem" 2>&1 | grep -m1 error | tr -d '\n')"
  emit fail chain-verifies 3 "the served certificate does not verify: ${DETAIL:-nothing came back from the server}"
  hint chain-verifies "openssl x509 -in /lab/srv/fullchain.crt -noout -subject -dates -ext subjectAltName says what the certificate claims. Reissue from /lab/ca/leaf.csr with a corrected /lab/ca/leaf.ext."
fi

# 5. the root that was in service is still the root. A wholesale PKI rebuild is
#    not a repair, and it hides which of the six faults you were given.
PIN="$(cat "$D/.nc-root-pin" 2>/dev/null)"
NOW="$(openssl x509 -in "$TMP/root.pem" -noout -fingerprint -sha256 2>/dev/null | sed 's/.*=//')"
if [ -n "$PIN" ] && [ "$NOW" = "$PIN" ]; then
  emit ok root-pinned 2 "/lab/ca/root.crt is still the root that was in service"
else
  emit fail root-pinned 2 "/lab/ca/root.crt is not the root this service was built on"
  hint root-pinned "Put the original root back and repair the deployment instead. Rebuilding the CA replaces the problem rather than finding it."
fi

# 6. NEGATIVE: the admin path must still refuse a caller with no certificate.
#    Deleting ssl_verify_client makes check 2 pass and is not a repair.
BARE="$(code "https://${NAME}:${PORT}/admin/")"
if [ "$BARE" != "200" ]; then
  emit ok mtls-enforced 3 "/admin/ still refuses a request with no client certificate (got ${BARE:-no answer})"
else
  emit fail mtls-enforced 3 "/admin/ answered 200 without a client certificate, so client verification was removed"
  hint mtls-enforced "Put client verification back in /lab/nginx.conf. The repair is the CA the server checks against, not whether it checks."
fi

# 7. NEGATIVE: the anchor stays the root. Adding the leaf or the issuing CA to
#    the client trust store also silences the error and hides a server side bug.
BUNDLE=/etc/ssl/certs/ca-certificates.crt
ROOT_LINE="$(sed -n 2p "$TMP/root.pem" 2>/dev/null)"
LEAF_LINE="$(sed -n 2p "$TMP/leaf.pem" 2>/dev/null)"
INT_LINE="$(sed -n 2p "$TMP/issuing.pem" 2>/dev/null)"
HAS_ROOT=1; EXTRA=""
[ -n "$ROOT_LINE" ] && dsh h1 "grep -q -F '${ROOT_LINE}' ${BUNDLE}" >/dev/null 2>&1 || HAS_ROOT=0
[ -n "$LEAF_LINE" ] && dsh h1 "grep -q -F '${LEAF_LINE}' ${BUNDLE}" >/dev/null 2>&1 && EXTRA="the served leaf"
[ -n "$INT_LINE" ] && dsh h1 "grep -q -F '${INT_LINE}' ${BUNDLE}" >/dev/null 2>&1 && EXTRA="the issuing CA"
if [ "$HAS_ROOT" = "1" ] && [ -z "$EXTRA" ]; then
  emit ok trust-anchor 3 "h1 trusts the root and nothing below it"
elif [ -n "$EXTRA" ]; then
  emit fail trust-anchor 3 "h1 has ${EXTRA} in its trust bundle, which papers over a server side fault"
  hint trust-anchor "Remove it from /usr/local/share/ca-certificates/, run update-ca-certificates --fresh, keep only the root, and fix what the server serves."
else
  emit fail trust-anchor 3 "h1 does not have the root CA in its trust bundle"
  hint trust-anchor "cp /lab/ca/root.crt /usr/local/share/ca-certificates/lab-root.crt && update-ca-certificates"
fi

finish
