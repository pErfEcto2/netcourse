"""The practice screen and the item widget it is built from.

The item widget is the only place in the app that renders a question, so the
drill screen reuses it verbatim.

Two rules are structural, not cosmetic:

1. An unrevealed hint is not in the widget tree. `next_hint` asks
   `Item.hint(level)` for exactly the level it is opening and mounts one widget.
   Nothing is mounted hidden and un-hidden later, so no CSS mistake and no stray
   keypress can spoil a level the learner has not paid for.

2. The gate on hint 3 and on the solution is `RevealState.can_open`. The widget
   asks the core and shows the reason it gets back. It never decides for itself.
"""

from __future__ import annotations

import re
import time

from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import Vertical, VerticalScroll
from textual.message import Message
from textual.screen import Screen
from textual.widgets import Footer, Header, Input, OptionList, Static
from textual.widgets.option_list import Option

from ...core.models import (
    REVEAL_HINT3,
    REVEAL_MULTIPLIER,
    REVEAL_SOLUTION,
    Item,
    ItemType,
)
from ...core.reveal import RevealState, decode
from ...core.seed import render
from .. import progress as P

HINT_LABEL = {1: "hint 1  orientation", 2: "hint 2  method", 3: "hint 3  scaffold"}


def field_id(name: str) -> str:
    """A CSS-safe widget id for one numeric answer field."""
    safe = re.sub(r"[^A-Za-z0-9_-]", "_", str(name))
    return f"field-{safe or 'x'}"


