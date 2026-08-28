#!/usr/bin/env bash
# CI only. Starts both servers, points the stub at the resolver, adds a record.
source "${NC_LIB:?}"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
ZONE="${NC_VAR_zone:?}.internal"
HOST="${NC_VAR_host:?}"
LAST="${NC_VAR_last:?}"
HOST2="${NC_VAR_host2:?}"
LAST2="${NC_VAR_last2:?}"
LAN="10.${OCT}.3"

dsh auth "named -c /lab/named.conf"
wait_for "dsh cli \"dig +short +time=2 +tries=1 +norecurse @${LAN}.54 ${HOST}.${ZONE} A\" | grep -q '${LAN}.${LAST}'" 30

dsh res "unbound -c /lab/unbound.conf"
wait_for "dsh cli \"dig +short +time=2 +tries=1 @${LAN}.53 ${HOST}.${ZONE} A\" | grep -q '${LAN}.${LAST}'" 30

dsh cli "printf 'nameserver ${LAN}.53\nsearch ${ZONE}\n' > /etc/resolv.conf"

# add the second record and bump the serial, then reload
sed -i "s/^                2026010101/                2026010102/" "${LAB_DIR}/db.zone"
printf '%-8s IN  A   %s\n' "${HOST2}" "${LAN}.${LAST2}" >> "${LAB_DIR}/db.zone"
dsh auth "kill -HUP \$(cat /lab/named.pid)"
wait_for "dsh cli \"dig +short +time=2 +tries=1 @${LAN}.53 ${HOST2}.${ZONE} A\" | grep -q '${LAN}.${LAST2}'" 30
exit 0
