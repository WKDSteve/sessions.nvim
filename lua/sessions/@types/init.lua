---@meta
---@module 'sessions.@types'

---@alias Sessions.Name string

---@class Sessions.Blacklist
---@field buftypes string[]
---@field filetypes string[]
---@field paths string[]

---@class Sessions.Hooks
---@field on_save? fun(name: string, path: string): nil
---@field on_load? fun(name: string, path: string): nil

---Optional normal-mode keymaps, all opt-in (`keymaps = false` by default).
---An unset field binds nothing; a field may be one lhs or a list of them,
---and `false` is the same as leaving it out.
---
---Covers every `:Session` subcommand that takes no *required* argument, plus
---the `:SessionLoad` picker. `delete` and `rename` have no entry on purpose:
---both need a name, and a bare keypress has nothing to pass — reach them
---through the picker or the commands themselves.
---@class Sessions.Keymaps
---@field save? string|string[]|false          `:Session save`
---@field load? string|string[]|false          `:Session load`
---@field save_ts? string|string[]|false       `:Session save-timestamp`
---@field list? string|string[]|false          `:Session list`
---@field current? string|string[]|false       `:Session current`
---@field chip_toggle? string|string[]|false   `:Session chip-toggle`
---@field picker? string|string[]|false        `:SessionLoad` (picker with preview)
---@field toggle_track? string|string[]|false  `:Session toggle-track`
---@field save_tab? string|string[]|false      `:Session save-tab`
---@field load_tab? string|string[]|false      `:Session load-tab`
---@field save_layout? string|string[]|false   `:Session save-layout`
---@field load_layout? string|string[]|false   `:Session load-layout`
---@field marks_menu? string|string[]|false      `:Session marks` (configured picker)
---@field marks_edit? string|string[]|false      `:Session marks menu edit`
---@field marks_add? string|string[]|false       `:Session marks add`
---@field marks_add_front? string|string[]|false `:Session marks add --front`
---@field marks_pin? string|string[]|false       `:Session marks pin --front`
---@field marks_remove? string|string[]|false    `:Session marks remove`
---@field marks_sync? string|string[]|false      `:Session marks defaults sync`
---@field marks_debug? string|string[]|false     `:Session marks debug`

---Where a mark stands in its file.
---@class Sessions.Marks.Pos
---@field row? integer  1-based
---@field col? integer  0-based byte column

---@class Sessions.Marks.Menu
---@field ui "auto"|"edit"|"kit"|"snacks"|"telescope"|"fzf"
---@field pin_marker string
---@field preview_keys? table|false  the kit menu's preview keys (ui.nvim's `ui.kit.shortlist` `preview_keys`); nil = its defaults, false = none

---@class Sessions.Marks.Preview
---@field max_kb integer
---@field max_lines integer

---@class Sessions.Marks.Config
---@field enable boolean
---@field scope "global"|"project"
---@field defaults (string|string[])[]   Path specs seeded on first use; segments may start with `$REPOS_DIR`, `$HOME`, `$NVIM_HOME`
---@field import_harpoon boolean         First run: take over harpoon's single-global-list bucket when one exists
---@field context_debounce_ms integer
---@field menu Sessions.Marks.Menu
---@field preview Sessions.Marks.Preview
---@field select_key string|false        Template with `%d`, bound for 1..9
---@field preview_key string|false       Template with `%d`, bound for 1..9

