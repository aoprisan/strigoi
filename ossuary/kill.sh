#!/bin/sh
# Kills backups with SIGKILL at random moments until they get through, and checks after every kill that
# what is stored can be trusted. Everything happens in a throwaway directory.
# usage: kill.sh PATH_TO_OSSUARY_BINARY [KILLS] [SEED]
set -eu
ossuary=$1
kills=${2:-400}
seed=${3:-$(date +%s)}
dir=$(mktemp -d "${TMPDIR:-/tmp}/strigoi-ossuary.XXXXXX")
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "kill failed (seed $seed): $*" >&2; exit 1; }

# A few files of different sizes, and two backups from long ago. Only one of those is too many.
prepare() {
    mkdir -p "$1/src/a/empty" "$1/store"
    head -c "$2" /dev/urandom >"$1/src/a/big"
    echo "round $2" >"$1/src/small"
    : >"$1/src/nothing"
    ln -s ../small "$1/src/a/link"
    echo old >"$1/store/2001-01-01.tar"
    echo old >"$1/store/2001-01-02.tar"
}

# Whatever is shown must be whole, and nothing may be deleted before someone said yes.
sound() {
    for sum in "$1"/store/*.sha256; do
        [ -e "${sum%.sha256}" ] || continue
        (cd "$1/store" && sha256sum --status -c "${sum##*/}") || fail "$1: ${sum##*/} doesn't match its backup"
    done
    [ -e "$1/store/2001-01-02.tar" ] || fail "$1: a backup is gone that nobody offered to delete"
    [ -e "$1/said-yes" ] || [ -e "$1/store/2001-01-01.tar" ] || fail "$1: a backup was deleted without a yes"
}

# Starts `keep` over and over and kills it after each time in $waits, until it gets through.
carry() {
    for wait in $waits; do
        code=0
        "$ossuary" keep "$1/src" "$1/store" "$1/work" --copies 2 --part 100000 2>>"$1/log" &
        pid=$!
        sleep "$wait"
        kill -9 "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || code=$?
        sound "$1"
        case $code in
            137) killed=$((killed + 1)) ;;
            0) return ;;
            *) fail "$1: exit $code: $(tail -n 3 "$1/log")" ;;
        esac
    done
    "$ossuary" keep "$1/src" "$1/store" "$1/work" --copies 2 --part 100000 2>>"$1/log" || fail "$1: it didn't get through"
}

lane() {
    killed=0
    round=0
    while [ "$killed" -lt $((kills / 4)) ]; do
        round=$((round + 1))
        at="$dir/$1-$round"
        waits=$(awk -v s="$seed" -v l="$1" -v r="$round" 'BEGIN { srand(s * 7919 + l * 1009 + r); for (i = 0; i < 25; i++) printf "%.4f\n", 0.001 + rand() * 0.02 }')
        size=$(awk -v s="$seed" -v l="$1" -v r="$round" 'BEGIN { srand(s * 104729 + l * 1009 + r); print int(rand() * 900000) }')
        prepare "$at" "$size"
        carry "$at"
        name=$("$ossuary" list "$at/store" | tail -n 1)
        # Past midnight, it makes the next day's backup too.
        [ "$name" = "$(date -u +%F)" ] || { rm -rf "${at:?}"; continue; }
        : >"$at/said-yes"
        "$ossuary" answer "$at/work" "$name" yes 2>>"$at/log" || fail "$at: no question to answer"
        carry "$at"
        [ "$("$ossuary" list "$at/store" | tr '\n' ' ')" = "2001-01-02 $name " ] || fail "$at: the wrong backups are left"
        # The source may hold private files, so the backup is private too.
        [ "$(stat -c %a "$at/store/$name.tar")" = 600 ] || fail "$at: others can read the backup"
        "$ossuary" restore "$at/store" "$name" "$at/back" 2>>"$at/log" || fail "$at: can't restore"
        diff -r --no-dereference "$at/src" "$at/back" >&2 || fail "$at: what was restored differs"
        [ "$(ls "$at/work")" = journal ] || fail "$at: left behind: $(ls "$at/work")"
        [ -z "$(ls "$at/store/incoming")" ] || fail "$at: left in the store: $(ls "$at/store/incoming")"
        rm -rf "${at:?}"
    done
    echo "$killed $round" >"$dir/$1.count"
}

echo "Killing backups at random moments, seed $seed"
pids=
for l in 1 2 3 4; do lane "$l" & pids="$pids $!"; done
bad=0
for p in $pids; do wait "$p" || bad=1; done
[ "$bad" -eq 0 ] || exit 1
cat "$dir"/*.count | awk '{ k += $1; r += $2 } END { print "  killed " k " times in " r " backups" }'
echo "Every backup came out whole, and none was deleted without a yes."
