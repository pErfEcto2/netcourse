#!/usr/bin/env bash
# Verifier for m09.lab.build
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"; A="${NC_VAR_vlan_a:?}"; B="${NC_VAR_vlan_b:?}"
IP_H2="10.${OCT}.${B}.12"
IP_TA="10.${OCT}.${A}.13"
IP_TB="10.${OCT}.${B}.13"

SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO="sudo -n"
# Never ping straight after a config change: a fresh bridge port takes a moment
# to settle. Poll with wait_for instead of sleeping a fixed time.
ping_ok() { wait_for "$SUDO ip netns exec ${LAB_NS_PREFIX}-$1 ping -c1 -W1 $2" "${3:-15}"; }

# vlan_flags <port> <vid>   prints the flag text for that vid, exit 1 if absent
vlan_flags() {
  n sw bridge vlan show dev "$1" 2>/dev/null \
    | tail -n +2 \
    | sed 's/^[^[:space:]]*[[:space:]]//' \
    | awk -v v="$2" '{ if ($1 == v) { $1=""; print; f=1 } } END { exit !f }'
}
vids() {
  n sw bridge vlan show dev "$1" 2>/dev/null \
    | tail -n +2 \
    | sed 's/^[^[:space:]]*[[:space:]]//' \
    | awk 'NF && $1 ~ /^[0-9]+$/ { print $1 }'
}
is_access() { vlan_flags "$1" "$2" 2>/dev/null | grep -q "PVID" && vlan_flags "$1" "$2" | grep -q "Untagged"; }
is_tagged() { local f; f=$(vlan_flags "$1" "$2") || return 1; ! grep -q "Untagged" <<<"$f"; }

# vlan_dev_for <vid>   name of the h3 interface that carries that vid, if any
vlan_dev_for() {
  n h3 ip -d link show 2>/dev/null \
    | awk -v v="$1" '/^[0-9]+: /{dev=$2; sub(/@.*/,"",dev); sub(/:$/,"",dev)}
                     /vlan protocol/ { for (i=1;i<NF;i++) if ($i=="id" && $(i+1)==v) print dev }' \
    | head -1
}

# --- the switch ---------------------------------------------------------------
FILT=$(n sw cat /sys/class/net/br0/bridge/vlan_filtering 2>/dev/null || echo missing)
if [ "$FILT" = "1" ]; then
  emit ok filtering 3 "sw has br0 with vlan_filtering 1"
else
  emit fail filtering 3 "sw needs a bridge br0 with vlan_filtering 1, found: ${FILT}"
  hint filtering "ip link add br0 type bridge vlan_filtering 1 . Without the option the bridge ignores every tag."
fi

if is_access eth0 "$A" && ! vlan_flags eth0 1 >/dev/null 2>&1; then
  emit ok access-a 2 "sw eth0 is an access port in VLAN ${A} and is out of VLAN 1"
else
  emit fail access-a 2 "sw eth0 must be an access port in VLAN ${A}, with VLAN 1 removed"
  hint access-a "bridge vlan del dev eth0 vid 1 ; bridge vlan add dev eth0 vid ${A} pvid untagged"
fi

if is_access eth1 "$B" && ! vlan_flags eth1 1 >/dev/null 2>&1; then
  emit ok access-b 2 "sw eth1 is an access port in VLAN ${B} and is out of VLAN 1"
else
  emit fail access-b 2 "sw eth1 must be an access port in VLAN ${B}, with VLAN 1 removed"
  hint access-b "The same two commands as eth0, one VLAN along."
fi

if is_tagged eth2 "$A" && is_tagged eth2 "$B"; then
  emit ok trunk 2 "sw eth2 carries VLAN ${A} and VLAN ${B} tagged"
else
  emit fail trunk 2 "sw eth2 must carry VLAN ${A} and VLAN ${B}, both tagged"
  hint trunk "bridge vlan add dev eth2 vid ${A} , with no pvid and no untagged keyword."
fi

# --- the host end of the trunk ------------------------------------------------
DEV_A=$(vlan_dev_for "$A")
if [ -n "$DEV_A" ] && n h3 ip -o -4 addr show dev "$DEV_A" 2>/dev/null | grep -q "10\.${OCT}\.${A}\.13/24"; then
  emit ok subif-a 2 "h3 has ${DEV_A} on VLAN ${A} with 10.${OCT}.${A}.13/24"
else
  emit fail subif-a 2 "h3 needs a VLAN ${A} subinterface on eth0 holding 10.${OCT}.${A}.13/24"
  hint subif-a "ip link add link eth0 name eth0.${A} type vlan id ${A} , then the address, then set it up."
fi

