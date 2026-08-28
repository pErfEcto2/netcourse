# TERMINAL NETWORK COURSE - DESIGN PROPOSAL

## PART 1 - CURRICULUM

### Middle stage, measurable definition

Stage is defined by task performance under time limit, not by topic list.

| Criterion | Beginner | Middle (target) | Advanced |
|---|---|---|---|
| Subnet math | needs calculator | /x split, host range, VLSM plan in under 60 s, no tools | IPv6 addressing plan for a site |
| Packet capture | reads -A ASCII only | reads `tcpdump -nn` flags/seq, writes a BPF filter with 3 terms | reads TCP window/SACK dynamics, decodes TLS handshake failure |
| Firewall | copies rules | writes an nft ruleset from blank, explains hook order + conntrack states | designs stateful segmentation, debugs conntrack exhaustion |
| Routing | one default gw | policy routing, 2 tables, ECMP, source selection | OSPF/BGP policy, route reflection, convergence tuning |
| Failure work | "restart it" | isolates to a layer in 3 commands, forms a testable hypothesis first | roots cause across teams, kernel/driver level |
| DNS | knows A/CNAME | debugs resolver chain (stub, resolved, cache, auth), reads TTL effects | DNSSEC validation failures, anycast behavior |
| Output | describes | writes a postmortem with evidence lines | designs the system so failure is observable |

Promotion gate to advanced: 12 of 16 modules at mastery, and 3 unseen troubleshooting drills solved in under 15 min each.

### Module map (16 modules, 138 h) - NOTE: this is the FULL version, to be cut for a 10-20 h build

Dependency order:
```
M01 -> M02 -> M03 -> M04 -> M06 -> M07 -> M08 -> M12 -> M15 -> M16
              M03 -> M05                  M07 -> M09 -> M10 -> M11
                                          M06 -> M14        M09 -> M13
```

| # | Module | Outcome | h |
|---|---|---|---|
| M01 | Linux packet path and tooling | Inspect any host's network state with ip, ss, tcpdump, tshark, and build a 2-node netns lab. | 6 |
| M02 | L2: ARP/ND, bridges, VLANs | Diagnose a broken L2 domain: MAC learning, 802.1Q tags, MTU mismatch. | 8 |
| M03 | Addressing: IPv4 + IPv6 | Produce a VLSM plan and a dual-stack plan, explain SLAAC vs DHCPv6 output. | 8 |
| M04 | Host routing and policy routing | Route one host over 2 uplinks with ip rule, tables, correct source selection. | 8 |
| M05 | DNS and DHCP operations | Trace a resolution end to end and fix a cache/TTL/split-horizon fault. | 8 |
| M06 | nftables, NAT, conntrack | Write a stateful ruleset from blank, including DNAT and hairpin, and read conntrack. | 10 |
| M07 | TCP in practice | Explain a slow transfer from a capture: RTO, window, MSS/PMTUD blackhole, TIME_WAIT. | 10 |
| M08 | TLS, HTTP/1.1-2-3, QUIC | Debug a TLS/SNI/ALPN or cert-chain failure with openssl s_client and tshark. | 8 |
| M09 | Tunnels and overlays | Build WireGuard and VXLAN links, compute the MTU that stops the fragmentation. | 8 |
| M10 | Dynamic routing with FRR | Bring up OSPF area 0 and an eBGP peering, verify convergence after a link cut. | 10 |
| M11 | Load balancing and proxies | Compare L4 and L7 paths, set up VRRP failover, fix a broken health check. | 8 |
| M12 | Observability and measurement | Separate loss from latency from application delay using ss -ti, nstat, mtr, captures. | 8 |
| M13 | Container and cloud networking | Explain a container's packet path (bridge, veth, NAT) and a cloud VPC route table/SG model. | 10 |
| M14 | Segmentation and network security | Design and enforce a 3-zone segmentation, block spoofing, harden resolvers. | 8 |
| M15 | Troubleshooting methodology | Solve unseen faults with a repeatable bisect method under a 15 min clock. | 10 |
| M16 | Capstone build and document | Build a multi-subnet routed lab from a written spec, verify it, document it. | 10 |

### Placement test

Goal: skip modules already owned. Cost: 90 min maximum.

