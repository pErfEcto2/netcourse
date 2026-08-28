"""Docker-backed lab sandbox.

Every lab node is a container started with `--network none`. Links are veth pairs
created on the host and immediately moved into container network namespaces, so
nothing is left behind in the host namespace. A bridged segment puts its bridge
inside a hidden switch container, so even the bridge never touches the host.

Two ways to reach a node:
  exec()   - `docker exec`, what the learner sees, needs tools in the image
  ns_exec()- `ip netns exec`, host tools against the container netns, used by
             verifiers so a check never depends on what is installed in the image
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

NETNS_DIR = Path("/var/run/netns")
LABEL = "nc.run"
DEFAULT_IMAGE = "netcourse/lab:1"
IFNAMSIZ = 15  # kernel limit on interface name length, excluding the NUL


class SandboxError(RuntimeError):
    pass


def _run(cmd: list[str], check: bool = True, capture: bool = True,
         timeout: int | None = 120, **kw) -> subprocess.CompletedProcess:
    proc = subprocess.run(
        cmd,
        capture_output=capture,
        text=True,
        timeout=timeout,
        **kw,
    )
    if check and proc.returncode != 0:
        err = (proc.stderr or proc.stdout or "").strip()
        raise SandboxError(f"{' '.join(cmd)} failed ({proc.returncode}): {err}")
    return proc


def _sudo(cmd: list[str]) -> list[str]:
    """Prefix with sudo unless we are already root.

    Moving an interface between namespaces needs CAP_NET_ADMIN in the host namespace,
    which the docker group alone does not grant.
    """
    if os.geteuid() == 0:
        return cmd
    return ["sudo", "-n", *cmd]


def docker_available() -> tuple[bool, str]:
    if shutil.which("docker") is None:
        return False, "docker is not installed"
    proc = subprocess.run(
        ["docker", "version", "--format", "{{.Server.Version}}"],
        capture_output=True, text=True, timeout=20,
    )
    if proc.returncode != 0:
        return False, "docker daemon is not running (try: sudo systemctl start docker)"
    return True, proc.stdout.strip()


def image_exists(image: str) -> bool:
    proc = subprocess.run(
        ["docker", "image", "inspect", image],
        capture_output=True, text=True, timeout=30,
    )
    return proc.returncode == 0


@dataclass
class Link:
    """One veth pair between two endpoints."""

    index: int
    a_node: str
    b_node: str
    a_ip: str = ""
    b_ip: str = ""
    a_if: str = ""
    b_if: str = ""
    mtu: int = 0


@dataclass
class Topology:
    """Parsed topology spec.

    nodes:    name -> {image, sysctls, cap_add}
    segments: name -> {members: {node: cidr}}   bridged L2 segment
    links:    [{a, b, a_ip, b_ip, mtu}]         point to point
    routes:   node -> [{to, via, dev}]
    """

    nodes: dict[str, dict] = field(default_factory=dict)
    segments: dict[str, dict] = field(default_factory=dict)
    links: list[dict] = field(default_factory=list)
    routes: dict[str, list] = field(default_factory=dict)
    entry: str = ""

    @classmethod
    def from_dict(cls, raw: dict) -> Topology:
        nodes = raw.get("nodes") or {}
        if isinstance(nodes, list):  # allow a bare list of names
            nodes = {n: {} for n in nodes}
        nodes = {k: (v or {}) for k, v in nodes.items()}
        return cls(
            nodes=nodes,
            segments={k: (v or {}) for k, v in (raw.get("segments") or {}).items()},
            links=list(raw.get("links") or []),
            routes={k: list(v or []) for k, v in (raw.get("routes") or {}).items()},
            entry=raw.get("entry") or (next(iter(nodes)) if nodes else ""),
        )

    def all_node_names(self) -> list[str]:
        return list(self.nodes)

    def switch_names(self) -> list[str]:
        return [f"sw-{name}" for name in self.segments]


class Sandbox:
    """Builds, exposes and destroys one lab topology."""

    def __init__(self, run_id: str, prefix: str, topo: dict | Topology,
                 lab_dir: Path, image: str = DEFAULT_IMAGE):
        self.run_id = run_id
        self.prefix = prefix
        self.topo = topo if isinstance(topo, Topology) else Topology.from_dict(topo)
        # Must be absolute: it becomes a docker bind mount source.
        self.lab_dir = Path(lab_dir).resolve()
        self.image = image
        self._links: list[Link] = []
        self._if_counter: dict[str, int] = {}

    # ---- naming -------------------------------------------------------------

    def cname(self, node: str) -> str:
        return f"{self.prefix}-{node}"

    def netns(self, node: str) -> str:
        """Netns handle name. Must fit the same limits as a container name."""
        return f"{self.prefix}-{node}"

    def _host_veth(self, index: int, side: str) -> str:
        name = f"{self.prefix}{index}{side}"
        if len(name) > IFNAMSIZ:
            raise SandboxError(f"veth name {name!r} exceeds {IFNAMSIZ} chars")
        return name

    def _next_if(self, node: str) -> str:
        idx = self._if_counter.get(node, 0)
        self._if_counter[node] = idx + 1
        return f"eth{idx}"

    # ---- lifecycle ----------------------------------------------------------

    def up(self) -> None:
        ok, detail = docker_available()
        if not ok:
            raise SandboxError(detail)
        if not image_exists(self.image):
            raise SandboxError(
                f"lab image {self.image} is missing. Build it with: nc doctor --build-image"
            )
        self.down(quiet=True)
        try:
            self._start_containers()
            self._link_netns()
            self._wire()
            self._configure()
        except Exception:
            self.down(quiet=True)
            raise

    def _start_containers(self) -> None:
        for node, spec in self.topo.nodes.items():
            self._start_one(node, spec)
        for seg in self.topo.segments:
            self._start_one(f"sw-{seg}", {"switch": True})

    def _start_one(self, node: str, spec: dict) -> None:
        cmd = [
            "docker", "run", "-d",
            "--name", self.cname(node),
            "--hostname", node,
            "--network", "none",
            "--cap-add", "NET_ADMIN",
            "--cap-add", "NET_RAW",
            "--label", f"{LABEL}={self.run_id}",
            "--label", "nc.node=" + node,
        ]
        for cap in spec.get("cap_add", []):
            cmd += ["--cap-add", cap]
        for key, val in (spec.get("sysctls") or {}).items():
            cmd += ["--sysctl", f"{key}={val}"]
        if self.lab_dir.exists():
            cmd += ["-v", f"{self.lab_dir}:/lab"]
        cmd += [spec.get("image") or self.image, "sleep", "infinity"]
        _run(cmd)

    def _link_netns(self) -> None:
        _run(_sudo(["mkdir", "-p", str(NETNS_DIR)]))
        for node in [*self.topo.all_node_names(), *self.topo.switch_names()]:
            pid = self._pid(node)
            target = NETNS_DIR / self.netns(node)
            _run(_sudo(["ln", "-sfT", f"/proc/{pid}/ns/net", str(target)]))

    def _pid(self, node: str) -> int:
        proc = _run(["docker", "inspect", "-f", "{{.State.Pid}}", self.cname(node)])
        pid = proc.stdout.strip()
        if not pid or pid == "0":
            raise SandboxError(f"container {self.cname(node)} is not running")
        return int(pid)

    def _wire(self) -> None:
        index = 0
        # bridged segments first, so eth numbering is stable and predictable
        for seg, spec in self.topo.segments.items():
            sw = f"sw-{seg}"
            self.ns_exec(sw, ["ip", "link", "add", "br0", "type", "bridge"])
            self.ns_exec(sw, ["ip", "link", "set", "br0", "up"])
            members = spec.get("members") or {}
            for node, cidr in members.items():
                index += 1
                link = Link(index=index, a_node=node, b_node=sw, a_ip=cidr or "")
                link.mtu = int(spec.get("mtu") or 0)
                self._make_pair(link, b_if_hint=f"p{index}")
                self.ns_exec(sw, ["ip", "link", "set", link.b_if, "master", "br0"])
                self.ns_exec(sw, ["ip", "link", "set", link.b_if, "up"])
                self._links.append(link)
        for raw in self.topo.links:
            index += 1
            link = Link(
                index=index,
                a_node=raw["a"], b_node=raw["b"],
                a_ip=raw.get("a_ip", ""), b_ip=raw.get("b_ip", ""),
                mtu=int(raw.get("mtu") or 0),
            )
            self._make_pair(link)
            self._links.append(link)

    def _make_pair(self, link: Link, b_if_hint: str = "") -> None:
        ha = self._host_veth(link.index, "a")
        hb = self._host_veth(link.index, "b")
        _run(_sudo(["ip", "link", "add", ha, "type", "veth", "peer", "name", hb]))
        link.a_if = self._next_if(link.a_node)
        link.b_if = b_if_hint or self._next_if(link.b_node)
        _run(_sudo(["ip", "link", "set", ha, "netns", self.netns(link.a_node)]))
        _run(_sudo(["ip", "link", "set", hb, "netns", self.netns(link.b_node)]))
        self.ns_exec(link.a_node, ["ip", "link", "set", ha, "name", link.a_if])
        self.ns_exec(link.b_node, ["ip", "link", "set", hb, "name", link.b_if])
        if link.mtu:
            self.ns_exec(link.a_node, ["ip", "link", "set", link.a_if, "mtu", str(link.mtu)])
            self.ns_exec(link.b_node, ["ip", "link", "set", link.b_if, "mtu", str(link.mtu)])

    def _writable_procfs(self) -> None:
        """Let the learner change sysctls where the lab asks them to.

        Docker mounts /proc/sys read-only, so `sysctl -w` fails inside a node even
        as root. A verifier that reaches in from the host namespace would not
        notice, which is how a lab can be green in CI and impossible in practice.
        Granting SYS_ADMIN and remounting makes the node behave like a real host.
        """
        for node, spec in self.topo.nodes.items():
            if "SYS_ADMIN" not in (spec.get("cap_add") or []):
                continue
            self.exec(node, ["mount", "-o", "remount,rw", "/proc/sys"], check=False)

    def _configure(self) -> None:
        self._writable_procfs()
        for node in [*self.topo.all_node_names(), *self.topo.switch_names()]:
            self.ns_exec(node, ["ip", "link", "set", "lo", "up"])
        for link in self._links:
            if link.a_ip:
                self.ns_exec(link.a_node, ["ip", "addr", "add", link.a_ip, "dev", link.a_if])
            self.ns_exec(link.a_node, ["ip", "link", "set", link.a_if, "up"])
            if link.b_ip:
                self.ns_exec(link.b_node, ["ip", "addr", "add", link.b_ip, "dev", link.b_if])
            if not link.b_node.startswith("sw-"):
                self.ns_exec(link.b_node, ["ip", "link", "set", link.b_if, "up"])
        for node, routes in self.topo.routes.items():
            for route in routes:
                cmd = ["ip", "route", "add", route.get("to", "default")]
                if route.get("via"):
                    cmd += ["via", route["via"]]
                if route.get("dev"):
                    cmd += ["dev", route["dev"]]
                self.ns_exec(node, cmd)

    def down(self, quiet: bool = False) -> None:
        """Remove everything this run created. Safe to call twice."""
        if not self.prefix:
            raise SandboxError("refusing to tear down with an empty prefix")
        proc = subprocess.run(
            ["docker", "ps", "-aq", "--filter", f"label={LABEL}={self.run_id}"],
            capture_output=True, text=True, timeout=60,
        )
        ids = [i for i in proc.stdout.split() if i]
        if ids:
            subprocess.run(["docker", "rm", "-f", *ids],
                           capture_output=True, text=True, timeout=120)
        for node in [*self.topo.all_node_names(), *self.topo.switch_names()]:
            target = NETNS_DIR / self.netns(node)
            subprocess.run(_sudo(["rm", "-f", str(target)]),
                           capture_output=True, text=True, timeout=30)
        # veth pairs die with their namespace, but a half-moved pair can survive
        for link in self._links:
            for side in ("a", "b"):
                subprocess.run(_sudo(["ip", "link", "del", self._host_veth(link.index, side)]),
                               capture_output=True, text=True, timeout=30)

    # ---- access -------------------------------------------------------------

    def ns_exec(self, node: str, cmd: list[str], check: bool = True,
                timeout: int = 60) -> subprocess.CompletedProcess:
        """Run a HOST binary inside the node's network namespace."""
        return _run(_sudo(["ip", "netns", "exec", self.netns(node), *cmd]),
                    check=check, timeout=timeout)

    def exec(self, node: str, cmd: list[str], check: bool = False,
             timeout: int = 60) -> subprocess.CompletedProcess:
        """Run a command inside the container, the way the learner would."""
        return _run(["docker", "exec", self.cname(node), *cmd], check=check, timeout=timeout)

    def sh(self, node: str, script: str, check: bool = False,
           timeout: int = 60) -> subprocess.CompletedProcess:
        return self.exec(node, ["sh", "-lc", script], check=check, timeout=timeout)

    def shell(self, node: str) -> int:
        """Hand the real terminal to an interactive shell in the node.

        The caller must have released the terminal first. Textual does that with
        App.suspend(); the plain driver does not need to do anything.
        """
        env = os.environ.copy()
        env["NC_LAB_NODE"] = node
        return subprocess.call(
            ["docker", "exec", "-it",
             "-e", f"NC_NODE={node}",
             "-e", "PS1=" + f"[\\[\\e[1;36m\\]{node}\\[\\e[0m\\]]$ ",
             self.cname(node), "bash", "--norc", "-i"],
            env=env,
        )

    def running_nodes(self) -> list[str]:
        proc = subprocess.run(
            ["docker", "ps", "--filter", f"label={LABEL}={self.run_id}",
             "--format", "{{.Label \"nc.node\"}}"],
            capture_output=True, text=True, timeout=30,
        )
        return sorted(n for n in proc.stdout.split() if n and not n.startswith("sw-"))

    def status(self) -> dict:
        return {
            "run_id": self.run_id,
            "prefix": self.prefix,
            "nodes": self.running_nodes(),
            "expected": self.topo.all_node_names(),
        }


