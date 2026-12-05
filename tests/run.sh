#!/bin/sh
# Runs the shell tests in a Linux container as a non-root user.
# Usage: tests/run.sh (from anywhere; needs docker).
cd "$(dirname "$0")/.." || exit 1
dir=$(pwd -W 2>/dev/null || pwd)
MSYS_NO_PATHCONV=1 docker run --rm --user 1000:1000 -v "$dir:/src:ro" \
    "${TEST_IMAGE:-rust:1-trixie}" sh -c '
        status=0
        for t in /src/tests/test_*.sh; do
            echo "$(basename "$t")"
            sh "$t" || status=1
        done
        exit $status'
