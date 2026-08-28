"""The full-screen app.

`run_app(content_dir, state_dir)` is what `nc` calls. It returns a process exit
code.

The app owns three things the screens must not own:
  - the one `Session`, so there is one sqlite handle and one seed,
  - the list of running labs, so a lab is torn down even if a screen is destroyed
    in a way the screen itself never sees,
  - the terminal, because only the App can suspend it for the lab shell.
"""

from __future__ import annotations

import os
import time
from pathlib import Path

from textual.app import App, SuspendNotSupported
from textual.binding import Binding

from ...core.content import ContentError
from ...core.runner import DEFAULT_CONTENT, DEFAULT_STATE, Session
from .. import progress as P

MINUTE_TICK_S = 60.0


class NetcourseApp(App[int]):
    """Header carries the course clock. Footer carries the live key map."""

    CSS_PATH = "app.tcss"
    TITLE = "netcourse"
    BINDINGS = [
        Binding("question_mark", "help", "help"),
        Binding("Q", "quit_app", "quit"),
    ]

    def __init__(self, session: Session) -> None:
        super().__init__()
        self.session = session
        self.active_labs: list = []
        self._shut = False
        self._clock_from = time.monotonic()

    # ---- lifecycle ----------------------------------------------------------

    def on_mount(self) -> None:
        from .today import TodayScreen

        if os.environ.get("NC_NO_REAP") != "1":
            try:
                # The reaper removes every nc.run container this state file does
                # not know about. That is right for one learner on one box, and
                # wrong when a second copy of the app is running a lab from a
                # different state directory. NC_NO_REAP=1 turns it off.
                self.session.reap()
            except Exception:
                # No docker, or no sudo. Labs report it properly when opened.
                pass
        P.sync_module_states(self.session)
        self.sub_title = P.course_clock(self.session)
        self.set_interval(MINUTE_TICK_S, self._bank_time)
        self.push_screen(TodayScreen(self.session))

    def on_unmount(self) -> None:
        self._teardown()

    def _bank_time(self) -> None:
        now = time.monotonic()
        minutes = (now - self._clock_from) / 60.0
        self._clock_from = now
        if minutes > 0:
            self.session.state.add_minutes(minutes)
        self.sub_title = P.course_clock(self.session)

    def _teardown(self) -> None:
        if self._shut:
            return
        self._shut = True
        self.stop_all_labs()
        try:
            self._bank_time()
        except Exception:
            pass
        try:
            self.session.close()
        except Exception:
            pass

    # ---- labs ---------------------------------------------------------------

    def register_lab(self, lab_session) -> None:
        if lab_session not in self.active_labs:
            self.active_labs.append(lab_session)

    def stop_lab(self, lab_session) -> None:
        if lab_session is None:
            return
        try:
            self.session.stop_lab(lab_session)
        except Exception:
            pass
        if lab_session in self.active_labs:
            self.active_labs.remove(lab_session)

    def forget_lab(self, lab_session) -> None:
        """Drop a lab from the teardown list because something else is stopping it."""
        if lab_session in self.active_labs:
            self.active_labs.remove(lab_session)

    def stop_all_labs(self) -> None:
        for lab_session in list(self.active_labs):
            self.stop_lab(lab_session)

    def run_lab_shell(self, lab_session, node: str):
        """Hand the real terminal over. Returns None when the driver cannot suspend."""
        try:
            with self.suspend():
                return lab_session.sandbox.shell(node)
        except SuspendNotSupported:
            return None

    def back_from_lab(self) -> None:
        if len(self.screen_stack) > 1:
            self.pop_screen()

    # ---- navigation ---------------------------------------------------------

    def open_modules(self) -> None:
        from .modules import ModulesScreen

        self.push_screen(ModulesScreen(self.session))

    def open_module(self, module) -> None:
        from .modules import ModuleScreen

        if module is not None:
            self.push_screen(ModuleScreen(self.session, module))

    def open_lesson(self, module) -> None:
        from .lesson import LessonScreen

        if module is not None:
            self.push_screen(LessonScreen(self.session, module))

    def open_practice(self, module) -> None:
        from .practice import PracticeScreen

        if module is None:
            return
        if not module.items:
            self.notify("this module has no questions yet")
            return
        self.push_screen(PracticeScreen(self.session, module))

    def open_lab(self, lab) -> None:
        from .labscreen import LabScreen

        if lab is None:
            self.notify("that lab is not in the content tree")
            return
        self.push_screen(LabScreen(self.session, lab))

    def open_drill(self) -> None:
        from .drill import DrillScreen

        self.push_screen(DrillScreen(self.session))

    def open_stats(self) -> None:
        from .stats import StatsScreen

        self.push_screen(StatsScreen(self.session))

    # ---- actions ------------------------------------------------------------

    def action_help(self) -> None:
        from .help import HelpScreen

        if isinstance(self.screen, HelpScreen):
            return
        self.push_screen(HelpScreen())

    def action_back(self) -> None:
        if len(self.screen_stack) > 1:
            self.pop_screen()
        else:
            self.action_quit_app()

    def action_quit_app(self) -> None:
        self._teardown()
        self.exit(0)


def make_app(content_dir: Path | str = DEFAULT_CONTENT,
             state_dir: Path | str = DEFAULT_STATE) -> NetcourseApp:
    """Build the app. Separate from `run_app` so tests can drive it headless."""
    session = Session(Path(content_dir), Path(state_dir))
    return NetcourseApp(session)


def run_app(content_dir: Path | str = DEFAULT_CONTENT,
            state_dir: Path | str = DEFAULT_STATE) -> int:
    try:
        app = make_app(content_dir, state_dir)
    except ContentError as exc:
        print(f"the content tree will not load: {exc}")
        print("run `nc validate` for the full list")
        return 1
    app.run()
    return int(app.return_code or 0)


__all__ = ["NetcourseApp", "make_app", "run_app"]
