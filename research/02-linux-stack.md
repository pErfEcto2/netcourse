# LINUX NETWORKING STACK - TOPIC MAP (CLI-only, single box)

FORMAT: `id  topic | skill the learner must gain | tier | netns lab on one host`
TIERS: A = refresher, B = core middle, C = stretch

## 0. VERIFIED 2025-2026 STATE (drives what to teach, what to drop)

- nftables is the default backend on Debian 11+, Ubuntu 22.04+, RHEL 9+, Fedora. `iptables` on those systems is `iptables-nft`, a translation shim. Netfilter has iptables in legacy maintenance. RHEL deprecated `ipset` and the nft-variants of iptables/ip6tables/arptables/ebtables in 9; removal expected in the next major. Teach native `nft`; teach iptables syntax only as read-only literacy for old runbooks.
- RHEL 10 / Rocky 10: `network-scripts` removed, `ifcfg-*` gone. NetworkManager keyfiles in `/etc/NetworkManager/system-connections` only. `nmcli` and `nmtui` are the interface.
- Ubuntu 26.04: netplan 1.2, systemd 259. Renderer `networkd` on Server/Cloud, `NetworkManager` on Desktop. Renderers can be mixed only across non-overlapping interfaces. Debian 13 still ships ifupdown but systemd-networkd is the modern path.
- `fq_codel` is still the distro default qdisc (`net.core.default_qdisc`). `cake` is the deliberate choice at a shaped edge link. `cake_mq` exists as a multiqueue drop-in but does not enforce global flow/host fairness.
- podman: netavark + aardvark-dns are the default network stack, CNI deprecated. Rootless default network command is `pasta`; slirp4netns deprecated.
- netkit (kernel 6.6+) is the eBPF-native replacement for veth in container datapaths. Cilium is the reference consumer.
- nftables flowtable gives a software fastpath that bypasses the full netfilter walk for established flows.

## 1. IPROUTE2 MASTERY

1.1  ip link basics | set state, MTU, altname, txqueuelen, read `ip -d link show` for device type | A | yes
1.2  ip addr and scopes | assign /32, secondary, `scope host|link|global`, `valid_lft`, deprecate an address | A | yes
1.3  ip route show/add/replace/del | write default, onlink, via, dev, metric, proto routes by hand | A | yes
1.4  ip route get | trace the real FIB decision with `ip route get 8.8.8.8 from 10.0.0.5 iif veth0` | B | yes
1.5  ip rule and multiple tables | build policy routing with `ip rule add from ... lookup 100` | B | yes
1.6  ip neigh / ARP and NDP | read states (REACHABLE, STALE, FAILED), add permanent entries, flush | B | yes
1.7  ip netns | create, exec, attach a pid, `/var/run/netns` bind mounts, `nsenter -t PID -n` | B | yes
1.8  ip monitor | watch link/addr/route/neigh events live during a failover test | B | yes
1.9  ip -s, -br, -j output | script against `ip -j addr | jq`, use `-br` for human scan | A | yes
1.10 Deprecation mapping | translate ifconfig/route/netstat/arp/brctl commands to iproute2 and ss | A | yes
1.11 ip xfrm and ip tunnel | inspect IPsec SAs/policies, build gre/gretap/ip6gre/sit tunnels | C | yes

## 2. VIRTUAL DEVICES AND NAMESPACES

