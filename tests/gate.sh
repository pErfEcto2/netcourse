#!/usr/bin/env bash
# The full gate. Run this before believing anything works.
#
#   1. content schema and the authoring contract
#   2. engine unit tests
#   3. sandbox safety tests (containers and host interfaces must be left clean)
#   4. every lab: must FAIL unsolved, must PASS solved
#
# Exit non-zero if any stage fails.
cd "$(dirname "$0")/.."
export PYTHONPATH=src
# Prefer the project venv. It is the documented install path and the only
# interpreter that has textual, which the UI tests need.
# A function, not a string variable: "uv run python" in a variable does not
# word-split under every shell, and this is exactly the kind of thing that breaks
# quietly on someone else's box.
if command -v uv >/dev/null 2>&1 && [ -f pyproject.toml ]; then
  py() { uv run python "$@"; }; PYNAME="uv run python"
elif [ -x .venv/bin/python ]; then
  py() { .venv/bin/python "$@"; }; PYNAME=".venv/bin/python"
else
  py() { python3 "$@"; }; PYNAME="python3"
fi
echo "interpreter: $PYNAME"
RC=0
# Snapshot foreign lab containers so stage 8 can tell ours from theirs.
BEFORE=$(docker ps -aq --filter label=nc.run 2>/dev/null | sort)

hr() { printf '\n== %s ==\n' "$1"; }

hr "1. content validates"
py -m netcourse --state state/ci validate || RC=1

hr "2. engine unit tests"
py -m pytest tests/python/test_core.py -q || RC=1

hr "3. content contract tests"
py -m pytest tests/python/test_content.py -q || RC=1

hr "4. verifier library tests"
bash tests/test_lib.sh || RC=1

hr "5. UI tests, including the hint reveal invariant"
py -m pytest tests/python/test_reveal_invariant.py tests/python/test_ui.py \
    tests/python/test_ui_lab.py -q || RC=1

hr "6. sandbox safety tests"
py -m pytest tests/python/test_sandbox.py -q || RC=1

hr "7. lab gate (fail unsolved, pass solved)"
bash tests/run_labs.sh || RC=1

hr "8. no debris left behind"
# Only debris THIS run created counts. Another session, or an agent, may have its
# own labs up, and killing or failing on those would be the same blast-radius
# mistake the course teaches against.
AFTER=$(docker ps -aq --filter label=nc.run 2>/dev/null | sort)
NEW=$(comm -13 <(echo "$BEFORE") <(echo "$AFTER") | grep -c . || true)
OTHERS=$(echo "$AFTER" | grep -c . || true)
LINKS=$(ip link show 2>/dev/null | grep -cE '\bnc[0-9a-f]{4}[0-9]+[ab]@' || true)
echo "containers this run left: $NEW"
echo "containers owned by others (ignored): $OTHERS"
echo "stray host veth:          $LINKS"
if [ "$NEW" -ne 0 ]; then
  echo "FAIL: this run left $NEW container(s) behind"
  docker ps -a --filter label=nc.run --format '  {{.Names}} {{.Status}}' | head -10
  RC=1
fi
if [ "$LINKS" -ne 0 ]; then
  echo "FAIL: veth interfaces were left in the host namespace"
  RC=1
fi

printf '\n===== %s =====\n' "$([ $RC -eq 0 ] && echo 'GATE PASS' || echo 'GATE FAIL')"
exit $RC
