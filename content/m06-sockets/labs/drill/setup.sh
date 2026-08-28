#!/usr/bin/env bash
# Install the service and the load generator, inject exactly one fault chosen by
# the learner's seed, then start the service.
source "${NC_LIB:?}"

export -f n dsh dex _S 2>/dev/null || true

OCT="${NC_VAR_octet:?}"
PORT="${NC_VAR_port:?}"

cat > "${LAB_DIR}/qsrv.py" <<'PY'
#!/usr/bin/env python3
"""The service under test.

usage: qsrv.py PORT [PAUSE_SECONDS]

It binds, calls listen() with the backlog named on the first line of
/lab/backlog.conf, and then pauses before it starts accepting, the way a real
service pauses while it warms up. Connections that arrive during the pause have
to fit in the accept queue or the kernel drops them.

The backlog is read once, at startup. Changing the file does nothing until this
process is restarted.
"""
import pathlib
import socket
import sys
import time

port = int(sys.argv[1])
pause = float(sys.argv[2]) if len(sys.argv) > 2 else 90.0

try:
    backlog = int(pathlib.Path("/lab/backlog.conf").read_text().split()[0])
except (OSError, ValueError, IndexError):
    backlog = 5

srv = socket.socket()
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("0.0.0.0", port))
srv.listen(backlog)

time.sleep(pause)

held = []
while True:
    conn, _ = srv.accept()
    held.append(conn)
PY

cat > "${LAB_DIR}/burst.py" <<'PY'
#!/usr/bin/env python3
"""Open COUNT connections at once and report how many completed.

usage: burst.py HOST PORT COUNT [HOLD_SECONDS]

Every connect is non blocking, so all of them are in flight together. That is
what fills an accept queue. The number printed on stdout is how many finished
the handshake and were queued or accepted.
"""
import errno
import select
import socket
import sys
import time

host = sys.argv[1]
port = int(sys.argv[2])
count = int(sys.argv[3])
hold = float(sys.argv[4]) if len(sys.argv) > 4 else 0.0

pending = []
for _ in range(count):
    sock = socket.socket()
    sock.setblocking(False)
    try:
        rc = sock.connect_ex((host, port))
    except OSError as exc:
        rc = exc.errno
    if rc in (0, errno.EINPROGRESS):
        pending.append(sock)
    else:
        sock.close()

time.sleep(2.5)

done = 0
for sock in pending:
    try:
        if sock.getsockopt(socket.SOL_SOCKET, socket.SO_ERROR) != 0:
            continue
        _, writable, _ = select.select([], [sock], [], 0)
        if writable:
            done += 1
    except OSError:
        pass

print(done)
if hold > 0:
    time.sleep(hold)
PY

chmod 0755 "${LAB_DIR}/qsrv.py" "${LAB_DIR}/burst.py"
printf '128\n' > "${LAB_DIR}/backlog.conf"

# One fault, chosen by the seed. Each of them ends as "the burst loses connections".
case "${NC_VAR_fault:?}" in
  rpf)
    # replies to the client leave by eth1 while the requests arrive on eth0
    n srv ip route replace "10.${OCT}.9.0/24" via "10.${OCT}.2.1" >/dev/null 2>&1
    ;;
  ports)
    n cli sysctl -w "net.ipv4.ip_local_port_range=40000 40004" >/dev/null 2>&1
    ;;
  backlog)
    # clamp the ceiling before listen() runs, so the effective queue is tiny
    n srv sysctl -w net.core.somaxconn=2 >/dev/null 2>&1
    ;;
esac

dsh srv "nohup python3 /lab/qsrv.py ${PORT} </dev/null >/dev/null 2>&1 & echo \$! > /lab/qsrv.pid"
wait_for "n srv ss -lntH 'sport = :${PORT}' | grep -q LISTEN" 25
exit 0
