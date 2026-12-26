# Statusline

`require("sessions.statusline").component(opts?)` returns a ready-made string:
the active session name, with a dirty marker appended when the window and
buffer layout has changed since the last save or load — that is, what the next
autosave would capture. It returns `""` when no session is active.

It is a plain Lua string with no hard dependency on any statusline plugin, and
it is safe to call unconditionally on every redraw.

## Options

```lua
---@class Sessions.StatuslineOpts
---@field icon?       string  Prefix before the session name (default "")
---@field dirty_icon? string  Suffix when the layout changed since the last save (default " *")
---@field empty?      string  Returned when no session is active (default "")
```

## Wiring it up

### lualine

```lua
require("lualine").setup({
  sections = {
    lualine_c = {
      function() return require("sessions.statusline").component() end,
    },
  },
})
```

### heirline

```lua
{ provider = function() return require("sessions.statusline").component({ icon = " " }) end }
```

### The native statusline

```vim
set statusline+=%{v:lua.require('sessions.statusline').component()}
```

## What "dirty" means here

The marker is not about unsaved *buffers* — Neovim already tells you about
those. It is about the **session** being out of date: a buffer added or
deleted, a window or tab opened or closed, since the session was last written.

Structural autocommands registered in `sessions.bindings.autocmds` set the flag
through `sessions.core.mark_dirty()`, and it is cleared on the next save or
load. So the marker answers one question: has the layout changed since the session
was written? Those autocommands exist only with `autosave` on: with
`autosave = false` the marker never appears.

There is deliberately no timer and no polling. The flag changes when the
structure changes, and a statusline redraw only reads a boolean.

## Why it is cheap

`component()` is a hotpath — a statusline plugin calls it on every redraw,
potentially many times a second while you type or move the cursor.

The merged options table is memoized per distinct `opts` table rather than
being rebuilt on every call: pass the same table on every redraw (keep it in a
local) and the merge happens once. The cache is weak-keyed, so an entry
disappears as soon as the caller's own table is collected — passing a fresh
table literal on every redraw, as the heirline example above does, still works,
it just gives up the memoization.

Everything else the component does is two table lookups: the current session
name and the dirty flag, both already in memory.

## Corner chip (replaces the notify while active)

`component()` above is a *pull*-style integration: your statusline plugin
calls it on every redraw. `:Session save`/`load`/autoload also *push* a
one-shot `vim.notify` toast — easy to miss, and gone (and forgotten) five
seconds later.

