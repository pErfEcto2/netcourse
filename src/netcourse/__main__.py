"""netcourse command line entry point.

`nc` with no arguments starts the full-screen app. Every other subcommand is a
headless equivalent, which is what CI and content authors use.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from .core import sandbox as sbx
from .core.content import ContentError, validate
from .core.runner import DEFAULT_CONTENT, DEFAULT_STATE, Session


def cmd_validate(args) -> int:
    problems = validate(Path(args.content))
    if not problems:
        from .core.content import load_course
        course = load_course(Path(args.content))
        items = sum(len(m.items) for m in course.modules)
        labs = sum(len(m.labs) for m in course.modules)
        print(f"ok: {len(course.modules)} modules, {items} items, {labs} labs, "
              f"{course.total_hours:.1f} h")
        return 0
    for problem in problems:
        print(f"FAIL {problem}")
    return 1


def build_image() -> int:
    """Build the lab node image. One image serves every role in every lab."""
    import subprocess
    dockerfile = Path(__file__).resolve().parents[2] / "docker" / "Dockerfile.lab"
    if not dockerfile.exists():
        print(f"missing {dockerfile}")
        return 1
    print(f"building {sbx.DEFAULT_IMAGE} from {dockerfile.name}, this takes a few minutes")
    proc = subprocess.run(
        ["docker", "build", "-f", str(dockerfile), "-t", sbx.DEFAULT_IMAGE,
         str(dockerfile.parent.parent)],
        text=True,
    )
    return proc.returncode


def cmd_doctor(args) -> int:
    if getattr(args, "build_image", False):
        rc = build_image()
        if rc != 0:
            return rc
    ok, detail = sbx.docker_available()
    print(f"docker           {'ok ' + detail if ok else 'FAIL ' + detail}")
    img = sbx.image_exists(sbx.DEFAULT_IMAGE)
    print(f"lab image        {'ok ' + sbx.DEFAULT_IMAGE if img else 'MISSING ' + sbx.DEFAULT_IMAGE}")
    session = Session(Path(args.content), Path(args.state))
    reaped = session.reap()
    print(f"orphan cleanup   removed {reaped}")
    unmanaged = sbx.unmanaged_lab_containers()
    if unmanaged:
        print(f"unmanaged        {len(unmanaged)} lab container(s) with no run label: "
              f"{', '.join(unmanaged[:6])}")
        print(f"                 remove with: docker rm -f {' '.join(unmanaged[:6])}")
    else:
        print("unmanaged        none")
    print(f"content          {len(session.course.modules)} modules")
    print(f"progress         {session.state.stats()}")
    session.close()
    return 0 if (ok and img) else 1


def _find_lab(session: Session, lab_id: str):
    lab = session.course.lab(lab_id)
    if lab:
        return lab
    for module in session.course.modules:
        for candidate in module.labs:
            if candidate.id.endswith(lab_id) or f"{module.id}/{candidate.kind.value}" == lab_id:
                return candidate
    return None


def cmd_lab(args) -> int:
    session = Session(Path(args.content), Path(args.state))
    lab = _find_lab(session, args.lab_id)
    if not lab:
        print(f"no such lab: {args.lab_id}")
        print("available:", ", ".join(l.id for m in session.course.modules for l in m.labs))
        session.close()
        return 1
    print(f"== {lab.id}  {lab.title}")
    lab_session = session.start_lab(lab)
    print(f"topology up: {', '.join(lab_session.sandbox.running_nodes())}")
    try:
        if args.solve:
            solver = lab.root / "solve.sh"
            if not solver.exists():
                print("no solve.sh for this lab")
            else:
                from subprocess import run as _run
                proc = _run(["bash", str(solver)], env=lab_session.env(),
                            cwd=str(lab.root), capture_output=True, text=True, timeout=300)
                if proc.returncode != 0:
                    print("solve.sh failed:", (proc.stderr or proc.stdout)[-500:])
        run = session.verify_lab(lab_session, want_hints=args.hints)
        for check in run.checks:
            mark = {"ok": "ok  ", "fail": "FAIL", "skip": "skip"}[check.status.value]
            print(f"  {mark} {check.id:<28} {check.message}")
            if check.hint and check.status.value == "fail":
                print(f"       hint: {check.hint}")
        print(f"  score {run.earned}/{run.total}  passed={run.passed}")
        if run.stderr.strip():
            print("  stderr:", run.stderr.strip()[:400])
        if run.env_error or not run.checks:
            # Exit 2 means the box could not run the lab: a service that never
            # started, docker under load, a setup script that bailed. That is not
            # the learner failing, and a test gate should retry it rather than
            # record a content failure.
            print("  environment error, this does not count as a lab failure")
            return 2
        return 0 if run.passed else 1
    finally:
        if not args.keep:
            session.stop_lab(lab_session)
            print("torn down")
        else:
            print(f"kept up. prefix={lab_session.prefix} run={lab_session.run_id}")
            print(f"  shell: docker exec -it {lab_session.prefix}-"
                  f"{lab_session.sandbox.topo.entry} bash")
        session.close()


def cmd_list(args) -> int:
    session = Session(Path(args.content), Path(args.state))
    for module in session.course.modules:
        flag = " (optional)" if module.optional else ""
        print(f"{module.id}  {module.title}  {module.hours} h{flag}")
        print(f"     {module.outcome}")
        for lab in module.labs:
            print(f"     lab  {lab.id:<24} {lab.kind.value:<7} {lab.title}")
        print(f"     items {len(module.items)}")
    session.close()
    return 0


def cmd_export(args) -> int:
    session = Session(Path(args.content), Path(args.state))
    path = session.state.export_json(Path(args.state) / "progress.json")
    print(f"exported {path}")
    session.close()
    return 0


def cmd_plain(args) -> int:
    from .ui.plain import run_plain
    return run_plain(Path(args.content), Path(args.state))


def cmd_tui(args) -> int:
    if getattr(args, "no_tui", False):
        return cmd_plain(args)
    try:
        from .ui.tui.app import run_app
    except ImportError as exc:
        print(f"the full-screen app is not available: {exc}")
        print("falling back to line mode. headless commands still work:")
        print("  nc list | nc lab <id> | nc validate | nc doctor")
        return cmd_plain(args)
    return run_app(Path(args.content), Path(args.state))


def cmd_gui(args) -> int:
    if getattr(args, "no_tui", False):
        return cmd_plain(args)
    try:
        from .ui.web.server import run_web
    except ImportError as exc:
        print(f"the GUI is not available: {exc}")
        print("run `uv sync` to install it, or use the terminal app: nc tui")
        return cmd_tui(args)
    return run_web(Path(args.content), Path(args.state),
                   host=getattr(args, "host", "127.0.0.1"),
                   port=getattr(args, "port", 8642),
                   open_browser=not getattr(args, "no_browser", False))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="nc", description="terminal networking course")
    parser.add_argument("--content", default=str(DEFAULT_CONTENT))
    parser.add_argument("--state", default=str(DEFAULT_STATE))
    parser.add_argument("--no-tui", action="store_true",
                        help="line mode, for a terminal that cannot run the full-screen app")
    sub = parser.add_subparsers(dest="cmd")

    sub.add_parser("validate").set_defaults(func=cmd_validate)
    doctor = sub.add_parser("doctor")
    doctor.add_argument("--build-image", action="store_true",
                        help="build the lab node image before checking")
    doctor.set_defaults(func=cmd_doctor)
    sub.add_parser("list").set_defaults(func=cmd_list)
    sub.add_parser("export").set_defaults(func=cmd_export)

    lab = sub.add_parser("lab", help="bring a lab up, verify it, tear it down")
    lab.add_argument("lab_id")
    lab.add_argument("--keep", action="store_true", help="leave the topology running")
    lab.add_argument("--solve", action="store_true", help="run solve.sh first (CI)")
    lab.add_argument("--hints", action="store_true", help="print hints for failed checks")
    lab.set_defaults(func=cmd_lab)

    gui = sub.add_parser("gui", help="the GUI in your browser (what bare `nc` runs)")
    gui.add_argument("--host", default="127.0.0.1")
    gui.add_argument("--port", type=int, default=8642)
    gui.add_argument("--no-browser", action="store_true",
                     help="serve only, do not open the browser")
    gui.set_defaults(func=cmd_gui)

    sub.add_parser("tui", help="the full-screen terminal app").set_defaults(func=cmd_tui)

    args = parser.parse_args(argv)
    if not getattr(args, "func", None):
        args.func = cmd_gui
    try:
        return args.func(args)
    except KeyboardInterrupt:
        return 130
    except ContentError as exc:
        # Exit 2 means "the content or environment is broken", which is different
        # from exit 1, "the lab was attempted and did not pass".
        print(f"content error: {exc}")
        return 2


if __name__ == "__main__":
    sys.exit(main())
