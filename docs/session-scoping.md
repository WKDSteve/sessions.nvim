# Session Scoping

Two lighter-weight alternatives to a full session, for when you don't want
to save/restore your entire workspace.

## Tab-scoped sessions

`:Session save-tab [name]` saves only the *current tab's* window layout —
other tabs are ignored entirely. Stored separately from full sessions,
under `root/.tabs/`, so they never collide with (or show up in) `:Session
list`.

```vim
:Session save-tab feature-review
:Session load-tab feature-review
```

What a session cannot hold (the file tree, casedesk.nvim's reading copies,
blacklisted and deleted files) is closed in this tab only; tree and reading
copies are shown again right after. The other tabs stay as they are.

`:Session load-tab <name>` opens a **new tab** and restores the snapshot
into it, leaving every other open tab untouched — unlike `:Session load`,
which collapses to a single tab. The directory the snapshot was saved in
becomes that of the new tab (`:tcd`); the other tabs keep theirs, and the
active session stays the active one. Quitting in that tab saves as quitting
anywhere else: the exit autosave goes by the directory of the editor, not by
one a tab or window has for itself. This also holds when a plugin that follows the
file (a "rooter") sets such a directory.

A session runs no second file. Vim's `:mksession` would source `<name>x.vim`
beside the session, which for `fo` is the session `fox`; that block is left out,
when saving and when loading. An `x.vim` kept as an extra script is not run
anymore: use the `on_load` hook instead.

Auto-naming, `relative_paths`, and `root_remap` all apply the same way
they do to full sessions, and the `on_save`/`on_load` hooks fire too.
`metadata`, the other sidecars and the remembered last-loaded state do not
(those track the full workspace session, not tab snapshots).

## Window-layout snapshots

`:Session save-layout <name>` captures just the *split structure* of the
current tab — the row/column arrangement and window sizes — not which
files or buffers are open.

```vim
:Session save-layout three-pane
:Session load-layout three-pane
```

`:Session load-layout <name>` rebuilds that split structure in the current
tab: the other windows of the tab are closed first (`:only`), and every new
pane shows the buffer of the current window, the way a manual
`:vsplit`/`:split` would. Useful for reapplying a favorite pane arrangement
to a fresh file, independent of any specific session.

Stored as JSON under `root/layouts/`, separate from both full sessions and
tab sessions.

Sizing is best-effort: resizing one window redistributes space among its
row/col siblings, which can perturb a sibling's size already applied
earlier in the same restore. Two passes are run to correct for that, which
covers the common 2-4 window layouts well; a deeply/asymmetrically nested
split may still come back with proportions slightly off.