`chip` adds a third option, **on by default**: a small editor-corner
indicator (built on [ui.kit](https://github.com/WKDSteve/ui.nvim)'s
`ui.kit.chip`). By default it shows folder and branch (see "Chip text" below;
`text = "classic_text"` shows the same text as `component()`). It appears at
startup, on `:Session save` / `load`, `:LastSession` and autoload, then auto-hides itself again after
`cfg.chip.timeout_ms` (3
seconds by default) — a brief status flash, like a toast, rather than a
standing indicator. Set `timeout_ms = false` to go back to always-on instead.

By default it also sits flush against the statusline row rather than
floating in a separate box above it — `shape = "dock_left"` (rounded
everywhere except the screen-edge-facing left side) paired with
`dock = true` (row/col land directly on the statusline row, no gap).
Both degrade safely without a real statusline row to dock against
(`laststatus = 0`, or no statusline plugin at all): the chip just floats
above the cmdline like the old default did, same as setting `dock = false`
outright.

Only one session-status indicator is ever shown at a time: while the chip is
actually active (`cfg.chip.enable = true` and `ui.kit` installed), the
save/load/autoload notify is skipped entirely — the chip's own text already
says the same thing. Without the chip, the notify is exactly
what it always was.

```lua
require("sessions").setup({
  chip = {
    enable = true,                        -- the default; set false to go back to notify-only
    anchor = "bottom-left",               -- the default; or bottom-right / top-left / top-right -- switching to a right-side anchor auto-falls back shape "dock_left" -> "rounded_chip" so it never renders backwards (only kicks in for that one shape; an explicit "chip"/"classic" passes through untouched)
    shape = "dock_left",                  -- the default: rounded except the LEFT edge, only correct paired with a left anchor; rounded_chip (bordered capsule) | chip (flat, borderless block) | classic (no box at all); old names (rounded/rect/text) still work
    dock = true,                          -- the default: flush on the statusline row, no gap; degrades safely without a real statusline row
    color = "DiagnosticInfo",             -- a highlight group, { fg = "#...", bg = "#..." }, or a zero-arg function returning either
    track_mode = false,                   -- the default; refresh on every mode change -- only useful paired with a `color` function that tracks it
    text = "modern",                      -- the default -- see "Chip text" below
    timeout_ms = 3000,                    -- the default (ms); false (or <= 0) keeps it on screen permanently
    pulse = false,                        -- the default; true flashes the colour on save/load/autoload
  },
})
```

Soft dependency: without `ui.kit` installed, `chip.enable = true` does
nothing (no error) — same as `autoload = "ask"`'s confirm prompt, which
falls back to a hand-rolled float instead. Every field above is yours to
mix and match from `setup()` — preset the look with `shape`, pin it anywhere
with `anchor`, dock it or not, pick a fixed colour or a function that tracks
something live (e.g. your own statusline's current mode colour — pair with
`track_mode = true` so it actually repaints when the mode changes, not just
on the next incidental save/load), and dial `timeout_ms` to taste (a few
hundred ms for a quick flash, `false` for the old always-on indicator). See
[ui.kit's own README](https://github.com/WKDSteve/ui.nvim/blob/main/lua/ui/kit/README.md#chip-persistent-corner-status)
for the primitive itself (any plugin can mount its own chip, not just this one).

### Chip text

What the chip actually *shows* is its own, separate concern from `color`/
`anchor`/`shape` above — driven by `chip.text` (`sessions/chip_text.lua`),
not `component()`. Two named presets, plus full custom control:

- `"classic_text"` — today's exact one-line output: delegates straight to
  `component()` above, verbatim. Pick this to keep the old look.
- `"modern"` (**the default**) — one icon-prefixed line per part that
  actually resolves *live* (`sessions.git.project_root()`/`current_branch_no_spawn()`
  — never a parse of the resolved session *name* back apart, which is
  ambiguous: a name like `nvim-config_claude-some-branch` has underscores on
  both sides of the real split, so there is no reliable way to
  un-concatenate it):
  ```
   my-project
    feature/login
  ```
  Only a part that actually resolves gets a line — `branch_aware = false`
  (or a detached HEAD) means just the folder line, not an icon next to
  nothing. When **neither** resolves at all (both `*_aware` off, or outside
  any project and repository),
  `"modern"` falls back to `"classic_text"`'s output instead.

```lua
chip = {
  text = {
    preset = "modern",              -- or "classic_text"
    icons = {
      folder = "",                 -- override one, both, or neither --
      branch = "",                 -- unset ones keep their own default
    },
    -- A template overrides "modern"'s own per-part-line shape wholesale.
    -- Placeholders: {folder} {branch} {icon.folder} {icon.branch}; `\n` for
    -- a line break. Rendered even with one part empty (unlike "modern"'s
    -- own shape, which omits that whole line) -- your layout, honoured
    -- literally. Still falls back to classic_text when NEITHER part
    -- resolves at all.
    template = "{icon.folder} {folder}\n{icon.branch} {branch}", -- "modern"'s own default, spelled out
  },
}
```

A bare string (`text = "classic_text"`) is shorthand for
`{ preset = "classic_text" }`. The default icons match glyphs this
ecosystem already uses elsewhere for the same things (a closed-folder and a
git-branch glyph) — override either in `icons` without needing
`nvim-web-devicons`/`mini.icons` installed; any literal string works,
nerd-font icon or plain text.

## Beyond the component

If you want something the component does not render — the save timestamp, the
branch, the buffer list — that is in the session's metadata sidecar rather than
here. `require("sessions").metadata(name)` returns it, and
[metadata.md](metadata.md) says what it holds and when it is written.
