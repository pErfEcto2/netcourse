#!/usr/bin/env bash
# Verifier for m09.lab.drill. It never asks which fault was injected: it checks
# the end state, so any of the five faults has to be genuinely repaired.
source "${NC_LIB:?}" "$@"

OCT="${NC_VAR_octet:?}"; A="${NC_VAR_vlan_a:?}"; B="${NC_VAR_vlan_b:?}"
IP_H1="10.${OCT}.${A}.11"
IP_H2="10.${OCT}.${B}.12"
IP_TA="10.${OCT}.${A}.13"
IP_TB="10.${OCT}.${B}.13"

SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO="sudo -n"
# Never ping straight after a config change: a fresh bridge port takes a moment
# to settle. Poll with wait_for instead of sleeping a fixed time.
ping_ok() { wait_for "$SUDO ip netns exec ${LAB_NS_PREFIX}-$1 ping -c1 -W1 $2" "${3:-15}"; }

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
is_tagged() { local f; f=$(vlan_flags "$1" "$2") || return 1; ! grep -q "Untagged" <<<"$f"; }
vlan_dev_for() {
  n h3 ip -d link show 2>/dev/null \
    | awk -v v="$1" '/^[0-9]+: /{dev=$2; sub(/@.*/,"",dev); sub(/:$/,"",dev)}
                     /vlan protocol/ { for (i=1;i<NF;i++) if ($i=="id" && $(i+1)==v) print dev }' \
    | head -1
}

# --- the two conversations that must work -------------------------------------
if ping_ok h1 "$IP_TA"; then
  emit ok reach-a 3 "h1 reaches h3 at ${IP_TA} on VLAN ${A}"
else
  emit fail reach-a 3 "h1 still cannot reach h3 at ${IP_TA}"
  hint reach-a "Follow VLAN ${A} along the path: the PVID on sw eth0, the tagged member on sw eth2, the id on h3's subinterface."
fi

if ping_ok h2 "$IP_TB"; then
  emit ok reach-b 3 "h2 reaches h3 at ${IP_TB} on VLAN ${B}"
else
  emit fail reach-b 3 "h2 still cannot reach h3 at ${IP_TB}"
  hint reach-b "The same path for VLAN ${B}. Compare bridge vlan show on sw with ip -d link show on h3."
fi

# --- a full size tagged frame must survive in both directions -----------------
# 1472 bytes of payload is a 1500 byte IP packet, which is 1518 bytes once the
# 4 byte tag is inserted. Both ends and the switch have to accept that.
FS_OK=1
wait_for "$SUDO ip netns exec ${LAB_NS_PREFIX}-h1 ping -c1 -W2 -M do -s 1472 ${IP_TA}" 10 || FS_OK=0
DEV_A=$(vlan_dev_for "$A")
if [ -n "$DEV_A" ]; then
  wait_for "$SUDO ip netns exec ${LAB_NS_PREFIX}-h3 ping -c1 -W2 -M do -s 1472 -I ${DEV_A} ${IP_H1}" 10 || FS_OK=0
else
  FS_OK=0
fi
if [ "$FS_OK" = "1" ]; then
  emit ok fullsize 3 "a full size 1500 byte packet crosses the trunk both ways"
else
  emit fail fullsize 3 "a full size packet is dropped on the trunk, so something on the path cannot carry a tagged 1518 byte frame"
  hint fullsize "Compare the MTU of eth0 on h3 with the MTU of its VLAN devices. Lowering a parent drags its children down, and raising it again does not bring them back."
fi

# --- the switch config that carries them --------------------------------------
if is_tagged eth2 "$A" && is_tagged eth2 "$B"; then
  emit ok trunk 2 "sw eth2 carries VLAN ${A} and VLAN ${B} tagged"
else
  emit fail trunk 2 "sw eth2 must carry both VLAN ${A} and VLAN ${B}, tagged"
  hint trunk "bridge vlan show dev eth2 lists what the trunk really carries. Add the missing vid with bridge vlan add."
fi

DEV_B=$(vlan_dev_for "$B")
if [ -n "$DEV_A" ] && [ -n "$DEV_B" ] \
   && n h3 ip -o -4 addr show dev "$DEV_A" 2>/dev/null | grep -q "10\.${OCT}\.${A}\.13/24" \
   && n h3 ip -o -4 addr show dev "$DEV_B" 2>/dev/null | grep -q "10\.${OCT}\.${B}\.13/24"; then
  emit ok subif-ids 2 "h3 has a VLAN ${A} device and a VLAN ${B} device with the right addresses"
else
  emit fail subif-ids 2 "h3 needs one device with vlan id ${A} holding 10.${OCT}.${A}.13/24 and one with vlan id ${B} holding 10.${OCT}.${B}.13/24"
  hint subif-ids "ip -d link show prints the real vlan id. A device named eth0.${B} can carry any id at all."
fi

# --- NEGATIVE: the two access hosts must still not reach each other ------------
if ping_ok h1 "$IP_H2" 4; then
  emit fail isolated 3 "h1 reached h2 at ${IP_H2}. The repair joined the two VLANs instead of restoring them"
  hint isolated "A PVID left at 1, or an access port in both VLANs, puts these two hosts in one broadcast domain."
else
  emit ok isolated 3 "h1 cannot reach h2, the two VLANs are still separate"
fi

# --- NEGATIVE: no VLAN shared between the access ports -------------------------
SHARED=$(comm -12 <(vids eth0 | sort -u) <(vids eth1 | sort -u) | tr '\n' ' ')
if [ -n "${SHARED// /}" ]; then
  emit fail separation 3 "sw eth0 and eth1 are both in VLAN(s) ${SHARED}"
  hint separation "Each access port belongs to exactly one VLAN. Delete every other vid, VLAN 1 included."
else
  emit ok separation 3 "sw eth0 and eth1 share no VLAN"
fi

# --- NEGATIVE: switching filtering off is not a repair -------------------------
FILT=$(n sw cat /sys/class/net/br0/bridge/vlan_filtering 2>/dev/null || echo missing)
if [ "$FILT" = "1" ]; then
  emit ok filtering 3 "br0 still filters on VLAN"
else
  emit fail filtering 3 "br0 has vlan_filtering=${FILT}. Turning it off makes pings work and deletes every VLAN boundary"
  hint filtering "ip link set dev br0 type bridge vlan_filtering 1 , then fix the real fault."
fi

# --- NEGATIVE: no extra cable to route around the fault ------------------------
NLINKS=$(n h3 ip -o link show 2>/dev/null | grep -c "@if" || true)
if [ "$NLINKS" -gt 1 ]; then
  emit fail one-cable 3 "h3 has more than one physical link. Repair the trunk, do not add a second cable"
  hint one-cable "Remove the extra veth pair. Both VLANs have to ride the single trunk."
else
  emit ok one-cable 3 "h3 still reaches both VLANs over one physical link"
fi

finish
