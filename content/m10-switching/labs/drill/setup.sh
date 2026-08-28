#!/usr/bin/env bash
# Build the switched core to the site standard, then break exactly one thing.
source "${NC_LIB:?}"
export -f n _S
OCT="${NC_VAR_octet:?}"
PRIO="${NC_VAR_prio:?}"
FAULT="${NC_VAR_fault:?}"

# For the root fault the change window left sw1 at the default priority and gave
# sw2 a lower one, so sw2 wins the election. Every other fault starts compliant.
SW1P="$PRIO"
SW2P=32768
if [ "$FAULT" = "root" ]; then SW1P=32768; SW2P=16384; fi

# STP is enabled on each bridge before any port joins it, so the loop is never
# unmanaged even for a moment.
# max_age 600 is the shortest the kernel accepts next to forward_delay 400, and
# it shortens the topology change window, during which kernel STP overrides the
# ageing time with twice the forward delay.
BR_OPTS="stp_state 1 forward_delay 400 max_age 600 ageing_time 30000"
n sw1 ip link add br0 type bridge $BR_OPTS priority "$SW1P"
n sw2 ip link add br0 type bridge $BR_OPTS priority "$SW2P"
n sw1 ip link set br0 up
n sw2 ip link set br0 up
for i in eth0 eth1 eth2; do
  n sw1 ip link set "$i" master br0
  n sw1 ip link set "$i" up
done
for i in eth0 eth1 eth2 eth3; do
  n sw2 ip link set "$i" master br0
  n sw2 ip link set "$i" up
done

# Settle before breaking anything, so the fault is the only thing the learner
# finds and not a tree that is still converging. The blocked port may land on
# either switch, so count across both.
blocking_count() {
  local c=0 s
  for s in sw1 sw2; do
    c=$((c + $(n "$s" bridge link show 2>/dev/null | grep -c 'state blocking')))
  done
  printf '%s' "$c"
}
# While a topology change is in flight the kernel reports an ageing time of
# twice the forward delay rather than the configured one. Wait it out, or the
# learner opens the lab looking at a number nobody set.
tc_clear() {
  local s
  for s in sw1 sw2; do
    [ "$(n "$s" cat /sys/class/net/br0/bridge/topology_change 2>/dev/null || echo 1)" = "0" ] || return 1
  done
  return 0
}
export -f blocking_count tc_clear
wait_for '[ "$(blocking_count)" = "1" ]' 60
wait_for "n h1 ping -c1 -W1 10.${OCT}.0.12" 45
n h2 ping -c1 -W1 "10.${OCT}.0.11" >/dev/null 2>&1
n h3 ping -c1 -W1 "10.${OCT}.0.11" >/dev/null 2>&1
wait_for 'tc_clear' 40

case "$FAULT" in
  root)
    : ;;                                                  # already injected above
  learning)
    n sw1 ip link set eth0 type bridge_slave learning off
    mac=$(n h1 cat /sys/class/net/eth0/address 2>/dev/null)
    [ -n "$mac" ] && n sw1 bridge fdb del "$mac" dev eth0 master >/dev/null 2>&1
    ;;
  portdown)
    n sw2 ip link set eth1 down ;;
  ageing)
    n sw1 ip link set br0 type bridge ageing_time 100 ;;
esac
exit 0
