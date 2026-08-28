"""Stats. Numbers only, no charts, because a terminal chart of six data points lies."""

from __future__ import annotations

from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import VerticalScroll
from textual.screen import Screen
from textual.widgets import DataTable, Footer, Header, Static

from .. import progress as P


class StatsScreen(Screen):
    BINDINGS = [
        Binding("r", "drill", "drill"),
        Binding("q,escape", "app.back", "back"),
    ]

    def __init__(self, session, name: str | None = None) -> None:
        super().__init__(name=name)
        self.session = session

    def compose(self) -> ComposeResult:
        yield Header(show_clock=False)
        yield Static("stats", classes="screen-title")
        with VerticalScroll(id="body"):
            yield Static("", id="totals", classes="stat-line", markup=False)
            yield DataTable(id="per-module", cursor_type="row")
        yield Footer()

    def on_mount(self) -> None:
        table = self.query_one("#per-module", DataTable)
        table.add_columns("module", "done", "items", "labs", "drills", "due")
        self.refresh_view()

    def on_screen_resume(self) -> None:
        self.refresh_view()

    def refresh_view(self) -> None:
        stats = self.session.state.stats()
        totals = P.course_totals(self.session)
        attempts = stats["attempts"] or 0
        accuracy = (stats["correct"] / attempts * 100) if attempts else 0.0
        lines = [
            f"time on task     {P.fmt_minutes(stats['minutes'])}"
            f" of ~{self.session.course.total_hours:.0f}h",
            f"modules green    {totals['modules_done']}/{totals['modules']}",
            f"items correct    {stats['correct']}/{attempts}  ({accuracy:.0f}% of attempts)",
            f"items green      {totals['items_ok']}/{totals['items']}",
            f"labs passed      {stats['labs_passed']}  ({stats['labs_clean']} with no hint)",
            f"reveals used     {stats['reveals']}"
            f"   free hints left {self.session.budget.remaining}",
            f"drill queue      {stats['drill_due']}",
        ]
        self.query_one("#totals", Static).update("\n".join(lines))
        table = self.query_one("#per-module", DataTable)
        table.clear()
        for row in P.module_rows(self.session):
            table.add_row(
                row.id.upper(),
                row.bar(),
                f"{row.items_ok}/{row.items_total}",
                row.labs_cell,
                row.drills_cell,
                str(row.due) if row.due else "-",
            )
        self.app.sub_title = P.course_clock(self.session)

    def action_drill(self) -> None:
        self.app.open_drill()
