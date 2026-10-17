# Shared setup for update.sh and pr.sh (sourced, not run).
# Expects $dir. Sets $dir to the repo's top folder and $gitdir to its .git.
#
# Exit codes:
#   2  not a git repository
#   8  git is not installed
#   9  .git has files the server user cannot write

# Run git with an identity (stash makes commits) and without the
# "dubious ownership" check, since the container user may not match.
g() {
    git -C "$dir" \
        -c safe.directory='*' \
        -c user.name='mod_update' \
        -c user.email='mod_update@localhost' \
        "$@"
}

if ! command -v git >/dev/null 2>&1; then
    echo "git is not installed in the server image (rebuild it: docker compose build luanti)"
    exit 8
fi

top=$(g rev-parse --show-toplevel 2>&1) || {
    echo "not a git repository: $dir"
    echo "git said: $top"
    exit 2
}
dir=$top
gitdir=$(g rev-parse --absolute-git-dir)
echo "repo: $dir"

# Files in .git owned by another user (e.g. a pull run as root on the host)
# make git fail halfway. Catch it before touching anything.
# Check the owner, not the file mode: git makes its object files read-only
# on purpose, so a "! -writable" test would flag every normal repo.
bad=$(find "$gitdir" \( ! -user "$(id -u)" -o \( -type d ! -writable \) \) 2>/dev/null | head -n 5)
if [ -n "$bad" ]; then
    echo "some files in .git aren't owned by the server user ($(id -u):$(id -g)), e.g.:"
    echo "$bad" | sed 's/^/  /'
    echo "fix on the host: sudo chown -R $(id -u):$(id -g) <host folder of $dir>"
    exit 9
fi

# Saved patches of applied PRs (see pr.sh).
store=$gitdir/mod_update
