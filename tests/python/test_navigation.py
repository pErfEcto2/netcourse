"""You must always be able to get back.

Reported by the learner: pressing `p` in a lesson opens practice, and there is no
obvious way back, because the focused answer field swallows `q` and types a letter
instead. Escape now always gets you out, in at most two presses.
"""

import asyncio
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src"))

pytest.importorskip("textual")

from netcourse.ui.tui.app import make_app  # noqa: E402


def run(coro_factory):
    asyncio.run(coro_factory())


def screen_names(app):
    return [type(s).__name__ for s in app.screen_stack]


@pytest.fixture
def app(tmp_path):
    return make_app(ROOT / "content", tmp_path)


def test_escape_returns_from_practice_to_the_lesson(app):
    """The exact journey that was reported broken."""
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            await pilot.press("m")            # modules
            await pilot.pause()
            await pilot.press("enter")        # open a module
            await pilot.pause()
            await pilot.press("enter")        # open its lesson
            await pilot.pause()
            before = type(app.screen).__name__
            await pilot.press("p")            # the accidental keypress
            await pilot.pause()
            assert type(app.screen).__name__ != before, "p should open practice"
            # Escape, as many times as a stuck learner would press it.
            for _ in range(3):
                await pilot.press("escape")
                await pilot.pause()
                if type(app.screen).__name__ == before:
                    break
            assert type(app.screen).__name__ == before, (
                f"escape did not return to {before}, ended on "
                f"{type(app.screen).__name__}, stack {screen_names(app)}")
    run(go)


def test_escape_leaves_practice_whatever_the_item_type(app):
    """Escape is the guarantee. The mechanism varies and must not be relied on.

    A multiple choice item uses an OptionList, which leaves letter keys working, so
    `q` happens to navigate. A fill or write-command item uses an Input, which
    swallows every printable key, so `q` types a letter and the learner is stuck.
    That difference is invisible from the outside, which is exactly why escape has
    to work in both cases. This walks several items and checks escape each time.
    """
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            await pilot.press("m"); await pilot.pause()
            await pilot.press("enter"); await pilot.pause()
            await pilot.press("enter"); await pilot.pause()
            lesson = type(app.screen).__name__

            for attempt in range(4):
                await pilot.press("p"); await pilot.pause()
                assert type(app.screen).__name__ != lesson, "p should open practice"
                await pilot.press("i"); await pilot.pause()      # focus, if focusable
                for _ in range(3):
                    await pilot.press("escape"); await pilot.pause()
                    if type(app.screen).__name__ == lesson:
                        break
                assert type(app.screen).__name__ == lesson, (
                    f"attempt {attempt}: escape did not return to the lesson, "
                    f"stuck on {type(app.screen).__name__}")


    run(go)


def test_ctrl_b_leaves_immediately_even_with_the_field_focused(app):
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            await pilot.press("m"); await pilot.pause()
            await pilot.press("enter"); await pilot.pause()
            await pilot.press("enter"); await pilot.pause()
            lesson = type(app.screen).__name__
            await pilot.press("p"); await pilot.pause()
            assert type(app.screen).__name__ != lesson
            await pilot.press("ctrl+b"); await pilot.pause()
            assert type(app.screen).__name__ == lesson, "ctrl+b must leave in one press"
    run(go)


def test_the_footer_advertises_escape_as_back():
    """A way out nobody can see is not a way out."""
    from netcourse.ui.tui.practice import ItemRunnerScreen
    labels = {}
    for binding in ItemRunnerScreen.BINDINGS:
        key = getattr(binding, "key", None)
        if key:
            labels[key] = getattr(binding, "description", "")
    assert labels.get("escape") == "back", (
        f"escape is labelled {labels.get('escape')!r}; it must read 'back'")


