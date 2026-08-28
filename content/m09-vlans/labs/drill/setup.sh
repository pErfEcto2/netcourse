#!/usr/bin/env bash
# Build the VLAN segment the way it worked yesterday, then break one thing.
source "${NC_LIB:?}"
OCT="${NC_VAR_octet:?}"; A="${NC_VAR_vlan_a:?}"; B="${NC_VAR_vlan_b:?}"

# --- the switch ---------------------------------------------------------------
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

# --- the host end of the trunk -------------------------------------------------
for pair in "${A} 10.${OCT}.${A}.13" "${B} 10.${OCT}.${B}.13"; do
  set -- $pair
  n h3 ip link add link eth0 name "eth0.$1" type vlan id "$1"
  n h3 ip addr add "$2/24" dev "eth0.$1"
  n h3 ip link set "eth0.$1" up
done

# --- exactly one fault, chosen by the learner's seed ---------------------------
case "${NC_VAR_fault:?}" in
  trunk)
    # VLAN B was never added to the trunk port
    n sw bridge vlan del dev eth2 vid "$B"
    ;;
  pvid)
    # h1's access port carries the wrong VLAN id
    n sw bridge vlan del dev eth0 vid "$A"
    n sw bridge vlan add dev eth0 vid "$B" pvid untagged
    ;;
  vlan1)
    # VLAN 1 was never removed, and it is still the PVID on both access ports
    n sw bridge vlan add dev eth0 vid 1 pvid untagged
    n sw bridge vlan add dev eth1 vid 1 pvid untagged
    ;;
  subif)
    # the subinterface is named for VLAN B and was built with the next id along
    n h3 ip link del "eth0.${B}"
    n h3 ip link add link eth0 name "eth0.${B}" type vlan id "$((B + 1))"
    n h3 ip addr add "10.${OCT}.${B}.13/24" dev "eth0.${B}"
    n h3 ip link set "eth0.${B}" up
    ;;
  mtu)
    # the trunk NIC cannot carry a full size tagged frame any more
    n h3 ip link set eth0 mtu 1400
    ;;
esac
exit 0
