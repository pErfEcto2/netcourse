# TERMINAL NETWORK COURSE - APP DESIGN (REVISED, HOST-FITTED)

Verified against the target host: Python 3.14.7, uv, docker, fzf, jq, tshark, nft, ip, ss present; tmux absent. Textual 3.14 support confirmed from PyPI metadata.

## PART 2 - ASSESSMENT, CONTENT SCHEMA, REVEAL MECHANICS

### 2.1 Format choice

| Format | Hand-authoring prose | Structured hints/checks | Machine read | Verdict |
|---|---|---|---|---|
| YAML | good (block scalars, comments) | good | pyyaml needed; YAML 1.1 traps (`no`->False, sexagesimals) | CHOSEN for items |
| TOML | fair | poor once nested | stdlib tomllib is read-only in 3.14, no writer | config only |
| JSON | bad (no comments, no multi-line) | good | stdlib | compiled cache only |
| MD + frontmatter | best for lessons | bad (fragile custom section parser) | 2 parsers | CHOSEN for lesson prose |

DECISION: lesson prose in Markdown with YAML frontmatter; every question/lab item in YAML; compile both into `state/content.json` on load, keyed by content hash. Authors touch YAML/MD only; the app reads compiled JSON. Guard the YAML traps: `yaml.safe_load`, quote every answer string, validate every item against a JSON Schema in CI with `jsonschema`.

### 2.2 Item schema

Shared keys: `id, type, module, difficulty(1-5), tags[], timebox_s, seed_vars, prompt, given, answer, hints[3], solution, explain, srs`.

Example - theory MCQ:
```yaml
- id: m01.q03
  type: mcq
  difficulty: 2
  tags: [netns, tooling]
  timebox_s: 45
  prompt: "A veth pair has one end in netns `red`. Where does the peer live by default?"
  choices:
    a: "In netns red as well"
    b: "In the namespace where `ip link add` ran"
    c: "In the init namespace always"
    d: "It has no peer until `ip link set` is run"
  answer: {kind: choice, value: b}
  hints:
    - "Creation and placement are two separate operations."
    - "`ip link add ... type veth peer name ...` creates BOTH ends at once, in one place."
    - "Both ends appear in the creating namespace; you then move one with `ip link set X netns red`."
  solution: |
    Both ends are created in the caller's namespace. Moving one end is a second step:
    ip link add v0 type veth peer name v1 && ip link set v1 netns red
  explain: "Peers are moved, never born apart. This is why a half-moved pair looks 'missing'."
  srs: {deck: cards, card_ids: [m01.c07]}
```

Example - write the command (graded on state, not string):
```yaml
- id: m06.w02
  type: write_command
  difficulty: 3
  tags: [nftables, nat]
  timebox_s: 300
  seed_vars: {port: "int:8000-8999"}
  prompt: "In netns `lab-r1`, publish 10.20.0.10:80 on the router's 203.0.113.1:{{port}}."
  answer:
    kind: state
    verify: |
      nft -j -n list ruleset | jq -e '[..|.dnat?|select(.!=null)]|length>0' >/dev/null &&
      ip netns exec lab-cli curl -s -m2 -o /dev/null http://203.0.113.1:{{port}}
  hints:
    - "You need a chain in the nat table hooked before routing decides the destination."
    - "table ip nat { chain prerouting { type nat hook prerouting priority dstnat; } }"
    - "Add: nft add rule ip nat prerouting tcp dport {{port}} dnat to 10.20.0.10:80"
  solution: |
    nft add table ip nat
    nft add chain ip nat prerouting '{ type nat hook prerouting priority dstnat; policy accept; }'
    nft add rule  ip nat prerouting tcp dport {{port}} dnat to 10.20.0.10:80
  explain: "dstnat priority (-100) puts the rewrite before the routing decision."
```

