# CORE NETWORK THEORY - MIDDLE TIER TOPIC MAP

TIERS: A = refresher (learner mostly has it) | B = core middle (the actual gap) | C = stretch
Format: topic | DO-skill | tier

## 1. Ethernet, switching, L2

Ethernet framing, speed/duplex, error counters | Read ethtool -S and blame CRC/duplex mismatch for a slow link | A
MAC learning, flooding, aging, CAM table | Predict frame path; read bridge fdb show; explain unicast flooding | B
Broadcast vs collision domain, L2 loop behaviour | Recognise a loop from interface counters and CPU spike | A
STP 802.1D: root election, port roles/states, cost | Compute which port blocks given bridge IDs and costs | B
RSTP 802.1w: edge ports, sync, convergence | Explain why RSTP converges in seconds and 802.1D does not | B
MSTP 802.1s and PVST+: VLAN-to-instance mapping | Map VLAN groups to instances; spot region mismatch | C
STP guards: BPDU guard, root guard, loop guard, portfast | Stop a server bridge/VM host from becoming root | B
VLANs: access vs trunk, native VLAN, VLAN hopping | Design a VLAN plan; explain double-tagging attack | B
802.1Q on Linux | Build tagged subinterfaces (ip link add ... type vlan) and verify with tcpdump -e | B
QinQ 802.1ad / provider bridging | Explain stacked tags and the MTU cost | C
LACP 802.3ad, static LAG, hash policy, LACP rate | Build a bond, confirm partner state in /proc/net/bonding, pick a hash | B
MLAG, switch stacking, EVPN ESI multihoming | Explain why one server bond can span two switches | C
MTU, jumbo frames, end-to-end consistency | Set 9000 consistently; prove with ping -M do -s | B
Path MTU discovery, ICMP blackholes, MSS clamping | Diagnose "small packets work, big ones hang" and clamp MSS | B
LLDP / CDP | Find which switch and port a NIC lands on via lldpctl | A
PoE 802.3af/at/bt, power budget | Size an injector/switch budget for APs and phones | A
IGMP snooping, L2 multicast | Explain why multicast floods a VLAN without a querier | C
L2 security: port security, DHCP snooping, DAI, 802.1X, MACsec | Explain each attack and its L2 countermeasure | B
Storm control, UDLD, errdisable recovery | Read a port shut by storm control and recover it | C

## 2. ARP, ND, IPv6

ARP operation, cache, gratuitous ARP, proxy ARP | Read ip neigh; use GARP to move a VIP; spot ARP conflicts | B
ARP table scaling on Linux (gc_thresh1/2/3) | Fix "neighbour table overflow" on a large flat subnet | B
IPv6 address types: GUA, ULA, link-local, multicast, anycast | Recognise each by prefix; use link-local for next hops | B
NDP: NS/NA, RS/RA, DAD, NUD | Explain that NDP replaces ARP and rides ICMPv6 | B
SLAAC vs stateless DHCPv6 vs stateful DHCPv6, RA M/O flags | Pick an addressing model; predict what a Linux host does | B
RA behaviour on servers, rogue RA, RA guard | Set accept_ra correctly on a forwarding server; block rogue RAs | B
Dual stack, Happy Eyeballs, RFC 6724 source selection | Explain why a host prefers v6 and how to test both paths | B
IPv6 firewalling: no NAT, ICMPv6 must pass | Write a v6 ruleset that does not break PMTUD and ND | B
NAT64/DNS64, 464XLAT, NPTv6 | Explain v6-only clients reaching v4 services | C
IPv6 prefix delegation (DHCPv6-PD) | Explain how a site gets a routable prefix | C
Legacy transition (6to4, Teredo, ISATAP) | Recognise and reject them; history only | C

## 3. Addressing, subnetting, aggregation

CIDR and VLSM at speed | Split a /22 into unequal subnets without a calculator | A
Prefix math and boundary reasoning | Answer "is X in Y/nn" in seconds; pick the right mask | A
Route summarization / aggregation | Summarise a block; explain blackhole risk of over-aggregation | B
RFC1918, RFC6598 (100.64/10 CGNAT), overlap in VPC peering | Plan non-overlapping space across cloud and on-prem | B
Special ranges: 127/8, 169.254/16, 224/4, /31 and /32 links | Use /31 on point-to-point; recognise APIPA as a DHCP failure | B
Address plan design for growth | Allocate by site and role so summarization stays possible | B
Anycast addressing for services | Explain one prefix, many nodes; where it works and where it does not | C

## 4. Routing fundamentals

