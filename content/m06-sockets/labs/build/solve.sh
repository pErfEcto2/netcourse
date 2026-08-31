#!/usr/bin/env bash
# CI only. Raises both limits and restarts the service so listen() runs again.
source "${NC_LIB:?}"
export -f n dsh dex _S 2>/dev/null || true

PORT="${NC_VAR_port:?}"
LOAD="${NC_VAR_load:?}"
WANT=$((LOAD * 2))

n srv sysctl -w "net.core.somaxconn=${WANT}" >/dev/null 2>&1
printf '%s\n' "$WANT" > "${LAB_DIR}/backlog.conf"

dsh srv "kill \$(cat /lab/qsrv.pid) 2>/dev/null; true"
wait_for "! n srv ss -lntH 'sport = :${PORT}' | grep -q LISTEN" 20
dsh srv "nohup python3 /lab/qsrv.py ${PORT} </dev/null >/dev/null 2>&1 & echo \$! > /lab/qsrv.pid"
wait_for "[ \"\$(n srv ss -lntH 'sport = :${PORT}' | awk '{print \$3}' | head -1)\" -ge ${LOAD} ]" 25
exit 0