DEV_B=$(vlan_dev_for "$B")
if [ -n "$DEV_B" ] && n h3 ip -o -4 addr show dev "$DEV_B" 2>/dev/null | grep -q "10\.${OCT}\.${B}\.13/24"; then
  emit ok subif-b 2 "h3 has ${DEV_B} on VLAN ${B} with 10.${OCT}.${B}.13/24"
else
  emit fail subif-b 2 "h3 needs a VLAN ${B} subinterface on eth0 holding 10.${OCT}.${B}.13/24"
  hint subif-b "Check the id you gave, not the name. ip -d link show tells you the real vlan id."
fi

# --- the outcome ---------------------------------------------------------------
if ping_ok h1 "$IP_TA"; then
  emit ok reach-a 3 "h1 reaches h3 at ${IP_TA} on VLAN ${A}"
else
  emit fail reach-a 3 "h1 cannot reach h3 at ${IP_TA}"
  hint reach-a "Three places have to agree on VLAN ${A}: the access port, the trunk port, and the subinterface id on h3."
fi

if ping_ok h2 "$IP_TB"; then
  emit ok reach-b 3 "h2 reaches h3 at ${IP_TB} on VLAN ${B}"
else
  emit fail reach-b 3 "h2 cannot reach h3 at ${IP_TB}"
  hint reach-b "Same three places, VLAN ${B} this time."
fi

# --- on the wire: tagged on the trunk, untagged on the access port -------------
CAPDIR="${LAB_DIR:-/tmp}"

# capture <node> <file>   start tcpdump on that node and wait until it listens,
# so traffic generated afterwards cannot be missed.
capture() {
  : > "$2"
  n "$1" timeout 20 tcpdump -l -nne -i eth0 vlan > "$2" 2>&1 &
  CAP_PID=$!
  wait_for "grep -q 'listening on' '$2'" 10
}
stop_capture() { kill "$CAP_PID" 2>/dev/null; wait "$CAP_PID" 2>/dev/null; return 0; }

TRUNK_CAP="${CAPDIR}/m09-trunk.txt"
capture h3 "$TRUNK_CAP"
n h1 ping -c 6 -i 0.3 -W1 "$IP_TA" >/dev/null 2>&1
if wait_for "grep -qE 'vlan ${A}[,[:space:]]' '$TRUNK_CAP'" 8; then
  emit ok tagged-trunk 3 "frames on h3 eth0 carry VLAN tag ${A}"
else
  emit fail tagged-trunk 3 "no frame tagged ${A} was seen on h3 eth0, so the trunk is not tagging"
  hint tagged-trunk "Watch it yourself: tcpdump -nne -i eth0 vlan on h3. Without -e the tag is never printed."
fi
stop_capture
artifact "$TRUNK_CAP"

ACCESS_CAP="${CAPDIR}/m09-access.txt"
capture h1 "$ACCESS_CAP"
n h1 ping -c 6 -i 0.3 -W1 "$IP_TA" >/dev/null 2>&1
stop_capture
if grep -qE 'vlan [0-9]+' "$ACCESS_CAP"; then
  emit fail untagged-access 2 "tagged frames arrived on h1 eth0. An access port strips the tag on egress"
  hint untagged-access "eth0 on sw needs the untagged keyword as well as pvid."
else
  emit ok untagged-access 2 "h1 sees no tagged frames, the access port strips on egress"
fi

# --- NEGATIVE: the two access hosts must never reach each other ----------------
if ping_ok h1 "$IP_H2" 4; then
  emit fail isolated 3 "h1 reached h2 at ${IP_H2}. Two VLANs that can talk to each other are one VLAN"
  hint isolated "Look for a port in both VLANs, a PVID left at 1, or vlan_filtering still 0."
else
  emit ok isolated 3 "h1 cannot reach h2, the VLANs stay separate"
fi

# --- NEGATIVE: the access ports must share no VLAN -----------------------------
SHARED=$(comm -12 <(vids eth0 | sort -u) <(vids eth1 | sort -u) | tr '\n' ' ')
if [ -n "${SHARED// /}" ]; then
  emit fail separation 3 "sw eth0 and eth1 are both in VLAN(s) ${SHARED}, which joins the two hosts"
  hint separation "An access port belongs to one VLAN and no other, VLAN 1 included."
else
  emit ok separation 3 "sw eth0 and eth1 share no VLAN"
fi

# --- NEGATIVE: h3 must reach both VLANs by tag, not by a second cable ----------
NLINKS=$(n h3 ip -o link show 2>/dev/null | grep -c "@if" || true)
if [ "$NLINKS" -gt 1 ]; then
  emit fail one-cable 3 "h3 has more than one physical link. Both VLANs must ride the single trunk"
  hint one-cable "Remove the extra veth. A trunk host separates VLANs with subinterfaces, not with more cables."
else
  emit ok one-cable 3 "h3 reaches both VLANs over one physical link"
fi

finish