- Per module: 1 gate item (hands-on, 6 min limit) plus 3 fast items (numeric, predict-output, read-capture).
- Rule: gate pass AND 3 of 3 fast items pass = module skipped. Any fail = module scheduled.
- Adaptive order: run gates in dependency order. A failed gate auto-schedules that module and every downstream module in its chain, and stops testing that chain.
- Fast items randomized from a seed pool, so a retake is not the same test.
- Skip credit decays. A skipped module still injects its flashcards. If review accuracy drops under 80 percent, the module unlocks back into the plan.
- Output: `plan.json` with ordered modules, estimated weeks, and skipped list with reasons.

### Per-module structure (fixed, every module)

1. Theory read - 20 to 30 min, markdown, max 1200 words, with 3 mandatory "predict the output" stops inside the text.
2. Guided lab - 30 to 45 min, steps given, each step has its own verifier. Teaches the tool.
3. Free lab - 45 to 90 min, spec only, no steps, randomized parameters per learner seed. Teaches the skill.
4. Quiz - 10 to 15 items, mixed types, 10 min. Gate at 80 percent.
5. Troubleshooting drill - a seeded fault injected into a working topology, 15 min clock, one hint at 7 min costing score. Requires a written 3-line hypothesis before any fix command.
6. Spaced review - cards enter FSRS on module completion; the free lab re-enters as a lab review at roughly 30 and 90 days with a new seed.

Mastery per module = quiz pass + free lab verified + drill solved + one lab review solved at least 7 days later.

## PART 2 - ASSESSMENT

### Question types (all terminal-native)

Single YAML item schema, one file per module, so the runner has one parser.

```yaml
- id: m06.q07
  type: predict_output       # mcq | fill | predict_output | pcap | fix_config |
                             # write_command | order_steps | numeric
  seed_vars: {net: cidr/24}  # randomized per learner
  prompt: |
    Ruleset in listing A is loaded. Host 10.0.0.5 sends SYN to 10.0.0.1:22.
    What does `nft list ruleset` counter on chain input show after 3 SYNs?
  answer: {kind: regex, value: '^packets 3 bytes \d+$'}
  explain: "Counters count matched packets, not connections."
  cards: [m06.c03]
```

Type notes:
- mcq - only for concept discrimination, never for facts a card can hold. Max 25 percent of quiz.
- fill - single token, case-normalized, regex answer.
- predict_output - highest value type for networking. Show a command and a state, ask for the result, then the runner actually runs it and diffs.
- pcap - ship a small pcap, ask a question answered by `tshark -r x.pcap -Y '...' -T fields`. Grade the field value, not prose.
- fix_config - give a broken nft/frr/resolv/netplan file, learner edits in $EDITOR, verifier loads it in a namespace and tests behavior.
- write_command - learner writes a command, runner executes it in a sandbox, grades resulting STATE, not string equality.
- order_steps - shuffled steps, learner types the order (TLS handshake, DHCP DORA, TCP close).
- numeric - subnetting, MTU math, bandwidth-delay. Tolerance rules and unit normalization. Timed, since speed is the skill.

### Lab auto-grading - VERIFIER CONTRACT

- Exit 0 = pass, 1 = fail, 2 = environment/setup error (never counts against the learner).
- Idempotent and read-only against learner state. It probes, it does not fix.
- Emits one JSON line per check to stdout: `{"id":"...","ok":true,"got":"...","want":"...","hint":"..."}`.
- Grades state and behavior, never command history.
- Every lab has at least one NEGATIVE check (something that must still fail), otherwise "allow all" passes the lab.
- Verify from a third namespace where possible, so the learner cannot fake the result locally.

Concrete patterns:

```bash
# 1. deadline helper - kills flakiness, no fixed sleeps
wait_for() { local d=$((SECONDS+${2:-10})); until eval "$1"; do
  (( SECONDS < d )) || return 1; sleep 0.3; done; }

# 2. structured state, not text scraping
ip -n lab-r1 -j route show | jq -e '
  [.[] | select(.dst=="10.20.0.0/24" and .gateway=="10.0.0.2")] | length==1' >/dev/null

# 3. nftables state via native json
nft -j list ruleset | jq -e '...' >/dev/null

# 4. socket state
ip netns exec lab-h1 ss -H -tlnp | awk '$4 ~ /:8080$/ {f=1} END{exit !f}'

# 5. positive connectivity, bounded
wait_for 'ip netns exec lab-h1 curl -s -m 2 -o /dev/null http://10.20.0.10:80' 15

# 6. NEGATIVE check - blocked path must stay blocked
if ip netns exec lab-h2 nc -z -w2 10.20.0.10 22; then
  emit fail "ssh-from-dmz" "reachable" "must be filtered"; fi

# 7. capture-based grading - grade the wire, not the config
ip netns exec lab-r1 timeout 6 tcpdump -w /tmp/v.pcap -i eth1 -nn icmp &
ip netns exec lab-h1 ping -c3 -s 1600 10.20.0.10 >/dev/null; wait
tshark -r /tmp/v.pcap -Y 'icmp.type==3 && icmp.code==4' -T fields -e frame.number \
  | grep -q . || emit fail "pmtud" "no frag-needed" "router must send ICMP type 3 code 4"

# 8. anti-copy: parameters derive from learner seed
SUBNET=$(python3 -c "import hashlib,sys;print(int(hashlib.sha256(sys.argv[1].encode()).hexdigest(),16)%200+10)" "$LEARNER_SEED")
```

