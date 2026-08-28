"""Core engine tests. No docker, no content, fast."""

import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src"))

from netcourse.core.grade import (  # noqa: E402
    grade_item,
    grade_numeric,
    parse_checks,
)
from netcourse.core.models import (  # noqa: E402
    Answer,
    Check,
    CheckRun,
    CheckStatus,
    Item,
    ItemType,
)
from netcourse.core.reveal import (  # noqa: E402
    HintBudget,
    RevealState,
    decode,
    encode,
    score_for,
)
from netcourse.core.seed import render, resolve, resolve_all  # noqa: E402
from netcourse.core.state import State  # noqa: E402

# ---- seeds -----------------------------------------------------------------

def test_seed_is_deterministic_per_learner_and_item():
    a = resolve_all({"port": "port:8000-8999"}, "seed-a", "m02.w01")
    b = resolve_all({"port": "port:8000-8999"}, "seed-a", "m02.w01")
    assert a == b


def test_seed_differs_between_learners():
    a = resolve_all({"port": "port:8000-8999"}, "seed-a", "m02.w01")
    b = resolve_all({"port": "port:8000-8999"}, "seed-b", "m02.w01")
    assert a != b, "two learners must not get the same lab parameters"


def test_seed_ranges_are_respected():
    for seed in ("a", "b", "c", "d", "e", "f", "g", "h"):
        assert 10 <= int(resolve("octet", seed, "x", "octet")) <= 200
        assert 8000 <= int(resolve("int:8000-8999", seed, "x", "p")) <= 8999
        assert resolve("choice:one|two|three", seed, "x", "c") in {"one", "two", "three"}


def test_cidr_seed_returns_a_subnet_of_the_base():
    import ipaddress
    net = ipaddress.ip_network(resolve("cidr:10.0.0.0/8/16", "s", "x", "n"))
    assert net.subnet_of(ipaddress.ip_network("10.0.0.0/8"))
    assert net.prefixlen == 16


def test_render_leaves_unknown_placeholders_visible():
    # A typo in content must surface, not silently vanish.
    assert render("port {{port}} and {{typo}}", {"port": "8080"}) == "port 8080 and {{typo}}"


# ---- reveal ----------------------------------------------------------------

def test_hint_ladder_costs_credit():
    state = RevealState()
    assert score_for(True, state) == 1.0
    state.open(1)
    assert score_for(True, state) == 0.8
    state.open(2)
    assert round(score_for(True, state), 2) == 0.55
    state.open(4)
    assert score_for(True, state) == 0.0


def test_wrong_answer_scores_zero_regardless_of_hints():
    state = RevealState()
    assert score_for(False, state) == 0.0


def test_deep_reveals_need_an_attempt_and_a_think_pause():
    state = RevealState()
    ok, why = state.can_open(3)
    assert not ok and "tried" in why
    state.attempted = True
    ok, why = state.can_open(3, elapsed_think_s=2)
    assert not ok and "think" in why
    ok, _ = state.can_open(3, elapsed_think_s=11)
    assert ok


def test_shallow_hints_are_never_gated():
    state = RevealState()
    assert state.can_open(1)[0]
    assert state.can_open(2)[0]


def test_solution_obfuscation_roundtrips():
    text = "nft add rule ip nat prerouting tcp dport 8080 dnat to 10.0.0.5:80"
    assert encode(text) != text
    assert decode(encode(text)) == text
    assert decode("plain text") == "plain text"


def test_hint_budget_runs_out_and_records_debt():
    budget = HintBudget(free=2)
    assert budget.spend() and budget.spend()
    assert not budget.spend()
    assert budget.owed == 1
    budget.repay()
    assert budget.owed == 0


def test_item_hint_returns_none_past_the_end():
    item = Item(id="i", module="m", type=ItemType.MCQ, prompt="p",
                answer=Answer(kind="choice", value="a"), hints=["one", "two", "three"])
    assert item.hint(1) == "one"
    assert item.hint(4) is None
    assert item.max_hint_level == 3


# ---- grading ---------------------------------------------------------------

def _item(kind, **kw):
    return Item(id="i", module="m", type=ItemType.MCQ, prompt="p",
                answer=Answer(kind=kind, **kw))


