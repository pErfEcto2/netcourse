"""The lab screen.

Topology on the left with the task, checks on the right. `Enter` hands the real
terminal to a shell inside a node, which is the only way readline, vim and mtr
behave normally. On return the verifier runs by itself, because a learner who has
to remember to press verify will forget.

Teardown is not optional. It happens on abandon, on reset, on unmount and on app
exit. A container left running after the learner walked away is a bug.
"""

from __future__ import annotations

import time
from contextlib import contextmanager

from textual import work
from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import Horizontal, Vertical, VerticalScroll
from textual.screen import Screen
from textual.widgets import Footer, Header, Static

from ...core.models import REVEAL_HINT3, REVEAL_SOLUTION, CheckRun
from ...core.reveal import decode
from ...core.runner import Session
from ...core.seed import render
from .. import progress as P

MARK = {"ok": "ok  ", "fail": "FAIL", "skip": "skip"}
CHECK_CLASS = {"ok": "check pass", "fail": "check fail", "skip": "check skip"}


@contextmanager
def lab_ops(session: Session):
    """A short lived `Session` owned by the calling thread.

    Starting a lab takes tens of seconds of docker work, so it cannot run on the
    UI thread. But `State` opens sqlite with check_same_thread on, so the session
    that records a lab has to be used from the thread that created it. Each lab
    operation therefore gets its own session on whichever thread does the work.
    The `LabSession` it hands back is plain data plus a `Sandbox`, so it outlives
    the session that made it and any thread can pass it to the next operation.

    The alternative is one connection shared across threads, which is a core
    change, not a driver one.
    """
    worker = Session(session.content_dir, session.state_dir)
    try:
        yield worker
    finally:
        worker.close()


def as_dict(topo) -> dict:
    """Accept either the raw spec or the parsed `Topology` the sandbox carries."""
    if isinstance(topo, dict):
        return topo
    return {"nodes": topo.nodes, "segments": topo.segments, "links": topo.links,
            "routes": topo.routes, "entry": topo.entry}


def resolve(topo, values: dict) -> dict:
    """Substitute the learner's seed values everywhere in a topology spec.

    The lab prompt and the topology both carry {{placeholders}}. Showing them raw
    tells the learner to configure 10.{{octet}}.1.10, which is nobody's address.
    """
    if isinstance(topo, dict):
        return {k: resolve(v, values) for k, v in topo.items()}
    if isinstance(topo, list):
        return [resolve(v, values) for v in topo]
    if isinstance(topo, str):
        return render(topo, values)
    return topo


def topology_summary(topo) -> str:
    """A few lines describing the wiring, so the learner does not have to guess."""
    topo = as_dict(topo)
    lines: list[str] = []
    nodes = topo.get("nodes") or {}
    if isinstance(nodes, list):
        nodes = {name: {} for name in nodes}
    lines.append("nodes   " + ", ".join(nodes) if nodes else "nodes   none")
    for name, spec in nodes.items():
        for key, value in ((spec or {}).get("sysctls") or {}).items():
            lines.append(f"        {name}  {key}={value}")
    for seg, spec in (topo.get("segments") or {}).items():
        members = (spec or {}).get("members") or {}
        joined = ", ".join(f"{node} {cidr}" for node, cidr in members.items())
        lines.append(f"switch  {seg}: {joined}")
    for link in topo.get("links") or []:
        left = f"{link.get('a')} {link.get('a_ip', '')}".strip()
        right = f"{link.get('b')} {link.get('b_ip', '')}".strip()
        mtu = f"  mtu {link['mtu']}" if link.get("mtu") else ""
        lines.append(f"link    {left} <-> {right}{mtu}")
    for node, routes in (topo.get("routes") or {}).items():
        for route in routes:
            via = f" via {route['via']}" if route.get("via") else ""
            dev = f" dev {route['dev']}" if route.get("dev") else ""
            lines.append(f"route   {node}: {route.get('to', 'default')}{via}{dev}")
    return "\n".join(lines)