Example - numeric/subnetting:
```yaml
- id: m03.n11
  type: numeric
  difficulty: 3
  tags: [vlsm, ipv4]
  timebox_s: 90
  seed_vars: {base: "cidr:10.0.0.0/16", need: "int:3-6"}
  prompt: "Split {{base}} into {{need}} equal subnets. Give the new prefix length and the FIRST usable host of subnet #3."
  answer:
    kind: numeric_multi
    fields:
      prefix: {value: "computed:ceil_pow2({{need}})", tolerance: 0}
      first_host: {value: "computed:subnet_n({{base}},{{need}},3).first", normalize: ip}
  hints:
    - "How many bits do you need to borrow to get at least {{need}} pieces?"
    - "2^n >= {{need}}. Add n to the /16."
    - "n bits borrowed -> /{{16+n}}. Block size = 2^(32-prefix). Subnet #3 starts at 2 blocks in."
  explain: "Always round the count UP to a power of two."
```

Example - predict the output:
```yaml
- id: m07.p05
  type: predict_output
  difficulty: 4
  tags: [tcp, pmtud, mtu]
  timebox_s: 180
  given: |
    lab-h1 (mtu 1500) -- r1 -- (mtu 1400) -- lab-h2
    r1 forward chain drops icmp type 3.
    $ ip netns exec lab-h1 curl -m 5 -sS -o /dev/null http://10.20.0.10/10MB.bin
  prompt: "What does curl print, and what does `tcpdump -nn -i eth0 'tcp'` show on h1?"
  answer:
    kind: regex
    value: '(?is)(timed out|Operation timed out|28).*(retransmi|same segment|no ack)'
  hints:
    - "The handshake is small. The data is not."
    - "Blocking ICMP type 3 code 4 removes the only signal that would shrink the segment."
    - "Handshake succeeds, then full-size segments vanish silently and retransmit until curl times out."
  solution: "curl exits 28 (operation timed out). Capture shows SYN/SYN-ACK/ACK, then repeated identical full-size data segments with no ACKs: a PMTUD blackhole."
  explain: "Symptom signature: small requests work, big transfers hang. Suspect MTU plus filtered ICMP."
```

Example - config fix:
```yaml
- id: m05.f01
  type: config_fix
  difficulty: 3
  tags: [dns, resolver]
  timebox_s: 420
  file: broken/unbound.conf
  prompt: "Clients in 10.20.0.0/24 get REFUSED. Fix the config. Do not open the resolver to the world."
  answer: {kind: state, verify: "checks/m05_f01.sh"}
  hints:
    - "REFUSED is an authorization answer, not a failure. Something decides you are not allowed."
    - "Look at `access-control:` and at what `interface:` is bound to."
    - "Add `access-control: 10.20.0.0/24 allow` and bind `interface: 10.20.0.1`."
  explain: "REFUSED = policy. SERVFAIL = it tried and failed. NXDOMAIN = it succeeded, nothing there."
```

Example - lab with verifier attached:
```yaml
- id: m06.lab.free
  type: lab
  difficulty: 4
  tags: [nftables, nat, conntrack, segmentation]
  tier: t2                          # t0 none | t1 rootless netns | t2 root netns | t3 docker
  timebox_s: 5400
  seed_vars: {octet: "int:10-200", port: "int:8000-8999"}
  topo: topo/three-zone.sh
  scripts: {setup: setup.sh, check: check.sh, teardown: teardown.sh}
  prompt: |
    Zones: trust 10.{{octet}}.1.0/24, dmz 10.{{octet}}.2.0/24, wan 203.0.113.0/24.
    Requirements: trust->dmz http only; dmz->trust nothing; both egress via masquerade;
    publish dmz web on 203.0.113.1:{{port}}. No rule may use `policy accept`.
  hints:
    - "Four requirements, four kinds of rule: forward-allow, forward-deny, postrouting, prerouting."
    - "Set `policy drop` on forward FIRST, then add what you allow. Do not forget the conntrack established/related rule."
    - "Skeleton: table inet fw { chain forward { type filter hook forward priority 0; policy drop; ct state established,related accept; iifname trust oifname dmz tcp dport 80 accept; } }"
  solution: solutions/m06_free.nft
  explain: "Default-drop plus one established/related rule is the whole of stateful firewalling."
  srs: {deck: labs, retention: 0.80, review_after_days: [30, 90]}
```