---@class Sessions.Config
---@field root string                    Root directory for session files
---@field default_name string            Fallback session name when auto-resolve yields nothing
---@field branch_aware boolean           Suffix session name with current git branch
---@field project_aware boolean          Prefix session name with detected project root basename
---@field project_markers string[]       Filenames used to detect a project root (upward search)
---@field sessionoptions string          Passed to vim.opt.sessionoptions before each save/load
---@field relative_paths boolean         Rewrite the saved cwd to a portable placeholder, re-anchored to cwd on load
---@field root_remap table<string,string> Old-root -> new-root path prefixes translated when loading (cross-OS sync)
---@field autoload boolean|"ask"         Load the contextual session on VimEnter (no file args); "ask" prompts first
---@field autosave boolean               Autosave session on VimLeavePre
---@field autosave_name string|boolean   Autosave target: `true` = branch/project-aware auto-resolve (like a bare `:Session save`); a string pins autosave to that fixed name regardless of project; `false` disables autosave despite `autosave = true`
---@field save_last boolean              On VimLeavePre also write the session `default_name` ("last") -- what `:LastSession` loads -- regardless of `autosave`; skipped when no file buffer is open
---@field metadata boolean               Write a companion .json file with save context
---@field restore_buffer_order boolean   Persist/restore per-tabpage `vim.t.bufs` order (NvChad tabufline etc.); no-op without such a tabline
---@field restore_pinned_buffers boolean Persist/restore per-tabpage tab-pin state (ui.nvim's tabline `vim.t.ui_pinned`); no-op without ui.nvim, restored after restore_buffer_order
---@field restore_tree boolean           Persist/restore what filetree.nvim's own tree showed (root, view, open folders); no-op without it
---@field restore_logviews boolean       Persist/reopen casedesk.nvim's reading copies shown in a window (log, time column, range, filter); no-op without it
---@field tree boolean|Sessions.Tree.Opts A sign in a tree view on pinned files (`sessions.integrations.tree`); false registers nothing
---@field notify_title boolean           Attach opts.title = "Sessions" to :Session/autoload notify calls, for rich vim.notify backends; false calls vim.notify exactly as before
---@field hooks Sessions.Hooks
---@field blacklist Sessions.Blacklist
---@field keymaps Sessions.Keymaps|false Keymaps table or false to disable all keymaps
---@field which_key { enable: boolean } Register a which-key group label for the keymap prefix
---@field marks Sessions.Marks.Config    The mark list (`:Session marks`); off by default
---@field chip Sessions.Chip.Config      Persistent ui.kit.chip indicator (replaces the save/load/autoload notify while active); on by default

---A colour accepted by `ui.kit.chip`: a highlight-group name (theme-linked),
---an explicit fixed pair, or a zero-arg function returning either -- for a
---colour with no single stable source, e.g. a statusline that switches
---*which* highlight group it references as the mode changes (pair with
---`track_mode = true` below so the chip actually repaints when it does).
---@alias Sessions.Chip.Color string|{ fg: string|integer, bg?: (string|integer)? }|fun():(string|{ fg: string|integer, bg?: (string|integer)? }|nil)

--- The four `ui.kit.presets` shape names this chip accepts, plus the old
--- ones they replace ("rounded"->"rounded_chip", "rect"->"chip",
--- "text"->"classic") -- ui.kit.chip normalizes either spelling, so both
--- keep working. `"dock_left"` is `ui.kit.chip`'s own extra shape, not part
--- of the three-value shared vocabulary the others come from -- see
--- `dock` below, meant to pair with it.
---@alias Sessions.Chip.Shape "classic"|"chip"|"rounded_chip"|"dock_left"|"rounded"|"rect"|"text"

--- `"classic_text"` -- today's exact one-line output (delegates straight to
--- `sessions.statusline.component()`). `"modern"` -- one line per part that
--- actually resolved live (`sessions.git.project_root()`/`current_branch()`,
--- never a parse of the resolved session name -- see `sessions.chip_text`'s
--- own doc comment for why), each prefixed by its own icon; falls back to
--- `"classic_text"`'s output when neither resolves at all.
---@alias Sessions.Chip.TextPreset "classic_text"|"modern"

---@class Sessions.Chip.TextIcons
---@field folder? string  Default: neo-tree's own built-in `folder_closed` glyph (U+E5FF)
---@field branch? string  Default: the same glyph `ui.nvim`'s own statusline uses for a git branch

--- Full control over the chip's text. A bare `Sessions.Chip.TextPreset`
--- string is shorthand for `{ preset = that }`.
---@class Sessions.Chip.TextConfig
---@field preset? Sessions.Chip.TextPreset          Default "modern"
---@field icons? Sessions.Chip.TextIcons             Only the ones you want to override -- unset ones keep their own default
---@field template? string  `"modern"`'s own per-part-line shape overridden wholesale: `folder`/`branch`/`icon.folder`/`icon.branch` placeholders in `{curly}` braces, `\n` for a line break. Rendered even when a part is empty (unlike the built-in "modern" shape, which omits that whole line instead) -- an explicit template is the caller's own layout, honoured literally.