RIB vs FIB, control plane vs data plane | Explain why a route is in the RIB but not forwarding | B
Longest prefix match, administrative distance, metric | Order two competing routes correctly and prove it | B
Static routes: default, floating, on-link, blackhole | Add a floating backup; use blackhole for anti-loop | A
Linux routing tables and ip route get | Answer "which path does this packet take" with one command | B
Policy routing: ip rule, multiple tables, fwmark | Route by source IP or mark for a second uplink | B
Asymmetric routing, rp_filter, ip_forward | Diagnose silent drops caused by rp_filter strict mode | B
ECMP, hash entropy, flow polarization, nexthop groups | Configure multipath; explain per-flow not per-packet | B
VRF and network namespaces, route leaking | Isolate management from data plane on one box | C
BFD | Explain sub-second failure detection under a routing protocol | C
Recursive next hop resolution | Explain why a BGP next hop must be reachable | C

## 5. Dynamic routing protocols

Distance vector vs link state vs path vector | Choose the protocol class for a given topology | B
OSPF neighbor states, hello/dead, MTU and area mismatch | Debug a stuck EXSTART or 2-WAY adjacency | B
OSPF areas, ABR/ASBR, backbone, stub/NSSA/totally stubby | Pick an area type; explain what each filters | B
OSPF LSA types 1,2,3,4,5,7 | Read an LSDB and say where a prefix entered | C
DR/BDR election, network types, point-to-point | Force point-to-point to skip DR overhead | B
OSPF cost, reference bandwidth, equal-cost paths | Fix 10G and 1G costing the same | B
OSPFv3 for IPv6 | Explain per-link, address-family differences | C
IS-IS: levels 1/2, CLNS addressing, why ISPs prefer it | Compare it to OSPF in one paragraph | C
BGP eBGP vs iBGP, full mesh, route reflectors, confederations | Explain iBGP split horizon and why RRs exist | B
BGP path selection order | Walk weight, local pref, AS path, origin, MED, eBGP over iBGP, IGP cost | B
BGP attributes and communities, RFC 8092 large communities | Tag routes and act on the tags | B
Routing policy: route maps, prefix lists, AS-path filters, Junos policy chains | Write inbound/outbound filters that do not leak | B
BGP session states and troubleshooting | Read Idle/Active/Established and find the cause | B
RPKI ROV, ROAs, invalid=drop, MANRS; ASPA emerging | Explain origin validation; check a prefix status | B
BGP on the host: FRR/BIRD announcing a /32 service route | Advertise an anycast VIP from a Linux box | C
Redistribution, route tags, mutual-redistribution loops | Redistribute safely between two protocols | C
Hardening: max-prefix, bogon and default filters, graceful restart, add-path | Apply the standard eBGP safety set | C
RIP: hop count, split horizon, poison reverse | Recognise it; know why it is history | A

## 6. NAT and firewalls

SNAT vs MASQUERADE vs DNAT, port forwarding | Write each rule and say which hook it lands on | B
Hairpin / loopback NAT | Fix internal clients reaching a service by its public IP | B
Conntrack: table size, timeouts, port exhaustion | Diagnose "nf_conntrack table full" and tune it | B
Stateful vs stateless filtering, ct state new/est/rel/inv | Write a stateful ruleset; explain when stateless is required | B
nftables model: families, tables, chains, hooks, priorities | Convert an iptables ruleset; know iptables-nft is a shim | B
Netfilter hook order vs the routing decision | Say where NAT, filter and routing happen relative to each other | C
ACL model on network gear: direction, order, implicit deny | Read a device ACL and predict the verdict | B
Layered filtering: host firewall, security group, network firewall | Decide which layer owns which rule | B
CGNAT, NAT444, ALGs and their breakage | Explain why inbound and some protocols fail behind CGNAT | C
NAT64 in operation | Explain a v6-only network reaching v4 hosts | C

## 7. TCP deep

Handshake and full state machine | Name every state in ss -tan and what causes it | B
TIME_WAIT, CLOSE_WAIT, FIN_WAIT2 | Attribute a socket leak to app code vs kernel timers | B
SYN backlog, accept queue, SYN cookies, listen drops | Fix connection refusals under load using nstat counters | B
Window scaling, receive window, BDP | Compute the buffer a 100 ms 1 Gb path needs | B
Congestion control: Reno, CUBIC (still Linux default), BBRv1 vs BBRv3 | Switch algorithm and justify it for a lossy WAN | B
Slow start, cwnd, loss-based vs model-based, bufferbloat interaction | Explain why BBR ignores loss as a signal | C
SACK, D-SACK, RACK-TLP, RTO vs fast retransmit | Read retransmission behaviour in a capture | C
Nagle and delayed ACK interaction, TCP_NODELAY, TCP_QUICKACK | Fix a 40 ms stall in a request/response protocol | B
TCP Fast Open and middlebox breakage | Decide whether TFO is safe on a given path | C
TCP keepalive vs application heartbeat | Tune keepalive so idle NAT mappings survive | B
Buffer autotuning: tcp_rmem/wmem, netdev_max_backlog, somaxconn | Tune a 10G host without over-buffering | B
Offloads: TSO, GSO, GRO, LRO, checksum offload | Explain 64 KB "packets" in tcpdump; disable for capture | B
Capture reading: retransmit, dup ACK, zero window, RST attribution | Prove from a pcap whether client, server or network failed | B
MPTCP | Explain multipath transport and where it is used | C