Wrap verifiers in bats-core for a meta-test suite that proves each verifier fails on a broken lab and passes on the reference solution. Ship a `solutions/` dir used only by CI.

### Spaced repetition

Use FSRS, not SM-2. FSRS is Anki's default since 23.10 and has a maintained Python package (`fsrs` 6.3.2, released 2026-08-09) with Scheduler, Card, Rating, `scheduler.review_card(card, rating)` and JSON serialization.

Two schedulers, one algorithm:
- Card deck, desired retention 0.90, daily budget 10 to 15 min, max 8 new cards per study day.
- Lab deck, desired retention 0.80, one lab review per week maximum, item = lab id plus fresh seed. Rating from the verifier: pass first try clean = Good, pass with hint = Hard, fail or timeout = Again.

Belongs in cards (atomic, recallable in under 10 s): port numbers, ICMP type/code pairs, TCP state names and transitions, nftables hook order, header field widths, DNS record semantics and TTL rules, prefix-to-host-count table, ss state letters, WireGuard vs IPsec property contrasts, MTU constants (1500, 1492, 1420, 1450, 1280).

Belongs in labs, never in cards: any multi-step procedure, any config syntax, any tool flag combination, anything with "it depends" as a correct answer, anything requiring a topology to be meaningful.

Rule of thumb: if a card's answer is longer than one line, it is a lab.

## PART 3 - IMPLEMENTATION

### Runner options

| Option | Cost | Strengths | Verdict |
|---|---|---|---|
| Markdown + bash/python runner | lowest | diffable content, trivial CI, no UI bugs, works over ssh/tmux | core choice |
| Rich (Python) | low | markdown, tables, syntax highlight, diff panes in a normal scrolling terminal | use for rendering |
| Textual (8.2.8, 2026-06-30, py>=3.9) | medium-high | full-screen app, panes, mouse, css-like styling | defer to v2 |
| Bubble Tea v2 (Charm, 2026-02-23, import charm.land/bubbletea/v2) | medium-high | single static binary, fast renderer | only if Go and one-file install |
| ncurses direct | high | none relevant | no |
| fzf menus | very low | instant module/lab picker over the markdown tree | use as optional navigation |

### Lesson engines - what to copy

- Katacoda: DEAD. Public site closed 2022-06-15, Kubernetes tutorials went away 2023-03-31. Do not target it.
- Killercoda: the live Katacoda-compatible successor. Free public scenario creation. Format is `index.json` plus `intro.md`, `step1.md`..., `finish.md`, `setup.sh`, `verify.sh`. Copy this exact layout: it maps 1:1 onto a local runner and gives a free publishing path later. `killercoda-cli` scaffolds it.
- Instruqt: commercial, 15k to 28k USD per year. Not for self-study.
- iximiuz Labs plus `labctl`: hosted fast-booting microVM playgrounds, driven from CLI. Useful escape hatch with no root. Paid, hosted.
- exercism CLI: copy the loop - download an exercise dir, run a local test runner, submit. The fixed input dir plus fixed JSON result contract is the right shape for your verifier.
- vimtutor: copy the model of "lesson is an artifact the learner mutates, on a scratch copy, in place".
- git-katas (eficode-academy): copy per-exercise `setup.sh` that generates the broken state. That is exactly your troubleshooting drill generator.
- OverTheWire Bandit: copy password-gated progression. Each verifier emits a token on pass; the token unlocks the next lab. Free anti-skip and free resume state.
- tldr: content format only, not an engine.

### Sandbox isolation

