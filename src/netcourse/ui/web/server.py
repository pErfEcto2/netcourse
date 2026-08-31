"""The GUI driver: a local web app over the same core the TUI uses.

`run_web(content_dir, state_dir)` starts a uvicorn server on localhost and opens
the browser. The frontend is one static page; every piece of logic stays in
`core/`, reached through the JSON API below, so the TUI, the plain driver and
the GUI cannot disagree about grading or reveal costs.

Threading model, same shape as the TUI:
  - one shared `Session` holds the seed, the reveal states and the hint budget.
    Handlers are sync functions run in the threadpool, and every touch of the
    shared session goes through `hub.lock`.
  - docker work (lab start, verify, teardown) takes tens of seconds, so it runs
    on the request thread with a short-lived `Session` of its own, exactly like
    the TUI's `lab_ops`. The `LabSession` it returns is plain data plus a
    `Sandbox`, safe to hand between threads.

The lab shell is a real PTY running `docker exec -it`, bridged to xterm.js over
a websocket. Binary frames carry keystrokes and output; text frames carry
control JSON (resize). When the shell exits the socket closes and the frontend
re-verifies, which is the TUI's suspend-and-return behaviour.
"""

from __future__ import annotations

import fcntl
import os
import struct
import subprocess
import termios
import threading
import time
from pathlib import Path

from fastapi import Body, FastAPI, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from markdown_it import MarkdownIt

from ...core import sandbox as sbx
from ...core.models import (
    REVEAL_HINT3,
    REVEAL_MULTIPLIER,
    REVEAL_SOLUTION,
    Item,
    Lab,
)
from ...core.reveal import THINK_TIMER_S, decode
from ...core.runner import APP_DIR, DEFAULT_CONTENT, DEFAULT_STATE, LabSession, Session
from ...core.seed import render
from .. import progress as P
from ..tui.labscreen import resolve, topology_summary

STATIC_DIR = Path(__file__).resolve().parent / "static"
HINT_LABEL = {1: "hint 1 - orientation", 2: "hint 2 - method", 3: "hint 3 - scaffold"}
SOLUTION_TITLE = "solution - this now scores zero"

_md = MarkdownIt("commonmark").enable("table")


class Hub:
    """Everything the handlers share. One per server process."""

    def __init__(self, content_dir: Path, state_dir: Path):
        self.session = Session(content_dir, state_dir)
        self.lock = threading.RLock()
        self.labs: dict[str, LabSession] = {}
        self.lab_state: dict[str, dict] = {}
        self.variants: dict[str, int] = {}
        self.hypotheses: dict[str, str] = {}
        self.opened: dict[str, list[int]] = {}
        self.answered: dict[str, bool] = {}
        self.explains: dict[str, str] = {}
        self.build = {"running": False, "rc": None, "log": []}
        self._clock_from = time.monotonic()
        self._closed = False

    # ---- time ---------------------------------------------------------------

    def bank(self) -> None:
        """Bank wall time as course time, but only while requests keep coming.

        The TUI banks a minute every minute because the terminal is either open
        or not. A browser tab can sit forgotten for a day, so a gap longer than
        three minutes is treated as absence and not counted.
        """
        now = time.monotonic()
        delta, self._clock_from = now - self._clock_from, now
        if 0 < delta <= 180:
            with self.lock:
                self.session.state.add_minutes(delta / 60.0)

    # ---- items --------------------------------------------------------------

    def seed_for(self, item_id: str) -> str:
        return P.variant_seed(self.session.seed, self.variants.get(item_id, 0))

    def rendered(self, item: Item) -> dict:
        with P.seeded(self.session, self.seed_for(item.id)):
            return self.session.render_item(item)

    def text(self, raw: str, values: dict) -> str:
        return render(decode(raw or ""), values)

    # ---- labs ---------------------------------------------------------------

    def worker_session(self) -> Session:
        return Session(self.session.content_dir, self.session.state_dir)

    def stop_lab(self, lab_id: str) -> None:
        lab_session = self.labs.pop(lab_id, None)
        self.lab_state.pop(lab_id, None)
        if lab_session is None:
            return
        ops = self.worker_session()
        try:
            ops.stop_lab(lab_session)
        finally:
            ops.close()

    def close(self) -> None:
        if self._closed:
            return
        self._closed = True
        for lab_id in list(self.labs):
            try:
                self.stop_lab(lab_id)
            except Exception:
                pass
        try:
            self.bank()
        except Exception:
            pass
        try:
            self.session.close()
        except Exception:
            pass


