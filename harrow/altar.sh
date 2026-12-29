#!/bin/sh
# Leaves letters for a running vigil while both sides are killed with SIGKILL at random moments, then
# checks that each letter arrived once.
# usage: altar.sh PATH_TO_HARROW_BINARY [LETTERS] [SEED]
set -eu
harrow=$1
letters=${2:-5000}
seed=${3:-$(date +%s)}
dir=$(mktemp -d "${TMPDIR:-/tmp}/strigoi-altar.XXXXXX")
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "altar failed (seed $seed): $*" >&2; exit 1; }

# Runs one side, killing it at random moments, until it gets through or `$dir/stop` appears.
side() {
    name=$1; salt=$2; longest=$3; shift 3
    kills=0
    for wait in $(awk -v s="$seed" -v l="$salt" -v m="$longest" 'BEGIN { srand(s * 7 + l); for (i = 0; i < 5000; i++) printf "%.4f\n", 0.002 + rand() * m }'); do
        [ ! -e "$dir/stop" ] || break
        code=0
        "$harrow" "$@" 2>>"$dir/$name.err" &
        pid=$!
        sleep "$wait"
        kill -9 "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || code=$?
        case $code in
            137) kills=$((kills + 1)) ;;
            0) break ;;
            *) fail "$name: exit $code: $(tail -n 3 "$dir/$name.err")" ;;
        esac
    done
    echo "$kills" >"$dir/$name.kills"
}

echo "Leaving $letters letters while both sides are killed, seed $seed"
# So that there is a journal to leave them in.
"$harrow" keep "$dir" 0 2>/dev/null
side keep 1 0.1 keep "$dir" 60 & keeper=$!
bad=0
side bring 2 0.05 bring "$dir" "$letters" || bad=1
: >"$dir/stop"
wait "$keeper" || bad=1
[ "$bad" -eq 0 ] || exit 1
"$harrow" bring "$dir" "$letters"
"$harrow" keep "$dir" 0 2>"$dir/end" || fail "$(cat "$dir/end")"
want="heap: $letters $((letters * (letters + 1) / 2))"
[ "$(cat "$dir/end")" = "$want" ] || fail "want '$want', got '$(cat "$dir/end")'"
[ -z "$(find "$dir/journal/offerings" -name '*.letter' -o -name '*.refused')" ] || fail "letters were left lying"
echo "  killed the vigil $(cat "$dir/keep.kills") times and the one who brings letters $(cat "$dir/bring.kills") times"
echo "Each letter arrived once."