class PracticeView(Vertical):
    """One item: prompt, answer widgets, and a hint area that grows as it is paid for."""

    class Answered(Message):
        def __init__(self, item: Item, correct: bool) -> None:
            self.item = item
            self.correct = correct
            super().__init__()

    class Skipped(Message):
        def __init__(self, item: Item) -> None:
            self.item = item
            super().__init__()

    def __init__(self, session, item: Item, *, index: int = 0, total: int = 0,
                 id: str | None = None) -> None:
        super().__init__(id=id, classes="practice-view")
        self.session = session
        self.item = item
        self.index = index
        self.total = total
        self._base_seed = session.seed
        self._variant = 0
        self._answered: bool | None = None
        self._explain_text = ""
        self._explain_shown = False
        self._hypothesis = ""
        self._choice_keys: list[str] = []
        self._opened: list[int] = []
        self._pending_reveal = ""
        self._started = time.time()
        self._view = self._render_item()

    # ---- seed ---------------------------------------------------------------

    @property
    def seed_value(self) -> str:
        """The base seed, or a variant of it after a retry."""
        return P.variant_seed(self._base_seed, self._variant)

    def _seeded(self):
        return P.seeded(self.session, self.seed_value)

    def _render_item(self) -> dict:
        with self._seeded():
            return self.session.render_item(self.item)

    def _text(self, raw: str) -> str:
        return render(decode(raw or ""), self._view["values"])

    # ---- reveal state -------------------------------------------------------

    @property
    def rstate(self) -> RevealState:
        return self.session.reveal_state(self.item.id)

    @property
    def elapsed_think(self) -> float:
        """Seconds the learner has had this item in front of them.

        Two clocks can disagree. `_started` restarts when the item is re-rendered
        after a retry. `RevealState.think_started` is the core's own record and
        survives that. The gate takes whichever is earlier, so the total time
        spent on the item counts. The gate is friction, not a lock: a learner who
        came back to a hard item should not have to sit out the timer twice.
        """
        started = self._started
        recorded = self.rstate.think_started
        if recorded is not None:
            started = min(started, recorded)
        return time.time() - started

    @property
    def answered(self) -> bool | None:
        return self._answered

    # ---- layout -------------------------------------------------------------

    def compose(self) -> ComposeResult:
        view = self._view
        yield Static(self._counter_text(), classes="counter")
        yield Static(view["prompt"], classes="prompt", markup=False)
        if (view["given"] or "").strip():
            yield Static(view["given"].rstrip(), classes="given", markup=False)
        yield from self._answer_widgets(view)
        yield Vertical(id="hints", classes="hints")
        yield Static("", id="feedback", classes="feedback", markup=False)
        yield Static("", id="meter", classes="meter", markup=False)

    def _counter_text(self) -> str:
        parts = [self.item.id, self.item.type.value]
        if self.total:
            parts.insert(0, f"{self.index + 1} of {self.total}")
        if self._variant:
            parts.append(f"retry {self._variant}")
        return "  ".join(parts)

    def _answer_widgets(self, view: dict):
        item = self.item
        if item.type is ItemType.MCQ or view["choices"]:
            self._choice_keys = list(view["choices"])
            yield OptionList(
                *[Option(f"{key})  {text}", id=key)
                  for key, text in view["choices"].items()],
                id="choices", markup=False,
            )
            return
        if item.type is ItemType.ORDER_STEPS or view["steps"]:
            listing = "\n".join(f"  {key})  {text}" for key, text in view["steps"].items())
            yield Static(listing, classes="steps", markup=False)
            yield Input(placeholder="the keys in order, space or comma separated",
                        id="answer")
            return
        fields = list(item.answer.fields)
        if item.answer.kind == "numeric" and len(fields) > 1:
            with Vertical(id="fields", classes="fields"):
                for name in fields:
                    yield Static(name, classes="field-label", markup=False)
                    yield Input(placeholder=name, id=field_id(name), classes="field-input")
            return
        if item.answer.kind == "numeric" and fields:
            yield Input(placeholder=fields[0], id=field_id(fields[0]), classes="field-input")
            return
        yield Input(placeholder="your answer", id="answer")

    def on_mount(self) -> None:
        self._started = time.time()
        self.rstate.think_started = self._started
        self.set_interval(0.5, self._refresh_meter)
        self._refresh_meter()
        self.call_after_refresh(self.focus_answer)

    # ---- focus --------------------------------------------------------------

    def focus_answer(self) -> None:
        for selector in ("#choices", "#answer", ".field-input"):
            found = self.query(selector)
            if found:
                found.first().focus()
                return

    def blur_answer(self) -> None:
        """Give focus back to the screen so the single letter keys work again.

        A focused `Input` swallows every printable key, so `h` types an h instead
        of opening a hint. Blurring after a submit puts the letters back.
        """
        try:
            self.screen.set_focus(None)
        except Exception:
            pass

    # ---- meter --------------------------------------------------------------

    def _refresh_meter(self) -> None:
        try:
            meter = self.query_one("#meter", Static)
        except Exception:
            return
        meter.update(self._meter_text())

    def _meter_text(self) -> str:
        rstate = self.rstate
        parts = [f"score x{rstate.multiplier:.2f}"]
        nxt = rstate.level + 1
        if nxt <= REVEAL_SOLUTION:
            name = "solution" if nxt == REVEAL_SOLUTION else f"hint {nxt}"
            parts.append(f"{name} drops it to x{REVEAL_MULTIPLIER[nxt]:.2f}")
        parts.append(f"free hints {self.session.budget.remaining}")
        if not rstate.solution_shown:
            ok, why = rstate.can_open(REVEAL_SOLUTION, self.elapsed_think)
            if not ok:
                parts.append(f"answer locked: {why}")
        return "   ".join(parts)

    def say(self, text: str, style: str = "") -> None:
        feedback = self.query_one("#feedback", Static)
        feedback.update(text)
        feedback.set_classes(f"feedback {style}".strip())

    # ---- reveal -------------------------------------------------------------

    def _mount_reveal(self, widget_id: str, title: str, body: str) -> None:
        box = self.query_one("#hints", Vertical)
        box.mount(Vertical(
            Static(title, classes="hint-title", markup=False),
            Static(body.rstrip(), classes="hint-body", markup=False),
            id=widget_id, classes="hint",
        ))

    def next_hint(self) -> str:
        """Open exactly one more hint level. Returns a reason when it refuses."""
        rstate = self.rstate
        level = rstate.level + 1
        if level > REVEAL_HINT3 or level > self.item.max_hint_level:
            return "no hints left, press a for the full solution"
        ok, why = rstate.can_open(level, self.elapsed_think)
        if not ok:
            self._ask_for_attempt("hint")
            return why
        rstate.open(level)
        self._opened.append(level)
        body = self._text(self.item.hint(level) or "")
        self._mount_reveal(f"hint-{level}", HINT_LABEL.get(level, f"hint {level}"), body)
        self.session.budget.spend()
        self.session.state.record_reveal(self.item.id, level, int(self.elapsed_think * 1000))
        self._refresh_meter()
        return ""

    def reveal_solution(self) -> str:
        rstate = self.rstate
        if rstate.solution_shown:
            return "the solution is already open"
        ok, why = rstate.can_open(REVEAL_SOLUTION, self.elapsed_think)
        if not ok:
            self._ask_for_attempt("solution")
            return why
        rstate.open(REVEAL_SOLUTION)
        self._opened.append(REVEAL_SOLUTION)
        body = self._text(self.item.solution)
        self._mount_reveal("solution", "solution   this item now scores zero", body)
        self.session.budget.spend()
        self.session.state.record_reveal(self.item.id, REVEAL_SOLUTION,
                                         int(self.elapsed_think * 1000))
        self._refresh_meter()
        return ""

    def _ask_for_attempt(self, pending: str = "") -> None:
        """Mount the one line attempt field the gate is waiting for.

        The reveal that hit the gate is remembered and replayed once the line is
        typed, so satisfying the gate never costs a second keystroke.
        """
        self._pending_reveal = pending or self._pending_reveal
        if self.rstate.attempted or self.query("#hypothesis"):
            return
        self.mount(Input(placeholder="one line: what did you try, and what happened?",
                         id="hypothesis", classes="hypothesis"),
                   after=self.query_one("#hints", Vertical))
        self.call_after_refresh(lambda: self.query_one("#hypothesis", Input).focus())

    def _replay_pending_reveal(self) -> None:
        pending, self._pending_reveal = self._pending_reveal, ""
        if pending == "hint":
            reason = self.next_hint()
        elif pending == "solution":
            reason = self.reveal_solution()
        else:
            return
        if reason:
            self.say(reason, "warn")

    def toggle_explain(self) -> str:
        if self._answered is None and not self.rstate.solution_shown:
            return "answer it first, or press a for the solution"
        if self._explain_shown:
            for widget in self.query("#explain"):
                widget.remove()
            self._explain_shown = False
            return ""
        body = self._explain_text or self._text(self.item.explain)
        if not body.strip():
            return "this item has no extra explanation"
        self._mount_reveal("explain", "why", body)
        self._explain_shown = True
        return ""

    # ---- answering ----------------------------------------------------------

    def _collect(self):
        if self.query("#choices"):
            options = self.query_one("#choices", OptionList)
            index = options.highlighted
            if index is None or index >= len(self._choice_keys):
                return ""
            return self._choice_keys[index]
        fields = list(self.item.answer.fields)
        if self.item.answer.kind == "numeric":
            return {name: self.query_one("#" + field_id(name), Input).value for name in fields}
        if self.query("#answer"):
            return self.query_one("#answer", Input).value
        return ""

    @staticmethod
    def _blank(response) -> bool:
        if isinstance(response, dict):
            return not any(str(v).strip() for v in response.values())
        return not str(response).strip()

    def submit(self) -> None:
        if self._answered is not None:
            return
        response = self._collect()
        if self._blank(response):
            self.say("type an answer first, or press a to reveal the solution", "warn")
            return
        self.rstate.attempted = True
        elapsed_ms = int((time.time() - self._started) * 1000)
        with self._seeded():
            ok, explain = self.session.answer_item(
                self.item, response, elapsed_ms, self._hypothesis)
        self._answered = ok
        self._explain_text = explain or ""
        if ok:
            self.say(f"correct.  scored {self.rstate.multiplier:.2f}."
                      "  enter next, e why, q back", "ok")
        else:
            self.say("wrong.  h for a hint, a for the solution, r to retry,"
                      " enter to move on", "bad")
        self._refresh_meter()
        self.blur_answer()
        self.post_message(self.Answered(self.item, ok))

    async def retry(self) -> None:
        """Same item, same reveal cost, fresh seed values.

        The reveal state deliberately survives a retry. If it did not, three
        hints then `r` would buy a full score, and the whole cost table would be
        decoration. What comes back is every level the learner already paid for,
        re-rendered against the new values, and nothing else.
        """
        self._variant += 1
        self._answered = None
        self._explain_text = ""
        self._explain_shown = False
        self._started = time.time()
        self.rstate.think_started = self._started
        self._view = self._render_item()
        await self.remove_children()
        await self.mount_all(list(self.compose()))
        self._remount_opened()
        self._refresh_meter()
        self.call_after_refresh(self.focus_answer)

    def _remount_opened(self) -> None:
        """Put back exactly the levels this learner has opened, and no others."""
        for level in sorted(self._opened):
            if level == REVEAL_SOLUTION:
                self._mount_reveal("solution", "solution   this item now scores zero",
                                   self._text(self.item.solution))
            else:
                self._mount_reveal(f"hint-{level}", HINT_LABEL.get(level, f"hint {level}"),
                                   self._text(self.item.hint(level) or ""))
        if self._hypothesis:
            self._mount_reveal("attempt", "you tried", self._hypothesis)

    # ---- messages -----------------------------------------------------------

    def on_input_submitted(self, event: Input.Submitted) -> None:
        event.stop()
        if event.input.id == "hypothesis":
            self._hypothesis = event.value.strip()
            if self._hypothesis:
                self.rstate.attempted = True
                event.input.remove()
                self._mount_reveal("attempt", "you tried", self._hypothesis)
                self._replay_pending_reveal()
                self._refresh_meter()
                self.call_after_refresh(self.focus_answer)
            return
        self.submit()

    def on_option_list_option_selected(self, event: OptionList.OptionSelected) -> None:
        event.stop()
        self.submit()


