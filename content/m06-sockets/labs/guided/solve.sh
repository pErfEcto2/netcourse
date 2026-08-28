#!/usr/bin/env bash
# CI only. Produces every socket state the verifier looks for.
source "${NC_LIB:?}"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
PORT2="${NC_VAR_port2:?}"
PORT3="${NC_VAR_port3:?}"
SPORT="${NC_VAR_sport:?}"
TWPORT=$((SPORT + 1))
SRV="10.${OCT}.6.20"

# step 1
dsh srv "nohup python3 /lab/listen.py ${PORT} 5 serve </dev/null >/dev/null 2>&1 & echo \$! > /lab/l1.pid"
wait_for "n srv ss -lntH 'sport = :${PORT}' | grep -q LISTEN" 20

# step 2
dsh cli "nohup nc -p ${SPORT} ${SRV} ${PORT} </dev/null >/dev/null 2>&1 & echo \$! > /lab/est.pid"
wait_for "n srv ss -tanH state established 'sport = :${PORT}' | grep -q ':${SPORT}'" 20

# step 3: a second connection, closed by the client, leaves TIME_WAIT on cli
dsh cli "nohup nc -p ${TWPORT} ${SRV} ${PORT} </dev/null >/dev/null 2>&1 & echo \$! > /lab/tw.pid"
wait_for "n cli ss -tanH state established 'sport = :${TWPORT}' | grep -q ." 20
dsh cli "kill \$(cat /lab/tw.pid)"
wait_for "n cli ss -tanH state time-wait 'dport = :${PORT}' | grep -q ." 25

# step 4: a listener that accepts and never closes, then the client goes away
dsh srv "nohup python3 /lab/listen.py ${PORT2} 5 accept </dev/null >/dev/null 2>&1 & echo \$! > /lab/l2.pid"
wait_for "n srv ss -lntH 'sport = :${PORT2}' | grep -q LISTEN" 20
dsh cli "nohup nc ${SRV} ${PORT2} </dev/null >/dev/null 2>&1 & echo \$! > /lab/cw.pid"
wait_for "n srv ss -tanH state established 'sport = :${PORT2}' | grep -q ." 20
dsh cli "kill \$(cat /lab/cw.pid)"
wait_for "n srv ss -tanH state close-wait 'sport = :${PORT2}' | grep -q ." 25

# step 5: an accept queue of one, and more connections than that
dsh srv "nohup python3 /lab/listen.py ${PORT3} 1 queue </dev/null >/dev/null 2>&1 & echo \$! > /lab/l3.pid"
wait_for "n srv ss -lntH 'sport = :${PORT3}' | grep -q LISTEN" 20
n cli python3 "${LAB_DIR}/burst.py" "${SRV}" "${PORT3}" 10 >/dev/null 2>&1
exit 0
