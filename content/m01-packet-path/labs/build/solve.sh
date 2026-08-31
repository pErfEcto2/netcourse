#!/usr/bin/env bash
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"
n h1 ip addr add "10.${OCT}.1.10/24" dev eth0
n h1 ip route add default via "10.${OCT}.1.1"
n h2 ip addr add "10.${OCT}.2.10/24" dev eth0
n h2 ip route add default via "10.${OCT}.2.1"
n r1 sysctl -w net.ipv4.ip_forward=1 >/dev/null