def test_choice_grading_ignores_case_and_space():
    assert grade_item(_item("choice", value="b"), " B ")
    assert not grade_item(_item("choice", value="b"), "c")


def test_exact_grading_accepts_listed_alternatives():
    item = _item("exact", value="net.ipv4.ip_forward", accept=["ip_forward"])
    assert grade_item(item, "net.ipv4.ip_forward")
    assert grade_item(item, "IP_FORWARD")
    assert not grade_item(item, "net.ipv6.conf.all.forwarding")


def test_regex_grading_is_case_and_newline_insensitive():
    item = _item("regex", value="(unreachable|no route)")
    assert grade_item(item, "ping: connect: Network is UNREACHABLE")
    assert not grade_item(item, "100% packet loss")


def test_order_grading_accepts_commas_or_spaces():
    item = _item("order", value=["c", "b", "d", "a"])
    assert grade_item(item, "c b d a")
    assert grade_item(item, "c, b, d, a")
    assert not grade_item(item, "a b c d")


def test_numeric_grading_normalises_addresses_and_honours_tolerance():
    answer = Answer(kind="numeric", fields={
        "prefix": {"value": "19", "tolerance": 0},
        "first": {"value": "10.0.64.1", "normalize": "ip"},
    })
    ok, per_field = grade_numeric(answer, {"prefix": "19", "first": "10.0.64.1"})
    assert ok and all(per_field.values())
    ok, per_field = grade_numeric(answer, {"prefix": "20", "first": "10.0.64.1"})
    assert not ok and per_field["first"] and not per_field["prefix"]


def test_unknown_kind_is_rejected_loudly():
    with pytest.raises(ValueError):
        grade_item(_item("state", verify="true"), "x")


# ---- verifier protocol -----------------------------------------------------

def test_parse_checks_reads_the_protocol_and_ignores_noise():
    out = (
        "CHECK ok policy-drop 3 forward policy is drop\n"
        "some stray echo from a check script\n"
        "CHECK fail dmz-to-trust 3 reachable, must be blocked\n"
        "HINT dmz-to-trust Order matters.\n"
        "ARTIFACT /tmp/v.pcap\n"
    )
    run = parse_checks(out, exit_code=1)
    assert len(run.checks) == 2
    assert run.artifacts == ["/tmp/v.pcap"]
    assert run.checks[1].hint == "Order matters."


def test_a_failed_critical_check_blocks_the_pass_even_at_high_score():
    run = CheckRun(checks=[
        *[Check(f"minor{i}", CheckStatus.OK, 1, "") for i in range(20)],
        Check("negative", CheckStatus.FAIL, 3, "allow-all must not pass"),
    ])
    assert run.score > 0.85
    assert not run.passed, "a weight-3 failure must block the pass"


def test_pass_requires_ninety_percent():
    run = CheckRun(checks=[Check("a", CheckStatus.OK, 9, ""), Check("b", CheckStatus.FAIL, 1, "")])
    assert run.score == 0.9 and run.passed
    run = CheckRun(checks=[Check("a", CheckStatus.OK, 8, ""), Check("b", CheckStatus.FAIL, 2, "")])
    assert not run.passed


def test_environment_error_never_counts_as_a_learner_failure():
    run = parse_checks("", exit_code=2, stderr="docker is down")
    assert run.env_error and not run.passed


def test_skipped_checks_leave_the_denominator_alone():
    run = CheckRun(checks=[Check("a", CheckStatus.OK, 2, ""), Check("b", CheckStatus.SKIP, 5, "")])
    assert run.total == 2 and run.score == 1.0


# ---- state -----------------------------------------------------------------

def test_missed_items_enter_the_drill_queue_and_a_clean_solve_clears_them(tmp_path):
    state = State(tmp_path / "p.db")
    state.record_attempt("m01.q01", "m01", ok=False, elapsed_ms=1000, hint_level=0, score=0.0)
    assert [d["item_id"] for d in state.drill_items()] == ["m01.q01"]
    state.record_attempt("m01.q01", "m01", ok=True, elapsed_ms=900, hint_level=0, score=1.0)
    assert state.drill_items() == []


