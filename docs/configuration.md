# Configuration

All options and their defaults:

```lua
require("sessions").setup({
  -- Directory where session files are stored.
  root = vim.fn.stdpath("data") .. "/sessions",

  -- Session name used when auto-resolution yields nothing.
  default_name = "last",

  -- Append the current git branch to the auto-resolved session name.
  branch_aware = true,

  -- Prefix the auto-resolved name with the detected project root basename.
  project_aware = true,

  -- Files searched upward from cwd to detect a project root.
  project_markers = {
    ".git", "pyproject.toml", "package.json",
    "Makefile", "Cargo.toml", "go.mod",
  },

  -- Passed to vim.opt.sessionoptions before every save/load.
  sessionoptions = "buffers,curdir,tabpages,winsize,help,folds",

  -- Rewrite the saved cwd to a portable placeholder, re-anchored to cwd on
  -- load. See docs/portability.md.
  relative_paths = false,

  -- Old-root -> new-root path prefixes translated when loading, for
  -- cross-OS/cross-machine sync. See docs/portability.md.
  -- A key below the home directory also matches the `~/...` spelling :mksession writes.
  -- A key below the home directory of another machine only matches when written with `~`.
  root_remap = {},

  -- Auto-load the contextual session when Neovim starts without arguments (`nvim .` counts as one;
  -- `-t <tag>`, `-q <errors>` and text from stdin, `cmd | nvim -`, do not).
  -- Set to "ask" to show a floating y/n prompt before loading instead of
  -- loading silently. A yes after the directory has changed restores nothing;
  -- a warning names the :Session load command.
  autoload = false,

  -- Auto-save on VimLeavePre (false = disabled).
  autosave = true,

  -- Autosave target, used when autosave = true:
  --   true    -- resolve the same way a bare `:Session save` does
  --             (branch/project-aware when configured above), so leaving
  --             one project doesn't overwrite another's autosave.
  --   "name"  -- pin autosave to this one fixed session regardless of
  --             project/branch (the old default's behavior).
  --   false   -- no autosave despite autosave = true.
  -- On exit the folder is that of the editor (`:cd`), not one the current tab or window has for itself
  -- (`:tcd`, also the one `load-tab` sets, or `:lcd`).
  -- An exit with no real file buffer open never overwrites an existing session, and neither does one
  -- after a load that failed half-way (until a load succeeds or you save by hand), nor one of a Neovim
  -- started for a file (`nvim README`), unless that session was loaded or saved in it.
  autosave_name = true,

  -- On exit, ALWAYS also write the session `default_name` ("last"): the
  -- snapshot `:LastSession` / `nvim +LastSession` loads -- the editor as you
  -- quit it, any project/branch, whether or not you ever saved, and
  -- independent of `autosave`/`autosave_name` above. It never becomes the
  -- "current" session and does not move the remembered last-loaded pointer.
  -- Skipped when no real file buffer is open, so an empty `nvim` (or a lone
  -- commit message) cannot erase the last real session. false = off;
  -- `:LastSession` then resolves like a bare `:Session load`.
  save_last = true,

  -- Write a .{name}.json companion file next to each session.
  metadata = true,

  -- Persist the per-tabpage buffer order that NvChad's tabufline (and any
  -- tabline rendering from an ordered `vim.t.bufs`) shows. `:mksession`
  -- cannot carry a tab-local variable, so a "move tab left/right"
  -- reordering is otherwise lost on load. Stored in a `.{name}.bufs.json`
  -- sidecar; a no-op that writes nothing when no such tabline is in use.
  restore_buffer_order = true,

  -- Persist per-tabpage tab-pin state (ui.nvim's tabline pinned-buffer
  -- list, `vim.t.ui_pinned`) -- that module does not persist it itself.
  -- Same shape as restore_buffer_order above (`.{name}.pins.json` sidecar,
  -- no-op without ui.nvim, which leaves a saved one alone), and restored
  -- right after it: pin restore needs the buffer-order restore's final,
  -- stable bufnr mapping for the tab, not the one :mksession alone left
  -- behind.
  restore_pinned_buffers = true,

  -- Persist what the file tree showed: its root, the view on screen (files,
  -- buffers, git, ...), the open folders, and what is open in the views of
  -- other sources (with a filetree.nvim that can say). Only for filetree.nvim's own
  -- tree (adapter = "native"); stored in a `.{name}.tree.json` sidecar and
  -- put back after the load, and right after a `:Session save` in the
  -- middle of work (which closes the tree with the other nofile buffers). A no-op that writes nothing without
  -- filetree.nvim, with another tree plugin behind it, or when the tree is
  -- closed at the time of the save. filetree.nvim's own `session` feature
  -- is told to step back; with a filetree.nvim that has no `skip_restore`
  -- yet, leave that feature off (see docs/FEATURES.md).
  restore_tree = true,

  -- Reopen casedesk.nvim's reading copies (`:Log view`) that were shown in a
  -- window: the log, the time column, the time range and the filter, from a
  -- `.{name}.logviews.json` sidecar (full sessions only). A no-op without
  -- casedesk.nvim; a log that is gone is skipped (see docs/FEATURES.md).
  restore_logviews = true,

  -- A sign in a tree view on every default and pin of the marks (the
  -- decorator `pin` at lib.nvim.tree.registry, read by filetree.nvim's own
  -- tree). true = registered; { sign = "<one cell>" } = another sign than
  -- "*"; false = not registered. Needs marks.enable for there to be pins.
  tree = true,

  -- Attach opts.title = "Sessions" to :Session/autoload notify calls. A
  -- rich vim.notify backend (ui.nvim's ui.notify, nvim-notify, noice,
  -- snacks) can render a title/colour from it; the plain :messages echo
  -- ignores it. false calls vim.notify exactly as before.
  notify_title = true,

  -- Callbacks invoked after save/load (errors are swallowed via pcall). They are one slot each and
  -- yours; other plugins listen to the `User` events `SessionsSavePost` / `SessionsLoadPost`
  -- instead (`ev.data = { name, path, tab, root?, root_remap? }`; `tab` is true for `save-tab`/`load-tab`), and
  -- `SessionsRenamePost` / `SessionsDeletePost` to follow a rename or delete (see docs/BINDINGS.md).
  hooks = {
    on_save = nil, -- fun(name: string, path: string)
    on_load = nil, -- fun(name: string, path: string)
  },

  -- Buffers matching these are wiped before :mksession. A file with unsaved changes stays open and is
  -- recorded, except in the save of an exit.
  blacklist = {
    buftypes  = { "quickfix", "nofile", "prompt" },
    filetypes = { "gitcommit", "gitrebase" },
    paths     = { "/tmp/", "/private/tmp/" },
    -- That is the default outside Windows; on Windows it is %TEMP% instead.
    -- %TEMP% is added there to your own list as well.
  },

  -- Normal-mode keymaps. Disabled by default. Set to a table to enable:
  -- Names: save, load, save_ts, list, current, chip_toggle, picker,
  -- toggle_track, save_tab, load_tab, save_layout, load_layout. (`delete` and
  -- `rename` need a name, so they cannot be mapped -- use `picker`. The keys of
  -- `load_tab`, `save_layout` and `load_layout` open the command's help, which
  -- asks for the name.)
  -- With marks on, also: marks_menu, marks_edit, marks_add, marks_add_front,
  -- marks_pin, marks_remove, marks_sync, marks_debug.
  keymaps = false, -- or { save = "<leader>ssa", picker = "<leader>spi", ... }

  -- Register a which-key group label for the keymap prefix, if which-key
  -- is installed and at least one keymap is configured.
  which_key = { enable = true },

  -- The mark list: an ordered set of files jumped to by number, with pins
  -- and defaults. Off by default — see docs/marks.md.
  marks = {
    enable = false,
    scope = "global",              -- "global": one list everywhere; "project": per root (and branch)
    defaults = {},                 -- seeded once, restored by `defaults reset`:
                                   --   { "$NVIM_HOME", "init.lua" }, { "$REPOS_DIR", "notes.md" }, "/abs/path"
    import_harpoon = true,         -- first run: take over harpoon's single-global-list bucket if found
    context_debounce_ms = 200,     -- cursor position remembered on BufLeave, this many ms later
    menu = {
      ui = "auto",                 -- auto (engine of pickers.nvim, else kit > snacks > telescope > fzf > edit) | edit | kit | snacks | telescope | fzf
      pin_marker = "📌 pin",       -- end-of-line flag on a default/pin in the edit float
      -- preview_keys = nil,       -- kit menu: keys of the preview pane (a table per group, or false); nil = defaults,
                                   --   <C-f>/<C-p> scroll it, <Tab> hops in, <CR> there opens at the cursor line (marks.md)
    },
    preview = { max_kb = 1536, max_lines = 4000 },
    select_key = false,            -- e.g. "<leader>%d": <leader>1..9 jump to entry N
    preview_key = false,           -- e.g. "<M-%d>":     <M-1>..9 preview entry N
  },

  -- An editor-corner indicator (ui.kit.chip); its text is set by `text` below (by default folder and
  -- branch, not the statusline component). On by default; soft dependency on
  -- ui.kit -- does nothing when it isn't installed, so this default is a
  -- no-op without it. While it is actually shown, it REPLACES the notify
  -- above instead of showing alongside it -- only one session-status
  -- indicator at a time. See docs/statusline.md.
  chip = {
    enable = true,
    anchor = "bottom-left",      -- bottom-right | top-left | top-right -- switching to a right-side anchor auto-falls-back shape from "dock_left" to "rounded_chip" (see shape below), so it never renders backwards
    shape = "dock_left",         -- dock_left (rounded except the LEFT edge -- only correct at a left anchor, pairs with dock below) | rounded_chip (bordered capsule) | chip (flat, borderless block) | classic (no box at all); old names (rounded/rect/text) still work
    color = nil,                 -- a highlight-group name, { fg = "#...", bg = "#..." }, or a zero-arg function returning either
    dock = true,                 -- sit flush on the statusline row (no gap) instead of floating just above it; degrades to the ordinary placement without a real statusline row, safe either way
    track_mode = false,          -- refresh the chip on every mode change -- only useful paired with a `color` function that itself tracks the mode
    row_offset = nil,            -- integer, nil/0 = no change -- a plain per-setup nudge added to the computed row, e.g. to fine-tune position for your own terminal/font. Cannot reach past your terminal's own outer padding (e.g. WezTerm's window_padding) -- that sits outside anything Neovim can draw into. A fractional value is accepted but Neovim itself always rounds it DOWN to the nearest integer (`:h nvim_open_win()`), so e.g. 0.5 lands on the same row/col as 0 -- use a whole number
    col_offset = nil,            -- same as row_offset, for the column. Note: shape "dock_left" (the default) falls back to "rounded_chip" whenever col_offset would actually move the chip to the right (its floored value is > 0; a negative value is clipped to col 0 by Neovim and moves nothing) -- dock_left's own left border is intentionally blank, correct only flush against the screen edge
    min_width = nil,             -- integer, nil/0 = no minimum -- a floor under the chip's own content-derived width (longest rendered line + 2), for when a short line (e.g. one glyph) renders visibly cramped. Content wider than it still grows the box past it
    text = "modern",             -- "modern" (icon + folder, then icon + branch, live -- not a parse of the resolved name) | "classic_text" (today's plain resolved name) | a table for full control -- see "Chip text" in docs/statusline.md
    timeout_ms = 3000,           -- ms before it auto-hides; false (or <= 0) = stay up permanently
    pulse = false,               -- flash the chip's colour on save/load/autoload, on top of its persistent state -- default colour ("DiagnosticWarn") is unrelated to whatever colour the chip itself uses, opt in only if you also set pulse_color
    pulse_color = nil,           -- nil = kit.chip.pulse's own default ("DiagnosticWarn")
    pulse_duration_ms = nil,     -- nil = kit.chip.pulse's own default (300)
  },
})
```

