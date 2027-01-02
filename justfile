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

# Kill a coven of actors up to 20 times, then check that every coin is still there.
hunt:
    #!/usr/bin/env sh
    set -eu
    out=$(mktemp -d)
    trap 'rm -rf "${out:?}"' EXIT
    blood build coven.main -o "$out/coven"
    coven/hunt.sh "$out/coven"

# Kill backups of a throwaway directory at random moments, then restore each one and compare.
bury-alive KILLS="400":
    #!/usr/bin/env sh
    set -eu
    out=$(mktemp -d)
    trap 'rm -rf "${out:?}"' EXIT
    blood build ossuary.main -o "$out/ossuary"
    ossuary/kill.sh "$out/ossuary" {{KILLS}}

# Kill a run of 40 steps at random moments, and count what its steps really did.
harrow KILLS="1000":
    #!/usr/bin/env sh
    set -eu
    out=$(mktemp -d)
    trap 'rm -rf "${out:?}"' EXIT
    blood build harrow.main -o "$out/harrow"
    harrow/harrow.sh "$out/harrow" {{KILLS}}
    harrow/altar.sh "$out/harrow"
    harrow/famine.sh "$out/harrow"
