#!/usr/bin/env bash
# h3 is given to the learner already trunked: one subinterface per VLAN.
# The lab is about the switch, so the host end is done for you.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"; A="${NC_VAR_vlan_a:?}"; B="${NC_VAR_vlan_b:?}"
for pair in "${A} 10.${OCT}.${A}.13" "${B} 10.${OCT}.${B}.13"; do
  set -- $pair
  n h3 ip link add link eth0 name "eth0.$1" type vlan id "$1"
  n h3 ip addr add "$2/24" dev "eth0.$1"
  n h3 ip link set "eth0.$1" up
done
exit 0
