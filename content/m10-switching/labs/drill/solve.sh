#!/usr/bin/env bash
# CI only. Repairs whichever of the four faults was injected.
source "${NC_LIB:?}"
export -f n _S
OCT="${NC_VAR_octet:?}"
PRIO="${NC_VAR_prio:?}"

n sw1 ip link set br0 type bridge stp_state 1 priority "$PRIO" ageing_time 30000
n sw2 ip link set br0 type bridge stp_state 1 ageing_time 30000
for i in eth0 eth1 eth2; do
  n sw1 ip link set "$i" master br0
  n sw1 ip link set "$i" up
  n sw1 ip link set "$i" type bridge_slave learning on
done
for i in eth0 eth1 eth2 eth3; do
  n sw2 ip link set "$i" master br0
  n sw2 ip link set "$i" up
  n sw2 ip link set "$i" type bridge_slave learning on
done

tc_clear() {
  local s
  for s in sw1 sw2; do
    [ "$(n "$s" cat /sys/class/net/br0/bridge/topology_change 2>/dev/null || echo 1)" = "0" ] || return 1
  done
  return 0
}
export -f tc_clear
wait_for "n sw2 bridge link show | grep -q 'state blocking'" 60
wait_for "n h1 ping -c1 -W1 10.${OCT}.0.12" 45
wait_for 'tc_clear' 40
exit 0
