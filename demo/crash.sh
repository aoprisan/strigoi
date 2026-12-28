#!/bin/sh
# Kills activations with SIGKILL and shows what each restart does.
# usage: crash.sh PATH_TO_DEMO_BINARY
set -eu
demo=$1
dir=$(mktemp -d "${TMPDIR:-/tmp}/strigoi-demo.XXXXXX")
pid=
trap 'if [ -n "$pid" ]; then kill -9 "$pid" 2>/dev/null || :; fi; rm -rf "${dir:?}"' EXIT

fail() { echo "demo failed: $*" >&2; exit 1; }

# run_and_kill STEP: start the activation, wait until STEP hangs, then kill -9 it.
run_and_kill() {
    "$demo" run "$dir" "$1" 2>"$dir/out" &
    pid=$!
    tries=0
    until grep -q hanging "$dir/out"; do
        tries=$((tries + 1))
        [ "$tries" -le 100 ] || fail "'$1' never started"
        sleep 0.1
    done
    kill -9 "$pid"
    code=0; wait "$pid" 2>/dev/null || code=$?
    pid=
    cat "$dir/out"
    [ "$code" -eq 137 ] || fail "expected death by SIGKILL (137), got $code"
    echo "  *** killed with SIGKILL ***"
}

# expect CODE COMMAND...: run a command and check its exit status.
expect() {
    want=$1; shift
    code=0; "$@" || code=$?
    [ "$code" -eq "$want" ] || fail "expected exit $want, got $code: $*"
}

received() { grep -c "^$1" "$dir/site.log" || :; }

echo "1. It reserves, then stops to ask a person. No process has to wait"
expect 3 "$demo" run "$dir"
echo; echo "2. Approved"
expect 0 "$demo" answer "$dir" yes
echo; echo "3. Killed after the battery got the setpoint, before the result was recorded"
run_and_kill "send setpoint"
echo; echo "4. Restart: it refuses to guess"
expect 3 "$demo" run "$dir"
echo; echo "5. What the journal knows"
expect 0 "$demo" status "$dir"
echo; echo "6. An operator reads the battery's log, sees the setpoint arrived, and settles the step"
sed 's/^/  site.log: /; s/key=\(........\).*/key=\1.../' "$dir/site.log"
expect 0 "$demo" settle "$dir" "send setpoint" 50
echo; echo "7. Restart, then killed again while waiting for the ack"
run_and_kill "wait for ack"
echo; echo "8. Restart: waiting is safe to repeat, so it finishes on its own"
expect 0 "$demo" run "$dir"
echo; echo "9. One more run: nothing left to do"
expect 0 "$demo" run "$dir"
expect 0 "$demo" status "$dir"
echo; echo "What the outside world received"
sed 's/^/  /; s/key=\(........\).*/key=\1.../' "$dir/site.log"
for m in reserve setpoint confirm settle; do
    [ "$(received "$m")" -eq 1 ] || fail "$m arrived $(received "$m") times"
done
echo "Every message arrived once. The setpoint did because the restart halted and a person decided."

rm -rf "${dir:?}"; mkdir "$dir"
echo; echo "10. Another activation. This time the person refuses"
expect 3 "$demo" run "$dir"
expect 0 "$demo" answer "$dir" no
echo; echo "11. Killed after cancelling the reservation, before that was recorded"
run_and_kill "undo reserve"
echo; echo "12. Restart: it goes on undoing"
expect 0 "$demo" run "$dir"
expect 0 "$demo" status "$dir"
sed 's/^/  /; s/key=\(........\).*/key=\1.../' "$dir/site.log"
[ "$(received reserve) $(received cancel) $(received setpoint)" = "1 1 0" ] || fail "the refusal wasn't clean"
echo "The reservation is cancelled, and the battery never heard a thing."
