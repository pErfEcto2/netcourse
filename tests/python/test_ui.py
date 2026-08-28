"""Textual driver tests.

A TUI is easy to ship broken, so these drive the real app through the real key
handler with `App.run_test` and `pilot.press`. Nothing calls a widget method that
a keypress would not reach on its own, except where a test has to plant state the
core owns.
"""

from __future__ import annotations

import time

import pytest
from test_ui_support import (  # noqa: F401  (the fixtures are used by name)
    app_fixture,
    content_dir_fixture,
    correct_response,
    drive,
    fill_answer,
    first_mcq,
    first_text_item,
    gradable_items,
    screen_text,
    state_dir_fixture,
    text_of,
)

from netcourse.core.models import REVEAL_SOLUTION
from netcourse.ui.tui.drill import DrillScreen
from netcourse.ui.tui.modules import ModulesScreen
from netcourse.ui.tui.practice import ItemRunnerScreen
from netcourse.ui.tui.today import TodayScreen

# ---- boot -------------------------------------------------------------------


def test_app_starts(app):
    async def body(pilot):
        assert isinstance(app.screen, TodayScreen)
        assert app.title == "netcourse"
        assert " of ~" in app.sub_title
        return True

    assert drive(app, body)


def test_today_shows_continue_due_and_modules(app):
    from textual.widgets import DataTable, Static

    async def body(pilot):
        screen = app.screen
        table = screen.query_one("#modules", DataTable)
        assert table.row_count == len(app.session.course.modules)
        assert len(table.columns) == 5
        assert text_of(screen.query_one("#continue-line", Static)).startswith(">")
        assert "drill item" in text_of(screen.query_one("#due-line", Static)) or \
               "queue is empty" in text_of(screen.query_one("#due-line", Static))
        return True

    assert drive(app, body)


def test_module_list_renders(app):
    from textual.widgets import DataTable

    async def body(pilot):
        await pilot.press("m")
        await pilot.pause()
        assert isinstance(app.screen, ModulesScreen)
        table = app.screen.query_one("#modules", DataTable)
        assert table.row_count == len(app.session.course.modules)
        assert table.row_count >= 1
        return True

    assert drive(app, body)


def test_navigation_round_trip(app):
    async def body(pilot):
        for key, expected in (("m", "ModulesScreen"), ("s", "StatsScreen"),
                              ("r", "DrillScreen")):
            await pilot.press(key)
            await pilot.pause()
            assert type(app.screen).__name__ == expected, key
            await pilot.press("q")
            await pilot.pause()
            assert isinstance(app.screen, TodayScreen)
        await pilot.press("question_mark")
        await pilot.pause()
        assert type(app.screen).__name__ == "HelpScreen"
        await pilot.press("escape")
        await pilot.pause()
        assert isinstance(app.screen, TodayScreen)
        return True

    assert drive(app, body)


def test_quit_does_not_raise(app):
    async def body(pilot):
        await pilot.press("q")
        await pilot.pause()
        return True

    assert drive(app, body)
    assert app.return_code in (0, None)


def test_shift_q_quits_from_a_deep_screen(app):
    async def body(pilot):
        await pilot.press("m")
        await pilot.pause()
        await pilot.press("enter")
        await pilot.pause()
        await pilot.press("Q")
        await pilot.pause()
        return True

    assert drive(app, body)
    assert app.return_code in (0, None)


# ---- practice ---------------------------------------------------------------


def _practice(app, items, heading="test"):
    return ItemRunnerScreen(app.session, items, heading=heading)


def test_practice_marks_a_correct_answer_correct(app):
    from textual.widgets import Static

    items = gradable_items(app.session.course)
    if not items:
        pytest.skip("no gradable items in the content tree yet")
    item = items[0]

    async def body(pilot):
        app.push_screen(_practice(app, [item]))
        await pilot.pause()
        view = app.screen.view
        await fill_answer(pilot, view, correct_response(item))
        assert view.answered is True
        assert "correct" in text_of(view.query_one("#feedback", Static))
        assert app.session.state.item_status(item.id)["ok"] is True
        return True

    assert drive(app, body)


def test_practice_marks_a_wrong_answer_wrong(app):
    from textual.widgets import Static

    item = first_text_item(app.session.course)
    if item is None:
        pytest.skip("no text answered item in the content tree yet")

    async def body(pilot):
        app.push_screen(_practice(app, [item]))
        await pilot.pause()
        view = app.screen.view
        await fill_answer(pilot, view, "definitely not the answer")
        assert view.answered is False
        assert "wrong" in text_of(view.query_one("#feedback", Static))
        assert app.session.state.item_status(item.id)["ok"] is False
        # a missed item lands in the drill queue, which is what makes drill work
        assert item.id in {row["item_id"] for row in app.session.state.drill_items()}
        return True

    assert drive(app, body)


