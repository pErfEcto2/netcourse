# Capture literacy

A capture is the only evidence that ends an argument between three parties: the
client, the server and the network. Everything else is testimony. A capture only
ends it if you took it in the right place, with the right filter, on an interface
that was not lying to you. This lesson covers those three, then the six patterns
you read out of the result.

## Placement decides what you can prove

Before you type tcpdump, answer one question: which interface, and is that point
before or after the transforms on the path.

NAT and filtering both change what a packet looks like, and both happen inside a
router. A capture on the inside interface shows the original source address. A
capture on the outside interface of the same box shows the translated one. If you
capture only on the outside and the client address you expect never appears, you
have learned nothing about the client. You have learned that NAT happened.

The same applies to a drop. A packet that a firewall discards still exists on the
ingress interface and never exists on the egress interface. Two captures, one on
each side of the box, turn "somewhere it disappears" into "this box ate it".

That is the whole method for the build lab: capture on both sides, then diff.

## Filter before it hits the disk

A capture filter runs in the kernel and decides what is written. A display filter
runs later and decides what you look at. Mixing them up costs you the packet you
needed, because a capture filter cannot be undone.

They are also two different languages, not one syntax used twice. Capture
filters are BPF: `host`, `net`, `port`, `tcp[13]`. Display filters are
Wireshark's field names: `tcp.port==443`, `tcp.analysis.retransmission`.
tcpdump rejects the wrong language with a syntax error. tshark takes both, a
capture filter after `-f` and a display filter after `-Y`, and will not stop
you from handing it the wrong one.

Four primitives cover most work, and they combine with and, or, not:

    tcpdump -ni eth0 'host 10.20.1.10 and port 443'
    tcpdump -ni eth0 'net 10.20.0.0/16 and not port 22'
    tcpdump -ni eth0 'tcp[tcpflags] & (tcp-syn|tcp-rst) != 0'

The third one is the tool you reach for when a service is broken and the link is
busy. `tcp[tcpflags]` reads byte 13 of the TCP header, so the filter matches on
flags alone and gives you the connection setup and teardown of every flow without
the payload. Handshakes and resets are where most faults live.

For a fault that shows up once a day, use a ring buffer so the disk survives:

    tcpdump -ni eth0 -s0 -W 20 -C 100 -w /var/tmp/ring.pcap 'port 443'

`-C 100` closes the file every 100 MB, `-W 20` keeps 20 of them and then recycles.
Twenty files, 2 GB, forever, and the newest file always holds the recent past.

When tcpdump exits it prints three counters, and the third is the verdict on
your own capture:

    104 packets captured
    112 packets received by filter
    8 packets dropped by kernel

`dropped by kernel` counts packets that matched the filter and were thrown away
because the capture buffer overflowed before tcpdump drained it. A file taken
with that number above zero cannot prove loss: the missing segment may have
died in your buffer, not on the network. Raise the buffer with `-B` or tighten
the filter, and capture again. The mirror trap is a capture that shows nothing
at all. That proves the filter matched nothing, not that no traffic arrived, so
drop the filter, confirm packets appear, then put it back one clause at a time.

## The capture lies when offloads are on

Run a capture on a busy sender and you will see this:

    12:04:11.317 IP 10.20.1.10.51044 > 10.20.2.10.9000: Flags [P.], length 16384

No such frame crossed the wire. Segmentation offload lets the kernel hand one
large buffer to the driver, which cuts it into MTU-sized segments afterwards.
tcpdump taps the stack before that cut, so it records the buffer. On the receive
side GRO does the mirror image, merging arrivals into one large skb before
tcpdump sees them. Either way your capture reports packet counts, segment sizes
and retransmission ratios that never existed.

Turn them off on the interface you are about to capture, and note that this
costs throughput while it is off:

    ethtool -K eth0 gso off tso off gro off
    ethtool -k eth0 | grep -E 'segmentation-offload|receive-offload'

If the largest frame in your capture is bigger than the MTU, stop analysing and
capture again. Every conclusion you draw from that file is wrong.

## tshark answers the question without a GUI

    tshark -r c.pcap -Y 'tcp.flags.syn==1' -T fields -e ip.src -e tcp.options.mss_val
    tshark -r c.pcap -q -z conv,tcp
    tshark -r c.pcap -q -z follow,tcp,ascii,0

`-Y` is the display filter, `-T fields -e` prints named fields and nothing else,
so the output pipes into sort, uniq and grep like any other tool. `-z conv,tcp`
ranks the conversations by bytes, which is how you find the flow that matters in
a file with four thousand of them. `-z follow,tcp,ascii,0` reassembles stream 0
and prints what the two sides actually said.

The `tcp.analysis` verdicts are inferences, not fields on the wire. The
dissector tracks sequence numbers across the whole file and labels what it
concludes: this segment repeats bytes it already saw, this ACK is the third
duplicate. A capture that starts mid-flow gives it no baseline, so it guesses
and mislabels. Start the capture before you reproduce the fault, every time.

## The six patterns

Handshake and MSS. SYN, SYN-ACK, ACK, with each side announcing the largest
segment it will accept. The MSS in the SYN is the receiver telling the sender what
to send. If it is far below 1460 on an ethernet path, something clamped it.

Retransmission. The same sequence number sent twice. tshark marks it
`tcp.analysis.retransmission`. On the sender side it means the data or its ACK was
lost. Where you captured tells you which: a receiver-side capture separates the
two, because either the original never arrived, so the data died on the way out,
or it arrived and was resent anyway, so the ACK died on the way back.

Duplicate ACK. The receiver re-acknowledges the same byte, which says "a segment
is missing and later ones arrived". Three of them trigger a fast retransmit, which
is fast recovery. The threshold is three, not one, because one or two duplicates
also happen under mild reordering. A retransmission with no duplicate ACKs
before it waited for a timer instead, and that costs hundreds of milliseconds.

Zero window. The receiver advertises `win=0`. The network is fine and the sender
is fine. The receiving application stopped reading its socket. Nothing you do to
the network will help.

Out of order versus real loss. Both produce duplicate ACKs. Reordering delivers
the missing segment without any retransmission, so the sequence numbers step
backwards once and then continue. Real loss shows the gap filled by a packet the
sender sent a second time.

RST attribution. A reset carries the source address of whoever wants you to
believe they sent it, and an in-path device can forge that. The give-away is the
IP TTL. If the SYN-ACK from the server arrived with ttl=63 and the RST claiming to
be from the same server arrived with ttl=64, the RST was born one hop closer. The
server never sent it.
