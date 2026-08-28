#!/usr/bin/env bash
# Verifier for m09.lab.guided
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

# want <id>   true unless the learner asked for one other check with --only.
# It keeps a per-step `--only bridge` from waiting on three reachability probes.
want() { [ -z "${ONLY:-}" ] || [ "${ONLY:-}" = "$1" ]; }

# vlan_flags <port> <vid>   prints the flag text for that vid, exit 1 if absent
vlan_flags() {
  n sw bridge vlan show dev "$1" 2>/dev/null \
    | tail -n +2 \
    | sed 's/^[^[:space:]]*[[:space:]]//' \
    | awk -v v="$2" '{ if ($1 == v) { $1=""; print; f=1 } } END { exit !f }'
}
# vids <port>   prints every vid the port is a member of
vids() {
  n sw bridge vlan show dev "$1" 2>/dev/null \
    | tail -n +2 \
    | sed 's/^[^[:space:]]*[[:space:]]//' \
    | awk 'NF && $1 ~ /^[0-9]+$/ { print $1 }'
}
is_access() { vlan_flags "$1" "$2" 2>/dev/null | grep -q "PVID" && vlan_flags "$1" "$2" | grep -q "Untagged"; }
is_tagged() { local f; f=$(vlan_flags "$1" "$2") || return 1; ! grep -q "Untagged" <<<"$f"; }

# --- step 1: a bridge that actually honours tags -----------------------------
FILT=$(n sw cat /sys/class/net/br0/bridge/vlan_filtering 2>/dev/null || echo missing)
if [ "$FILT" = "1" ]; then
  emit ok bridge 3 "sw has br0 with vlan_filtering 1"
elif [ "$FILT" = "0" ]; then
  emit fail bridge 3 "br0 exists but vlan_filtering is 0, so it forwards every frame to every port"
  hint bridge "ip link set dev br0 type bridge vlan_filtering 1 , or recreate it with the option."
else
  emit fail bridge 3 "sw has no bridge called br0"
  hint bridge "ip link add br0 type bridge vlan_filtering 1 ; ip link set br0 up"
fi

# --- step 2: all three ports enslaved and up ---------------------------------
PORTS_OK=1
for i in eth0 eth1 eth2; do
  n sw ip -o link show "$i" 2>/dev/null | grep -q "master br0" || PORTS_OK=0
  n sw ip -br link show "$i" 2>/dev/null | grep -qE '\bUP\b' || PORTS_OK=0
done
if [ "$PORTS_OK" = "1" ]; then
  emit ok ports 2 "eth0, eth1 and eth2 are ports of br0 and up"
else
  emit fail ports 2 "not every port is enslaved to br0 and up"
  hint ports "ip link set eth0 master br0 , then the same for eth1 and eth2. Check with ip -br link."
fi

# --- step 3: two access ports, one per VLAN ----------------------------------
ACCESS_OK=1
is_access eth0 "$A" || ACCESS_OK=0
is_access eth1 "$B" || ACCESS_OK=0
vlan_flags eth0 1 >/dev/null 2>&1 && ACCESS_OK=0
vlan_flags eth1 1 >/dev/null 2>&1 && ACCESS_OK=0
if [ "$ACCESS_OK" = "1" ]; then
  emit ok access 2 "eth0 is an access port in VLAN ${A}, eth1 in VLAN ${B}, neither is left in VLAN 1"
else
  emit fail access 2 "eth0 must be access VLAN ${A} and eth1 access VLAN ${B}, with VLAN 1 removed from both"
  hint access "bridge vlan del dev eth0 vid 1 ; bridge vlan add dev eth0 vid ${A} pvid untagged . Read it back with bridge vlan show."
fi

# --- step 4: one trunk carrying both VLANs tagged ----------------------------
if is_tagged eth2 "$A" && is_tagged eth2 "$B"; then
  emit ok trunk 2 "eth2 carries VLAN ${A} and VLAN ${B} tagged"
else
  emit fail trunk 2 "eth2 must carry VLAN ${A} and VLAN ${B}, both tagged"
  hint trunk "bridge vlan add dev eth2 vid ${A} . A trunk member takes neither pvid nor untagged."
fi

# --- the outcome: each access host reaches the trunked host in its own VLAN ---
if want reach-a; then
  if ping_ok h1 "$IP_TA"; then
    emit ok reach-a 3 "h1 reaches h3 at ${IP_TA} on VLAN ${A}"
  else
    emit fail reach-a 3 "h1 cannot reach h3 at ${IP_TA}"
    hint reach-a "VLAN ${A} has to exist on both the access port and the trunk port. Compare bridge vlan show for eth0 and eth2."
  fi
fi

if want reach-b; then
  if ping_ok h2 "$IP_TB"; then
    emit ok reach-b 3 "h2 reaches h3 at ${IP_TB} on VLAN ${B}"
  else
    emit fail reach-b 3 "h2 cannot reach h3 at ${IP_TB}"
    hint reach-b "Same test as VLAN ${A}, one VLAN along. Check the PVID on eth1 and the tagged member on eth2."
  fi
fi

# --- NEGATIVE: the two access hosts must not reach each other -----------------
# Both have an on-link route to the other subnet, so only the VLANs stop them.
if want isolated; then
  if ping_ok h1 "$IP_H2" 4; then
    emit fail isolated 3 "h1 reached h2 at ${IP_H2}. Two VLANs that can talk to each other are one VLAN"
    hint isolated "Look for a port that is a member of both VLANs, or a PVID left at 1 on eth0 or eth1."
  else
    emit ok isolated 3 "h1 cannot reach h2, the VLANs are separate broadcast domains"
  fi
fi

# --- NEGATIVE: the access ports must share no VLAN at all ---------------------
SHARED=$(comm -12 <(vids eth0 | sort -u) <(vids eth1 | sort -u) | tr '\n' ' ')
if [ -n "${SHARED// /}" ]; then
  emit fail separation 3 "eth0 and eth1 are both members of VLAN(s) ${SHARED}, which joins the two hosts"
  hint separation "An access port belongs to exactly one VLAN. Remove every other vid, VLAN 1 included."
else
  emit ok separation 3 "eth0 and eth1 share no VLAN"
fi

finish
