# NETWORK TROUBLESHOOTING, DIAGNOSTICS, OBSERVABILITY, PERFORMANCE - CLI TOPIC MAP

Tiers: A = must-have middle baseline. B = solid intermediate, daily incident work. C = advanced, deep or rare.

Tool state verified Aug 2026: iproute2 ss/nstat current; mtr maintained; trippy is the modern mtr with Paris/Dublin ECMP modes; bcc+bpftrace both current (libbpf-tools preferred build); pwru and retis are now the real dropwatch successors; testssl.sh 3.2 is the stable branch; curl HTTP/3 needs a QUIC-enabled build; smokeping_prober is the Prometheus-native SmokePing.

## 1. METHODOLOGY (no tool, pure skill - teach first)

1. Layer-by-layer models [A] - Which layer do I attack first, and why?
   `ip -br link; ip -br addr; ip route get 1.1.1.1; ping -c1 gw; ss -tn dst :443`
2. Bottom-up vs top-down choice [A] - Is the report "nothing works" or "one app is slow"?
3. Divide and conquer / path bisection [B] - Which half of the path holds the fault?
   `mtr -rwzc100 target ; ping -c100 -i.2 <midpoint-hop-ip>`
4. Proving a layer is innocent [B] - Can I show packets left and arrived?
   `tcpdump -ni any -c20 host 10.0.0.5 and tcp port 443  # run on both ends at once`
5. Working set: same-host vs same-subnet vs same-site vs internet [A] - How wide is the blast radius?
   `for t in 127.0.0.1 10.0.0.1 10.9.0.1 1.1.1.1; do ping -c2 -W1 $t >/dev/null && echo "$t ok" || echo "$t FAIL"; done`
6. Change correlation [A] - What changed just before the symptom?
   `journalctl --since "-2h" -u NetworkManager -u nftables -o short-iso | grep -iE 'chang|down|up|reload'`
7. Incident timeline writing [B] - Can I reconstruct the fault in UTC minutes?
   `journalctl --since "-6h" -o short-iso-precise --utc _TRANSPORT=kernel | grep -iE 'link|drop|conntrack'`
8. Hypothesis ledger and falsification [B] - Which theory did the last test kill?

## 2. REACHABILITY

9. ping semantics [A] - Is the host answering ICMP echo, and how consistently?
   `ping -c 100 -i 0.2 -W 1 -O 10.0.0.5   # -O prints "no answer yet" gaps`
10. ping sizes and DF bit [A] - What is the largest packet that survives the path?
   `ping -M do -s 1472 -c 3 8.8.8.8`
11. ICMP types and what they mean [A] - Is this a filter, a route hole, or a dead host?
   `tcpdump -ni any 'icmp and icmp[icmptype] != icmp-echo and icmp[icmptype] != icmp-echoreply'`
12. traceroute mechanics and lies [B] - Are those hops real, or ICMP rate-limit and asymmetry artifacts?
   `traceroute -I -q 3 -w 2 -n target   # then compare with -T -p 443`
13. tracepath and PMTU [B] - Where does the MTU step down?
   `tracepath -n 8.8.8.8`
14. mtr for loss localisation [A] - Is loss at a hop, or only on the return path of that hop?
   `mtr -rwzbc 200 --tcp --port 443 target`
15. trippy (modern mtr) [B] - Can I hold the path stable across ECMP while tracing?
   `trip target --protocol tcp --port 443 --multipath-strategy dublin`
16. hping3 crafted probes [B] - Does the port answer when ICMP is blocked?
   `hping3 -S -p 443 -c 5 --tcp-timestamp target`
17. nping [C] - Can I generate an exact repeatable probe train?
   `nping --tcp -p 443 --flags syn --rate 10 -c 50 target`
18. arping and L2 reachability [B] - Is the IP duplicated or the ARP entry stale?
   `arping -D -I eth0 -c 3 10.0.0.5; ip neigh show dev eth0`
19. PMTU blackhole proof [B] - Does the path drop big packets and swallow the ICMP too?
   `ping -M do -s 1472 -c2 target; ping -M do -s 1372 -c2 target   # second works = blackhole`

