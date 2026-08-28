"""Line mode driver.

For a terminal that cannot run the full-screen app: a serial console, a CI log, a
`ssh -T`, or `TERM=dumb`. It covers practice and drill only, because a lab needs
an interactive shell anyway and `nc lab <id> --keep` already gives you one.

It calls exactly the same core functions as the Textual driver, including the
same `RevealState.can_open` gate, so the two cannot drift apart on scoring or on
what is allowed to be revealed.

Commands are colon prefixed. An answer of `a` in a multiple choice question is a
real answer, so a bare `a` can never also mean "reveal the solution" here.
"""

from __future__ import annotations

import time
from pathlib import Path

from ..core.content import ContentError
from ..core.models import (
    REVEAL_HINT3,
    REVEAL_MULTIPLIER,
    REVEAL_SOLUTION,
    Item,
)
from ..core.reveal import decode
from ..core.runner import DEFAULT_CONTENT, DEFAULT_STATE, Session
from ..core.seed import render
from . import progress as P

RULE = "-" * 72
HINT_LABEL = {1: "hint 1, orientation", 2: "hint 2, method", 3: "hint 3, scaffold"}

MENU_HELP = """commands
  <number>   practice that module
  d          drill the queue
  s          stats
  ?          this help
  q          quit"""

ITEM_HELP = """commands
  <text>     your answer, then enter
  :h         next hint
  :a         reveal the solution
  :e         why this answer is right
  :r         retry the same item with fresh values
  :s         skip
  :?         this help
  :q         back to the menu"""


