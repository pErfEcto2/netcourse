# NETWORKING PRACTICE CATALOGUE - DOCKER-ONLY LOCAL BUILD
Verified 2026-08-28 by direct HTTP/TCP probe, anonymous registry-token calls and `git ls-remote`.

Tags: LOCAL = runs fully offline. LOCAL-ISH = one-time pull or download, then offline forever.
REMOTE = needs someone else's infrastructure.
Host assumption: Linux + Docker. No podman, no libvirt, no vagrant, no containerlab yet.

## 1. EMULATOR RANKING FOR A DOCKER-ONLY BOX

| Platform | Tag | Pure docker? | Verdict |
|---|---|---|---|
| Kathara | LOCAL | YES, docker is the backend | Best pedagogical fit, ships a graded lab repo |
| Containerlab | LOCAL | YES for container kinds | Best tooling; libvirt only for vendor VMs |
| netlab | LOCAL | YES with `provider: clab` | Writes device config for you; libvirt only for VM kinds |
| Mininet | LOCAL | No docker needed, uses netns | Works, but dormant |
| GNS3 | REMOTE-ish | NO, wants Qt GUI + qemu/dynamips | Skip |
| EVE-NG | dead end | NO, needs KVM | Community edition EOL June 2026. Skip |
| CML, Packet Tracer, DevNet, vLabs, NVIDIA Air, Arista ATD | REMOTE | n/a | Accounts and hosted infra |

1. Kathara - https://www.kathara.org - free - terminal - middle.
   Build L2/L3 topologies from plain-text `lab.conf` plus per-node `.startup` files, run FRR and
   BIND inside nodes. Alive: 3.8.3 (2026-04-09), repo pushed 2026-08-05.
   Lands: `pip install kathara` then
   `docker pull kathara/base kathara/frr kathara/quagga kathara/sdn kathara/p4`.
   All five confirmed anonymous-pullable. Docs URL is www.kathara.org; kathara.github.io is a 404.
2. Containerlab - https://containerlab.dev - free, BSD-3 - terminal - middle.
   YAML topology, real NOS containers, wired links, deploy and destroy in seconds.
   Alive: v0.79.0 (2026-08-21), last commit 2026-08-27, 2778 stars.
   Lands: `bash -c "$(curl -sL https://get.containerlab.dev)"`. Single Go binary.
   WARNING: the quickstart's own first lab (srlceos01) needs `ceos:4.32.0F` and cannot be completed
   without an Arista account. Start with an SR Linux-only or FRR-only topology.
3. netlab - https://netlab.tools - free, MIT - terminal - middle/advanced.
   Declare intent (`module: bgp ospf vrf vxlan`), netlab generates the config, you read it and
   break it. Alive: 26.8, PyPI upload 2026-08-10, repo pushed 2026-08-27, 731 stars, Python >= 3.10.
   Lands: `python3 -m pip install networklab`. NOT `netsim-tools`, that name died in 2022.
   VirtualBox support was removed.
4. Mininet - https://mininet.org - free - terminal - middle.
   Large host and switch topologies in netns, tc link shaping, OpenFlow.
   Alive but DORMANT: last release 2.3.0 (2021-02-11), last commit 2023-09-17, 2.3.1b4 still beta.
   Lands: `apt install mininet`. Fine for namespace and SDN work, wrong tool for BGP study.

## 2. NETWORK OS IMAGES - FREELY PULLABLE OR NOT

Tested by fetching an anonymous registry token and listing tags.
ANYTHING NEEDING A LOGIN IS EFFECTIVELY REMOTE FOR THIS COURSE.

| Image | No account? | Evidence |
|---|---|---|
| `quay.io/frrouting/frr:10.7.1` | YES | public repo, 75 tags, 10.7.1 pushed 2026-08-26 |
| `ghcr.io/nokia/srlinux:latest` | YES, zero registration or licensing | anonymous token + tags list OK, 100 tags |
| `docker.io/openwrt/rootfs:x86_64-v25.12.4` | YES | 1535 tags |
| `docker.io/pierky/bird:3.1.2` (also `2.17.1`) | YES | 24 tags |
| `docker.io/kathara/frr`, `/base`, `/sdn`, `/p4`, `/quagga` | YES | tags listed |
| Arista cEOS-lab | NO - arista.com account required | REMOTE for this course |
| VyOS | NO usable image - `docker.io/vyos/vyos` stops at 1.2.x and 1.3-epa2 (circa 2020). Free LTS is subscription-only; only rolling nightly ISOs are free | LOCAL-ISH at best |
| SONiC | NO public docker repo under any tested name. `sonic-vs` is a VM image | skip on a docker-only box |
| Juniper cRPD / vJunos | NO - Juniper account, and vJunos are QEMU VMs anyway | REMOTE |
| Cisco IOL | Legal only inside CML | REMOTE |

