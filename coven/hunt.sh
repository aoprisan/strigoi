#!/bin/sh
# Kills the coven with SIGKILL again and again, then checks that no coin was lost or made.
# usage: hunt.sh PATH_TO_COVEN_BINARY
set -eu
coven=$1
dir=$(mktemp -d "${TMPDIR:-/tmp}/strigoi-coven.XXXXXX")
pid=
trap 'if [ -n "$pid" ]; then kill -9 "$pid" 2>/dev/null || :; fi; rm -rf "${dir:?}"' EXIT

fail() { echo "hunt failed: $*" >&2; exit 1; }

echo "Hunting: SIGKILL at another moment after each start"
kills=0
while [ "$kills" -lt 20 ]; do
    "$coven" "$dir/coven" 2>"$dir/out" &
    pid=$!
    sleep "0.0$((kills % 7 + 2))"
    kill -9 "$pid" 2>/dev/null || :
    code=0; wait "$pid" 2>/dev/null || code=$?
    pid=
    # On a fast disk it may finish between two kills.
    [ "$code" -ne 0 ] || break
    [ "$code" -eq 137 ] || fail "expected death by SIGKILL (137), got $code: $(cat "$dir/out")"
    kills=$((kills + 1))
done
echo "  killed $kills times"
[ "$kills" -ge 5 ] || fail "it finished too soon for this to prove anything"
echo "One night in peace:"
"$coven" "$dir/coven" 2>&1 || fail "the coven didn't come through"
echo "All 13 coins are there, and each changed hands 200 times."
