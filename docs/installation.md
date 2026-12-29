# Installation

## Requirements

- Neovim **0.11+**
- [lib.nvim](https://github.com/WKDSteve/lib.nvim) — **required**: the `:Session`/`:LastSession` commands are built on `lib.nvim.bindings.usercmd.composer`. `lib.nvim.notify` and `lib.nvim.git` stay soft-guarded (used when available, native fallback otherwise). `lib.nvim.bindings.keymap` does **not**: it is only touched when you configure `setup({ keymaps = {...} })`, but once you do, that submodule is a hard requirement — a checkout of lib.nvim missing it will throw rather than degrade (`:checkhealth sessions` flags this).

Optional, each detected at runtime and degrading to nothing when absent:

| | |
| --- | --- |
| `git` | `:Session toggle-track`. Branch names are read from `.git/HEAD`; `git` is only asked where that file cannot answer (the reftable format, `GIT_DIR` set) |
| [snacks.nvim](https://github.com/folke/snacks.nvim) or telescope.nvim | `:SessionLoad` through pickers.nvim's engine (optional: lib.nvim draws its own list without them) |
| A tabufline | The `vim.t.bufs` ordering sidecar, a no-op without one |
| [ui.nvim](https://github.com/WKDSteve/ui.nvim) | The corner chip, the `kit` mark menu, pinned-buffer restore and `autoload = "ask"`'s confirmation prompt (`ui.kit.confirm`; a hand-rolled floating y/n prompt is used without it) |

## lazy.nvim

*Default (lazy-loaded on command use):*
```lua
{
  "WKDSteve/sessions.nvim",
  dependencies = { "WKDSteve/lib.nvim" },
  cmd = { "Session", "LastSession", "SessionLoad" },
  opts = {},
}
```

Until one of these commands has run, the plugin is not loaded: no autoload, no autosave and no
`last` snapshot on exit.

*Load after UI init (recommended for autoload/autosave):*
```lua
{
  "WKDSteve/sessions.nvim",
  dependencies = { "WKDSteve/lib.nvim" },
  event = "VimEnter",
  opts = {},
}
```

*Load at startup (autosave, autoload and the command-line forms work from the first moment):*
```lua
{
  "WKDSteve/sessions.nvim",
  dependencies = { "WKDSteve/lib.nvim" },
  lazy = false,
  opts = {},
}
```

## pckr / packer

*Default setup:*
```lua
use {
  "WKDSteve/sessions.nvim",
  requires = { "WKDSteve/lib.nvim" },
  config = function()
    require("sessions").setup()
  end,
}
```

packer and pckr load a plugin at startup unless the spec names a lazy-load trigger, so this is
already the equivalent of `lazy = false`.

## When to use which

| Variant | Startup impact | Commands via `:Session ...` | Commands via `nvim +Cmd` | When to use |
|---|---|---|---|---|
| **`cmd` (lazy)** | Minimal | Yes (loads on use) | Yes, for the listed commands (lazy.nvim) | Large config, many plugins; no exit autosave until a command ran |
| **`event = "VimEnter"`** | Minimal (after UI) | Yes (loads at VimEnter) | No | **Recommended** — autoload/autosave timing |
| **`lazy = false`** | High (immediate) | Yes | Yes | Autosave/autoload from the start, instant command availability |

**Note:** Command-line args like `nvim +LastSession` execute after your config ran and **before** `VimEnter`. lazy.nvim has created the stubs of a `cmd` spec by then, so they work; with `event = "VimEnter"` alone the command does not exist yet. `:Session` is a single command with subcommands (`load`, `save`, …) built via `lib.nvim.bindings.usercmd.composer` — a multi-word CLI invocation like `nvim +Session load` needs to be quoted as one shell argument (`nvim '+Session load'`), since Neovim's `+cmd` flag is a single word by default. `:LastSession` is a separate, single-word command specifically so the most common case (restore the last session) doesn't need quoting.
