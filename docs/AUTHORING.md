# Authoring contract

Read `content/m01-packet-path/` alongside this. It is the reference module and it
passes every gate. Copy its shape.

## Module layout

    content/mNN-slug/
      meta.yaml
      lesson.md
      quiz.yaml
      labs/guided/  lab.yaml topo.yaml check.sh solve.sh teardown.sh [setup.sh]
      labs/build/   same
      labs/drill/   same, plus setup.sh which injects the fault

## meta.yaml

    id: m02                 # must match the mNN in the directory name
    title: nftables from blank
    order: 2
    hours: 2.5
    deps: [m01]
    outcome: >-
      One sentence, starting with a verb, describing what the learner can DO.

## lesson.md

Plain Markdown. 700 to 1200 words. Prose, not bullet soup. It exists to make the
lab possible, nothing more. Show real command output where it makes a point.
No headings deeper than `##`. No em dashes, no en dashes, ASCII quotes only.

## quiz.yaml

A list of items. 8 to 12 per module. Every item needs exactly 3 hints and a
solution, or `nc validate` rejects it.

Required keys: id, type, prompt, answer, hints (3), solution.
Optional: difficulty (1-5), tags, timebox_s, given, explain, seed_vars, choices, steps.

Types and their answer kinds:

    mcq             answer: {kind: choice, value: b}     needs `choices:` map, >= 2
    fill            answer: {kind: exact, value: "...", accept: ["..."]}
    predict_output  answer: {kind: regex, value: "..."}   put the scenario in `given:`
    numeric         answer: {kind: numeric, fields: {name: {value: "19", tolerance: 0}}}
                    use normalize: ip for addresses
    order_steps     answer: {kind: order, value: [c, b, d, a]}  needs `steps:` map
    write_command   answer: {kind: state, node: r1, verify: "shell snippet"}
    pcap            answer: {kind: regex, value: "..."}
    config_fix      answer: {kind: state, node: r1, verify: "shell snippet"}

Never grade a command by string comparison. `write_command` runs what the learner
typed in the node named by `answer.node`, then runs `answer.verify` there; exit 0
means correct. Any command that reaches the state is accepted.

## The hint ladder

Three levels, strictly non-overlapping. This is the part reviewers get wrong.

    hint 1  ORIENTATION  names the layer or the concept. Zero syntax. No tool names.
    hint 2  METHOD       names the exact tool, table, or field. No values.
    hint 3  SCAFFOLD     the structure, with the learner's own values in place.
    solution             the full worked answer, plus why it is right.

Hint 2 must still be useful to someone who read hint 1, and must not repeat it.
Write hint 3 so that a learner who reads it still has to type something.

## topo.yaml

    nodes:
      h1: {}
      r1:
        sysctls: {net.ipv4.ip_forward: "1"}
        cap_add: [NET_BIND_SERVICE]
    segments:                       # bridged L2 segment, bridge lives in a hidden switch container
      trust:
        members: {h1: "10.{{octet}}.1.10/24", r1: "10.{{octet}}.1.1/24"}
    links:                          # point to point veth
      - {a: r1, b: h2, a_ip: "10.{{octet}}.2.1/24", b_ip: "10.{{octet}}.2.10/24", mtu: 1400}
    routes:
      h2: [{to: "default", via: "10.{{octet}}.2.1"}]
    entry: h1

Interfaces are named eth0, eth1 ... in the order the node appears, segments first
then links. Omit an ip to leave that side unconfigured for the learner.

## Seeded parameters

    seed_vars:
      octet: octet                  # 10..200
      port: "port:8000-8999"
      net: "cidr:10.0.0.0/8/16"
      fault: "choice:forward|route|link"

Use `{{name}}` in prompt, hints, solution, explain, topo.yaml and check.sh (via
`$NC_VAR_name`). Every lab must use at least one seeded parameter so a copied
answer from elsewhere does not fit.

## Verifier contract

`check.sh` runs ON THE HOST, not in a container. Source the library first:

    source "${NC_LIB:?}" "$@"

