# Curriculum (cut to 10-20 hours, practice-first)

Core spine is M1-M8, about 16 hours.
M9 (VLANs) was added by request and brings it to about 18 hours.
M10 (Switching) was added by request, bringing the core to about 20 hours.
M11 and M12 are an optional extension to about 23.5 hours.

Every module has the same shape:
1. Theory read, 15-25 min, only what the lab needs.
2. Guided lab, per-step verification. Teaches the tool.
3. Build lab, spec only, seeded parameters. Teaches the skill.
4. Break-fix drill, on the clock. Teaches the reflex.
5. Questions mixed throughout, with the hint ladder.

---

## M1 - Lab primer and the packet path (1.0 h)

Outcome: read any container's network state, and say where in the kernel a packet is at any moment.

- How the app builds a topology: containers with `--network none`, veth pairs, bridges.
- Orientation inside a lab node: `ip -br addr`, `ip -br link`, `ip route`, `ss -tulpn`.
- `ip route get` as the routing oracle. Which route, which source IP, which interface.
- The netfilter hook order: prerouting -> routing decision -> forward or input -> postrouting.
  Where NAT happens relative to the routing decision, and why that matters.
- First capture: `tcpdump -nni` inside a namespace.

Guided: wire two containers by hand, address them, ping, capture the ARP and the echo.
Build: add a third node as a router between them, make the ping work end to end.
Break-fix: ping fails. Cause is one of: missing route, wrong netns for the veth peer, link down.

---

## M2 - nftables from blank (2.5 h)

Outcome: write a stateful ruleset from an empty table and explain every line.

- Object model: table, chain, rule, handle. Families inet / ip / ip6 / bridge / netdev.
- Base chains: type filter, hook, priority. `policy drop` and how to set it without locking out.
- The whole of stateful filtering: `ct state established,related accept`, then exceptions.
- Sets, maps, verdict maps. Named sets with timeouts.
- Atomic reload: `nft -c -f`, `nft -f ruleset.nft`, `nft list ruleset -a`, `nft -j`.
- Debugging: per-rule counters, `log prefix`, `nft monitor trace`.
- Read-only literacy for old runbooks: `iptables-translate`, why iptables is now a shim.

Guided: build a host firewall for one node, step by step, verifying each rule.
Build: three-zone firewall. trust -> dmz http only, dmz -> trust nothing, egress allowed.
       No rule may use `policy accept`. Parameters seeded, so a copied answer will not fit.
Break-fix: ruleset that looks right and is not. Faults drawn from: rule ordering, missing
       established rule, wrong hook priority, rule on the wrong chain, family mismatch.

---

## M3 - NAT and conntrack (2.5 h)

Outcome: publish a service correctly, and diagnose the four classic NAT failures.

- SNAT vs masquerade vs DNAT vs redirect. Which hook each belongs on and why.
- Hairpin NAT: why the port forward works from outside and fails from inside.
- conntrack: `conntrack -L`, `-E` live events, states, timeouts, why stateful NAT needs it.
- The scale limits: `nf_conntrack_max` exhaustion, SNAT port exhaustion, ephemeral port range.
- Docker's own chains: why `DOCKER-USER` exists and how your policy and Docker's fight.

Guided: masquerade a client network out through a router node, watch conntrack fill.
Build: publish an internal web service on the router's outside address, and make it reachable
       from the inside by the same public address (hairpin).
Break-fix: faults drawn from: conntrack table full, DNAT without the matching forward rule,
       masquerade on the wrong interface, hairpin missing, idle flows dropped by a short
       conntrack timeout.

---

## M4 - Capture literacy (2.5 h)

Outcome: prove from a capture whether the client, the server or the network failed.

- Capture placement. Which interface, and whether you are before or after NAT and filtering.
- BPF filter grammar that matters: host, net, port, `tcp[tcpflags]`, and combining them.
- Ring buffers for long hunts, so a three-day capture does not fill the disk.
- tshark without a GUI: `-T fields -e`, `-z conv,tcp`, `-z follow,tcp,ascii`.
- Reading it: handshake and MSS negotiation, retransmission, duplicate ACK and fast retransmit,
  zero window, out-of-order vs real loss, RST attribution.
- Offloads lie to you. GRO/TSO make capture show 64 KB "packets" that never crossed the wire.

Guided: capture a full HTTP request on both sides of a NAT and diff what each side saw.
Build: given a slow transfer, produce a one-paragraph verdict backed by named capture evidence.
Break-fix: five pcaps plus five live topologies. Name the fault in each. Faults drawn from the
       20-scenario bank: loss, reorder, zero window, RST from a middlebox, blackhole.

---

## M5 - MTU, PMTUD and MSS clamping (1.5 h)

Outcome: recognise the "small requests work, big transfers hang" signature in under a minute.

