# Features

Neovim can already save a session. What it cannot do is decide *which* one:
`:mksession` writes wherever you point it, and every workflow built on it ends
up as a naming convention held together by hand. This plugin makes the name a
function of where you are.

| Area | Does |
| --- | --- |
| **Naming** | The project root — `.git`, `package.json`, and the rest — plus the current git branch. Switch branches and a different workspace comes back |
| **Lifecycle** | `save`, `load`, `delete` and `rename`, the last two missing from most session plugins, plus autosave on exit and an `autoload = "ask"` prompt on start |
| **Clean saves** | Blacklisted buffer types, filetypes and path prefixes are wiped before `:mksession` — no quickfix noise, no temp files in tomorrow's session. Only buffers the session file would record are touched: listed ones (loaded or not — a never-visited `badd` entry has its filetype inferred from the file name), or ones a split window shows; a plugin's floating scratch buffer (a toast, a HUD) is left alone |
| **Portability** | `relative_paths` re-anchors a session wherever it is loaded, and `root_remap` translates absolute prefixes across machines and operating systems |
| **Scoping** | `save-tab` / `load-tab` for one tab's windows, and `save-layout` / `load-layout` to rebuild a split arrangement in the current tab |
| **Metadata** | A companion `.json` recording the save timestamp, branch and buffer list, for a picker or a statusline to read without sourcing anything |
| **Sync** | `:Session toggle-track` flips `git skip-worktree` on a session file, so named sessions travel through your config repo without committing transient state |

Two details that exist because the obvious implementation gets them wrong:
modified buffers are **hidden rather than discarded** before a load, so the
session's own `only` / `tabonly` never triggers E445; and NvChad tabufline's
`vim.t.bufs` ordering — which `:mksession` cannot carry — is persisted in a
sidecar and reapplied, a no-op if you do not use such a tabline.

Branch- and project-aware session management built on Neovim's own
`:mksession`/`:source`, via a single `:Session <subcommand>` command.

## Branch- and project-aware naming

