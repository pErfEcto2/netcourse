"""Independent check of the promise the course makes to the learner.

An unrevealed hint must not exist in the widget tree. Hiding it with CSS is not
good enough: a stray keypress, a screenshot, or a copy of the terminal buffer
would leak it, and the whole point of the ladder is that reaching for the answer
is a deliberate act.

These tests deliberately do not use the practice screen's own helpers to decide
what is visible. They walk the real widget tree and read the real text.
"""

import asyncio
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src"))

pytest.importorskip("textual")

from netcourse.core.models import REVEAL_HINT3, REVEAL_SOLUTION  # noqa: E402
from netcourse.core.runner import Session  # noqa: E402


def rendered_text(widget) -> str:
    """Every string anywhere under this widget, however it was mounted.

    Textual 8 keeps Static text in `.content`; older versions used `.renderable`.
    Read both, plus Input values, so this cannot pass by failing to look.
    """
    out = []
    for node in widget.query("*"):
        for attr in ("content", "renderable"):
            val = getattr(node, attr, None)
            if val is not None:
                out.append(str(val))
        value = getattr(node, "value", None)
        if isinstance(value, str):
            out.append(value)
    return "\n".join(out)


def shown(view, raw: str) -> str:
    """Seed-render a raw content string the way the view does before comparing."""
    return view._text(raw).strip()[:40]


@pytest.fixture
def session(tmp_path):
    s = Session(ROOT / "content", tmp_path)
    yield s
    s.close()


def first_item(session):
    for module in session.course.modules:
        for item in module.items:
            if len(item.hints) >= 3 and item.solution.strip():
                return item
    pytest.skip("no suitable item in content")


def build(session, item):
    from textual.app import App

    from netcourse.ui.tui.practice import PracticeView

    view = PracticeView(session, item)

    class Harness(App):
        def compose(self):
            yield view

    return Harness(), view


def test_no_hint_is_present_before_any_is_revealed(session):
    item = first_item(session)
    app, view = build(session, item)

    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            text = rendered_text(view)
            for level, hint in enumerate(item.hints, 1):
                assert shown(view, hint) not in text, f"hint {level} leaked before reveal"
            assert shown(view, item.solution) not in text, "solution leaked before reveal"
    asyncio.run(go())


def test_opening_hint_one_does_not_leak_hint_two(session):
    item = first_item(session)
    app, view = build(session, item)

    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            assert view.next_hint() == "", "hint 1 should open without a gate"
            await pilot.pause()
            text = rendered_text(view)
            assert shown(view, item.hints[0]) in text, "hint 1 was not shown"
            assert shown(view, item.hints[1]) not in text, "hint 2 leaked"
            assert shown(view, item.solution) not in text, "solution leaked"
            assert len(view.query(".hint")) == 1, "exactly one hint widget expected"
    asyncio.run(go())


def test_exactly_one_widget_is_mounted_per_reveal(session):
    item = first_item(session)
    app, view = build(session, item)

    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            view.next_hint(); await pilot.pause()
            assert len(view.query(".hint")) == 1
            view.next_hint(); await pilot.pause()
            assert len(view.query(".hint")) == 2
    asyncio.run(go())


def test_hint_three_is_gated_until_an_attempt_is_recorded(session):
    item = first_item(session)
    app, view = build(session, item)

    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            view.next_hint(); await pilot.pause()
            view.next_hint(); await pilot.pause()
            reason = view.next_hint()
            assert reason, "hint 3 must be refused before an attempt is typed"
            await pilot.pause()
            assert shown(view, item.hints[2]) not in rendered_text(view), "hint 3 leaked past the gate"
            assert view.rstate.level < REVEAL_HINT3
    asyncio.run(go())


def test_solution_is_gated_and_does_not_leak_while_refused(session):
    item = first_item(session)
    app, view = build(session, item)

    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            reason = view.reveal_solution()
            assert reason, "the solution must be refused before an attempt is typed"
            await pilot.pause()
            assert shown(view, item.solution) not in rendered_text(view)
            assert view.rstate.level < REVEAL_SOLUTION
    asyncio.run(go())


def test_the_gate_can_be_satisfied_and_then_the_solution_opens(session):
    """The gate is friction, not a lock. A stuck learner must always get through."""
    item = first_item(session)
    app, view = build(session, item)

    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            view.reveal_solution()          # refused, and asks for an attempt
            await pilot.pause()
            view.rstate.attempted = True    # the learner types their one line
            import time as _t                # and the think timer has elapsed
            view.rstate.think_started = _t.time() - 60
            assert view.reveal_solution() == "", "the solution must open once the gate is met"
            await pilot.pause()
            assert shown(view, item.solution) in rendered_text(view)
    asyncio.run(go())


def test_revealing_costs_credit(session):
    item = first_item(session)
    app, view = build(session, item)

    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            assert view.rstate.multiplier == 1.0
            view.next_hint(); await pilot.pause()
            assert view.rstate.multiplier == 0.8
            view.next_hint(); await pilot.pause()
            assert round(view.rstate.multiplier, 2) == 0.55
    asyncio.run(go())


def test_every_reveal_is_recorded_for_the_drill_queue(session):
    item = first_item(session)
    app, view = build(session, item)

    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            before = session.state.stats()["reveals"]
            view.next_hint(); await pilot.pause()
            assert session.state.stats()["reveals"] == before + 1
    asyncio.run(go())
