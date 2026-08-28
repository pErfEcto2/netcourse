"""Line mode driver tests.

The plain driver exists so a dumb terminal still gets a course. If it drifts away
from the Textual driver on scoring or on what may be revealed, the learner gets
two different courses, so these tests check the same gate the TUI tests check.
"""

from __future__ import annotations

import time

import pytest
from test_ui_support import (  # noqa: F401  (the fixtures are used by name)
    content_dir_fixture,
    correct_response,
    gradable_items,
    state_dir_fixture,
)

from netcourse.core.runner import Session
from netcourse.ui.plain import PlainDriver, run_plain


class Console:
    """A scripted terminal. Feeds lines in, collects everything printed."""

    def __init__(self, lines: list[str]) -> None:
        self.lines = list(lines)
        self.out: list[str] = []

    def read(self, prompt: str = "") -> str:
        self.out.append(prompt)
        if not self.lines:
            raise EOFError
        return self.lines.pop(0)

    def write(self, text: str = "") -> None:
        self.out.append(str(text))

    @property
    def text(self) -> str:
        return "\n".join(self.out)


@pytest.fixture(name="session")
def session_fixture(content_dir, state_dir):
    made = Session(content_dir, state_dir)
    yield made
    made.close()


def response_line(item) -> str:
    answer = correct_response(item)
    if isinstance(answer, dict):
        if len(answer) == 1:
            return next(iter(answer.values()))
        return " ".join(f"{k}={v}" for k, v in answer.items())
    return str(answer)


def test_menu_lists_every_module_and_quits_cleanly(session):
    console = Console(["q"])
    driver = PlainDriver(session, read=console.read, write=console.write)
    assert driver.run() == 0
    for module in session.course.modules:
        assert module.id.upper() in console.text
    assert "continue" in console.text
    assert "due" in console.text


def test_a_correct_answer_is_marked_correct(session):
    items = gradable_items(session.course)
    if not items:
        pytest.skip("no gradable items in the content tree yet")
    item = items[0]
    console = Console([response_line(item), ""])
    driver = PlainDriver(session, read=console.read, write=console.write)
    assert driver.run_item(item, 0, 1, "t") is True
    assert "correct" in console.text
    assert session.state.item_status(item.id)["ok"] is True


def test_a_wrong_answer_is_marked_wrong_and_queues_a_drill(session):
    items = [i for i in gradable_items(session.course) if not i.choices]
    if not items:
        pytest.skip("no free text item in the content tree yet")
    item = items[0]
    console = Console(["nonsense that cannot be right", ""])
    driver = PlainDriver(session, read=console.read, write=console.write)
    assert driver.run_item(item, 0, 1, "t") is False
    assert "wrong" in console.text
    assert item.id in {row["item_id"] for row in session.state.drill_items()}


def test_hints_open_one_level_at_a_time(session):
    items = [i for i in gradable_items(session.course) if len(i.hints) >= 3]
    if not items:
        pytest.skip("no item with a full hint ladder yet")
    item = items[0]
    console = Console([":h", ":q"])
    driver = PlainDriver(session, read=console.read, write=console.write)
    driver.run_item(item, 0, 1, "t")
    assert item.hints[0].strip()[:40] in console.text
    assert item.hints[1].strip()[:40] not in console.text
    assert session.reveal_state(item.id).level == 1


def test_hint3_and_the_solution_wait_for_the_attempt_and_the_timer(session):
    items = [i for i in gradable_items(session.course) if len(i.hints) >= 3]
    if not items:
        pytest.skip("no item with a full hint ladder yet")
    item = items[0]

    # no attempt line typed: the gate asks for one and hint 3 stays shut
    console = Console([":h", ":h", ":h", "", ":q"])
    driver = PlainDriver(session, read=console.read, write=console.write)
    driver.run_item(item, 0, 1, "t")
    assert session.reveal_state(item.id).level == 2
    assert "type one line saying what you tried first" in console.text
    assert item.hints[2].strip()[:40] not in console.text

    # attempt typed but the timer has not run out
    rstate = session.reveal_state(item.id)
    rstate.think_started = time.time()
    console = Console([":h", "I tried the obvious thing", ":q"])  # gate replays :h
    driver = PlainDriver(session, read=console.read, write=console.write)
    driver.run_item(item, 0, 1, "t")
    assert session.reveal_state(item.id).level == 2
    assert "think for" in console.text

    # both conditions met
    rstate.think_started = time.time() - 60
    console = Console([":h", ":q"])
    driver = PlainDriver(session, read=console.read, write=console.write)
    driver.run_item(item, 0, 1, "t")
    assert session.reveal_state(item.id).level == 3
    assert item.hints[2].strip()[:40] in console.text


def test_the_solution_scores_zero(session):
    items = gradable_items(session.course)
    if not items:
        pytest.skip("no gradable items in the content tree yet")
    item = items[0]
    rstate = session.reveal_state(item.id)
    rstate.attempted = True
    rstate.think_started = time.time() - 60
    console = Console([":a", response_line(item), ""])
    driver = PlainDriver(session, read=console.read, write=console.write)
    assert driver.run_item(item, 0, 1, "t") is True
    assert session.reveal_state(item.id).level == 4
    assert session.reveal_state(item.id).multiplier == 0.0
    assert session.state.item_status(item.id)["score"] == 0.0


def test_retry_keeps_the_reveal_cost(session):
    items = [i for i in gradable_items(session.course) if len(i.hints) >= 3]
    if not items:
        pytest.skip("no item with a full hint ladder yet")
    item = items[0]
    console = Console([":h", ":r", response_line(item), ""])
    driver = PlainDriver(session, read=console.read, write=console.write)
    assert driver.run_item(item, 0, 1, "t") is True
    assert session.state.item_status(item.id)["score"] == pytest.approx(0.80)


def test_numeric_answers_accept_name_equals_value(session):
    items = [i for i in gradable_items(session.course)
             if i.answer.kind == "numeric" and len(i.answer.fields) >= 1]
    if not items:
        pytest.skip("no numeric item in the content tree yet")
    item = items[0]
    collected = PlainDriver.collect(item, response_line(item))
    assert isinstance(collected, dict)
    assert set(collected) == set(item.answer.fields)


def test_run_plain_returns_zero_on_quit(content_dir, state_dir):
    console = Console(["q"])
    assert run_plain(content_dir, state_dir, read=console.read, write=console.write) == 0


def test_run_plain_reports_broken_content_instead_of_crashing(tmp_path, state_dir):
    missing = tmp_path / "not-a-course"
    console = Console([])
    assert run_plain(missing, state_dir, read=console.read, write=console.write) == 1
    assert "will not load" in console.text