class PlainDriver:
    """One learner, one terminal, no screen control codes."""

    def __init__(self, session: Session, read=input, write=print) -> None:
        self.session = session
        self.read = read
        self.write = write

    # ---- io -----------------------------------------------------------------

    def say(self, text: str = "") -> None:
        self.write(text)

    def ask(self, prompt: str) -> str:
        try:
            return self.read(prompt)
        except (EOFError, KeyboardInterrupt):
            return ":q"

    # ---- menu ---------------------------------------------------------------

    def run(self) -> int:
        self.say("netcourse, line mode. type ? for the commands.")
        while True:
            rows = self.menu()
            answer = self.ask("> ").strip().lower()
            if answer in ("q", ":q", "quit", "exit"):
                return 0
            if answer in ("?", ":?", "help"):
                self.say(MENU_HELP)
                continue
            if answer in ("d", "drill"):
                self.run_items(P.drill_items(self.session), "drill")
                continue
            if answer in ("s", "stats"):
                self.stats()
                continue
            if answer.isdigit() and 1 <= int(answer) <= len(rows):
                module = self.session.course.by_id(rows[int(answer) - 1].id)
                if module is None or not module.items:
                    self.say("that module has no questions yet.")
                    continue
                self.run_items(module.items, f"{module.id} {module.title}")
                continue
            if answer:
                self.say("no. type a module number, d, s, ? or q.")

    def menu(self) -> list[P.ModuleRow]:
        P.sync_module_states(self.session)
        rows = P.module_rows(self.session)
        step = P.next_step(self.session, rows)
        self.say()
        self.say(RULE)
        self.say(f"continue   {step.headline()}")
        self.say(f"           {step.detail}")
        due = self.session.state.drill_count()
        self.say(f"due        {due} drill item{'' if due == 1 else 's'}"
                 f"     {P.course_clock(self.session)}")
        self.say(RULE)
        for index, row in enumerate(rows, 1):
            lock = "" if row.unlocked else "  (locked)"
            self.say(f" {index:>2}  {row.id.upper():<5} {row.title[:34]:<34}"
                     f" {row.bar()}  items {row.items_ok}/{row.items_total}"
                     f"  labs {row.labs_cell}  drills {row.drills_cell}{lock}")
        return rows

    def stats(self) -> None:
        stats = self.session.state.stats()
        totals = P.course_totals(self.session)
        attempts = stats["attempts"] or 0
        accuracy = (stats["correct"] / attempts * 100) if attempts else 0.0
        self.say()
        self.say(f"time on task   {P.fmt_minutes(stats['minutes'])}")
        self.say(f"modules green  {totals['modules_done']}/{totals['modules']}")
        self.say(f"items correct  {stats['correct']}/{attempts} ({accuracy:.0f}%)")
        self.say(f"items green    {totals['items_ok']}/{totals['items']}")
        self.say(f"labs passed    {stats['labs_passed']}"
                 f" ({stats['labs_clean']} with no hint)")
        self.say(f"reveals used   {stats['reveals']}")
        self.say(f"drill queue    {stats['drill_due']}")

    # ---- items --------------------------------------------------------------

    def run_items(self, items: list[Item], title: str) -> None:
        items = list(items)
        if not items:
            self.say("nothing to practise there.")
            return
        correct = 0
        wrong = 0
        for index, item in enumerate(items):
            result = self.run_item(item, index, len(items), title)
            if result is None:
                break
            if result:
                correct += 1
            else:
                wrong += 1
        P.sync_module_states(self.session)
        self.say(f"\n{correct} correct, {wrong} wrong.")

    def run_item(self, item: Item, index: int, total: int, title: str) -> bool | None:
        """One item. Returns True, False, or None when the learner goes back."""
        session = self.session
        base_seed = session.seed
        variant = 0
        rstate = session.reveal_state(item.id)
        if rstate.think_started is None:
            rstate.think_started = time.time()
        started = time.time()
        hypothesis = ""
        answered: bool | None = None
        opened: list[int] = []
        pending: list[str] = []

        def elapsed_think() -> float:
            return time.time() - (rstate.think_started or time.time())

        def seed_now() -> str:
            return P.variant_seed(base_seed, variant)

        with P.seeded(session, seed_now()):
            view = session.render_item(item)
        self.show_item(item, view, index, total, title, variant)

        while True:
            # A command the gate interrupted is replayed once the gate is happy,
            # so satisfying it never costs the learner a second keystroke.
            line = pending.pop(0) if pending else self.ask("answer > ").strip()
            command = line.lower()

            if command in (":q", ":quit"):
                return None
            if command in (":?", ":help"):
                self.say(ITEM_HELP)
                continue
            if command == ":s":
                return None if answered is None else answered
            if command == ":h":
                level = rstate.level + 1
                if level > REVEAL_HINT3 or level > item.max_hint_level:
                    self.say("no hints left. :a reveals the full solution.")
                    continue
                ok, why = rstate.can_open(level, elapsed_think())
                if not ok:
                    hypothesis = self.gate(why, rstate, hypothesis, pending, command)
                    continue
                rstate.open(level)
                opened.append(level)
                self.say(f"\n{HINT_LABEL.get(level, f'hint {level}')}")
                self.say("  " + render(decode(item.hint(level) or ""), view["values"]))
                session.budget.spend()
                session.state.record_reveal(item.id, level, int(elapsed_think() * 1000))
                self.say(self.meter(rstate, elapsed_think()))
                continue
            if command == ":a":
                if rstate.solution_shown:
                    self.say("the solution is already open.")
                    continue
                ok, why = rstate.can_open(REVEAL_SOLUTION, elapsed_think())
                if not ok:
                    hypothesis = self.gate(why, rstate, hypothesis, pending, command)
                    continue
                rstate.open(REVEAL_SOLUTION)
                opened.append(REVEAL_SOLUTION)
                self.say("\nsolution, this item now scores zero")
                self.say(indent(render(decode(item.solution), view["values"])))
                session.budget.spend()
                session.state.record_reveal(item.id, REVEAL_SOLUTION,
                                            int(elapsed_think() * 1000))
                self.say(self.meter(rstate, elapsed_think()))
                continue
            if command == ":e":
                if answered is None and not rstate.solution_shown:
                    self.say("answer it first, or :a for the solution.")
                    continue
                text = render(item.explain, view["values"])
                self.say("\nwhy")
                self.say(indent(text) if text.strip() else "  no extra explanation.")
                continue
            if command == ":r":
                # The reveal state survives a retry on purpose. Three hints then
                # :r must not buy back a full score.
                variant += 1
                answered = None
                started = time.time()
                with P.seeded(session, seed_now()):
                    view = session.render_item(item)
                self.show_item(item, view, index, total, title, variant)
                for level in sorted(opened):
                    if level == REVEAL_SOLUTION:
                        self.say("\nsolution")
                        self.say(indent(render(decode(item.solution), view["values"])))
                    else:
                        self.say(f"\n{HINT_LABEL.get(level, f'hint {level}')}")
                        self.say("  " + render(decode(item.hint(level) or ""),
                                               view["values"]))
                continue
            if command.startswith(":"):
                self.say("unknown command. :? for the list.")
                continue

            if answered is not None:
                # already graded, an empty line moves on
                if not line:
                    return answered
                self.say("this item is graded. enter to move on, :r to retry.")
                continue

            response = self.collect(item, line)
            if self.blank(response):
                self.say("type an answer, or :a to reveal the solution.")
                continue
            rstate.attempted = True
            with P.seeded(session, seed_now()):
                ok, explain = session.answer_item(
                    item, response, int((time.time() - started) * 1000), hypothesis)
            answered = ok
            if ok:
                self.say(f"correct. scored {rstate.multiplier:.2f}."
                         " enter for the next item, :e for why.")
            else:
                self.say("wrong. :h for a hint, :a for the solution, :r to retry,"
                         " enter to move on.")

    def gate(self, why: str, rstate, hypothesis: str, retry: list[str], command: str) -> str:
        """Show the reason, and collect the attempt line when that is what is missing."""
        self.say(f"locked: {why}")
        if not rstate.attempted:
            line = self.ask("one line, what did you try and what happened? > ").strip()
            if line:
                rstate.attempted = True
                retry.append(command)
                return line
        return hypothesis

    @staticmethod
    def meter(rstate, elapsed_think: float) -> str:
        parts = [f"score x{rstate.multiplier:.2f}"]
        nxt = rstate.level + 1
        if nxt <= REVEAL_SOLUTION:
            name = "solution" if nxt == REVEAL_SOLUTION else f"hint {nxt}"
            parts.append(f"{name} drops it to x{REVEAL_MULTIPLIER[nxt]:.2f}")
        ok, why = rstate.can_open(REVEAL_SOLUTION, elapsed_think)
        if not ok:
            parts.append(f"solution locked: {why}")
        return "  ".join(parts)

    def show_item(self, item: Item, view: dict, index: int, total: int,
                  title: str, variant: int) -> None:
        self.say()
        self.say(RULE)
        tag = f"  retry {variant}" if variant else ""
        self.say(f"{title}   {index + 1} of {total}   {item.id}  {item.type.value}{tag}")
        self.say(RULE)
        if (view["given"] or "").strip():
            self.say(indent(view["given"].rstrip()))
            self.say()
        self.say(view["prompt"])
        if view["choices"]:
            self.say()
            for key, text in view["choices"].items():
                self.say(f"  {key})  {text}")
            self.say("\nanswer with the letter.")
        if view["steps"]:
            self.say()
            for key, text in view["steps"].items():
                self.say(f"  {key})  {text}")
            self.say("\nanswer with the keys in order, space or comma separated.")
        fields = list(item.answer.fields)
        if item.answer.kind == "numeric" and len(fields) > 1:
            self.say("\nanswer with " + ", ".join(f"{name}=<value>" for name in fields))
        rstate = self.session.reveal_state(item.id)
        self.say(self.meter(rstate, time.time() - (rstate.think_started or time.time())))
        self.say(":? for the commands.")

    @staticmethod
    def collect(item: Item, line: str):
        """Turn one typed line into the response shape the grader expects."""
        fields = list(item.answer.fields)
        if item.answer.kind != "numeric":
            return line
        if len(fields) == 1 and "=" not in line:
            return {fields[0]: line.strip()}
        out = {name: "" for name in fields}
        for part in line.replace(",", " ").split():
            if "=" in part:
                name, _, value = part.partition("=")
                if name.strip() in out:
                    out[name.strip()] = value.strip()
        return out

    @staticmethod
    def blank(response) -> bool:
        if isinstance(response, dict):
            return not any(str(v).strip() for v in response.values())
        return not str(response).strip()


def indent(text: str, prefix: str = "  ") -> str:
    return "\n".join(prefix + line for line in (text or "").splitlines())


def run_plain(content_dir: Path | str = DEFAULT_CONTENT,
              state_dir: Path | str = DEFAULT_STATE,
              read=input, write=print) -> int:
    """Entry point for `nc --no-tui`."""
    try:
        session = Session(Path(content_dir), Path(state_dir))
    except ContentError as exc:
        write(f"the content tree will not load: {exc}")
        write("run `nc validate` for the full list")
        return 1
    driver = PlainDriver(session, read=read, write=write)
    try:
        return driver.run()
    finally:
        session.close()


__all__ = ["PlainDriver", "run_plain"]