- MTU math and the DF bit. `ping -M do -s` as the bisection tool.
- Path MTU discovery, and how filtered ICMP type 3 code 4 turns it into a silent blackhole.
- Tunnel overhead accounting. What each encapsulation costs you.
- MSS clamping in nftables: `tcp option maxseg size set rt mtu`.
- Why this is the single most common silent failure a sysadmin meets.

Guided: shrink a router link MTU, watch a large transfer die, then find the largest packet
       that survives.
Build: given a tunnel, compute and set the correct inner MTU, then prove it with a capture.
Break-fix: blackhole with ICMP filtered. Fix it two ways, MTU and MSS clamp, and say which is
       right when you do not control both ends.

---

## M6 - Sockets, queues and kernel counters (2.0 h)

Outcome: turn "the app is slow" into a named kernel counter.

- `ss` properly: filters, `-i` for rtt, cwnd, retransmits, `-o` for timers.
- Listen backlog and the accept queue. `somaxconn`, Recv-Q and Send-Q on a LISTEN socket,
  SYN cookies, and where the silent drops are counted.
- TIME_WAIT, CLOSE_WAIT and FIN_WAIT2. Which one is your app's bug and which one is not.
- Ephemeral port exhaustion. `ip_local_port_range`, `tcp_tw_reuse`, and why `tcp_tw_recycle`
  was removed and must never be recommended.
- Asymmetric routing and `rp_filter`: the silent drop that no application log will ever show.
- Counter triage: `nstat`, `ip -s -s link`, `ethtool -S`, `/proc/net/softnet_stat`. Which counter
  answers which question.

Guided: saturate a listener, watch the accept queue overflow, find the counter that proves it.
Build: tune a node so a given load stops dropping connections, and show the before/after counters.
Break-fix: connections fail intermittently under load. Cause is one of: backlog too small,
       ephemeral ports exhausted, rp_filter dropping the return path, conntrack full.

---

## M7 - The DNS resolution path (2.0 h)

Outcome: localise any resolution failure to stub, cache, recursive or authoritative.

- The full path: application -> nsswitch -> systemd-resolved stub -> cache -> recursive -> auth.
- `getent hosts` vs `dig`, and why they can disagree.
- `dig` in depth: `+trace`, `+norecurse`, `+tcp`, reading the flags line.
- The three failure answers and what each one means:
  REFUSED is policy. SERVFAIL is it tried and failed. NXDOMAIN is it worked and there is nothing.
- TTL strategy for a migration, and negative caching, which is why your fix "has not propagated".
- Split horizon: internal and external answers for the same name.
- Container DNS: injected resolv.conf, embedded resolvers, and the ndots query storm.

Guided: run an authoritative zone and a validating resolver in two nodes, trace a query across both.
Build: split horizon. Internal clients get RFC1918 answers, external clients get the public ones,
       and no internal name leaks outward.
Break-fix: faults drawn from: resolver ACL causing REFUSED, stale negative cache, missing glue,
       serial not bumped, wrong search domain, resolver bound to the wrong interface.

---

## M8 - TLS and PKI in practice (2.0 h)

Outcome: diagnose a TLS failure from the CLI, and run a private CA with mTLS.

- `openssl s_client` as the microscope: `-servername`, `-showcerts`, `-alpn`, `-brief`.
- Chain problems. The classic: works in a browser, fails in curl, because the intermediate is
  missing and the browser cached it from somewhere else.
- SAN vs CN, SNI dependency, and what a server hands out when no SNI is sent.
- Validity and clock skew. Which one is actually wrong, the cert or your clock.
- A private CA: issue a leaf, distribute the root, fix the trust store on Linux and in containers.
- mTLS: require and verify client certs, and read both sides of the failure.
- Why cert lifetimes are collapsing (200 days in 2026, 47 by 2029) and automation is now mandatory.

Guided: walk a TLS 1.3 handshake in a capture, then break it four ways and read each error.
Build: private CA, two services, mutual TLS between them, verified from a third node.
Break-fix: faults drawn from: missing intermediate, wrong SNI, expired cert, clock skew,
       client cert not sent, CA not in the server trust store.

---

## M9 - VLANs: tagged, untagged and trunks (2.0 h)

Added by request. Runs after M1; it does not depend on the firewall modules.

Outcome: build a VLAN-segmented L2 network on Linux, and tell from a capture
whether a frame was tagged, untagged, or on the wrong VLAN.

- What a VLAN is: one broadcast domain per VID, carried in a 4-byte 802.1Q tag
  inserted after the source MAC. TPID 0x8100, PCP, DEI, and a 12-bit VID.
- Access port versus trunk port. An access port applies the PVID on ingress and
  strips the tag on egress. A trunk carries several VLANs tagged.
- The native VLAN, why untagged traffic on a trunk is a trap, and VLAN hopping by
  double tagging.
