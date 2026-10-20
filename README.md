# mod_update

`/update <mod_name>` updates a mod that is a git checkout, and
`/update <game_id>` (e.g. `/update skyblock_zero`) updates the running game:

1. If there are local changes (including untracked files), `git stash` them.
2. `git pull --ff-only`.
3. `git stash pop` to put local changes back.
4. If the pull moved any submodules, `git submodule update --init --recursive`
   on just those (submodules you moved by hand are left alone).

If step 3 collides with the update, the error is logged (`ERROR` in debug.txt,
listing the conflicting files) and the mod is rolled back to the commit it was
on, with your local changes restored, so it's exactly what was running before.
If the pull fails, local changes are popped back and nothing changes.

## Installing a mod

`/update install <git url> [<folder>]` clones a repo into the server's mods
folder and makes sure everything in it belongs to `1000:1000` (the user the
containers run as). The folder defaults to the repo name without `.git` and
must be a valid mod name (letters, digits and `_`), so give one for a repo
like `my-mod`.

- The url must be `https://host/owner/repo`, `git@host:owner/repo` or
  `ssh://git@host/owner/repo`. Local paths and git's command-running
  transports (`ext::`) are refused. Submodules are cloned too.
- It refuses an existing folder, and removes a failed clone.
- If the server runs as root, it `chown`s the files; as 1000:1000 it already
  owns what it cloned. If neither gives `1000:1000`, it says so, with the
  `chown` to run on the host.
- The mod isn't loaded yet: enable `load_mod_<folder> = true` in the world's
  `world.mt` and restart the server. A mod that needs a private repo needs
  ssh keys the server user can use.

## Branches

- `/update <name> branch` lists the current branch, and the local and remote
  branches (after a `git fetch --all --prune`).
- `/update <name> branch <branch>` switches to it and pulls it (fast-forward
  only). A branch that only exists on a remote is created to track it. Local
  changes are stashed first and popped back on the new branch.

If the pull fails, or popping your local changes collides with the new
branch, you're put back on the branch and commit you started on, with your
local changes restored. A plain `/update` afterwards updates whichever branch
is checked out. A game's submodules that differ between the two branches are
updated too. Restart the server to load the new code.

## Pull requests

- `/update <name> pr <number>` applies a PR from the `upstream` remote
  (or `origin` if there's no `upstream`).
- `/update <name> pr <url>` applies a PR from any repo, e.g.
  `https://codeberg.org/skyblock_zero/skyblock_zero/pulls/192` or
  `https://github.com/owner/repo/pull/7`.
- `/update <name> unpr <number>` undoes it.
- `/update <name> prs` lists the PRs applied.

The PR is fetched with git (`refs/pull/<n>/head`, which Codeberg/Forgejo,
Gitea and GitHub all provide) and applied as **uncommitted local changes**,
like applying a `.patch` file by hand. That means a plain `/update` keeps it
across pulls. Its diff is taken against the repo's default branch, and the
patch is saved in `.git/mod_update/pr-<n>.patch` so `unpr` can undo it.

Applying is all-or-nothing: if the PR conflicts with the code or your local
changes, nothing is touched. `unpr` refuses if files the PR touched were
edited since.

Once a PR is merged and your branch picks it up, `/update` collides with the
still-applied copy and rolls back (the message lists your applied PRs).
Run `unpr` on it first, then `/update`.

For a fork (like this server's skyblock_zero), add the original repo once
on the host so `pr <number>` finds its PRs:

    git -C data/games/skyblock_zero remote add upstream https://codeberg.org/skyblock_zero/skyblock_zero.git

Git runs in a background shell, so a slow pull doesn't freeze the server.
Restart the server to load updated code.

## Setup

- Requires the `mod_update` privilege (admins get it automatically).
- Must be trusted, since it runs `git` outside the mod sandbox:
  `secure.trusted_mods = mod_update` in minetest.conf.
- The server image needs `git` and `ca-certificates`.
- Only works on mods the server has loaded (found via `core.get_modpath`)
  and on the game the server is running (found via `core.get_game_info`).
  For a mod inside a game, it updates the game's whole repo, same as
  `/update <game_id>`; only one update of that repo runs at a time.
