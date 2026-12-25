---@module 'sessions.config.DEFAULTS'
--- Default `Sessions.Config` values, merged with user opts in
--- `sessions.config`'s `setup()`.
---
--- Pure data only: a bare `require("sessions.config.DEFAULTS")` must stay
--- side-effect-free (docgen, tests and any early accessor-less reference
--- depend on that), so nothing here reads the environment or the
--- filesystem. `blacklist.paths` below is deliberately empty for the same
--- reason -- the platform-specific default is resolved by
--- `sessions.config`'s `M.setup()` instead, right after DEFAULTS is
--- required, the same place that already re-checks the runtime %TEMP% value
--- (see config/init.lua's `default_blacklist_paths()`).

---@type Sessions.Config
return {
  root = vim.fn.stdpath("data") .. "/sessions",
  default_name = "last",
  branch_aware = true,
  project_aware = true,
  project_markers = { ".git", "pyproject.toml", "package.json", "Makefile", "Cargo.toml", "go.mod" },
  sessionoptions = "buffers,curdir,tabpages,winsize,help,folds",
  relative_paths = false,
  root_remap = {},
  autoload = false,
  autosave = true,
  -- `true`: autosave resolves a name the same way a bare `:Session save`
  -- does (branch/project-aware when configured) -- a string pins autosave
  -- to that one fixed name regardless of project, `false` disables it
  -- despite `autosave = true`. Was a fixed string ("last") by default,
  -- which meant leaving any project silently overwrote every other
  -- project's autosave in that one shared slot -- see docs/configuration.md.
  -- Started for a file (`nvim README`), the exit overwrites no session that
  -- was not loaded or saved in that Neovim.
  autosave_name = true,
  -- On exit, always also write the session `default_name` ("last"): the
  -- snapshot `:LastSession` loads -- the editor as you left it, whatever the
  -- project or branch, whether or not you ever saved and independent of
  -- `autosave`/`autosave_name`. Skipped when no real file buffer is open.
  save_last = true,
  metadata = true,
  -- Persist the per-tabpage buffer order (`vim.t.bufs`) that NvChad's
  -- tabufline and similar bars render from — `:mksession` cannot carry a
  -- tab-local variable, so a "move tab left/right" reordering is otherwise
  -- lost on load. No-op (and no sidecar written) when no tabline maintains
  -- such a list.
  restore_buffer_order = true,
  -- Persist per-tabpage tab-pin state (`ui.nvim`'s tabline pinned-buffer
  -- list, `vim.t.ui_pinned`) -- that module explicitly does not persist it
  -- itself. Same no-op-without-the-tabline shape as `restore_buffer_order`
  -- above, and restored after it: pin restore needs buforder's final,
  -- stable bufnr mapping for the tab, not the one `:mksession` alone gives.
  restore_pinned_buffers = true,
  -- Persist what the file tree showed (filetree.nvim's own tree, `adapter =
  -- "native"`): its root, the view on screen (files, buffers, git, ...) and
  -- the open folders, and what is open in the views of other sources (with
  -- a filetree.nvim that has get_open_nodes / set_open_nodes on its
  -- adapter). `:mksession` cannot carry the tree window, so without
  -- this a session comes back without the tree. No-op (and no sidecar
  -- written) without filetree.nvim, with another tree plugin behind it, or
  -- when the tree is closed at the time of the save. See sessions.treeview.
  restore_tree = true,
  -- Reopen casedesk.nvim's reading copies (`:Log view`) shown in a window: log, time column, time
  -- range and filter, from the `.<name>.logviews.json` sidecar. A no-op without casedesk.nvim.
  restore_logviews = true,
  -- A sign in a tree view on every pinned file (a default or a pin of the
  -- marks): the decorator `pin` at lib.nvim.tree.registry, read by the own
  -- tree of filetree.nvim. true: registered; { sign = "<one cell>" }: with
  -- another sign (default "*"); false: not registered. Nothing is read until
  -- a tree shows the signs. See sessions.integrations.tree.
  tree = true,
  -- Attach `opts.title = "Sessions"` to `:Session`/autoload notify calls --
  -- picked up by any rich `vim.notify` backend (ui.nvim's `ui.notify`,
  -- nvim-notify, noice, snacks) that renders a title/colour from it.
  -- Costs nothing when none of those are installed/enabled: the default
  -- `:messages` echo just ignores an `opts` table it does not recognize.
  -- `false` opts out and calls `vim.notify` exactly as before.
  notify_title = true,
  hooks = {
    on_save = nil,
    on_load = nil,
  },
  blacklist = {
    buftypes = { "quickfix", "nofile", "prompt" },
    filetypes = { "gitcommit", "gitrebase" },
    -- Resolved by config/init.lua's M.setup() (platform-specific temp dir),
    -- unless the caller sets this explicitly -- see the module comment above.
    paths = {},
  },
  -- Optional normal-mode keymaps; `false` (the default) registers none.
  -- Set to a table of name -> lhs. Available names (`:Session` subcommands
  -- and the picker):
  --   save, load, save_ts, list, current, chip_toggle, picker, toggle_track,
  --   save_tab, load_tab, save_layout, load_layout
  -- `delete` and `rename` are deliberately absent: both require a name, and
  -- a bare keypress has nothing to pass. Use `picker` or the commands.
  -- `load_tab`, `save_layout` and `load_layout` need a name too: their key
  -- opens the command's help, which asks for it.
  --
  -- With `marks.enable = true` the list also takes: marks_menu, marks_edit,
  -- marks_add, marks_add_front, marks_pin, marks_remove, marks_sync,
  -- marks_debug -- and the numbered jumps come from `marks.select_key` /
  -- `marks.preview_key` below.
  keymaps = false,
  which_key = { enable = true },

  -- An ordered list of files to jump to by number, with a cursor position
  -- per file: `:Session marks`. Off unless a host turns it on.
  marks = {
    enable = false,
    -- "global": one list wherever Neovim runs. "project": one per project
    -- root (and branch, when `branch_aware` is on), like sessions.
    scope = "global",
    -- Paths seeded into the list on first use and restored by
    -- `:Session marks defaults reset`. Each entry is a list of path
    -- segments -- the first may be `$REPOS_DIR`, `$HOME` or `$NVIM_HOME`
    -- -- or one absolute string. Pins made at runtime layer on top.
    defaults = {},
    -- On the very first run, take over a harpoon v2 list (the bucket keyed
    -- by `stdpath("config")`, i.e. a single-global-list setup) before
    -- falling back to `defaults`. Also `:Session marks import-harpoon`.
    import_harpoon = true,
    -- Remember the cursor position of a marked file when its buffer is
    -- left, debounced by this many ms (0 = write at once).
    context_debounce_ms = 200,
    menu = {
      -- "auto": kit (ui.nvim's promptless list+preview -- no picker plugin
      -- needed), then snacks, then telescope, then fzf-lua, then the
      -- editable float. "edit" is the float itself; or name a picker.
      -- The engine set in pickers.nvim plays no part here: this is a short
      -- list in your own order, picked by its number, and needs no prompt.
      ui = "auto",
      pin_marker = "📌 pin", -- end-of-line flag on a default/pin in the float
      -- preview_keys: not set here on purpose (nil = the kit's own defaults:
      -- <C-f>/<C-p> scroll the preview, <Tab> hops into it, <CR> there opens
      -- the file at the cursor line). A table changes single groups, `false`
      -- turns them off -- see docs/marks.md.
    },
    preview = {
      max_kb = 1536, -- larger files show only the first `max_lines`
      max_lines = 4000,
    },
    -- Templates with one `%d` for 1..9: `select_key = "<leader>%d"` binds
    -- <leader>1..<leader>9 to jump, `preview_key = "<M-%d>"` to preview.
    -- Off by default.
    select_key = false,
    preview_key = false,
  },

  -- An editor-corner indicator (ui.kit.chip). On by default: soft dependency
  -- on ui.kit -- does nothing when it isn't installed, same as the
  -- `autoload = "ask"` confirm float's own fallback, so this default is a
  -- no-op for anyone without ui.kit. While it is actually shown, it REPLACES
  -- the plain save/load/autoload notify (see bindings/usercmds.lua,
  -- bindings/autocmds.lua) rather than showing alongside it -- only one
  -- session-status indicator at a time. See docs/statusline.md.
  chip = {
    enable = true,
    anchor = "bottom-left", -- "bottom-left" | "bottom-right" | "top-left" | "top-right"
    -- "dock_left" (the default): rounded everywhere except the left edge,
    -- meant to sit flush against the screen's left edge and (with `dock`
    -- below) a real statusline row, fused with it rather than floating
    -- free. "rounded_chip" (bordered capsule) | "chip" (flat, borderless
    -- block) | "classic" (no box at all); old names ("rounded"/"rect"/
    -- "text") still work, see ui.kit.presets.
    shape = "dock_left",
    color = nil, -- a highlight-group name, { fg = "#...", bg = "#..." }, or a zero-arg function returning either; nil = kit's own default
    -- Sit flush on the statusline row (no gap) instead of floating just
    -- above it -- degrades to the ordinary placement when there is no real
    -- statusline row to dock against (`laststatus = 0`, or no statusline
    -- plugin active at all), so this stays safe as a default either way.
    -- Independent of `shape` (pairs naturally with "dock_left", but either
    -- can be set without the other).
    dock = true,
    -- Refresh the chip on every ModeChanged -- only useful paired with a
    -- `color` function that itself tracks the mode (see `color` above); off
    -- by default, since a plain colour has nothing to gain from it and this
    -- adds one more autocmd per chip that enables it.
    track_mode = false,
    -- A plain per-user/per-setup nudge on top of the computed placement --
    -- unset/0 by default, no behaviour change for anyone who doesn't set
    -- one. Forwarded straight to ui.kit.chip.mount()'s own row_offset/
    -- col_offset; see that field's own doc for what it can and can't
    -- reach (a host terminal's own outer padding, e.g. WezTerm's
    -- window_padding, sits outside anything Neovim draws into -- no
    -- offset compensates for that).
    row_offset = nil,
    col_offset = nil,
    -- A floor under the chip's own content-derived width (longest rendered
    -- line + 2) -- nil/0 by default, no behaviour change for anyone who
    -- doesn't set one. Forwarded straight to ui.kit.chip.mount()'s own
    -- min_width; content wider than it still grows the box past it.
    min_width = nil,
    -- What the chip actually shows -- see sessions/chip_text.lua. "modern"
    -- (the default): one icon-prefixed line per part that live-resolves
    -- (folder from project_aware, branch from branch_aware), falling back
    -- to "classic_text"'s single-line raw session name when neither
    -- resolves. A table (`{ preset = "modern", icons = {...}, template =
    -- "..." }`) gives full control -- see docs/configuration.md.
    text = "modern",
    -- How long the chip stays visible after it appears (startup, save,
    -- load), in ms. A number auto-hides it after that long; `false` (or
    -- any number <= 0) keeps it up permanently instead, the old always-on
    -- behavior.
    timeout_ms = 3000,
    -- Flash the chip's colour on save/load/autoload, on top of the
    -- current state. `false` (the default) keeps the chip's colour steady
    -- -- the chip already persistently shows session state, so a save/load
    -- flash is an extra on top of that, not a substitute for it; its own
    -- default colour (`pulse_color = nil` -> ui.kit.chip.pulse's own
    -- "DiagnosticWarn") is unrelated to whatever colour scheme a caller
    -- configured for the chip itself, so left on by default it read live
    -- as an unexplained colour flash rather than a deliberate confirmation
    -- (found live, 2026-09-29). Opt in explicitly if a flash is wanted.
    pulse = false,
    pulse_color = nil, -- nil = kit.chip.pulse's own default ("DiagnosticWarn")
    pulse_duration_ms = nil, -- nil = kit.chip.pulse's own default (300)
  },
}
