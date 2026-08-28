#!/usr/bin/env bash
# CI only. Proves the verifier passes on a correct solution.
source "${NC_LIB:?}"
A="${NC_VAR_vlan_a:?}"; B="${NC_VAR_vlan_b:?}"

n sw ip link add br0 type bridge vlan_filtering 1
n sw ip link set br0 up
for i in eth0 eth1 eth2; do
  n sw ip link set "$i" master br0
  n sw ip link set "$i" up
done
n sw bridge vlan del dev eth0 vid 1
n sw bridge vlan del dev eth1 vid 1
n sw bridge vlan add dev eth0 vid "$A" pvid untagged
n sw bridge vlan add dev eth1 vid "$B" pvid untagged
n sw bridge vlan add dev eth2 vid "$A"
n sw bridge vlan add dev eth2 vid "$B"