Question types kept: mcq (max 25 percent of a quiz), fill, predict_output, pcap, config_fix, write_command, order_steps, numeric. Rule for all: grade the resulting STATE or the extracted FIELD, never the command string.

### 2.3 Lab auto-grading patterns

```bash
wait_for() { local d=$((SECONDS+${2:-10})); until eval "$1"; do (( SECONDS < d )) || return 1; sleep 0.3; done; }
ip -n "$NS-r1" -j route show | jq -e '[.[]|select(.dst=="10.20.0.0/24")]|length==1' >/dev/null
ip netns exec "$NS-r1" nft -j list ruleset | jq -e '.nftables[]?.chain?|select(.name=="forward" and .policy=="drop")' >/dev/null
ip netns exec "$NS-h1" ss -H -tlnp | awk '$4 ~ /:8080$/{f=1} END{exit !f}'
# NEGATIVE check is mandatory - "allow all" must not pass the lab
ip netns exec "$NS-dmz" nc -z -w2 10.20.0.5 22 && emit fail dmz-to-trust 3 "reachable, must be blocked"
# grade the wire, not the config
ip netns exec "$NS-r1" timeout 6 tcpdump -w "$LAB_DIR/v.pcap" -i eth1 -nn icmp &
ip netns exec "$NS-h1" ping -c3 -s1600 10.20.0.10 >/dev/null; wait
tshark -r "$LAB_DIR/v.pcap" -Y 'icmp.type==3 && icmp.code==4' -T fields -e frame.number | grep -q .
```

Anti-copy: all lab parameters derive from `LAB_SEED`. bats-core (1.13.0) is the CI harness proving each check.sh fails on a broken lab and passes on solutions/.

### 2.4 Spaced repetition

FSRS, not SM-2: `fsrs` 6.3.2 (released 2026-08-09, pure-python wheel, only runtime dep typing-extensions), same algorithm Anki defaults to since 23.10. Two decks, one scheduler: cards at desired retention 0.90, 10-15 min/day, max 8 new/day; labs at 0.80, max 1 lab review/week, item = lab id plus a fresh seed.

Cards hold atoms recallable in under 10 s. Labs hold everything else. If the answer is longer than one line, it is a lab.

### 2.5 REVEAL MECHANICS AND ANTI-CHEAT-YOURSELF

