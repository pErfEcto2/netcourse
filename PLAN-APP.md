# App plan: language, architecture, UI

## 1. Language and runtime

DECISION: Python 3.14 + uv.

Reasons:
- uv and Python 3.14.7 are already on the box. One command installs the app and pins the version.
- The bottleneck is content volume, not UI code. Python authors YAML, Markdown, SQLite and
  subprocess plumbing with the least ceremony.
- The grading layer is bash + jq no matter what language the app is in, because the checks must
  run inside a container. So a "fast" language buys nothing at the point where speed would matter.
- Textual 8.2.8 confirms Python 3.14 support and ships a pure-python wheel. Its `App.suspend()`
  is the exact primitive the lab shell needs.

Rejected:
- Go + Bubble Tea v2. Single static binary is the only real win. Costs more code for the same UI,
  and weaker Markdown/YAML tooling for a content-heavy app.
- Bash + fzf. No state model. Hint gating and partial-credit grading get painful fast.
- Node. No advantage here, and adds a runtime the box does not need.

Install:
```bash
uv init netcourse && cd netcourse
uv python pin 3.14
uv add textual rich pyyaml jsonschema
uv add --dev pytest ruff textual-dev
uv tool install --editable .     # puts `nc` on PATH
```
Runtime deps stay at four. All pure python. `uv.lock` is generated locally and not committed, so `uv sync` resolves fresh from pyproject.toml
and offline after the first resolve.

## 2. Architecture

Core is UI-agnostic. The UI is a driver on top. This keeps a plain fallback possible and keeps the
grading logic testable without a terminal.

```
src/netcourse/
  core/
    content.py   load MD+YAML, validate against JSON Schema, compile to state/content.json
    seed.py      derive per-learner lab parameters from one stored seed
    grade.py     answer kinds: choice, regex, numeric_multi, state
    reveal.py    hint ladder, cost table, think-timer gate
    sched.py     review queue
    state.py     sqlite: attempts, reveals, labs, runs, days, modules
    sandbox.py   docker: build image, start topology, wire veth, exec shell, teardown
    runs.py      run registry + reaper for orphaned containers
    doctor.py    preflight: docker up, image present, kernel modules, disk
  ui/
    tui/         Textual driver
    plain.py     line-mode driver, same core
  schema/        item.schema.json, lab.schema.json
```

Rule: no `core/` module imports anything from `ui/`. Enforced by a ruff lint rule and one test.

## 3. Content and grading

- Lesson prose: Markdown with YAML frontmatter.
- Every question and lab: YAML, one file per module.
- Compiled to `state/content.json` keyed by content hash. Hash change reschedules the item.
- All items validated against JSON Schema in CI, so a broken hint ladder never ships.

Answer kinds:
- `choice`   multiple choice
- `regex`    predict-the-output, fill-in
- `numeric_multi`  subnetting, MTU math; tolerance and IP normalisation
- `state`    learner writes a command, the app runs it in the container, then checks resulting STATE

Never grade the command string. Grade what the box looks like afterwards.

## 4. Hint and answer reveal

Three levels, strictly non-overlapping, plus a full solution.
- h1 orientation: names the layer or concept. Zero syntax.
- h2 method: names the exact tool, table or field. No values.
- h3 scaffold: the structure with the learner's values blanked.
- solution: full worked answer plus why.

Only revealed levels are mounted in the widget tree. The next level is never in the DOM.
In compiled content, `solution` and `hints[2]` are rot13 with an `!enc:` prefix, so grep or `less`
on the repo cannot spoil an item by accident.

Cost, recorded per attempt:

| Reveal | Score | Effect |
|---|---|---|
| none | 1.00 | counts |
| h1 | 0.80 | counts |
| h2 | 0.55 | no advance |
| h3 | 0.30 | streak reset |
| solution | 0.00, "studied" | re-asked within 2 days with a new seed |

h1 and h2 are instant. h3 and the solution need a 10 s think-timer plus one typed line saying what
you tried. Cheap to satisfy, expensive enough to stop reflex-pressing.

In labs, a hint attaches to a single failing check. It can never reveal a check you have not yet
tripped.

## 5. Lab lifecycle (docker)

1. `doctor` preflight: docker responds, base image present, disk free.
2. `topo.sh up` starts N containers with `--network none`, label `nc.run=<id>`,
   caps NET_ADMIN and NET_RAW, per-node `--sysctl` as required.
3. veth pairs created on the host, both ends immediately moved into container namespaces.
   Nothing is left in the host namespace.
4. App suspends. `docker exec -it nc<id>-r1 bash` with a marked prompt.
5. Ctrl+D returns. App runs `check.sh`, parses `CHECK ok|fail|skip <id> <weight> <msg>` lines.
6. Pass at score >= 0.9 with every weight-3 check green. Every lab carries at least one NEGATIVE
   check, so an allow-all ruleset cannot pass.
7. Teardown on exit, reset, abandon, SIGINT and SIGTERM. Reaper clears orphans at next start.

Host safety: no lab writes host nft tables, host routes or host interfaces. Setup aborts if the
current network namespace is the host one.

## 6. UI

Layout: header shows course progress and current module. Body is the screen. Footer always lists
the live key bindings, so nothing has to be memorised.

Screens: Today, Modules, Lesson reader, Practice, Lab, Review, Stats, Doctor.

Bindings, one set everywhere:
- global: `?` help, `q` back, `Q` quit, `/` jump to any module or item, `d` doctor
- reader: `j/k` scroll, `space` page, `n` next section, `Enter` answer a predict-stop
- practice: `Enter` submit, `h` hint, `a` answer, `e` explain, `r` retry new seed, `s` skip
- lab: `Enter` shell, `v` verify, `h` hint, `n` switch node, `x` reset, `X` abandon
- review: `space` flip, `1-4` rate, `u` undo

Colour: status only. Green pass, red fail, yellow pending, dim for hidden content. Use Textual
theme variables, never hardcoded hex, so light and dark terminals both work.
