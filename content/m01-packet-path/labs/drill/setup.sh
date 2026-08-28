#!/usr/bin/env bash
# Inject exactly one fault, chosen by the learner's seed.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"
case "${NC_VAR_fault:?}" in
  forward) n r1 sysctl -w net.ipv4.ip_forward=0 >/dev/null ;;
  route)   n h2 ip route del default via "10.${OCT}.2.1" >/dev/null 2>&1 ;;
  link)    n r1 ip link set eth1 down ;;
esac
exit 0
