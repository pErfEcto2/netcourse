# ADDENDUM: BGP / MEASUREMENT / CERTIFICATION PRACTICE (verified 2026-08-28)

NOTE ON SCOPE: most of this section is REMOTE (needs internet or an account). The course spine is
local+docker only. Keep this file as the optional appendix and as a source of ideas to reproduce
locally. Local substitutes are called out inline.

## REAL-INTERNET BGP PRACTICE (mostly REMOTE)

1. DN42 - https://dn42.dev - Free - terminal-only - middle/advanced.
   Get a real ASN, register it in a whois registry via a PGP/SSH-signed git commit, build WireGuard
   tunnels to strangers, run eBGP in bird2, take a ~2700-route table with RPKI origin validation.
   Measured live: registry has 2712 aut-num, 2399 mntner, 2779 inetnum, 2669 route6. The bird2 ROA
   file https://dn42.burble.com/roa/dn42_roa_bird2_4.conf was regenerated 2026-08-27 with 2711 routes.
   ASN range 4242420000-4242423999. Free-space finder https://explorer.burble.com/free#/asn
   IPv4 from 172.20.0.0/14 (a /27 is typical). IPv6 a random /48 from fd00::/8.
   Peers via https://peerfinder.dn42.dev
   GOTCHA: git.dn42.dev runs Gitea 1.27.2 with anonymous browsing disabled. Register first.
   Zero-commitment preview: `telnet sandbox.freertr.org` opens a freeRtr CLI with a dn42 banner and
   a full feed. Verified live. Port 22 filtered.
   LOCAL SUBSTITUTE: FRR or BIRD containers peering with each other over veth, plus a local RPKI
   validator against a static VRP file.

2. RouteViews telnet route servers - `telnet route-views.routeviews.org`, login `rviews` - free.
   `show ip bgp <prefix>` against a real full table, read competing AS_PATHs.
   Verified by raw socket: OPEN = route-views, route-views2, 4, 5, 6, .linx, .eqix, .sydney, .sg,
   .wide, .isc, 2.saopaulo, .napafrica, .perth. DEAD/filtered = route-views3, .amsix, .chile,
   .saopaulo, .oregon-ix.net. Port 22 closed, telnet only.

3. HE route server - `telnet route-server.he.net`, password `rviews` - free.
   AS6939 full table, AS_PATH regexp practice. TCP/23 open, and unlike RouteViews TCP/22 is open too.

4. bgp.tools - https://bgp.tools - freemium - unusually terminal-friendly.
   `whois -h bgp.tools "as13335"` returns a pipe-delimited row. Bulk mode works: send `begin`, then
   addresses, then `end`. Free bulk exports: /table.txt, /table.jsonl, /asns.csv, /tags.txt.
   Paid tier is monitoring only: free for a personal ASN, then GBP 25 / 200 / 500+ per month.
   HOUSE RULE: send a real User-Agent, never scrape the HTML, or you are banned without notice.

5. RIPEstat Data API - https://stat.ripe.net - free, no account, no key.
   Script every BGP question you would otherwise click. Verified at build v0.11.9-2026.08.25.
   Working endpoints: as-overview, announced-prefixes, bgp-state, routing-status, rpki-validation
   (AS13335 + 1.1.1.0/24 returned "valid", validator routinator), looking-glass (193.0.0.0/21
   returned 23 RRCs). That last one is a terminal looking glass with no account.

6. RIS Live - https://ris-live.ripe.net - free, NO AUTHENTICATION AT ALL.
   Consume the global BGP update firehose, write your own hijack or leak detector.
   Verified: `curl -s "https://ris-live.ripe.net/v1/stream/?format=json"` returned live ris_message
   JSON within a second, real 9-hop AS_PATH with communities.

