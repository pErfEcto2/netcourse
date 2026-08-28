"""Session orchestration.

Ties content, seed, sandbox, verifier and state together. The UI drives this and
holds no logic of its own, so the plain CLI and the TUI behave identically.
"""

from __future__ import annotations

import os
import secrets
import time
from dataclasses import dataclass, field
from pathlib import Path

from . import sandbox as sbx
from .content import Course, load_course
from .grade import run_verifier
from .models import CheckRun, Item, Lab
from .reveal import HintBudget, RevealState
from .seed import load_or_create, render, resolve_all
from .state import State

APP_DIR = Path(__file__).resolve().parents[3]
DEFAULT_CONTENT = APP_DIR / "content"
DEFAULT_STATE = APP_DIR / "state"
LAB_LIB = Path(__file__).resolve().parents[1] / "lab" / "lib.sh"


def new_run_id() -> str:
    return secrets.token_hex(4)


def prefix_for(run_id: str) -> str:
    """Short, unique, and inside the interface-name budget once a veth index is appended."""
    return "nc" + run_id[:4]


@dataclass
class LabSession:
    lab: Lab
    run_id: str
    prefix: str
    values: dict[str, str]
    sandbox: sbx.Sandbox
    lab_dir: Path
    started: float = field(default_factory=time.time)
    hint_level: int = 0
    last_run: CheckRun | None = None

    @property
    def elapsed_s(self) -> float:
        return time.time() - self.started

    def env(self) -> dict[str, str]:
        env = dict(os.environ)
        env.update({
            "LAB_ID": self.lab.id,
            "LAB_SEED": self.values.get("__seed__", ""),
            "LAB_DIR": str(self.lab_dir),
            "LAB_NS_PREFIX": self.prefix,
            "NC_RUN_ID": self.run_id,
            "NC_LIB": str(LAB_LIB),
            "LAB_ROOT": str(self.lab.root),
        })
        for name, value in self.values.items():
            if not name.startswith("__"):
                env[f"NC_VAR_{name}"] = value
        return env

    def prompt(self) -> str:
        return render(self.lab.prompt, self.values)

    def hint(self, level: int) -> str | None:
        text = self.lab.hint(level)
        return render(text, self.values) if text else None

    def solution(self) -> str:
        return render(self.lab.solution, self.values)


class Session:
    """One learner, one content tree, one state file."""

    def __init__(self, content_dir: Path = DEFAULT_CONTENT, state_dir: Path = DEFAULT_STATE):
        # Resolve both. A relative state dir reaches docker as a bind mount source,
        # and `docker run -v relative/path:/lab` is rejected outright.
        self.content_dir = Path(content_dir).resolve()
        self.state_dir = Path(state_dir).resolve()
        self.state_dir.mkdir(parents=True, exist_ok=True)
        self.state = State(self.state_dir / "progress.db")
        self.seed = load_or_create(self.state_dir / "seed")
        self.course: Course = load_course(self.content_dir)
        self.budget = HintBudget()
        self.reveals: dict[str, RevealState] = {}

    # ---- reveal ------------------------------------------------------------

    def reveal_state(self, item_id: str) -> RevealState:
        if item_id not in self.reveals:
            self.reveals[item_id] = RevealState()
        return self.reveals[item_id]

    def values_for(self, obj: Item | Lab) -> dict[str, str]:
        values = resolve_all(obj.seed_vars, self.seed, obj.id)
        values["__seed__"] = self.seed
        return values

    # ---- items -------------------------------------------------------------

    def render_item(self, item: Item) -> dict:
        values = self.values_for(item)
        return {
            "id": item.id,
            "type": item.type.value,
            "prompt": render(item.prompt, values),
            "given": render(item.given, values),
            "choices": {k: render(v, values) for k, v in item.choices.items()},
            "steps": {k: render(v, values) for k, v in item.steps.items()},
            "timebox_s": item.timebox_s,
            "values": values,
        }

    def answer_item(self, item: Item, response, elapsed_ms: int = 0,
                    hypothesis: str = "") -> tuple[bool, str]:
        import copy

        from .grade import grade_item
        values = self.values_for(item)
        rstate = self.reveal_state(item.id)
        # Grade against a rendered COPY. Writing the rendered values back into the
        # loaded item would replace the template permanently, so a retry under a
        # different seed would grade against the previous seed's answer.
        graded = copy.deepcopy(item)
        if graded.answer.kind == "numeric":
            for name, spec in list(graded.answer.fields.items()):
                spec = dict(spec)
                spec["value"] = render(str(spec.get("value", "")), values)
                graded.answer.fields[name] = spec
        elif isinstance(graded.answer.value, str):
            graded.answer.value = render(graded.answer.value, values)
        graded.answer.accept = [render(a, values) for a in graded.answer.accept]
        ok = grade_item(graded, response)
        score = rstate.multiplier if ok else 0.0
        self.state.record_attempt(
            item.id, item.module, ok, elapsed_ms, rstate.level, score,
            seed=self.seed, response=str(response), hypothesis=hypothesis,
        )
        explain = render(item.explain, values)
        return ok, explain

    # ---- labs --------------------------------------------------------------

    def start_lab(self, lab: Lab) -> LabSession:
        run_id = new_run_id()
        prefix = prefix_for(run_id)
        values = self.values_for(lab)
        lab_dir = self.state_dir / "labs" / run_id
        lab_dir.mkdir(parents=True, exist_ok=True)
        topo = _render_topo(lab.topo, values)
        sandbox = sbx.Sandbox(run_id=run_id, prefix=prefix, topo=topo, lab_dir=lab_dir)
        self.state.open_run(run_id, lab.id, prefix)
        session = LabSession(lab=lab, run_id=run_id, prefix=prefix, values=values,
                             sandbox=sandbox, lab_dir=lab_dir)
        try:
            sandbox.up()
            if lab.setup.exists():
                from subprocess import run as _run
                _run(["bash", str(lab.setup)], env=session.env(),
                     cwd=str(lab.root), capture_output=True, text=True, timeout=180)
        except Exception:
            self.stop_lab(session)
            raise
        return session

    def verify_lab(self, session: LabSession, only: str = "",
                   want_hints: bool = False) -> CheckRun:
        run = run_verifier(session.lab.check, session.env(), only=only, want_hints=want_hints)
        session.last_run = run
        if not run.env_error:
            self.state.record_lab(session.lab.id, session.lab.module, run.score,
                                  run.passed, session.hint_level, seed=self.seed)
        return run

    def stop_lab(self, session: LabSession) -> None:
        try:
            if session.lab.teardown.exists():
                from subprocess import run as _run
                _run(["bash", str(session.lab.teardown)], env=session.env(),
                     cwd=str(session.lab.root), capture_output=True, text=True, timeout=120)
        except Exception:
            pass
        try:
            session.sandbox.down()
        finally:
            self.state.close_run(session.run_id)

    # ---- housekeeping ------------------------------------------------------

    def reap(self) -> int:
        return sbx.reap(self.state.open_run_ids())

    def close(self) -> None:
        self.state.close()


def _render_topo(topo: dict, values: dict[str, str]):
    """Substitute seed values everywhere in the topology spec."""
    if isinstance(topo, dict):
        return {k: _render_topo(v, values) for k, v in topo.items()}
    if isinstance(topo, list):
        return [_render_topo(v, values) for v in topo]
    if isinstance(topo, str):
        return render(topo, values)
    return topo
