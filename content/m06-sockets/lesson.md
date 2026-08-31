# Sockets, queues and kernel counters

"The app is slow" is a feeling, not a fault. This module turns it into a number
with a name, because a named counter can be argued with and a feeling cannot.
Every symptom below ends at one line of `nstat` output or one column of `ss`.

## ss, past the -tulpn habit

`ss -tulpn` answers one question: who is listening. It is the wrong tool for
every other question. Two flags do the real work.

    ss -ti dst 10.20.1.20
    ss -tno state established '( dport = :443 or sport = :443 )'

`-i` prints what the kernel thinks of a live connection: `rtt:12.4/3.1` is the
smoothed round trip time and its variance, `cwnd:10` is the congestion window in
packets, and `retrans:0/17` says seventeen segments have been retransmitted over
the life of this connection. A high retrans count with a healthy rtt is loss on
the path. A rising rtt with no retrans is a slow peer or a full queue.

cwnd is also a throughput ceiling in disguise. A connection can have at most
cwnd times MSS bytes in flight per round trip, so this socket moves 10 times
1448 bytes every 12.4 ms, about 1.2 MB/s, however fast the link underneath is.
That one multiplication answers "why is the transfer slow on a 10 gig link"
more often than any capture does.

`-o` adds the timer column, so you see `timer:(keepalive,3min,0)` or
`timer:(on,2.1sec,4)`. That second form is a retransmit timer on its fourth
attempt, which is the difference between a connection that is idle and one that
is dying quietly.

The filter language is worth ten minutes of your life. `state`, `sport`, `dport`,
`src` and `dst` compose with `and`, `or` and parentheses, and they run inside the
kernel dump rather than in grep, so they stay correct when the output is 40,000
lines long.

## Recv-Q and Send-Q mean two different things

On an established socket, `Recv-Q` is bytes received and not yet read by the
application, and `Send-Q` is bytes written and not yet acknowledged by the peer.

On a LISTEN socket the same two columns mean something else entirely:

    $ ss -lnt
    State  Recv-Q Send-Q Local Address:Port
    LISTEN 3      2            0.0.0.0:8080

`Recv-Q` is the number of finished connections waiting to be picked up by
`accept()`. `Send-Q` is the size of that accept queue. Here the application asked
for a backlog and got 2, and 3 connections are already parked. Anything that
completes the handshake now is dropped.

That Send-Q value is not what the application asked for. It is
`min(listen backlog, net.core.somaxconn)`, computed at the moment the process
calls `listen()`. Raising `somaxconn` on a running server changes nothing until
the process calls `listen()` again, which usually means a restart. This single
fact accounts for a lot of tuning that "did not help".

The drop is silent. The client sees a connect that hangs and then retries,
because the kernel discards the third handshake packet and lets TCP's own
retransmission cover it. The evidence lives here:

    $ nstat -az | grep -E 'ListenOverflows|ListenDrops'
    TcpExtListenOverflows           10
    TcpExtListenDrops               10

`ListenOverflows` means the accept queue was full. `ListenDrops` counts every
drop at that stage for any reason, so it is always at least as large. If the SYN
queue rather than the accept queue is the problem, `TcpExtSyncookiesSent` starts
moving instead, and that is the kernel protecting itself rather than failing.
The two counters exist because there are two queues, not one: a half-open
connection waits in the SYN queue from the first handshake packet until the
final ACK arrives, then moves to the accept queue until accept() collects it.
Syncookies absorb overflow in the first. The second just drops.

## Which close state is your bug

Three states get blamed and only one of them deserves it.

TIME_WAIT belongs to whichever side closed first. It lasts 60 seconds on Linux
and it exists so a delayed duplicate segment cannot land inside a new connection
that reuses the same four-tuple. Thousands of TIME_WAIT sockets on a busy client
or proxy is normal. It is not a leak.

