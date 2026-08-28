# MTU, PMTUD and MSS clamping

One failure looks like this and nothing else does. The service answers. Small
requests work. Logins work. Then any transfer that needs a full-size packet
stops dead, the connection sits there, and the application eventually times out
with nothing useful in its log. SSH connects and then hangs on the banner. HTTPS
completes the handshake and hangs on the first big response. Ping is fine
throughout, because ping is small.

When you see that shape, stop reading application logs. This is MTU.

## The arithmetic

The MTU of a link is the largest IP packet it will carry, headers included. On
ethernet it is 1500. Everything else is derived:

    MSS  = MTU - 20 (IPv4) - 20 (TCP)          1500 -> 1460
    ping -s N sends N + 8 (ICMP) + 20 (IPv4)   1472 -> 1500 exactly

So `ping -M do -s 1472` fills an ethernet frame to the brim. `-M do` sets the
Don't Fragment bit, which is the whole point: without DF a router is free to
chop the packet up and you learn nothing. With DF, a router that cannot forward
it has to drop it and say so.

That gives you a bisection tool that needs no cooperation from anyone:

    ping -M do -s 1472 10.20.2.10     # ping: local error: message too long
    ping -M do -s 1372 10.20.2.10     # 64 bytes from ... time=0.05 ms
    ping -M do -s 1400 10.20.2.10     # From 10.20.1.1 icmp_seq=1 Frag needed and DF set (mtu = 1400)

Bisect until one size works and the next fails. Add 28 and you have the path
MTU. The command also tells you which hop is the constriction, because the error
comes from that router's address.

## Path MTU discovery, and how it dies

Every Linux TCP connection sets DF on every packet. When a packet is too big for
the next link, the router drops it and returns ICMP type 3 code 4, destination
unreachable, fragmentation needed, and the message carries the MTU of the link
that could not take it. The sender reads that number, caches it against the
destination, and resends smaller. You can see the cache:

    ip route get 10.20.2.10
    10.20.2.10 via 10.20.1.1 dev eth0 src 10.20.1.10
        cache expires 597sec mtu 1400

That whole mechanism depends on one ICMP message getting home. If a firewall
somewhere drops ICMP type 3, the sender never learns anything. It keeps
retransmitting the same oversized segment, which keeps being dropped, forever.
Nothing is logged anywhere, no error is returned to the application, and the
connection hangs. This is the PMTUD blackhole, and the reason it is common is
that "block all ICMP" still gets written into firewall policies by people who
have heard that ping is a security risk.

In a capture the blackhole is unmistakable. The handshake completes. Small
segments cross. Then one full-size segment is sent, sent again, and again, with
the gap doubling each time, always the same length, and no ICMP anywhere in the
file. Compare it to real loss, where the retransmissions are of different
segments and small packets suffer too.

## Tunnels are the usual cause

Any encapsulation costs bytes, and those bytes come out of the payload:

    GRE                     24     1500 -> 1476
    VXLAN                   50     1500 -> 1450
    WireGuard over IPv4     60     1500 -> 1440
    IPsec ESP, tunnel mode  about 73, depending on the cipher

Set the tunnel interface MTU yourself rather than trusting the default.
wg-quick picks 1420, which is 1500 minus 80, because it assumes the outer path
might be IPv6. That is a safe guess, not a correct number, and a safe guess
becomes wrong the moment the underlay is not 1500 either. Measure the underlay
with `ping -M do -s` between the tunnel endpoints, subtract the encapsulation,
and set that.

## MSS clamping, and when it is the right answer

You cannot always fix the MTU. The small link may belong to a provider, the
ICMP filter may be on a box you have no login for, and the far endpoint may be a
customer you cannot call. What you can do is stop the two endpoints from ever
building a segment that is too big, by rewriting the MSS option as their SYN
packets pass through your router:

    nft add table inet clamp
    nft add chain inet clamp forward '{ type filter hook forward priority mangle; policy accept; }'
    nft add rule inet clamp forward tcp flags syn tcp option maxseg size set rt mtu

`rt mtu` means: use the MTU of the route this packet is about to take. Your
router already knows that number, so the rule needs no constant and stays
correct when the link changes. If the constriction is further down the path and
your router cannot see it, set the value explicitly instead:

    nft add rule inet clamp forward tcp flags syn tcp option maxseg size set 1360

Clamping only touches the SYN, so it costs nothing per packet afterwards, and
because the MSS in a SYN is what the sender of that SYN is willing to receive,
clamping it controls the traffic coming back the other way.

Two limits are worth stating out loud. Clamping fixes TCP and nothing else, so
UDP based protocols on the same path stay broken. And clamping is a workaround
for a path that is lying to you, so when you do control both ends and the ICMP
filter, fix the MTU and the filter instead, and keep the clamp for the parts of
the world you do not own.
