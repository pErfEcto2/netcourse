#!/usr/bin/env bash
# Build a working resolution path, then break exactly one stage of it.
source "${NC_LIB:?}"
export -f n dsh dex _S 2>/dev/null || true

# named drops CAP_DAC_OVERRIDE at startup, so root inside the container cannot
# write a directory owned by the host user.
chmod 0777 "${LAB_DIR}"

OCT="${NC_VAR_octet:?}"
ZONE="${NC_VAR_zone:?}.internal"
HOST="${NC_VAR_host:?}"
LAST="${NC_VAR_last:?}"
FAULT="${NC_VAR_fault:?}"
LAN="10.${OCT}.5"

write_zone() {
  # $1 = "with" or "without" the host record
  cat > "${LAB_DIR}/db.zone" <<EOF
\$TTL 60
@       IN  SOA ns.${ZONE}. hostmaster.${ZONE}. (
                $2          ; serial
                3600        ; refresh
                600         ; retry
                604800      ; expire
                3600 )      ; negative TTL, and this is the one that bites
@       IN  NS  ns.${ZONE}.
ns      IN  A   ${LAN}.54
EOF
  if [ "$1" = "with" ]; then
    printf '%-8s IN  A   %s\n' "${HOST}" "${LAN}.${LAST}" >> "${LAB_DIR}/db.zone"
  fi
  chmod 0644 "${LAB_DIR}/db.zone"
}

write_unbound() {
  # $1 = listen interface, $2 = action for the office network
  cat > "${LAB_DIR}/unbound.conf" <<EOF
server:
    verbosity: 1
    interface: $1
    port: 53
    do-daemonize: yes
    username: ""
    chroot: ""
    directory: "/lab"
    pidfile: "/lab/unbound.pid"
    logfile: "/lab/unbound.log"
    use-syslog: no
    do-ip6: no
    do-not-query-localhost: no
    qname-minimisation: no
    cache-max-negative-ttl: 3600
    access-control: 0.0.0.0/0 refuse
    access-control: ${LAN}.0/24 $2
stub-zone:
    name: "${ZONE}"
    stub-addr: ${LAN}.54
    stub-prime: no
EOF
  chmod 0666 "${LAB_DIR}/unbound.conf"
}

cat > "${LAB_DIR}/named.conf" <<EOF
options {
    directory "/lab";
    pid-file "/lab/named.pid";
    listen-on { any; };
    listen-on-v6 { none; };
    recursion no;
    dnssec-validation no;
    allow-query { any; };
};
controls { };
zone "${ZONE}" {
    type primary;
    file "/lab/db.zone";
};
EOF
chmod 0644 "${LAB_DIR}/named.conf"

# defaults: everything correct, then one thing is broken below
LISTEN="0.0.0.0"
OFFICE="allow"
SEARCH="${ZONE}"
case "$FAULT" in
  acl)    OFFICE="refuse" ;;
  iface)  LISTEN="127.0.0.1" ;;
  search) SEARCH="wrong${OCT}.internal" ;;
esac

if [ "$FAULT" = "negcache" ]; then
  write_zone without 2026010101
else
  write_zone with 2026010101
fi
write_unbound "$LISTEN" "$OFFICE"

dsh auth "named -c /lab/named.conf"
wait_for "n auth ss -lnuH 'sport = :53' | grep -q ." 30

dsh cli "printf 'nameserver ${LAN}.53\nsearch ${SEARCH}\noptions timeout:2 attempts:1\n' > /etc/resolv.conf"

dsh res "unbound -c /lab/unbound.conf"
wait_for "n res ss -lnuH 'sport = :53' | grep -q ." 30

if [ "$FAULT" = "negcache" ]; then
  # somebody looks the name up before it exists, so the resolver caches the
  # NXDOMAIN with the negative TTL from the SOA
  wait_for "dsh cli \"dig +time=2 +tries=1 @${LAN}.53 ${HOST}.${ZONE} A\" | grep -q NXDOMAIN" 30
  # then the record is added at the origin and the zone is reloaded
  write_zone with 2026010102
  dsh auth "kill -HUP \$(cat /lab/named.pid)"
  wait_for "dsh cli \"dig +short +time=2 +tries=1 +norecurse @${LAN}.54 ${HOST}.${ZONE} A\" | grep -q '${LAN}.${LAST}'" 30
fi
exit 0