- MTU: a tag costs 4 bytes, so an 802.1Q frame is 1518. QinQ costs another 4.
- The two Linux mechanisms and when each is right:
  VLAN subinterfaces (`ip link add link eth0 name eth0.10 type vlan id 10`) are
  the host end of a trunk. A VLAN-aware bridge (`vlan_filtering 1` plus
  `bridge vlan add`) is a switch.
- Reading it on the wire with `tcpdump -nne ... vlan`, and why `-e` is what shows
  you the tag at all.

Guided: build a VLAN-aware bridge one step at a time, verifying each step.
Build: two VLANs, two access hosts, one trunked host reaching both by
       subinterface. The two access hosts must NOT reach each other.
Break-fix: faults drawn from: a VLAN missing from the trunk, a wrong PVID, VLAN 1
       left in place so traffic leaks, a subinterface on the wrong VID, or an MTU
       too low to carry a tagged frame.


## M10 - Switches: bridges, MAC tables, STP and link aggregation (2.0 h)

Added by request. A system administrator meets switches constantly, sets them up
and troubleshoots them. A Linux bridge is a real switch with a real MAC table and
a real spanning tree, so the skills transfer to physical gear.

Outcome: build and troubleshoot a switched L2 network. Read a MAC table, explain
why traffic floods, and prove which port STP blocked and why.

- The Linux bridge as a switch. `bridge link`, `bridge -d link show`.
- MAC learning: the FDB, ageing, and what `learning off` does to a port.
- Flooding: what a switch does with an unknown unicast, and why a dead MAC table
  sends every frame everywhere.
- STP 802.1D: root election, bridge id as priority plus MAC, port roles and states
  (blocking, listening, learning, forwarding), path cost, forward delay.
- Choosing your root on purpose with bridge priority, instead of letting the
  lowest MAC address win by accident.
- RSTP in concept, and edge ports.
- The guards a server admin needs: BPDU guard and root guard, and `root_block` on
  a Linux bridge port, so a rogue VM host bridge cannot take over as root.
- Link aggregation: bonding modes, active-backup and 802.3ad LACP,
  `xmit_hash_policy`, and reading `/proc/net/bonding/bond0`.
- Troubleshooting: find which port a MAC is on, explain persistent flooding, and
  recognise a port that looks broken but is correctly blocking.

Guided: build a one-switch network, watch the FDB start empty and then learn.
Build: two switches with a redundant link, so there is a real physical loop. Both
       links stay enslaved, STP blocks exactly one port, hosts still reach each
       other, and sw1 is root because you set its priority.
Break-fix: faults drawn from: STP off so the loop storms, the wrong bridge won the
       election, a port with `learning off` flooding forever, a port left down, or
       an ageing time so low the table never holds an entry.


# OPTIONAL EXTENSION

## M11 - Proxies and load balancing (2.0 h)

Outcome: place a proxy correctly and tell an upstream fault from a proxy fault.

- Reverse vs forward proxy. Who trusts whom.
- L4 vs L7. What you lose at L4 and what it buys you.
- HAProxy and nginx: the config model, ACLs, the runtime API, draining a backend safely.
- Health checks. Active vs passive, and the check that passes while the app is broken.
- Keepalive tuning, and the ephemeral port burn caused by no upstream keepalive.
- 502 vs 504 forensics. Map every timeout knob to the error it produces.

Guided: put HAProxy in front of two backends, drain one with zero dropped requests.
Build: L7 routing by host header, plus a health check that actually detects a broken app.
Break-fix: intermittent 502s. Cause is one of: upstream keepalive off, timeout mismatch,
       health check too shallow, backend ephemeral ports exhausted.

## M12 - WireGuard (1.5 h)

Outcome: build a hub-and-spoke tunnel and fix the two failures everyone hits.

- Keys and peers. AllowedIPs is both the ACL and the route, which is the source of most confusion.
- Hub-and-spoke vs full mesh. Routing whole subnets across the tunnel.
- PersistentKeepalive and NAT traversal for a peer behind CGNAT.
- The MTU consequence, which is M5 again in a new costume.

Guided: two nodes, one tunnel, verify with `wg show` and a capture.
Build: hub plus two spokes, spokes reach each other through the hub, no routing loop.
Break-fix: handshake completes but no traffic passes (AllowedIPs), and HTTPS breaks while
       ping works (MTU, fix with MSS clamp).

---

# Explicitly out of scope

Dropped because you did not pick routing, and 20 hours does not stretch:
- OSPF, BGP, FRR, route reflectors, RPKI. See research/03b for the appendix if you want it later.
- STP, bonding, LACP. VLANs are IN, see M9. The rest of switching stays out.
- IPv6 as its own module. It appears inside DNS and firewall labs, not standalone.
- Kubernetes networking, cloud VPC constructs, service mesh.
- QoS and traffic shaping, except netem used as a lab tool.
- IDS/IPS, Suricata, Zeek.
- Mail transport.
