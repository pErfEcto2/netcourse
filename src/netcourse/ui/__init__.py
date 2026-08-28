"""User interface drivers.

Two drivers sit on the same core: a full-screen Textual app in `tui/`, and a
line-mode fallback in `plain.py` for a dumb terminal. Neither holds any grading,
gating or scheduling logic of its own. Everything they know they learn from
`netcourse.core`, so the two behave identically.
"""

from __future__ import annotations

__all__ = ["progress", "plain"]