# ---- serialization ----------------------------------------------------------


def _elapsed_think(rstate) -> float:
    if rstate.think_started is None:
        return 0.0
    return time.time() - rstate.think_started


def _meter(hub: Hub, obj_id: str) -> dict:
    rstate = hub.session.reveal_state(obj_id)
    nxt = rstate.level + 1
    out = {
        "multiplier": rstate.multiplier,
        "level": rstate.level,
        "solution_shown": rstate.solution_shown,
        "free_hints": hub.session.budget.remaining,
        "next_cost": REVEAL_MULTIPLIER.get(nxt) if nxt <= REVEAL_SOLUTION else None,
        "next_name": ("solution" if nxt == REVEAL_SOLUTION else f"hint {nxt}")
        if nxt <= REVEAL_SOLUTION else None,
        "answer_locked": "",
    }
    if not rstate.solution_shown:
        ok, why = rstate.can_open(REVEAL_SOLUTION, _elapsed_think(rstate))
        if not ok:
            out["answer_locked"] = why
    return out


def _opened_blocks(hub: Hub, obj_id: str, hints_src, solution_src, values: dict) -> list[dict]:
    """Re-render exactly the levels the learner has paid for, and nothing else."""
    blocks = []
    for level in sorted(hub.opened.get(obj_id, [])):
        if level == REVEAL_SOLUTION:
            blocks.append({"id": "solution", "title": SOLUTION_TITLE,
                           "body": hub.text(solution_src, values)})
        else:
            src = hints_src(level) or ""
            blocks.append({"id": f"hint-{level}", "title": HINT_LABEL.get(level, f"hint {level}"),
                           "body": hub.text(src, values)})
    if hub.hypotheses.get(obj_id):
        blocks.append({"id": "attempt", "title": "you tried", "body": hub.hypotheses[obj_id]})
    return blocks


def _item_view(hub: Hub, item: Item) -> dict:
    view = hub.rendered(item)
    rstate = hub.session.reveal_state(item.id)
    if rstate.think_started is None:
        rstate.think_started = time.time()
    return {
        "id": item.id,
        "module": item.module,
        "type": item.type.value,
        "kind": item.answer.kind,
        "prompt": view["prompt"],
        "given": (view["given"] or "").rstrip(),
        "choices": [{"key": k, "text": v} for k, v in view["choices"].items()],
        "steps": [{"key": k, "text": v} for k, v in view["steps"].items()],
        "fields": list(item.answer.fields) if item.answer.kind == "numeric" else [],
        "timebox_s": item.timebox_s,
        "variant": hub.variants.get(item.id, 0),
        "answered": hub.answered.get(item.id),
        "max_hints": item.max_hint_level,
        "opened": _opened_blocks(hub, item.id, item.hint, item.solution, view["values"]),
        "meter": _meter(hub, item.id),
    }


def _module_row(row: P.ModuleRow) -> dict:
    return {
        "id": row.id, "title": row.title, "hours": row.hours, "optional": row.optional,
        "unlocked": row.unlocked, "state": row.state, "done_frac": row.done_frac,
        "items_ok": row.items_ok, "items_total": row.items_total,
        "labs": row.labs_cell, "drills": row.drills_cell, "due": row.due,
        "lesson_seen": row.lesson_seen, "mastered": row.mastered,
    }


def _check_run(run) -> dict:
    return {
        "env_error": run.env_error,
        "stderr": (run.stderr or "").strip()[:800],
        "earned": run.earned, "total": run.total, "passed": run.passed,
        "checks": [{"id": c.id, "status": c.status.value, "weight": c.weight,
                    "message": c.message, "hint": c.hint} for c in run.checks],
    }


def _lab_info(hub: Hub, lab: Lab) -> dict:
    state = hub.lab_state.get(lab.id, {"phase": "idle", "error": ""})
    active = hub.labs.get(lab.id)
    values = active.values if active else hub.session.values_for(lab)
    nodes = lab.topo.get("nodes") or {}
    node_names = list(nodes if isinstance(nodes, dict) else {n: {} for n in nodes})
    return {
        "id": lab.id, "module": lab.module, "kind": lab.kind.value, "title": lab.title,
        "task": render(lab.prompt, values),
        "topology": topology_summary(resolve(lab.topo, values)),
        "nodes": node_names,
        "entry": lab.entry_node or (node_names[0] if node_names else ""),
        "phase": state.get("phase", "idle"),
        "error": state.get("error", ""),
        "running": sorted(active.sandbox.running_nodes()) if active else [],
        "max_hints": lab.max_hint_level,
        "opened": _opened_blocks(hub, lab.id, lab.hint, lab.solution, values),
        "meter": _meter(hub, lab.id),
        "status": hub.session.state.lab_status(lab.id),
    }