## 3. SOCKET AND CONNECTION STATE

20. ss basics and states [A] - Who listens, who connects, what state?  `ss -tulpn`
21. ss filters [B] - Can I ask a precise question instead of grepping?
   `ss -tn 'state established ( dport = :443 or sport = :443 )' -o`
22. ss internal TCP info [B] - What does the kernel think of this connection's RTT and loss?
   `ss -tim dst 10.0.0.5   # read rtt, cwnd, retrans, bytes_retrans, rcv_space`
23. Queue backlog reading [B] - Is the app or the kernel the bottleneck?
   `ss -ltn   # Recv-Q on LISTEN = accept backlog used, Send-Q = backlog limit`
24. netstat legacy translation [A] - How do I read the old command on an old box?
25. conntrack table inspection [B] - Does the firewall still remember this flow?
   `conntrack -L -p tcp --dport 443 -o extended | head`
26. conntrack live events [C] - What happens to the flow at the moment it breaks?
   `conntrack -E -e NEW,DESTROY -p tcp --dport 443`
27. lsof -i [A] - Which process owns this port or this connection?  `lsof -nP -i @10.0.0.5:443`
28. /proc/net raw truth [C] - What if the tools disagree with the kernel?
   `cat /proc/net/nf_conntrack_count /proc/net/sockstat; ss -s`

## 4. CAPTURE AND ANALYSIS

29. tcpdump core options [A] - How do I capture without lying to myself?
   `tcpdump -ni eth0 -s0 -c 2000 -w /tmp/c.pcap 'host 10.0.0.5 and port 443'`
30. BPF filter grammar [A] - How do I cut the noise before it hits disk?
   `tcpdump -ni any 'tcp[tcpflags] & (tcp-syn|tcp-rst) != 0 and not net 10.0.0.0/8'`
31. Ring buffers for long hunts [B] - How do I capture for 3 days without filling the disk?
   `tcpdump -ni eth0 -s0 -W 20 -C 100 -Z root -w /var/tmp/ring.pcap 'port 443'`
32. Capture on any + interface truth [B] - Am I capturing before or after NAT and firewall?
   `tcpdump -ni any -e -c50 'port 443'   # compare veth, bridge, and physical`
33. Remote capture over SSH [B] - Can I watch a remote host in local Wireshark?
   `ssh -C root@host 'tcpdump -s0 -U -ni eth0 -w - port 443' | wireshark -k -i -`
34. tshark fields and stats [B] - Can I answer the question without a GUI?
   `tshark -r c.pcap -Y 'tcp.analysis.retransmission' -T fields -e frame.time_relative -e ip.src -e tcp.seq`
35. tshark statistics engine [B] - Who talks to whom and how much?
   `tshark -r c.pcap -q -z conv,tcp -z io,stat,1`
36. Display filter vs capture filter [A] - Why did my filter change the result?
37. termshark TUI [B] - Can I browse a pcap over SSH without X?  `termshark -r c.pcap`
38. TLS decryption with keylog [C] - Can I read the payload of my own client's TLS?
   `SSLKEYLOGFILE=/tmp/keys.log curl -s https://host >/dev/null; tshark -r c.pcap -o tls.keylog_file:/tmp/keys.log -Y http2`
39. Following a stream from CLI [B] - What did the two sides actually say?
   `tshark -r c.pcap -q -z follow,tcp,ascii,0`

## 5. READING A CAPTURE

40. Handshake analysis [A] - Did SYN, SYN-ACK, ACK complete, and how fast?
   `tshark -r c.pcap -Y 'tcp.flags.syn==1' -T fields -e frame.time_relative -e ip.src -e tcp.options.mss_val`
41. RST classification [A] - Who reset, at which point in the flow?
   `tshark -r c.pcap -Y 'tcp.flags.reset==1' -T fields -e frame.time_relative -e ip.src -e tcp.seq -e tcp.len`
42. Retransmission reading [B] - Is loss on the send path or the ACK path?
43. Duplicate ACK and fast retransmit [B] - Did the sender recover fast or wait for RTO?
   `tshark -r c.pcap -Y 'tcp.analysis.duplicate_ack_num >= 3'`