Support containers, all anonymous-pullable and verified:
`nicolaka/netshoot`, `ghcr.io/srl-labs/network-multitool`, `zeek/zeek`, `jasonish/suricata`,
`internetsystemsconsortium/bind9`, `nlnetlabs/routinator`, `rpki/stayrtr`, `cloudflare/gortr`.

BOTTOM LINE: FRR + SR Linux + BIRD + OpenWrt + the Kathara images give a complete free routing lab
with zero vendor accounts.

## 3. STRUCTURED LAB SETS THAT RUN LOCALLY

1. BGP Labs (Pepelnjak) - https://bgplabs.net - LOCAL - free, MIT - terminal - beginner to advanced.
   54 labs from a single EBGP session to route reflectors, ORF, communities, BGP wedgies,
   link-bandwidth load balancing, AS-path surgery, IXP route server, graceful shutdown.
   Alive: repo commit 2026-03-16, tracks netlab 26.8.
   Lands: `git clone https://github.com/bgplab/bgplab.git`, then `netlab defaults --project`
   (defaults already device=frr, provider=clab), `cd basic/1-session && netlab up`,
   `netlab connect r1`, `netlab down`. Zero vendor images needed.
   NOTE: bgplabs.net returns 403 to plain curl, needs a browser User-Agent. RPKI is not covered.
2. Kathara-Labs - https://github.com/KatharaFramework/Kathara-Labs - LOCAL - free, GPL-3.
   Tutorials, main-labs (basic networking, application level, BGP/OSPF/RIP, data centre, SDN, P4),
   community-labs, EXERCISES WITH AUTOMATED CHECKING, EXAM-LABS WITH SOLUTIONS.
   Alive: pushed 2026-08-25, 160 stars.
   Lands: `git clone https://github.com/KatharaFramework/Kathara-Labs`, `kathara lstart`.
   THE AUTO-GRADER IS WHY THIS RANKS HIGH:
   `git clone https://github.com/KatharaFramework/kathara-lab-checker` (Python 3.11+) tests IP
   mapping, daemon status, routing tables, BGP peering, DNS records and reachability, and emits CSV
   or Excel reports. A self-learner otherwise has no feedback loop.
3. containerlab lab-examples - https://containerlab.dev/lab-examples/lab-examples/ - LOCAL.
   3-node and 5-stage Clos, peering lab, FRR, SR Linux, traffic generation.
   Community catalogue: https://clabs.netdevops.me and the GitHub topic `clab-topo`.
4. Learn SR Linux - https://learn.srlinux.dev - LOCAL-ISH - free - terminal - middle/advanced.
   L2 EVPN, EVPN multihoming, L3 EVPN RT5, LDP MPLS, JSON-RPC, event handlers, Ansible.
   Alive: sitemap has 171 URLs (36 tutorials).
   Lands: `docker pull ghcr.io/nokia/srlinux`, clone per-tutorial lab repos once, then offline.
   CAVEAT: /get-started/bgp/ is a placeholder. Real BGP content is inside the EVPN tutorials.
5. netlab examples - https://github.com/ipspace/netlab-examples plus `netlab/tests/integration` - LOCAL.
6. clab-bgp-frr - https://github.com/martimy/clab-bgp-frr - LOCAL - MIT, 31 stars, pushed 2026-03-26.
   Small containerlab + FRR BGP lab with a devcontainer and test scripts.
   Best starting point for a hand-built hijack lab.

## 4. PACKET ANALYSIS - THE HIGHEST-VALUE LOCAL CATEGORY

All file downloads. Fetch once, analyse forever with tshark and tcpdump over SSH.