REAP_GRACE_S = 300


def _container_age_s(container_id: str) -> float:
    """Seconds since the container was created, or 0 if it cannot be determined."""
    import datetime
    proc = subprocess.run(
        ["docker", "inspect", "-f", "{{.Created}}", container_id],
        capture_output=True, text=True, timeout=30,
    )
    raw = proc.stdout.strip()
    if proc.returncode != 0 or not raw:
        return 0.0
    try:
        # Docker prints RFC3339 with nanoseconds, which fromisoformat cannot take.
        head, _, tail = raw.partition(".")
        if tail:
            raw = f"{head}.{tail[:6].rstrip('Z')}+00:00"
        created = datetime.datetime.fromisoformat(raw.replace("Z", "+00:00"))
        now = datetime.datetime.now(datetime.timezone.utc)
        return max(0.0, (now - created).total_seconds())
    except ValueError:
        return 0.0


def reap(open_run_ids: set[str], grace_s: float = REAP_GRACE_S) -> int:
    """Remove containers and netns handles from runs that are no longer open.

    Called at every app start, so a SIGKILL or a reboot cannot leave debris behind.

    Containers younger than `grace_s` are spared even when their run is not in
    `open_run_ids`. Another session may have started a lab a moment ago and not yet
    committed the run row, and killing a live lab is far worse than leaving a
    container around for five more minutes. Pass grace_s=0 to reap everything.

    Returns the number of containers removed.
    """
    # -q suppresses --format, so it must not be used here.
    proc = subprocess.run(
        ["docker", "ps", "-a", "--filter", f"label={LABEL}",
         "--format", "{{.ID}} {{.Label \"nc.run\"}}"],
        capture_output=True, text=True, timeout=60,
    )
    if proc.returncode != 0:
        return 0
    stale: list[str] = []
    for line in proc.stdout.splitlines():
        parts = line.split()
        if len(parts) != 2 or parts[1] in open_run_ids:
            continue
        if grace_s and _container_age_s(parts[0]) < grace_s:
            continue
        stale.append(parts[0])
    if stale:
        subprocess.run(["docker", "rm", "-f", *stale],
                       capture_output=True, text=True, timeout=180)
    # drop netns symlinks whose target process is gone
    if NETNS_DIR.exists():
        for entry in NETNS_DIR.iterdir():
            if not entry.name.startswith("nc"):
                continue
            try:
                target = os.readlink(entry)
            except OSError:
                continue
            if not Path(target).exists():
                subprocess.run(_sudo(["rm", "-f", str(entry)]),
                               capture_output=True, text=True, timeout=30)
    return len(stale)


def unmanaged_lab_containers(image: str = DEFAULT_IMAGE) -> list[str]:
    """Containers running the lab image with no nc.run label.

    The reaper deliberately will not touch these: a user may have started one by
    hand. But they are almost always debris from an interrupted session, so
    `nc doctor` reports them and says how to remove them.
    """
    proc = subprocess.run(
        ["docker", "ps", "-a", "--filter", f"ancestor={image}",
         "--format", "{{.Names}}\t{{.Label \"nc.run\"}}"],
        capture_output=True, text=True, timeout=60,
    )
    if proc.returncode != 0:
        return []
    names = []
    for line in proc.stdout.splitlines():
        parts = line.split("\t")
        if parts and parts[0] and (len(parts) < 2 or not parts[1].strip()):
            names.append(parts[0])
    return names


def load_topology(path: Path) -> Topology:
    import yaml
    raw = yaml.safe_load(path.read_text()) or {}
    return Topology.from_dict(raw)


def dumps_topology(topo: Topology) -> str:
    return json.dumps(
        {"nodes": topo.nodes, "segments": topo.segments,
         "links": topo.links, "routes": topo.routes, "entry": topo.entry},
        indent=2,
    )
