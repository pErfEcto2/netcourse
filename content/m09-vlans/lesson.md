# VLANs: tagged, untagged and trunks

One switch, one broadcast domain. That is the default, and it is the thing a VLAN
changes. Give the switch a VLAN id per group of ports and you get one broadcast
domain per id, on the same hardware and the same cables. A frame that enters
VLAN 10 leaves only on ports that belong to VLAN 10. Nothing at layer 3 is
involved, so two hosts can sit in the same IP subnet, on the same switch, and
still never hear each other.

That failure has a precise shape, worth knowing before the labs. The first
thing a host does for an on-link destination is ARP, ARP is broadcast, and
broadcast stops at the VLAN boundary, so the ping dies before a single IP
packet is sent:

    $ ping -c1 10.7.10.12
    From 10.7.10.11 icmp_seq=1 Destination Host Unreachable
    $ ip neigh show 10.7.10.12
    10.7.10.12 dev eth0 FAILED

Drop one misconception now: a VLAN is not a subnet. The switch reads the tag
and nothing above it. Convention pairs one subnet with one VLAN because
crossing VLANs then needs a router, but nothing enforces the pairing, and
every mismatch between the two maps is a place for a fault to hide.

## The tag is four bytes after the source MAC

When a frame has to cross a cable shared by several VLANs, the switch has to say
which VLAN it belongs to. It does that with an 802.1Q tag: four bytes inserted
straight after the source MAC address, before the EtherType that would otherwise
be there.

    dst MAC | src MAC | 0x8100 | PCP DEI VID | EtherType | payload | FCS
              6 bytes   2 bytes    2 bytes

The first half is the TPID, always 0x8100 for 802.1Q, which is how a receiver
knows a tag is present at all. The second half splits into three fields: 3 bits
of PCP (priority, 0 to 7, the hook for QoS), 1 bit of DEI (drop eligible), and
12 bits of VID. Twelve bits give 4096 values, but 0 means "priority only, no
VLAN" and 4095 is reserved, so you get 4094 usable ids.

Those four bytes cost you. A full 1500-byte IP packet in an untagged frame is
1514 bytes as tcpdump counts it, and 1518 once the tag is inserted. Count the
4-byte FCS as well and the same two frames are 1518 and 1522 on the wire, which
is where the 1522 figure in switch documentation comes from. Stack a second tag
for QinQ (802.1ad, TPID 0x88a8) and you pay another 4 bytes. If any device on the
path refuses the extra bytes, small packets work and large ones vanish, with no
error anywhere.

## Access ports and trunk ports

An access port carries exactly one VLAN and the host behind it knows nothing
about any of this. On ingress the switch stamps the port's PVID (port VLAN id)
onto every untagged frame. On egress it strips the tag again. The host sends and
receives plain untagged Ethernet.

A trunk port carries several VLANs and keeps the tag on, so the device at the
other end can tell them apart. That device is usually another switch, a router
on a stick, or a Linux box running many networks over one NIC. The trunk is
why VLANs scale: without the tag, every VLAN would need its own cable and its
own port at both ends, and adding a network would mean pulling cable.

A trunk normally also has a native VLAN: one id that is carried untagged. It
exists for devices that must talk before they can tag, a PXE ROM or a bare
management port, and its existence is the trap. Anything that arrives untagged on the trunk silently
becomes native VLAN traffic, and the two ends have to agree on which id that is.
Disagree and traffic changes VLAN as it crosses the link, with nothing logged.
The native VLAN is also what makes double tagging work: an attacker on an access
port whose PVID equals the trunk's native VLAN sends a frame with one tag for the
victim VLAN. The first switch strips nothing (the frame is untagged from its
point of view), forwards it on the native VLAN, and the second switch reads the
remaining tag and delivers it into the victim VLAN. The traffic hops one way
only, which is enough for plenty of damage. The fix is old and boring: never use
VLAN 1, and never let the native VLAN be a VLAN that carries user ports.

## Two ways to do this on Linux

Linux gives you both ends of the picture, and picking the wrong one is the usual
beginner mistake.

A VLAN subinterface is the host end of a trunk. It takes tagged frames off one
physical interface and presents them as a separate device:

    ip link add link eth0 name eth0.10 type vlan id 10
    ip addr add 192.168.10.3/24 dev eth0.10
    ip link set eth0.10 up

Frames sent through eth0.10 leave eth0 with VLAN tag 10 on them. Frames arriving
on eth0 tagged 10 come out of eth0.10 with the tag removed. Anything untagged
stays on eth0 itself. This is a host, not a switch: it does not forward between
VLANs and it has no ports.

A VLAN-aware bridge is the switch:

    ip link add br0 type bridge vlan_filtering 1
    ip link set br0 up
    ip link set eth0 master br0
    bridge vlan del dev eth0 vid 1
    bridge vlan add dev eth0 vid 10 pvid untagged

Without `vlan_filtering 1` the bridge ignores tags entirely and forwards
everything everywhere, so a bridge built without it looks like it works and
provides no separation at all. The default is 0 for compatibility with the
plain bridges deployed everywhere, which is exactly why this false pass is so
easy to ship. Each enslaved port starts as an untagged member of
VLAN 1, which is why the `del vid 1` line matters: leave it in and you have a
port that is still reachable on VLAN 1, and if you also forgot the `pvid`
keyword, untagged traffic from the host lands in VLAN 1 instead of the VLAN you
meant. `pvid` sets the ingress id, `untagged` strips on egress, and an access
port needs both. A trunk port needs neither:

    bridge vlan add dev eth2 vid 10
    bridge vlan add dev eth2 vid 20

`bridge vlan show` prints one block per port and is the readback for all of it:

    port              vlan-id
    eth0              10 PVID Egress Untagged
    eth1              20 PVID Egress Untagged
    eth2              10
                      20

Read it as a checklist. An access port shows one id carrying both flags, a
trunk shows bare ids, and any port still listing 1 is a leak. Three of the
five faults in this module's drill are visible on this one screen; the other
two live on the host at the far end of the trunk.

## Reading it on the wire

    tcpdump -nne -i eth0 vlan

`-e` prints the link layer header. Without it tcpdump shows you IP addresses and
hides the tag completely, which is how people conclude that a trunk is not
tagging when it is. The `vlan` keyword filters for tagged frames only, so an
empty result on a trunk is itself an answer. A tagged frame reads like this:

    16:04:11.283 aa:1c:.. > aa:2d:.., ethertype 802.1Q (0x8100), length 102:
        vlan 10, p 0, ethertype IPv4, 10.7.10.11 > 10.7.10.13: ICMP echo request

On the access side of the same conversation the tag is gone, because the switch
stripped it. From a saved capture, `tshark -r cap.pcap -Y vlan -T fields -e vlan.id`
prints one id per tagged frame, and a frame with two ids listed is double tagged.

Three questions answer nearly every VLAN fault. Is the frame tagged where you
expect it tagged? Is the id the one you meant? And does every port along the path
agree that this id exists?
