"""Shared fixtures for the UI tests.

Named `test_ui_support` so it sits inside the UI test file set. It holds no tests
of its own.

Two rules the rest of the suite depends on:

  - Nothing is hardcoded about the course. Item counts, module counts and the
    correct answers are all read out of whatever content tree is present, because
    modules are being written while these tests run.

  - A module that does not load is dropped, not fatal. A half written module from
    another author must not turn the UI suite red.
"""

from __future__ import annotations

import asyncio
import shutil
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / "src") not in sys.path:
    sys.path.insert(0, str(ROOT / "src"))

from netcourse.core.content import load_module  # noqa: E402
from netcourse.core.models import Item, ItemType  # noqa: E402

CONTENT = ROOT / "content"
GRADABLE = {"choice", "exact", "order", "numeric"}


def usable_content(target: Path) -> Path:
    """Copy every module that loads cleanly into `target`, and skip the rest."""
    target.mkdir(parents=True, exist_ok=True)
    for path in sorted(CONTENT.iterdir()):
        if not path.is_dir() or not (path / "meta.yaml").exists():
            continue
        try:
            load_module(path)
        except Exception:
            continue
        shutil.copytree(path, target / path.name, dirs_exist_ok=True)
    return target


# The fixture functions are named `*_fixture` and registered under the short name.
# That way a test file can import them without the import shadowing the parameter
# of the same name, which is the usual reason this pattern needs a conftest.py.


@pytest.fixture(name="content_dir")
def content_dir_fixture(tmp_path: Path) -> Path:
    return usable_content(tmp_path / "content")


@pytest.fixture(name="state_dir")
def state_dir_fixture(tmp_path: Path) -> Path:
    path = tmp_path / "state"
    path.mkdir(parents=True, exist_ok=True)
    return path


@pytest.fixture(name="app")
def app_fixture(content_dir: Path, state_dir: Path):
    from netcourse.ui.tui.app import make_app

    application = make_app(content_dir, state_dir)
    # The orphan reaper removes every container labelled nc.run that this state
    # file does not know about. These tests run on a throwaway state file, so a
    # real reap here would tear down somebody else's live lab. Never in a test.
    application.session.reap = lambda: 0
    yield application
    try:
        application.session.close()
    except Exception:
        pass


def drive(app, body, size=(100, 40)):
    """Run one async body against a headless app. Keeps the tests synchronous."""

    async def main():
        async with app.run_test(size=size) as pilot:
            await pilot.pause()
            return await body(pilot)

    return asyncio.run(main())


def text_of(widget) -> str:
    try:
        return str(widget.render())
    except Exception:
        return str(getattr(widget, "renderable", ""))


def screen_text(screen) -> str:
    from textual.widgets import Static

    return "\n".join(text_of(w) for w in screen.query(Static))


def correct_response(item: Item):
    """The right answer for one item, read off its own Answer record."""
    answer = item.answer
    if answer.kind in ("choice", "exact"):
        return str(answer.value)
    if answer.kind == "order":
        return " ".join(str(v) for v in (answer.value or []))
    if answer.kind == "numeric":
        return {name: str(spec.get("value", "")) for name, spec in answer.fields.items()}
    return None


def gradable_items(course, types: set[ItemType] | None = None) -> list[Item]:
    """Items this suite can answer without a sandbox and without guessing."""
    out = []
    for module in course.modules:
        for item in module.items:
            if item.answer.kind not in GRADABLE:
                continue
            if item.seed_vars:
                # A seeded numeric answer is rendered at grade time, not here.
                continue
            if types and item.type not in types:
                continue
            out.append(item)
    return out


def first_mcq(course) -> Item | None:
    for item in gradable_items(course):
        if item.choices:
            return item
    return None


def first_text_item(course) -> Item | None:
    for item in gradable_items(course):
        if not item.choices and item.answer.kind in ("exact", "order"):
            return item
    return None


async def fill_answer(pilot, view, response) -> None:
    """Answer through the real widgets and the real keys, never by calling submit."""
    from textual.widgets import Input, OptionList

    from netcourse.ui.tui.practice import field_id

    if view.query("#choices"):
        options = view.query_one("#choices", OptionList)
        options.focus()
        options.highlighted = view._choice_keys.index(str(response))
        await pilot.pause()
        await pilot.press("enter")
        await pilot.pause()
        return
    if isinstance(response, dict):
        for name, value in response.items():
            view.query_one("#" + field_id(name), Input).value = str(value)
        view.query("Input").first().focus()
    else:
        target = view.query_one("#answer", Input)
        target.value = str(response)
        target.focus()
    await pilot.pause()
    await pilot.press("enter")
    await pilot.pause()
