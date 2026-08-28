#!/usr/bin/env bash
# CI only. Repairs whichever of the three faults was injected.
source "${NC_LIB:?}"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
LOAD="${NC_VAR_load:?}"

# return path back onto the interface the requests arrive on
n srv ip route replace "10.${OCT}.9.0/24" via "10.${OCT}.1.1" >/dev/null 2>&1
# a full ephemeral range on the client
n cli sysctl -w "net.ipv4.ip_local_port_range=32768 60999" >/dev/null 2>&1
# a ceiling that does not clamp the listen backlog, then a restart so listen() reruns
n srv sysctl -w net.core.somaxconn=1024 >/dev/null 2>&1
dsh srv "kill \$(cat /lab/qsrv.pid) 2>/dev/null; true"
wait_for "! n srv ss -lntH 'sport = :${PORT}' | grep -q LISTEN" 20
dsh srv "nohup python3 /lab/qsrv.py ${PORT} </dev/null >/dev/null 2>&1 & echo \$! > /lab/qsrv.pid"
wait_for "[ \"\$(n srv ss -lntH 'sport = :${PORT}' | awk '{print \$3}' | head -1)\" -ge ${LOAD} ]" 25
exit 0