| Set | URL | Size | Live malware? |
|---|---|---|---|
| Kurose 9E trace files | https://www-net.cs.umass.edu/wireshark-labs/wireshark-traces-9e.zip | 7.4 MB verified | no |
| Practical Packet Analysis 3E captures | https://nostarch.com/download/ppa3ecaptures_updated.zip | 94 MB verified | some, flagged |
| Chris Sanders capture repo | `git clone https://github.com/chrissanders/packets` | 77 pcapng files | YES - README warns live malware, may trip AV |
| Wireshark SampleCaptures | https://wiki.wireshark.org/SampleCaptures | hundreds of files, 60+ protocol families | a few worm captures |
| Wireshark test corpus | https://gitlab.com/wireshark/wireshark/-/tree/master/test/captures | small, comes with the git clone | no |
| malware-traffic-analysis.net | https://www.malware-traffic-analysis.net/training-exercises.html | 12.8 MB per exercise (2026-08-09 measured) | YES, deliberately |
| Unit 42 tutorial captures | `git clone https://github.com/PaloAltoNetworks/Unit42-Wireshark-tutorials` | moderate | YES |
| Netresec public pcap index | https://www.netresec.com/?page=PcapFiles | index of indexes | mixed, per source |
| HTB Sherlocks artifacts | zip download, password `hacktheblue` | 8 free at a time | YES |

MALWARE HANDLING WARNING, state it plainly to the learner:
malware-traffic-analysis.net, Unit 42, chrissanders/packets and HTB Sherlocks contain LIVE
MALICIOUS PAYLOADS. Extract only inside a container or a throwaway VM, never on the host.
MTA zips are password-protected under a new scheme documented on the site About page (no longer
plain `infected`). Never execute an extracted object. Expect AV to fire on download.

Currency check: malware-traffic-analysis.net posted 2026-08-21, newest exercise 2026-08-09.
It is the most actively maintained free pcap source in existence.

CLI-first companion: tshark.dev - https://tshark.dev - LOCAL-ISH - free, structured, terminal-only
walkthrough of the whole capture lifecycle (capture, search, format, edit, export, hunt, script).
Content stable since roughly 2019; the method does not age. Source at github.com/pocc/tshark.dev.

Local analysis stack: `docker pull zeek/zeek jasonish/suricata nicolaka/netshoot` to escalate from
packet-by-packet to log-driven analysis on the same pcaps.

packetlife.net IS DEAD. No A record at all; SOA serial 1728590438 puts the last zone change in
October 2024, domain parked at the registrar. Cheat sheets mirrored at
https://theitcave.com/cheat-sheets/, captures only via Wayback. Do not cite it.

## 5. OFFLINE EXERCISE SETS AND BUILD-IT PROJECTS

1. Kurose Wireshark labs - https://gaia.cs.umass.edu/kurose_ross/wireshark.php - LOCAL-ISH - free.
   14 labs at v9.0 (9th edition): HTTP, DNS, TCP, UDP, IP, NAT, DHCP, Ethernet+ARP, 802.11,
   5G Radio, 5G Finding/Joining, TLS. PDFs about 3 MB each, all verified downloading.
   Lands: `wget https://www-net.cs.umass.edu/wireshark-labs/wireshark-traces-9e.zip` plus per-lab PDFs.
2. Kurose socket programming assignments - https://gaia.cs.umass.edu/kurose_ross/programming.php
   LOCAL-ISH - free - terminal - middle. Nine build-it tasks: UDP pinger, SMTP client, HTTP web
   proxy, ICMP pinger, traceroute, RELIABLE DATA TRANSFER PROTOCOL.
   Better than the Wireshark half for a sysadmin.
3. Berkeley CS168 (fa26) - https://fa26.cs168.io - LOCAL-ISH - free - terminal - middle.
   Write traceroute from scratch in Python 3.11, then routing, then transport. Starter zip
   downloads publicly. Free textbook at https://textbook.cs168.io.
   The most current public course found.
4. Stanford CS144 / Minnow - https://cs144.github.io - LOCAL-ISH - free - terminal - middle/advanced.
   Eight checkpoints building byte-stream reassembly, TCP receiver, TCP sender, ARP and network
   interface, IP router. C++23. Handouts check0.pdf through check7.pdf all public.
   BLOCKER, verified twice: `github.com/cs144/minnow` and `CS144/sponge` both return 404.
   Lands via a community mirror: `git clone https://github.com/flukehn/minnow` or
   `https://github.com/knoci/CS144-Minnow`. Mirror README asks that solutions not be posted publicly.