2.1  veth pairs | move one end into a netns, address both, verify with ping | B | yes
2.2  Linux bridge | `ip link add br0 type bridge`, enslave veths, `bridge link`, `bridge fdb show` | B | yes
2.3  Bridge internals | STP on/off, vlan_filtering, `bridge vlan add`, hairpin, learning off | C | yes
2.4  dummy and loopback tricks | anycast/service IPs on dummy0, blackhole and unreachable routes | A | yes
2.5  macvlan modes | bridge/vepa/private/passthru, why the host cannot ping its own macvlan child | B | yes
2.6  ipvlan L2 vs L3 | single-MAC deployment, when the upstream switch enforces port security | C | yes
2.7  VLAN interfaces (802.1Q) | `ip link add link eth0 name eth0.10 type vlan id 10`, QinQ with 802.1ad | B | yes
2.8  Bonding | modes 1/4/6, `/proc/net/bonding/bond0`, LACP rate, xmit_hash_policy | B | yes (mode 1/6 only)
2.9  Bridge vs bond vs team | pick correctly; know teamd is legacy on RHEL | A | yes
2.10 VRF (l3mdev) | `ip link add vrf-red type vrf table 100`, enslave, `ip vrf exec vrf-red ping` | C | yes
2.11 netkit | know what it is and why eBPF datapaths replace veth with it | C | yes (kernel dependent)
2.12 Namespace lifecycle | `unshare -rn`, pid1-less namespaces, netns leaks, cleanup discipline | B | yes

## 3. PERSISTENT CONFIG MANAGEMENT

3.1  systemd-networkd model | .network/.netdev/.link files, matching rules, `networkctl status` | B | yes
3.2  networkd virtual devices | build bridge, bond, vlan, wireguard, vrf declaratively in .netdev | B | yes
3.3  netplan YAML | renderer choice, `netplan try`, `netplan get`, `netplan status --all` | B | partly
3.4  netplan to backend mapping | read generated networkd or NM config to debug why YAML did nothing | B | yes
3.5  NetworkManager + nmcli | `nmcli con add/mod/up`, keyfile format, `nmcli dev status`, `nmcli con reload` | B | yes
3.6  nmcli advanced | ipv4.routes, ipv4.routing-rules, connection.autoconnect-priority, dispatcher scripts | C | yes
3.7  ifupdown legacy | read `/etc/network/interfaces`, pre-up/post-up hooks, know it is on the way out | A | yes
3.8  Distro divergence drill | configure the same bridge+VLAN+static IP on Debian and RHEL families | B | yes
3.9  udev naming | predictable names, `.link` files, `net.ifnames=0`, renaming safely | B | yes
3.10 Cloud-init networking | network-config v1/v2, why cloud images overwrite your file on reboot | B | partly

## 4. NETFILTER: NFTABLES AND IPTABLES

4.1  Packet flow diagram | recite prerouting -> routing decision -> forward/input -> postrouting with hook priorities | B | yes
4.2  nft object model | table/chain/rule/handle, families inet/ip/ip6/arp/bridge/netdev | B | yes
4.3  Base chains | type filter/nat/route, hook, priority numbers, policy drop safely | B | yes
4.4  nft rule writing | `nft add rule inet filter input tcp dport {22,443} ct state new accept` | B | yes
4.5  Sets, maps, intervals | named sets, `elements`, timeout sets, verdict maps for dispatch | B | yes
4.6  nft atomic ruleset | `nft -f ruleset.nft`, `nft list ruleset`, `-a` handles, `nft -j` JSON | B | yes
4.7  conntrack | `conntrack -L/-E/-D`, ct states, helpers, why ct is required for stateful NAT | B | yes
4.8  NAT | snat/masquerade/dnat/redirect, hairpin NAT, port ranges, nat only in nat chains | B | yes
4.9  Logging and counters | `log prefix`, nftrace + `nft monitor trace`, per-rule counters | B | yes
4.10 iptables-nft literacy | read old rules, `iptables-translate`, `iptables-save` to nft migration | B | yes
4.11 firewalld | zones, services, rich rules, `--permanent` + `--reload`, `--direct` escape hatch | B | yes
4.12 ufw | simple allow/deny, ufw before.rules, when it fights hand-written nft rules | A | yes
4.13 Flowtable fastpath | offload established flows, measure the forwarding gain | C | yes
4.14 Interaction with Docker | why Docker's chains break your policy and how to coexist | B | yes
4.15 MSS clamping | `tcp option maxseg size set rt mtu` for tunnels and PMTU black holes | B | yes

