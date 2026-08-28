"""Lesson reader. Markdown, scrolled, with practice one key away."""

from __future__ import annotations

from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import VerticalScroll
from textual.screen import Screen
from textual.widgets import Footer, Header, Markdown, Static

from .. import progress as P


class LessonScreen(Screen):
    BINDINGS = [
        Binding("j,down", "scroll_down", "down", show=False),
        Binding("k,up", "scroll_up", "up", show=False),
        Binding("space,pagedown", "page_down", "page"),
        Binding("p,enter", "practice", "practice"),
        Binding("q,escape", "app.back", "back"),
    ]

    def __init__(self, session, module, name: str | None = None) -> None:
        super().__init__(name=name)
        self.session = session
        self.module = module

    def compose(self) -> ComposeResult:
        yield Header(show_clock=False)
        yield Static(f"{self.module.id.upper()}  {self.module.title}  -  lesson",
                     classes="screen-title", markup=False)
        with VerticalScroll(id="body"):
            if self.module.lesson.strip():
                yield Markdown(self.module.lesson)
            else:
                yield Static("this module has no lesson text yet.", classes="dim")
        yield Footer()

    def on_mount(self) -> None:
        P.mark_lesson_seen(self.session, self.module.id)
        P.sync_module_states(self.session)
        self.app.sub_title = P.course_clock(self.session)
        self.query_one("#body", VerticalScroll).focus()

    def _body(self) -> VerticalScroll:
        return self.query_one("#body", VerticalScroll)

    def action_scroll_down(self) -> None:
        self._body().scroll_down()

    def action_scroll_up(self) -> None:
        self._body().scroll_up()

    def action_page_down(self) -> None:
        self._body().scroll_page_down()

    def action_practice(self) -> None:
        self.app.open_practice(self.module)
