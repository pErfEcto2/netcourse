#!/usr/bin/env bash
# CI only. Two views, two zone files, one authoritative server.
source "${NC_LIB:?}"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
ZONE="${NC_VAR_zone:?}.internal"
HOST="${NC_VAR_host:?}"
SECRET="${NC_VAR_secret:?}"
LAST="${NC_VAR_last:?}"
LAST2="${NC_VAR_last2:?}"

cat > "${LAB_DIR}/db.inside" <<EOF
\$TTL 60
@        IN SOA ns.${ZONE}. hostmaster.${ZONE}. ( 2026010101 3600 600 604800 60 )
@        IN NS  ns.${ZONE}.
ns       IN A   10.${OCT}.4.53
${HOST}  IN A   10.${OCT}.4.${LAST}
${SECRET} IN A  10.${OCT}.4.${LAST2}
EOF

cat > "${LAB_DIR}/db.outside" <<EOF
\$TTL 60
@        IN SOA ns.${ZONE}. hostmaster.${ZONE}. ( 2026010101 3600 600 604800 60 )
@        IN NS  ns.${ZONE}.
ns       IN A   198.51.100.53
${HOST}  IN A   203.0.113.${LAST}
EOF

cat > "${LAB_DIR}/named.conf" <<EOF
options {
    directory "/lab";
    pid-file "/lab/named.pid";
    listen-on { any; };
    listen-on-v6 { none; };
    recursion no;
    dnssec-validation no;
};
controls { };

view "internal" {
    match-clients { 10.${OCT}.4.0/24; localhost; };
    allow-query { any; };
    zone "${ZONE}" { type primary; file "/lab/db.inside"; };
};

view "external" {
    match-clients { any; };
    allow-query { any; };
    zone "${ZONE}" { type primary; file "/lab/db.outside"; };
};
EOF

dsh dns "named -c /lab/named.conf"
wait_for "dsh lan1 \"dig +short +time=2 +tries=1 @10.${OCT}.4.53 ${HOST}.${ZONE} A\" | grep -q '10.${OCT}.4.${LAST}'" 30
wait_for "dsh wan1 \"dig +short +time=2 +tries=1 @198.51.100.53 ${HOST}.${ZONE} A\" | grep -q '203.0.113.${LAST}'" 30
exit 0
