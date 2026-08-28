#!/usr/bin/env bash
# CI only. Proves the verifier passes on a correct solution.
source "${NC_LIB:?}"
AGE="${NC_VAR_ageing:?}"
n sw1 ip link add br0 type bridge ageing_time "$AGE"
n sw1 ip link set br0 up
for i in eth0 eth1 eth2; do
  n sw1 ip link set "$i" master br0
  n sw1 ip link set "$i" up
done
exit 0
