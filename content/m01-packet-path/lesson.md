# Lab primer and the packet path

Everything in this course happens inside containers wired together by hand. No
cloud, no VMs, nothing on your host. A lab node is a container started with
`--network none`, which means it boots with nothing but a loopback interface.
Links are veth pairs: a virtual cable with two ends. One end is pushed into each
node. A bridged segment puts its bridge inside a hidden switch container, so even
the bridge never touches your machine.

That matters for one practical reason. When a lab breaks, `docker rm -f` ends it.
Your own firewall and routing table are never involved.

## Four commands that answer almost everything

Start every investigation with the same four. In order, they answer: what exists,
what is it called, where can it go, and who is listening.

    ip -br link            # interfaces and whether they are up
    ip -br addr            # addresses, one line per interface
    ip route               # the routing table
    ss -tulpn              # listening sockets

`-br` is brief mode. Use it. The default output is three lines per interface and
you will stop reading it after the second node.

## The routing decision is not a guess

The kernel picks a route by longest prefix match: the most specific route that
contains the destination wins. A `/32` beats a `/24` beats a `/0`. Note what is
not in that sentence: order. The routing table is not read top to bottom the way
a firewall chain is, and the order `ip route` prints is cosmetic. People carry
the firewall model over and it does not apply here. A default route is nothing
special either; it is just `0.0.0.0/0`, the least specific prefix possible, which
is exactly why every other route beats it.

Rather than reading the table and simulating the match in your head, ask the
kernel directly:

    $ ip route get 10.20.2.10
    10.20.2.10 via 10.20.1.1 dev eth0 src 10.20.1.50 uid 0

It answers with the chosen route, the outgoing interface, and the source address
it will stamp on the packet. That last part is the one people forget. A multi-homed
host picks a source address as part of the routing decision, and picking the wrong
one is the cause of a whole family of "the reply never comes back" faults.

When no route matches at all, the failure is immediate and local:

    $ ping 8.8.8.8
    ping: connect: Network is unreachable

That message comes from your own kernel before anything is transmitted. It is a
different failure from a timeout, which means the packet left and nothing came
back. The first says fix this routing table. The second says the fault is
somewhere further along the path, and you have to go find it.

You can also ask hypothetical questions, which is what makes it a debugging tool
rather than a lookup:

    ip route get 10.20.2.10 from 10.20.1.50 iif eth1

## Where a packet actually goes

Once a packet arrives on an interface, it walks a fixed path through the kernel.
You do not need the whole diagram yet, but you do need this spine, because
everything in the firewall module hangs off it:

    ingress -> PREROUTING -> [routing decision] -+-> INPUT  -> local process
                                                 |
                                                 +-> FORWARD -> POSTROUTING -> egress

The routing decision is the fork. It reads the destination address: an address
that belongs to this machine sends the packet to INPUT, anything else to FORWARD.
The common misreading is to treat the diagram as a sequence, as if transit
traffic passed INPUT "on the way through". INPUT and FORWARD are alternatives,
and every packet takes exactly one of them.

Two consequences worth memorising now.

Destination NAT has to happen in PREROUTING, before the routing decision, because
rewriting the destination changes where the packet is routed. Source NAT has to
happen in POSTROUTING, after the decision, because the outgoing interface is what
determines the source address to use.

A packet that is forwarded never touches INPUT. If you write a firewall rule in
the wrong chain, it will look correct and do nothing at all.

## Forwarding, and why you must check rather than assume

A Linux box does not route between its interfaces unless it is told to:

    sysctl net.ipv4.ip_forward

`0` means packets arriving for another network are dropped, silently, with no log
line and no counter. This is the most common reason a hand-built router does not
work, and the hardest to spot, because everything else looks correct.

A stock Linux install ships with `0`. You will not always see `0`, though. Check a
fresh lab node right now and it reads `1`, because a container inherits this
setting from the host it runs on, and running Docker turns it on host-wide.

That is worth more than the fact itself. The value depends on where you are
standing, so the only safe move is to read it rather than assume it. A cloud
image, a container, a hardened build and a colleague's laptop will each answer
differently. Where a lab in this course needs forwarding off, the topology sets it
off explicitly, precisely because the default cannot be relied on.

Note also that this setting lives per network namespace. Turning it on in one lab
node says nothing about any other node.

## Reading a ping

`ping` tells you more than up or down.

    64 bytes from 10.20.2.10: icmp_seq=1 ttl=63 time=0.049 ms

`ttl=63` is the interesting field. Linux starts at 64 and every router decrements
it by one. So 63 means exactly one hop: the packet was forwarded. A reply with
`ttl=64` came from something on your own segment. Counting hops from the TTL is
faster than running traceroute, and it works when traceroute is filtered.

The decrement exists to kill routing loops: a packet bouncing between two
misconfigured routers hits zero within 64 hops and is discarded instead of
circling forever. That gives you a second diagnostic for free. Other systems
start from other values, and the common ones are 64 for Linux and macOS, 128 for
Windows, 255 for most network gear. A reply with `ttl=117` is a Windows box 11
hops away; `ttl=249` is probably a router or switch answering you itself. Round
up to the nearest common start value and subtract. In the labs the arithmetic is
simpler: `ttl=64` means the reply never crossed r1, so if you expected forwarding
you are talking to the wrong box or the wrong address.