def test_every_screen_can_be_left(app):
    """No screen may be a dead end."""
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            home = type(app.screen).__name__
            for key in ("m", "r", "s", "?"):
                await pilot.press(key)
                await pilot.pause()
                for _ in range(4):
                    if type(app.screen).__name__ == home:
                        break
                    await pilot.press("escape")
                    await pilot.pause()
                assert type(app.screen).__name__ == home, (
                    f"escape could not return home after pressing {key!r}, "
                    f"stuck on {type(app.screen).__name__}")
    run(go)


def test_enter_on_a_highlighted_module_opens_that_module_not_the_next_step(app):
    """Reported: m01 highlighted, Enter jumped to the practice questions.

    Enter must follow what you are pointing at. Landing in the questions when you
    were pointing at a module, and wanted its theory, is the wrong kind of clever.
    """
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            from textual.widgets import DataTable
            table = app.screen.query_one("#modules", DataTable)
            app.screen.set_focus(table)
            await pilot.pause()
            await pilot.press("enter")
            await pilot.pause()
            assert type(app.screen).__name__ == "ModuleScreen", (
                f"Enter on a highlighted module opened {type(app.screen).__name__}")
    run(go)


def test_the_module_menu_offers_the_lesson_first(app):
    """The theory must be the first thing Enter reaches inside a module."""
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            await pilot.press("m"); await pilot.pause()
            await pilot.press("enter"); await pilot.pause()
            from textual.widgets import OptionList
            menu = app.screen.query_one("#menu", OptionList)
            assert menu.highlighted == 0, "the first option must be highlighted"
            first = str(menu.get_option_at_index(0).prompt)
            assert "lesson" in first.lower(), f"first menu option is {first!r}, expected the lesson"
    run(go)


def test_the_module_table_has_focus_so_arrows_work(app):
    """Reported: modules could not be selected with the arrow keys.

    A list that looks selectable and is not is worse than a static list.
    """
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            from textual.widgets import DataTable
            table = app.screen.query_one("#modules", DataTable)
            assert app.screen.focused is table, "the module table must hold focus on open"
    run(go)


def test_arrow_keys_move_the_module_cursor(app):
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            from textual.widgets import DataTable
            table = app.screen.query_one("#modules", DataTable)
            assert table.row_count > 1, "need at least two modules to test movement"
            start = table.cursor_row
            await pilot.press("down"); await pilot.pause()
            assert table.cursor_row != start, "down arrow did not move the cursor"
            moved = table.cursor_row
            await pilot.press("up"); await pilot.pause()
            assert table.cursor_row != moved, "up arrow did not move the cursor"
    run(go)


def test_enter_opens_the_module_the_cursor_is_on(app):
    """What you point at is what you get - unless it is locked, then you stay.

    In a fresh state only the first module is unlocked, so pointing two rows
    down must refuse, and pointing back at the first must open exactly it.
    """
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            from textual.widgets import DataTable
            table = app.screen.query_one("#modules", DataTable)
            await pilot.press("down"); await pilot.pause()
            await pilot.press("down"); await pilot.pause()
            assert not app.screen.rows[table.cursor_row].unlocked
            await pilot.press("enter"); await pilot.pause()
            assert type(app.screen).__name__ == "TodayScreen", (
                "Enter on a locked module must not open it")
            await pilot.press("up"); await pilot.pause()
            await pilot.press("up"); await pilot.pause()
            wanted = app.screen.rows[table.cursor_row].id
            assert app.screen.rows[table.cursor_row].unlocked
            await pilot.press("enter"); await pilot.pause()
            assert type(app.screen).__name__ == "ModuleScreen"
            assert app.screen.module.id == wanted, (
                f"Enter opened {app.screen.module.id}, cursor was on {wanted}")
    run(go)


def test_the_cursor_starts_on_the_module_the_course_wants_next(app):
    async def go():
        async with app.run_test() as pilot:
            await pilot.pause()
            from textual.widgets import DataTable
            table = app.screen.query_one("#modules", DataTable)
            step = app.screen.step
            if not step.module_id:
                pytest.skip("nothing outstanding in this state")
            assert app.screen.rows[table.cursor_row].id == step.module_id, (
                "the cursor should start on the module CONTINUE points at")
    run(go)