## 5. TRAFFIC CONTROL

5.1  qdisc model | root/classful/classless, handles, `tc -s qdisc show`, ingress vs egress | B | yes
5.2  fq_codel and defaults | inspect the distro default, read drop/overlimit counters | A | yes
5.3  cake | one-line shaping with bandwidth + overhead keywords, diffserv modes, ack-filter | B | yes
5.4  htb | classes, rate/ceil/burst, filters, prio, per-service shaping | C | yes
5.5  netem | delay, jitter, loss, duplicate, reorder, corrupt for repeatable lab impairment | B | yes
5.6  netem correctly | combine with a shaper via ifb/htb, avoid the netem-alone rate mistake | C | yes
5.7  tc filters | u32, flower, and the modern preference for flower + hardware offload | C | yes
5.8  ifb and mirred | shape ingress by redirecting to an ifb device | C | yes
5.9  Impairment labs | reproduce a 200 ms RTT + 1 percent loss WAN between two namespaces | B | yes

## 6. eBPF, XDP, BPF FILTERS, CGROUP CONTROL

6.1  BPF filter syntax | write tcpdump filters: `tcp[tcpflags] & tcp-syn != 0`, vlan, host/net/port logic | B | yes
6.2  bpftool | `bpftool prog show`, `map dump`, `net show` to see what is attached where | C | yes
6.3  tc-bpf vs XDP | attach points, XDP generic vs native vs offload, XDP_DROP/PASS/TX | C | yes
6.4  Run a prebuilt XDP program | load with `ip link set dev X xdp obj ...`, drop traffic, measure | C | yes
6.5  bpftrace one-liners | trace tcp_retransmit_skb, count drops with kfree_skb_reason | C | yes
6.6  cgroup v2 network control | attach cgroup/skb or cgroup/sock hooks, per-service filtering, net_cls legacy | C | yes
6.7  Where eBPF replaced what | recognise Cilium/netkit/Katran patterns; know sysadmin-level limits | C | n/a

## 7. SOCKET LAYER, /proc/net, SYSCTL TUNING

7.1  ss mastery | `ss -tulpen`, `-i` for cwnd/rtt/retrans, `-o state`, `-K` to kill, ss filter language | B | yes
7.2  lsof and fuser | map fds to processes and ports when ss is unavailable | A | yes
7.3  /proc/net files | read tcp, udp, dev, snmp, netstat, sockstat, softnet_stat by hand | B | yes
7.4  Listen backlog | somaxconn, tcp_max_syn_backlog, `ss -lnt` Recv-Q/Send-Q meaning, SYN cookies | B | yes
7.5  Socket buffers | rmem/wmem defaults vs max, tcp_rmem/tcp_wmem triplets, BDP sizing | B | yes
7.6  TIME_WAIT and ports | ip_local_port_range, tw_reuse, why tw_recycle is gone, ephemeral exhaustion | B | yes
7.7  Congestion control | cubic vs bbr, `tcp_available_congestion_control`, per-route `congctl` | C | yes
7.8  Keepalive and timeouts | tcp_keepalive_*, tcp_retries2, tcp_fin_timeout and their real effects | B | yes
7.9  conntrack limits | nf_conntrack_max, buckets, timeouts, "table full dropping packet" incident drill | B | yes
7.10 sysctl persistence | /etc/sysctl.d ordering, per-netns vs global knobs, `sysctl -a --pattern` | B | yes
7.11 Measurement | iperf3 with -P/-w, netperf RR for latency, correlate to the knob you changed | B | yes

## 8. LINUX ROUTING