Helpers it gives you:

    n <node> <cmd...>      host binary inside the node's netns. PREFER THIS in checks:
                           it does not depend on what is installed in the image.
    dsh <node> "<script>"  bash inside the container, the way the learner sees it
    emit <ok|fail|skip> <id> <weight> <message>
    hint <id> <text>       printed only with --hints, only for checks that failed
    reachable <node> <ip> [port]
    wait_for "<snippet>" <seconds>     poll, never sleep a fixed time
    refute <id> <weight> <msg> <cmd...>   passes when the command FAILS
    finish                 call last; sets the exit code

Env available: `LAB_ID LAB_SEED LAB_DIR LAB_NS_PREFIX NC_RUN_ID NC_LIB LAB_ROOT`
plus one `NC_VAR_<name>` per seed variable.

Exit codes: 0 pass, 1 fail, 2 environment error, 3 timeout. `finish` handles 0 and 1.

Weights: 1 minor, 2 normal, 3 critical. A lab passes at score >= 0.9 with every
weight-3 check green.

### Every lab needs a negative check

At least one check, weight 3, that must FAIL for a wrong-but-passing solution.
Without it, "allow everything" passes your lab. Real examples from m01:

    r1 must route, not bridge          (reject a bridge that makes pings work)
    h1 must stay on its own segment    (reject a second address that skips the router)

### The lab must be solvable the way a learner would solve it

`check.sh` and `solve.sh` run in the HOST namespace and use `n <node>`, which
reaches into the node with host binaries. The learner does not have that. They are
inside the container, with `docker exec`.

So a lab can be green in CI and impossible by hand. The case that already bit us:
Docker mounts `/proc/sys` read-only, so `sysctl -w` fails inside a node even as
root, while `n r1 sysctl -w ...` from the host succeeds. If your lab asks the
learner to change a sysctl, the node must grant it:

    nodes:
      r1:
        sysctls: {net.ipv4.ip_forward: "0"}
        cap_add: [SYS_ADMIN]

The sandbox remounts `/proc/sys` read-write on any node with SYS_ADMIN, so the
learner just runs `sysctl -w` and it works. Two tests in `tests/python/test_content.py`
enforce this. Before you ship a lab, solve it once the learner's way:

    python3 -m netcourse lab <id> --keep
    docker exec -it <prefix>-<node> bash      # now solve it by hand

### solve.sh

CI only, never shipped to the learner. It must make `check.sh` pass. The gate in
`tests/run_labs.sh` asserts both directions:

    lab without solve.sh  ->  must FAIL
    lab with solve.sh     ->  must PASS

A lab that passes unsolved is a broken verifier. That is worse than no verifier,
because it tells the learner they understand something they do not.

## Cleaning up after yourself

Tear down by YOUR OWN run, never by the label. This sweep looks convenient and is
a trap:

    docker rm -f $(docker ps -aq --filter label=nc.run)     # DO NOT

It removes every lab container on the machine, including topologies another
session, another author, or a running gate has up at that moment. It produces
false failures in work that is perfectly fine, and it is the same blast-radius
mistake this course teaches against. It has already cost us one contaminated test
run.

Look first, then remove by exact name:

    docker ps --filter label=nc.run --format '{{.Names}} {{.Label "nc.run"}}'
    docker rm -f <the exact names from your own run>

Better still, let the app do it. Every lab tears its own topology down on exit
unless you passed `--keep`, and `nc doctor` reaps genuinely orphaned runs while
sparing anything younger than five minutes.

If you start a container by hand for a quick probe, give it a name you will
recognise and remove it yourself. Unlabelled containers are invisible to the
reaper on purpose, so nothing of yours is ever killed by surprise, which also
means nothing cleans them up for you.

## Testing your work

    PYTHONPATH=src python3 -m netcourse validate       # schema and hint ladder
    PYTHONPATH=src python3 -m netcourse lab m02.lab.build           # expect fail
    PYTHONPATH=src python3 -m netcourse lab m02.lab.build --solve   # expect pass
    PYTHONPATH=src python3 -m netcourse lab m02.lab.build --keep    # leave it up to poke at
    bash tests/run_labs.sh                              # the whole gate

## House style

- No em dashes, no en dashes. Hyphen-minus only.
- ASCII quotes only: " and '. Never curly quotes, never guillemets.
- British or American spelling, pick one and hold it.
- Address the learner as "you". Do not say "we".
- No exclamation marks. No "simply", "just", "obviously".
