#!/usr/bin/env bash
# CI gate: every lab must fail before the solution and pass after it.
# A lab that passes unsolved is a broken verifier, which is worse than no verifier.
cd "$(dirname "$0")/.."
export PYTHONPATH=src
# A function, not a string variable: a multi-word command in a variable does not
# word-split under zsh, and this file gets sourced and copied around.
# A throwaway state directory. Running the gate must never touch the learner's
# real progress: a CI pass would otherwise show up as 30 completed labs.
CI_STATE="${CI_STATE:-state/ci}"
mkdir -p "$CI_STATE"
if command -v uv >/dev/null 2>&1 && [ -f pyproject.toml ]; then
  nc() { uv run nc --state "$CI_STATE" "$@"; }
else
  nc() { python3 -m netcourse --state "$CI_STATE" "$@"; }
fi
FAILS=0
LABS=$(nc list 2>/dev/null | awk '/^     lab /{print $2}')
for lab in $LABS; do
  printf '\n=== %s ===\n' "$lab"
  nc lab "$lab" >/tmp/nc_unsolved.txt 2>&1
  rc=$?
  if [ $rc -eq 0 ]; then
    echo "  BAD: passed WITHOUT the solution (verifier is too weak)"
    sed 's/^/    /' /tmp/nc_unsolved.txt | head -20
    FAILS=$((FAILS+1))
  elif [ $rc -ge 2 ]; then
    echo "  BAD: crashed or environment error (exit $rc), not a real failure"
    sed 's/^/    /' /tmp/nc_unsolved.txt | tail -8
    FAILS=$((FAILS+1))
  else
    echo "  ok: fails unsolved"
  fi
  # An environment error (exit 2) is retried once. Capture labs and daemon labs
  # are timing sensitive, and a box under load is not a broken lab. A second
  # environment error is reported as such, not as a content failure.
  nc lab "$lab" --solve >/tmp/nc_solved.txt 2>&1
  rc=$?
  if [ $rc -eq 2 ]; then
    echo "  env error, retrying once"
    sleep 3
    nc lab "$lab" --solve >/tmp/nc_solved.txt 2>&1
    rc=$?
  fi
  if [ $rc -eq 0 ]; then
    echo "  ok: passes solved"
  elif [ $rc -eq 2 ]; then
    echo "  ENV: could not run the lab twice (not a content failure)"
    sed 's/^/    /' /tmp/nc_solved.txt | tail -6
    FAILS=$((FAILS+1))
  else
    echo "  BAD: does NOT pass with its own solution"
    sed 's/^/    /' /tmp/nc_solved.txt | head -30
    FAILS=$((FAILS+1))
  fi
done
printf '\n===== %s =====\n' "$([ $FAILS -eq 0 ] && echo 'ALL LAB GATES PASS' || echo "$FAILS GATE FAILURES")"
exit $FAILS