44. Zero window and window full [B] - Is the receiver application too slow?
   `tshark -r c.pcap -Y 'tcp.analysis.zero_window || tcp.analysis.window_full'`
45. Out of order vs loss [C] - Is this reordering or real loss?
46. Latency from pcap [B] - What is real RTT and what is server think-time?
   `tshark -r c.pcap -Y 'tcp.analysis.ack_rtt > 0.2' -T fields -e frame.time_relative -e tcp.analysis.ack_rtt`
47. Throughput and stream graph from CLI [C] - Where did the transfer stall?
48. MSS, SACK, window scale negotiation [B] - Did the options survive the middlebox?
   `tshark -r c.pcap -Y 'tcp.flags.syn==1' -T fields -e tcp.options.mss_val -e tcp.options.wscale.shift -e tcp.options.sack_perm`

## 6. DNS

49. dig anatomy [A] - What exactly did the resolver return, and from where?
   `dig +noall +answer +comments A example.com @1.1.1.1`
50. dig +trace [B] - Where in the delegation chain does resolution break?  `dig +trace +nodnssec example.com`
51. dig +norecurse [B] - Is this answer cached or fetched fresh?
52. Authoritative vs recursive split [A] - Does the origin serve the record at all?
53. Negative caching [B] - Why does the record still fail after I fixed it?
   `dig example.com SOA +noall +authority   # last SOA field = negative TTL`
54. DNSSEC validation with delv [C] - Is the failure signature, clock, or chain?  `delv +vtrace example.com A`
55. dnsviz offline analysis [C] - Can I see the whole trust chain state at once?
56. EDNS, bufsize and fragmentation [C] - Do large UDP answers die on this path?
57. Resolver stack on the host [A] - Which resolver actually answered my app?
   `resolvectl status; resolvectl query example.com; cat /etc/nsswitch.conf`

## 7. TLS

58. openssl s_client basics [A] - Does the handshake finish and with what?
   `openssl s_client -connect host:443 -servername host -brief </dev/null`
59. Chain inspection [A] - Is the intermediate missing?
60. Manual chain verification [B] - Does it verify against this trust store?
   `openssl verify -CAfile /etc/ssl/certs/ca-certificates.crt -untrusted chain.pem leaf.pem`
61. SNI dependency [B] - Does the server hand out a different cert without SNI?
62. ALPN negotiation [B] - Does the server really offer h2 or h3?
   `openssl s_client -connect host:443 -servername host -alpn h2,http/1.1 </dev/null 2>&1 | grep ALPN`
63. Validity and clock skew [A] - Is the cert expired, or is my clock wrong?
64. OCSP and revocation [C] - Is the failure a stapling problem?
65. testssl.sh sweep [B] - What is wrong with this endpoint overall?  `testssl.sh --fast --severity LOW https://host/`

## 8. HTTP

66. curl -v as a protocol microscope [A] - What did the client and server exchange?
   `curl -sSv --resolve host:443:10.0.0.5 https://host/ -o /dev/null`
67. curl timing breakdown [A] - Which phase is slow: DNS, connect, TLS, or server?
   `curl -o /dev/null -s -w 'dns:%{time_namelookup} conn:%{time_connect} tls:%{time_appconnect} ttfb:%{time_starttransfer} total:%{time_total}\n' https://host/`
68. curl --trace-config for internals [C] - What happened inside TLS or HTTP/2?
69. httpstat wrapper [B] - Can I see the same breakdown as a waterfall?
70. Redirects and cookies [A] - Where does the redirect chain end?
71. Keepalive and connection reuse [B] - Is the client opening a new TCP connection each time?
72. Proxy path debugging [B] - Does the proxy or the origin break the request?
73. HTTP/2 and HTTP/3 [B] - Which version is negotiated, and does h3 work at all?

## 9. PERFORMANCE

74. Bandwidth vs latency vs jitter vs loss [A] - Which of the four is the actual complaint?
   `iperf3 -c server -t 30 -P 4 --get-server-output`