def test_mcq_renders_every_choice_as_an_option(app):
    from textual.widgets import OptionList

    item = first_mcq(app.session.course)
    if item is None:
        pytest.skip("no multiple choice item in the content tree yet")

    async def body(pilot):
        app.push_screen(_practice(app, [item]))
        await pilot.pause()
        options = app.screen.view.query_one("#choices", OptionList)
        assert options.option_count == len(item.choices)
        return True

    assert drive(app, body)


def test_numeric_item_gets_one_input_per_field(app):
    from textual.widgets import Input

    from netcourse.ui.tui.practice import field_id

    candidates = [i for i in gradable_items(app.session.course)
                  if i.answer.kind == "numeric" and i.answer.fields]
    if not candidates:
        pytest.skip("no numeric item in the content tree yet")
    item = candidates[0]

    async def body(pilot):
        app.push_screen(_practice(app, [item]))
        await pilot.pause()
        view = app.screen.view
        for name in item.answer.fields:
            assert view.query_one("#" + field_id(name), Input) is not None
        return True

    assert drive(app, body)


def test_order_steps_item_lists_its_steps(app):
    candidates = [i for i in gradable_items(app.session.course)
                  if i.answer.kind == "order" and i.steps]
    if not candidates:
        pytest.skip("no ordering item in the content tree yet")
    item = candidates[0]

    async def body(pilot):
        app.push_screen(_practice(app, [item]))
        await pilot.pause()
        listing = text_of(app.screen.view.query_one(".steps"))
        for key in item.steps:
            assert f"{key})" in listing
        return True

    assert drive(app, body)


# ---- hints ------------------------------------------------------------------


def test_h_reveals_exactly_one_hint_widget(app):
    items = gradable_items(app.session.course)
    if not items:
        pytest.skip("no gradable items in the content tree yet")
    item = items[0]

    async def body(pilot):
        app.push_screen(_practice(app, [item]))
        await pilot.pause()
        view = app.screen.view
        view.blur_answer()
        await pilot.pause()
        assert len(view.query(".hint")) == 0
        assert view.rstate.level == 0

        await pilot.press("h")
        await pilot.pause()
        assert len(view.query(".hint")) == 1
        assert view.rstate.level == 1

        await pilot.press("h")
        await pilot.pause()
        assert len(view.query(".hint")) == 2
        assert view.rstate.level == 2
        return True

    assert drive(app, body)


def test_an_unrevealed_hint_is_not_in_the_widget_tree(app):
    items = [i for i in gradable_items(app.session.course) if len(i.hints) >= 3]
    if not items:
        pytest.skip("no item with a full hint ladder yet")
    item = items[0]

    async def body(pilot):
        app.push_screen(_practice(app, [item]))
        await pilot.pause()
        view = app.screen.view
        view.blur_answer()
        await pilot.pause()

        tree = screen_text(app.screen)
        for hint in item.hints:
            assert hint.strip()[:40] not in tree
        assert item.solution.strip()[:40] not in tree

        await pilot.press("h")
        await pilot.pause()
        tree = screen_text(app.screen)
        assert item.hints[0].strip()[:40] in tree
        # the level the learner has not paid for is still absent, not merely hidden
        assert item.hints[1].strip()[:40] not in tree
        assert item.solution.strip()[:40] not in tree
        return True

    assert drive(app, body)


