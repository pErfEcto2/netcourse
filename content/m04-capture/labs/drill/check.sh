#!/usr/bin/env bash
# Verifier for m04.lab.drill. Grades the named fault and the evidence behind it.
source "${NC_LIB:?}" "$@"

PORT="${NC_VAR_port:?}"
UPPORT="${NC_VAR_upport:?}"
FAULT="${NC_VAR_fault:?}"
CAP="$LAB_DIR/evidence.pcap"
VER="$LAB_DIR/verdict.txt"

pk() {
  [ -s "$1" ] || { echo 0; return 0; }
  tshark -r "$1" -Y "$2" -T fields -e frame.number 2>/dev/null | grep -c .
}

case "$FAULT" in
  rst)     SIG='tcp.flags.reset==1';          NEED=1;  WORD=rst;     WHAT="a reset that no endpoint sent" ;;
  zerowin) SIG='tcp.analysis.zero_window';    NEED=1;  WORD=zerowin; WHAT="a receiver advertising win=0" ;;
  loss)    SIG='tcp.analysis.retransmission'; NEED=5;  WORD=loss;    WHAT="retransmissions" ;;
  reorder) SIG='tcp.analysis.out_of_order';   NEED=10;  WORD=reorder; WHAT="out of order arrivals" ;;
esac

FLOW=$(pk "$CAP" "tcp.port==${PORT} || tcp.port==${UPPORT}")
if [ "$FLOW" -ge 20 ]; then
  emit ok evidence-flow 2 "evidence.pcap holds the batch run (${FLOW} frames of the two flows)"
else
  emit fail evidence-flow 2 "evidence.pcap does not hold a captured run of both connections"
  hint evidence-flow "tcpdump -ni eth0 -s0 -w /lab/evidence.pcap 'tcp port ${PORT} or tcp port ${UPPORT}' , then run sh /lab/reproduce.sh"
fi

HITS=$(pk "$CAP" "$SIG")
if [ "$HITS" -ge "$NEED" ]; then
  emit ok evidence-sig 2 "evidence.pcap shows ${WHAT}: ${HITS} frames match ${SIG}"
else
  emit fail evidence-sig 2 "evidence.pcap does not contain the fault. Capture where the fault is visible"
  hint evidence-sig "Two of these faults only show at the receiving end of the slow direction. Capture on h1 and cover the whole run, start to finish."
fi

if grep -qiw "$WORD" "$VER" 2>/dev/null; then
  emit ok verdict 3 "verdict.txt names the fault correctly"
else
  emit fail verdict 3 "verdict.txt does not name the fault"
  hint verdict "One word from the list in the brief. Let the tcp.analysis counts decide it, not the application's behaviour."
fi

# NEGATIVE: naming every candidate is not a diagnosis.
OTHERS=$(grep -oiwE 'rst|zerowin|loss|reorder' "$VER" 2>/dev/null | tr 'A-Z' 'a-z' | sort -u | grep -vx "$WORD" | grep -c .)
if [ "${OTHERS:-0}" -eq 0 ]; then
  emit ok one-answer 3 "verdict.txt commits to a single fault"
else
  emit fail one-answer 3 "verdict.txt lists ${OTHERS} other candidates as well. One word, or it decides nothing"
  hint one-answer "Write exactly one of rst, zerowin, loss or reorder into /lab/verdict.txt."
fi

# NEGATIVE: the brief said diagnose, not repair. A fault that is gone at hand
# over time cannot be confirmed by the next shift.
case "$FAULT" in
  rst)     INTACT=$(n r1 nft list ruleset 2>/dev/null | grep -c 'reject with tcp reset') ;;
  loss|reorder)
           INTACT=$(n r1 tc qdisc show dev eth0 2>/dev/null | grep -c netem) ;;
  zerowin) INTACT=$(dsh h2 'pgrep -f "sink.py stall" >/dev/null && echo 1 || echo 0' 2>/dev/null | tr -dc '0-9') ;;
esac
if [ "${INTACT:-0}" -ge 1 ]; then
  emit ok untouched 3 "the fault is still in place for the next shift"
else
  emit fail untouched 3 "the fault was removed or restarted. The brief was to name it, not to repair it"
  hint untouched "Put it back the way you found it. Diagnosis does not include a fix here."
fi

finish
