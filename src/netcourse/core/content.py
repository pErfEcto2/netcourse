"""Content loading and validation.

Lessons are Markdown. Everything gradable is YAML. Both are validated on load,
because a broken hint ladder or a missing verifier should surface at `nc validate`
time and not halfway through a lab.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

import yaml

from .models import Answer, Item, ItemType, Lab, LabKind, Module

REQUIRED_HINTS = 3


class ContentError(Exception):
    pass


@dataclass
class Course:
    modules: list[Module] = field(default_factory=list)
    root: Path = Path(".")
    errors: list[str] = field(default_factory=list)

    def by_id(self, module_id: str) -> Module | None:
        for m in self.modules:
            if m.id == module_id:
                return m
        return None

    def item(self, item_id: str) -> Item | None:
        for m in self.modules:
            for i in m.items:
                if i.id == item_id:
                    return i
        return None

    def lab(self, lab_id: str) -> Lab | None:
        for m in self.modules:
            for lab in m.labs:
                if lab.id == lab_id:
                    return lab
        return None

    @property
    def core(self) -> list[Module]:
        return [m for m in self.modules if not m.optional]

    @property
    def total_hours(self) -> float:
        return sum(m.hours for m in self.modules)

    def unlocked(self, state) -> list[Module]:
        """A module opens when every dependency is mastered."""
        out = []
        for m in self.modules:
            if all(state.module_state(dep) == "mastered" for dep in m.deps):
                out.append(m)
        return out


def _load_yaml(path: Path):
    if not path.exists():
        return None
    try:
        return yaml.safe_load(path.read_text()) or None
    except yaml.YAMLError as exc:
        raise ContentError(f"{path}: {exc}") from exc


def _answer(raw: dict, where: str) -> Answer:
    if not isinstance(raw, dict):
        raise ContentError(f"{where}: answer must be a mapping")
    kind = raw.get("kind")
    if not kind:
        raise ContentError(f"{where}: answer.kind is required")
    return Answer(
        kind=kind,
        value=raw.get("value"),
        fields=raw.get("fields") or {},
        verify=raw.get("verify", ""),
        node=raw.get("node", ""),
        accept=list(raw.get("accept") or []),
    )


def _item(raw: dict, module_id: str, where: str) -> Item:
    if "id" not in raw:
        raise ContentError(f"{where}: item is missing an id")
    item_id = raw["id"]
    try:
        itype = ItemType(raw.get("type", "mcq"))
    except ValueError as exc:
        raise ContentError(f"{item_id}: unknown type {raw.get('type')!r}") from exc
    hints = list(raw.get("hints") or [])
    if len(hints) < REQUIRED_HINTS:
        raise ContentError(
            f"{item_id}: needs {REQUIRED_HINTS} hints (orientation, method, scaffold), got {len(hints)}"
        )
    if not raw.get("solution"):
        raise ContentError(f"{item_id}: a full solution is required")
    return Item(
        id=item_id,
        module=module_id,
        type=itype,
        prompt=str(raw.get("prompt", "")).strip(),
        answer=_answer(raw.get("answer") or {}, item_id),
        difficulty=int(raw.get("difficulty", 3)),
        tags=list(raw.get("tags") or []),
        timebox_s=int(raw.get("timebox_s", 120)),
        given=str(raw.get("given", "")),
        choices=dict(raw.get("choices") or {}),
        steps=dict(raw.get("steps") or {}),
        hints=hints,
        solution=str(raw.get("solution", "")),
        explain=str(raw.get("explain", "")),
        seed_vars=dict(raw.get("seed_vars") or {}),
        lab=raw.get("lab", ""),
    )


def _lab(raw: dict, module_id: str, root: Path) -> Lab:
    lab_id = raw.get("id")
    if not lab_id:
        raise ContentError(f"{root}: lab is missing an id")
    try:
        kind = LabKind(raw.get("kind", "build"))
    except ValueError as exc:
        raise ContentError(f"{lab_id}: unknown lab kind {raw.get('kind')!r}") from exc
    hints = list(raw.get("hints") or [])
    if len(hints) < REQUIRED_HINTS:
        raise ContentError(f"{lab_id}: needs {REQUIRED_HINTS} hints, got {len(hints)}")
    topo_path = root / "topo.yaml"
    topo = _load_yaml(topo_path) or {}
    if not topo.get("nodes"):
        raise ContentError(f"{lab_id}: topo.yaml must define at least one node")
    lab = Lab(
        id=lab_id,
        module=module_id,
        kind=kind,
        title=str(raw.get("title", lab_id)),
        prompt=str(raw.get("prompt", "")).strip(),
        root=root,
        topo=topo,
        timebox_s=int(raw.get("timebox_s", 1800)),
        tags=list(raw.get("tags") or []),
        difficulty=int(raw.get("difficulty", 3)),
        seed_vars=dict(raw.get("seed_vars") or {}),
        hints=hints,
        solution=str(raw.get("solution", "")),
        explain=str(raw.get("explain", "")),
        entry_node=str(raw.get("entry", topo.get("entry", ""))),
        steps=list(raw.get("steps") or []),
    )
    if not lab.check.exists():
        raise ContentError(f"{lab_id}: check.sh is missing at {lab.check}")
    return lab


def load_module(path: Path) -> Module:
    meta = _load_yaml(path / "meta.yaml")
    if not meta:
        raise ContentError(f"{path}: meta.yaml is missing or empty")
    module_id = meta.get("id") or path.name.split("-")[0]
    module = Module(
        id=module_id,
        title=str(meta.get("title", module_id)),
        outcome=str(meta.get("outcome", "")),
        hours=float(meta.get("hours", 1)),
        root=path,
        deps=list(meta.get("deps") or []),
        order=int(meta.get("order", 0)),
        optional=bool(meta.get("optional", False)),
    )
    lesson = path / "lesson.md"
    module.lesson = lesson.read_text() if lesson.exists() else ""

    quiz = _load_yaml(path / "quiz.yaml")
    if quiz:
        for raw in quiz:
            module.items.append(_item(raw, module_id, str(path / "quiz.yaml")))

    labs_dir = path / "labs"
    if labs_dir.exists():
        for sub in sorted(labs_dir.iterdir()):
            if not sub.is_dir():
                continue
            raw = _load_yaml(sub / "lab.yaml")
            if raw:
                module.labs.append(_lab(raw, module_id, sub))
    return module


def load_course(root: Path, strict: bool = False) -> Course:
    """Load every module under `root`.

    A module that fails to load is recorded in `course.errors` and skipped, so one
    half-written module cannot make the whole app unusable. Pass strict=True to
    raise instead, which is what `nc validate` wants.
    """
    root = Path(root)
    if not root.exists():
        raise ContentError(f"content directory not found: {root}")
    modules: list[Module] = []
    errors: list[str] = []
    for path in sorted(root.iterdir()):
        if not (path.is_dir() and (path / "meta.yaml").exists()):
            continue
        try:
            modules.append(load_module(path))
        except ContentError as exc:
            if strict:
                raise
            errors.append(str(exc))
    modules.sort(key=lambda m: (m.order, m.id))
    return Course(modules=modules, root=root, errors=errors)


def validate(root: Path) -> list[str]:
    """Return a list of problems. Empty means the content is sound."""
    problems: list[str] = []
    try:
        course = load_course(root)
    except ContentError as exc:
        return [str(exc)]
    problems.extend(course.errors)

    seen_ids: set[str] = set()
    module_ids = {m.id for m in course.modules}
    for module in course.modules:
        if not module.outcome:
            problems.append(f"{module.id}: meta.yaml has no outcome")
        for dep in module.deps:
            if dep not in module_ids:
                problems.append(f"{module.id}: depends on unknown module {dep}")
        for item in module.items:
            if item.id in seen_ids:
                problems.append(f"duplicate id {item.id}")
            seen_ids.add(item.id)
            if not item.prompt:
                problems.append(f"{item.id}: empty prompt")
            if item.type is ItemType.MCQ and len(item.choices) < 2:
                problems.append(f"{item.id}: mcq needs at least two choices")
            if item.type is ItemType.MCQ and str(item.answer.value) not in item.choices:
                problems.append(f"{item.id}: answer {item.answer.value!r} is not a choice")
            if item.answer.kind == "state" and not item.answer.verify:
                problems.append(f"{item.id}: state answers need a verify snippet")
            for level, hint in enumerate(item.hints, 1):
                if not hint.strip():
                    problems.append(f"{item.id}: hint {level} is empty")
        for lab in module.labs:
            if lab.id in seen_ids:
                problems.append(f"duplicate id {lab.id}")
            seen_ids.add(lab.id)
            if not lab.prompt:
                problems.append(f"{lab.id}: empty prompt")
            if not lab.solution:
                problems.append(f"{lab.id}: no solution recorded")
            nodes = lab.topo.get("nodes") or {}
            names = set(nodes if isinstance(nodes, dict) else nodes)
            for link in lab.topo.get("links") or []:
                for side in ("a", "b"):
                    if link.get(side) not in names:
                        problems.append(f"{lab.id}: link references unknown node {link.get(side)!r}")
            for seg, spec in (lab.topo.get("segments") or {}).items():
                for member in (spec.get("members") or {}):
                    if member not in names:
                        problems.append(
                            f"{lab.id}: segment {seg} references unknown node {member!r}")
            if lab.entry_node and lab.entry_node not in names:
                problems.append(f"{lab.id}: entry node {lab.entry_node!r} is not in the topology")
    if not course.modules:
        problems.append("no modules found")
    return problems
