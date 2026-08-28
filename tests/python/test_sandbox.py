"""Sandbox tests. These need a running docker and the lab image.

They are the tests that matter most for safety: a bug here leaves containers or
interfaces on the user's machine.
"""

import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "src"))

from netcourse.core.sandbox import (  # noqa: E402
    DEFAULT_IMAGE,
    LABEL,
    Sandbox,
    Topology,
    docker_available,
    image_exists,
    reap,
)

pytestmark = pytest.mark.skipif(
    not (docker_available()[0] and image_exists(DEFAULT_IMAGE)),
    reason="needs a running docker and the netcourse/lab image",
)

TOPO = {
    "nodes": {"h1": {}, "r1": {"sysctls": {"net.ipv4.ip_forward": "1"}}, "h2": {}},
    "segments": {"trust": {"members": {"h1": "10.77.1.10/24", "r1": "10.77.1.1/24"}}},
    "links": [{"a": "r1", "b": "h2", "a_ip": "10.77.2.1/24", "b_ip": "10.77.2.10/24"}],
    "routes": {"h1": [{"to": "default", "via": "10.77.1.1"}],
               "h2": [{"to": "default", "via": "10.77.2.1"}]},
    "entry": "h1",
}


def containers_for(run_id: str) -> list[str]:
    out = subprocess.run(["docker", "ps", "-aq", "--filter", f"label={LABEL}={run_id}"],
                         capture_output=True, text=True).stdout
    return out.split()


def host_links_matching(prefix: str) -> int:
    out = subprocess.run(["ip", "link", "show"], capture_output=True, text=True).stdout
    return out.count(prefix)


@pytest.fixture
def lab(tmp_path):
    sb = Sandbox(run_id="pytest01", prefix="ncpt", topo=TOPO, lab_dir=tmp_path)
    sb.up()
    yield sb
    sb.down()


def test_topology_comes_up_with_every_node(lab):
    assert sorted(lab.running_nodes()) == ["h1", "h2", "r1"]


def test_routing_works_across_the_router(lab):
    proc = lab.sh("h1", "ping -c2 -W2 10.77.2.10")
    assert "0% packet loss" in proc.stdout, proc.stdout + proc.stderr


def test_the_router_is_actually_a_hop(lab):
    """ttl 63 rather than 64 proves the packet was forwarded, not bridged."""
    proc = lab.sh("h1", "ping -c1 -W2 10.77.2.10")
    assert "ttl=63" in proc.stdout, proc.stdout


def test_a_bridged_segment_carries_traffic(lab):
    proc = lab.sh("h1", "ping -c2 -W2 10.77.1.1")
    assert "0% packet loss" in proc.stdout


def test_host_tools_reach_the_node_namespace(lab):
    """Verifiers rely on this, so a check never depends on the image contents."""
    proc = lab.ns_exec("r1", ["ip", "-br", "addr"], check=False)
    assert "10.77.2.1/24" in proc.stdout


def test_nftables_state_is_per_node(lab):
    lab.sh("r1", "nft add table inet t")
    assert "table inet t" in lab.ns_exec("r1", ["nft", "list", "ruleset"], check=False).stdout
    assert "table inet t" not in lab.ns_exec("h1", ["nft", "list", "ruleset"], check=False).stdout


def test_teardown_removes_containers_and_host_links(tmp_path):
    sb = Sandbox(run_id="pytest02", prefix="ncp2", topo=TOPO, lab_dir=tmp_path)
    sb.up()
    assert len(containers_for("pytest02")) == 4  # 3 nodes plus the segment switch
    sb.down()
    assert containers_for("pytest02") == []
    assert host_links_matching("ncp2") == 0, "a veth was left in the host namespace"


def test_teardown_is_idempotent(tmp_path):
    sb = Sandbox(run_id="pytest03", prefix="ncp3", topo=TOPO, lab_dir=tmp_path)
    sb.up()
    sb.down()
    sb.down()  # a second call must not raise
    assert containers_for("pytest03") == []


def test_reaper_removes_orphans_from_a_killed_session(tmp_path):
    """The app was SIGKILLed or the box rebooted. Nothing may be left behind."""
    sb = Sandbox(run_id="orphan01", prefix="ncor", topo=TOPO, lab_dir=tmp_path)
    sb.up()
    assert len(containers_for("orphan01")) == 4
    # grace_s=0 because the container is seconds old here; a real orphan is not.
    removed = reap(open_run_ids=set(), grace_s=0)
    assert removed >= 4
    assert containers_for("orphan01") == []


def test_reaper_leaves_open_runs_alone(tmp_path):
    """A second session must not kill the lab the first one is running."""
    sb = Sandbox(run_id="live01", prefix="nclv", topo=TOPO, lab_dir=tmp_path)
    sb.up()
    try:
        reap(open_run_ids={"live01"})
        assert len(containers_for("live01")) == 4
    finally:
        sb.down()


def test_refuses_to_tear_down_without_a_prefix(tmp_path):
    from netcourse.core.sandbox import SandboxError
    sb = Sandbox(run_id="x", prefix="", topo=TOPO, lab_dir=tmp_path)
    with pytest.raises(SandboxError):
        sb.down()


def test_veth_names_stay_inside_the_kernel_limit(tmp_path):
    from netcourse.core.sandbox import SandboxError
    sb = Sandbox(run_id="y", prefix="nc" + "x" * 20, topo=TOPO, lab_dir=tmp_path)
    with pytest.raises(SandboxError, match="exceeds"):
        sb._host_veth(1, "a")


def test_topology_parses_a_bare_node_list():
    topo = Topology.from_dict({"nodes": ["a", "b"]})
    assert topo.all_node_names() == ["a", "b"]
    assert topo.entry == "a"


def test_reaper_spares_a_freshly_started_run_it_does_not_know_about(tmp_path):
    """Another session may have started a lab a moment ago.

    Killing a live lab is far worse than leaving a container for five more minutes,
    so a young container is spared even when its run id is unknown.
    """
    sb = Sandbox(run_id="young01", prefix="ncyn", topo=TOPO, lab_dir=tmp_path)
    sb.up()
    try:
        removed = reap(open_run_ids=set())  # default grace, containers are seconds old
        assert removed == 0
        assert len(containers_for("young01")) == 4
    finally:
        sb.down()


def test_reaper_with_no_grace_still_removes_everything(tmp_path):
    sb = Sandbox(run_id="nograce1", prefix="ncng", topo=TOPO, lab_dir=tmp_path)
    sb.up()
    assert reap(open_run_ids=set(), grace_s=0) >= 4
    assert containers_for("nograce1") == []


def test_a_relative_lab_dir_becomes_absolute(tmp_path, monkeypatch):
    """`docker run -v relative/path:/lab` is rejected by the daemon.

    This was latent for a long time because the default state directory is
    absolute. Passing `--state state/ci` exposed it and broke every lab.
    """
    monkeypatch.chdir(tmp_path)
    (tmp_path / "rel").mkdir()
    sb = Sandbox(run_id="relpath1", prefix="ncrp", topo=TOPO, lab_dir="rel")
    assert sb.lab_dir.is_absolute()
    assert sb.lab_dir == (tmp_path / "rel").resolve()


def test_session_resolves_a_relative_state_dir(tmp_path, monkeypatch):
    from netcourse.core.runner import Session
    monkeypatch.chdir(tmp_path)
    (tmp_path / "st").mkdir()
    session = Session(ROOT / "content", "st")
    try:
        assert session.state_dir.is_absolute()
    finally:
        session.close()
