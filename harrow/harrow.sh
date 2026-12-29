#!/bin/sh
# Kills a run with SIGKILL at random moments, over and over, then checks what its steps really did.
# usage: harrow.sh PATH_TO_HARROW_BINARY [KILLS] [SEED]
set -eu
harrow=$1
kills=${2:-1000}
seed=${3:-$(date +%s)}
dir=$(mktemp -d "${TMPDIR:-/tmp}/strigoi-harrow.XXXXXX")
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "harrow failed (seed $seed): $*" >&2; exit 1; }

# Runs one after another in one journal, each killed until it gets through.
lane() {
    lane=$1
    mkdir "$dir/$lane"
    run=1
    done=0
    for wait in $(awk -v s="$seed" -v l="$lane" -v n="$((kills / 4))" 'BEGIN { srand(s * 7 + l); for (i = 0; i < n; i++) printf "%.4f\n", 0.001 + rand() * 0.03 }'); do
        code=0
        "$harrow" "$dir/$lane" "run-$run" 2>>"$dir/$lane.err" &
        pid=$!
        sleep "$wait"
        kill -9 "$pid" 2>/dev/null || :
        # Until it is gone, it still holds the journal's lock.
        wait "$pid" 2>/dev/null || code=$?
        case $code in
            137) done=$((done + 1)) ;;
            0) run=$((run + 1)) ;;
            *) fail "lane $lane, run $run: exit $code: $(tail -n 3 "$dir/$lane.err")" ;;
        esac
    done
    "$harrow" "$dir/$lane" "run-$run" 2>>"$dir/$lane.err" || fail "lane $lane: the last life failed: $(tail -n 3 "$dir/$lane.err")"
    echo "$done $run" >"$dir/$lane.count"
}

echo "Harrowing: SIGKILL at random moments, seed $seed"
pids=
for l in 1 2 3 4; do lane "$l" & pids="$pids $!"; done
bad=0
for p in $pids; do wait "$p" || bad=1; done
[ "$bad" -eq 0 ] || exit 1

# Each .Once step did its work once, each .Retry step at least once, and each step always returned one
# and the same value: that of the last time it ran.
for l in 1 2 3 4; do
    for done in "$dir/$l"/run-*.done; do
        awk -v name="$done" '
            FNR == NR { n[$1]++; last[$1] = $2; next }
            !($1 in seen) { seen[$1] = $2; steps++ }
            seen[$1] != $2 { print name ": " $1 " returned two different values"; bad = 1 }
            last[$1] != $2 { print name ": " $1 " returned something else than its last result"; bad = 1 }
            END {
                for (s in n) if (s ~ /^once/ && n[s] != 1) { print name ": " s " ran " n[s] " times"; bad = 1 }
                if (steps != 40) { print name ": " steps " steps, not 40"; bad = 1 }
                exit bad
            }' "$done" "${done%.done}.seen" || fail "see above"
    done
done
cat "$dir"/*.count | awk '{ k += $1; r += $2 } END { print "  killed " k " times in " r " runs" }'
again=$(cat "$dir"/*/run-*.done | awk '/^retry/ { n++ } END { print n }')
runs=$(cat "$dir"/*.count | awk '{ r += $2 } END { print r }')
echo "  $(cat "$dir"/*.err | grep -c 'was done$' || :) .Once steps were in doubt but done, $(cat "$dir"/*.err | grep -c "wasn't done$" || :) in doubt and not done"
echo "  $((again - runs * 20)) .Retry steps ran again"
echo "No .Once step ran twice, and no step returned two different results."