75. iperf3 UDP for loss and jitter [B] - How much loss at a fixed rate?  `iperf3 -c server -u -b 200M -t 20`
76. BDP calculation and window sizing [B] - Is the window too small for this path?
77. TCP throughput formula [C] - Is this loss level able to support the required rate?
78. Tuning knobs and their proof [C] - Did the tuning change anything measurable?
79. Bufferbloat detection [B] - Does latency explode when the link is loaded?
   `ping -i 0.2 -c 200 gw & iperf3 -c server -t 30; wait   # compare idle vs loaded RTT`
80. flent RRUL [C] - Can I prove bufferbloat with one repeatable test?
81. Queue discipline inspection and fix [B] - What queue is actually on this interface?
   `tc -s qdisc show dev eth0; tc qdisc replace dev eth0 root cake bandwidth 100mbit`
82. irtt for one-way delay [C] - Is the delay symmetric?

## 10. PATH AND ROUTING

83. Local routing decision [A] - Which route, source IP and interface will the kernel use?
   `ip route get 8.8.8.8 from 10.0.0.5 iif eth1`
84. Policy routing and rules [B] - Is a rule table overriding the main table?
   `ip rule show; ip route show table all | head -40`
85. Asymmetric routing and rp_filter [B] - Does the return path differ, and does the kernel drop it?
   `sysctl net.ipv4.conf.all.rp_filter; nstat -az | grep -i martian`
86. Looking glass and external view [B] - What does the internet see for this prefix?
87. BGP route checking [C] - Who originates this prefix, and is the origin right?
88. MTU mismatch across a tunnel [B] - Do I need MSS clamping?
   `nft add rule inet filter forward tcp flags syn tcp option maxseg size set rt mtu`
89. ECMP hashing surprises [C] - Why does one of five flows fail?

## 11. MONITORING

90. SNMP basics [B] - What does the switch report for this port?
91. node_exporter network metrics [A] - Which host counter moved during the incident?
   `curl -s localhost:9100/metrics | grep -E 'node_network_(receive|transmit)_(drop|errs)_total'`
92. blackbox_exporter probes [B] - Is the service reachable from the monitoring point?
93. snmp_exporter [C] - How do I turn a MIB into Prometheus series?
94. smokeping_prober (SmokePing replacement) [B] - What is the latency distribution over time?
95. Flow telemetry: NetFlow/sFlow/IPFIX [C] - Who consumed the bandwidth at 03:00?
96. ntopng and nfdump [C] - Can I query historical flows?
97. Grafana network dashboards [B] - Which four panels tell the whole story?

## 12. LOGGING AND KERNEL COUNTERS

98. journald filtering [A] - What did the kernel and the network stack log at that minute?
99. nftables logging [B] - Which rule dropped the packet?
   `nft add rule inet filter forward log prefix "FWD-DROP " counter drop`
100. Rule counters as evidence [A] - Did any packet ever hit that rule?  `nft list ruleset -a -nn | grep -B2 counter`
101. nstat / SNMP counters [B] - Which TCP pathology is the kernel counting?
   `nstat -az | grep -E 'TcpExtTCPTimeout|Retrans|ListenDrops|TcpExtTCPBacklogDrop'`
102. Interface counters [A] - Is the NIC or the driver dropping?
   `ip -s -s link show dev eth0; ethtool -S eth0 | grep -iE 'drop|err|miss|no_buf'`
103. Ring buffers and coalescing [C] - Is the NIC ring too small for the burst?
104. Softirq and per-CPU drops [C] - Is one CPU overloaded by network work?
105. dropwatch and drop reasons [C] - Where in the stack did the packet die?

## 13. eBPF OBSERVABILITY

106. tcpconnect [B] - Which process opened which outbound connection?
107. tcpaccept [B] - Who is connecting in, and from where?
108. tcplife [B] - How long did each connection live and how many bytes moved?
109. tcpretrans [B] - Which flow retransmits, and in which state?
110. tcpdrop / skb drop reasons [C] - Which kernel function dropped it and why?
111. bpftrace one-liners [C] - Can I answer a custom question in 10 seconds?
   `bpftrace -e 'kprobe:tcp_retransmit_skb { @[comm] = count(); }'`
