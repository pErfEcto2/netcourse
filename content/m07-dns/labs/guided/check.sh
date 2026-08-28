#!/usr/bin/env bash
# Verifier for m07.lab.guided
source "${NC_LIB:?}" "$@"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
ZONE="${NC_VAR_zone:?}.internal"
HOST="${NC_VAR_host:?}"
LAST="${NC_VAR_last:?}"
HOST2="${NC_VAR_host2:?}"
LAST2="${NC_VAR_last2:?}"
LAN="10.${OCT}.3"
RES="${LAN}.53"
AUTH="${LAN}.54"

# dig runs inside a container: the host has no dig, and this is what a learner types
digq() { dsh cli "dig +time=2 +tries=1 $*" 2>/dev/null; }
flags_of() { printf '%s\n' "$1" | grep -m1 '^;; flags:' | sed 's/^;; flags: //; s/;.*$//'; }
answer_of() { printf '%s\n' "$1" | awk '/^;; ANSWER SECTION:/{f=1;next} /^$/{f=0} f && $4=="A"{print $5}'; }

# step 1: the origin serves the zone, and says so
OUT=$(digq "+norecurse @${AUTH} ${HOST}.${ZONE} A")
if printf '%s\n' "$(answer_of "$OUT")" | grep -qx "${LAN}\.${LAST}" \
   && flags_of "$OUT" | grep -qw aa; then
  emit ok auth 2 "auth answers ${HOST}.${ZONE} as ${LAN}.${LAST} with the aa flag"
else
  emit fail auth 2 "auth does not serve ${HOST}.${ZONE} authoritatively"
  hint auth "On auth: named -c /lab/named.conf . Then dig +norecurse @${AUTH} ${HOST}.${ZONE} A and look for aa."
fi

# step 2: the resolver fetches it, and is honest that it is not the origin
OUT=$(digq "@${RES} ${HOST}.${ZONE} A")
FL=$(flags_of "$OUT")
if printf '%s\n' "$(answer_of "$OUT")" | grep -qx "${LAN}\.${LAST}" \
   && printf '%s\n' "$FL" | grep -qw ra && ! printf '%s\n' "$FL" | grep -qw aa; then
  emit ok resolver 3 "res answers the same name recursively, flags [${FL}]"
else
  emit fail resolver 3 "res does not answer ${HOST}.${ZONE} as a resolver (flags [${FL:-none}])"
  hint resolver "On res: unbound -c /lab/unbound.conf . A resolver answer carries ra and must not carry aa."
fi

# step 3: the system path, not dig on its own
if dsh cli "getent hosts ${HOST}.${ZONE}" 2>/dev/null | grep -q "${LAN}\.${LAST}"; then
  emit ok stub 2 "getent on cli resolves ${HOST}.${ZONE}"
else
  emit fail stub 2 "getent on cli does not resolve ${HOST}.${ZONE}"
  hint stub "getent reads /etc/nsswitch.conf and /etc/resolv.conf. Point the nameserver line at ${RES}."
fi

# step 4: the new record, reachable through the resolver
OUT=$(digq "@${RES} ${HOST2}.${ZONE} A")
if printf '%s\n' "$(answer_of "$OUT")" | grep -qx "${LAN}\.${LAST2}"; then
  emit ok added 2 "${HOST2}.${ZONE} resolves to ${LAN}.${LAST2} through res"
else
  emit fail added 2 "${HOST2}.${ZONE} does not resolve to ${LAN}.${LAST2} through res"
  hint added "Add the record to /lab/db.zone on auth, bump the serial, then kill -HUP \$(cat /lab/named.pid)."
fi

# step 4b: an edit without a serial bump is an edit nobody downstream will believe
SERIAL=$(digq "+norecurse @${AUTH} ${ZONE} SOA" | awk '/[[:space:]]SOA[[:space:]]/ && $4=="SOA" {print $7}' | head -1)
if [ -n "$SERIAL" ] && [ "$SERIAL" -gt 2026010101 ] 2>/dev/null; then
  emit ok serial 2 "the SOA serial is now ${SERIAL}"
else
  emit fail serial 2 "the SOA serial is still ${SERIAL:-unreadable}, it must be raised on every edit"
  hint serial "The serial is the first number inside the SOA parentheses in /lab/db.zone. Raise it, then reload."
fi

# NEGATIVE: /etc/hosts would make getent succeed while DNS is still broken.
if dsh cli "grep -c '${ZONE}' /etc/hosts" 2>/dev/null | grep -qv '^0$'; then
  emit fail hosts-file 3 "cli has ${ZONE} in /etc/hosts, which answers before DNS is ever consulted"
  hint hosts-file "Remove the entry. getent must reach the resolver for this lab to prove anything."
else
  emit ok hosts-file 3 "cli resolves through DNS, not through /etc/hosts"
fi

# NEGATIVE: the stub must point at the resolver. Pointing it at the authoritative
# server also "works" here, and teaches the wrong shape of a DNS deployment.
NS_LINES=$(dsh cli "grep -E '^[[:space:]]*nameserver' /etc/resolv.conf" 2>/dev/null)
if printf '%s\n' "$NS_LINES" | grep -q "${RES}" && ! printf '%s\n' "$NS_LINES" | grep -q "${AUTH}"; then
  emit ok stub-target 3 "cli's stub points at the resolver ${RES}"
else
  emit fail stub-target 3 "cli's stub must name ${RES} and must not name the authoritative server ${AUTH}"
  hint stub-target "Clients use resolvers. An authoritative server has recursion off and will refuse everything outside its zone."
fi

finish
