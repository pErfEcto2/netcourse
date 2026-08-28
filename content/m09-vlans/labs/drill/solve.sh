#!/usr/bin/env bash
# CI only. Repairs whichever fault was injected, without asking which one it was.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"; A="${NC_VAR_vlan_a:?}"; B="${NC_VAR_vlan_b:?}"

# access ports: one VLAN each, VLAN 1 gone, correct PVID
n sw bridge vlan del dev eth0 vid 1 2>/dev/null
n sw bridge vlan del dev eth1 vid 1 2>/dev/null
n sw bridge vlan del dev eth0 vid "$B" 2>/dev/null
n sw bridge vlan del dev eth1 vid "$A" 2>/dev/null
n sw bridge vlan add dev eth0 vid "$A" pvid untagged
n sw bridge vlan add dev eth1 vid "$B" pvid untagged

# trunk: both VLANs, tagged
n sw bridge vlan add dev eth2 vid "$A"
n sw bridge vlan add dev eth2 vid "$B"

# host end: right id, right address, full size frames
n h3 ip link set eth0 mtu 1500
for pair in "${A} 10.${OCT}.${A}.13" "${B} 10.${OCT}.${B}.13"; do
  set -- $pair
  n h3 ip link del "eth0.$1" 2>/dev/null
  n h3 ip link add link eth0 name "eth0.$1" type vlan id "$1"
  n h3 ip addr add "$2/24" dev "eth0.$1"
  n h3 ip link set "eth0.$1" mtu 1500
  n h3 ip link set "eth0.$1" up
done
