# NETWORK SERVICES + SECURITY: TOPIC MAP

Legend: `[tier | lab]` - tier A = entry-middle (make it work), B = middle (design + failure modes), C = advanced (scale, internals, adversarial). lab y = doable on one Linux box or with containers/netns.

## 2026 CURRENCY NOTES (checked, affects tool choice in course)

- ISC DHCP is EOL since 2022 (final 4.4.3-P1). Teach Kea as default, dnsmasq for small/edge. Keama is the migration tool. Do not teach `dhcpd.conf` as the primary path.
- nftables is the default backend on every major distro (Debian 11+, RHEL 9+, Ubuntu 22.04+). `iptables-nft` deprecated in RHEL 9. Teach native nft syntax; teach iptables only as legacy-reading skill.
- Cilium overtook Calico and Flannel as most-used CNI in production (CNCF 2025 survey), and is the default advanced dataplane on GKE (Dataplane V2) and AKS. eBPF kube-proxy replacement is mainstream, not exotic.
- ingress-nginx is retired (best-effort ended March 2026, archived read-only). Teach Gateway API as the primary ingress model; `ingress2gateway` for migration. Ingress API still exists but is frozen.
- TLS cert lifetime: 398 -> 200 days from March 2026, 100 days in 2027, 47 days in 2029 (CA/B ballot SC-081v3). Manual renewal is now a design defect. ACME automation is a core sysadmin skill.
- CrowdSec is the recommended default on new public-facing boxes; fail2ban still valid on inherited hosts. Teach both plus a decision framework.
- step-ca is the fastest internal ACME CA (single Go binary). easy-rsa/openssl stays as the "understand what a CA does" exercise.
- Suricata 8.0 adds JA4 fingerprinting, Rust parsers, DPDK/AF_XDP capture. Encrypted-traffic detection via TLS metadata, not payload.
- Service mesh 2026: Istio ambient (ztunnel + waypoint) is GA and the recommended new-cluster model; sidecars are legacy. Cilium mesh is the eBPF-native alternative.
- Mesh VPN: WireGuard is the data plane everywhere. Control plane choice = Tailscale (SaaS) / Headscale (self-host, official clients) / NetBird (self-host, own clients + OIDC). strongSwan/IPsec still needed for vendor interop; OpenVPN is legacy-maintenance.
- RPKI: about 67 percent of announced prefixes have a ROA, but only about 12 percent of ASes do full ROV. Teach ROA creation and validator operation as separate skills.

## 1. DNS AS A SERVICE

1. `[A|y]` Authoritative vs recursive roles - run an auth-only server for your zone and a separate validating resolver; fix a box accidentally acting as an open resolver.
2. `[A|y]` Zone file anatomy and SOA fields - write a zone by hand; fix serial-not-bumped, missing trailing dot, refresh/retry/expire/negative-TTL wrong.
3. `[B|y]` TTL strategy - plan a migration: lower TTL before the cutover, raise after; fix "the change is not propagating" (which is never propagation, it is caching).
4. `[B|y]` Delegation and glue records - delegate a subzone, add glue; fix lame delegation and NS-set mismatch between parent and child.
5. `[A|y]` Server selection matrix - BIND vs Knot vs PowerDNS vs NSD (auth); Unbound vs PowerDNS Recursor vs dnsmasq (recursive) vs CoreDNS (programmable/k8s).
6. `[B|y]` PowerDNS with SQL backend + HTTP API - create records via API from a script; fix API auth and backend replication drift.
7. `[B|y]` Split horizon / views - serve internal RFC1918 answers inside and public answers outside from one name; fix leakage of internal names.
8. `[C|y]` DNSSEC signing - sign a zone, publish DS at the parent, roll ZSK and KSK; fix SERVFAIL from expired signatures or a broken chain of trust.
9. `[B|y]` Encrypted DNS transport - offer DoT/DoH (and DoQ), forward upstream over DoT; understand DDR/DNR discovery and why clients bypass your resolver.
10. `[C|y]` Anycast DNS - announce one resolver IP from multiple nodes via BGP/ECMP, drain a node safely; fix asymmetric-path and TCP-fallback issues.
11. `[B|y]` Rate limiting and abuse control - RRL, ACLs, allow-query/allow-recursion; stop your server being an amplification reflector.
12. `[A|y]` DNS troubleshooting toolkit - `dig +trace`, `+norec`, `delv`, `dnsviz`, `kdig`, tcpdump on 53/853; localise a break to auth, resolver, cache or client stub.

