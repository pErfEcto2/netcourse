#!/usr/bin/env bash
# CI only. Repairs whichever fault was injected.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"
n r1 sysctl -w net.ipv4.ip_forward=1 >/dev/null
n r1 ip link set eth1 up
n h2 ip route replace default via "10.${OCT}.2.1"
