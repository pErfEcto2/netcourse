#!/usr/bin/env bash
# Verifier for m08.lab.build
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
H="${NC_VAR_host:?}"
WWW="www.${H}.lab.internal"
ADM="admin.${H}.lab.internal"
SRV_IP="10.${OCT}.1.20"
D="${LAB_DIR:?}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# fetch <sni|-> <tag>   store the served chain and its leaf under $TMP
fetch() {
  local sni="$1" tag="$2" arg="-noservername"
  [ "$sni" != "-" ] && arg="-servername $sni"
  # shellcheck disable=SC2086
  n h1 timeout 10 openssl s_client -connect "${SRV_IP}:${PORT}" $arg -showcerts \
    </dev/null >"$TMP/${tag}.chain" 2>/dev/null
  awk '/-----BEGIN CERTIFICATE-----/{c++} c==1{print} /-----END CERTIFICATE-----/{if(c==1) exit}' \
    "$TMP/${tag}.chain" >"$TMP/${tag}.leaf" 2>/dev/null
}
fp() { openssl x509 -in "$1" -noout -fingerprint -sha256 2>/dev/null | sed 's/.*=//'; }
code() { dsh h1 "curl -q -sS -o /dev/null -w '%{http_code}' --max-time 10 $*" 2>/dev/null; }

fetch "$WWW" www
fetch "$ADM" adm
fetch "-"    def
n srv cat "$D/ca/root.crt"   >"$TMP/root.pem"   2>/dev/null
n srv cat "$D/ca/client.crt" >"$TMP/client.pem" 2>/dev/null

# 1. the root exists and is allowed to sign
if [ -s "$TMP/root.pem" ] && \
   openssl x509 -in "$TMP/root.pem" -noout -ext basicConstraints 2>/dev/null | grep -q "CA:TRUE"; then
  emit ok root-ca 2 "/lab/ca/root.crt is a CA certificate"
else
  emit fail root-ca 2 "/lab/ca/root.crt is missing or is not marked as a CA"
  hint root-ca "openssl req -x509 with -addext 'basicConstraints=critical,CA:TRUE' and -addext 'keyUsage=critical,keyCertSign,cRLSign'."
fi

# 2 and 3. each name gets its own certificate, with its own SAN, chaining to the root
for pair in "www:${WWW}" "adm:${ADM}"; do
  tag="${pair%%:*}"; name="${pair#*:}"
  id="sni-${tag}"
  if openssl x509 -in "$TMP/${tag}.leaf" -noout -ext subjectAltName 2>/dev/null | grep -q "DNS:${name}" \
     && openssl verify -CAfile "$TMP/root.pem" -untrusted "$TMP/${tag}.chain" \
          -verify_hostname "$name" "$TMP/${tag}.leaf" >/dev/null 2>&1; then
    emit ok "$id" 3 "SNI ${name} returns a certificate with that SAN, signed by your root"
  else
    emit fail "$id" 3 "SNI ${name} does not return a valid certificate for that name"
    hint "$id" "Check the server block whose server_name is ${name}, and read what comes back: openssl s_client -connect ${SRV_IP}:${PORT} -servername ${name} </dev/null | openssl x509 -noout -subject -ext subjectAltName"
  fi
done

# 4. NEGATIVE: one certificate carrying both names would make SNI irrelevant and
#    still answer both requests. Two names, two certificates.
FP_WWW="$(fp "$TMP/www.leaf")"
FP_ADM="$(fp "$TMP/adm.leaf")"
if [ -n "$FP_WWW" ] && [ -n "$FP_ADM" ] && [ "$FP_WWW" != "$FP_ADM" ]; then
  emit ok distinct 3 "the two names are served by two different certificates"
else
  emit fail distinct 3 "both names return the same certificate, so SNI is deciding nothing"
  hint distinct "Issue a separate leaf per name, each with only its own subjectAltName, and point each server block at its own ssl_certificate."
fi

# 5. a client that sends no SNI lands on the default server block
FP_DEF="$(fp "$TMP/def.leaf")"
if [ -n "$FP_DEF" ] && [ "$FP_DEF" = "$FP_WWW" ]; then
  emit ok default-vhost 1 "a handshake without SNI returns the www certificate"