def test_hint3_and_the_solution_are_refused_until_the_gate_opens(app):
    from textual.widgets import Static

    items = [i for i in gradable_items(app.session.course) if len(i.hints) >= 3]
    if not items:
        pytest.skip("no item with a full hint ladder yet")
    item = items[0]

    async def body(pilot):
        app.push_screen(_practice(app, [item]))
        await pilot.pause()
        view = app.screen.view
        view.blur_answer()
        await pilot.pause()

        await pilot.press("h", "h")
        await pilot.pause()
        assert view.rstate.level == 2
        assert len(view.query(".hint")) == 2

        # no attempt yet, so hint 3 is refused and nothing new is mounted
        await pilot.press("h")
        await pilot.pause()
        assert view.rstate.level == 2
        assert len(view.query(".hint")) == 2
        reason = text_of(view.query_one("#feedback", Static))
        assert "what you tried" in reason
        # the gate also puts the attempt field on screen, so the fix is one keystroke away
        assert len(view.query("#hypothesis")) == 1

        # the solution is refused for the same reason
        view.blur_answer()
        await pilot.pause()
        await pilot.press("a")
        await pilot.pause()
        assert view.rstate.level == 2
        assert not view.query("#solution")

        # attempt typed, timer not run out: still refused, and the reason changes
        view.rstate.attempted = True
        view._started = time.time()
        view.blur_answer()
        await pilot.pause()
        await pilot.press("h")
        await pilot.pause()
        assert view.rstate.level == 2
        assert "think for" in text_of(view.query_one("#feedback", Static))

        # both conditions met: exactly one more level opens
        view._started = time.time() - 60
        view.blur_answer()
        await pilot.pause()
        await pilot.press("h")
        await pilot.pause()
        assert view.rstate.level == 3
        assert len(view.query(".hint")) == 3

        view.blur_answer()
        await pilot.pause()
        await pilot.press("a")
        await pilot.pause()
        assert view.rstate.level == REVEAL_SOLUTION
        assert len(view.query("#solution")) == 1
        return True

    assert drive(app, body)


def test_the_meter_names_the_cost_of_the_next_reveal(app):
    from textual.widgets import Static

    items = gradable_items(app.session.course)
    if not items:
        pytest.skip("no gradable items in the content tree yet")

    async def body(pilot):
        app.push_screen(_practice(app, [items[0]]))
        await pilot.pause()
        view = app.screen.view
        meter = text_of(view.query_one("#meter", Static))
        assert "score x1.00" in meter
        assert "x0.80" in meter          # what hint 1 would cost
        assert "answer locked" in meter  # the gate is visible before it is hit
        view.blur_answer()
        await pilot.pause()
        await pilot.press("h")
        await pilot.pause()
        assert "score x0.80" in text_of(view.query_one("#meter", Static))
        return True

    assert drive(app, body)


def test_retry_keeps_the_reveal_cost(app):
    items = [i for i in gradable_items(app.session.course) if len(i.hints) >= 3]
    if not items:
        pytest.skip("no item with a full hint ladder yet")

    async def body(pilot):
        app.push_screen(_practice(app, [items[0]]))
        await pilot.pause()
        view = app.screen.view
        view.blur_answer()
        await pilot.pause()
        await pilot.press("h")
        await pilot.pause()
        assert view.rstate.multiplier == pytest.approx(0.80)

        await pilot.press("r")
        await pilot.pause()
        view = app.screen.view
        assert view.rstate.multiplier == pytest.approx(0.80)
        # the hint already paid for comes back, and nothing else
        assert len(view.query(".hint")) == 1
        assert view.answered is None
        return True

    assert drive(app, body)


# ---- drill ------------------------------------------------------------------


def test_drill_runs_the_missed_items_through_the_practice_widget(app):
    from netcourse.ui.tui.practice import PracticeView

    item = first_text_item(app.session.course)
    if item is None:
        pytest.skip("no text answered item in the content tree yet")

    async def body(pilot):
        app.push_screen(_practice(app, [item]))
        await pilot.pause()
        await fill_answer(pilot, app.screen.view, "wrong on purpose")
        assert app.session.state.drill_count() >= 1
        await pilot.press("q")
        await pilot.pause()

        await pilot.press("r")
        await pilot.pause()
        assert isinstance(app.screen, DrillScreen)
        assert item.id in {i.id for i in app.screen.items}
        assert isinstance(app.screen.view, PracticeView)
        assert app.screen.view.item.id == item.id

        await fill_answer(pilot, app.screen.view, correct_response(item))
        assert app.screen.view.answered is True
        # a clean solve clears the queue entry
        assert item.id not in {row["item_id"] for row in app.session.state.drill_items()}
        return True

    assert drive(app, body)


# ---- lesson -----------------------------------------------------------------


def test_lesson_screen_opens_and_marks_itself_read(app):
    from netcourse.ui import progress as P

    modules = [m for m in app.session.course.modules if m.lesson.strip()]
    if not modules:
        pytest.skip("no module has lesson text yet")
    module = modules[0]

    async def body(pilot):
        app.open_lesson(module)
        await pilot.pause()
        assert type(app.screen).__name__ == "LessonScreen"
        assert P.lesson_seen(app.session, module.id)
        await pilot.press("q")
        await pilot.pause()
        return True

    assert drive(app, body)
