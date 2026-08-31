# netcourse

A terminal course on practical networking, for system administrators who already
know the OSI model and the TCP/IP stack and want the middle stage: the part where
you stop reciting protocols and start fixing things.

Everything runs locally in Docker. No cloud, no accounts, no hosted sandbox. After
the first image build it works with no internet at all.

## Install

    cd netcourse
    uv sync                          # creates .venv and installs everything
    uv run nc doctor --build-image   # builds the lab image, then checks the box

The image build takes a few minutes once. It produces `netcourse/lab:1`, a Debian
node with the whole diagnostic toolkit inside. After that the course works offline.

Docker must be running:

    sudo systemctl start docker

## Use

    uv run nc                     # the GUI, in your browser
    uv run nc tui                 # the full-screen terminal app
    uv run nc --no-tui            # line mode, for a dumb terminal
    uv run nc list                # modules, labs and item counts
    uv run nc doctor              # preflight, plus cleanup of orphaned lab containers
    uv run nc validate            # check content against the authoring contract
    uv run nc lab m02.lab.build   # bring one lab up, verify it, tear it down
    uv run nc lab m02.lab.build --keep    # leave it running so you can poke at it
    uv run nc export              # write a plain JSON snapshot of your progress

`uv run` resolves the environment every time, so there is nothing to activate and
nothing to remember. If you would rather have a bare `nc` on your PATH:

    uv tool install --editable .
    nc

Bare `nc` serves the GUI on 127.0.0.1:8642 and opens your browser. Everything
the terminal app does works there with a mouse: the module table, the hint
ladder, the drill queue, and the lab shell, which runs as a real PTY inside the
page. The header carries three status lights - docker, image, labs - and a
banner under it says what is wrong and how to fix it, so "docker is not
running, start it with: sudo systemctl start docker" appears before you have
sunk time into a lab that cannot start. The doctor page can build the lab image
and clean up orphan containers with a click. `nc gui --port N --no-browser`
changes the port or leaves the browser alone.

## How a lab works

A lab node is a container started with `--network none`, so it boots with nothing
but loopback. Links are veth pairs created on the host and immediately moved into
the containers. A bridged segment puts its bridge inside a hidden switch container.
Nothing is ever left in your host network namespace, and no lab writes your
firewall or routing table.

You press Enter, the app hands the real terminal to a shell inside the node, and
you work. Real `nft`, real `ip`, real `tcpdump`, real readline. Ctrl+D returns to
the app and the verifier runs automatically:

    ok    forward-policy-drop      chain forward policy is drop
    ok    established-related      conntrack rule present
    FAIL  dmz-to-trust             reachable, must be blocked
    ok    dnat-published           203.0.113.1:8431 -> 10.20.0.10:80
    score 3/4

Teardown runs on exit, on abandon and on signal. If the app is killed outright, a
reaper removes every stray lab container at the next start.

## Hints

Every question and every lab carries three hints and a full solution, all hidden
until you ask.

    hint 1   names the layer or the concept. No syntax.
    hint 2   names the exact tool, table or field. No values.
    hint 3   the structure, with your own values, still needing you to type something.
    answer   the full worked solution and why it is right.

Revealing costs credit: 1.0, then 0.8, 0.55, 0.3, and 0.0 for the solution. Hints
1 and 2 open instantly. Hint 3 and the answer ask you to type one line about what
you tried, and to wait ten seconds. That is not a punishment. It is there so that
reaching for the answer is a decision rather than a reflex.

Anything you miss, or lean on past the first hint, goes into the drill queue.
`nc drill` reshuffles those. A clean solve removes an item from the queue.

Lab parameters are derived from a per-learner seed, so your addresses and ports
are yours. An answer copied from somewhere else will not fit.

## Layout

    src/netcourse/core/     engine: content, seed, reveal, grade, state, sandbox, runner
    src/netcourse/ui/       the GUI server, the full-screen app and the plain driver
    src/netcourse/lab/      lib.sh, sourced by every verifier
    content/mNN-slug/       one directory per module
    docker/Dockerfile.lab   the lab node image
    docs/AUTHORING.md       the contract every module must satisfy
    tests/                  core tests, content contract tests, the lab gate

## Testing

    uv run pytest tests/python -q    # engine, content contract, UI, sandbox
    bash tests/gate.sh               # the whole thing, including all 30 lab gates

The GUI has a browser test that clicks through every screen and button:

    uv run nc --state /tmp/nc-e2e gui --no-browser --port 8653 &
    uv run python tests/e2e/e2e_gui.py --with-lab

Run it against a scratch state dir, never your own progress. Without docker it
still passes, minus the lab flow, and checks that the error banner says so.

That second gate is the important one. A lab that passes without its solution is a
broken verifier, and a broken verifier is worse than none, because it tells you
that you understand something you do not.

## What is in it

Ten modules, 105 questions, 30 labs, about 20 hours. Every lab has a guided walk,
a build-from-spec, and a break-fix drill on the clock.

    m01  Lab primer and the packet path                            1.0 h
    m09  VLANs: tagged, untagged and trunks                        2.0 h
    m10  Switches: bridges, MAC tables, STP and link aggregation   2.0 h
    m02  nftables from blank                                       2.5 h
    m03  NAT and conntrack                                         2.5 h
    m04  Capture literacy                                          2.5 h
    m05  MTU, PMTUD and MSS clamping                               1.5 h
    m06  Sockets, queues and kernel counters                       2.0 h
    m07  The DNS resolution path                                   2.0 h
    m08  TLS and PKI in practice                                   2.0 h

Deliberately out: dynamic routing (OSPF, BGP, FRR), bonding beyond the concept,
Kubernetes and cloud constructs, QoS beyond netem as a lab tool, IDS and IPS, mail.
See `research/` for the full topic maps those decisions were cut from, and
`research/03-practice-materials.md` for where to go next.

## Honest limits

Two things cannot be reproduced in a container, and the course says so rather than
faking them:

- **Conntrack table exhaustion.** `nf_conntrack_max` is read-only in any non-init
  network namespace, at any capability level. m03 teaches the counter and the
  symptom, and demonstrates SNAT port exhaustion instead, which is reproducible.
- **A broadcast storm from disabling STP.** An Ethernet frame has no TTL, so the
  storm would be unbounded on your own machine for as long as the lab is open.
  m10 teaches it, and rejects turning STP off as a *fix*, but does not inject it.