7. RIS MRT archive - https://data.ris.ripe.net/rrcXX/ and RouteViews archive
   https://archive.routeviews.org - free. Reconstruct routing history offline.
   Verified rrc00, 01, 03, 10, 14, 21, 24-27 all 200.
   route-views2/bgpdata/2026.08/RIBS/rib.20260827.2200.bz2 is 200.
   GOTCHA: bare https://data.ris.ripe.net/ now 301s to the docs; per-collector dirs are unchanged.
   THIS ONE IS LOCAL-ISH: download an MRT dump once, analyse it offline forever.

8. RIPE Atlas - https://atlas.ripe.net - free - `pip install ripe.atlas.tools` (3.4.0, 2026-06-03).
   Live counts pulled anonymously: 14,631 connected probes, 1,785 anchors.
   READING IS FULLY ANONYMOUS. All built-in measurements (msm 1000-4999) and well-known
   measurements are readable with no key. That alone is a large practice surface.
   CREATING measurements needs credits; credits come only from hosting a probe or anchor,
   sponsoring, RIPE membership or a transfer. No starting allowance for a probe-less account.
   Practical route: run a software probe on a VPS. Free, instant, no hardware, no waiting list.
   Binaries for RHEL 8/9/10 and Debian bullseye/bookworm/trixie, release tag 5130 dated 2026-08-12.
   Rates: 15 credits per connected minute (~21,600/day), ping costs 3/result, traceroute 30.

9. NLNOG RING - https://ring.nlnog.net - free but GATED. 739 nodes, 726 active, 59 countries,
   551 ASNs, 537 participant orgs. You must run a real AS with your own prefixes and donate a node.
   NOT OPEN to a solo learner. Use the public looking glass instead: https://lg.ring.nlnog.net
   161 IPv4 / 164 IPv6 peers, 154.7M IPv4 prefixes, no account.

10. Looking glasses, verified individually.
    ALIVE: lg.he.net, https://lg.twelve99.net (Arelion AS1299), https://lg.telia.net (eyeball ASNs,
    a useful contrast), lg.ring.nlnog.net, https://lg.routeviews.org/lg/ (bgp, bgp regexp, rpki
    queries, no login), Cogent, Lumen, https://www.gin.ntt.net/looking-glass-landing/,
    https://lg.as6453.net, https://lg.geant.org
    DEAD: bgp4.as (no NS delegated), lg.arelion.com, lg.gin.ntt.net, lg.telstraglobal.net,
    lg.tata.com, lookingglass.telia.net (resolves, ports closed).
    FROZEN: traceroute.org, HTTP only, Last-Modified 2020-09-17, many targets stale.

11. bgpview.io is DEAD. Shut down 26 November 2025, NXDOMAIN, Wayback's last snapshot 2025-11-25.
    Do not cite it. The WHOIS record still shows registration to 2029, so a WHOIS check alone will
    mislead you. Replacement with a free anonymous tier: https://api.ipctl.io/v1/asn/13335
    1000 credits/day, no signup.

## RPKI AND ROUTING SECURITY (largely LOCAL - good for the course)

- Routinator https://github.com/NLnetLabs/routinator - free, terminal, middle.
  Run your own validator, export VRPs, feed RTR into FRR/BIRD. v0.15.2 (2026-06-08), repo pushed
  2026-08-27. Public instance https://routinator.nlnetlabs.nl reports 763,868 IPv4 VRPs and
  2,800 ASPAs as of 2026-08-27. NOTE routinator.do.nlnetlabs.nl is NXDOMAIN.
  RUNS LOCALLY IN DOCKER. Good course material.
- Krill https://github.com/NLnetLabs/krill - free, terminal, advanced. Run your own RPKI CA,
  issue and revoke ROAs, delegate to children. v0.16.0.
  Public testbed at https://testbed.krill.cloud lets anyone register a CA and claim any resources.
  Best free way to see ROA issuance from the CA side. Krill itself runs locally in docker.
- rpki-client 9.9 (released 2026-08-22), CLI-only, ISC licence.
  CORRECT REPO is rpki-client/rpki-client-portable. rpki-client/rpki-client is a 404.
- isbgpsafeyet.com - free, beginner, alive and maintained (newest changelog entry 2026-02-03).
  Does your ISP drop RPKI-invalids, plus a 300+ operator table.
