"""Progress arithmetic, shared by both drivers.

Everything here is a read over `Session.state` plus the loaded course. No Textual
import, so the plain driver and the tests can use it without a terminal.

One thing here does write: `sync_module_states`. The core records attempts and lab
results but never promotes a module, and `Course.unlocked` needs a module to reach
`mastered` before the next one opens. The driver is the only place that knows the
learner has finished looking at a module, so the driver does the promotion.
"""

from __future__ import annotations

from contextlib import contextmanager
from dataclasses import dataclass

from ..core.models import LabKind, Module

BAR_WIDTH = 6
LESSON_SEEN_KEY = "lesson.seen."


def variant_seed(base: str, variant: int) -> str:
    """The seed for the nth retry of one item. Variant 0 is the learner's own seed."""
    return base if variant == 0 else f"{base}:r{variant}"


@contextmanager
def seeded(session, seed_value: str):
    """Render and grade one item under the same seed.

    `Session` carries one seed for the whole learner. A retry needs a different
    one, but only for that item, and the render and the grading must agree or the
    learner is marked wrong for the right answer.
    """
    previous = session.seed
    session.seed = seed_value
    try:
        yield
    finally:
        session.seed = previous


@dataclass
class ModuleRow:
    """One line of the module table."""

    id: str
    title: str
    hours: float
    optional: bool = False
    state: str = "locked"
    unlocked: bool = True
    items_total: int = 0
    items_ok: int = 0
    labs_total: int = 0
    labs_passed: int = 0
    drills_total: int = 0
    drills_passed: int = 0
    due: int = 0
    lesson_seen: bool = False

    @property
    def done_frac(self) -> float:
        """Weight items and labs by how much work each one is."""
        total = self.items_total + 2 * (self.labs_total + self.drills_total)
        if not total:
            return 0.0
        done = self.items_ok + 2 * (self.labs_passed + self.drills_passed)
        return min(1.0, done / total)

    @property
    def mastered(self) -> bool:
        if not self.items_total and not self.labs_total and not self.drills_total:
            return False
        return (self.items_ok >= self.items_total
                and self.labs_passed >= self.labs_total
                and self.drills_passed >= self.drills_total)

    def bar(self, width: int = BAR_WIDTH) -> str:
        """A plain text meter. No unicode, so every terminal renders it the same."""
        filled = int(round(self.done_frac * width))
        return "#" * filled + "." * (width - filled)

    @property
    def labs_cell(self) -> str:
        return f"{self.labs_passed}/{self.labs_total}"

    @property
    def drills_cell(self) -> str:
        return f"{self.drills_passed}/{self.drills_total}"


@dataclass
class NextStep:
    """What the CONTINUE line names."""

    module_id: str = ""
    module_title: str = ""
    kind: str = ""          # lesson | practice | lab | drill | done
    detail: str = ""
    lab_id: str = ""

    @property
    def empty(self) -> bool:
        return not self.module_id and self.kind != "done"

    def headline(self) -> str:
        if self.kind == "done":
            return "the whole course is green"
        if not self.module_id:
            return "nothing to do"
        return f"{self.module_id.upper()} - {self.module_title}"


def lesson_seen(session, module_id: str) -> bool:
    return session.state.get_kv(LESSON_SEEN_KEY + module_id, "") == "1"


def mark_lesson_seen(session, module_id: str) -> None:
    session.state.set_kv(LESSON_SEEN_KEY + module_id, "1")


def due_by_module(session) -> dict[str, int]:
    counts: dict[str, int] = {}
    for row in session.state.drill_items(limit=1000):
        counts[row["module"]] = counts.get(row["module"], 0) + 1
    return counts


def module_row(session, module: Module, due: dict[str, int] | None = None) -> ModuleRow:
    due = due if due is not None else due_by_module(session)
    state = session.state
    row = ModuleRow(
        id=module.id,
        title=module.title,
        hours=module.hours,
        optional=module.optional,
        state=state.module_state(module.id),
        items_total=len(module.items),
        due=due.get(module.id, 0),
        lesson_seen=lesson_seen(session, module.id),
    )
    for item in module.items:
        if state.item_status(item.id).get("ok"):
            row.items_ok += 1
    for lab in module.labs:
        passed = state.lab_status(lab.id).get("passed")
        if lab.kind is LabKind.DRILL:
            row.drills_total += 1
            row.drills_passed += int(bool(passed))
        else:
            row.labs_total += 1
            row.labs_passed += int(bool(passed))
    row.unlocked = all(state.module_state(dep) == "mastered" for dep in module.deps)
    return row