5. Beej's Guide to Network Programming - https://beej.us/guide/bgnet/ - LOCAL-ISH - free.
   No exercises, but complete runnable IPv4 and IPv6 C programs (getaddrinfo, poll, select).
   v3.3.2, dated 2026-04-18, the freshest single item in this catalogue.
   Companion concepts volume: https://beej.us/guide/bgnet0/
6. Implement DNS in a Weekend - https://implement-dns.wizardzines.com - LOCAL-ISH - free - middle.
   Build a recursive resolver in about 200 lines of Python, parsing the binary wire format by hand
   including name-compression pointers. Three parts plus bonus exercises, downloadable notebook.
7. xdp-tutorial - LOCAL - free - terminal - advanced.
   Assignment-based XDP and eBPF with a per-lesson test environment.
   Lands: `git clone https://github.com/xdp-project/xdp-tutorial`. Last commit 2026-05-08.
8. Baturin iproute2 guide - https://baturin.org/docs/iproute2/ - LOCAL-ISH - free - middle/advanced.
   Organised by task, not by man page: VLAN and QinQ, bonding, tunnels, policy routing, VRF,
   VXLAN and GENEVE. Last modified 2025-09-17, kernel notes to 6.10. Save the page.
9. Traffic Control HOWTO https://tldp.org/HOWTO/Traffic-Control-HOWTO/ and tc-netem(8)
   https://man7.org/linux/man-pages/man8/tc-netem.8.html - LOCAL - build a WAN simulator between
   two namespaces. LARTC (https://lartc.org) is alive but frozen at 2012; its CBQ chapters are
   obsolete, HTB and policy routing still hold.
   Modern layer: https://www.bufferbloat.net/projects/codel/wiki/ for fq_codel and CAKE.

## 6. BOOKS FOR THE MIDDLE STAGE

- Networking for System Administrators, 2nd ed (Michael W Lucas), https://mwl.io/nonfiction/networking
  paid, DRM-free, PUBLISHED DECEMBER 2025. The most current book here and written for sysadmins
  rather than network engineers. START HERE.
- Systems Performance, 2nd ed (Gregg) - paid - Chapter 10 "Network", pp. 499-577, with real
  exercises at 10.9 and answers in Appendix D. Sections 10.6 observability (ss, nstat, tcplife,
  tcpretrans), 10.7 experimentation, 10.8 tuning. One of only three books here with checkable
  exercises.
- Cloud Native Data Center Networking (Dinesh Dutt) - paid - REAL LABS:
  `git clone https://github.com/ddutt/cloud-native-data-center-networking` gives OSPF and BGP Clos
  and EVPN-VXLAN environments. Uses Vagrant, so on a docker-only box read the configs and rebuild
  the topologies in containerlab.
- BGP in the Data Center (Dutt) - free but gated behind an NVIDIA form -
  labs at https://github.com/oreillymedia/bgp_in_the_data_center.
- Practical Packet Analysis, 3rd ed (Sanders) - $49.99 print+ebook, $39.99 ebook, Chapter 4 free.
  April 2017, Wireshark 2.x era, method unchanged, and the 94 MB capture set is free.
  No 4th edition exists.
- Bulletproof TLS and PKI, 2nd ed (Ristic) - the free OPENSSL COOKBOOK
  (https://www.feistyduck.com/books/openssl-cookbook/) is literally its "Testing with OpenSSL"
  chapter, a complete s_client recipe set. Biggest gap-filler on this list.
- Routing TCP/IP Vol II (Doyle), ISBN 9781587054709, 2016 - real Configuration and Troubleshooting
  Exercises with answers. Buy Vol II, not Vol I (2005).
  URL TRAP: an ISBN ending 9781578700899 is the 2001 first edition.
- Free full texts: Computer Networks: A Systems Approach https://book.systemsapproach.org
  (7E draft at https://7e.systemsapproach.org). NOTE there are no official companion labs;
  systemsapproach.org/labs/ is a 404.
  High Performance Browser Networking https://hpbn.co - excellent chapters 1-4, but it stops at
  HTTP/2, no QUIC, no HTTP/3.
- DO NOT LIST: Linux Network Administrator's Guide (2000, teaches ifconfig and ipchains),
  Understanding Linux Network Internals (2005, kernel 2.6, no eBPF/XDP/netns),
  The TCP/IP Guide (content frozen 2005, site serves no TLS at all).
  Network Warrior (2011) is reference-only: read the switching and troubleshooting half,
  skip ATM, Frame Relay and ISDN.

## 7. REMOTE, NON-BGP - WITH LOCAL SUBSTITUTES

- Protohackers - https://protohackers.com - REMOTE grader, LOCAL work - free - terminal - middle.
  12 problems (0 through 11) verified. Problem 7 "Line Reversal" makes you implement a reliable
  ordered byte stream over UDP, which is building TCP by hand. You write and host the server; only
  the test harness is remote. Highest-value item on this axis if you allow one exception.
- OverTheWire Bandit - REMOTE (SSH bandit.labs.overthewire.org:2220, verified open) - free.
  Networking content is LEVELS 14-17: netcat, openssl s_client, telnet, nmap port-range scanning.
  LOCAL SUBSTITUTE: trivially reproduced with `nc -l`, `openssl s_server` and nmap against your own
  containers. Vortex level 0 (read 4 unsigned ints, sum, reply in network byte order) is a good
  socket exercise.
- Hurricane Electric IPv6 Certification - https://ipv6.he.net/certification/ - REMOTE, free, alive,
  7 levels Newbie to Sage. Forces you to run real IPv6 web, mail, DNS and glue.
  LOCAL SUBSTITUTE: a dual-stack ULA topology in Kathara with internetsystemsconsortium/bind9 for
  forward and reverse zones. Teaches addressing and DNS; cannot teach real 6in4 or registrar glue.
- Mess With DNS https://messwithdns.net - REMOTE, free, a consequence-free DNS sandbox with live
  request view. LOCAL SUBSTITUTE: BIND9 containers as root, TLD and authoritative, driven with
  `dig +trace`.
- iximiuz Labs - free tier is 1 playground, 1 hour per day, 2 CPU / 4 GB, ephemeral disks; paid from
  $5.40/mo annual. Networking challenges skew Kubernetes and SSH-bastion, not routing.
  Free blog version needs no account: https://iximiuz.com/en/posts/container-networking-is-simple/
- TryHackMe / HTB Academy / CyberDefenders / Killercoda - REMOTE, scenario content not downloadable.
  EXCEPTIONS: HTB Sherlocks and BTLO free challenges ship downloadable artifact zips, so their
  content is LOCAL-ISH even though the platform is remote.
- SadServers https://sadservers.com/scenarios - REMOTE, free to try, no signup. Closest thing to
  graded Linux network troubleshooting: port-knocking, DNAT a service to port 80, port audit
  without net tools. Footer updated 2026-08-26.
- Subnetting drills - https://subnetipv4.com (free, generates random CIDR problems for Network ID,
  first/last host, broadcast, next network), https://subnettingpractice.com, https://cidr.xyz.
  LOCAL SUBSTITUTE: `ipcalc` or `sipcalc` plus a 10-line shell loop generating random prefixes.
- ipv4.games - alive but neglected: TLS cert expired 2026-06-09, reachable over plain HTTP only.
- scanme.nmap.org - alive, HTTP only, the one legal public scan target.
  LOCAL SUBSTITUTE: scan your own containers.

## 8. DEAD, MOVED OR FROZEN - KEEP OUT OF THE COURSE

- packetlife.net - no DNS record at all. DEAD.
- Play with Docker - deprecation notice, unavailable from 2026-03-01. DEAD.
- Katacoda - closed 2022-06-15. Replacement is Killercoda.
- EVE-NG Community - End of Support and End of Life June 2026. Free Pro tier is node-crippled.
- Netkit / netkit-ng / Netkit-JH - netkit.org says "no longer supported, try Kathara";
  netkit-ng archived 2021; Netkit-JH untouched since 2023.
- NRE Labs / Antidote - shut down December 2021. docker-topo - archived 2023-05-20.
- Cumulus VX standalone image - discontinued. NVIDIA Air now redirects to dsx-air.nvidia.com;
  developer.nvidia.com/air is a 404.
- picoCTF - migrated to https://cylabacademy.org on 2026-05-08; picoctf.com does not resolve.
  Also has no networking category.
- VulnHub - site works, newest machine 2022-07-11. Frozen archive.
- cs144/minnow and CS144/sponge - both private or removed. Use a fork.
- unpbook.com, practicalpacketanalysis.com, packettotal.com, DFIR.Science (frozen 2022),
  Magnet Weekly CTF, grasshopper.app - all dead.
- beta.computer-networking.info, 4ed.computer-networking.info, inginious.org - DNS resolves,
  TCP 443 fails. Use the GitHub org `cnp3`.
- Alive but frozen, usable if you say so: Mininet, BIRD, linux-ip.net, LARTC, tshark.dev.
- Free Isovalent "Learning eBPF" download is withdrawn post-acquisition.
  Isovalent was bought by CISCO, not NVIDIA.
- Georgia Tech CS6250 is NOT on edX. No free audit path exists.

## 9. TOP 8 FOR THE MIDDLE STAGE, LOCAL-ONLY, RANKED

1. BGP Labs on netlab + containerlab + FRR - 54 graded labs, zero vendor accounts, one git clone.
2. malware-traffic-analysis.net exercises + tshark - the only free pcap source still shipping new
   material weekly with published answers, and it is pure file download.
3. Kathara-Labs with kathara-lab-checker - the only lab set here that AUTO-GRADES.
4. Kurose 9E Wireshark labs + socket assignments - 14 dissection labs and 9 build-it tasks, offline.
5. Practical Packet Analysis 3E capture set (94 MB) + tshark.dev - a structured terminal-first path
   through 77+ real captures, book optional.
6. Local FRR/BIRD BGP mesh with a static-VRP stayrtr RPKI cache - the honest local stand-in for DN42.
7. Berkeley CS168 fa26 projects - public handouts AND downloadable starter code; writing traceroute
   yourself fixes ICMP understanding permanently.
8. Beej's Guide (v3.3.2, 2026-04) + Implement DNS in a Weekend - two short build-it projects.

Runner-up if one remote exception is allowed: Protohackers, problems 0 through 7.

## 10. THE 10 THINGS A LEARNER PRACTICES LOCALLY WITH DOCKER

1. EBGP session and policy - `git clone https://github.com/bgplab/bgplab.git && cd basic/1-session
   && netlab up`, FRR containers via containerlab.
2. IBGP, route reflectors, communities, AS-path - same repo, `ibgp/` and `policy/` directories.
3. RPKI route origin validation - `docker run rpki/stayrtr` serving a trimmed static VRP JSON, FRR
   as the RTR client, then announce an invalid ROA and watch it drop.
   Snapshot source: https://console.rpki-client.org/vrps.json (103 MB, fetch once, trim).
   Verify your FRR build has the module with `vtysh -c 'show rpki cache-connection'`; if absent,
   use `nlnetlabs/routinator` with a BIRD node instead.
4. OSPF, IS-IS, DNS and data-centre routing with automatic grading -
   `git clone https://github.com/KatharaFramework/Kathara-Labs`, `kathara lstart`,
   score with kathara-lab-checker.
5. EVPN-VXLAN leaf-spine - `docker pull ghcr.io/nokia/srlinux`, then a containerlab Clos topology.
6. Edge routing, NAT and firewalling - `docker pull openwrt/rootfs:x86_64-v25.12.4` as the CPE
   against an FRR upstream AS.
7. Container and namespace plumbing from scratch - no image needed: `ip netns add`,
   `ip link add veth0 type veth peer name ceth0`, `ip link add br0 type bridge`,
   masquerade rule, then diff against what `docker network` produced.
8. WAN impairment and congestion behaviour - two namespaces joined by veth,
   `tc qdisc add dev veth0 root netem delay 100ms 20ms loss 0.3% reorder 25% 50% rate 1mbit`,
   measure with iperf3, re-test under fq_codel.
9. Packet dissection at protocol depth - unzip the Kurose 9E traces and the PPA3 set, then
   `tshark -r tcp.pcap -q -z conv,tcp` and `-Y 'tcp.analysis.retransmission'`; escalate to the MTA
   exercises inside a throwaway container.
10. DNS authority, resolution and DNSSEC - `docker run internetsystemsconsortium/bind9` as root,
    TLD and authoritative servers in one Kathara topology, drive with `dig +trace`, then break a
    signature and watch validation fail.

## CAVEATS FOR COURSE DESIGN

A purely local build cannot deliver scale or other people's mistakes: a local FRR mesh teaches BGP
mechanics perfectly and DFZ reality not at all. Budget an optional Phase 2 for DN42 or RouteViews
if the learner ever wants it.

The 2026 free-tier landscape moved hard against hosted labs while vendor free tiers improved, which
makes the local-only constraint look less like a restriction and more like the durable choice.