| Option | Setup cost | Teardown safety | Realism | Root |
|---|---|---|---|---|
| `ip netns` + veth + bridge + nft | low, seconds | high, `ip netns del` removes everything | high for L2/L3/NAT/firewall, real kernel stack | yes (CAP_NET_ADMIN) |
| `unshare -Urn` rootless netns | low | high, dies with the process | medium, no host bridging | no |
| systemd-nspawn (--network-veth, --network-zone) | medium | high, `machinectl terminate` | high, real init, resolved, dhcp clients per node | yes |
| docker compose | low | high | weak for teaching, Docker hides the NAT/iptables you are studying | effectively yes |
| podman rootless pods | low | high | weak for L2/L3, pasta/slirp4netns, no real bridges | no |
| containerlab (0.73 line, 2026) | medium plus image pulls | high, `clab destroy` | very high for multi-vendor NOS and routing | SUID + clab_admins group since 0.63.0, still root-equivalent |
| netlab (26.04-26.07 in 2026) | medium | high | very high, generates containerlab/libvirt topologies and auto-configures OSPF/BGP/VRF | same as backend |
| Kathara (3.8.3, Apr 2026, active) | low-medium | high, `kathara wipe` | high, built for teaching, lab.conf directory format | docker |
| Vagrant/libvirt VMs | high, GB and minutes | high | highest, reboots and kernel params | libvirt |
| Mininet | medium | medium | SDN-oriented, off-target | yes |

### Recommended stack

- Language: Python 3.11+, stdlib plus `rich`, `pyyaml`, `fsrs`, `jinja2`. No TUI framework in v1. Reason: content volume is the bottleneck, not UI.
- Content: markdown lessons, YAML question banks, Killercoda-compatible scenario dirs.
- Sandbox tiering, declared per lab in the manifest:
  - T0 none - subnetting, pcap reading, config reading. Runs anywhere.
  - T1 rootless - `unshare -Urn` scripts for addressing and basic routing.
  - T2 root netns - `ip netns` + veth + bridge + nft. Primary tier, target 70 percent of labs. One `topo.sh up|down|status` per topology, names prefixed `lab-`, teardown asserted.
  - T3 heavy - containerlab or netlab for M10/M11, Kathara lighter alternative, libvirt VMs only for kernel-level work.
- Grading: bash verifiers with the JSON-line contract, `ip -j`/`nft -j` plus jq, bats-core for verifier self-tests in CI.
- Scheduling: `fsrs` package, two decks, SQLite storage.
- Safety: verifier and topology scripts refuse to run if `$(readlink /proc/self/ns/net)` equals the host netns for any mutating step. Never write host firewall tables.

### Repo layout

```
netcourse/
  bin/nc                     # single entrypoint CLI
  netcourse/                 # python package
    cli.py runner.py render.py grade.py sched.py state.py sandbox.py doctor.py
  content/
    m06-nftables/
      meta.yaml              # id, deps, hours, tier, outcomes
      lesson.md              # theory read, with predict-stops marked
      cards.yaml             # flashcard atoms
      quiz.yaml              # question items
      labs/
        guided/ index.json intro.md step1.md ... setup.sh verify.sh
        free/   index.json spec.md          setup.sh verify.sh
        drill/  index.json faults/f01.sh f02.sh f03.sh verify.sh
      topo/ topo.sh nodes.yaml
      pcaps/ pmtud.pcap dnat.pcap
  solutions/m06/...          # CI only, not installed
  tests/                     # bats-core: verifier must fail broken, pass reference
  placement/ gates.yaml items.yaml
  state/                     # gitignored
    progress.db              # sqlite
    seed                     # learner seed, fixes all randomization
    labs/                    # scratch working dirs
  docs/ authoring.md verifier-contract.md
```

CLI surface: `nc today`, `nc placement`, `nc learn m06`, `nc lab m06/free --start|--verify|--hint|--reset`, `nc quiz m06`, `nc drill`, `nc review`, `nc status`, `nc doctor`, `nc export`.

State and resume:
- `progress.db` tables: `modules(id,state,unlocked_at,mastered_at)`, `attempts(item_id,ts,ok,ms,hints)`, `cards(id,fsrs_json,due)`, `labs(id,seed,state,token,due)`, `events(ts,kind,payload)`.
- Resume rule: every lab step is idempotent and re-runnable. `nc lab --start` reconstructs the topology from `topo.sh` and replays completed steps, so a reboot costs nothing.
- `nc doctor` checks kernel modules, iproute2 version, jq, tshark, docker/containerlab presence, and downgrades a lab's tier automatically if a dependency is missing.
- Export a plain JSON progress file for backup, so SQLite is never the only copy.

