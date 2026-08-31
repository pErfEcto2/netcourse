#!/usr/bin/env bash
# Build the tunnel the way it was built in production: with the default MTU.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"

dsh r1 "ip link add gre1 type gre local 10.${OCT}.2.1 remote 10.${OCT}.4.10 ttl 64
        ip link set gre1 mtu 1476 up
        ip addr add 10.${OCT}.9.1/30 dev gre1" >/dev/null 2>&1

dsh h2 "ip link add gre1 type gre local 10.${OCT}.4.10 remote 10.${OCT}.2.1 ttl 64
        ip link set gre1 mtu 1476 up
        ip addr add 10.${OCT}.9.2/30 dev gre1
        ip route add 10.${OCT}.1.0/24 via 10.${OCT}.9.1 dev gre1" >/dev/null 2>&1

wait_for "n r1 ip -o link show gre1 2>/dev/null | grep -q UP" 15
exit 0