## 2. DHCP AND ADDRESS ASSIGNMENT

13. `[A|y]` DORA and lease lifecycle - read a full DORA in tcpdump; fix "client gets 169.254 / no address" and lease-time thrash.
14. `[A|y]` Kea architecture - kea-dhcp4 with a lease database, hooks, control agent REST API; fix JSON config and socket permission errors.
15. `[A|y]` dnsmasq combined DHCP/DNS/TFTP - stand up a small-site all-in-one; know when it stops being appropriate (scale, HA, auditing).
16. `[B|y]` Relay agents and option 82 - relay across subnets, classify clients by circuit-id/remote-id; fix giaddr-based subnet selection.
17. `[B|y]` PXE / iPXE / UEFI HTTP boot - chainload iPXE, serve boot files, match architecture with client classes; fix PXE-E32 TFTP timeout and BIOS-vs-UEFI path mismatch.
18. `[B|y]` DHCPv6 vs SLAAC - drive addressing with RA flags (M/O), run stateful DHCPv6 and prefix delegation; fix "host has an address but no DNS server".
19. `[B|y]` Kea HA (hot-standby and load-balancing) - build a pair, fail one over, resync leases; fix split-brain and lease-database divergence.
20. `[B|y]` DDNS - register DHCP leases into DNS with TSIG; fix stale A/PTR records and permission failures on the auth server.

## 3. TIME

21. `[A|y]` NTP and chrony operation - chrony with a pool plus local peers, read `chronyc sources/tracking`, stratum, offset, jitter, step vs slew.
22. `[B|y]` Time failures across services - diagnose breakage from clock skew: Kerberos/AD auth, TLS cert validity, TOTP/2FA, log correlation, database replication, cert issuance.
23. `[C|n]` PTP and hardware timestamping - when NTP is not enough and what NIC hardware timestamps buy you.

## 4. HTTP SERVERS AND PROXIES

24. `[A|y]` nginx as a web server - server blocks, `location` matching order, root vs alias, try_files; fix the classic alias/root 404 and location precedence surprise.
25. `[A|y]` Reverse proxy vs forward proxy - build both; explain who the client trusts in each case.
26. `[B|y]` L4 vs L7 proxying - stream/TCP mode vs HTTP mode; what you lose at L4 and gain.
27. `[B|y]` HAProxy config model - frontend/backend/listen, ACLs, stats socket and runtime API; put a server in MAINT without dropping live connections.
28. `[A|y]` Caddy and automatic HTTPS - serve a site with zero cert config; what it does with ACME under the hood and when the magic hurts.
29. `[B|y]` Traefik dynamic configuration - route by container labels/CRDs; fix "route not picked up".
30. `[C|y]` Envoy and the xDS control plane - listeners, clusters, filters; why meshes and API gateways are built on it.
31. `[B|y]` Health checks - active vs passive, HTTP vs TCP, interval/fall/rise tuning; fix flapping backends and checks that pass while the app is broken.
32. `[B|y]` Sticky sessions - cookie vs source-IP affinity vs consistent hashing; why affinity breaks scaling.
33. `[B|y]` Connection draining and graceful reload - reload nginx/HAProxy with zero dropped requests; fix reload-kills-websockets.
34. `[B|y]` Keepalive tuning - upstream keepalive pools, client keepalive timeouts; fix ephemeral-port burn from no upstream keepalive.
35. `[B|y]` HTTP/2 and HTTP/3 / QUIC at the proxy tier - terminate h2/h3, ALPN, Alt-Svc, UDP 443 firewall implications.
36. `[B|y]` Timeouts, buffering and 502/504 forensics - map every timeout knob to the error it produces; distinguish upstream-dead, upstream-slow, proxy-buffer-exhausted.

