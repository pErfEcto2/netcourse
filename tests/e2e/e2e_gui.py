"""End-to-end drive of the GUI with a real browser.

Usage:
    uv run python tests/e2e/e2e_gui.py --base http://127.0.0.1:8653 [--with-lab]

Expects a running `nc gui` server pointed at a scratch state dir. Without
--with-lab it checks every screen and button plus the docker-down error path,
so run it once with the docker daemon stopped. With --with-lab it additionally
runs a full lab: start, shell in, solve, verify to green, abandon. That needs
docker up and the lab image built.

Every step prints `ok <name>`. Any failure raises, prints the step name and
exits 1.
"""

from __future__ import annotations

import argparse
import re
import sys

from playwright.sync_api import expect, sync_playwright

PASS: list[str] = []


def ok(name: str) -> None:
    PASS.append(name)
    print(f"ok  {name}")


def run(base: str, with_lab: bool, headed: bool) -> int:
    with sync_playwright() as p:
        browser = p.chromium.launch(headless=not headed)
        page = browser.new_page(viewport={"width": 1280, "height": 900})
        page.set_default_timeout(15000)
        t = lambda tid: page.locator(f'[data-testid="{tid}"]')  # noqa: E731

        # ---- home ----------------------------------------------------------
        page.goto(base + "/#/")
        expect(t("continue-card")).to_contain_text("M01")
        expect(t("due-card")).to_be_visible()
        expect(t("module-row-m01")).to_be_visible()
        assert page.locator("[data-testid^=module-row-]").count() == 10
        expect(t("clock")).to_contain_text("of ~20h")
        ok("home renders: continue, due, 10 module rows, clock")

        expect(t("module-row-m02")).to_contain_text("(locked)")
        ok("dependent module shows locked")

        # a locked module must not open: not by click, not by deep link
        t("module-row-m02").click()
        expect(t("toasts")).to_contain_text("M02 is locked")
        expect(t("continue-card")).to_be_visible()
        page.goto(base + "/#/module/m02")
        expect(page.locator("#view")).to_contain_text("locked - master M01 first")
        page.goto(base + "/#/lab/m02.lab.build")
        expect(t("lab-status")).to_contain_text("locked", timeout=20000)
        page.goto(base + "/#/")
        ok("locked module refuses click, deep link and lab start")

        # ---- health surfacing ---------------------------------------------
        docker_down = "err" in (page.locator("#led-docker .led").get_attribute("class") or "")
        if docker_down:
            expect(t("banner")).to_contain_text("Docker is not running")
            expect(t("banner")).to_contain_text("sudo systemctl start docker")
            ok("banner says docker is down and how to start it")
        else:
            ok("docker is up (skipping docker-down banner check)")

        # ---- module menu ----------------------------------------------------
        t("module-row-m01").click()
        expect(page.locator("h1.title")).to_contain_text("M01")
        expect(t("menu-lesson")).to_contain_text("lesson")
        expect(t("menu-practice")).to_contain_text("practice")
        assert page.locator("[data-testid^=menu-lab-]").count() == 3
        ok("module menu: lesson, practice, 3 labs")

        # ---- lesson ---------------------------------------------------------
        t("menu-lesson").click()
        expect(page.locator(".lesson")).to_be_visible()
        assert page.locator(".lesson pre").count() > 0
        ok("lesson renders markdown with code blocks")

        t("btn-lesson-practice").click()
        expect(page.locator("h1.title")).to_contain_text("practice")
        ok("lesson -> practice button")

        # ---- practice: hints, gate, solution, retry, wrong answer ----------
        expect(t("item-card")).to_contain_text("1 of")
        expect(t("item-card")).to_contain_text("m01.q01")
        expect(t("meter")).to_contain_text("score x1.00")
        t("btn-hint").click()
        expect(t("block-hint-1")).to_be_visible()
        expect(t("meter")).to_contain_text("score x0.80")
        t("btn-hint").click()
        expect(t("block-hint-2")).to_be_visible()
        expect(t("meter")).to_contain_text("score x0.55")
        ok("hints 1 and 2 open instantly and cost credit")

        # hint 3 is gated: with no attempt yet it wants one line about what
        # you tried, then the 10s think timer runs down and it opens itself
        t("btn-hint").click()
        expect(t("gate")).to_be_visible()
        t("hypothesis-input").fill("tried ip route show, it lists routes but no source address")
        t("btn-hypothesis").click()
        expect(t("block-attempt")).to_be_visible()
        expect(t("block-hint-3")).to_be_visible(timeout=15000)
        expect(t("meter")).to_contain_text("score x0.30")
        ok("hint 3 gate: hypothesis line + think timer, then it opens")

        t("btn-solution").click()
        expect(t("block-solution")).to_be_visible(timeout=15000)
        expect(t("block-solution")).to_contain_text("ip route get")
        expect(t("meter")).to_contain_text("score x0.00")
        ok("solution reveals after the gate and drops the score to zero")

        t("btn-explain").click()
        expect(t("block-explain")).to_be_visible()
        ok("why (explain) toggles open")

        t("btn-retry").click()
        expect(t("item-card")).to_contain_text("retry 1")
        expect(t("block-hint-1")).to_be_visible()
        expect(t("block-solution")).to_be_visible()
        ok("retry keeps every paid reveal and re-renders with a new seed")

        # a wrong answer still grades and gives honest feedback
        t("choice-a").click()
        expect(t("choice-a")).to_have_class(re.compile("selected"))
        t("btn-submit").click()
        expect(t("feedback")).to_contain_text("wrong")
        t("btn-next").click()
        ok("mcq: select + submit + wrong feedback + next")

        # ---- numeric item, answered clean -----------------------------------
        expect(t("item-card")).to_contain_text("m01.q02")
        t("field-hops").fill("1")
        t("btn-submit").click()
        expect(t("feedback")).to_contain_text("correct.  scored 1.00")
        ok("numeric item graded correct at full credit")

        t("btn-skip").click()
        expect(t("item-card")).to_contain_text("3 of")
        ok("skip advances")

        # blank submit warns instead of grading
        t("btn-submit").click()
        expect(t("feedback")).to_contain_text("answer first")
        ok("blank submit warns")

        # ---- drill queue got fed by the missed item -------------------------
        page.goto(base + "/#/")
        expect(t("due-card")).to_contain_text("drill item")
        t("due-card").click()
        expect(page.locator("h1.title")).to_contain_text("drill")
        expect(t("item-card")).to_be_visible()
        ok("missed item landed in the drill queue and the drill runner opens")

        # ---- stats ----------------------------------------------------------
        t("nav-stats").click()
        expect(page.locator("h1.title")).to_contain_text("stats")
        expect(page.locator(".stat-grid")).to_contain_text("ITEMS CORRECT")
        assert page.locator("[data-testid^=stats-row-]").count() == 10
        t("btn-export").click()
        expect(t("toasts")).to_contain_text("exported")
        ok("stats renders and export writes progress.json")

        # ---- doctor ---------------------------------------------------------
        t("nav-doctor").click()
        expect(page.locator("h1.title")).to_contain_text("doctor")
        if docker_down:
            expect(page.locator(".card")).to_contain_text("FAIL")
            expect(t("btn-doctor-build")).to_be_disabled()
            ok("doctor shows docker FAIL and disables the image build")
        else:
            expect(page.locator(".card").first).to_contain_text("ok")
            ok("doctor shows docker ok")
        t("btn-doctor-recheck").click()
        expect(page.locator("h1.title")).to_contain_text("doctor")
        ok("doctor re-check")

        # ---- lab: error path when docker is down ----------------------------
        page.goto(base + "/#/lab/m01.lab.guided")
        if docker_down:
            expect(t("lab-status")).to_contain_text("cannot start this lab", timeout=30000)
            expect(t("lab-status")).to_contain_text("docker daemon is not running")
            expect(t("btn-lab-start")).to_be_visible()
            ok("lab screen reports: docker is not running, with a retry button")
        elif not with_lab:
            ok("docker is up; lab start not exercised without --with-lab")

        # ---- full lab flow (needs docker + image) ---------------------------
        if with_lab:
            page.goto(base + "/#/lab/m01.lab.guided")
            # start takes tens of seconds; the first auto-verify follows at once
            expect(t("lab-score")).to_contain_text("score", timeout=180000)
            expect(t("lab-topo")).to_contain_text("nodes")
            for node in ("h1", "r1", "h2"):
                expect(t(f"node-{node}")).to_be_visible()
            ok("lab topology starts and lists its nodes")

            expect(t("lab-checks").locator(".checkline").first).to_be_visible(timeout=60000)
            fails = t("lab-checks").locator(".checkline.fail").count()
            assert fails > 0, "a fresh guided lab should have failing checks"
            ok(f"auto-verify after start: {fails} failing checks shown")

            t("btn-lab-hint").click()
            expect(t("block-hint-1")).to_be_visible()
            ok("lab hint 1 opens")

            octet = re.search(r"10\.(\d+)\.1\.0/24", t("lab-task").inner_text()).group(1)
            t("btn-shell").click()
            term = page.locator("#term-mount")
            expect(term).to_be_visible()
            term.click()
            page.keyboard.press("Enter")  # nudge a prompt line out of bash
            expect(term).to_contain_text("h1", timeout=20000)  # the prompt
            page.keyboard.type("ip -br link\n")
            expect(term).to_contain_text("eth0", timeout=10000)
            ok("shell opens inside the node and runs commands")

            page.keyboard.type(f"ip addr add 10.{octet}.1.10/24 dev eth0\n")
            page.keyboard.type("ip link set eth0 up\n")
            page.keyboard.type(f"ip route add default via 10.{octet}.1.1\n")
            # prove the state stuck before leaving the shell, so an apply
            # failure and a verify failure cannot be confused
            page.keyboard.type("ip -br addr show eth0\n")
            expect(term).to_contain_text(f"10.{octet}.1.10", timeout=10000)
            page.keyboard.press("Control+d")
            expect(t("lab-score")).to_contain_text("PASSED", timeout=120000)
            ok("solved through the browser terminal; ctrl+d re-verified; PASSED")

            t("btn-lab-abandon").click()
            page.goto(base + "/#/module/m01")
            expect(t("menu-lab-m01.lab.guided")).to_contain_text("pass")
            ok("abandon tore the lab down and the menu shows pass")

        # ---- back home through the brand ------------------------------------
        page.locator(".brand").click()
        expect(t("continue-card")).to_be_visible()
        ok("brand link returns home")

        browser.close()
    print(f"\nall {len(PASS)} e2e steps passed"
          + ("" if with_lab else " (lab solve flow needs --with-lab)"))
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="http://127.0.0.1:8653")
    ap.add_argument("--with-lab", action="store_true")
    ap.add_argument("--headed", action="store_true")
    args = ap.parse_args()
    try:
        sys.exit(run(args.base.rstrip("/"), args.with_lab, args.headed))
    except Exception as exc:
        print(f"\nFAILED after {len(PASS)} passing steps: {exc}")
        sys.exit(1)
