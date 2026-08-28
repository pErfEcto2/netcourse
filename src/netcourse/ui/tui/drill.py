"""Drill: the items you missed or leaned on hints for, run through the practice widget."""

from __future__ import annotations

from .. import progress as P
from .practice import ItemRunnerScreen

DRILL_LIMIT = 20


class DrillScreen(ItemRunnerScreen):
    def __init__(self, session, limit: int = DRILL_LIMIT, name: str | None = None) -> None:
        items = P.drill_items(session, limit=limit)
        heading = (f"drill  -  {len(items)} item{'' if len(items) == 1 else 's'} queued"
                   if items else "drill  -  the queue is empty")
        super().__init__(session, items, heading=heading, name=name)
