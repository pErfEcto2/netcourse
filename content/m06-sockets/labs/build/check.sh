#!/usr/bin/env bash
# Verifier for m06.lab.build
source "${NC_LIB:?}" "$@"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
LOAD="${NC_VAR_load:?}"
SRV="10.${OCT}.7.20"
CEIL=4096

# the service is still there
if n srv ss -lntH "sport = :${PORT}" 2>/dev/null | grep -q LISTEN; then
  emit ok listen 2 "srv still listens on ${PORT}"
else
  emit fail listen 2 "nothing is listening on ${PORT} on srv"
  hint listen "Restart it: nohup python3 /lab/qsrv.py ${PORT} >/dev/null 2>&1 &"
fi

# the kernel ceiling
SMAX=$(n srv sysctl -n net.core.somaxconn 2>/dev/null | tr -d '[:space:]')
if [ "${SMAX:-0}" -ge "$LOAD" ] 2>/dev/null; then
  emit ok somaxconn 2 "net.core.somaxconn on srv is ${SMAX}"
else
  emit fail somaxconn 2 "net.core.somaxconn on srv is ${SMAX:-unknown}, below the burst of ${LOAD}"
  hint somaxconn "mount -o remount,rw /proc/sys ; sysctl -w net.core.somaxconn=${LOAD}"
fi

# the effective accept queue, which is min(app backlog, somaxconn) at listen() time
SENDQ=$(n srv ss -lntH "sport = :${PORT}" 2>/dev/null | awk '{print $3}' | head -1)
if [ "${SENDQ:-0}" -ge "$LOAD" ] 2>/dev/null; then
  emit ok queue 3 "the accept queue on ${PORT} holds ${SENDQ}, enough for ${LOAD}"
else
  emit fail queue 3 "the accept queue on ${PORT} holds ${SENDQ:-0}, short of ${LOAD}"
  hint queue "Send-Q is min(listen backlog, somaxconn) fixed at listen() time. Raise both, then restart the service."
fi

# the burst itself, measured against the counter
BEFORE=$(n srv nstat -az 2>/dev/null | awk '$1=="TcpExtListenOverflows"{print $2}')
DONE=$(n cli python3 "${LAB_DIR}/burst.py" "${SRV}" "${PORT}" "${LOAD}" 2>/dev/null | tail -1)
AFTER=$(n srv nstat -az 2>/dev/null | awk '$1=="TcpExtListenOverflows"{print $2}')
DELTA=$(( ${AFTER:-0} - ${BEFORE:-0} ))
if [ "${DONE:-0}" = "$LOAD" ] && [ "$DELTA" -eq 0 ]; then
  emit ok burst 3 "all ${LOAD} connections completed and TcpExtListenOverflows did not move"
else
  emit fail burst 3 "${DONE:-0} of ${LOAD} connections completed, TcpExtListenOverflows rose by ${DELTA}"
  hint burst "Every dropped connection is one accept queue overflow. Size the queue for the whole burst, not for the average."
fi

# NEGATIVE: a limit is a capacity decision, not a magic number.
if [ "${SMAX:-0}" -le "$CEIL" ] 2>/dev/null; then
  emit ok sane-somaxconn 3 "net.core.somaxconn is ${SMAX}, a sized value"
else
  emit fail sane-somaxconn 3 "net.core.somaxconn is ${SMAX}, above the ${CEIL} ceiling this task set"
  hint sane-somaxconn "Size it for the burst of ${LOAD} plus headroom. An enormous queue hides the load, it does not carry it."
fi

if [ "${SENDQ:-0}" -le "$CEIL" ] 2>/dev/null; then
  emit ok sane-queue 3 "the accept queue is ${SENDQ}, a sized value"
else
  emit fail sane-queue 3 "the accept queue is ${SENDQ}, above the ${CEIL} ceiling this task set"
  hint sane-queue "Put a sized number in /lab/backlog.conf and restart the service."
fi

finish
