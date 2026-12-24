# Installation

## Requirements

- Neovim **0.11+**
- [lib.nvim](https://github.com/WKDSteve/lib.nvim) — **required**: the `:Session`/`:LastSession` commands are built on `lib.nvim.bindings.usercmd.composer`. `lib.nvim.notify` and `lib.nvim.git` stay soft-guarded (used when available, native fallback otherwise). `lib.nvim.bindings.keymap` does **not**: it is only touched when you configure `setup({ keymaps = {...} })`, but once you do, that submodule is a hard requirement — a checkout of lib.nvim missing it will throw rather than degrade (`:checkhealth sessions` flags this).

Optional, each detected at runtime and degrading to nothing when absent:

| | |
| --- | --- |
| `git` | Branch-aware session names. Without it the project part still works |
| [snacks.nvim](https://github.com/folke/snacks.nvim) or telescope.nvim | `:SessionLoad`, the picker with live preview and multi-select delete |
| A tabufline | The `vim.t.bufs` ordering sidecar, a no-op without one |
| [ui.nvim](https://github.com/WKDSteve/ui.nvim) | `autoload = "ask"`'s confirmation prompt (`ui.kit.confirm`); a hand-rolled floating y/n prompt is used without it |

## lazy.nvim

*Default (lazy-loaded on command use):*
```lua
{
  "WKDSteve/sessions.nvim",
  dependencies = { "WKDSteve/lib.nvim" },
  cmd = { "Session", "LastSession" },
  opts = {},
}
```

*Load after UI init (recommended for autoload/autosave):*
```lua
{
  "WKDSteve/sessions.nvim",
  dependencies = { "WKDSteve/lib.nvim" },
  event = "VimEnter",
  opts = {},
}
```

*Load at startup (for `nvim +LastSession` / `nvim '+Session load'` command-line args):*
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

*With immediate load (packer equivalent of `lazy = false`):*
```lua
use {
  "WKDSteve/sessions.nvim",
  requires = { "WKDSteve/lib.nvim" },
  module_pattern = "sessions", -- eager
  config = function()
    require("sessions").setup()
  end,
}
```

## When to use which

| Variant | Startup impact | Commands via `:Session ...` | Commands via `nvim +Cmd` | When to use |
|---|---|---|---|---|
| **`cmd` (lazy)** | Minimal | Yes (loads on use) | No | Large config, many plugins |
| **`event = "VimEnter"`** | Minimal (after UI) | Yes (loads at VimEnter) | No | **Recommended** — autoload/autosave timing |
| **`lazy = false`** | High (immediate) | Yes | Yes | Want `nvim +LastSession` / `nvim '+Session load'` to work, or instant command availability |

**Note:** Command-line args like `nvim +LastSession` execute **before** lazy-loading hooks, so you need `lazy = false` for those to work. For all other use cases, `cmd` or `event = "VimEnter"` is recommended. `:Session` is a single command with subcommands (`load`, `save`, …) built via `lib.nvim.bindings.usercmd.composer` — a multi-word CLI invocation like `nvim +Session load` needs to be quoted as one shell argument (`nvim '+Session load'`), since Neovim's `+cmd` flag is a single word by default. `:LastSession` is a separate, single-word command specifically so the most common case (restore the last session) doesn't need quoting.