## 5. LOAD BALANCING AND HIGH AVAILABILITY

37. `[C|y]` LVS/IPVS modes - NAT, direct routing and tunnel mode with `ipvsadm`; the return-path difference in each.
38. `[B|y]` keepalived and VRRP - active/passive VIP pair with health-driven priority; fix both-nodes-master (split brain) and VRRP blocked by the firewall.
39. `[C|y]` Direct server return (DSR) - loopback VIP plus ARP suppression on real servers; fix the ARP problem DSR always creates.
40. `[C|y]` BGP-to-the-host - announce service prefixes with FRR or ExaBGP, ECMP at the router; withdraw a route for maintenance.
41. `[C|y]` Anycast services - announce/withdraw as the health signal; flow disruption on reconvergence, what is safe to anycast.
42. `[B|n]` GSLB concept - DNS-based geographic and health steering; blunt granularity, TTL lag, resolver-location blindness (EDNS Client Subnet).
43. `[B|y]` Failure domains and split brain - quorum, fencing/STONITH, why two-node clusters lie.
44. `[C|y]` Hashing and connection distribution - consistent hashing, Maglev, why round robin is not always right.

## 6. TLS AND PKI IN PRACTICE

45. `[B|y]` TLS 1.3 handshake in practice - capture and walk a handshake; 1-RTT, 0-RTT replay risk, what changed from TLS 1.2.
46. `[A|y]` Chains, SAN and name validation - build and verify a full chain with `openssl s_client`; fix missing-intermediate (works in browser, fails in curl/Java) and CN-vs-SAN errors.
47. `[B|y]` Private CA with step-ca - internal ACME CA, issue to internal hostnames, distribute the root; fix trust-store distribution on Linux, containers and browsers.
48. `[A|y]` Manual CA with easy-rsa/openssl - root, intermediate, CSR, sign, verify; extensions (basicConstraints, keyUsage, EKU).
49. `[A|y]` ACME with Let's Encrypt - HTTP-01 vs DNS-01, wildcard requires DNS-01; fix rate limits, challenge failures behind a proxy, CAA blocking issuance.
50. `[B|y]` Cert automation under short lifetimes - renew, reload the service, alert on expiry; design for the 200-day to 47-day squeeze.
51. `[B|y]` mTLS - require and verify client certs at nginx/HAProxy/Envoy; fix client-cert-not-sent and CA-not-trusted-by-server.
52. `[B|y]` Cipher suite and protocol policy - modern policy, disable TLS 1.0/1.1, test with testssl.sh/sslyze/nmap.
53. `[C|y]` Revocation - CRL, OCSP, OCSP stapling, must-staple, why short-lived certs replace revocation in practice.
54. `[C|y]` Pinning, CT and CAA - pinning failure modes, read Certificate Transparency logs for your domain, publish CAA.

## 7. VPN AND REMOTE ACCESS

55. `[A|y]` WireGuard fundamentals - keys, peers, AllowedIPs as both routing and ACL; fix "handshake but no traffic".
56. `[B|y]` WireGuard roadwarrior - one server, many clients, NAT traversal, PersistentKeepalive, per-client IP allocation; fix a client behind CGNAT.
57. `[B|y]` WireGuard site-to-site and hub-spoke - route whole subnets, hub-routed vs full mesh; fix routing loops and overlapping subnets.
58. `[C|y]` IPsec/strongSwan IKEv2 - tunnel with certificates, tunnel vs transport mode, SPD/SA; read `swanctl --list-sas`.
59. `[C|y]` IPsec operational pain - MTU/MSS clamping, NAT-T on UDP 4500, PSK vs cert auth, policy-based vs route-based (VTI/XFRM); fix "phase 1 up, phase 2 down".
60. `[B|y]` OpenVPN - TLS-based tunnel, tun vs tap, why it survives and why it is not the new default.
61. `[B|y]` Mesh VPN control planes - deploy Headscale (or NetBird), write ACL policy, DERP relays, key expiry, exit nodes.
62. `[A|y]` SSH tunneling - `-L`, `-R`, `-D` (SOCKS), ProxyJump/`-J`, ControlMaster, sshuttle; fix GatewayPorts and bind-address confusion.
63. `[B|y]` SSH hardening and SSH certificates - key-only auth, CA-signed host and user certs, principals and short TTLs; retire authorized_keys sprawl.
64. `[B|y]` Split vs full tunnel and DNS inside a VPN - route only what you must, push the right resolver; fix DNS leaks.