## 8. UDP, QUIC, HTTP versions

UDP semantics, statelessness, amplification risk | Explain why UDP services need rate limits and BCP38 | A
UDP tuning and drops | Find receive drops in nstat / netstat -su and raise buffers | B
QUIC: streams, connection ID, 0-RTT, userspace loss recovery | Explain what QUIC moved out of the kernel and why | B
QUIC operations: UDP/443 filtering, no middlebox visibility, CPU cost, UDP GSO | Decide whether to allow, block or fall back | B
HTTP/1.1 vs HTTP/2: multiplexing, TCP head-of-line blocking | Explain why H2 still stalls on packet loss | B
HTTP/3: Alt-Svc, HTTPS RR, fallback path | Verify a site actually serves H3 and trace fallback | B
TLS 1.3 handshake, SNI, ECH impact on troubleshooting | Explain what you can no longer see on the wire | C

## 9. Tunnels and overlays

Encapsulation and MTU accounting | Compute inner MTU for any tunnel and set it | B
GRE and ip tunnels, GRE over IPsec | Build a GRE tunnel and route over it | B
VXLAN: VNI, VTEP, flood-and-learn, head-end replication | Explain L2 over L3 and its 50-byte overhead | B
GENEVE and its TLV options (OVN, NSX) | Compare to VXLAN; know it is the extensible successor | C
EVPN control plane, route types 2/3/5 | Explain BGP-learned MACs replacing flood-and-learn | C
IPsec: IKEv2, SAs, ESP, tunnel vs transport, NAT-T | Build and debug a site-to-site tunnel; read SA state | B
WireGuard: crypto key routing, AllowedIPs, roaming, MTU 1420 | Build a mesh; explain why AllowedIPs is also the route | B
MPLS concepts: labels, LSPs, LDP, L3VPN; SR-MPLS and SRv6 | Explain what a provider L3VPN gives you | C
Overlay vs underlay tradeoffs | Name the three costs: MTU, ECMP entropy, lost visibility | B
VPN selection: WireGuard vs IPsec vs TLS tunnel | Pick one per use case and defend it | B

## 10. QoS

Classification and marking: DSCP, PHBs (EF, AF, CS), 802.1p CoS | Mark traffic correctly and read markings in a capture | B
Trust boundaries, remarking, DSCP survival across WAN and cloud | Predict where your markings get wiped | B
Queueing disciplines: FIFO, PQ, WFQ; Linux pfifo_fast, fq_codel, fq, HTB, CAKE | Choose a qdisc for a shaped uplink | B
Shaping vs policing, token bucket, burst | Say which drops and which delays, and pick one | B
Bufferbloat, AQM, CoDel, ECN, L4S | Diagnose latency under load on a saturated uplink | C
tc mechanics: classful vs classless, egress only, ifb for ingress | Shape egress with tc and verify with a latency test | C
WRED and tail drop | Explain congestion avoidance vs congestion management | C
PFC and lossless Ethernet for RoCE | Explain why AI/storage fabrics need it | C
QoS reality check | State that QoS acts only under congestion and mostly on egress | B

## 11. Linux data plane (gap not covered by vendor blueprints)

Network namespaces, veth pairs, Linux bridge | Build a two-namespace lab with no hardware | B
macvlan vs ipvlan vs bridge | Pick a container network mode and explain L2 impact | C
conntrack inspection | Read conntrack -L to prove NAT and state behaviour | B
Diagnostics stack: ss, ip -s link, nstat, /proc/net/snmp | Pick the right counter to answer a specific question | B
tcpdump filters and capture placement | Capture at the right point with the right BPF filter | B
eBPF / XDP concept | Say where in the path a packet gets handled and why it is faster | C
VRRP with keepalived, VIP failover, gratuitous ARP | Build an HA VIP pair and test failover | B
IPVS / L4 load balancing, DSR | Explain NAT mode vs DSR return path | C

## Coverage check vs CCNA 200-301 v1.1 and JNCIA JN0-106

