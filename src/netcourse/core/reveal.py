"""Hint ladder and its cost.

Three hints then the full solution. Levels are strictly non-overlapping by
authoring convention:
  h1 orientation - names the layer or the concept, no syntax
  h2 method      - names the exact tool, table or field, no values
  h3 scaffold    - the structure with the learner's values blanked

Only revealed levels are ever handed to the UI, so an unrevealed hint is not
sitting in a widget waiting to be spoiled by a stray keypress.
"""

from __future__ import annotations

import codecs
from dataclasses import dataclass

from .models import (
    REVEAL_HINT3,
    REVEAL_MULTIPLIER,
    REVEAL_NONE,
    REVEAL_SOLUTION,
)

# Levels that need a deliberate act before they open. Cheap to satisfy, expensive
# enough that reflex-pressing stops.
GATED_LEVELS = {REVEAL_HINT3, REVEAL_SOLUTION}
THINK_TIMER_S = 10

ENC_PREFIX = "!enc:"


def encode(text: str) -> str:
    """Obfuscate a solution in the compiled content file.

    This is not security. It stops `grep -r` or an idle `less` over the repo from
    burning an item by accident. The YAML source stays plainly readable for authors.
    """
    if not text:
        return text
    return ENC_PREFIX + codecs.encode(text, "rot13")


def decode(text: str) -> str:
    if text and text.startswith(ENC_PREFIX):
        return codecs.decode(text[len(ENC_PREFIX):], "rot13")
    return text


@dataclass
class RevealState:
    """Tracks what the learner has opened for one item, and what it cost."""

    level: int = REVEAL_NONE
    max_hints: int = 3
    attempted: bool = False
    think_started: float | None = None

    @property
    def multiplier(self) -> float:
        return REVEAL_MULTIPLIER.get(min(self.level, REVEAL_SOLUTION), 0.0)

    @property
    def solution_shown(self) -> bool:
        return self.level >= REVEAL_SOLUTION

    def next_level(self) -> int:
        return min(self.level + 1, REVEAL_SOLUTION)

    def can_open(self, level: int, elapsed_think_s: float = 0.0) -> tuple[bool, str]:
        """Whether a level may open now, and why not if it may not."""
        if level <= self.level:
            return True, ""
        if level > REVEAL_SOLUTION:
            return False, "nothing further to reveal"
        if level in GATED_LEVELS:
            if not self.attempted:
                return False, "type one line saying what you tried first"
            if elapsed_think_s < THINK_TIMER_S:
                left = THINK_TIMER_S - elapsed_think_s
                return False, f"think for {left:.0f}s more"
        return True, ""

    def open(self, level: int) -> None:
        self.level = max(self.level, min(level, REVEAL_SOLUTION))


def score_for(correct: bool, state: RevealState) -> float:
    """Credit earned for one item. A revealed solution scores zero but is still
    marked studied, because reading the answer is better than abandoning."""
    if not correct:
        return 0.0
    return state.multiplier


class HintBudget:
    """Five free hints per session. After that a hint costs one correct drill item.

    The point is not to punish. It is to make the learner notice that they are
    leaning on hints, at the moment they are doing it.
    """

    FREE_PER_SESSION = 5

    def __init__(self, free: int = FREE_PER_SESSION):
        self.free = free
        self.used = 0
        self.owed = 0

    @property
    def remaining(self) -> int:
        return max(0, self.free - self.used)

    def spend(self) -> bool:
        """Record one hint. Returns True while hints are still free."""
        self.used += 1
        if self.used > self.free:
            self.owed += 1
            return False
        return True

    def repay(self) -> None:
        self.owed = max(0, self.owed - 1)
