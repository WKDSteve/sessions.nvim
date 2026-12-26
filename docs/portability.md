# Cross-device Portability

`:mksession` already writes buffer paths relative to `cwd` when possible
(with `curdir` in `sessionoptions`, the default), but the embedded `cd`
line and any paths outside `cwd` stay absolute to the machine that saved
them. Two options close that gap for sessions synced across machines/OSes
(e.g. via `:Session toggle-track` — see [Git Integration](git-integration.md)).

## `relative_paths`

```lua
require("sessions").setup({
  relative_paths = true,
})
```

On save, every occurrence of the save-time `cwd` in the `.vim` file is
replaced with a portable placeholder. On load, the placeholder is
re-anchored to *whatever the current `cwd` is* — so load a portable
session from within the project directory you want it to apply to.

The replacement only matches at a real path boundary: `cwd` is a hit only
where the next character cannot continue a file name (anything but letters,
digits and `_ - . ~`), and only where it does not sit in the middle of a
longer path (`/srv/home/me` does not contain the root `/home/me`; a root
right behind `scheme://`, as in `oil:///home/me`, still counts) — never
mid-name. A sibling directory that merely starts with the same text
as `cwd` (`~/repos/ui.nvim` is a text prefix of `~/repos/ui.nvim-backup`)
keeps its own path untouched.

The stored `.vim` file itself is rewritten at save time (so it's what gets
synced/committed); loading never mutates it.

## `root_remap`

```lua
require("sessions").setup({
  root_remap = {
    ["/srv/projects"] = "D:/projects", -- Linux session, loaded on Windows
    ["~/work"] = "D:/work",            -- below a home directory: written with ~
  },
})
```

A table of old-root → new-root path prefixes, applied on load only. Useful
when `relative_paths` isn't enabled (or doesn't cover a path outside
`cwd`) and you know the exact prefix substitution needed between machines.
Same boundary rule as `relative_paths` above: a path merely starting with
`old-root`'s text but not actually inside it is left alone.

A key below the home directory of another machine only matches when it is
written with `~` (`["~/work"] = "D:/work"`, not `["C:/Users/alice/work"]`):
`:mksession` stores a path below the saving machine's home as `~/...`, and
only the loading machine's own home is known here to translate between the
two spellings.

A new root may hold an environment variable (`["/srv/projects"] = "$REPOS"`);
it is put in once, when the session is loaded. An old root is plain text: a
folder that is really called `$NAME` is written as it is.

Rewriting happens on a temporary copy that is sourced instead of the
original file — the stored session stays untouched, so it keeps working
for every machine in your `root_remap` set, not just the last one that
loaded it.

## Sidecars of other plugins

A plugin that keeps its own file beside the session (terminal.nvim's
`.<name>.terminals.json`, for example) can follow both options: the
`SessionsSavePost` / `SessionsLoadPost` events carry `root` (only with
`relative_paths`: the save-time `cwd`, or the `cwd` a load re-anchored to)
and `root_remap` (a copy, only when configured) in `ev.data`. Store paths
below `root` relative to it on save, resolve them against `root` on load,
and translate the remaining absolute ones through `root_remap`.
`lib.nvim.fs.portable` does both on a string.