else
  emit fail default-vhost 1 "a handshake without SNI does not return the www certificate"
  hint default-vhost "nginx uses the first server block on that listen address unless one is marked default_server."
fi

# 6. the client certificate is signed by the root and is allowed to be a client
if openssl verify -CAfile "$TMP/root.pem" "$TMP/client.pem" >/dev/null 2>&1 && \
   openssl x509 -in "$TMP/client.pem" -noout -ext extendedKeyUsage 2>/dev/null \
     | grep -qi "Web Client Authentication"; then
  emit ok client-cert 2 "/lab/ca/client.crt is signed by your root and carries clientAuth"
else
  emit fail client-cert 2 "/lab/ca/client.crt is missing, unsigned by your root, or lacks extendedKeyUsage clientAuth"
  hint client-cert "Sign it like the server leaves, but put extendedKeyUsage=clientAuth in its extension file."
fi

# 7. the public name works from h1 with the system trust store and no -k
if [ "$(code "https://${WWW}:${PORT}/")" = "200" ]; then
  emit ok curl-www 3 "curl on h1 gets 200 from ${WWW} using the system trust store"
else
  emit fail curl-www 3 "curl on h1 does not get 200 from ${WWW}"
  hint curl-www "Install the root on h1: copy it into /usr/local/share/ca-certificates/ with a .crt name, then run update-ca-certificates."
fi

# 8. the guarded name works when the client identifies itself
if [ "$(code "--cert /lab/ca/client.crt --key /lab/ca/client.key https://${ADM}:${PORT}/")" = "200" ]; then
  emit ok curl-admin 3 "curl on h1 gets 200 from ${ADM} when it presents the client certificate"
else
  emit fail curl-admin 3 "curl on h1 does not get 200 from ${ADM} with the client certificate"
  hint curl-admin "ssl_client_certificate must name the CA file, not a client leaf. Compare it against the acceptable CA names the server advertises."
fi

# 9. NEGATIVE: the same request without a client certificate must be refused.
#    Without this, ssl_verify_client off passes checks 7 and 8 as well.
BARE="$(code "https://${ADM}:${PORT}/")"
if [ "$BARE" != "200" ]; then
  emit ok mtls-required 3 "${ADM} refuses a request that presents no client certificate (got ${BARE:-no answer})"
else
  emit fail mtls-required 3 "${ADM} answered 200 without a client certificate, so it is not enforcing mutual TLS"
  hint mtls-required "Add ssl_verify_client on to the admin server block only, and leave the www block without it."
fi

# 10. NEGATIVE: the anchor on h1 must be the root, never a served leaf
BUNDLE=/etc/ssl/certs/ca-certificates.crt
ROOT_LINE="$(sed -n 2p "$TMP/root.pem" 2>/dev/null)"
LEAF_LINE="$(sed -n 2p "$TMP/www.leaf" 2>/dev/null)"
HAS_ROOT=1; HAS_LEAF=0
[ -n "$ROOT_LINE" ] && dsh h1 "grep -q -F '${ROOT_LINE}' ${BUNDLE}" >/dev/null 2>&1 || HAS_ROOT=0
[ -n "$LEAF_LINE" ] && dsh h1 "grep -q -F '${LEAF_LINE}' ${BUNDLE}" >/dev/null 2>&1 && HAS_LEAF=1
if [ "$HAS_ROOT" = "1" ] && [ "$HAS_LEAF" = "0" ]; then
  emit ok root-not-leaf 3 "h1 trusts the root CA and not a server leaf"
elif [ "$HAS_LEAF" = "1" ]; then
  emit fail root-not-leaf 3 "h1 trusts a server leaf directly instead of the root"
  hint root-not-leaf "Drop the leaf from /usr/local/share/ca-certificates/, run update-ca-certificates --fresh, then install /lab/ca/root.crt."
else
  emit fail root-not-leaf 3 "h1 does not have your root CA in its trust bundle"
  hint root-not-leaf "The file has to end in .crt. update-ca-certificates prints how many it added."
fi

finish
