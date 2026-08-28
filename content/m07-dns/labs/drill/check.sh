#!/usr/bin/env bash
# Verifier for m07.lab.drill
source "${NC_LIB:?}" "$@"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
ZONE="${NC_VAR_zone:?}.internal"
HOST="${NC_VAR_host:?}"
LAST="${NC_VAR_last:?}"
LAN="10.${OCT}.5"
RES="${LAN}.53"
AUTH="${LAN}.54"
ADDR="${LAN}.${LAST}"

digq() { local node="$1"; shift; dsh "$node" "dig +time=2 +tries=1 $*" 2>/dev/null; }
flags_of() { printf '%s\n' "$1" | grep -m1 '^;; flags:' | sed 's/^;; flags: //; s/;.*$//'; }
addrs_of() { printf '%s\n' "$1" | awk '/^;; ANSWER SECTION:/{f=1;next} /^$/{f=0} f && $4=="A"{print $5}'; }

# the reported symptom: the short name, through the system path
if dsh cli "getent hosts ${HOST}" 2>/dev/null | grep -q "${ADDR}"; then
  emit ok short-name 3 "getent hosts ${HOST} on cli returns ${ADDR}"
else
  emit fail short-name 3 "getent hosts ${HOST} on cli does not return ${ADDR}"
  hint short-name "getent applies the search domains from /etc/resolv.conf. Compare it against dig with the full name."
fi

# the resolver stage
if addrs_of "$(digq cli "@${RES} ${HOST}.${ZONE} A")" | grep -qx "${ADDR//./\\.}"; then
  emit ok via-resolver 2 "res answers ${HOST}.${ZONE} with ${ADDR}"
else
  emit fail via-resolver 2 "res does not answer ${HOST}.${ZONE} with ${ADDR}"
  hint via-resolver "Read the status word. REFUSED is policy, NXDOMAIN with a working origin is a cached negative, no answer at all means it is not listening there."
fi

# the origin stage
ORIG=$(digq cli "+norecurse @${AUTH} ${HOST}.${ZONE} A")
if addrs_of "$ORIG" | grep -qx "${ADDR//./\\.}" && flags_of "$ORIG" | grep -qw aa; then
  emit ok origin 2 "auth serves ${HOST}.${ZONE} authoritatively"
else
  emit fail origin 2 "auth does not serve ${HOST}.${ZONE} authoritatively"
  hint origin "Check /lab/db.zone on auth, then reload with kill -HUP \$(cat /lab/named.pid)."
fi

# the resolver must be reachable where the clients are told to look
LISTEN=$(n res ss -lnuH "sport = :53" 2>/dev/null | awk '{print $4}' | paste -sd' ' -)
if printf '%s\n' "$LISTEN" | grep -qE "(^|[^0-9.])(${RES//./\\.}|0\.0\.0\.0|\*):53"; then
  emit ok listening 2 "res listens for DNS on ${RES}"
else
  emit fail listening 2 "res does not listen for DNS on ${RES} (bound to: ${LISTEN:-nothing})"
  hint listening "The interface: line in /lab/unbound.conf decides this. Restart unbound after you change it."
fi

# NEGATIVE: the resolver serves the office and nobody else. Allowing the world
# fixes the symptom and creates an open resolver.
OUTSIDE=$(digq out "@198.51.100.53 ${HOST}.${ZONE} A")
if addrs_of "$OUTSIDE" | grep -q .; then
  emit fail not-open 3 "res answered a query from 198.51.100.10. It must serve ${LAN}.0/24 only"
  hint not-open "Keep access-control: 0.0.0.0/0 refuse and allow only ${LAN}.0/24."
else
  emit ok not-open 3 "res still refuses queries from the internet side"
fi

# NEGATIVE: no routing around DNS with a hosts entry.
if dsh cli "grep -c '${HOST}' /etc/hosts" 2>/dev/null | grep -qv '^0$'; then
  emit fail hosts-file 3 "cli has ${HOST} in /etc/hosts, which answers before DNS is consulted"
  hint hosts-file "Remove it. Fix the resolution path instead."
else
  emit ok hosts-file 3 "cli still resolves through DNS"
fi

finish
