#!/usr/bin/env bash
# Tests for the verifier library. It runs under `set -u`, so every helper must
# survive that. A broken helper silently breaks every lab that uses it.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export LAB_NS_PREFIX=nctest LAB_ID=test.lab LAB_DIR=/tmp/nc-libtest
FAILS=0
ok()   { printf '  ok   %s\n' "$1"; }
bad()  { printf '  FAIL %s\n' "$1"; FAILS=$((FAILS+1)); }

# shellcheck disable=SC1090
source "$ROOT/src/netcourse/lab/lib.sh"

echo "== wait_for =="
wait_for "true" 5      && ok "two args, condition already true"   || bad "two args"
wait_for "true"        && ok "one arg, default timeout"           || bad "one arg default"
if wait_for "false" 1; then bad "must time out on a false condition"; else ok "times out and returns 1"; fi
start=$SECONDS
wait_for "false" 1 || true
elapsed=$((SECONDS - start))
[ "$elapsed" -le 3 ] && ok "honours the timeout (${elapsed}s)" || bad "overran the timeout (${elapsed}s)"

echo "== emit =="
out=$(emit ok some-check 2 "a message here")
[ "$out" = "CHECK ok some-check 2 a message here" ] && ok "emit format" || bad "emit format: $out"

echo "== hint =="
out=$(hint some-check "do the thing")
[ -z "$out" ] && ok "silent without --hints" || bad "hint leaked without --hints: $out"

echo "== check / refute =="
out=$(check c1 1 "true is true" true)
[[ "$out" == "CHECK ok c1 1 true is true" ]] && ok "check passes on success" || bad "check: $out"
out=$(check c2 1 "false is false" false)
[[ "$out" == CHECK\ fail* ]] && ok "check fails on failure" || bad "check on failure: $out"
out=$(refute n1 3 "must not succeed" false)
[[ "$out" == CHECK\ ok* ]] && ok "refute passes when the command fails" || bad "refute: $out"
out=$(refute n2 3 "must not succeed" true)
[[ "$out" == CHECK\ fail* ]] && ok "refute fails when the command succeeds" || bad "refute inverted: $out"

echo "== artifact =="
out=$(artifact /tmp/x.pcap)
[ "$out" = "ARTIFACT /tmp/x.pcap" ] && ok "artifact format" || bad "artifact: $out"

printf '\n%s\n' "$([ $FAILS -eq 0 ] && echo 'LIB TESTS PASS' || echo "$FAILS LIB TEST FAILURES")"
exit $FAILS