## 8. MAIL TRANSPORT AS A NETWORK TOPIC

65. `[A|y]` SMTP conversation by hand - EHLO/MAIL FROM/RCPT TO/DATA over openssl s_client; MX priority; 4xx vs 5xx.
66. `[B|y]` SPF, DKIM, DMARC - publish all three, sign outbound, read an aggregate report; fix alignment failures and SPF forwarding breakage.
67. `[A|y]` Port 25 blocking, submission and relays - why outbound 25 is blocked, use 587/465 with auth, configure a smarthost; avoid an open relay.
68. `[C|n]` Deliverability and transport security - MTA-STS, DANE, TLS-RPT, PTR/reverse DNS, IP reputation and warmup.

## 9. FIREWALLING AND SEGMENTATION

69. `[A|y]` nftables ruleset structure - tables, chains, hooks, priorities, sets, maps, verdict maps; write a readable production ruleset from scratch.
70. `[A|y]` Stateful filtering and conntrack - `ct state` matching, why the reply direction needs no rule; inspect `conntrack -L`.
71. `[B|y]` NAT in nftables - SNAT, masquerade, DNAT/port forward, hairpin NAT; fix "port forward works from outside, fails from inside".
72. `[B|y]` Zones and DMZ design - three-leg design (WAN/LAN/DMZ), allowed flows between zones, bastion and reverse proxy placement.
73. `[B|y]` Host firewall vs perimeter - defend a host already behind a firewall; lateral movement and why the perimeter alone fails.
74. `[B|y]` Ingress vs egress filtering - default-deny egress with an allowlist plus a proxy; fix what breaks (DNS, NTP, package repos, ACME, telemetry).
75. `[A|y]` fail2ban vs CrowdSec - configure both against SSH and a web log; local regex bans vs crowd-sourced blocklists; pick per host.
76. `[C|y]` Port knocking and single packet authorization - nftables sets or fwknop; assess it honestly.
77. `[B|y]` Safe rule deployment - `nft -c -f`, atomic ruleset replace, an auto-rollback timer, ruleset in git; never lock yourself out again.
78. `[B|y]` Firewall managers and interference - firewalld/ufw on top of nft, and Docker/podman injecting rules that bypass your policy.

## 10. ATTACKS, DETECTION AND RESPONSE

79. `[B|y]` ARP spoofing - run it in a lab netns and detect it; defend with dynamic ARP inspection, static entries, arpwatch, port security.
80. `[B|y]` Rogue DHCP and DHCP starvation - run both attacks, then defend with DHCP snooping, rate limits and Kea client classification.
81. `[C|y]` DNS cache poisoning - Kaminsky, source-port and 0x20 randomisation, TTL abuse; defend with DNSSEC validation, DoT upstream, cache hardening.
82. `[B|y]` MITM and TLS interception - run mitmproxy with your own CA; what corporate interception can and cannot see, and how pinning/mTLS defeat it.
83. `[B|y]` nmap in depth - `-sS -sT -sU -sn`, timing templates, `--reason`, host discovery, output formats, NSE scripts, evasion basics.
84. `[B|y]` Service fingerprinting - `-sV`, banner analysis, TLS/JA4 fingerprints, OS detection; what your own exposed services reveal.
85. `[B|y]` SYN flood and mitigation - generate a flood, watch the accept queue fill, mitigate with syncookies, backlog tuning, conntrack limits, nft rate limiting.
86. `[C|n]` DDoS taxonomy - volumetric vs protocol vs application layer, reflection/amplification, BCP38 source filtering, scrubbing and upstream blackholing.
87. `[C|y]` BGP hijack and RPKI - create a ROA, run a validator (Routinator/rpki-client), enforce ROV on FRR.
88. `[C|y]` Suricata as IDS and inline IPS - AF_PACKET deploy, rule sources, custom rule, tune false positives; the IDS-to-IPS risk step.
89. `[C|y]` Zeek for network metadata - conn/dns/http/ssl logs, JA4/TLS fingerprints on encrypted traffic; pivot from a Suricata alert into Zeek context.
90. `[C|y]` Capture and observability pipeline - port mirroring/TAP, tcpdump ring buffers, PF_RING/AF_XDP for line rate, shipping to a SIEM.
91. `[A|y]` Packet analysis skill - tcpdump filters, tshark fields, follow a TCP stream, read a retransmission/RST/zero-window.

