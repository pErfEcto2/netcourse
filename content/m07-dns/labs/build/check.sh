#!/usr/bin/env bash
# Verifier for m07.lab.build
source "${NC_LIB:?}" "$@"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
ZONE="${NC_VAR_zone:?}.internal"
HOST="${NC_VAR_host:?}"
SECRET="${NC_VAR_secret:?}"
LAST="${NC_VAR_last:?}"
LAST2="${NC_VAR_last2:?}"
IN_NS="10.${OCT}.4.53"
OUT_NS="198.51.100.53"
IN_A="10.${OCT}.4.${LAST}"
IN_SECRET="10.${OCT}.4.${LAST2}"
OUT_A="203.0.113.${LAST}"
FOREIGN="example.net"

# dig runs inside the querying container, from the address the view must match on
digq() { local node="$1"; shift; dsh "$node" "dig +time=2 +tries=1 $*" 2>/dev/null; }
status_of() { printf '%s\n' "$1" | grep -m1 '^;; ->>HEADER<<-' | sed 's/.*status: //; s/,.*//'; }
flags_of()  { printf '%s\n' "$1" | grep -m1 '^;; flags:' | sed 's/^;; flags: //; s/;.*$//'; }
addrs_of()  { printf '%s\n' "$1" | awk '/^;; ANSWER SECTION:/{f=1;next} /^$/{f=0} f && $4=="A"{print $5}'; }

IN_HOST_OUT=$(digq lan1 "@${IN_NS} ${HOST}.${ZONE} A")
if addrs_of "$IN_HOST_OUT" | grep -qx "${IN_A//./\\.}"; then
  emit ok inside-host 2 "an internal client gets ${IN_A} for ${HOST}.${ZONE}"
else
  emit fail inside-host 2 "an internal client does not get ${IN_A} for ${HOST}.${ZONE}"
  hint inside-host "The internal view must match 10.${OCT}.4.0/24 and load a zone file holding ${IN_A}."
fi

if addrs_of "$(digq lan1 "@${IN_NS} ${SECRET}.${ZONE} A")" | grep -qx "${IN_SECRET//./\\.}"; then
  emit ok inside-secret 2 "an internal client gets ${IN_SECRET} for ${SECRET}.${ZONE}"
else
  emit fail inside-secret 2 "an internal client does not get ${IN_SECRET} for ${SECRET}.${ZONE}"
  hint inside-secret "${SECRET} belongs in the internal zone file only."
fi

if addrs_of "$(digq wan1 "@${OUT_NS} ${HOST}.${ZONE} A")" | grep -qx "${OUT_A//./\\.}"; then
  emit ok outside-host 2 "an external client gets ${OUT_A} for ${HOST}.${ZONE}"
else
  emit fail outside-host 2 "an external client does not get ${OUT_A} for ${HOST}.${ZONE}"
  hint outside-host "The catch-all view must load a second zone file where ${HOST} points at ${OUT_A}."
fi

# the answers must come from a zone file on this server, not from somewhere else
if flags_of "$IN_HOST_OUT" | grep -qw aa; then
  emit ok authoritative 3 "dns answers for ${ZONE} authoritatively"
else
  emit fail authoritative 3 "the answer for ${HOST}.${ZONE} has no aa flag, so dns is not authoritative for the zone"
  hint authoritative "type primary with a zone file, not a forward zone and not a stub."
fi

# NEGATIVE: the internal-only name must not be visible from outside at all.
LEAK=$(digq wan1 "@${OUT_NS} ${SECRET}.${ZONE} A")
if addrs_of "$LEAK" | grep -q .; then
  emit fail no-leak 3 "${SECRET}.${ZONE} answers $(addrs_of "$LEAK" | tr '\n' ' ')from outside. Internal names must not leave"
  hint no-leak "The external zone file must not contain ${SECRET} at all. Check the view order too: the first matching view wins."
else
  emit ok no-leak 3 "${SECRET}.${ZONE} does not exist for an external client"
fi

# NEGATIVE: an authoritative server that resolves the rest of the internet for
# anyone is an open resolver. Outside the zone, the only right answer is REFUSED.
OUT_FOREIGN=$(status_of "$(digq wan1 "@${OUT_NS} ${FOREIGN} A")")
if [ "$OUT_FOREIGN" = "REFUSED" ]; then
  emit ok not-open 3 "an external client asking for ${FOREIGN} gets REFUSED"
else
  emit fail not-open 3 "an external client asking for ${FOREIGN} gets ${OUT_FOREIGN:-no answer}, not REFUSED"
  hint not-open "Put recursion no in options. An authoritative server refuses names outside its own zones."
fi

IN_FOREIGN=$(status_of "$(digq lan1 "@${IN_NS} ${FOREIGN} A")")
if [ "$IN_FOREIGN" = "REFUSED" ]; then
  emit ok not-open-inside 2 "an internal client asking for ${FOREIGN} also gets REFUSED"
else
  emit fail not-open-inside 2 "an internal client asking for ${FOREIGN} gets ${IN_FOREIGN:-no answer}, not REFUSED"
  hint not-open-inside "recursion no applies to every view. This box publishes one zone, it does not resolve the internet."
fi

finish