FIN_WAIT2 means you closed, the peer acknowledged, and the peer has not closed
its own side. You are waiting for them. `net.ipv4.tcp_fin_timeout` caps this
wait for orphaned sockets, and that is all it does. The name misleads people
into lowering it to shorten TIME_WAIT, which it does not touch: the 60 seconds
there is a compile-time constant that no sysctl moves.

CLOSE_WAIT is the mirror image, and it is the one to care about. The peer sent
FIN, your kernel acknowledged it, and your application has still not called
`close()` on that file descriptor. The kernel cannot clear it for you. A growing
CLOSE_WAIT count is an application that leaks descriptors, and no sysctl will fix
it. Read it as a stack trace, not as a tuning problem.

## Running out of ports

An outbound connection needs a free local port from `net.ipv4.ip_local_port_range`,
which is typically 32768 to 60999, so about 28,000 ports per destination pair.
A proxy that opens a fresh connection per request and closes it burns one port
per request for 60 seconds of TIME_WAIT afterwards. The ceiling is arithmetic,
not tuning: 28232 ports divided by 60 seconds is about 470 connections per
second to one destination. At 500 requests a second you
run out, and `connect()` starts returning EADDRNOTAVAIL.

The fixes, in the order you should try them: reuse connections (keepalive or a
pool), then widen the range, then add source addresses. `net.ipv4.tcp_tw_reuse=1`
lets an outbound connection reuse a TIME_WAIT socket when timestamps prove the
old one is finished, and it is safe for clients.

`net.ipv4.tcp_tw_recycle` is a different thing and it is gone. It was removed in
kernel 4.12 because it broke every client behind NAT: it dropped SYNs whose
timestamps looked out of order across what it thought was one host. If a runbook
recommends it, the runbook predates 2017. Do not carry it forward.

## The drop no application log will show

`rp_filter` is reverse path filtering. With `net.ipv4.conf.<dev>.rp_filter=1`
(strict), the kernel takes the source address of an arriving packet, looks up the
route back to it, and drops the packet if that route does not point out of the
interface the packet arrived on. The effective value for a device is the maximum
of the `all` setting and the device's own, so `all` can silently override you.

Asymmetric routing trips it constantly. A dual-homed server that receives on eth0
but has its route back to the client pointing out eth1 will drop every packet in
strict mode, with nothing in any application log. `nstat` names it:

    TcpExtIPReversePathFilter       47

The right fix is almost always the route, not the sysctl. Setting `rp_filter=0`
makes the symptom go away and leaves you with a server that accepts spoofed
traffic and a return path that still crosses the wrong link. Setting it to 2
(loose mode, "any route back is good enough") is the legitimate compromise when
the asymmetry is genuine and intended.

## Counter triage

Three commands, in this order, and they narrow the search fast.

    nstat -az            # TCP behaviour: overflows, retransmits, resets, cookies
    ip -s -s link show eth0   # driver and queue: RX/TX errors, dropped, overrun
    cat /proc/net/softnet_stat  # per CPU: column 2 is backlog drops

If `nstat` moves, it is TCP and the fix is a socket or a sysctl. If `ip -s -s
link` moves, the packet died below TCP, at the device. If column 2 of
`softnet_stat` moves, one CPU could not drain its backlog fast enough and the
kernel dropped packets before any protocol ever saw them.

"Moves" is the operative word, and nstat is built to show it. Run bare, it
prints the change since its last run, kept in a per-user history file, so the
test for any theory is: snapshot, reproduce the fault, run it again.

    nstat > /dev/null        # snapshot
    curl http://10.20.1.20:8080/   # reproduce
    nstat                    # only the counters that moved in between

`-az` ignores that history and dumps absolute values, zeros included, which is
what you want on the first pass, before you know which counter to watch.

One container note for the labs. Docker mounts `/proc/sys` read-only, which is
why images tune sysctls at run time instead. Where a lab node needs you to write
one, run `mount -o remount,rw /proc/sys` first.