def _err(message: str, code: int = 400) -> JSONResponse:
    return JSONResponse({"error": message}, status_code=code)


# ---- reveal flow shared by items and labs -----------------------------------


def _open_level(hub: Hub, obj_id: str, level: int, body_src: str, values: dict,
                max_hints: int) -> dict:
    """Open one reveal level, or say exactly why it will not open."""
    rstate = hub.session.reveal_state(obj_id)
    if level != REVEAL_SOLUTION and (level > REVEAL_HINT3 or level > max_hints):
        return {"refused": "no hints left - reveal the solution instead"}
    if level == REVEAL_SOLUTION and rstate.solution_shown:
        return {"refused": "the solution is already open"}
    elapsed = _elapsed_think(rstate)
    ok, why = rstate.can_open(level, elapsed)
    if not ok:
        wait = max(0.0, THINK_TIMER_S - elapsed) if rstate.attempted else 0.0
        return {"locked": True, "reason": why,
                "need_attempt": not rstate.attempted, "wait_s": round(wait, 1)}
    rstate.open(level)
    hub.opened.setdefault(obj_id, []).append(level)
    hub.session.budget.spend()
    hub.session.state.record_reveal(obj_id, level, int(elapsed * 1000))
    title = SOLUTION_TITLE if level == REVEAL_SOLUTION else HINT_LABEL.get(level, f"hint {level}")
    return {"level": level, "title": title, "body": hub.text(body_src, values),
            "meter": _meter(hub, obj_id)}


# ---- app factory ------------------------------------------------------------