112. Latency histogram from kernel [C] - What is the true connect latency distribution?
113. pwru packet tracing [C] - Where does this specific packet go inside the kernel?
114. retis [C] - Can I record the whole in-kernel path and replay it later?

## 20 LAB SCENARIOS (symptom -> fault to inject)

All reproducible with `ip netns`, veth pairs, a bridge, containers and `tc netem`. Use netem `seed` for repeatability.

1. SSH works, HTTPS hangs after handshake on large responses -> set MTU 1400 on the middle router veth, then drop outgoing ICMP dest-unreachable (PMTU blackhole).
2. Every page takes exactly 3 seconds extra, sometimes -> `tc qdisc add dev veth0 root netem loss 4% seed 42`, watch RTO-driven stalls.
3. Throughput caps at 4 Mbps on a 1 Gbps link -> `netem delay 150ms` plus a tiny window (BDP starvation).
4. Speedtest is full rate but voice is unusable -> `tc qdisc replace dev veth0 root pfifo limit 5000` with a rate limit; fix by replacing with `cake bandwidth 100mbit`.
5. Client sees "connection refused" from one path and "timeout" from another -> ns A uses `reject with tcp reset`, ns B uses `drop`, same service.
6. DNS answers for A records but DNSKEY lookups time out -> drop UDP length > 1280 on the resolver path (EDNS fragmentation).
7. Record was fixed 10 minutes ago, host still gets NXDOMAIN -> local zone with SOA minimum 3600 (negative caching).
8. curl to vhost B returns the cert of vhost A -> nginx default_server with one cert, client run with `-noservername`.
9. TLS fails with "certificate is not yet valid" on a fresh cert -> shift the clock inside the client container (clock skew).
10. Two of six connections to the VIP always fail -> ECMP with two nexthops, MTU 1400 only on nexthop B.
11. New connections work, established ones die at scale -> `nf_conntrack_max=64`, then open 200 flows; dmesg shows "table full, dropping packet".
12. Server replies but the client never sees the reply -> second uplink, return traffic out the wrong interface, `rp_filter=1`.
13. Idle SSH sessions drop after one minute -> `nf_conntrack_tcp_timeout_established=60` on the middle router, no TCP keepalive.
14. Download stalls at a fixed offset every time -> receiver that accepts and never reads; observe zero window in the capture.
15. Many duplicate ACKs, throughput halved, no loss reported -> `netem delay 20ms reorder 25% 50% gap 5`.
16. Two hosts on the same bridge cannot talk, ARP flaps -> same IP in two namespaces on one bridge (duplicate IP).
17. Container reaches the internet but not its neighbour container -> `nft` drop forward br0 -> br0.
18. Loss only on large flows, ping stays clean -> shrink the rx ring plus a burst; prove with `ethtool -S | grep rx_no_buffer` and `/proc/net/softnet_stat`.
19. HTTP/2 works, HTTP/3 always falls back -> drop UDP dport 443; confirm with `curl --http3-only` failing.
20. Traffic through the WireGuard tunnel breaks for HTTPS only -> tunnel MTU 1420 with no MSS clamp; fix with MSS clamping, prove with the SYN MSS in a capture.

Bonus injectors: `netem duplicate 5%`, `netem corrupt 0.5%`, `tbf rate 10mbit burst 32kbit latency 400ms` (bufferbloat), statistic-random 3 percent drop (loss visible only above L3).

## SOURCES
- https://trippy.rs/
- https://github.com/iovisor/bcc
- https://github.com/retis-org/retis
- https://developers.redhat.com/articles/2024/01/04/update-packet-drop-reasons-linux
- https://github.com/testssl/testssl.sh/releases
- https://everything.curl.dev/usingcurl/verbose/trace.html
- https://www.bufferbloat.net/projects/bloat/wiki/Tests_for_Bufferbloat/
- https://github.com/netsampler/goflow2
- https://manpages.debian.org/testing/iproute2/tc-netem.8.en.html
