"""Grading.

Two worlds meet here. Question items are graded in Python against a typed Answer.
Labs are graded by a shell verifier that prints CHECK lines, which this module
parses. Neither ever compares a command string: a lab is judged on the state of
the box, and a write_command item is judged by running it and then checking state.
"""

from __future__ import annotations

import ipaddress
import re
import shlex
import subprocess
from pathlib import Path

from .models import Answer, Check, CheckRun, CheckStatus, Item, ItemType

_WS = re.compile(r"\s+")


def _norm(text: str) -> str:
    return _WS.sub(" ", (text or "").strip()).lower()


def _norm_ip(text: str) -> str:
    """Normalise an address so 10.0.0.1 and 010.000.000.001 compare equal."""
    try:
        return str(ipaddress.ip_address(text.strip()))
    except ValueError:
        try:
            return str(ipaddress.ip_network(text.strip(), strict=False))
        except ValueError:
            return _norm(text)


def grade_choice(answer: Answer, response: str) -> bool:
    return _norm(response) == _norm(str(answer.value))


def grade_exact(answer: Answer, response: str) -> bool:
    candidates = [str(answer.value), *answer.accept]
    return any(_norm(response) == _norm(c) for c in candidates)


def grade_regex(answer: Answer, response: str) -> bool:
    try:
        return re.search(str(answer.value), response or "", re.I | re.S) is not None
    except re.error:
        return False


def grade_order(answer: Answer, response: str) -> bool:
    want = [str(v).strip().lower() for v in (answer.value or [])]
    got = [p.strip().lower() for p in re.split(r"[,\s]+", response or "") if p.strip()]
    return got == want


def grade_numeric(answer: Answer, response: dict[str, str]) -> tuple[bool, dict[str, bool]]:
    """Grade a multi-field numeric answer. Returns overall plus a per-field map."""
    per_field: dict[str, bool] = {}
    for name, spec in (answer.fields or {}).items():
        given = (response.get(name) or "").strip()
        want = str(spec.get("value", "")).strip()
        mode = spec.get("normalize", "")
        if mode == "ip":
            per_field[name] = _norm_ip(given) == _norm_ip(want)
            continue
        try:
            tol = float(spec.get("tolerance", 0) or 0)
            per_field[name] = abs(float(given) - float(want)) <= tol
        except ValueError:
            per_field[name] = _norm(given) == _norm(want)
    return (all(per_field.values()) if per_field else False), per_field


def grade_item(item: Item, response) -> bool:
    """Grade everything except `state`, which needs a sandbox and lives below."""
    kind = item.answer.kind
    if kind == "choice":
        return grade_choice(item.answer, str(response))
    if kind == "exact":
        return grade_exact(item.answer, str(response))
    if kind == "regex":
        return grade_regex(item.answer, str(response))
    if kind == "order":
        return grade_order(item.answer, str(response))
    if kind == "numeric":
        ok, _ = grade_numeric(item.answer, response if isinstance(response, dict) else {})
        return ok
    raise ValueError(f"{item.id}: answer kind {kind!r} needs a sandbox, use grade_state")


def grade_state(sandbox, item: Item, response: str, values: dict[str, str]) -> tuple[bool, str]:
    """Run the learner's command in the sandbox, then verify the resulting state.

    The command itself is never string-matched. Any command that reaches the
    required state is correct, which is the whole point.
    """
    from .seed import render

    node = item.answer.node or getattr(sandbox.topo, "entry", "") or "h1"
    if response.strip():
        run = sandbox.sh(node, response, check=False, timeout=45)
        if run.returncode != 0:
            detail = (run.stderr or run.stdout or "").strip().splitlines()
            return False, (detail[-1] if detail else f"command exited {run.returncode}")
    verify = render(item.answer.verify or "true", values)
    check = sandbox.sh(node, verify, check=False, timeout=45)
    if check.returncode == 0:
        return True, ""
    return False, "the command ran, but the box is not in the required state"


CHECK_RE = re.compile(r"^CHECK\s+(ok|fail|skip)\s+(\S+)\s+(\d+)\s*(.*)$")
HINT_RE = re.compile(r"^HINT\s+(\S+)\s+(.*)$")
ARTIFACT_RE = re.compile(r"^ARTIFACT\s+(.+)$")
SCORE_RE = re.compile(r"^SCORE\s+(\d+)\s+(\d+)$")


def parse_checks(stdout: str, exit_code: int = 0, stderr: str = "") -> CheckRun:
    """Parse the verifier protocol.

    Unparseable lines are ignored rather than fatal, so a stray echo in a check
    script degrades the output instead of failing the learner.
    """
    run = CheckRun(exit_code=exit_code, stderr=stderr)
    hints: dict[str, str] = {}
    for line in (stdout or "").splitlines():
        line = line.rstrip()
        m = CHECK_RE.match(line)
        if m:
            run.checks.append(Check(
                id=m.group(2),
                status=CheckStatus(m.group(1)),
                weight=int(m.group(3)),
                message=m.group(4).strip(),
            ))
            continue
        m = HINT_RE.match(line)
        if m:
            hints[m.group(1)] = m.group(2).strip()
            continue
        m = ARTIFACT_RE.match(line)
        if m:
            run.artifacts.append(m.group(1).strip())
    for check in run.checks:
        if check.id in hints:
            check.hint = hints[check.id]
    return run


def run_verifier(script: Path, env: dict[str, str], timeout: int = 180,
                 only: str = "", want_hints: bool = False) -> CheckRun:
    """Execute a lab verifier and parse its output.

    Exit 2 means the environment broke. That is reported but never counted
    against the learner.
    """
    if not script.exists():
        return CheckRun(exit_code=2, stderr=f"verifier missing: {script}")
    cmd = ["bash", str(script)]
    if only:
        cmd += ["--only", only]
    if want_hints:
        cmd += ["--hints"]
    try:
        proc = subprocess.run(
            cmd, capture_output=True, text=True, timeout=timeout,
            env={**env}, cwd=str(script.parent),
        )
    except subprocess.TimeoutExpired:
        return CheckRun(exit_code=3, stderr=f"verifier timed out after {timeout}s")
    return parse_checks(proc.stdout, proc.returncode, proc.stderr)


def summarise(run: CheckRun) -> str:
    if run.env_error:
        return "environment error, this does not count against you"
    return f"score {run.earned}/{run.total}"


def shell_quote(text: str) -> str:
    return shlex.quote(text)


__all__ = [
    "grade_item", "grade_state", "grade_numeric", "parse_checks",
    "run_verifier", "summarise", "ItemType",
]
