#!/usr/bin/env bash
# CI only. Proves the verifier passes on a correct solution.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"
n h1 ip addr add "10.${OCT}.1.10/24" dev eth0
n h1 ip link set eth0 up
n h1 ip route add default via "10.${OCT}.1.1"