- NIST RPKI Monitor https://rpki-monitor.antd.nist.gov - alive (v2.0, all sub-pages 200), BUT its
  newest data point is 2026-08-01, about 27 days stale, and the newest announcement is from 2021.
  Cross-check against a live Routinator.
- MANRS training - free, and commonly mis-linked. It did NOT move to the GCA platform; GCA's
  catalogue has no routing course. The 2026 cohort is on the Internet Society platform:
  https://learning.internetsociety.org/learn/lp/1736/ - six modules, self-paced, guest
  registration, EN/FR/ES.
- ARTEMIS is effectively dead: newest commit 2023-05-05, last release 2022-11-24,
  bgpartemis.org returns HTTP 521. BGPalerter is alive but slow: v2.0.1 from 2025-08-07 on main.
- NO maintained turnkey BGP hijack simulator exists in 2026. BUILD IT: three ASes in containerlab
  or Kathara with FRR, attacker originates a more-specific, add FRR's RTR client pointed at a local
  Routinator, watch the invalid get rejected. THIS IS A GOOD LOCAL DOCKER LAB.

## BGP LABS - EXACT SCOPE (LOCAL, docker via containerlab/netlab)

bgplabs.net is the strongest free structured BGP lab set in existence. The sitemap gives the real
count: 54 lab pages, not the "two dozen" its own Upcoming page still claims.
Breakdown: basic 14, policy 14, challenge 10, session 9, lb 4, ibgp 3.

Coverage by slug:
- sessions: 1-session, 2-multihomed, 3-originate, 4-ipv6, 5-redistribute, e-ebgp-multihop,
  8-passive, 9-dynamic
- protection: 6-protect (MD5+GTSM), 9-ao (TCP-AO), b-max-prefix
- IBGP: 1-edge, 2-transit, 3-rr, 6-templates, 7-policy
- AS-path knobs: allowas_in, asoverride, localas, removeprivate
- IXP route server
- policy: 1-weights through f-orf, including communities and e-wedgies
- load balancing: ebgp, dmz-bw, ibgp, add-path
- challenges: graceful-shutdown, block-fat-fingers, merge-as, reduce-fib, mpls-core

KNOWN GAP: RPKI is not covered. Zero hits for rpki, origin validation or ROV across the site;
it appears only on the Upcoming page as a future idea. Fill it with Routinator yourself.

Siblings, all live: https://isis.bgplabs.net, https://ipspace.github.io/dc-labs/,
https://ipspace.github.io/cloud-labs/, https://ipspace.github.io/netops-labs/