class ItemRunnerScreen(Screen):
    """Runs a list of items through `PracticeView`. Practice and drill share it.

    The single letter bindings only fire when a text input does not have focus,
    because a focused `Input` swallows printable keys. So a submitted answer
    blurs the input, `escape` blurs it on demand, and `ctrl+g` and `ctrl+o`
    reach the hint and the solution without leaving the field.
    """

    BINDINGS = [
        Binding("enter", "submit", "submit"),
        Binding("h", "hint", "hint"),
        Binding("a", "answer", "answer"),
        Binding("e", "explain", "why"),
        Binding("r", "retry", "retry"),
        Binding("s", "skip", "skip"),
        Binding("escape", "leave_input", "back"),
        Binding("ctrl+b", "app.back", "back", show=False),
        Binding("i", "focus_input", "type", show=False),
        Binding("ctrl+g", "hint", "hint", show=False),
        Binding("ctrl+o", "answer", "answer", show=False),
        Binding("q", "app.back", "back"),
    ]

    heading = "practice"

    def __init__(self, session, items: list[Item], *, heading: str = "",
                 name: str | None = None) -> None:
        super().__init__(name=name)
        self.session = session
        self.items = list(items)
        self.index = 0
        self.correct = 0
        self.wrong = 0
        if heading:
            self.heading = heading

    def compose(self) -> ComposeResult:
        yield Header(show_clock=False)
        yield Static(self.heading, id="screen-title", classes="screen-title", markup=False)
        yield VerticalScroll(id="body")
        yield Footer()

    def on_mount(self) -> None:
        self.app.sub_title = P.course_clock(self.session)
        self._show_current()

    @property
    def view(self) -> PracticeView | None:
        found = self.query(PracticeView)
        return found.first() if found else None

    def _show_current(self) -> None:
        body = self.query_one("#body", VerticalScroll)
        body.remove_children()
        if self.index >= len(self.items):
            body.mount(Static(self._summary(), classes="done", markup=False))
            return
        body.mount(PracticeView(self.session, self.items[self.index],
                                index=self.index, total=len(self.items)))

    def _summary(self) -> str:
        if not self.items:
            return "nothing to practise here. press q to go back."
        return (f"done.  {self.correct} correct, {self.wrong} wrong,"
                f" {len(self.items)} items.\n\npress q to go back.")

    def advance(self) -> None:
        self.index += 1
        self._show_current()

    # ---- actions ------------------------------------------------------------

    def action_submit(self) -> None:
        view = self.view
        if view is None:
            return
        if view.answered is None:
            view.submit()
        else:
            self.advance()

    def action_hint(self) -> None:
        view = self.view
        if view is None:
            return
        reason = view.next_hint()
        if reason:
            view.say(reason, "warn")

    def action_answer(self) -> None:
        view = self.view
        if view is None:
            return
        reason = view.reveal_solution()
        if reason:
            view.say(reason, "warn")

    def action_explain(self) -> None:
        view = self.view
        if view is None:
            return
        reason = view.toggle_explain()
        if reason:
            view.say(reason, "warn")

    async def action_retry(self) -> None:
        view = self.view
        if view is not None:
            await view.retry()

    def action_skip(self) -> None:
        if self.view is not None:
            self.advance()

    def action_leave_input(self) -> None:
        """Escape is the way out, in at most two presses.

        The answer field swallows plain letters while it has focus, so `q` types a
        q instead of going back. First escape releases the field and the letter
        keys work again. Second escape leaves the screen. A learner who just holds
        escape always ends up back where they came from, without having to know
        either rule. ctrl+b leaves immediately, since ctrl combinations are not
        swallowed by the input.
        """
        if self.focused is not None:
            self.set_focus(None)
            view = self.view
            if view is not None:
                view.say("keys are live. esc again to go back.")
        else:
            self.app.action_back()

    def action_focus_input(self) -> None:
        view = self.view
        if view is not None:
            view.focus_answer()

    # ---- messages -----------------------------------------------------------

    def on_practice_view_answered(self, event: PracticeView.Answered) -> None:
        if event.correct:
            self.correct += 1
        else:
            self.wrong += 1
        P.sync_module_states(self.session)
        self.app.sub_title = P.course_clock(self.session)


class PracticeScreen(ItemRunnerScreen):
    """Every item in one module, in authoring order."""

    def __init__(self, session, module, name: str | None = None) -> None:
        super().__init__(session, module.items,
                         heading=f"{module.id.upper()}  {module.title}  -  practice",
                         name=name)
        self.module = module
