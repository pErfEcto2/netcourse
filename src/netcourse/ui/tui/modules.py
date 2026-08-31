"""Module list, and the menu for one module."""

from __future__ import annotations

from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import VerticalScroll
from textual.screen import Screen
from textual.widgets import DataTable, Footer, Header, OptionList, Static
from textual.widgets.option_list import Option

from ...core.models import LabKind
from .. import progress as P


class ModulesScreen(Screen):
    BINDINGS = [
        Binding("enter", "open", "open", priority=True),
        Binding("q,escape", "app.back", "back"),
    ]

    def __init__(self, session, name: str | None = None) -> None:
        super().__init__(name=name)
        self.session = session
        self.rows: list[P.ModuleRow] = []

    def compose(self) -> ComposeResult:
        yield Header(show_clock=False)
        yield Static("modules", classes="screen-title")
        with VerticalScroll(id="body"):
            yield DataTable(id="modules", cursor_type="row")
            yield Static("", id="outcome", classes="dim", markup=False)
        yield Footer()

    def on_mount(self) -> None:
        table = self.query_one("#modules", DataTable)
        table.add_columns("module", "title", "done", "labs", "drills", "due", "h")
        self.refresh_view()
        table.focus()

    def on_screen_resume(self) -> None:
        self.refresh_view()

    def refresh_view(self) -> None:
        P.sync_module_states(self.session)
        self.rows = P.module_rows(self.session)
        self.app.sub_title = P.course_clock(self.session)
        table = self.query_one("#modules", DataTable)
        cursor = table.cursor_row
        table.clear()
        for row in self.rows:
            table.add_row(
                row.id.upper(),
                row.title[:34] + ("" if row.unlocked else "  (locked)"),
                row.bar(),
                row.labs_cell,
                row.drills_cell,
                str(row.due) if row.due else "-",
                f"{row.hours:g}",
                key=row.id,
            )
        if self.rows:
            table.move_cursor(row=min(cursor, len(self.rows) - 1))
            self._show_outcome()

    def _show_outcome(self) -> None:
        module = self._current()
        if module is not None:
            self.query_one("#outcome", Static).update(module.outcome.strip())

    def _current(self):
        if not self.rows:
            return None
        table = self.query_one("#modules", DataTable)
        index = max(0, min(table.cursor_row or 0, len(self.rows) - 1))
        return self.session.course.by_id(self.rows[index].id)

    def on_data_table_row_highlighted(self, event: DataTable.RowHighlighted) -> None:
        self._show_outcome()

    def on_data_table_row_selected(self, event: DataTable.RowSelected) -> None:
        event.stop()
        self.action_open()

    def action_open(self) -> None:
        if self.rows:
            table = self.query_one("#modules", DataTable)
            index = max(0, min(table.cursor_row or 0, len(self.rows) - 1))
            row = self.rows[index]
            if not row.unlocked:
                self.notify(f"{row.id.upper()} is locked. master the earlier modules first.",
                            severity="warning")
                return
        module = self._current()
        if module is not None:
            self.app.open_module(module)


class ModuleScreen(Screen):
    """One module: the lesson, the questions, and each lab."""

    BINDINGS = [
        Binding("enter", "open", "open", priority=True),
        Binding("q,escape", "app.back", "back"),
    ]

    def __init__(self, session, module, name: str | None = None) -> None:
        super().__init__(name=name)
        self.session = session
        self.module = module
        self._targets: list[tuple[str, object]] = []

    def compose(self) -> ComposeResult:
        yield Header(show_clock=False)
        yield Static(f"{self.module.id.upper()}  {self.module.title}",
                     classes="screen-title", markup=False)
        with VerticalScroll(id="body"):
            yield Static(self.module.outcome.strip(), classes="dim", markup=False)
            yield OptionList(id="menu")
        yield Footer()

    def on_mount(self) -> None:
        self.refresh_view()

    def on_screen_resume(self) -> None:
        self.refresh_view()

    def refresh_view(self) -> None:
        P.sync_module_states(self.session)
        row = P.module_row(self.session, self.module)
        self.app.sub_title = P.course_clock(self.session)
        menu = self.query_one("#menu", OptionList)
        index = menu.highlighted
        menu.clear_options()
        self._targets = []

        if self.module.lesson:
            mark = "read" if row.lesson_seen else "new "
            self._add(menu, f"[{mark}]  lesson", ("lesson", None))
        self._add(menu, f"[{row.items_ok}/{row.items_total}]  practice questions",
                  ("practice", None))
        for lab in sorted(self.module.labs, key=lambda x: (x.kind.value, x.id)):
            status = self.session.state.lab_status(lab.id)
            mark = "pass" if status.get("passed") else (
                f"{status['score']:.0%}".rjust(4) if status.get("attempts") else "new ")
            kind = "drill" if lab.kind is LabKind.DRILL else lab.kind.value
            self._add(menu, f"[{mark}]  {kind} lab  -  {lab.title}", ("lab", lab))
        if row.due:
            self._add(menu, f"[{row.due:>4}]  drill the missed items", ("drill", None))
        # Always leave something highlighted, so the first Enter is predictable.
        if index is not None and index < len(self._targets):
            menu.highlighted = index
        elif self._targets:
            menu.highlighted = 0
        menu.focus()

    def _add(self, menu: OptionList, label: str, target) -> None:
        menu.add_option(Option(label))
        self._targets.append(target)

    def action_open(self) -> None:
        menu = self.query_one("#menu", OptionList)
        index = menu.highlighted
        if index is None or index >= len(self._targets):
            return
        kind, payload = self._targets[index]
        if kind == "lesson":
            self.app.open_lesson(self.module)
        elif kind == "practice":
            self.app.open_practice(self.module)
        elif kind == "lab":
            self.app.open_lab(payload)
        elif kind == "drill":
            self.app.open_drill()

    def on_option_list_option_selected(self, event: OptionList.OptionSelected) -> None:
        event.stop()
        self.action_open()
