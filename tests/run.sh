#!/bin/sh
# Runs the shell tests in a Linux container as a non-root user.
# Usage: tests/run.sh (from anywhere; needs docker).
cd "$(dirname "$0")/.." || exit 1
dir=$(pwd -W 2>/dev/null || pwd)
# test_root_*.sh cover the host scripts, which run as root.
run() { # run <user> <find pattern> <skip pattern>
    MSYS_NO_PATHCONV=1 docker run --rm --user "$1" -v "$dir:/src:ro"         "${TEST_IMAGE:-rust:1-trixie}" sh -c '
            status=0
            for t in /src/tests/$1; do
                case $(basename "$t") in $2) continue ;; esac
                echo "$(basename "$t")"
                sh "$t" || status=1
            done
            exit $status' sh "$2" "$3"
}
status=0
run 1000:1000 'test_*.sh' 'test_root_*' || status=1
run 0:0 'test_root_*.sh' '' || status=1
exit $status
