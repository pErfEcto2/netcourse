#!/usr/bin/env bash
# Write every config file the lab needs. Nothing is started: that is the exercise.
source "${NC_LIB:?}"

# named drops CAP_DAC_OVERRIDE at startup, so root inside the container cannot
# write a directory owned by the host user. Open it up before named needs it.
chmod 0777 "${LAB_DIR}"

OCT="${NC_VAR_octet:?}"
ZONE="${NC_VAR_zone:?}.internal"
HOST="${NC_VAR_host:?}"
LAST="${NC_VAR_last:?}"
LAN="10.${OCT}.3"

cat > "${LAB_DIR}/db.zone" <<EOF
\$TTL 60
@       IN  SOA ns.${ZONE}. hostmaster.${ZONE}. (
                2026010101  ; serial, bump this on every edit
                3600        ; refresh
                600         ; retry
                604800      ; expire
                10 )        ; negative TTL
@       IN  NS  ns.${ZONE}.
ns      IN  A   ${LAN}.54
${HOST} IN  A   ${LAN}.${LAST}
EOF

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
    cache-max-negative-ttl: 10
    access-control: 0.0.0.0/0 refuse
    access-control: ${LAN}.0/24 allow
stub-zone:
    name: "${ZONE}"
    stub-addr: ${LAN}.54
    stub-prime: no
EOF

chmod 0644 "${LAB_DIR}/db.zone" "${LAB_DIR}/named.conf" "${LAB_DIR}/unbound.conf"
exit 0
