# The compiler version is pinned in workspace.blood.
export PATH := env("HOME") / ".blood/bin:" + env("PATH")

default: check test lint

check:
    blood check --all-errors

test *ARGS:
    blood test {{ARGS}}

lint:
    blood lint

# Kill a simulated flex activation with SIGKILL, restart it, and show what it skips.
demo:
    #!/usr/bin/env sh
    set -eu
    out=$(mktemp -d)
    trap 'rm -rf "${out:?}"' EXIT
    blood build demo.main -o "$out/demo"
    demo/crash.sh "$out/demo"
