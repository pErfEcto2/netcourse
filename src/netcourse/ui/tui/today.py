"""The home screen.

One CONTINUE line naming the next thing to do, one DUE line with the drill count,
and the module table. Nothing else, because a home screen that lists everything
tells the learner nothing.
"""

from __future__ import annotations

from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import VerticalScroll
from textual.screen import Screen
from textual.widgets import DataTable, Footer, Header, Static

from .. import progress as P


class TodayScreen(Screen):
    BINDINGS = [
        # The module table holds focus, so the arrow keys browse. Enter opens
        # whatever is highlighted, which is the only thing a learner can predict.
        # `c` jumps to the exact next step instead, which is what the CONTINUE
        # line at the top is offering.
        Binding("enter", "continue_course", "open", priority=True),
        Binding("c", "resume", "continue"),
        Binding("o", "open_module", "open", show=False),
        Binding("m", "modules", "modules"),
        Binding("r", "drill", "drill"),
        Binding("s", "stats", "stats"),
        Binding("q", "app.quit_app", "quit"),
    ]

    def __init__(self, session, name: str | None = None) -> None:
        super().__init__(name=name)
        self.session = session
        self.step = P.NextStep()
        self.rows: list[P.ModuleRow] = []

    def compose(self) -> ComposeResult:
        yield Header(show_clock=False)
        with VerticalScroll(id="body"):
            yield Static("CONTINUE", classes="section")
            yield Static("", id="continue-line", classes="continue-line", markup=False)
            yield Static("", id="continue-detail", classes="continue-detail", markup=False)
            yield Static("DUE", classes="section")
            yield Static("", id="due-line", classes="due-line", markup=False)
            yield Static("MODULES", classes="section")
            yield DataTable(id="modules", cursor_type="row", zebra_stripes=False)
            yield Static("", id="content-errors", classes="due-line", markup=False)
        yield Footer()

    def on_mount(self) -> None:
        table = self.query_one("#modules", DataTable)
        table.add_columns("module", "title", "done", "labs", "drills")
        self.refresh_view()
        # Focus the table so the arrow keys browse straight away. Without this the
        # list looks selectable and is not, which is worse than a static list.
        table.focus()
        self._point_at_next_step()

    def _point_at_next_step(self) -> None:
        """Start the cursor on the module the course wants next.

        Then Enter and the CONTINUE line agree on the first press, and the learner
        can still arrow away to anything else.
        """
        if not self.step.module_id:
            return
        table = self.query_one("#modules", DataTable)
        for index, row in enumerate(self.rows):
            if row.id == self.step.module_id:
                try:
                    table.move_cursor(row=index)
                except Exception:
                    pass
                return

    def on_screen_resume(self) -> None:
        self.refresh_view()

    def refresh_view(self) -> None:
        P.sync_module_states(self.session)
        self.rows = P.module_rows(self.session)
        self.step = P.next_step(self.session, self.rows)
        self.app.sub_title = P.course_clock(self.session)

        self.query_one("#continue-line", Static).update("> " + self.step.headline())
        self.query_one("#continue-detail", Static).update("  " + (self.step.detail or ""))

        due = self.session.state.drill_count()
        due_line = self.query_one("#due-line", Static)
        due_line.update(f"{due} drill item{'' if due == 1 else 's'}"
                        if due else "nothing due, the queue is empty")
        due_line.set_classes("due-line" if due else "due-line clear")

        # A module another author has half written is skipped by the loader, not
        # fatal. Say so, rather than letting it vanish silently.
        errors = list(getattr(self.session.course, "errors", []) or [])
        problems = self.query_one("#content-errors", Static)
        if errors:
            problems.update(f"{len(errors)} module{'' if len(errors) == 1 else 's'}"
                            " will not load:\n  " + "\n  ".join(errors[:4]))
        else:
            problems.update("")

        table = self.query_one("#modules", DataTable)
        cursor = table.cursor_row
        table.clear()
        for row in self.rows:
            marker = "" if row.unlocked else "  (locked)"
            table.add_row(
                row.id.upper(),
                row.title[:34] + marker,
                row.bar(),
                row.labs_cell,
                row.drills_cell,
                key=row.id,
            )
        if self.rows:
            table.move_cursor(row=min(cursor, len(self.rows) - 1))

    # ---- actions ------------------------------------------------------------

    def action_continue_course(self) -> None:
        """Enter follows what you are pointing at.

        If the module table has focus, you have deliberately highlighted a module,
        so open that module and let its menu decide. Falling through to the global
        next step there is how a learner who wanted the theory lands in the
        questions instead. With the table unfocused, Enter resumes the course.
        """
        if self.rows:
            self.action_open_module()
            return
        self.action_resume()

    def action_resume(self) -> None:
        """Jump to the exact next step named on the CONTINUE line."""
        step = self.step
        module = self.session.course.by_id(step.module_id) if step.module_id else None
        if step.kind == "lesson" and module:
            self.app.open_lesson(module)
        elif step.kind == "practice" and module:
            self.app.open_practice(module)
        elif step.kind == "lab" and step.lab_id:
            self.app.open_lab(self.session.course.lab(step.lab_id))
        elif step.kind == "drill":
            if step.lab_id:
                self.app.open_lab(self.session.course.lab(step.lab_id))
            else:
                self.app.open_drill()
        else:
            self.notify("nothing left to do. press s for the stats.")

    def action_open_module(self) -> None:
        table = self.query_one("#modules", DataTable)
        if not self.rows:
            return
        index = table.cursor_row or 0
        index = max(0, min(index, len(self.rows) - 1))
        row = self.rows[index]
        if not row.unlocked:
            self.notify(f"{row.id.upper()} is locked. master the earlier modules first.",
                        severity="warning")
            return
        module = self.session.course.by_id(row.id)
        if module is not None:
            self.app.open_module(module)

    def on_data_table_row_selected(self, event: DataTable.RowSelected) -> None:
        event.stop()
        self.action_open_module()

    def action_modules(self) -> None:
        self.app.open_modules()

    def action_drill(self) -> None:
        self.app.open_drill()

    def action_stats(self) -> None:
        self.app.open_stats()
