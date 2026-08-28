#!/usr/bin/env bash
# CI only. Repairs whichever of the four stages was broken.
source "${NC_LIB:?}"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
ZONE="${NC_VAR_zone:?}.internal"
HOST="${NC_VAR_host:?}"
LAST="${NC_VAR_last:?}"
LAN="10.${OCT}.5"

# 1. the origin: make sure the record is there and loaded
if ! grep -qE "^${HOST}[[:space:]]" "${LAB_DIR}/db.zone"; then
  printf '%-8s IN  A   %s\n' "${HOST}" "${LAN}.${LAST}" >> "${LAB_DIR}/db.zone"
  sed -i "s/^                2026010101/                2026010102/" "${LAB_DIR}/db.zone"
fi
dsh auth "kill -HUP \$(cat /lab/named.pid) 2>/dev/null; true"
wait_for "dsh cli \"dig +short +time=2 +tries=1 +norecurse @${LAN}.54 ${HOST}.${ZONE} A\" | grep -q '${LAN}.${LAST}'" 30

# 2. the resolver: listen on the office network, serve the office network only
cat > "${LAB_DIR}/unbound.conf" <<EOF
server:
    verbosity: 1
    interface: 0.0.0.0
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
    access-control: ${LAN}.0/24 allow
stub-zone:
    name: "${ZONE}"
    stub-addr: ${LAN}.54
    stub-prime: no
EOF

# 3. a restart also drops the cached negative answer
dsh res "kill \$(cat /lab/unbound.pid) 2>/dev/null; true"
wait_for "! n res ss -lnuH 'sport = :53' | grep -q ." 20
dsh res "unbound -c /lab/unbound.conf"
wait_for "n res ss -lnuH 'sport = :53' | grep -q ." 25

# 4. the stub: right resolver, right search domain
dsh cli "printf 'nameserver ${LAN}.53\nsearch ${ZONE}\noptions timeout:2 attempts:1\n' > /etc/resolv.conf"
wait_for "dsh cli \"getent hosts ${HOST}\" | grep -q '${LAN}.${LAST}'" 30
exit 0
