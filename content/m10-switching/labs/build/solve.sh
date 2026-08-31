#!/usr/bin/env bash
# CI only. Order matters: STP is enabled on the bridge before any port joins it,
# so the second cable never forwards while the loop is unmanaged.
source "${NC_LIB:?}"
PRIO="${NC_VAR_prio:?}"
OCT="${NC_VAR_octet:?}"
export -f n _S

n sw1 ip link add br0 type bridge stp_state 1 forward_delay 400 priority "$PRIO"
n sw1 ip link set br0 up
n sw2 ip link add br0 type bridge stp_state 1 forward_delay 400
n sw2 ip link set br0 up
for i in eth0 eth1 eth2; do
  n sw1 ip link set "$i" master br0
  n sw1 ip link set "$i" up
  n sw2 ip link set "$i" master br0
  n sw2 ip link set "$i" up
done

# Let the tree converge before handing back. check.sh polls too, but a solver
# that returns mid-election makes every later assertion look like a fault.
wait_for "n sw2 bridge link show | grep -q 'state blocking'" 60
wait_for "n h1 ping -c1 -W1 10.${OCT}.0.12" 60
exit 0
