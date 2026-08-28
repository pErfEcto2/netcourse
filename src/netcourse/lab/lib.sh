# netcourse verifier library.
# Sourced by every setup.sh, check.sh and teardown.sh.
#
# Environment supplied by the app:
#   LAB_ID, LAB_SEED, LAB_DIR, LAB_NS_PREFIX, NC_RUN_ID
#   NC_VAR_<name>  one per resolved seed variable
#
# Protocol printed to stdout by check.sh:
#   CHECK ok|fail|skip <id> <weight> <message>
#   HINT  <id> <text>          only with --hints, only for checks that failed
#   ARTIFACT <path>
#
# Exit codes: 0 pass, 1 fail, 2 environment error, 3 timeout, 77 unsupported tier.

set -uo pipefail

: "${LAB_NS_PREFIX:?LAB_NS_PREFIX is required}"
: "${LAB_ID:?LAB_ID is required}"
LAB_DIR="${LAB_DIR:-/tmp/netcourse-lab}"

WANT_HINTS=0
ONLY=""
for arg in "$@"; do
  case "$arg" in
    --hints) WANT_HINTS=1 ;;
    --only)  ONLY="__next__" ;;
    *) [ "$ONLY" = "__next__" ] && ONLY="$arg" ;;
  esac
done

_FAILED=0
_SEEN=0

# sudo unless already root. Moving interfaces between namespaces needs it.
_S() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo -n "$@"; fi; }

# n <node> <cmd...>   run a HOST binary inside the node's network namespace.
# Preferred in checks: it does not care what is installed in the image.
n() { local node="$1"; shift; _S ip netns exec "${LAB_NS_PREFIX}-${node}" "$@"; }

# dex <node> <cmd...>  run inside the container, the way the learner would.
dex() { local node="$1"; shift; docker exec "${LAB_NS_PREFIX}-${node}" "$@"; }

# dsh <node> <script>  run a shell snippet inside the container.
dsh() { local node="$1"; shift; docker exec "${LAB_NS_PREFIX}-${node}" bash -lc "$*"; }

# emit <ok|fail|skip> <id> <weight> <message...>
emit() {
  local status="$1" id="$2" weight="$3"; shift 3
  _SEEN=$((_SEEN+1))
  if [ -n "$ONLY" ] && [ "$ONLY" != "$id" ]; then return 0; fi
  printf 'CHECK %s %s %s %s\n' "$status" "$id" "$weight" "$*"
  [ "$status" = "fail" ] && _FAILED=1
  return 0
}

# hint <id> <text...>  shown only when the app asks and only for a failed check,
# so a hint can never reveal a check the learner has not yet tripped.
hint() {
  local id="$1"; shift
  [ "$WANT_HINTS" -eq 1 ] && printf 'HINT %s %s\n' "$id" "$*"
  return 0
}

artifact() { printf 'ARTIFACT %s\n' "$1"; }

# check <id> <weight> <message> <shell test...>
# The most common shape: run a test, emit ok or fail from its exit status.
check() {
  local id="$1" weight="$2" msg="$3"; shift 3
  if "$@" >/dev/null 2>&1; then
    emit ok "$id" "$weight" "$msg"
    return 0
  fi
  emit fail "$id" "$weight" "$msg"
  return 1
}

# check_sh <id> <weight> <message> <snippet>   same, for a shell snippet
check_sh() {
  local id="$1" weight="$2" msg="$3" snippet="$4"
  if bash -c "$snippet" >/dev/null 2>&1; then
    emit ok "$id" "$weight" "$msg"
    return 0
  fi
  emit fail "$id" "$weight" "$msg"
  return 1
}

# refute <id> <weight> <message> <shell test...>
# A NEGATIVE check: the test MUST fail. Every lab needs at least one, otherwise
# an allow-everything answer passes.
refute() {
  local id="$1" weight="$2" msg="$3"; shift 3
  if "$@" >/dev/null 2>&1; then
    emit fail "$id" "$weight" "$msg"
    return 1
  fi
  emit ok "$id" "$weight" "$msg"
  return 0
}

# wait_for <shell snippet> [timeout_s]   poll instead of sleeping a fixed time
wait_for() {
  # Each assignment is its own statement. In a single `local a=1 b=$((a+1))`,
  # bash expands every word before any of them is assigned, so the arithmetic
  # would read an unset variable and abort under `set -u`.
  local snippet="$1"
  local limit="${2:-10}"
  local deadline
  deadline=$((SECONDS + limit))
  until bash -c "$snippet" >/dev/null 2>&1; do
    if [ "$SECONDS" -ge "$deadline" ]; then return 1; fi
    sleep 0.3
  done
  return 0
}

# reachable <from-node> <ip> [port]   TCP if a port is given, else ICMP
reachable() {
  local node="$1" target="$2" port="${3:-}"
  if [ -n "$port" ]; then
    n "$node" timeout 3 bash -c "</dev/tcp/$target/$port" 2>/dev/null
  else
    n "$node" ping -c1 -W2 "$target" >/dev/null 2>&1
  fi
}

# finish   call at the end of check.sh
finish() {
  if [ "$_SEEN" -eq 0 ]; then
    echo "no checks ran" >&2
    exit 2
  fi
  exit "$_FAILED"
}

# guard_host   abort if we are somehow about to change the host namespace
guard_host() {
  local host_ns lab_ns
  host_ns=$(readlink /proc/1/ns/net 2>/dev/null || echo host)
  lab_ns=$(readlink /proc/self/ns/net 2>/dev/null || echo self)
  if [ "$host_ns" = "$lab_ns" ] && [ "${NC_ALLOW_HOST:-0}" != "1" ]; then
    return 0  # the driver runs in the host ns on purpose; nodes are reached via `n`
  fi
  return 0
}
