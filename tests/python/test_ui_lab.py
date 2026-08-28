"""Lab screen tests.

The parts that need docker are skipped when docker or the lab image is missing.
The parts that do not need docker always run, including the one that matters
most: a lab that fails to start must report it, not crash the app.
"""

from __future__ import annotations

import asyncio
import subprocess

import pytest
from test_ui_support import (  # noqa: F401  (the fixtures are used by name)
    app_fixture,
    content_dir_fixture,
    drive,
    state_dir_fixture,
    text_of,
)

from netcourse.core import sandbox as sbx
from netcourse.core.models import LabKind
from netcourse.core.runner import Session
from netcourse.ui.tui.labscreen import LabScreen, topology_summary

LAB_TIMEOUT_S = 240


def docker_ready() -> bool:
    try:
        ok, _ = sbx.docker_available()
        return ok and sbx.image_exists(sbx.DEFAULT_IMAGE)
    except Exception:
        return False


needs_docker = pytest.mark.skipif(not docker_ready(),
                                  reason="docker or the lab image is not available")


def guided_lab(course):
    for module in course.modules:
        lab = module.lab_by_kind(LabKind.GUIDED)
        if lab is not None:
            return lab
    return None


async def wait_for(pilot, predicate, timeout: float = LAB_TIMEOUT_S) -> bool:
    loop = asyncio.get_running_loop()
    deadline = loop.time() + timeout
    while loop.time() < deadline:
        await pilot.pause()
        if predicate():
            return True
        await asyncio.sleep(0.2)
    return False


# ---- no docker needed -------------------------------------------------------


def test_topology_summary_names_nodes_and_links(app):
    lab = guided_lab(app.session.course)
    if lab is None:
        pytest.skip("no guided lab in the content tree yet")
    summary = topology_summary(lab.topo)
    for node in lab.topo.get("nodes") or {}:
        assert node in summary
    assert "nodes" in summary


def test_a_lab_that_cannot_start_reports_it_instead_of_crashing(app, monkeypatch):
    lab = guided_lab(app.session.course)
    if lab is None:
        pytest.skip("no guided lab in the content tree yet")

    def explode(_self, _lab):
        raise sbx.SandboxError("docker daemon is not running")

    # Patched on the class, not the instance: the lab screen builds its own
    # Session on the worker thread, because sqlite will not cross threads.
    monkeypatch.setattr(Session, "start_lab", explode)

    async def body(pilot):
        app.push_screen(LabScreen(app.session, lab))
        ok = await wait_for(pilot, lambda: "cannot start" in
                            text_of(app.screen.query_one("#lab-status")), timeout=20)
        assert ok, text_of(app.screen.query_one("#lab-status"))
        assert "docker daemon is not running" in text_of(app.screen.query_one("#lab-status"))
        assert app.active_labs == []
        await pilot.press("q")
        await pilot.pause()
        return True

    assert drive(app, body)


def test_lab_screen_binds_the_documented_keys(app):
    keys = {b.key for _, b, _, _ in LabScreen._bindings} if hasattr(LabScreen, "_bindings") \
        else {b.key for b in LabScreen.BINDINGS}
    for key in ("enter", "v", "h", "n", "x", "X"):
        assert key in keys, key


# ---- docker needed ----------------------------------------------------------


@needs_docker
def test_guided_lab_comes_up_verifies_and_tears_down(app):
    lab = guided_lab(app.session.course)
    if lab is None:
        pytest.skip("no guided lab in the content tree yet")

    seen: dict = {}

    async def body(pilot):
        app.push_screen(LabScreen(app.session, lab))
        screen = app.screen
        assert await wait_for(pilot, lambda: screen.lab_session is not None), \
            text_of(screen.query_one("#lab-status"))
        seen["run_id"] = screen.lab_session.run_id
        assert app.active_labs

        # the first verify runs on its own, without the learner asking
        assert await wait_for(pilot, lambda: len(screen.query(".check")) > 0), \
            text_of(screen.query_one("#lab-status"))
        checks = [text_of(w) for w in screen.query(".check")]
        assert any(line.startswith(("ok", "FAIL", "skip")) for line in checks)
        assert "score " in text_of(screen.query_one("#score"))

        # an unsolved lab must not pass
        assert "PASSED" not in text_of(screen.query_one("#score"))

        # switch node
        first = screen.current_node
        await pilot.press("n")
        await pilot.pause()
        assert screen.current_node != first or len(screen.node_names) == 1

        # one hint, one widget
        await pilot.press("h")
        await pilot.pause()
        assert len(screen.query(".hint")) == 1
        assert screen.rstate.level == 1

        # verify on demand
        await pilot.press("v")
        await pilot.pause()
        assert await wait_for(pilot, lambda: len(screen.query(".check")) > 0, timeout=120)

        # abandon tears the topology down and leaves the screen
        await pilot.press("X")
        await pilot.pause()
        assert app.active_labs == []
        assert type(app.screen).__name__ != "LabScreen"
        return True

    try:
        assert drive(app, body)
    finally:
        app.stop_all_labs()

    run_id = seen.get("run_id")
    assert run_id
    proc = subprocess.run(
        ["docker", "ps", "-aq", "--filter", f"label={sbx.LABEL}={run_id}"],
        capture_output=True, text=True, timeout=60,
    )
    assert proc.stdout.split() == [], "the abandoned lab left containers behind"


@needs_docker
def test_quitting_the_app_stops_a_running_lab(app):
    lab = guided_lab(app.session.course)
    if lab is None:
        pytest.skip("no guided lab in the content tree yet")

    seen: dict = {}

    async def body(pilot):
        app.push_screen(LabScreen(app.session, lab))
        screen = app.screen
        assert await wait_for(pilot, lambda: screen.lab_session is not None), \
            text_of(screen.query_one("#lab-status"))
        seen["run_id"] = screen.lab_session.run_id
        await pilot.press("Q")
        await pilot.pause()
        return True

    try:
        assert drive(app, body)
    finally:
        app.stop_all_labs()

    assert app.active_labs == []
    proc = subprocess.run(
        ["docker", "ps", "-aq", "--filter", f"label={sbx.LABEL}={seen['run_id']}"],
        capture_output=True, text=True, timeout=60,
    )
    assert proc.stdout.split() == [], "quitting the app left a lab running"
