"""Data model for course content.

Everything the app renders or grades is one of these. They are plain dataclasses so
they can be built from YAML without a framework and compared in tests.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path


class ItemType(str, Enum):
    MCQ = "mcq"
    FILL = "fill"
    NUMERIC = "numeric"
    PREDICT_OUTPUT = "predict_output"
    ORDER_STEPS = "order_steps"
    WRITE_COMMAND = "write_command"
    PCAP = "pcap"
    CONFIG_FIX = "config_fix"


class LabKind(str, Enum):
    GUIDED = "guided"
    BUILD = "build"
    DRILL = "drill"


class CheckStatus(str, Enum):
    OK = "ok"
    FAIL = "fail"
    SKIP = "skip"


# Reveal levels. 0 means nothing revealed.
REVEAL_NONE = 0
REVEAL_HINT1 = 1
REVEAL_HINT2 = 2
REVEAL_HINT3 = 3
REVEAL_SOLUTION = 4

# Score multiplier per reveal level, from the design. Revealing costs credit but is
# never blocked, because a stuck learner who cannot proceed learns nothing at all.
REVEAL_MULTIPLIER = {
    REVEAL_NONE: 1.00,
    REVEAL_HINT1: 0.80,
    REVEAL_HINT2: 0.55,
    REVEAL_HINT3: 0.30,
    REVEAL_SOLUTION: 0.00,
}


@dataclass
class Answer:
    """How an item is graded.

    kind:
      choice        - value is the correct choice key
      regex         - value is a regex matched against the learner's text
      exact         - value is compared after whitespace and case normalisation
      numeric       - fields maps name -> {value, tolerance, normalize}
      order         - value is the correct ordered list of step keys
      state         - verify is a shell snippet run in the sandbox; exit 0 means correct
    """

    kind: str
    value: object = None
    fields: dict = field(default_factory=dict)
    verify: str = ""
    node: str = ""
    accept: list[str] = field(default_factory=list)


@dataclass
class Item:
    id: str
    module: str
    type: ItemType
    prompt: str
    answer: Answer
    difficulty: int = 3
    tags: list[str] = field(default_factory=list)
    timebox_s: int = 120
    given: str = ""
    choices: dict[str, str] = field(default_factory=dict)
    steps: dict[str, str] = field(default_factory=dict)
    hints: list[str] = field(default_factory=list)
    solution: str = ""
    explain: str = ""
    seed_vars: dict[str, str] = field(default_factory=dict)
    lab: str = ""

    def hint(self, level: int) -> str | None:
        """Return hint text for a 1-based reveal level, or None if it does not exist."""
        if 1 <= level <= len(self.hints):
            return self.hints[level - 1]
        return None

    @property
    def max_hint_level(self) -> int:
        return len(self.hints)


@dataclass
class Check:
    """One verifier check, as parsed from a CHECK line."""

    id: str
    status: CheckStatus
    weight: int
    message: str
    hint: str = ""

    @property
    def ok(self) -> bool:
        return self.status is CheckStatus.OK


@dataclass
class CheckRun:
    """Result of one whole verifier invocation."""

    checks: list[Check] = field(default_factory=list)
    exit_code: int = 0
    stderr: str = ""
    artifacts: list[str] = field(default_factory=list)

    @property
    def env_error(self) -> bool:
        """Exit 2 means the environment broke, which never counts against the learner."""
        return self.exit_code == 2

    @property
    def earned(self) -> int:
        return sum(c.weight for c in self.checks if c.ok)

    @property
    def total(self) -> int:
        return sum(c.weight for c in self.checks if c.status is not CheckStatus.SKIP)

    @property
    def score(self) -> float:
        return self.earned / self.total if self.total else 0.0

    @property
    def critical_failed(self) -> list[Check]:
        """Weight 3 and above is critical. Negative checks always carry weight 3."""
        return [c for c in self.checks if c.weight >= 3 and c.status is CheckStatus.FAIL]

    @property
    def passed(self) -> bool:
        if self.env_error or not self.checks:
            return False
        return self.score >= 0.9 and not self.critical_failed

    def failed(self) -> list[Check]:
        return [c for c in self.checks if c.status is CheckStatus.FAIL]


@dataclass
class Lab:
    id: str
    module: str
    kind: LabKind
    title: str
    prompt: str
    root: Path
    topo: dict = field(default_factory=dict)
    timebox_s: int = 1800
    tags: list[str] = field(default_factory=list)
    difficulty: int = 3
    seed_vars: dict[str, str] = field(default_factory=dict)
    hints: list[str] = field(default_factory=list)
    solution: str = ""
    explain: str = ""
    entry_node: str = ""
    steps: list[dict] = field(default_factory=list)

    @property
    def setup(self) -> Path:
        return self.root / "setup.sh"

    @property
    def check(self) -> Path:
        return self.root / "check.sh"

    @property
    def teardown(self) -> Path:
        return self.root / "teardown.sh"

    def hint(self, level: int) -> str | None:
        if 1 <= level <= len(self.hints):
            return self.hints[level - 1]
        return None

    @property
    def max_hint_level(self) -> int:
        return len(self.hints)


@dataclass
class Module:
    id: str
    title: str
    outcome: str
    hours: float
    root: Path
    deps: list[str] = field(default_factory=list)
    order: int = 0
    lesson: str = ""
    items: list[Item] = field(default_factory=list)
    labs: list[Lab] = field(default_factory=list)
    optional: bool = False

    def lab_by_kind(self, kind: LabKind) -> Lab | None:
        for lab in self.labs:
            if lab.kind is kind:
                return lab
        return None
