# Commands

One command, `:Session <subcommand>` (built via
[`lib.nvim.bindings.usercmd.composer`](https://github.com/WKDSteve/lib.nvim), with
`<Tab>` completion — session-name args complete dynamically), plus a
standalone `:LastSession` convenience command.

| Command | Description |
|---|---|
| `:Session save [name]` | Save session (auto-named if omitted; a bare save prefers whatever session is currently loaded/saved this process, see [Session Naming](configuration.md#session-naming)) |
| `:Session save-timestamp` | Save with a `sess-YYYYMMDD-HHMMSS` suffix |
| `:Session load [name]` | Load session (tab-completes saved names); omitted name prefers the current project/branch's own session, else the remembered last-loaded one, else `default_name` |
| `:Session delete <name>` | Delete session + companion metadata |
| `:Session rename <old> <new>` | Rename a session with all that belongs to it (metadata, buffer order, pins, tree, the remembered last-loaded name) — or, when a step fails, nothing of it |
| `:Session list` | List sessions with timestamp and branch |
| `:Session stale` | List saved sessions whose recorded branch no longer exists (read-only) — see [Stale sessions](#stale-sessions) below |
| `:Session delete-stale` | Delete every session `:Session stale` would list, after one confirm for the whole batch |
| `:Session current` | Print the active session name |
| `:Session chip-toggle` | Show/hide the corner chip on demand, to check which session is active without the auto-hide flash |
| `:Session toggle-track [name]` | Toggle `git skip-worktree` on a session file |
| `:Session save-tab [name]` | Save only the current tab's window layout (stored separately from full sessions) |
| `:Session load-tab <name>` | Load a tab session into a new tab, leaving other tabs untouched |
| `:Session save-layout <name>` | Save the current window-split structure only (no buffers/files) |
| `:Session load-layout <name>` | Rebuild a saved window-split layout in the current tab (its other windows are closed; every pane shows the current window's buffer) |
| `:LastSession` | Load the `last` snapshot every exit writes (`save_last`) — the editor exactly as you quit it, any project/branch, no manual save needed; unquoted-CLI-friendly (`nvim +LastSession`). Falls back to a bare `:Session load` while no `last` exists yet |
| `:SessionLoad` | Open a session picker with live preview (Snacks.picker or Telescope) — see [Picker Integration](picker.md) |
| `:Session marks …` | The mark list — an ordered set of files jumped to by number, with pins and defaults; `add`, `remove`, `pin`, `unpin`, `defaults sync\|reset`, `select <n>`, `preview <n>`, `menu [kind]`, `list`, `debug`, `import-harpoon`. Off unless `marks.enable = true`; see [Marks](marks.md) |

`save-tab <name>` and `save-layout <name>` ask before they replace a snapshot of
that name (default: No), unless it is the one the current tab holds (loaded or
saved there). Without a UI nothing is written. `:Session! save-tab <name>` and
`:Session! save-layout <name>` replace it unasked.

Where the file system ignores case (Windows, macOS by default), `Foo` and `foo`
are one session: `delete` and `rename` take the active and the remembered
session along under either spelling, and `rename foo Foo` changes the case.

A name is a file name. On Windows one with a `:` in it is refused by `save`,
`rename`, `save-tab` and `save-layout`: the file system would write it into a
hidden data stream, and no list would show it.

`save` and `rename` also refuse a new name that ends in `.bufs`, `.logviews`,
`.pins` or `.tree`: the metadata of a session `x.pins` is `.x.pins.json`, the
file of the pinned buffers of the session `x`. A session that already has such
a name is loaded, saved, renamed and deleted as before; renaming it to another
name ends the collision.

## Stale sessions

A session saved with `branch_aware`/`project_aware` on records the branch
and `cwd` it was saved from. Over time some of those branches stop
existing — merged and deleted, most often a removed Claude Code worktree
branch — while their session file just sits there forever, since nothing
ever tells you which ones are still good.

`:Session stale` re-checks every such session's recorded branch against
the repository at its recorded `cwd` and lists the ones that no longer
resolve — read-only, same shape as `:Session list`. A session with no
recorded branch (a custom name, or saved with both `*_aware` options off)
is never a candidate; there is nothing to re-check it against. Neither is
the `last` exit snapshot, nor a session whose repository uses the reftable
ref format (only git can list its branches there). A recorded directory
that is gone, or no longer in a repository, counts as stale; one that is only
out of reach (a drive or stick that is not connected, a folder without
permission) does not.

`:Session delete-stale` runs the same check and deletes what it finds,
after **one** confirm for the whole batch (not once per session). Nothing
here runs automatically (e.g. on `VimLeavePre`): a branch that is merely
checked out somewhere else right now, not currently open in this editor,
must never get swept just because it isn't the *cwd*'s current branch —
staleness here specifically means "this branch is gone", not "you are on
a different one right now".

## Keymaps

Keymaps are **disabled by default**. Enable them in your setup:

```lua
require("sessions").setup({
  keymaps = {
    save    = "<leader>ssa",
    load    = "<leader>slo",
    save_ts = "<leader>sst",
    list    = "<leader>sli",
  },
})
```

Or disable individual keymaps:
```lua
keymaps = {
  save = "<leader>ssa",
  load = false,  -- disabled
  -- ...
}
```