## PART 3B - HINTS AND PROGRESSIVE DISCLOSURE (added per user requirement)

Every exercise and lab carries graded reveals: hint 1, hint 2, then the full worked solution. All hidden until requested.

- Reveal keys: `h` = next hint, `s` = full solution (requires a confirm), `Enter` = submit answer.
- Cost model: each reveal is recorded in `attempts.hints`. Mastery score per item = 1.0 clean, 0.7 after hint 1, 0.4 after hint 2, 0.0 after solution. An item revealed to solution re-enters the FSRS deck as Again, so it comes back tomorrow.
- Hint ladder design rule: hint 1 names the LAYER or the TOOL, never the flag. Hint 2 gives the exact command shape with a blank. Solution gives the full command plus why.
- A hint must not spoil the next one: write hint 2 so it is still useful after hint 1, and never restate hint 1.
- Lab hints attach to individual failing checks. When a verifier check fails, its `hint` field is what hint 1 shows for that check only, so the learner never sees hints for checks already passing.
- Time gate on drills only: hint 1 unlocks at 7 min, hint 2 at 12 min. Practice questions have no time gate.

## PART 4 - ANTI-PATTERNS AND SCHEDULE

### Why self-study network courses fail, and the counter-design

1. Reading without breaking. Counter: every module ends with a seeded fault drill. No drill, no mastery.
2. Copy-paste completion illusion. Counter: free lab gives a spec only, parameters derive from the learner seed, verifier grades state not commands.
3. Silent wrong mental models. Counter: mandatory predict-the-output stops, then run and diff. The diff is the lesson.
4. Sandbox friction. Counter: tiering, `nc doctor`, 60 s boot budget per topology, pre-pulled images, T1 rootless path for locked-down machines.
5. Protocol tourism, infinite scope. Counter: the module map is closed. Everything else is an appendix, unscheduled.
6. Forgetting between sessions. Counter: 10 min FSRS daily, lab re-runs at 30 and 90 days.
7. Fear of breaking the work machine. Counter: namespace-only mutation, host-netns guard, teardown assertion in CI, never touch host firewall tables.
8. Procedures memorized as trivia. Counter: hard split - one-line facts are cards, everything else is a lab.
9. No measurement, so no feedback. Counter: log every attempt with duration and hint count. Weekly report shows time-to-solve trend.
10. Exam-key thinking. Counter: rubric-based drill scoring - hypothesis written before fix, evidence cited, plus a 5-line postmortem per module drill.
11. Big-bang weekends, then collapse. Counter: a defined "minimum viable day".
12. No peer or mentor signal. Counter: postmortems written to `state/writeups/` and diffed against a reference postmortem checklist.

### Weekly schedule (full-time sysadmin, about 7 h per week, 20 weeks - FULL version)

| Day | Time | Work |
|---|---|---|
| Mon | 30 min | FSRS review, then theory read part 1 |
| Tue | 30 min | FSRS review, theory read part 2, predict-output stops |
| Wed | 75 min | Guided lab, verifier green |
| Thu | 30 min | FSRS review, module quiz, fix wrong items |
| Fri | 20 min | FSRS review only. Protected light day. |
| Sat | 150 min | Free lab (spec only), then troubleshooting drill on the clock, then postmortem |
| Sun | 0 | Off. Overflow slot only. |

Rules:
- Minimum viable day = 10 min of card review.
- One module per 1.5 weeks on average. 16 modules with 4 buffer weeks = 20 weeks.
- Heavy tier modules get two weeks each.
- Never start a new module with more than 60 cards due.
- Every 4th week is a consolidation week: no new module, only lab reviews with new seeds plus one unseen drill.

## SOURCES
- https://kubernetes.io/blog/2023/02/14/kubernetes-katacoda-tutorials-stop-from-2023-03-31/
- https://github.com/Piotr1215/killercoda-cli
- https://github.com/iximiuz/labctl
- https://exercism.org/docs/building/tooling/cli
- https://github.com/eficode-academy/git-katas
- https://overthewire.org/wargames/bandit/
- https://pypi.org/project/textual/
- https://pypi.org/project/fsrs/
- https://containerlab.dev/install/
- https://netlab.tools/release/
- https://github.com/KatharaFramework/Kathara
- https://github.com/bats-core/bats-core
- https://wiki.wireshark.org/SampleCaptures