Confirmed present: L2/L3 fundamentals, VLANs, STP, EtherChannel, OSPF, static routing, NAT, ACLs, QoS PHB, IPv6 addressing, virtualization/VRF.

MISSING from the original brief, added above and worth keeping:
1. First-hop redundancy (VRRP/HSRP; keepalived on Linux). CCNA 3.5. High value for sysadmins.
2. LLDP/CDP neighbor discovery. CCNA 2.3. Cheap and immediately useful.
3. L2 security set: DHCP snooping, dynamic ARP inspection, port security, 802.1X, MACsec. CCNA 5.7.
4. Path MTU discovery blackholes and MSS clamping. Not on blueprints, top-5 real-world cause of bugs.
5. BFD, and BGP hardening (max-prefix, bogon filters).
6. Anycast, and BGP-from-host (FRR/BIRD) for service advertisement.
7. Linux namespaces/veth/bridge/conntrack. Vendor blueprints ignore it; it is where a sysadmin lives.
8. Offload effects (TSO/GRO) on packet captures. Constant source of misread pcaps.

Deliberately OUT of this dimension: wireless/WLC, DNS and DHCP service operation, NTP, SNMP/syslog/flow export, automation and SDN, cloud VPC constructs.

Currency notes checked:
- CUBIC is still the Linux default, BBRv3 ships in 6.x kernels, teach both.
- nftables is the default on all current distros; teach nftables first, iptables as legacy syntax.
- RPKI ROV now covers roughly two thirds of routed prefixes; ASPA is under 3 percent, teach as emerging.
- HTTP/3 is roughly a third of real traffic; it is operational, not future.
- VXLAN+EVPN is the dominant DC overlay; GENEVE is the multi-vendor/extensible direction.

## Top 15 for a Linux sysadmin who is not a network engineer

 1. Linux routing decision: RIB/FIB, longest prefix match, ip route get, policy routing with ip rule
 2. TCP state machine and socket queue diagnosis: ss -tan, TIME_WAIT/CLOSE_WAIT, accept queue drops
 3. nftables model and stateful filtering with conntrack (hooks, chains, ct state)
 4. NAT in all forms: SNAT, masquerade, DNAT, hairpin, plus conntrack table exhaustion
 5. MTU, PMTUD blackholes, MSS clamping, tunnel overhead math
 6. Packet capture literacy: tcpdump placement and filters, retransmits, zero window, RST attribution, and the effect of TSO/GRO on what you see
 7. ARP and IPv6 ND: neighbor tables, gratuitous ARP for VIP moves, neighbour table overflow
 8. TCP performance tuning: BDP, window scaling, rmem/wmem, CUBIC vs BBR, keepalives
 9. CIDR/VLSM fluency plus RFC1918 and 100.64/10 overlap planning across cloud and on-prem
10. 802.1Q VLANs on servers and bonding/LACP (bond modes, hash policy, partner state)
11. IPv6 dual-stack operations: SLAAC vs DHCPv6, accept_ra on forwarding hosts, ICMPv6 must pass
12. VRRP/keepalived HA VIPs and failover testing
13. WireGuard and IPsec site tunnels, including their routing and MTU consequences
14. ECMP, asymmetric routing and rp_filter (multi-uplink and multi-NIC hosts)
15. Egress shaping with tc: shaping vs policing, fq_codel/CAKE, bufferbloat under load

Runners-up: BGP path selection + FRR anycast host routes; VXLAN/EVPN concepts; STP guards (so a KVM/container bridge never breaks the campus L2); QUIC/HTTP3 operational impact.

## Practice hooks for the middle tier (terminal-only)

- network namespaces + veth for every L2/L3 topic
- containerlab or GNS3-in-CLI with FRR/BIRD/Open vSwitch for OSPF/BGP/VXLAN
- tc netem to inject loss/latency for the whole TCP and QoS block
- iperf3 plus ss -ti for congestion control work
- pre-recorded pcaps replayed with tcpreplay for capture-reading drills

## SOURCES
- https://learningcontent.cisco.com/documents/marketing/exam-topics/200-301-CCNA-v1.1.pdf
- https://computingforgeeks.com/ccna-exam-topics/
- https://open-exam-prep.com/blog/jncia-junos-exam-guide-2026
- https://fasterdata.es.net/host-tuning/linux/recent-tcp-enhancements/bbr-tcp/
- https://bgp.he.net/report/rpki_and_aspa
- https://pulse.internetsociety.org/blog/why-http-3-is-eating-the-world
- https://en.wikipedia.org/wiki/Nftables
- https://blogs.cisco.com/datacenter/all-tunnels-lead-to-geneve