def module_rows(session) -> list[ModuleRow]:
    due = due_by_module(session)
    return [module_row(session, m, due) for m in session.course.modules]


def sync_module_states(session) -> None:
    """Promote modules the learner has finished, so dependencies unlock.

    Idempotent. `set_module_state` only ever stamps the first timestamp, so calling
    this on every screen change is cheap and safe.
    """
    for row in module_rows(session):
        if row.mastered:
            if row.state != "mastered":
                session.state.set_module_state(row.id, "mastered")
        elif row.items_ok or row.labs_passed or row.drills_passed or row.lesson_seen:
            if row.state not in ("started", "mastered"):
                session.state.set_module_state(row.id, "started")
        elif row.unlocked and row.state == "locked":
            session.state.set_module_state(row.id, "unlocked")


def next_step(session, rows: list[ModuleRow] | None = None) -> NextStep:
    """Name the single next thing to do.

    Order inside a module: read the lesson, answer the questions, then the labs in
    guided, build, drill order. That is the order the content is authored in.
    """
    rows = rows if rows is not None else module_rows(session)
    by_id = {r.id: r for r in rows}
    if session.state.drill_count() >= 10:
        return NextStep(kind="drill", detail=f"{session.state.drill_count()} items are waiting")
    for module in session.course.modules:
        row = by_id.get(module.id)
        if row is None or row.mastered or not row.unlocked:
            continue
        step = NextStep(module_id=module.id, module_title=module.title)
        if module.lesson and not row.lesson_seen:
            step.kind = "lesson"
            step.detail = "read the lesson first"
            return step
        if row.items_ok < row.items_total:
            step.kind = "practice"
            step.detail = f"practice, {row.items_ok + 1} of {row.items_total}"
            return step
        for lab in _lab_order(module):
            status = session.state.lab_status(lab.id)
            if status.get("passed"):
                continue
            step.kind = "drill" if lab.kind is LabKind.DRILL else "lab"
            step.lab_id = lab.id
            total = len(lab.steps) or 0
            if status.get("attempts") and total:
                done = int(status.get("score", 0.0) * total)
                step.detail = f"{lab.kind.value} lab, step {min(done + 1, total)} of {total}"
            elif total:
                step.detail = f"{lab.kind.value} lab, {total} steps"
            else:
                step.detail = f"{lab.kind.value} lab, {lab.title}"
            return step
        # nothing left but the row is not mastered, so a lab was passed without
        # every item being green. Send the learner back to the questions.
        step.kind = "practice"
        step.detail = f"practice, {row.items_ok} of {row.items_total} green"
        return step
    if session.state.drill_count():
        return NextStep(kind="drill", detail=f"{session.state.drill_count()} items are waiting")
    return NextStep(kind="done", detail="every module is green")


def _lab_order(module: Module):
    rank = {LabKind.GUIDED: 0, LabKind.BUILD: 1, LabKind.DRILL: 2}
    return sorted(module.labs, key=lambda lab: (rank.get(lab.kind, 3), lab.id))


def course_clock(session) -> str:
    """`4h20m of ~16h`, for the header."""
    minutes = session.state.total_minutes()
    hours = session.course.total_hours
    return f"{fmt_minutes(minutes)} of ~{hours:.0f}h"


def fmt_minutes(minutes: float) -> str:
    total = int(round(minutes))
    return f"{total // 60}h{total % 60:02d}m"


def course_totals(session) -> dict:
    rows = module_rows(session)
    return {
        "modules": len(rows),
        "modules_done": sum(1 for r in rows if r.mastered),
        "items": sum(r.items_total for r in rows),
        "items_ok": sum(r.items_ok for r in rows),
        "labs": sum(r.labs_total + r.drills_total for r in rows),
        "labs_passed": sum(r.labs_passed + r.drills_passed for r in rows),
        "due": session.state.drill_count(),
    }


def drill_items(session, limit: int = 20) -> list:
    """Resolve the drill queue to real Items, dropping ids the content no longer has."""
    out = []
    for row in session.state.drill_items(limit=limit):
        item = session.course.item(row["item_id"])
        if item is not None:
            out.append(item)
    return out


__all__ = [
    "seeded", "variant_seed", "ModuleRow", "NextStep", "module_row", "module_rows", "next_step",
    "sync_module_states", "course_clock", "course_totals", "drill_items",
    "lesson_seen", "mark_lesson_seen", "fmt_minutes", "due_by_module",
]