def make_web_app(content_dir: Path | str = DEFAULT_CONTENT,
                 state_dir: Path | str = DEFAULT_STATE) -> FastAPI:
    hub = Hub(Path(content_dir), Path(state_dir))
    app = FastAPI(title="netcourse", docs_url=None, redoc_url=None)
    app.state.hub = hub

    @app.on_event("startup")
    def _startup() -> None:
        if os.environ.get("NC_NO_REAP") != "1":
            try:
                hub.session.reap()
            except Exception:
                pass
        with hub.lock:
            P.sync_module_states(hub.session)

    @app.on_event("shutdown")
    def _shutdown() -> None:
        hub.close()

    @app.middleware("http")
    async def _bank_time(request, call_next):
        if request.url.path.startswith("/api/"):
            hub.bank()
        return await call_next(request)

    # ---- static -------------------------------------------------------------

    app.mount("/static", StaticFiles(directory=str(STATIC_DIR)), name="static")

    @app.get("/")
    def index():
        return FileResponse(STATIC_DIR / "index.html")

    # ---- health -------------------------------------------------------------

    @app.get("/api/health")
    def health():
        docker_ok, docker_detail = sbx.docker_available()
        image_ok = sbx.image_exists(sbx.DEFAULT_IMAGE) if docker_ok else False
        unmanaged = sbx.unmanaged_lab_containers() if docker_ok else []
        content_errors = list(getattr(hub.session.course, "errors", []) or [])
        problems = []
        if not docker_ok:
            hint = ("Install docker first - labs run inside containers."
                    if "not installed" in docker_detail
                    else "Start it with: sudo systemctl start docker")
            problems.append({
                "id": "docker", "severity": "error",
                "text": f"Docker is not running, so labs cannot start. {hint}",
            })
        elif not image_ok:
            problems.append({
                "id": "image", "severity": "warn",
                "text": f"The lab image {sbx.DEFAULT_IMAGE} is missing."
                        " Build it once (takes a few minutes); lessons and"
                        " questions work without it.",
                "action": "build",
            })
        if content_errors:
            problems.append({
                "id": "content", "severity": "warn",
                "text": f"{len(content_errors)} module(s) will not load: "
                        + "; ".join(content_errors[:3]),
            })
        if unmanaged:
            problems.append({
                "id": "unmanaged", "severity": "info",
                "text": f"{len(unmanaged)} lab container(s) have no run label"
                        f" ({', '.join(unmanaged[:4])})."
                        f" Remove them with: docker rm -f {' '.join(unmanaged[:4])}",
            })
        with hub.lock:
            active = sorted(hub.labs)
        return {
            "docker_ok": docker_ok, "docker_detail": docker_detail,
            "image_ok": image_ok, "image": sbx.DEFAULT_IMAGE,
            "labs_active": active, "problems": problems,
            "building": hub.build["running"],
        }

    @app.post("/api/build-image")
    def build_image_start():
        with hub.lock:
            if hub.build["running"]:
                return {"running": True}
            hub.build = {"running": True, "rc": None, "log": []}

        def worker() -> None:
            dockerfile = APP_DIR / "docker" / "Dockerfile.lab"
            if not dockerfile.exists():
                with hub.lock:
                    hub.build.update(running=False, rc=1,
                                     log=[f"missing {dockerfile}"])
                return
            proc = subprocess.Popen(
                ["docker", "build", "-f", str(dockerfile), "-t", sbx.DEFAULT_IMAGE,
                 str(APP_DIR)],
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
            )
            for line in proc.stdout or []:
                with hub.lock:
                    hub.build["log"].append(line.rstrip())
                    del hub.build["log"][:-200]
            rc = proc.wait()
            with hub.lock:
                hub.build.update(running=False, rc=rc)

        threading.Thread(target=worker, daemon=True).start()
        return {"running": True}

    @app.get("/api/build-image")
    def build_image_status():
        with hub.lock:
            return {"running": hub.build["running"], "rc": hub.build["rc"],
                    "tail": hub.build["log"][-12:]}

    # ---- home, modules, lesson ----------------------------------------------

    def _lock_reason(module) -> str:
        """Empty when the module is open. Deep links must respect locks too."""
        missing = [dep for dep in module.deps
                   if hub.session.state.module_state(dep) != "mastered"]
        if not missing:
            return ""
        return (f"{module.id} is locked - master {', '.join(d.upper() for d in missing)}"
                " first")

    @app.get("/api/home")
    def home():
        with hub.lock:
            P.sync_module_states(hub.session)
            rows = P.module_rows(hub.session)
            step = P.next_step(hub.session, rows)
            return {
                "clock": P.course_clock(hub.session),
                "due": hub.session.state.drill_count(),
                "continue": {
                    "kind": step.kind, "module_id": step.module_id,
                    "module_title": step.module_title, "detail": step.detail,
                    "lab_id": step.lab_id, "headline": step.headline(),
                },
                "modules": [_module_row(r) for r in rows],
            }

    @app.get("/api/module/{module_id}")
    def module_menu(module_id: str):
        with hub.lock:
            module = hub.session.course.by_id(module_id)
            if module is None:
                return _err(f"no such module: {module_id}", 404)
            P.sync_module_states(hub.session)
            reason = _lock_reason(module)
            if reason:
                return _err(reason, 403)
            row = P.module_row(hub.session, module)
            labs = []
            for lab in sorted(module.labs, key=lambda x: (x.kind.value, x.id)):
                status = hub.session.state.lab_status(lab.id)
                labs.append({"id": lab.id, "kind": lab.kind.value, "title": lab.title,
                             "passed": status.get("passed", False),
                             "attempts": status.get("attempts", 0),
                             "score": status.get("score", 0.0)})
            return {
                "id": module.id, "title": module.title, "outcome": module.outcome.strip(),
                "hours": module.hours, "has_lesson": bool(module.lesson.strip()),
                "row": _module_row(row), "labs": labs,
                "clock": P.course_clock(hub.session),
            }

    @app.get("/api/lesson/{module_id}")
    def lesson(module_id: str):
        with hub.lock:
            module = hub.session.course.by_id(module_id)
            if module is None:
                return _err(f"no such module: {module_id}", 404)
            reason = _lock_reason(module)
            if reason:
                return _err(reason, 403)
            P.mark_lesson_seen(hub.session, module_id)
            P.sync_module_states(hub.session)
            body = module.lesson.strip()
            return {"id": module.id, "title": module.title,
                    "html": _md.render(body) if body
                    else "<p class='dim'>this module has no lesson text yet.</p>"}

    # ---- practice and drill --------------------------------------------------

    @app.get("/api/practice/{module_id}")
    def practice(module_id: str):
        with hub.lock:
            module = hub.session.course.by_id(module_id)
            if module is None:
                return _err(f"no such module: {module_id}", 404)
            reason = _lock_reason(module)
            if reason:
                return _err(reason, 403)
            if not module.items:
                return _err("this module has no questions yet")
            return {"heading": f"{module.id.upper()}  {module.title}  -  practice",
                    "items": [i.id for i in module.items]}

    @app.get("/api/drill")
    def drill():
        with hub.lock:
            items = P.drill_items(hub.session, limit=20)
            count = len(items)
            heading = (f"drill  -  {count} item{'' if count == 1 else 's'} queued"
                       if items else "drill  -  the queue is empty")
            return {"heading": heading, "items": [i.id for i in items]}

    # ---- one item ------------------------------------------------------------

    def _get_item(item_id: str) -> Item | None:
        return hub.session.course.item(item_id)

    @app.get("/api/item/{item_id}")
    def item_view(item_id: str):
        with hub.lock:
            item = _get_item(item_id)
            if item is None:
                return _err(f"no such item: {item_id}", 404)
            return _item_view(hub, item)

    @app.post("/api/item/{item_id}/answer")
    def item_answer(item_id: str, data: dict = Body(default={})):
        with hub.lock:
            item = _get_item(item_id)
            if item is None:
                return _err(f"no such item: {item_id}", 404)
            response = data.get("response", "")
            rstate = hub.session.reveal_state(item_id)
            rstate.attempted = True
            with P.seeded(hub.session, hub.seed_for(item_id)):
                ok, explain = hub.session.answer_item(
                    item, response, int(data.get("elapsed_ms", 0)),
                    hub.hypotheses.get(item_id, ""))
            hub.answered[item_id] = ok
            hub.explains[item_id] = explain or ""
            P.sync_module_states(hub.session)
            return {"ok": ok, "multiplier": rstate.multiplier,
                    "meter": _meter(hub, item_id),
                    "clock": P.course_clock(hub.session)}

    @app.post("/api/item/{item_id}/hint")
    def item_hint(item_id: str):
        with hub.lock:
            item = _get_item(item_id)
            if item is None:
                return _err(f"no such item: {item_id}", 404)
            rstate = hub.session.reveal_state(item_id)
            view = hub.rendered(item)
            level = rstate.level + 1
            return _open_level(hub, item_id, level, item.hint(level) or "",
                               view["values"], item.max_hint_level)

    @app.post("/api/item/{item_id}/solution")
    def item_solution(item_id: str):
        with hub.lock:
            item = _get_item(item_id)
            if item is None:
                return _err(f"no such item: {item_id}", 404)
            view = hub.rendered(item)
            return _open_level(hub, item_id, REVEAL_SOLUTION, item.solution,
                               view["values"], item.max_hint_level)

    @app.post("/api/item/{item_id}/hypothesis")
    def item_hypothesis(item_id: str, data: dict = Body(default={})):
        text = (data.get("text") or "").strip()
        if not text:
            return _err("write one line about what you tried")
        with hub.lock:
            hub.hypotheses[item_id] = text
            hub.session.reveal_state(item_id).attempted = True
            return {"ok": True, "meter": _meter(hub, item_id)}

    @app.post("/api/item/{item_id}/retry")
    def item_retry(item_id: str):
        """Same item, same reveal cost, fresh seed values."""
        with hub.lock:
            item = _get_item(item_id)
            if item is None:
                return _err(f"no such item: {item_id}", 404)
            hub.variants[item_id] = hub.variants.get(item_id, 0) + 1
            hub.answered.pop(item_id, None)
            hub.explains.pop(item_id, None)
            return _item_view(hub, item)

    @app.get("/api/item/{item_id}/explain")
    def item_explain(item_id: str):
        with hub.lock:
            item = _get_item(item_id)
            if item is None:
                return _err(f"no such item: {item_id}", 404)
            rstate = hub.session.reveal_state(item_id)
            if hub.answered.get(item_id) is None and not rstate.solution_shown:
                return _err("answer it first, or reveal the solution")
            view = hub.rendered(item)
            body = hub.explains.get(item_id) or hub.text(item.explain, view["values"])
            if not body.strip():
                return _err("this item has no extra explanation")
            return {"title": "why", "body": body}

    # ---- stats ---------------------------------------------------------------

    @app.get("/api/stats")
    def stats():
        with hub.lock:
            raw = hub.session.state.stats()
            totals = P.course_totals(hub.session)
            attempts = raw["attempts"] or 0
            return {
                "clock": P.course_clock(hub.session),
                "minutes": raw["minutes"],
                "hours_planned": hub.session.course.total_hours,
                "attempts": attempts, "correct": raw["correct"],
                "accuracy": (raw["correct"] / attempts) if attempts else 0.0,
                "labs_passed": raw["labs_passed"], "labs_clean": raw["labs_clean"],
                "reveals": raw["reveals"], "free_hints": hub.session.budget.remaining,
                "due": raw["drill_due"], "totals": totals,
                "modules": [_module_row(r) for r in P.module_rows(hub.session)],
            }

    @app.post("/api/export")
    def export():
        with hub.lock:
            path = hub.session.state.export_json(hub.session.state_dir / "progress.json")
            return {"path": str(path)}

    # ---- labs ----------------------------------------------------------------

    def _get_lab(lab_id: str) -> Lab | None:
        return hub.session.course.lab(lab_id)

    @app.get("/api/lab/{lab_id}")
    def lab_view(lab_id: str):
        with hub.lock:
            lab = _get_lab(lab_id)
            if lab is None:
                return _err(f"no such lab: {lab_id}", 404)
            return _lab_info(hub, lab)

    @app.post("/api/lab/{lab_id}/start")
    def lab_start(lab_id: str):
        with hub.lock:
            lab = _get_lab(lab_id)
            if lab is None:
                return _err(f"no such lab: {lab_id}", 404)
            module = hub.session.course.by_id(lab.module)
            reason = _lock_reason(module) if module else ""
            if reason:
                return _err(reason, 403)
            if lab_id in hub.labs:
                return _lab_info(hub, lab)
            state = hub.lab_state.setdefault(lab_id, {"phase": "idle", "error": ""})
            if state["phase"] == "starting":
                return _lab_info(hub, lab)
            state.update(phase="starting", error="")
        ops = hub.worker_session()
        try:
            lab_session = ops.start_lab(lab)
        except Exception as exc:  # docker missing, image missing, sudo refused
            with hub.lock:
                hub.lab_state[lab_id] = {"phase": "error", "error": str(exc)}
                return _lab_info(hub, lab)
        finally:
            ops.close()
        with hub.lock:
            hub.labs[lab_id] = lab_session
            hub.lab_state[lab_id] = {"phase": "up", "error": ""}
            rstate = hub.session.reveal_state(lab_id)
            if rstate.think_started is None:
                rstate.think_started = time.time()
            return _lab_info(hub, lab)

    @app.post("/api/lab/{lab_id}/verify")
    def lab_verify(lab_id: str):
        with hub.lock:
            lab_session = hub.labs.get(lab_id)
        if lab_session is None:
            return _err("the lab is not up, start it first")
        ops = hub.worker_session()
        try:
            run = ops.verify_lab(lab_session, want_hints=lab_session.hint_level > 0)
        except Exception as exc:
            return _err(f"the verifier failed: {exc}", 500)
        finally:
            ops.close()
        with hub.lock:
            # Running the verifier is an attempt: it opens the gate on hint 3.
            hub.session.reveal_state(lab_id).attempted = True
            P.sync_module_states(hub.session)
            out = _check_run(run)
            out["meter"] = _meter(hub, lab_id)
            out["clock"] = P.course_clock(hub.session)
            return out

    @app.post("/api/lab/{lab_id}/hint")
    def lab_hint(lab_id: str):
        with hub.lock:
            lab = _get_lab(lab_id)
            if lab is None:
                return _err(f"no such lab: {lab_id}", 404)
            lab_session = hub.labs.get(lab_id)
            values = lab_session.values if lab_session else hub.session.values_for(lab)
            rstate = hub.session.reveal_state(lab_id)
            level = rstate.level + 1
            out = _open_level(hub, lab_id, level, lab.hint(level) or "",
                              values, lab.max_hint_level)
            if lab_session is not None and "level" in out:
                lab_session.hint_level = max(lab_session.hint_level, level)
            return out

    @app.post("/api/lab/{lab_id}/solution")
    def lab_solution(lab_id: str):
        with hub.lock:
            lab = _get_lab(lab_id)
            if lab is None:
                return _err(f"no such lab: {lab_id}", 404)
            lab_session = hub.labs.get(lab_id)
            values = lab_session.values if lab_session else hub.session.values_for(lab)
            out = _open_level(hub, lab_id, REVEAL_SOLUTION, lab.solution,
                              values, lab.max_hint_level)
            if lab_session is not None and "level" in out:
                lab_session.hint_level = REVEAL_SOLUTION
            return out

    @app.post("/api/lab/{lab_id}/hypothesis")
    def lab_hypothesis(lab_id: str, data: dict = Body(default={})):
        return item_hypothesis(lab_id, data)

    @app.post("/api/lab/{lab_id}/abandon")
    def lab_abandon(lab_id: str):
        with hub.lock:
            known = lab_id in hub.labs
        if known:
            hub.stop_lab(lab_id)
        return {"ok": True}

    @app.post("/api/lab/{lab_id}/reset")
    def lab_reset(lab_id: str):
        with hub.lock:
            known = lab_id in hub.labs
        if known:
            hub.stop_lab(lab_id)
        return lab_start(lab_id)

    @app.post("/api/reap")
    def reap():
        with hub.lock:
            removed = hub.session.reap()
        return {"removed": removed}

    # ---- the shell -----------------------------------------------------------

    @app.websocket("/ws/lab/{lab_id}/shell/{node}")
    async def lab_shell(ws: WebSocket, lab_id: str, node: str):
        import asyncio
        import pty
        import signal as _signal

        await ws.accept()
        with hub.lock:
            lab_session = hub.labs.get(lab_id)
        if lab_session is None:
            await ws.send_text('{"error": "the lab is not up"}')
            await ws.close()
            return
        cname = lab_session.sandbox.cname(node)
        master, slave = pty.openpty()
        proc = subprocess.Popen(
            ["docker", "exec", "-it",
             "-e", f"NC_NODE={node}", "-e", "TERM=xterm-256color",
             "-e", "PS1=" + f"[\\[\\e[1;36m\\]{node}\\[\\e[0m\\]]$ ",
             cname, "bash", "--norc", "-i"],
            stdin=slave, stdout=slave, stderr=slave,
            preexec_fn=os.setsid, close_fds=True,
        )
        os.close(slave)
        loop = asyncio.get_running_loop()

        async def pump_output():
            while True:
                try:
                    data = await loop.run_in_executor(None, os.read, master, 65536)
                except OSError:
                    break
                if not data:
                    break
                try:
                    await ws.send_bytes(data)
                except Exception:
                    break
            # The shell exited (ctrl+d, `exit`, or the node died). Closing the
            # socket is what tells the page to come back and re-verify.
            try:
                await ws.close()
            except Exception:
                pass

        out_task = asyncio.ensure_future(pump_output())
        try:
            while True:
                message = await ws.receive()
                if message.get("type") == "websocket.disconnect":
                    break
                if message.get("bytes") is not None:
                    os.write(master, message["bytes"])
                elif message.get("text"):
                    import json as _json
                    try:
                        control = _json.loads(message["text"])
                    except ValueError:
                        continue
                    size = control.get("resize")
                    if size and len(size) == 2:
                        cols, rows = int(size[0]), int(size[1])
                        fcntl.ioctl(master, termios.TIOCSWINSZ,
                                    struct.pack("HHHH", rows, cols, 0, 0))
                if proc.poll() is not None:
                    break
        except WebSocketDisconnect:
            pass
        finally:
            out_task.cancel()
            if proc.poll() is None:
                try:
                    os.killpg(proc.pid, _signal.SIGHUP)
                except OSError:
                    pass
            try:
                os.close(master)
            except OSError:
                pass
            try:
                await ws.close()
            except Exception:
                pass

    return app


def run_web(content_dir: Path | str = DEFAULT_CONTENT,
            state_dir: Path | str = DEFAULT_STATE,
            host: str = "127.0.0.1", port: int = 8642,
            open_browser: bool = True) -> int:
    import uvicorn

    try:
        app = make_web_app(content_dir, state_dir)
    except Exception as exc:
        print(f"the content tree will not load: {exc}")
        print("run `nc validate` for the full list")
        return 1
    url = f"http://{host}:{port}/"
    print(f"netcourse GUI: {url}  (ctrl+c stops it)")
    if open_browser:
        import webbrowser
        threading.Timer(0.8, lambda: webbrowser.open(url)).start()
    uvicorn.run(app, host=host, port=port, log_level="warning")
    return 0


__all__ = ["make_web_app", "run_web", "Hub"]