8.1  Forwarding | ip_forward, per-interface forwarding, forwarding vs NAT confusion | A | yes
8.2  Policy routing tables | rt_tables naming, from/to/fwmark/iif/oif selectors, rule priorities | B | yes
8.3  Source routing and src hint | `src` on a route, choosing the source IP on multihomed hosts | B | yes
8.4  Dual-uplink asymmetric routing | fix return-path with two tables plus two rules | B | yes
8.5  rp_filter | strict vs loose vs off, per-interface, and the netns lab that proves the drop | B | yes
8.6  ECMP multipath | `ip route add default nexthop via A nexthop via B`, fib_multipath_hash_policy | C | yes
8.7  fwmark routing | mark in nft, route on the mark, classic VPN split-tunnel pattern | C | yes
8.8  Dynamic routing intro | FRR in containers, OSPF/BGP adjacency on one host with containerlab | C | yes
8.9  IPv6 specifics | SLAAC vs DHCPv6, accept_ra values, RA on a router netns with radvd, ULA planning | B | yes

## 9. VPN AND ENCRYPTION

9.1  WireGuard core | keys, `wg-quick`, `wg show`, AllowedIPs as both ACL and route | B | yes
9.2  WireGuard native | `ip link add wg0 type wireguard` + `wg setconf`, networkd .netdev config | B | yes
9.3  WireGuard routing patterns | full tunnel with fwmark, split tunnel, hub-and-spoke, roaming | C | yes
9.4  IPsec with strongSwan | swanctl.conf, IKEv2, `swanctl --list-sas`, tunnel vs transport | C | yes
9.5  Kernel XFRM view | `ip xfrm state/policy`, route-based IPsec with XFRM interfaces | C | yes
9.6  OpenVPN briefly | tun vs tap, why it is slower, when you still meet it | A | yes
9.7  VPN troubleshooting | MTU/MSS, PMTU black hole, NAT keepalive, handshake vs routing faults | B | yes

## 10. CONTAINER AND VM NETWORKING

10.1 Docker bridge internals | docker0, veth, the DOCKER/DOCKER-USER chains, published ports as DNAT | B | yes
10.2 Docker network modes | bridge/host/none/macvlan/ipvlan, user-defined bridges and embedded DNS | B | yes
10.3 Podman stack | netavark + aardvark-dns, `podman network inspect`, CNI deprecated | B | yes
10.4 Rootless networking | pasta as the default, slirp4netns deprecated, port-forward limits, no ping/low ports | B | yes
10.5 CNI concepts | what a CNI plugin does at the veth/bridge/IPAM level, read a conflist | C | yes
10.6 libvirt networking | virbr0, NAT/routed/isolated/bridged modes, `virsh net-dumpxml`, dnsmasq role | B | partly
10.7 Open vSwitch basics | `ovs-vsctl add-br/add-port`, `ovs-ofctl dump-flows`, VLAN tags, when OVS beats a bridge | C | yes
10.8 containerlab / netlab | declare a multi-node topology (FRR, VyOS, SR Linux) and deploy on one box | C | yes
10.9 Container to kernel mapping | for any container, find its netns, its veth peer index, its bridge | B | yes

## 11. NAME RESOLUTION PATH

11.1 Resolution order | nsswitch.conf hosts line, files/mdns/resolve/dns, `getent hosts` vs `dig` | B | yes
11.2 systemd-resolved | stub 127.0.0.53, resolvectl status/query/flush-caches, per-link DNS | B | yes
11.3 Split DNS | routing-only domains (~domain), DNS scoping per interface for VPN | C | yes
11.4 resolv.conf reality | symlink variants, stub-resolv vs resolv, options ndots/timeout/attempts/rotate | B | yes
11.5 NetworkManager DNS | dns=none/default/systemd-resolved/dnsmasq, who owns resolv.conf | B | yes
11.6 Query tools | dig +trace/+norecurse/+tcp, drill, doggo/kdig, tcpdump on port 53 to prove the path | B | yes
11.7 Container DNS | resolv.conf injection, aardvark/embedded DNS, ndots pain in Kubernetes | B | yes
11.8 DoT/DoH on the host | resolved DNSOverTLS, DNSSEC modes, and their failure signatures | C | yes

