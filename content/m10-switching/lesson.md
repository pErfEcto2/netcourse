# Switches: bridges, MAC tables, STP and link aggregation

A Linux bridge is a switch. Not a model of one: it learns MAC addresses into a
forwarding database, it floods what it has not learned, it ages entries out, and
it speaks 802.1D spanning tree with a real root election. The frames on the wire
are the same frames a physical switch sends, so everything you practise here
transfers to the gear in the rack.

## Build one and read it back

    ip link add br0 type bridge
    ip link set br0 up
    for i in eth0 eth1 eth2; do ip link set $i master br0; ip link set $i up; done

A port belongs to the switch the moment it has `master br0`. A cable that is
plugged in but not enslaved is invisible to the switch, which is the first thing
to check when a port carries nothing.

    bridge link show      # one line per port, with its spanning tree state
    bridge -d link show   # the same, plus learning, flood, root_block and more

## The MAC table

    bridge fdb show br br0

The forwarding database maps a MAC address to a port. The switch fills it by
watching source addresses. A frame that arrives on eth0 with source
`de:e1:c7:aa:ba:04` teaches the switch that this address lives out of eth0. No
host is ever asked and no protocol is involved. Learning this way is also
self-correcting: when a host moves to another port, the first frame from the
new port overwrites the entry, which is why a live VM migration needs one
gratuitous ARP from the new location and nothing else. Lines marked `permanent` are the
bridge's own addresses; the learned entries are the short ones:

    de:e1:c7:aa:ba:04 dev eth0 master br0
    82:0d:91:bd:fb:3d dev eth1 master br0

Learned entries expire. The timer is the ageing time, 300 seconds by default,
held in centiseconds:

    cat /sys/class/net/br0/bridge/ageing_time     # 29999
    ip link set br0 type bridge ageing_time 6000  # 60 seconds

Set it too low and the table empties between one packet and the next. You can
also switch learning off for a single port:

    ip link set eth0 type bridge_slave learning off

That port then teaches the switch nothing, forever.

## Flooding

When a frame arrives for a destination that is not in the table, the switch has
one safe option: send it out of every other port. That is flooding, and it is
correct behaviour for an unknown unicast, not a fault. It is how the very first
frame of any conversation gets through, and the reply is what teaches the switch
where the sender lives, so the flooding stops after one round trip.

Flooding that never stops is the fault. It has two causes worth knowing. The
first is a port with learning off, so one host is never in the table. The second
is a table too small or too short-lived to hold the entries, which is what a MAC
flooding attack forces on purpose so that every frame is copied to the attacker.
The test that finds both is a third host: unicast between h1 and h2 should be
invisible to h3 after the first exchange, so run tcpdump on h3, and anything
that keeps arriving there is being flooded.
Broadcast and multicast are always flooded, which is why one broadcast domain
and one switched network mean the same thing. Splitting that domain is what
VLANs are for, and m09 covers them.

## One loop and the network stops

An Ethernet frame has no TTL. Nothing in the header counts hops and nothing ever
expires a frame in flight. That is by design: bridging was built to be invisible
to hosts, so a bridge forwards the exact frame it received and there is no hop
count for it to decrement. Put two switches together with two cables and a single
broadcast circulates forever, is copied at every switch, and multiplies. The
links saturate, the MAC table thrashes as the same address arrives on both ports,
and the network is unusable within a second. That is a broadcast storm, and it is
why redundant cabling needs a protocol to manage it.

## Spanning tree elects a root

802.1D solves this by turning the physical mesh into a loop-free tree. Every
bridge announces a bridge id, which is a 2-byte priority followed by its MAC
address. The announcements are BPDUs, small multicast frames sent every two
seconds, and they are the only thing switches say to each other. Lowest id
wins the election and becomes the root. Because the MAC is the
tie breaker, a default priority of 32768 everywhere means the oldest or cheapest
box on the floor wins by accident.

    cat /sys/class/net/br0/bridge/bridge_id   # 8000.2632a1abd2c3, who I am
    cat /sys/class/net/br0/bridge/root_id     # 1000.4ee9e6cc4b17, who won

Equal ids mean this bridge is the root. Different ids mean somebody else is, and
the value tells you exactly who. Every non-root bridge then picks the one port
with the lowest total path cost toward the root as its root port. Cost comes from
link speed, so a fast link is preferred. Every remaining port that would create a
loop is blocked: still up, still receiving BPDUs, but discarding all data frames.

    2: eth1: <BROADCAST,MULTICAST,UP,LOWER_UP> master br0 state blocking priority 32 cost 2

A blocking port is the most misread line in switching. The link is healthy. It is
doing its job. It stays up on purpose: it keeps reading BPDUs, so the moment
the forwarding path dies the tree recomputes and this port takes over.
Blocking is redundancy in storage, not a wasted port.

## Port states and the 15 second wait

A classic 802.1D port does not start forwarding. It goes blocking, then listening
for one forward delay, then learning for another forward delay, then forwarding.
The default forward delay is 15 seconds, so a port takes 30 seconds to carry data
and a server that boots faster than that finds the network dead. RSTP 802.1w
fixes it with an explicit handshake between neighbours instead of a timer, which
converges in well under a second. RSTP also lets you mark a port as an edge port,
a port with a host on it and no switch, which then forwards immediately. The
Cisco name for the same idea is PortFast.

## Choose your root, then defend it

Do not let the election decide. Set the priority on the switch you want:

    ip link set br0 type bridge priority 4096

Then protect it. BPDU guard shuts an access port that receives any BPDU, because
a host port should never see one. Root guard is softer: it keeps the port up but
refuses to accept a BPDU that would make the neighbour the root. On Linux the
per-port knob is `root_block`:

    ip link set eth3 type bridge_slave root_block on

Turn it on for every port facing a server, a hypervisor or a container host. A VM
host that bridges its guests speaks STP too, and a laptop with priority 0 in the
wrong socket can become the root of your entire site.

## Two cables, one link

Bonding aggregates several NICs into one interface. Two modes matter. Mode 1,
`active-backup`, uses one NIC and holds the other in reserve. It needs nothing
from the switch, which makes it the safe default. Mode 4, `802.3ad`, runs LACP
and truly uses both, but the switch has to agree and both ports must be in the
same channel group.

    ip link add bond0 type bond mode 802.3ad
    ip link set bond0 type bond xmit_hash_policy layer3+4
    cat /proc/net/bonding/bond0

Read that file when a bond misbehaves. It names the mode, the hash policy, the
MII status of each slave, and for LACP the partner state, which is how you prove
the switch is answering. The tell is the partner block:

    Slave Interface: eth1
    MII Status: up
    details partner lacp pdu:
        system mac address: 00:00:00:00:00:00
        port state: 1

An all-zero partner MAC means the switch never answered: carrier is up, the
bond looks up, and LACP is negotiating with nobody. That is what a missing
channel group looks like from the server side. Remember what a bond does not do: the hash pins each
flow to one NIC, so two 10G links give one TCP session 10G, never 20G. Only many
flows fill both, and `layer3+4` spreads them better than the default `layer2`.
