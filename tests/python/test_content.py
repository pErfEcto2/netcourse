"""Content tests. Every shipped module must satisfy the authoring contract."""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src"))

from netcourse.core.content import load_course, validate  # noqa: E402
from netcourse.core.models import ItemType, LabKind  # noqa: E402

CONTENT = ROOT / "content"
BANNED = ["—", "–", "«", "»", "“", "”", "‘", "’"]


def course():
    return load_course(CONTENT)


def test_content_validates():
    problems = validate(CONTENT)
    assert problems == [], "\n".join(problems)


def test_every_item_has_a_full_hint_ladder():
    for module in course().modules:
        for item in module.items:
            assert len(item.hints) >= 3, f"{item.id} has {len(item.hints)} hints"
            assert all(h.strip() for h in item.hints), f"{item.id} has an empty hint"
            assert item.solution.strip(), f"{item.id} has no solution"


def test_hints_do_not_repeat_each_other():
    for module in course().modules:
        for item in module.items:
            normalised = [" ".join(h.lower().split()) for h in item.hints]
            assert len(set(normalised)) == len(normalised), f"{item.id} repeats a hint"


def test_every_lab_has_a_hint_ladder_and_a_solution():
    for module in course().modules:
        for lab in module.labs:
            assert len(lab.hints) >= 3, f"{lab.id} has {len(lab.hints)} hints"
            assert lab.solution.strip(), f"{lab.id} has no solution"


def test_every_lab_has_a_negative_check():
    """Without one, an allow-everything answer passes the lab."""
    for module in course().modules:
        for lab in module.labs:
            text = lab.check.read_text()
            has_negative = "refute" in text or "emit fail" in text
            assert has_negative, f"{lab.id}: check.sh has no negative check"


def test_every_lab_has_a_weight_three_check():
    import re
    for module in course().modules:
        for lab in module.labs:
            text = lab.check.read_text()
            weights = re.findall(r"emit\s+\w+\s+\S+\s+(\d+)", text)
            weights += re.findall(r"refute\s+\S+\s+(\d+)", text)
            assert any(int(w) >= 3 for w in weights), f"{lab.id}: no critical check"


def test_every_lab_is_seeded():
    for module in course().modules:
        for lab in module.labs:
            assert lab.seed_vars, f"{lab.id}: no seeded parameters, answers are copyable"


def test_every_lab_ships_a_solver_for_ci():
    for module in course().modules:
        for lab in module.labs:
            assert (lab.root / "solve.sh").exists(), f"{lab.id}: solve.sh is missing"


def test_every_module_has_the_three_lab_kinds():
    for module in course().modules:
        kinds = {lab.kind for lab in module.labs}
        assert kinds == {LabKind.GUIDED, LabKind.BUILD, LabKind.DRILL}, \
            f"{module.id} has {sorted(k.value for k in kinds)}"


def test_mcq_answers_point_at_a_real_choice():
    for module in course().modules:
        for item in module.items:
            if item.type is ItemType.MCQ:
                assert str(item.answer.value) in item.choices, f"{item.id}: answer not in choices"


def test_typography_house_style():
    """No em dashes, no en dashes, no curly quotes, anywhere in shipped content."""
    offenders = []
    for path in CONTENT.rglob("*"):
        if path.suffix not in {".md", ".yaml", ".sh"} or not path.is_file():
            continue
        text = path.read_text(errors="ignore")
        for char in BANNED:
            if char in text:
                offenders.append(f"{path.relative_to(ROOT)} contains {char!r}")
    assert not offenders, "\n".join(offenders)


def test_lessons_are_substantial_but_not_bloated():
    for module in course().modules:
        words = len(module.lesson.split())
        assert 400 <= words <= 1600, f"{module.id} lesson is {words} words"


def test_module_dependencies_form_a_dag():
    modules = {m.id: m for m in course().modules}
    seen: set[str] = set()

    def visit(mid: str, stack: tuple[str, ...]):
        assert mid not in stack, f"dependency cycle: {' -> '.join([*stack, mid])}"
        if mid in seen:
            return
        seen.add(mid)
        for dep in modules[mid].deps:
            visit(dep, (*stack, mid))

    for mid in modules:
        visit(mid, ())


def test_labs_that_ask_for_a_sysctl_can_actually_set_one():
    """A lab must be solvable the way a learner would solve it.

    Docker mounts /proc/sys read-only, so `sysctl -w` fails inside a node unless
    the topology grants SYS_ADMIN. A verifier reaching in from the host namespace
    would still pass, which is how a lab can be green in CI and impossible by hand.
    """
    import re
    pattern = re.compile(r"sysctl\s+-w|sysctl\s+\S+\s*=", re.I)
    offenders = []
    for module in course().modules:
        for lab in module.labs:
            text = f"{lab.prompt}\n{lab.solution}\n{' '.join(lab.hints)}"
            if not pattern.search(text):
                continue
            nodes = lab.topo.get("nodes") or {}
            if not isinstance(nodes, dict):
                offenders.append(f"{lab.id}: asks for sysctl but declares no node caps")
                continue
            granted = any("SYS_ADMIN" in (spec or {}).get("cap_add", []) for spec in nodes.values())
            if not granted:
                offenders.append(
                    f"{lab.id}: asks the learner to run sysctl, but no node has "
                    f"cap_add: [SYS_ADMIN], so /proc/sys is read-only and the lab "
                    f"cannot be solved by hand")
    assert not offenders, "\n".join(offenders)


def test_solve_scripts_do_not_take_a_path_the_learner_cannot():
    """solve.sh may use `n` for setup, but a lab whose ONLY solution path is the
    host namespace is a lab the learner cannot complete. Flag the specific case we
    have already been bitten by: writing a sysctl with `n` on a node that does not
    grant SYS_ADMIN."""
    import re
    offenders = []
    for module in course().modules:
        for lab in module.labs:
            solver = lab.root / "solve.sh"
            if not solver.exists():
                continue
            text = solver.read_text()
            for match in re.finditer(r"^\s*n\s+(\S+)\s+sysctl\s+-w", text, re.M):
                node = match.group(1)
                spec = (lab.topo.get("nodes") or {}).get(node) or {}
                if "SYS_ADMIN" not in (spec.get("cap_add") or []):
                    offenders.append(
                        f"{lab.id}: solve.sh sets a sysctl on '{node}' from the host, "
                        f"but '{node}' has no SYS_ADMIN, so a learner cannot do the same")
    assert not offenders, "\n".join(offenders)