## Validation

`setup()` checks `opts` against the option shape above before merging it
onto the defaults. An unknown key (e.g. a typo like `keymaps.saev`) is
dropped and reported with a did-you-mean hint when one is close enough; a
value of the wrong shape (e.g. `project_markers = "x"` instead of a list, or
`blacklist = "x"` instead of a table) is dropped so the built-in default
takes effect instead of the option silently vanishing or crashing a module
downstream. Single values (strings, numbers, booleans) are not type-checked. Every issue found is listed by `:checkhealth sessions`.

## Window borders

The edit list of the marks has a rounded border. It is a default: set `'winborder'` (Neovim 0.11) and the list gets that
one (with lib.nvim installed).

## Session Naming

When no explicit name is given, the name is resolved from context:

| `project_aware` | `branch_aware` | Result |
|---|---|---|
| true | true | `myapp_feature-login` |
| true | false | `myapp` |
| false | true | `feature-login` |
| false | false | `last` (default_name) |

Every character other than ASCII letters, digits, `-` and `_` is replaced with `-`.
`feature/login` → `feature-login`. A name without any ASCII letter or digit
(`日本`) becomes a short hash of itself, so two such projects or branches do not
share a session.

The naming table above governs `:Session load [name]` when a name *is*
given, and `:Session save [name]` (no name given) *only while nothing is
currently loaded/saved this session* — as soon as you've loaded or saved
any session (explicitly named or auto-resolved), a bare `:Session save`
targets that one instead of re-deriving from the naming table (except the
`last` exit snapshot: after `:LastSession`, a project/branch-aware bare save
still goes to the project's own session). Load
`nvim_main`, then explicitly save a second copy as `nvim_main_2`, then a
bare `:Session save` afterwards updates `nvim_main_2` — not `nvim_main` and
not a fresh auto-resolved name — because `nvim_main_2` is what you're
actually in. `:Session current` shows which one that is. This tracking is
forgotten on `:cd`/`:tcd`/`:lcd` (a `DirChanged` autocmd) — switching to an
unrelated project without loading/saving a session there first means the
next bare `:Session save` re-derives fresh from that project's own
name/branch, rather than silently overwriting whatever session was current
before you left. Walking into a window or tab that has a directory of its own
does not forget a session under a name of its own (`nvim_main_2`).
`:Session save-tab [name]` never consults this at all
(a tab snapshot is always named from project/branch, independent of
whichever full session, if any, is current). A bare `:Session load` (no
name) and autoload instead resolve in this order:

1. **The auto-resolved name for the project/branch you're in right now** —
   the same result the naming table above gives a save — but only when that
   session's file actually exists; a project that was never saved has none
   to prefer.
2. **The remembered last-loaded/saved session**: the name of the session
   most recently loaded or saved (with or without a name, autosave included;
   not the exit snapshot) — persisted in a small `.state.json` file in
   `root`, so it survives restarts. This one pointer is shared by every
   project, so it only wins when (1) has nothing to offer: `project_aware`
   and `branch_aware` are both off, or the current project has no saved
   session of its own yet.
3. **`default_name`**, if neither of the above resolves to a file that
   exists.

(1) is checked first deliberately: preferring the remembered pointer
unconditionally meant opening a *different* project with `autoload = true`
could silently load whatever session you last touched elsewhere — the file
still exists on disk, `.state.json` doesn't know it belongs to another
project. See `autosave_name` above for the matching autosave-side fix.
