# Course constraints (user-set, binding)

## Learner
- Knows already: OSI model, TCP/IP stack, protocol names, basic subnetting.
- Gap: the middle stage, and where to find practice material for the middle stage.
- Role: system administrator, not a network engineer.

## Budget
- TOTAL 10-20 hours. This is the hard cut. The 16-module / 138-hour research plan is a menu, not the plan.
- Practice-first. Theory exists only to make the next lab possible.

## Delivery
- An interactive TERMINAL APPLICATION. Not a folder of markdown files.
- Lessons, practice questions, labs, all inside the app.
- Progressive disclosure on every exercise: hint 1 -> hint 2 -> full answer. Hidden until asked.

## Execution environment
- EVERYTHING RUNS LOCALLY. No cloud, no hosted sandboxes, no SaaS lab platforms, no accounts.
- DOCKER is the lab backend. Not host network namespaces.
- Rationale for docker over host netns: nothing touches the host network stack, teardown is
  `docker rm -f`, and a crashed session cannot leave the host firewall or routing table dirty.

### Lab topology pattern
- One lab node = one container started with `--network none`.
- Containers wired by hand with veth pairs and bridges, created from the host and moved into the
  container network namespaces. This is deliberate: docker's own bridge networking hides the exact
  NAT, veth and bridge plumbing that the course teaches.
- Capabilities: `--cap-add NET_ADMIN --cap-add NET_RAW`, explicit `--sysctl` per node as needed.
- Every container carries the label `nc.run=<run_id>` so the startup reaper can clean orphans.
- One base image, many roles. Built once, cached, works offline afterwards.

### Host facts (checked 2026-08-28)
- Arch Linux, kernel 6.18, passwordless sudo.
- Python 3.14.7, uv on PATH, pip.
- docker at /usr/local/bin/docker. Go, node present.
- Present: ip, nft, iptables, tc, tcpdump, tshark, ss, mtr, nmap, openssl, curl, fzf, jq, git, less.
- Absent: podman, vagrant, libvirt/virsh, containerlab, ovs, tmux, bpftrace, iperf3, dig (bind-tools).
- tmux is NOT required: the app uses Textual's suspend-and-drop to hand the real terminal to a
  `docker exec` shell, then auto-verifies on return.

## Style
- No em dashes, no en dashes. Hyphen-minus only.
- No guillemets, no typographic quotes. ASCII " and ' only.

## Decisions taken 2026-08-28

- UI: full-screen Textual TUI. Consistent screens, persistent footer, scrollback traded away.
- Review: light drill mode. No due dates, no daily schedule. A `drill` command requeues items you
  missed or needed hints on. Full FSRS rejected as machinery built for a 5-month course.
- Content language: English.
- Base image: Debian (trixie). Teaches systemd-networkd, nftables native, apt.
- Lab shape: build, then break-fix. Per module: guided walkthrough -> spec-only build with seeded
  parameters -> broken topology diagnosed on the clock.
- Priority areas chosen: firewall/NAT/conntrack, troubleshooting/capture, services (DNS, TLS, LB, VPN).
- Routing NOT chosen as its own module. Consequence: dynamic routing (OSPF, BGP, FRR) is out of
  scope. The minimum routing needed for diagnosis (ip route get, asymmetric routing, rp_filter,
  policy routing basics) is folded into the diagnostic modules instead.