## 11. SECRETS OF SCALE (LIMITS THAT BITE IN PRODUCTION)

92. `[C|y]` Ephemeral port exhaustion - reproduce from a busy proxy, read `ip_local_port_range`, fix with keepalive, more source IPs, connection pooling.
93. `[C|y]` Conntrack table exhaustion - fill `nf_conntrack_max`, find the dmesg line, tune buckets/timeouts or bypass conntrack with `notrack`.
94. `[C|y]` SNAT port exhaustion - the tuple limit behind a NAT gateway, intermittent failure symptoms, fix with more addresses or fewer connections.
95. `[B|y]` TIME_WAIT and socket reuse - why TIME_WAIT exists, use `tcp_tw_reuse` correctly, why `tcp_tw_recycle` was removed.
96. `[A|y]` File descriptor and process limits - systemd LimitNOFILE, ulimit, per-service tuning; fix "too many open files".
97. `[B|y]` Listen backlog and accept queue - somaxconn, application backlog, `ss -lnt` Recv-Q/Send-Q, overflow counters.
98. `[C|y]` Buffers and congestion control - socket buffer autotuning, BDP, BBR, queue discipline (fq, fq_codel) and bufferbloat.
99. `[B|y]` MTU, MSS and PMTUD blackholes - diagnose "small requests work, big ones hang" over VPN/tunnel; fix with MSS clamping.

## 12. CLOUD NETWORKING MAPPED TO FUNDAMENTALS

100. `[B|n]` VPC and subnet design - CIDR planning, public/private/isolated tiers, AZs, IPAM discipline; avoid overlap that kills future peering.
101. `[B|n]` Route tables and gateways - implicit router, default routes, internet gateway, NAT gateway, egress-only IGW for IPv6.
102. `[B|n]` Stateful vs stateless filtering in cloud - security groups (stateful, allow-only, instance level) vs NACLs (stateless, ordered, subnet level).
103. `[B|n]` Cloud load balancers - L4 vs L7 offerings, target groups, health checks, cross-zone balancing, TLS termination, PROXY protocol.
104. `[C|n]` Peering and transit - VPC peering is non-transitive, transit gateway/hub topology, route propagation, overlapping CIDR workarounds.
105. `[C|n]` Private service access - PrivateLink/VPC endpoints (interface vs gateway), DNS integration for endpoints.
106. `[B|n]` Cloud DNS - private hosted zones, split horizon in the cloud, resolver endpoints for hybrid, forwarding rules.
107. `[C|n]` Hybrid connectivity - site-to-site VPN vs dedicated circuit, BGP with the cloud provider, asymmetric-path pitfalls.
108. `[B|n]` Cloud network troubleshooting - VPC flow logs, reachability analyzer, connection tracking limits; prove whether a drop was SG, NACL, route or host.

## 13. KUBERNETES NETWORKING