def test_leaning_on_deep_hints_also_queues_the_item(tmp_path):
    state = State(tmp_path / "p.db")
    state.record_attempt("m01.q02", "m01", ok=True, elapsed_ms=1000, hint_level=2, score=0.55)
    assert [d["item_id"] for d in state.drill_items()] == ["m01.q02"]


def test_one_hint_is_not_enough_to_queue_an_item(tmp_path):
    state = State(tmp_path / "p.db")
    state.record_attempt("m01.q03", "m01", ok=True, elapsed_ms=1000, hint_level=1, score=0.8)
    assert state.drill_items() == []


def test_lab_records_keep_the_best_score_and_count_attempts(tmp_path):
    state = State(tmp_path / "p.db")
    state.record_lab("m01.lab.build", "m01", 0.4, False, hint_level=2)
    state.record_lab("m01.lab.build", "m01", 1.0, True, hint_level=0)
    status = state.lab_status("m01.lab.build")
    assert status["passed"] and status["score"] == 1.0 and status["attempts"] == 2


def test_clean_pass_requires_no_hints(tmp_path):
    state = State(tmp_path / "p.db")
    state.record_lab("m01.lab.guided", "m01", 1.0, True, hint_level=1)
    assert not state.lab_status("m01.lab.guided")["clean_pass"]


def test_open_runs_drive_the_reaper(tmp_path):
    state = State(tmp_path / "p.db")
    state.open_run("run1", "m01.lab.build", "ncab12")
    state.open_run("run2", "m01.lab.drill", "nccd34")
    assert state.open_run_ids() == {"run1", "run2"}
    state.close_run("run1")
    assert state.open_run_ids() == {"run2"}


def test_export_is_a_complete_snapshot(tmp_path):
    state = State(tmp_path / "p.db")
    state.record_attempt("m01.q01", "m01", True, 1000, 0, 1.0)
    path = state.export_json(tmp_path / "out.json")
    import json
    data = json.loads(path.read_text())
    assert data["attempts"] and data["schema_version"] >= 1


# ---- loader fault tolerance ------------------------------------------------

def _write_module(root, mid, *, with_check=True):
    """Minimal but valid module on disk."""
    d = root / f"{mid}-x"
    (d / "labs" / "build").mkdir(parents=True)
    (d / "meta.yaml").write_text(
        f"id: {mid}\ntitle: T\norder: 1\nhours: 1\ndeps: []\noutcome: Do a thing.\n")
    (d / "lesson.md").write_text("body")
    (d / "labs" / "build" / "topo.yaml").write_text("nodes:\n  h1: {}\nentry: h1\n")
    (d / "labs" / "build" / "lab.yaml").write_text(
        f"id: {mid}.lab.build\nkind: build\ntitle: T\nprompt: p\n"
        "seed_vars: {octet: octet}\n"
        "hints: [one, two, three]\nsolution: s\n")
    if with_check:
        (d / "labs" / "build" / "check.sh").write_text("#!/usr/bin/env bash\ntrue\n")
    return d


def test_one_broken_module_does_not_take_down_the_whole_course(tmp_path):
    """A half-written module must not make the app unusable."""
    from netcourse.core.content import load_course
    _write_module(tmp_path, "m01", with_check=True)
    _write_module(tmp_path, "m02", with_check=False)  # mid-write: no check.sh
    course = load_course(tmp_path)
    assert [m.id for m in course.modules] == ["m01"]
    assert len(course.errors) == 1 and "m02" in course.errors[0]


def test_strict_loading_still_raises(tmp_path):
    """nc validate wants the failure, not a silent skip."""
    from netcourse.core.content import ContentError, load_course
    _write_module(tmp_path, "m02", with_check=False)
    with pytest.raises(ContentError):
        load_course(tmp_path, strict=True)


def test_validate_reports_every_broken_module_not_just_the_first(tmp_path):
    from netcourse.core.content import validate
    _write_module(tmp_path, "m02", with_check=False)
    _write_module(tmp_path, "m03", with_check=False)
    problems = validate(tmp_path)
    assert len(problems) >= 2
    assert any("m02" in p for p in problems) and any("m03" in p for p in problems)
