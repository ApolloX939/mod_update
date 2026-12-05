# Shared helpers for the shell tests (sourced). Run through tests/run.sh.
src=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@localhost
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@localhost
failed=0

check() { # check <description> <expected> <actual>
    if [ "$2" = "$3" ]; then
        echo "  ok: $1"
    else
        echo "  FAIL: $1 (expected '$2', got '$3')"
        failed=1
    fi
}

# $tmp/up is a repo with one commit of file f; $tmp/c is a clone of it.
make_clone() {
    git init -q -b main "$tmp/up"
    (cd "$tmp/up" && echo one > f && git add f && git commit -qm 1)
    git clone -q "$tmp/up" "$tmp/c"
}
