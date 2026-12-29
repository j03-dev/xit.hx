# xit.hx

A Helix-native Git UI written in Steel Scheme.

## Screenshot

![xit.hx Git UI](https://github.com/user-attachments/assets/654ef3d3-1dcb-462e-a1a5-357500bfe8c8)

## Install

Requires Helix with Steel scripting support and Forge, `git`, `bash`, `python3`,
and a C compiler (`cc`, or set `CC=gcc` / `CC=clang`).

```bash
git clone https://github.com/j03-dev/xit.hx.git
cd xit.hx
forge install .
./install.sh
```

`forge install .` installs the Steel plugin. `install.sh` synchronizes
`xit.scm`, `xit-core.scm`, and the focused UI modules in `xit/` into your Steel
cogs, installs `notify.hx`, the `xit` query and language registration, and builds
the grammar. You only require `xit.scm`; the core and UI modules are loaded from
the cog automatically. It does not edit Helix source. Restart Helix after
installing.

## Helix config

This is the only config needed in `~/.config/helix/init.scm`:

```scheme
(require "xit/xit.scm")

(keymap (global)
  (normal
    (space
      (g ":Git")))))
```

`space g` opens the Git status buffer. If you do not want a shortcut, only keep
the `require` line and run `:Git` manually.

All other keys are native Helix or xit buffer keymaps installed automatically.
File paths containing spaces, Unicode characters, or glob-like characters are
handled literally, so no manual quoting is needed.

## Use

| Action | Key |
|---|---|
| Open Git status | `space g` or `:Git` |
| Stage file / section / selection | `s` |
| Unstage file / section / selection | `u` |
| Open commit editor | `c` |
| Commit | type message above the scissors separator, then `:w` (the staged diff below it is display-only) |
| Abort commit | `q` (Esc stays native and never aborts) |
| Discard changes / selection | `D` |
| View diff in `*git-diff*` | `:git-diff` (or `:Git diff`); selected files via `:git-diff-selection` |
| Fold / unfold a file's diff inline | `tab` |
| Open conflict resolver for an unmerged file | `ret` |
| Open file | `o` |
| Open branch manager | `B` or `:Git branches` |
| Open full branch graph | `:Git graph` |
| Reword selected commit title and body | `R` on a commit in `*git*` or `*git-graph*` |
| Create a lightweight tag on selected commit | `T` on a commit row in `*git*` or `*git-graph*` |
| Refresh status | `r` (the only refresh that notifies) |
| Close xit buffer | `q` |
| Show all keys | `?` |

The public commands are `:Git` (including its `diff`, `branches`, and `graph`
subcommands), `:git-diff`, and `:git-diff-selection`. Buffer keymaps call the
internal `:xit-ui-action` dispatcher; the individual UI handlers are not
provided as separate commands.

The status buffer refreshes automatically and silently when a file in the repo
is saved or when Helix regains focus. Press `r` for a manual refresh with a
notification.

For selection staging, use normal Helix selection (`v`, `V`, `C-j`, multiple
cursors) over file lines, then press `s`, `u`, or `D` to stage, unstage, or
discard those files. To view a combined diff of a selection, use
`:git-diff-selection`. A folded file shows `>` before its name; press `tab` to
unfold it into `v` and show its diff directly underneath. Press `ret` on an
unmerged/conflicted file to open the conflict resolver (Enter does not fold
diffs). The `d` key is intentionally unbound; diffs stay accessible via
commands and inline folds.

More keys in `*git*`: `C` amend commit, `S` / `U` stage or unstage all,
`P` / `p` push or pull. On first push, or when a branch
still points at the upstream of the branch it was created from, xit uses
`git push --set-upstream --tags origin <branch>` when `origin` exists. Pushing
also publishes all local tags with `--tags`. Closing with
`q`, committing (or aborting), pulling and pushing reload all open Helix files
from disk.

During a merge, `*git*` shows `Merging: <branch> (N unresolved)`. Press `tab` on
an unmerged file to toggle its inline conflict diff; press `ret` (or `:git-diff`)
to open the block resolver. Pressing `s` on an unmerged file also opens the
resolver instead of staging raw conflict markers.

In `*git-diff*`, each conflict uses familiar markers with real names:

```text
shared top
context line
<<<< HEAD
block one current
  =======
block one incoming
>>>> test/merge-conflict-incoming
context line
shared bottom
```

A couple of lines around each block are shown for context; the rest of the file
is not. Only the markers are colored: both `<<<< HEAD` and `>>>> <branch>` are
red, and `=======` is orange. The conflict text stays at normal foreground. The
separator is indented here only to keep patch checks happy.

Put the cursor between `<<<< HEAD` and `=======` and press `s` to accept the
current branch, or between `=======` and `>>>> incoming` to accept the incoming
branch. Press `V`, move over the block, and press `s` to accept both. The chosen
result appears immediately and the view jumps to the next unresolved block.
`n`/`p` move through all blocks, including resolved ones. On a resolved block,
press `u` to reopen it and choose again. Press `S` to write and stage the file.

Back in `*git*`, `M` continues the merge and `X` aborts it. Press `v` in
`*git-diff*` to toggle a real Helix vertical split with old on the left and new
on the right; press `v` again to return to one buffer.

The `Head:` line shows the current branch, upstream, ahead/behind counts and
whether it needs a push or pull. The `Commit Graph` section shows the history
of the current branch (`HEAD`), in topo order like lazygit, with other local
branches, tags and remote refs shown only as decorations when they point to
those commits. Press `R` on a commit row in this section or in `*git-graph*` to open
its complete message in `*git-commit*`. Edit long title lines with normal
Helix movement and add or change body lines as needed; `:w` saves and `q`
cancels. Commit rows are `hash author graph subject`; hash and author are padded
so the graph starts in one column, while the graph itself is not padded so the
message stays immediately after it. Every commit node is `o`.
Lazygit-style pipe cells join merge rails instead of leaving broken spans such
as `o ─╮`:

```text
2b2da3c FITAHIANA Nomeni... o─╮ merge side
6d314d9 FITAHIANA Nomeni... │ o side1
a3b16c2 A                   │ o base
45c916a Very Long Author... o side
```

Authors longer than 19 characters are shortened to 16 characters plus `...`,
so `FITAHIANA Nomeniavo Joe` appears as `FITAHIANA Nomeni...`. Each lane is
drawn with two characters per cell, so a curved `╮` / `╯` is connected by a
`─` bridge in the same graph prefix. Non-breaking spaces keep
author/graph and graph/message visibly separated while the author stays inside
its own highlight capture. The merge subject names the branch that was merged
in, local tag names appear directly before the commit message as
`<tag> <message>` and are highlighted in a distinct color with bold text, and
the `← branch` decoration identifies the branch it landed on. The branch
decoration uses the diff color. Tree-sitter gives hashes, authors, graph glyphs,
commit messages, tags and branch names separate highlight captures, so each
uses a different color from the active Helix theme.

Press `T` on a commit row in the Commit Graph section of `*git*` or in
`*git-graph*` to enter a lightweight tag name for that commit. The tag is
created locally and open views refresh; it is not pushed automatically. Press
`P` in `*git*` or `*git-branches*` (or run `:Git push`) to push the checked-out
branch and all local tags (`git push --tags ...`). On an unmerged file row, `T`
still resolves the conflict using the incoming version.

Unfolding a file's inline diff does not break the surrounding section: later
files keep their modified/added/deleted colors, and the `M` status letter keeps
its diff color too. Very long single lines can exhaust Helix's highlighting
budget, so diff preview lines are shortened to 200 characters in the commit
editor and status buffer. The staged diff sent to Git and the full diff in
`*git-diff*` are never shortened.

### Branch manager

`*git-branches*` lists local branches only. Rows show their upstream and
ahead/behind counts: `↑N` commits to upload and `↓N` commits to download, with
`need push` / `need pull` status when applicable. Opening the manager or
pressing `r` fetches and prunes remote refs in the background, then refreshes
the counts and all open xit buffers; opening the manager does this quietly,
while an explicit `r` reports its result. Fetching never pulls or changes the
working tree. If fetching fails (for example, while offline), cached upstream
refs remain available and the manager stays usable.

`P` pushes and `p` pulls the checked-out branch (`HEAD`), regardless of which
row is under the cursor. Pushing also publishes local tags with `--tags`. Check
out the branch you want to sync before using either key. Successful push/pull
refreshes the counts; fetching never pulls automatically.

Press `c` to open a source prompt listing the checked-out branch, cached remote
branches, and local tags. Start typing to filter the suggestions automatically;
use `tab`/`shift-tab`, the arrow keys, or `C-n`/`C-p` to move. Press `enter` on a
matching local branch to enter a name for a new branch from it. Press `enter` on
a remote ref to switch to its local tracking branch, creating it if needed,
without another prompt. Press `enter` on a tag to check it out directly on a
detached HEAD. If the typed query matches no source, `enter` creates and
switches to a branch with that name from the checked-out branch, even when
remote branches or tags are present in the list. When there are no remote
branches or tags to list, `c` opens the branch-name prompt directly instead of
the picker. Press `esc` or `C-c` to cancel; `C-u` clears the filter. The source
list uses cached remote refs and local tags, so no additional network request is
needed and the workflow remains available offline.

| Action | Key |
|---|---|
| Check out branch | `ret` |
| Diff current branch against selected (`current...selected`) | `tab` |
| Create from a branch, or check out a remote branch or tag | `c` |
| Delete selected branch | `D` |
| Rename selected local branch | `R` |
| Merge selected branch into current branch | `M` |
| Pull branch / push branch and local tags | `p` / `P` |
| Fetch and refresh / close / help | `r` / `q` / `?` |

Delete and discard require typed confirmation before they run. Branch deletion
uses `git branch -D`; deleting the current branch is still refused. Merging uses
`git merge --no-ff --no-edit -m "Merge branch '<branch>'"`, so even a
fast-forward merge creates a merge commit with that message and the branch
stays visible in the graph. Press `R` on a local branch to open a rename input
prefilled with its current name; the instruction to enter a new name appears in
the window title. The full graph in `*git-graph*` can be refreshed with `r`,
closed with `q`, and create a tag with `T`. Rewording `HEAD` amends it; older
commits are rebased only
when they are linear ancestors of the checked-out branch. Merge commits and
commits from another branch are refused.

## Highlighting

Applied automatically:

- `*git*`, `*git-branches*`, `*git-graph*` → `xit` (hashes, authors, graph glyphs, branches, sections, status entries)
- `*git-commit*` → `git-commit`
- `*git-diff*` → `diff`

## Verify

```bash
./tests/run.sh
hx --health xit
```

The regression suite uses isolated temporary Git repositories and a local bare
remote. In the Helix health output, you should see `Tree-sitter parser: ✓` and
`Highlight queries: ✓`.

## Update

```bash
cd xit.hx
git pull
./install.sh
```

Restart Helix after updating.

## If something is wrong

- `:Git` missing: check `(require "xit/xit.scm")` in `init.scm`.
- No highlighting: run `./install.sh` and restart Helix.
- `#false` in the status line: your cog is old; run `./install.sh`.
