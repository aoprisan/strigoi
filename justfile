# The compiler version is pinned in workspace.blood.
export PATH := env("HOME") / ".blood/bin:" + env("PATH")

default: check test lint

check:
    blood check --all-errors

test *ARGS:
    blood test {{ARGS}}

lint:
    blood lint

# M3 replaces this with the crash-and-restart demo.
demo:
    #!/usr/bin/env sh
    set -eu
    dir=$(mktemp -d)
    trap 'rm -rf "$dir"' EXIT
    blood build demo.main -o "$dir/demo"
    echo "first run:";  "$dir/demo" "$dir/journal"
    echo "second run:"; "$dir/demo" "$dir/journal"