NOTE: ipSpace.net paid subscriptions NO LONGER EXIST ("you can no longer buy ipSpace.net
subscriptions" since 2023-12-31), and there is no free standalone BGP webinar.
https://www.ipspace.net/BGP returns 403.

## CERTIFICATION MATERIAL AS PRACTICE

- Cisco CML-Free - https://developer.cisco.com/docs/modeling-labs/cml-free/
  FREE, nothing to buy, no licence subscription. Terminal-friendly: SSH, console, `virl2-client`
  Python API, full REST, pyATS/Ansible/Terraform. Middle/advanced.
  5 nodes, and unmanaged switches plus external connectors do NOT count against the limit.
  Bundled images include IOL, IOL-L2 and ASAv, supplied by Cisco.
  THIS SETTLES THE IOL LEGALITY QUESTION: IOL/IOU binaries circulating with keygens are
  unauthorised, but CML-Free gives you legal IOL at zero cost.
  Paid tiers: Personal 20 nodes $199, Personal Plus 40 nodes $349.
  CAVEAT: Personal is sold "via CLN Store only" and the CLN Store is currently offline.
  RUNS LOCALLY (it is a VM you host). Not docker, but local.
- Cisco DevNet Sandbox - https://developer.cisco.com/site/sandbox/ - FREE
  ("Nothing! The DevNet Sandbox is currently free.")
  Verified by raw TCP probe: sandbox-iosxe-latest-1.cisco.com:22 open (banner SSH-2.0-Cisco-1.25),
  sandbox-iosxr-1:22 open, sbx-nxos-mgmt:22 open, sandboxdnac:443 open.
  SSH straight into live IOS XE, NX-OS and IOS XR with zero setup. Always-on sandboxes need no VPN;
  reservations give full admin for up to 7 days. Linux users supported via openconnect.
  REMOTE, but the best free real-gear resource on the list.
- Juniper vLabs - https://jlabs.juniper.net/vlabs/ - free, open to anyone with a Juniper account.
  Two terminal paths: browser SSH, and direct SSH from your own client after running the
  "Add Allowed Network Prefixes" blueprint with your public IPv4 (IPv4 only).
  Real Junos on vMX, vSRX, Apstra, SRv6, BGP CT topologies. Default session 3 hours, extendable
  (that figure comes from a 2021 guide, so verify). REMOTE.
- vJunos-router / -switch / -Evolved - FREE, NO TIME LIMIT, "available at no cost for
  non-production test environments only". All four download URLs verified 200.
  containerlab kinds `juniper_vjunosrouter`, `-switch`, `-evolved`. Boot 5-10 min per node. LOCAL.
- Juniper Day One books - direct PDF links return 200 WITH NO LOGIN (verified
  junos-beginners-guide.pdf, ExploreJunosCLI_2ndEd.pdf, JunosForIOSEngineers.zip).
  Library looks frozen at August 2023.
  PLAN AROUND THIS: learningportal.juniper.net is now titled "HPE Networking Training Portal",
  with a migration in Oct-Nov 2026 and a CertMetrics migration on 15 Sep 2026.
  JNCIA-Junos is now JN0-106, not JN0-105.
- Jeremy's IT Lab - free on YouTube and COMPLETE: "Free CCNA v1.1 200-301 | Complete Course 2026",
  126 videos; ENCOR v1.1 350-401, 71 videos; Packet Tracer labs playlist, 76 videos.
  Lab files and Anki decks free via https://sendfox.com/jeremysitlab
  Ad-free Teachable copy is $69. No official GitHub.
  CCNA 200-301 v2.0 was announced 2026-05-20 but does NOT go live until February 2027,
  so v1.1 is correct for a 2026 plan.
- Professor Messer Network+ - free, 87 videos, 12h55m, N10-009 (N10-010 does not exist).
  Paid extras $30-$119. CompTIA's own CertMaster Labs is $189.
- LPIC-2 is the best syllabus in this section for a Linux-centric course.
  Current version 4.5, exams 201-450 and 202-450 (201-500/202-500 do not exist).
  Networking objectives by weight: Networking Configuration 11, DNS 8, HTTP Services 11,
  File Sharing 8, Network Client Management 11, E-Mail 8, System Security 14.
  That is 71 of ~120 total weight, roughly 60 percent networking and network services.
  Free companion text: https://lpic2book.github.io/src/ tracking objectives revision 4.5.0.
  LPI's own free learning materials do NOT cover LPIC-2 at all (the 201-450 path is a 404).
- RHCSA EX200 is now RHEL 10. Two corrections: nmcli is NOT named in the objectives (Red Hat words
  them tool-neutrally), and network teaming/bonding is NOT in the objective list at all, so do not
  budget study time for it. The networking objectives are IPv4/IPv6 addressing, hostname
  resolution, services at boot, and firewalld/firewall-cmd.
  RHCE EX294 has almost no networking content. Red Hat Developer Subscription is still 16 systems, free.
- LFCS is the most networking-weighted Linux cert here: Networking 25 percent.
  $445 exam-only in 2026, performance-based CLI. Distro selection was removed in 2026.
  LFCE was RETIRED 2022-05-01 with no one-for-one replacement.
  The Linux Foundation has NO free general TCP/IP or routing course; of 34 free courses only
  LFS101 ch.14, LFS146 (Cilium/eBPF) and LFS114 (free5GC) are networking-relevant.

## MYTH CORRECTIONS (verified)

- Nokia SRA/NRS training is NOT free. networkdeveloper.nokia.com is NXDOMAIN, and My SR Learning
  Labs is EUR 100/175/250 for 30/90/150 hours.
- Arista ACE levels 1-7 NO LONGER EXIST (rebuilt as Associate/Specialist/Professional/Expert,
  tracks $495-$1995, All-Access $4995/yr). Free tier is video Channels plus a limited Test Drive.
- NVIDIA Air is NO LONGER FREE. air.nvidia.com 301s to dsx-air.nvidia.com, billing is per compute
  hour, and the trial needs NGC org ownership plus a business email (gmail.com explicitly rejected).
- MikroTik MTCNA requires mandatory class attendance. You cannot self-study and sit it.
- MikroTik CHR free licence IS the genuinely free MikroTik path: free indefinitely, capped at
  1 Mbps upload per interface, which is irrelevant for config practice. Full RouterOS CLI over SSH,
  v7.21.5, images for RAW/VDI/OVA/VMDK/VHDX. containerlab kind `mikrotik_ros`.
- packetlife.net is GENUINELY GONE. No A record since roughly Oct 2024.
- Play with Docker shut down. EVE-NG Community EOL June 2026. picoCTF migrated.
  TryHackMe Wireshark rooms went premium.

## CORRECTED TOP 8 FOR THE MIDDLE STAGE (agent ranking, mixed local/remote)

1. BGP Labs on netlab + containerlab + FRR - https://bgplabs.net - 54 graded labs, zero vendor
   accounts, one `git clone`. Densest free protocol curriculum at this level. LOCAL.
2. DN42 - the only place a solo learner does real BGP with real strangers and real consequences,
   pure bird2/WireGuard/git over SSH. 2712 registered ASes says it is not a toy. REMOTE.
3. malware-traffic-analysis.net exercises - the only free pcap source still shipping new material
   weekly with published answers, newest exercise 2026-08-09. Plain file download, analyse with
   tshark. LOCAL-ISH (download once).
4. Cisco DevNet Sandbox + CML-Free - free legal IOL on your own box for 5 nodes, plus SSH into live
   IOS XE/XR/NX-OS with no VPN and no payment. Closes the "I have never touched vendor CLI" gap.
5. Kathara-Labs with kathara-lab-checker - the only lab set here that AUTO-GRADES you, which is
   exactly what a self-learner without a teacher lacks. Includes 8 BGP labs and past exam labs with
   solutions. LOCAL, docker-based.
6. The terminal BGP observation stack - `whois -h bgp.tools`, RIPEstat curl calls, the RIS Live
   firehose, RouteViews and HE telnet route servers, anonymous RIPE Atlas reads. All free, all
   scriptable, none need an account. Cheapest possible daily-practice habit. REMOTE.
7. Kurose 9E Wireshark labs + socket programming assignments - 14 dissection labs and 9 build-it
   tasks (reliable data transfer, HTTP proxy, traceroute), free, offline, pitched exactly one notch
   above beginner. LOCAL.
8. Local RPKI: Routinator + FRR RTR + a three-AS hijack - fills the one hole bgplabs.net leaves.
   Route origin validation is the single most employable BGP skill a sysadmin can pick up this year.
   Then Krill on testbed.krill.cloud for the CA side. LOCAL.

Runner-up: Protohackers (12 problems). Problem 7 makes the learner rebuild TCP's reliability layer
over UDP; nothing else matches it for insight per hour. LOCAL.

## CLOSING TREND NOTE

The 2026 free-tier landscape moved sharply AGAINST hosted labs (Play with Docker shut down,
EVE-NG Community EOL June 2026, picoCTF migrated, NVIDIA Air went paid, TryHackMe Wireshark rooms
went premium) while VENDOR free tiers got better (CML-Free with legal IOL, DevNet Sandbox, vJunos,
SR Linux with no registration at all).
Bias the course toward self-hosted plus vendor free tiers, not toward third-party lab platforms.