---@class Sessions.Chip.Config
---@field enable boolean
---@field anchor "bottom-left"|"bottom-right"|"top-left"|"top-right"
---@field shape Sessions.Chip.Shape
---@field color Sessions.Chip.Color|nil
---@field dock boolean                    Sit flush on the statusline row (no gap) instead of floating just above it; degrades to the ordinary placement without a real statusline row to dock against, so this stays safe even without `ui.nvim`'s own statusline
---@field track_mode boolean              Refresh the chip on every `ModeChanged` -- only useful paired with a `color` function that itself tracks the mode; off by default, since most `color` values have nothing to gain from it
---@field row_offset integer|nil          Added to `ui.kit.chip`'s own computed row after anchor/dock placement -- a plain per-user/per-setup nudge, not resolved specially here; unset/0 = no change. Cannot reach past what Neovim's own grid renders into (a host terminal's own OUTER padding sits outside that grid entirely and no offset can compensate for it -- see `ui.kit.chip`'s own docs for `row_offset`/`col_offset`)
---@field col_offset integer|nil          Same as `row_offset`, applied to the column
---@field min_width integer|nil          A floor under the chip's own content-derived width (longest rendered line + 2); unset/0 = no minimum. Content wider than it still grows the box past it.
---@field text Sessions.Chip.TextConfig|Sessions.Chip.TextPreset  What the chip actually shows -- see `sessions.chip_text`; default "modern"
---@field timeout_ms integer|false        Auto-hide after this long (ms); false/<=0 = stay up permanently
---@field pulse boolean                  Flash the chip's colour on save/load/autoload
---@field pulse_color Sessions.Chip.Color|nil
---@field pulse_duration_ms integer|nil

---What `core.save` is told by the saves nobody asked for by name.
---@class Sessions.SaveOpts
---@field snapshot? boolean  Write the file (and its sidecars) only: do not become the current session, do not move the remembered last-loaded pointer, do not run `hooks.on_save`, and skip when no real file buffer is open (see `core.save_last`)
---@field autosave? boolean  The exit autosave: with no real file buffer open it never overwrites an existing session, nor writes the exit-snapshot slot
---@field file_start? boolean  Neovim was started with a file argument: such an autosave overwrites no session that was not loaded or saved in this Neovim

---@class Sessions.Info
---@field name string
---@field path string

---@class Sessions.StatuslineOpts
---@field icon? string        Prefix before the session name (default "")
---@field dirty_icon? string  Suffix shown when the session has unsaved layout changes (default " *")
---@field empty? string       Returned when no session is active (default "")

---@class Sessions.Meta
---@field saved_at string   ISO-8601 timestamp
---@field cwd string        Working directory at save time
---@field branch string|nil Git branch at save time
---@field buffers string[]  Buffer names included in the session