Auto-resolves a session name from the current project root (nearest
`.git`, `package.json`, `Makefile`, `Cargo.toml`, `go.mod`, ...) and git
branch when no explicit name is given to `:Session save`, e.g.
`myapp_feature-login`. Loading with an omitted name prefers that project's
own session when it exists, else the remembered last-loaded one (see
[Session Naming](configuration.md#session-naming)).

- **Module:** `lua/sessions/init.lua`, `lua/sessions/git.lua`
- **Config:** `opts.branch_aware` (default `true`), `opts.project_aware`
  (default `true`), `opts.project_markers`

## Save, load, delete, rename, list

The core lifecycle around `:mksession`/`:source`, wrapped with name
resolution and metadata.

- **Module:** `lua/sessions/init.lua` (`save`, `load`, `delete`, `rename`,
  `list`, `current`)
- **Usercmds:** `:Session save [name]`, `:Session save-timestamp`,
  `:Session load [name]`, `:Session delete <name>`,
  `:Session rename <old> <new>`, `:Session list`, `:Session current`
- **Keymaps:** `save`, `load`, `save_ts`, `list`, `current`, `chip_toggle`,
  `picker` (`:SessionLoad`), `toggle_track`, `save_tab`, `load_tab`,
  `save_layout`, `load_layout`. All disabled by default. `load_tab`,
  `save_layout` and `load_layout` need a name, which a key cannot pass: their
  key only shows the command help.

  Extended 2026-08-24, closing the flag/option audit's entry about `current`
  and the picker having no keymap. The list had been a hardcoded four while
  the command grew to twelve subcommands. `delete` and `rename` stay out, and
  the reason is sharper than the audit's guess of "destructive/rare": both
  require a name argument, and a keymap is a bare keypress with nothing to
  pass. Configuring one reports that specifically instead of "unknown key",
  since it is a real subcommand rather than a typo.

## Clean save

Blacklisted buffer types (`quickfix`, `nofile`, `prompt`), filetypes
(`gitcommit`, `gitrebase`), and path prefixes (`/tmp/` and `/private/tmp/`,
on Windows `%TEMP%` instead) are wiped from the buffer list before
`:mksession` runs, so a saved session doesn't reload quickfix noise or
scratch/temp buffers (a file with unsaved changes stays and is recorded,
except in the save of an exit). A listed buffer is wiped whether or not it is loaded:
the `badd` entries a session load leaves unvisited are still recorded by
the next save, so a path blacklisted after the fact drops out on that save
rather than being carried along. Only what the session file would record
is touched: listed buffers, and ones a split window shows; an unlisted
scratch buffer in a floating window (a toast, a HUD) is left alone. A
sidebar (nvim-tree, neo-tree, etc. — `buftype=nofile` by default) still
open in a split is closed along with its buffer, rather than left behind
showing some unrelated real buffer; only when it is the tab's one
remaining window (closing it isn't possible) does it get redirected onto
another real buffer instead. A window that was pinned to the sidebar's
buffer (`winfixbuf`) loses the pin then: it is an ordinary window from there
on.

- **Config:** `opts.blacklist.{buftypes,filetypes,paths}`

## Stale-file cleanup

A buffer whose backing file was deleted or moved outside Neovim is wiped
the same way a blacklisted one is: before `:mksession` on save, so a
session is never written pointing at a file that is already gone, and
again right after `:source` on load, so a session that outlived a
since-deleted file does not resurrect it as a blank `[New]` buffer sitting
in the layout under its old name. A modified buffer is left alone even
when its file is missing, so unsaved content is never thrown away. `save`,
`load`, `load_tab` and autoload report the paths they dropped (`save_tab`
drops them from its own tab only, without saying) as an extra return value, surfaced
by the usercmds/autoload notify calls as `dropped (file no longer
exists): ...`.

- **Module:** `lua/sessions/core.lua` (`wipe_stale`)
- **API:** `S.save`/`S.load` third/fourth return value (see [api.md](api.md))

## Rich notify title

Every `:Session`/autoload notify call carries `opts.title = "Sessions"`. A
rich `vim.notify` backend that keys its own icon/colour off a title --
ui.nvim's `ui.notify`, nvim-notify, noice, snacks -- renders one when
installed and enabled; the plain `:messages` echo that is the fallback
when none of those are set up just ignores the `opts` table it does not
recognize, so nothing regresses either way.

- **Module:** `lua/sessions/bindings/usercmds/init.lua`,
  `lua/sessions/bindings/autocmds/init.lua`
- **Config:** `opts.notify_title` (default `true`; `false` calls
  `vim.notify` exactly as before)
- **To actually see it:** the title is inert until something intercepts
  `vim.notify` and renders it. ui.nvim ships exactly that: `require("ui").setup({ notify = true })`
  (or `:UI notify on`) turns every `vim.notify` call, this plugin's
  included, into a coloured corner toast titled from `opts.title`, with a
  scrollable history (`:UI notify history`). nvim-notify, noice.nvim and
  snacks.nvim's notifier all read the same `opts.title` field if you use
  one of those instead.

## E445 fix on load

Modified buffers are hidden rather than discarded before loading a new
session, so the session file's internal `only`/`tabonly` commands never hit
Neovim's `E445: Other window contains changes` error.

- **Module:** `lua/sessions/core.lua`

## Metadata companion file

A hidden `.{name}.json` written alongside each session's `.vim` file with
the save timestamp, `cwd`, git branch, and buffer list — used by
`:Session list` and the picker preview, and readable directly via the
public API.

- **Module:** `lua/sessions/meta.lua`
- **Config:** `opts.metadata` (default `true`)
- **API:** `require("sessions").metadata(name)`

## Tabline buffer order (`vim.t.bufs`)

NvChad's tabufline — and any tabline that renders from an ordered
`vim.t.bufs` list of buffer numbers — keeps the bar's left-to-right order
in that tab-local variable. `:mksession` serializes buffers, windows and
tabpages, but never a tab-local variable, so a manual "move tab
left/right" reordering is lost the moment a session is loaded.

sessions.nvim captures each tabpage's `vim.t.bufs` (as buffer names) into a
hidden `.{name}.bufs.json` sidecar on save and reapplies it right after
`:source`. A buffer open in a tab but missing from the saved order is kept
(appended); a saved name with no live buffer is dropped. It is a complete
no-op — and writes no sidecar — when nothing maintains a `vim.t.bufs`
list, so a non-tabufline setup pays nothing.

- **Module:** `lua/sessions/buforder.lua`
- **Config:** `opts.restore_buffer_order` (default `true`)

## Tab-pin persistence (`vim.t.ui_pinned`)

`ui.nvim`'s tabline lets a buffer be pinned per tab (`vim.t.ui_pinned`), but
that module explicitly does not persist the pin state itself — a restart
loses every pin.

sessions.nvim captures each tabpage's pinned-buffer paths (via `ui.nvim`'s
`ui.bindings.keymaps.tabufline.state.pinned_bufs_for_tab`) into a hidden
`.{name}.pins.json` sidecar on save and reapplies it right after `:source`,
same shape as the buffer-order sidecar above — a saved path with no live
buffer in that tab is dropped. Restored right after buffer order, since pin
restore needs that restore's final, stable bufnr mapping for the tab. A
complete no-op without `ui.nvim` installed: nothing is read or written, and a
sidecar from an earlier save stays for when it is back.

- **Module:** `lua/sessions/pins.lua`
- **Config:** `opts.restore_pinned_buffers` (default `true`)

## The file tree comes back with a session

`:mksession` cannot carry a tree window: its buffer is `nofile`, and the
[clean save](#clean-save) closes it before the session is written. A restored
session therefore came back without the tree, or with a tree at the working
directory and every folder closed.

With the own tree of [filetree.nvim](https://github.com/WKDSteve/filetree.nvim)
(`adapter = "native"`, the one with views) sessions.nvim saves what the tree
showed to a hidden `.{name}.tree.json` next to the session file and puts it
back after the load. Each tab with a tree gets its own back, and the active tab
stays active (a tab snapshot keeps the one tree of its tab):

| Saved | Restored |
| --- | --- |
| the root folder | the tree opens there (a root that is gone is skipped, the tree still opens) |
| the open folders of the files | opened again (the ones that still exist) |
| the view on screen (`files`, `buffers`, `git`, a view another plugin registered) | shown again; a view that no longer exists is left out, the files stay |
| per view of other sources (`buffers`, `git`, the tests ...): the nodes that are open, section heads among them | set again, also for a view that is not on screen: it takes them over when it is shown |

The open nodes of the other views need a filetree.nvim that has
`get_open_nodes` / `set_open_nodes` on its adapter; with an older one the
field is left out of the sidecar and those views come back as the tree draws
them.

With a filetree.nvim that also has `knows_open_nodes`, the tree tells a view
nothing is known of (never shown, nothing set) from one where everything was
closed by hand: the first is left out, the second is saved as an empty list
and comes back closed, on screen or not. Such a tree also keeps what the
session names for a view nobody registered yet, for the plugin that is set up
after the load, and a save before that plugin came keeps those nodes in the
session.

A filetree.nvim without `knows_open_nodes` answers an empty list in both
cases. There a view with nothing open is only saved when it is the one on
screen (closing everything in a view nobody touched would be wrong), and a
view whose plugin is not set up yet at the time of the load is refused by the
tree and comes back as it is drawn.

A save in the middle of work closes the tree as well (it is one of the `nofile`
buffers the clean save wipes); sessions.nvim shows it again at once, as it was.
Only the save on the way out leaves it closed. Two saves follow each other
there, the autosave of the workspace and the snapshot `last`; both carry the
tree as it was when the editor was quit, so `:LastSession` brings it back too.

A tree that is closed at the time of the save writes no sidecar, and removes
the one of an earlier save: the next load leaves the tree alone. The window
that had the focus keeps it. Saving never loads filetree.nvim; loading does,
and only for a session that has the sidecar. The sidecar is checked field by
field before anything reaches the tree.

One place per session: filetree.nvim has a `session` feature of its own (off by
default) that keeps root and open folders per **project** and knows nothing of
the view. Before sessions.nvim restores a tree it tells that feature to step
back (`skip_restore()`), so the named session wins and both may be on. A
filetree.nvim without `skip_restore` cannot be told: with such a version leave
its `session` feature off, or the two restore over each other.

- **Module:** `lua/sessions/treeview.lua`
- **Config:** `opts.restore_tree` (default `true`)
- **Dependency:** filetree.nvim on its own tree (soft: a no-op without it, and with another tree plugin behind it)

## casedesk.nvim's reading copies come back

A reading copy of a log (`:Log view`) is a scratch buffer, which `:mksession`
cannot write and the clean save closes. Before that wipe sessions.nvim notes
every copy shown in a split (hidden copies, closed with `q`, and floating ones
are not "open"): the log, the time column (`tz`), the time range and the filter
stack, written as casedesk names them with `view.session_state` (a casedesk.nvim
without `OpenOpts.filter` opens the copy unfiltered). A load opens them again, after the
tree, each in the split casedesk opens them in; a `:Session save` in the middle
of work brings back what it closed. The window that had the focus keeps it, and
so does a reading copy that had it.

A log that is gone is skipped silently. Without casedesk.nvim (its `:Log`
command, or a version without `view.session_state`) nothing is written and
nothing is opened. Full sessions only, not tab snapshots; a merged view
(`:Case log merge`) has no single file and is not noted. The sidecar is checked
before anything reaches casedesk.

- **Module:** `lua/sessions/logviews.lua`, sidecar `.{name}.logviews.json`
- **Config:** `opts.restore_logviews` (default `true`)
- **Dependency:** casedesk.nvim (soft)

## A sign in the tree on pinned files

A default or a pin of the [marks](#marks) carries a sign in the first cell of
its line in the tree, so the files you always come back to stand out where
all files are listed. The sign follows `:Session marks pin` and `unpin` at
once.

sessions.nvim registers the decorator `pin` at `lib.nvim.tree.registry`; a tree
that reads the registry draws it (today the own tree of filetree.nvim). The
tree asks for the sign while it draws a line, so the answer is a table lookup:
the pins file is read when a tree starts to show signs and again when a pin is
written, never per line. Without `marks.enable` there are no pins and no signs.

- **Module:** `lua/sessions/integrations/tree.lua`
- **Config:** `opts.tree` (default `true`; `{ sign = "<one cell>" }` for another sign than `*`, `false` registers nothing)
- **Dependency:** `lib.nvim.tree.registry` and a tree that reads it (soft: without them nothing is registered or drawn)

## Autoload / autosave

Opt-in (`autoload` is `false` by default): a plain `nvim` start restores
nothing, in any directory. A session comes back only when you ask
(`:LastSession`, `:Session load`, `:SessionLoad`). With `autoload = true` (or
`"ask"`) a start without arguments loads the contextual session instead; it saves on
`VimLeavePre` either way. Autosave's target follows
`opts.autosave_name`: `true` (the default) auto-resolves branch/project-
aware just like a bare `:Session save`, so leaving one project doesn't
clobber another's autosave in a shared fixed slot; a string pins it to that
one name regardless of project.

A Neovim started for a file (`nvim README`, `nvim -t <tag>`, `nvim -q <errors>`)
or with text from stdin (`cmd | nvim -`) is a look at that, not the workspace:
`autoload` loads nothing into it, and its exit does not overwrite an existing
session, unless you loaded or saved that session in it. Without one yet, it is written; `nvim .` and a bare
`nvim` save as always. The `last` snapshot has the file either way.

- **Module:** `lua/sessions/bindings/autocmds/init.lua`
- **Config:** `opts.autoload` (default `false`; `"ask"` shows a floating
  y/n confirmation before loading instead of loading silently),
  `opts.autosave` (default `true`), `opts.autosave_name` (default `true`;
  a string pins it to a fixed name, `false` disables autosave),
  `opts.save_last` (default `true`; additionally snapshots the exiting
  session as `default_name` — what `:LastSession` loads — even with
  `autosave = false`)

## Remembered last-loaded session

The name of the session most recently loaded or saved (with or without a
name, autosave included) is persisted in
`root/.state.json`, surviving restarts. A bare `:Session load` (no name)
and autoload check this only *after* the current project's own
auto-resolved session (see docs/configuration.md's "Session Naming"): the
remembered pointer is one value shared by every project, so it wins only
when project/branch-aware naming is off or the current project has no
saved session of its own yet. Falls back to `opts.default_name` if neither
resolves to a file that exists.

- **Module:** `lua/sessions/init.lua`, `lua/sessions/core.lua` (resolution),
  `lua/sessions/state.lua` (persistence)
- **Config:** `opts.default_name` (default `"last"`)

## Lifecycle commands: delete / rename / toggle-track

Session management commands most `:mksession` wrappers don't provide.
`toggle-track` flips git `skip-worktree` on a session file, so named
sessions can be committed to a dotfiles/config repo for cross-machine sync
without the machine-local `last.vim` being committed too.

- **Usercmds:** `:Session delete <name>`, `:Session rename <old> <new>`,
  `:Session toggle-track [name]`

## Portability: `relative_paths` / `root_remap`

`relative_paths` rewrites the save-time `cwd` in the `.vim` file to a
portable placeholder, re-anchored to whatever `cwd` is at load time.
`root_remap` applies old-root → new-root path-prefix substitutions on load
only, on a temporary copy — the stored session file is never mutated by
loading, so it keeps working across every machine in the remap set.

- **Config:** `opts.relative_paths` (default `false`), `opts.root_remap`
  (default `{}`)

## Tab-scoped sessions

Saves/restores only the current tab's window layout, stored separately
under `root/.tabs/` so it never collides with full sessions in
`:Session list`. Loading opens a new tab and restores into it, leaving
other tabs untouched — unlike `:Session load`, which collapses to a single
tab.

- **Usercmds:** `:Session save-tab [name]`, `:Session load-tab <name>`

## Window-layout snapshots

Captures just the split structure (row/column arrangement, window sizes)
of the current tab, not which buffers are open — for reapplying a favorite
pane layout. Loading closes the tab's other windows, and every pane shows the
current window's buffer. Stored as JSON under `root/layouts/`.

- **Usercmds:** `:Session save-layout <name>`, `:Session load-layout <name>`

## Marks

An ordered list of files jumped to by number — `:Session marks select 3`,
or `<leader>3` once `marks.select_key` is set (and `keymaps` is a table) — with the cursor position
remembered per file. Three kinds of entry: marks (the live list), defaults
(`marks.defaults` in the config, `$REPOS_DIR`/`$HOME`/`$NVIM_HOME`-relative
so one config serves every machine) and pins (runtime defaults, stored on
this machine only). Defaults and pins are seeded once and come back on
`defaults sync`; a mark you delete stays deleted. One list for everything by
default (`scope = "global"`), or one per project and branch. An editable
float (reorder, delete, paste); its own promptless list+preview UI (`kit`,
built on `ui.nvim`, no picker plugin needed — see [marks.md](marks.md)); its
preview scrolls (`<C-f>`/`<C-p>`), can be entered (`<Tab>`) to copy from, and
`<CR>` there opens the file at the cursor line; plus
snacks/telescope/fzf pickers, all with shortened labels and a preview; a
read-only standalone preview; and a one-time import of a harpoon v2 list.
Concept and import inspired by [ThePrimeagen's harpoon.nvim](https://github.com/ThePrimeagen/harpoon).
Off by default.

- **Module:** `lua/sessions/marks/` (`init.lua` store and operations,
  `menu.lua`, `preview.lua`)
- **Usercmds:** `:Session marks …` — see [marks.md](marks.md)
- **Keymaps:** `marks_menu`, `marks_edit`, `marks_add`, `marks_add_front`,
  `marks_pin`, `marks_remove`, `marks_sync`, `marks_debug`, plus the
  `select_key`/`preview_key` templates for 1–9
- **Config:** `opts.marks` (default `enable = false`)

## Statusline component

A ready-made string for lualine/heirline: active session name plus a dirty
marker when the window/buffer layout has changed since the last save/load.

- **Module:** `lua/sessions/statusline.lua` (`component`)
- **API:** `require("sessions.statusline").component(opts?)`

## Session picker

`:SessionLoad` opens a session list with live preview (buffer list, save
timestamp, branch, cwd) and multi-select delete, backed by Snacks.picker if
available, else Telescope — neither is a hard dependency, and every other
`:Session` command works without either installed.

- **Module:** `lua/sessions/picker.lua`
- **Usercmds:** `:SessionLoad`
- **API:** `require("sessions").pick()`

## `:LastSession`

Loads the `default_name` ("last") session, which **every exit rewrites**
(`opts.save_last`, default `true`): the editor exactly as you quit it —
whatever project or branch it was, whether or not you ever saved, and
independent of `autosave`/`autosave_name` (those only decide where the
*workspace* session goes). `nvim +LastSession` works from the CLI without
the quoting `:Session load` needs for its two-word form.

The snapshot never becomes the "current" session and leaves the remembered
last-loaded pointer alone, so a bare `:Session save`/`:Session load` keep
resolving by project/branch. Loading `last` (what `:LastSession` does) in a
project/branch-aware setup does not turn it into the workspace either: a bare
`:Session save` and the autosave on exit still go to the project's own
session. `last` is also never offered by `:Session stale` / `delete-stale`. It is skipped when no real file buffer is open
(an empty `nvim`, a bare directory listing (`nvim .`) or a lone commit message must not erase the last real
session), and so is an autosave that would land on `last` (outside any project
the auto-resolved name is `default_name`). For the same reason an empty exit
never overwrites an existing session through the autosave: an empty `nvim` in a
project leaves that project's session as it was. With no `last` yet — fresh install — or `save_last = false`,
`:LastSession` resolves like a bare `:Session load`.

- **Usercmds:** `:LastSession`
- **Config:** `opts.save_last` (default `true`)

## `:checkhealth sessions`

Reports Neovim version compatibility, optional dependency status, active
configuration, session root accessibility, session count, and command
registration.

- **Module:** `lua/sessions/health.lua`