109. `[B|y]` Pod network model - every pod gets a routable IP, no NAT between pods, node CIDR allocation; how this differs from Docker bridge NAT.
110. `[B|y]` CNI selection - install Cilium (eBPF, identity-based policy), compare with Calico (BGP, mature policy) and Flannel (dev only, no policy).
111. `[A|y]` Service types - ClusterIP, NodePort, LoadBalancer, headless, ExternalName; trace how a Service VIP resolves to an endpoint.
112. `[C|y]` kube-proxy dataplanes - iptables (linear scaling) vs IPVS vs eBPF kube-proxy-replacement; measure the difference under many services.
113. `[B|y]` Ingress and Gateway API - deploy a Gateway plus HTTPRoute; migrate an existing Ingress with `ingress2gateway`.
114. `[B|y]` NetworkPolicy - default-deny per namespace, then allow specific flows; extend to L7/DNS-aware policy with CiliumNetworkPolicy.
115. `[B|y]` CoreDNS in cluster - Corefile plugins, `ndots:5` and the search-domain query storm, autopath/NodeLocal DNS cache.
116. `[C|y]` Service mesh and workload mTLS - Istio ambient (ztunnel L4 + waypoint L7) or Cilium mesh; identity, mTLS everywhere, and what a mesh costs.
117. `[C|y]` Cluster egress and edge control - egress gateways, source IP preservation (externalTrafficPolicy), hostNetwork pods, NAT between pod and external firewall.
118. `[B|y]` Debugging cluster networking - `kubectl debug` ephemeral containers, Hubble/eBPF flow visibility, netshoot pod, tracing a packet from client to pod.

## TOP 12 TOPICS FOR A FULL HANDS-ON LAB (RANKED)

1. Split-horizon DNS with DNSSEC - Knot/BIND auth + Unbound validating resolver in containers: internal vs external views of one zone, sign it, publish DS, then break signatures and repair from SERVFAIL.
2. Production nftables ruleset with default-deny egress - write a full ruleset from empty, add an atomic-rollback timer, then discover and fix everything egress-deny breaks.
3. HAProxy + keepalived HA pair - two containers with a floating VIP, health checks, VRRP failover under load; drain one backend with zero errors, then trigger and fix split brain.
4. Private CA and mTLS with step-ca - internal ACME CA, auto-issue to two services, require client certs between them, rotate on a 24-hour lifetime.
5. WireGuard hub-and-spoke with split DNS - hub plus two spoke netns, route real subnets, add a roadwarrior behind NAT, then fix an AllowedIPs routing loop and an MTU blackhole.
6. Kea DHCP HA with relay, option 82 and PXE - two Kea servers in hot-standby, a relay in a separate netns, client classification by circuit-id, iPXE boot; kill the primary and verify lease continuity.
7. Kubernetes networking on kind + Cilium - kube-proxy replacement enabled, default-deny NetworkPolicy, Gateway API route, Hubble to watch drops.
8. Suricata inline IPS plus Zeek metadata - mirror a container network, alert on a rule, flip to inline drop, tune a false positive, correlate with Zeek ssl/JA4 logs.
9. Scale-limit breaking lab - deliberately exhaust ephemeral ports, conntrack table and file descriptors against a proxy; read the counters that prove each one, then fix each.
10. Attack and defend a lab LAN - ARP spoof and rogue DHCP inside netns, capture the evidence, then implement snooping, static entries and rate limits and prove the attacks fail.
11. nmap and service fingerprinting sweep - scan your own lab subnet with SYN/UDP/version detection and NSE, produce an exposure report, close what should not be open, rescan.
12. Mail transport end to end - Postfix with submission on 587, SPF/DKIM/DMARC in the lab DNS zone, hand-typed SMTP session over TLS, then break DKIM alignment and read the failure.

Runner-up labs: LVS/IPVS direct-return with the ARP problem, BGP anycast with FRR in netns plus RPKI validation, forward-proxy egress lab with TLS interception.

## SOURCES
- https://www.isc.org/dhcp_migration/
- https://www.cncf.io/blog/2026/07/09/navigating-the-ingress-nginx-retirement/
- https://www.digicert.com/blog/tls-certificate-lifetimes-will-officially-reduce-to-47-days
- https://smallstep.com/blog/private-acme-server/
- https://www.kentik.com/blog/exploring-the-latest-rpki-rov-adoption-numbers/