--- What `setup()` accepts: the shape of `Sessions.Config` with every field
--- optional, nested tables included. The resolved `Sessions.Config` stays
--- strict for everything after the merge.
---@class Sessions.Opts
---@field root?            string                    Root directory for session files
---@field default_name?    string            Fallback session name when auto-resolve yields nothing
---@field branch_aware?    boolean           Suffix session name with current git branch
---@field project_aware?   boolean          Prefix session name with detected project root basename
---@field project_markers? string[]       Filenames used to detect a project root (upward search)
---@field sessionoptions?  string          Passed to vim.opt.sessionoptions before each save/load
---@field relative_paths?  boolean         Rewrite the saved cwd to a portable placeholder, re-anchored to cwd on load
---@field root_remap?      table<string,string> Old-root -> new-root path prefixes translated when loading (cross-OS sync)
---@field autoload?        boolean|"ask"         Load the contextual session on VimEnter (no file args); "ask" prompts first
---@field autosave?        boolean               Autosave session on VimLeavePre
---@field autosave_name?   string|boolean   Autosave target: `true` = branch/project-aware auto-resolve (like a bare `:Session save`); a string pins autosave to that fixed name regardless of project; `false` disables autosave despite `autosave = true`
---@field save_last?       boolean               On VimLeavePre also write the session `default_name` ("last") -- what `:LastSession` loads -- regardless of `autosave`; skipped when no file buffer is open
---@field metadata?        boolean               Write a companion .json file with save context
---@field restore_buffer_order? boolean          Persist/restore per-tabpage `vim.t.bufs` order (NvChad tabufline etc.); no-op without such a tabline
---@field restore_pinned_buffers? boolean         Persist/restore per-tabpage tab-pin state (ui.nvim's tabline `vim.t.ui_pinned`); no-op without ui.nvim, restored after restore_buffer_order
---@field restore_tree? boolean                   Persist/restore what filetree.nvim's own tree showed (root, view, open folders); no-op without it
---@field restore_logviews? boolean               Persist/reopen casedesk.nvim's reading copies shown in a window (log, time column, range, filter); no-op without it
---@field tree? boolean|Sessions.Tree.Opts        A sign in a tree view on pinned files (`sessions.integrations.tree`); false registers nothing
---@field notify_title?    boolean               Attach opts.title = "Sessions" to :Session/autoload notify calls, for rich vim.notify backends; false calls vim.notify exactly as before
---@field hooks?           Sessions.Hooks.Opts
---@field blacklist?       Sessions.Blacklist.Opts
---@field keymaps?         Sessions.Keymaps.Opts|false Keymaps table or false to disable all keymaps
---@field which_key?       { enable: boolean } Register a which-key group label for the keymap prefix
---@field marks?           Sessions.Marks.Opts       The mark list (`:Session marks`); off by default
---@field chip?            Sessions.Chip.Opts        Persistent ui.kit.chip indicator (replaces the save/load/autoload notify while active); on by default

---@class Sessions.Chip.Opts
---@field enable?            boolean
---@field anchor?            "bottom-left"|"bottom-right"|"top-left"|"top-right"
---@field shape?             Sessions.Chip.Shape
---@field color?             Sessions.Chip.Color|nil
---@field dock?              boolean                  See `Sessions.Chip.Config.dock`
---@field track_mode?        boolean                  See `Sessions.Chip.Config.track_mode`
---@field row_offset?        integer|nil              See `Sessions.Chip.Config.row_offset`
---@field col_offset?        integer|nil              See `Sessions.Chip.Config.col_offset`
---@field min_width?         integer|nil              See `Sessions.Chip.Config.min_width`
---@field text?              Sessions.Chip.TextConfig|Sessions.Chip.TextPreset See `Sessions.Chip.Config.text`
---@field timeout_ms?        integer|false
---@field pulse?             boolean
---@field pulse_color?       Sessions.Chip.Color|nil
---@field pulse_duration_ms? integer|nil

---@class Sessions.Blacklist.Opts
---@field buftypes?  string[]
---@field filetypes? string[]
---@field paths?     string[]

---@class Sessions.Hooks.Opts
---@field on_save? fun(name: string, path: string): nil
---@field on_load? fun(name: string, path: string): nil

---@class Sessions.Keymaps.Opts
---@field save?         string|string[]|false          `:Session save`
---@field load?         string|string[]|false          `:Session load`
---@field save_ts?      string|string[]|false       `:Session save-timestamp`
---@field list?         string|string[]|false          `:Session list`
---@field current?      string|string[]|false       `:Session current`
---@field chip_toggle?  string|string[]|false   `:Session chip-toggle`
---@field picker?       string|string[]|false        `:SessionLoad` (picker with preview)
---@field toggle_track? string|string[]|false  `:Session toggle-track`
---@field save_tab?     string|string[]|false      `:Session save-tab`
---@field load_tab?     string|string[]|false      `:Session load-tab`
---@field save_layout?  string|string[]|false   `:Session save-layout`
---@field load_layout?  string|string[]|false   `:Session load-layout`
---@field marks_menu?      string|string[]|false `:Session marks`
---@field marks_edit?      string|string[]|false `:Session marks menu edit`
---@field marks_add?       string|string[]|false `:Session marks add`
---@field marks_add_front? string|string[]|false `:Session marks add --front`
---@field marks_pin?       string|string[]|false `:Session marks pin --front`
---@field marks_remove?    string|string[]|false `:Session marks remove`
---@field marks_sync?      string|string[]|false `:Session marks defaults sync`
---@field marks_debug?     string|string[]|false `:Session marks debug`

---@class Sessions.Marks.Opts
---@field enable?              boolean
---@field scope?               "global"|"project"
---@field defaults?            (string|string[])[]
---@field import_harpoon?      boolean
---@field context_debounce_ms? integer
---@field menu?                { ui?: "auto"|"edit"|"kit"|"snacks"|"telescope"|"fzf", pin_marker?: string, preview_keys?: table|false }
---@field preview?             { max_kb?: integer, max_lines?: integer }
---@field select_key?          string|false
---@field preview_key?         string|false
return {}