Graded hints, three levels, strictly non-overlapping:
- h1 = orientation (names the layer or concept, zero syntax)
- h2 = method (names the exact tool, table, or field, no values)
- h3 = scaffold (structure with the learner's values blanked)
- then `solution` = full worked answer

Each level lives in its own list element and is rendered in its own widget instance; the app never has the next level's text mounted. Nothing is concatenated.

Cost, recorded and applied:

| Reveal | Score multiplier | FSRS rating | Mastery effect |
|---|---|---|---|
| none, inside timebox | 1.00 | Easy or Good | counts toward streak |
| h1 | 0.80 | Good | counts toward streak |
| h2 | 0.55 | Hard | streak frozen, no advance |
| h3 | 0.30 | Again | streak reset to 0 |
| full solution | 0.00, marked "studied" | Again | streak reset, re-ask forced within 2 days with a new seed |

The SRS coupling does the re-queueing for free: a lower rating shortens the interval.

Friction before the big reveals, not lockout. h1 and h2 are instant. h3 and the full solution require two things: a 10 s think-timer (the key is inert until it elapses, shown as a countdown), and a typed one-line attempt or hypothesis stored in `attempts.hypothesis`.

Session hint budget: 5 free hints per practice session. Beyond that, each extra hint costs one correct review card first.

Accidental-spoiler protection: in compiled content.json, `solution` and `hints[2]` are stored rot13-encoded with a `!enc:` prefix. Not security; it stops a learner who opens the file in `less` or greps the repo from burning an item by accident. Plain YAML source stays readable for the author.

Reveal telemetry drives the plan: `reveals(item_id, level, ts, elapsed_ms)` feeds a weekly report. Reveal rate above 40 percent for a module triggers a prerequisite drop-back suggestion. Under 5 percent triggers a difficulty bump.

Labs: mastery requires one no-hint solve. Hints in labs cost a `check.sh --hints` call, which only prints the HINT line for checks that already failed, so a hint can never reveal a check the learner has not yet tripped.

## PART 3 - APP UX, VERIFIER CONTRACT, STATE, STACK

### 3.1 Screen flow and keys

```
splash/doctor -> main menu +- Continue (nc today: due reviews + next step)
                           +- Modules -> module screen +- Lesson reader -> inline predict-stops
                           |                           +- Practice runner (quiz/drill items)
                           |                           +- Lab runner -> sandbox shell -> results
                           |                           +- Module report (mastery, reveal rate)
                           +- Review (FSRS due queue, both decks)
                           +- Placement
                           +- Stats / Doctor / Settings
```

Bindings, one set, always shown in the footer:
- Global: `?` help, `q` back, `Q` quit, `Ctrl+P` command palette, `/` fuzzy jump to any module or item, `d` doctor.
- Reader: `j/k` scroll, `space` page, `n` next section, `Enter` answer the predict-stop.
- Practice: `Enter` submit, `h` next hint level, `a` reveal solution (gated by timer plus typed attempt), `e` explanation, `r` retry with a new seed, `s` skip (rated Again).
- Review: `space` flip, `1 2 3 4` = Again/Hard/Good/Easy, `u` undo last rating.
- Lab: `t` task, `Enter` enter sandbox shell, `v` verify, `h` hint, `x` reset lab, `X` abandon and teardown. Inside the shell, `Ctrl+D` returns to the app and auto-verifies.

### 3.2 How to render a lab

| Approach | Verdict |
|---|---|
| tmux split pane | REJECT. tmux is not installed, adds a dependency plus layout plumbing, app cannot own the session cleanly. |
| Embedded PTY widget inside Textual | REJECT as primary. Breaks resize, alt-screen tools (less, vim, mtr), bracketed paste. Polish later. |
| SUSPEND AND DROP (RECOMMENDED) | App renders the task card, calls Textual `App.suspend()`, execs a real shell inside the sandbox with a marked prompt `[lab m06/free - r1]$`. Ctrl+D returns, app resumes and immediately runs check.sh. Full fidelity, real readline, real tools, zero extra deps. |
| Verify-only, no shell | Too weak for network labs. |

Implementation of the drop, tier-aware:
```python
with self.suspend():                      # Textual gives the terminal back
    subprocess.run(["ip", "netns", "exec", f"{ns}-r1", "bash", "--rcfile", rcfile])
    # tier t3: ["docker", "exec", "-it", f"{run}-r1", "bash"]
```

`--no-tui` mode drives the identical core through plain prompts, for ssh and dumb terminals.

### 3.3 VERIFIER CONTRACT (EXACT)

Per lab: `setup.sh`, `check.sh`, `teardown.sh`, plus CI-only `solve.sh`.

IN (environment): `LAB_ID`, `LAB_SEED`, `LAB_DIR` (writable scratch), `LAB_NS_PREFIX` (unique per run, e.g. nc7f3a), `LAB_TIER`, `NC_RUN_ID`, `NC_STATE_DIR`.

EXIT CODES: `0` pass, `1` fail (learner), `2` environment or setup error (never counted against the learner), `3` timeout (enforced by the app), `77` unsupported tier, skip.

OUT (stdout, one record per line, whitespace-delimited, message is the rest of the line):
```
CHECK ok|fail|skip <check_id> <weight> <message>
HINT  <check_id> <text>          # only when app calls check.sh --hints, only for failed checks
SCORE <earned> <total>           # optional; app sums weights otherwise
ARTIFACT <path>                  # e.g. a pcap the app offers to open in tshark
```
stderr is diagnostics, shown folded. Emitter: `emit(){ printf 'CHECK %s %s %s %s\n' "$1" "$2" "$3" "$*"; }`

PARTIAL CREDIT: `score = sum(weight of ok) / sum(all weights)`. Lab passes at `score >= 0.9` AND every check with `weight >= 3` is ok. All negative checks carry weight 3. Per-step guided labs call `check.sh --only step3` and gate progression on that one id.

IDEMPOTENCY: check.sh is read-only and safe to run at any time, including before setup finished (it then emits fail, not 2).

CLEANUP IF THE LEARNER QUITS MID-LAB:
1. Every run writes `state/runs/<run_id>.json` with ns_prefix, pid, tier, docker label `nc.run=<run_id>`, start time.
2. Teardown triggers: normal exit, `x` reset, `X` abandon, SIGINT/SIGTERM handler, Textual app-exit hook.
3. Startup reaper: `nc doctor --reap` runs on every launch. Deletes every netns matching `^nc[0-9a-f]{4}` and every container labelled nc.run whose run_id is not in an open run file. Covers SIGKILL and reboots.
4. teardown.sh must be idempotent and may only delete objects carrying `$LAB_NS_PREFIX`. Refuse to run if that variable is empty. CI asserts: run teardown twice, both exit 0, `ip netns list | grep -c '^nc'` is 0, `docker ps -aq -f label=nc.run` is empty.
5. HOST SAFETY: no lab ever writes host nft/iptables tables or host routes. Every mutation runs under `ip netns exec` or `docker exec`. A guard at the top of setup aborts if the current netns inode equals the host's.

### 3.4 State and progress: SQLite

SQLite (stdlib sqlite3, WAL mode, single file `state/progress.db`), not JSON. Atomic across a crash mid-lab, safe with two sessions open, and "cards due today ordered by due" is one SQL statement. JSON stays as an export target: `nc export` writes a git-friendly snapshot on exit.

```sql
items(id TEXT PK, module, type, difficulty, content_hash)      -- hash change = reschedule
attempts(id INTEGER PK, item_id, ts, ok, elapsed_ms, hint_level, revealed, seed, score, hypothesis)
reveals(item_id, level, ts, elapsed_ms)
cards(item_id PK, deck, fsrs_json, due, stability, difficulty, reps, lapses)
labs(lab_id PK, seed, state, score, last_run, mastery_streak, next_review)
runs(run_id PK, lab_id, ns_prefix, pid, tier, started, closed)  -- reaper source of truth
days(date PK, minutes, cards_done, items_done)                  -- streaks
modules(id PK, state, unlocked_at, mastered_at, reveal_rate)
kv(k PK, v)                                                     -- schema_version, learner_seed
```

- RESUME: the app reopens the last `runs` row that is not closed, rebuilds the topology from topo.sh, replays setup.sh (idempotent), returns the learner to the same step. Reboot costs nothing.
- STREAK: consecutive dates in `days` with minutes >= 10. Minimum viable day = 10 min of cards.
- MASTERY PER TOPIC (tag-level, not just module): last 5 attempts carrying that tag, all with hint_level <= 1, accuracy >= 0.8, spread over >= 7 days.
- SRS PER ITEM: the whole FSRS card object is stored as JSON in cards.fsrs_json; due and stability are denormalized columns purely for indexing.

### 3.5 FINAL STACK, FITTED TO THIS HOST

TEXTUAL SUPPORTS PYTHON 3.14 - VERIFIED. textual 8.2.8 declares `Requires-Python >=3.9,<4.0` and carries the classifier `Programming Language :: Python :: 3.14`, and ships a pure-python wheel. Its runtime deps (rich, markdown-it-py, mdit-py-plugins, platformdirs, pygments, typing-extensions) are all pure python. The optional `[syntax]` extra pulls tree-sitter 0.26.0, which does publish cp314 wheels. No fallback needed. (Fallback if ever needed: rich + prompt_toolkit 3.0.53 driving the same core, since all UI sits behind one `ui/` interface.)

Also verified 3.14-ready: rich 15.0.0, pyyaml 6.0.3, prompt_toolkit 3.0.53; fsrs 6.3.2 is py3-none-any with Requires-Python >=3.10.

EXACT INSTALL:
```bash
uv init netcourse && cd netcourse
uv python pin 3.14
uv add textual==8.2.8 rich==15.0.0 pyyaml==6.0.3 fsrs==6.3.2 jsonschema
uv add --dev textual-dev pytest ruff
uv tool install --editable .        # puts `nc` on PATH
```
Commit uv.lock. No pip, no venv juggling.

SYSTEM PACKAGES. Nothing mandatory beyond what is installed. `bats-core` for verifier CI (pacman -S bats, dev-only) is the one justified addition. `bind-tools` is justified for M05 (dig is the teaching tool there). `iperf3` is optional for M12 throughput labs. tmux is explicitly NOT needed because of suspend-and-drop. containerlab, podman, libvirt, Open vSwitch, Mininet: not installed, not required; containerlab stays an optional later upgrade for M10 polish only, and it is root-equivalent even in sudo-less clab_admins SUID mode.

SANDBOX MAPPING TO THE TWO AVAILABLE BACKENDS:

| Tier | Backend | Root | Modules |
|---|---|---|---|
| t0 | none | no | subnetting, pcap reading, config reading |
| t1 | `unshare -Urn` rootless netns | no | basics; runs anywhere |
| t2 | `ip netns` + veth + bridge + nft (passwordless sudo available) | yes | primary tier, ~70 percent of labs |
| t3 | docker, containers started with `--network none` then wired by hand with veth | yes (docker group) | FRR, haproxy/keepalived, capstone |

Wiring t3 containers manually rather than using docker's own networking is deliberate: docker's default bridge hides the exact NAT and veth plumbing the course is teaching.

### 3.6 Repo layout

```
netcourse/
  pyproject.toml  uv.lock  .python-version        # pinned 3.14
  src/netcourse/
    __main__.py  app.py                           # Textual App, screens, key bindings
    ui/  screens/{menu,module,reader,practice,lab,review,stats}.py  widgets/{hint.py,checks.py}
    ui/plain.py                                   # --no-tui driver, same core
    core/  content.py schema.py grade.py sched.py state.py sandbox.py runs.py reaper.py doctor.py
    schema/item.schema.json  lab.schema.json
  content/
    m06-nftables/
      meta.yaml  lesson.md  cards.yaml  quiz.yaml
      labs/{guided,free,drill}/  lab.yaml setup.sh check.sh teardown.sh
      topo/three-zone.sh   broken/unbound.conf   pcaps/*.pcap
  solutions/m06/...                               # CI only, never installed
  tests/  bats/*.bats  python/test_grade.py test_sched.py
  placement/ gates.yaml items.yaml
  state/                                          # gitignored
    progress.db  content.json  seed  runs/*.json  labs/<run_id>/  writeups/
  docs/ authoring.md verifier-contract.md hint-style.md
```

CLI: `nc` (TUI), `nc --no-tui`, `nc today`, `nc lab m06/free [--verify|--reset]`, `nc review`, `nc placement`, `nc doctor [--reap]`, `nc export`, `nc validate` (JSON Schema over all content, run in CI).

## SOURCES
- https://pypi.org/project/textual/
- https://pypi.org/project/fsrs/
- https://faqs.ankiweb.net/what-spaced-repetition-algorithm
- https://github.com/bats-core/bats-core
- https://github.com/Piotr1215/killercoda-cli
- https://exercism.org/docs/building/tooling/cli
- https://overthewire.org/wargames/bandit/
- https://containerlab.dev/install/
- https://wiki.wireshark.org/SampleCaptures
