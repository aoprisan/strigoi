#!/usr/bin/env bash
# Lets the disk fill up under a crypt again and again, then checks that every letter that was done is still
# there and counted once. A limit on the size of files stands in for the full disk: no write goes past it,
# and the one that reaches it is cut off in the middle.
# usage: famine.sh PATH_TO_HARROW_BINARY [ROUNDS] [SEED]
set -euo pipefail
harrow=$1
rounds=${2:-60}
seed=${3:-$(date +%s)}
RANDOM=$((seed % 32768))
dir=$(mktemp -d "${TMPDIR:-/tmp}/strigoi-famine.XXXXXX")
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "famine failed (seed $seed): $*" >&2; exit 1; }

echo "Filling the disk $rounds times, seed $seed"
done=0 full=0
for round in $(seq "$rounds"); do
    # A new journal now and then, so that the disk is often full early on.
    if [ $((round % 10)) = 1 ]; then rm -rf "$dir/journal"; done=0; limit=$((1 + RANDOM % 8)); fi
    limit=$((limit + 1 + RANDOM % 12))
    # Without the trap the system would end the process instead of refusing the write.
    ( trap '' XFSZ; ulimit -f "$limit"; exec "$harrow" fill "$dir" "$done" ) 2>"$dir/said" || :
    last=$(grep -E '^[0-9]+$' "$dir/said" | tail -n 1 || :)
    done=${last:-$done}
    if grep -q '^full$' "$dir/said"; then
        full=$((full + 1))
        grep -q '^refused$' "$dir/said" || fail "round $round: it went on after a write that failed"
    fi
    "$harrow" keep "$dir" 0 2>"$dir/end" || fail "round $round: $(cat "$dir/end")"
    # The letter that met the full disk may have been kept or not. Nobody was told that it was.
    a="heap: $done $((done * (done + 1) / 2))"
    b="heap: $((done + 1)) $(((done + 1) * (done + 2) / 2))"
    now=$(cat "$dir/end")
    case $now in
        "$a") ;;
        "$b") done=$((done + 1)) ;;
        *) fail "round $round: want '$a' or '$b', got '$now'" ;;
    esac
done
[ "$full" -ge $((rounds / 2)) ] || fail "the disk was full in only $full of $rounds rounds"
echo "  the disk was full in the middle of a letter $full times"
echo "Every letter that was done is there, and counted once."