## 12. KERNEL PACKET PATH AND NIC BEHAVIOUR

12.1 RX path | NIC -> DMA ring -> hardirq -> NAPI softirq -> netfilter -> socket queue, told from memory | B | yes (concept)
12.2 softnet_stat | read /proc/net/softnet_stat columns, spot drops and time_squeeze | C | no (needs load)
12.3 ethtool basics | `-i` driver, `-S` stats, `-g` rings, `-l` channels, `-k` offloads, `-c` coalescing | B | no (needs real NIC)
12.4 Offloads | GRO/GSO/TSO/LRO explained, why capture shows 64 KB "packets", when to disable | B | partly
12.5 Ring buffers and drops | grow rx ring, distinguish rx_dropped, rx_missed_errors, qdisc drops | C | no
12.6 IRQ affinity | /proc/interrupts, smp_affinity, irqbalance, pinning per queue | C | no
12.7 RSS/RPS/RFS/XPS | steering flows across CPUs, configure rps_cpus, when RPS helps a single-queue NIC | C | partly
12.8 Drop accounting | `ip -s link`, tc drops, `dropwatch`, kfree_skb_reason tracing, nstat/netstat -s | B | yes
12.9 Bufferbloat and BQL | queue limits, why big buffers hurt latency, tie back to fq_codel/cake | C | yes

## 13. CAPTURE AND OBSERVABILITY (support skill for every module)

13.1 tcpdump discipline | -i, -nn, -s0, -w rotation, capture inside a netns, ring buffers with -C/-W | B | yes
13.2 tshark and termshark | field extraction with -T fields -e, follow streams without a GUI | B | yes
13.3 Path tools | mtr, trippy (modern mtr, ICMP/UDP/TCP + Paris mode), gping, tcptraceroute | B | yes
13.4 Throughput and per-process view | iperf3, nload/bmon, bandwhich for per-process bandwidth | B | yes
13.5 Counters over time | nstat, sar -n DEV/EDEV/TCP, `ss -s`, building a before/after comparison | B | yes
13.6 Reproducible lab scripting | one shell script builds the topology, one tears it down, idempotent | B | yes

## 14. GAPS WORTH ADDING

14.1 MTU and PMTUD | set MTU per link, prove a black hole with `ping -M do -s`, fix with MSS clamp | B | yes
14.2 IPv6 as a first-class module | RA, SLAAC, temp addresses, IPv6 firewalling differ | B | yes
14.3 DHCP server and client on the box | dnsmasq/kea in a namespace, dhclient vs networkd DHCP, option 121 routes | B | yes
14.4 Time and network | chrony over the same stack, why NTP breaks first behind a broken firewall | A | yes
14.5 Local service exposure | socat, ncat listeners, `ss -lntp` verification, SSH tunnels and -J ProxyJump | B | yes
14.6 SSH as network plumbing | -L/-R/-D, ProxyJump, ControlMaster, sshuttle for poor-man VPN | B | yes
14.7 MPTCP | mptcpize, `ip mptcp endpoint`, net.mptcp.enabled, multi-uplink single connection | C | yes
14.8 nftables + systemd hardening | IPAddressAllow/Deny, RestrictAddressFamilies, socket activation | C | yes
14.9 Wi-Fi from CLI | iw, wpa_supplicant/iwd, nmcli dev wifi, regulatory domain | A | no
14.10 Load balancing on Linux | IPVS (`ipvsadm`), keepalived VRRP, compare with nft dnat maps | C | yes
14.11 Capture at scale | port mirroring with tc mirred, netdev-hook nft, bridge taps | C | yes
14.12 Failure injection curriculum | one namespace lab per failure: ARP conflict, asymmetric route, MTU, conntrack full | B | yes

## 15. TOP 12 BY CAPABILITY JUMP (ranked)

