#!/usr/bin/env bash
# Verifier for m06.lab.guided
source "${NC_LIB:?}" "$@"
export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"
PORT2="${NC_VAR_port2:?}"
PORT3="${NC_VAR_port3:?}"
SPORT="${NC_VAR_sport:?}"

# step 1: a listening socket on the right port
if n srv ss -lntH "sport = :${PORT}" 2>/dev/null | grep -q LISTEN; then
  emit ok listen 2 "srv listens on ${PORT}"
else
  emit fail listen 2 "srv has no LISTEN socket on ${PORT}"
  hint listen "Start it on srv: python3 /lab/listen.py ${PORT} 5 serve . Confirm with ss -lnt."
fi

# step 2: an established connection pinned to the given source port
if n srv ss -tanH state established "sport = :${PORT}" 2>/dev/null \
   | grep -qE ":${SPORT}([[:space:]]|$)"; then
  emit ok est 2 "srv sees an established connection from source port ${SPORT}"
else
  emit fail est 2 "no established connection to ${PORT} from source port ${SPORT}"
  hint est "On cli: nc -p ${SPORT} 10.${OCT}.6.20 ${PORT} . The -p flag pins the source port."
fi

# step 3: TIME_WAIT belongs to the side that closed first, which must be cli
if n cli ss -tanH state time-wait "dport = :${PORT}" 2>/dev/null | grep -q .; then
  emit ok timewait 2 "cli holds a TIME_WAIT socket for ${PORT}"
else
  emit fail timewait 2 "cli holds no TIME_WAIT socket for ${PORT}"
  hint timewait "Open a second connection from cli and kill the client. TIME_WAIT lasts 60s, so check soon after."
fi

# step 4: CLOSE_WAIT belongs to the side whose application did not close
if n srv ss -tanH state close-wait "sport = :${PORT2}" 2>/dev/null | grep -q .; then
  emit ok closewait 3 "srv holds a CLOSE_WAIT socket for ${PORT2}"
else
  emit fail closewait 3 "srv holds no CLOSE_WAIT socket for ${PORT2}"
  hint closewait "Run /lab/listen.py ${PORT2} 5 accept on srv, connect from cli, then kill the client end."
fi

# step 5a: the tiny accept queue really is tiny
SENDQ=$(n srv ss -lntH "sport = :${PORT3}" 2>/dev/null | awk '{print $3}' | head -1)
if [ "${SENDQ:-0}" = "1" ]; then
  emit ok tinyq 2 "srv listens on ${PORT3} with an accept queue of 1"
else
  emit fail tinyq 2 "srv has no LISTEN socket on ${PORT3} with Send-Q 1 (saw '${SENDQ:-none}')"
  hint tinyq "python3 /lab/listen.py ${PORT3} 1 queue . Send-Q on a LISTEN socket is the accept queue limit."
fi

# step 5b: the counter that proves the drops happened
OVF=$(n srv nstat -az 2>/dev/null | awk '$1=="TcpExtListenOverflows"{print $2}')
if [ "${OVF:-0}" -gt 0 ] 2>/dev/null; then
  emit ok overflow 3 "TcpExtListenOverflows on srv is ${OVF}"
else
  emit fail overflow 3 "TcpExtListenOverflows on srv is ${OVF:-0}, so no accept queue drop was recorded"
  hint overflow "From cli: python3 /lab/burst.py 10.${OCT}.6.20 ${PORT3} 10 , then read nstat -az on srv."
fi

# NEGATIVE: TIME_WAIT must be on the client. If srv holds it, srv closed first,
# which is the opposite of the lesson and would still look like "a time-wait socket".
if n srv ss -tanH state time-wait "sport = :${PORT}" 2>/dev/null | grep -q .; then
  emit fail tw-side 3 "srv holds TIME_WAIT for ${PORT}, so srv closed first. The client must close first"
  hint tw-side "Kill the client process, not the listener. Whoever calls close() first pays the 60 second wait."
else
  emit ok tw-side 3 "TIME_WAIT is on the closing side, cli, and not on srv"
fi

# NEGATIVE: CLOSE_WAIT must be on the server. On cli it would mean the roles
# were swapped and the client is the one leaking the descriptor.
if n cli ss -tanH state close-wait "dport = :${PORT2}" 2>/dev/null | grep -q .; then
  emit fail cw-side 3 "cli holds CLOSE_WAIT for ${PORT2}, so the listener closed first and the client did not"
  hint cw-side "srv must run /lab/listen.py in accept mode and cli must be the side that closes."
else
  emit ok cw-side 3 "CLOSE_WAIT is on srv, the side that never called close()"
fi

finish