class LabScreen(Screen):
    BINDINGS = [
        Binding("enter", "shell", "shell"),
        Binding("v", "verify", "verify"),
        Binding("h", "hint", "hint"),
        Binding("n", "next_node", "node"),
        Binding("x", "reset", "reset"),
        Binding("X", "abandon", "abandon"),
        Binding("q", "abandon", "back"),
        Binding("escape", "escape_out", "back"),
        Binding("A", "solution", "solution", show=False),
    ]

    def __init__(self, session, lab, name: str | None = None) -> None:
        super().__init__(name=name)
        self.session = session
        self.lab = lab
        self.lab_session = None
        self.current_node = ""
        self.node_names: list[str] = []
        self._stopping = False
        nodes = lab.topo.get("nodes") or {}
        self.node_names = list(nodes if isinstance(nodes, dict) else {n: {} for n in nodes})
        self.current_node = lab.entry_node or (self.node_names[0] if self.node_names else "")

    # ---- layout -------------------------------------------------------------

    def compose(self) -> ComposeResult:
        yield Header(show_clock=False)
        yield Static(f"{self.lab.id}  {self.lab.title}", classes="screen-title", markup=False)
        with Horizontal(id="lab-columns"):
            with VerticalScroll(id="lab-left"):
                yield Static("", id="topo", classes="topo", markup=False)
                yield Static("", id="task", classes="task", markup=False)
                yield Vertical(id="lab-hints", classes="hints")
            with VerticalScroll(id="lab-right"):
                yield Static("", id="lab-status", classes="lab-status", markup=False)
                yield Vertical(id="checks")
                yield Static("", id="score", classes="score", markup=False)
        yield Footer()

    def on_mount(self) -> None:
        self.app.sub_title = P.course_clock(self.session)
        values = self._values()
        self.query_one("#topo", Static).update(
            topology_summary(resolve(self.lab.topo, values)))
        self.query_one("#task", Static).update(render(self.lab.prompt, values))
        self._status(f"node {self.current_node}   starting the topology, this takes a moment")
        self._start()

    def on_unmount(self) -> None:
        # Last line of defence. A lab must never outlive its screen.
        self._stop()

    # ---- helpers ------------------------------------------------------------

    def _status(self, text: str, style: str = "") -> None:
        widget = self.query_one("#lab-status", Static)
        widget.update(text)
        widget.set_classes(f"lab-status {style}".strip())

    @property
    def rstate(self):
        return self.session.reveal_state(self.lab.id)

    @property
    def elapsed_think(self) -> float:
        started = self.rstate.think_started
        return time.time() - started if started else 0.0

    def _values(self) -> dict:
        return self.lab_session.values if self.lab_session else self.session.values_for(self.lab)

    # ---- lifecycle ----------------------------------------------------------

    @work(thread=True, exclusive=True, group="lab-lifecycle")
    def _start(self, stop_first=None) -> None:
        if stop_first is not None:
            with lab_ops(self.session) as ops:
                try:
                    ops.stop_lab(stop_first)
                except Exception:
                    pass
        try:
            with lab_ops(self.session) as ops:
                lab_session = ops.start_lab(self.lab)
        except Exception as exc:  # docker missing, image missing, sudo refused
            self.app.call_from_thread(
                self._status, f"cannot start this lab: {exc}", "bad")
            return
        self.app.call_from_thread(self._after_start, lab_session)

    def _after_start(self, lab_session) -> None:
        self.lab_session = lab_session
        self.app.register_lab(lab_session)
        if self.rstate.think_started is None:
            self.rstate.think_started = time.time()
        self.query_one("#topo", Static).update(
            topology_summary(lab_session.sandbox.topo))
        self.query_one("#task", Static).update(lab_session.prompt())
        running = ", ".join(lab_session.sandbox.running_nodes()) or "none"
        self._status(f"node {self.current_node}   up: {running}   enter for a shell", "ok")
        self._verify()

    def _stop(self) -> None:
        lab_session, self.lab_session = self.lab_session, None
        if lab_session is not None and not self._stopping:
            self._stopping = True
            try:
                self.app.stop_lab(lab_session)
            finally:
                self._stopping = False

    # ---- verify -------------------------------------------------------------

    @work(thread=True, exclusive=True, group="lab-verify")
    def _verify(self) -> None:
        lab_session = self.lab_session
        if lab_session is None:
            return
        try:
            with lab_ops(self.session) as ops:
                run = ops.verify_lab(lab_session, want_hints=lab_session.hint_level > 0)
        except Exception as exc:
            self.app.call_from_thread(self._status, f"the verifier failed: {exc}", "bad")
            return
        self.app.call_from_thread(self._render_checks, run)

    def _render_checks(self, run: CheckRun) -> None:
        # Running the verifier is an attempt. That is what opens the gate on the
        # last hint, so a learner who has actually tried is never held back.
        self.rstate.attempted = True
        box = self.query_one("#checks", Vertical)
        box.remove_children()
        if run.env_error:
            self._status("environment error, this does not count against you", "warn")
            box.mount(Static(run.stderr.strip()[:400] or "no detail",
                             classes="check", markup=False))
            return
        for check in run.checks:
            mark = MARK.get(check.status.value, "?   ")
            box.mount(Static(f"{mark}  {check.id:<26} {check.message}",
                             classes=CHECK_CLASS.get(check.status.value, "check"),
                             markup=False))
            if check.hint and check.status.value == "fail":
                box.mount(Static(f"hint: {check.hint}", classes="check-hint", markup=False))
        score = self.query_one("#score", Static)
        score.update(f"score {run.earned}/{run.total}"
                     + ("   PASSED" if run.passed else ""))
        score.set_classes("score pass" if run.passed else "score")
        if run.passed:
            self._status(f"node {self.current_node}   passed, q to go back", "ok")
        else:
            failed = len(run.failed())
            self._status(f"node {self.current_node}   {failed} check"
                         f"{'' if failed == 1 else 's'} still failing", "warn")
        P.sync_module_states(self.session)
        self.app.sub_title = P.course_clock(self.session)

    # ---- actions ------------------------------------------------------------

    def action_shell(self) -> None:
        lab_session = self.lab_session
        if lab_session is None:
            self._status("the lab is not up, nothing to shell into", "warn")
            return
        result = self.app.run_lab_shell(lab_session, self.current_node)
        if result is None:
            self._status("this terminal cannot be suspended,"
                         " use: nc lab " + self.lab.id + " --keep", "warn")
            return
        self._status(f"node {self.current_node}   back from the shell, verifying")
        self._verify()

    def action_verify(self) -> None:
        if self.lab_session is None:
            self._status("the lab is not up yet", "warn")
            return
        self._status(f"node {self.current_node}   verifying")
        self._verify()

    def action_next_node(self) -> None:
        if not self.node_names:
            return
        index = (self.node_names.index(self.current_node) + 1) % len(self.node_names) \
            if self.current_node in self.node_names else 0
        self.current_node = self.node_names[index]
        self._status(f"node {self.current_node}   enter for a shell")

    def action_hint(self) -> None:
        level = self.rstate.level + 1
        if level > REVEAL_HINT3 or level > self.lab.max_hint_level:
            self._status("no hints left, shift+A reveals the whole solution", "warn")
            return
        ok, why = self.rstate.can_open(level, self.elapsed_think)
        if not ok:
            self._status(f"hint {level} is locked: {why}", "warn")
            return
        self.rstate.open(level)
        if self.lab_session is not None:
            self.lab_session.hint_level = max(self.lab_session.hint_level, level)
        body = render(decode(self.lab.hint(level) or ""), self._values())
        self._mount_hint(f"lab-hint-{level}", f"hint {level}", body)
        self.session.budget.spend()
        self.session.state.record_reveal(self.lab.id, level, int(self.elapsed_think * 1000))

    def action_solution(self) -> None:
        if self.rstate.solution_shown:
            return
        ok, why = self.rstate.can_open(REVEAL_SOLUTION, self.elapsed_think)
        if not ok:
            self._status(f"the solution is locked: {why}", "warn")
            return
        self.rstate.open(REVEAL_SOLUTION)
        if self.lab_session is not None:
            self.lab_session.hint_level = REVEAL_SOLUTION
        body = render(decode(self.lab.solution), self._values())
        self._mount_hint("lab-solution", "solution   this lab now scores zero", body)
        self.session.budget.spend()
        self.session.state.record_reveal(self.lab.id, REVEAL_SOLUTION,
                                         int(self.elapsed_think * 1000))

    def _mount_hint(self, widget_id: str, title: str, body: str) -> None:
        box = self.query_one("#lab-hints", Vertical)
        box.mount(Vertical(
            Static(title, classes="hint-title", markup=False),
            Static(body.rstrip(), classes="hint-body", markup=False),
            id=widget_id, classes="hint",
        ))

    def action_reset(self) -> None:
        self._status("tearing the topology down and rebuilding it")
        old, self.lab_session = self.lab_session, None
        if old is not None:
            self.app.forget_lab(old)
        self.query_one("#checks", Vertical).remove_children()
        self.query_one("#score", Static).update("")
        self._start(stop_first=old)

    def action_abandon(self) -> None:
        self._stop()
        self.app.back_from_lab()

    def action_escape_out(self) -> None:
        """Escape leaves, but not on the first press.

        Leaving tears the topology down, and a learner halfway through a ruleset
        should not lose it to a stray keypress. The first escape warns, the second
        one within a few seconds actually leaves. Escape still always gets you out,
        which is the property that matters.
        """
        import time
        now = time.time()
        last = getattr(self, "_escape_armed_at", 0.0)
        if now - last < 5.0:
            self.action_abandon()
            return
        self._escape_armed_at = now
        self.notify(
            "escape again within 5s to leave. this tears the topology down. "
            "x resets it, v verifies.",
            severity="warning", timeout=5)
