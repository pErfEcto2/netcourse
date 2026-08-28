#!/usr/bin/env bash
# Put the two helper programs where both nodes can see them, as /lab.
source "${NC_LIB:?}"

cat > "${LAB_DIR}/listen.py" <<'PY'
#!/usr/bin/env python3
"""Lab listener. Three behaviours, one program.

usage: listen.py PORT BACKLOG MODE

MODE serve    accept every connection, and close the descriptor as soon as the
              peer closes. A well behaved server. The peer that closed first
              ends in TIME_WAIT.
MODE accept   accept every connection and never close the descriptor. A leaking
              server. When the peer closes, this side is left in CLOSE_WAIT.
MODE queue    never call accept() at all, so completed connections pile up in
              the accept queue until it overflows.
"""
import select
import socket
import sys
import time

port = int(sys.argv[1])
backlog = int(sys.argv[2])
mode = sys.argv[3] if len(sys.argv) > 3 else "serve"

srv = socket.socket()
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("0.0.0.0", port))
srv.listen(backlog)

if mode == "queue":
    while True:
        time.sleep(3600)

held = []
while True:
    # In accept mode the held descriptors are deliberately never read, so they
    # stay out of the select set and the loop stays idle.
    watch = [srv] + (held if mode == "serve" else [])
    readable, _, _ = select.select(watch, [], [], 1.0)
    for sock in readable:
        if sock is srv:
            conn, _ = srv.accept()
            held.append(conn)
        elif not sock.recv(4096):
            held.remove(sock)
            sock.close()
PY

cat > "${LAB_DIR}/burst.py" <<'PY'
#!/usr/bin/env python3
"""Open COUNT connections at once and report how many completed.

usage: burst.py HOST PORT COUNT [HOLD_SECONDS]

Every connect is non blocking, so all of them are in flight together. That is
what fills an accept queue. The count printed on stdout is the number that
finished the handshake and were queued or accepted.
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

chmod 0755 "${LAB_DIR}/listen.py" "${LAB_DIR}/burst.py"
exit 0