1.  netns + veth + bridge topology building (2.1, 2.2, 1.7). Everything else becomes testable. Highest leverage single skill.
2.  nftables authoring plus the hook/priority packet flow diagram (4.1-4.6). This is the 2026 default; iptables knowledge alone is now a liability.
3.  Policy routing: ip rule, multiple tables, `ip route get` as the decision oracle (1.4, 1.5, 8.2-8.5). Solves the majority of "traffic goes out the wrong interface" tickets.
4.  conntrack and NAT debugging (4.7, 4.8, 7.9). Explains half of all container and firewall incidents, including table-full outages.
5.  ss plus socket/backlog/buffer triage (7.1, 7.4, 7.5, 7.9). Converts vague "the app is slow" into a named kernel counter.
6.  tcpdump with real BPF filters, including inside namespaces (13.1, 6.1). Ground truth beats every theory.
7.  MTU / PMTUD / MSS clamping (14.1, 4.15, 9.7). Classic silent failure; fixing it fast marks a senior admin.
8.  DNS resolution path end to end: nsswitch, resolved, per-link DNS, containers (11.1, 11.2, 11.4, 11.7). Constant source of "it is not DNS" incidents.
9.  Persistent config in both families: systemd-networkd/netplan and nmcli keyfiles (3.1, 3.3, 3.5, 3.8). Turns lab commands into surviving configuration.
10. Container networking mapped down to kernel primitives: docker bridge, netavark, pasta, DOCKER-USER (10.1-10.4, 10.9, 4.14). Where most modern breakage lives.
11. tc netem plus cake/htb shaping (5.3, 5.5, 5.6, 5.9). Makes every other lab realistic and teaches queueing for real.
12. WireGuard including routing patterns and MTU (9.1-9.3, 9.7). Cheapest large win in practical connectivity work.

Runners-up 13-15: ethtool + offload literacy (12.3, 12.4); VRF and fwmark routing (2.10, 8.7); bpftool/XDP orientation (6.2-6.4).

## 16. SUGGESTED LAB SPINE (all on one box, no GUI)

- Lab 0: build a script that creates ns-a, ns-b, br0, veths; teardown script; reuse in every later lab.
- Lab 1: router namespace between two client namespaces; add NAT with nft; verify with conntrack.
- Lab 2: dual-uplink host; break return traffic; fix with ip rule + second table; prove with `ip route get`.
- Lab 3: firewall lab; policy drop; sets; nft monitor trace to see which rule matched.
- Lab 4: WAN emulation with netem + cake; measure with iperf3 and ss -i cwnd/rtt.
- Lab 5: VLAN + bridge vlan_filtering trunk between three namespaces.
- Lab 6: WireGuard between two namespaces across the "WAN" namespace; break MTU on purpose; fix with MSS clamp.
- Lab 7: DNS lab; dnsmasq in a namespace; resolved per-link DNS; split DNS via the VPN link.
- Lab 8: container lab; compare docker bridge, macvlan, podman rootless pasta; find each container netns from the host.
- Lab 9: incident drill; fill nf_conntrack_max, exhaust ephemeral ports, overflow the listen backlog; identify each from counters alone.
- Lab 10 (stretch): containerlab with FRR nodes; OSPF then eBGP; observe with `ip route show proto bgp`.

## SOURCES
- https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/html/configuring_firewalls_and_packet_filters/getting-started-with-nftables
- https://access.redhat.com/solutions/6739041
- https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/html/configuring_and_managing_networking/linux-traffic-control
- https://man7.org/linux/man-pages/man8/tc-cake.8.html
- https://docs.rockylinux.org/10/guides/network/basic_network_configuration/
- https://linuxconfig.org/netplan-configuration-guide-on-ubuntu-26-04
- https://www.redhat.com/en/blog/podman-new-network-stack
- https://docs.kernel.org/networking/nf_flowtable.html
- https://docs.kernel.org/networking/mptcp.html
- https://containerlab.dev/
- https://netlab.tools/labs/clab/
- https://docs.cilium.io/en/latest/reference-guides/bpf/index.html
