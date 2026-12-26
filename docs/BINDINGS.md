# sessions.nvim — Bindings

Keymaps are disabled by default (`keymaps = false`); pass a table to
`setup()` to enable any subset of them. Each mapping carries a `desc`, so it
shows up in which-key (if installed) and `:map` without further work. A
"Session" group label is registered with which-key automatically when
`which_key.enable = true` (default) and at least one keymap is configured.

## Keymaps

| Mode | Config key      | Suggested lhs   | Action |
|------|-----------------|------------------|--------|
| n    | `save`          | `<leader>ssa`    | `:Session save` |
| n    | `load`          | `<leader>slo`    | `:Session load` |
| n    | `save_ts`       | `<leader>sst`    | `:Session save-timestamp` (`sess-YYYYMMDD-HHMMSS`) |
| n    | `list`          | `<leader>sli`    | `:Session list` |
| n    | `current`       | `<leader>scu`    | `:Session current` |
| n    | `chip_toggle`   | `<leader>sct`    | `:Session chip-toggle` — show/hide the corner chip on demand |
| n    | `picker`        | `<leader>spi`    | `:SessionLoad` — picker with live preview |
| n    | `toggle_track`  | `<leader>stg`    | `:Session toggle-track` |
| n    | `save_tab`      | `<leader>sta`    | `:Session save-tab` |
| n    | `load_tab`      | `<leader>slt`    | `:Session load-tab` |
| n    | `save_layout`   | `<leader>sly`    | `:Session save-layout` |
| n    | `load_layout`   | `<leader>sll`    | `:Session load-layout` |
| n    | `marks_menu`    | `<leader>hm`     | `:Session marks` — the mark list in the configured picker (only with `marks.enable = true`) |
| n    | `marks_edit`    | `<leader>he`     | `:Session marks menu edit` — the editable float |
| n    | `marks_add`     | `<leader>ha`     | `:Session marks add` — mark the current file |
| n    | `marks_add_front` | `<leader>hA`   | `:Session marks add --front` |
| n    | `marks_pin`     | `<leader>hp`     | `:Session marks pin --front` |
| n    | `marks_remove`  | `<leader>hd`     | `:Session marks remove` |
| n    | `marks_sync`    | `<leader>hs`     | `:Session marks defaults sync` |
| n    | `marks_debug`   | `<leader>hD`     | `:Session marks debug` |

The numbered mark jumps are not `keymaps` entries but templates in the
`marks` block — `select_key = "<leader>%d"` binds `<leader>1`…`<leader>9` to
`:Session marks select N`, `preview_key = "<M-%d>"` binds `<M-1>`…`<M-9>` to
`:Session marks preview N`. A set template is bound with or without a `keymaps`
table. See [marks.md](marks.md#keymaps).

The `kit` marks menu has buffer-local keys of its own (not `keymaps` entries,
and not global): `<C-f>`/`<C-p>` (or `<PageDown>`/`<PageUp>`) scroll the preview,
`<C-d>`/`<C-u>` half a page, `<Tab>` (and `<C-w>w`) hop between list and
preview, `<CR>` in the preview opens the file at the cursor line, `q`/`<Esc>`
close it. Configurable through `marks.menu.preview_keys`; see
[marks.md](marks.md#working-in-the-kit-menus-preview).

Defined in `lua/sessions/bindings/keymaps/init.lua`. There are no defaults for the lhs
strings themselves — every mapping is opt-in and only attached if you set it.

Declared as named actions through
[`lib.nvim.bindings.keymap`](https://github.com/WKDSteve/lib.nvim), so an
lhs may also be a **list**: `load = { "<leader>slo", "<leader>l" }` binds
both. The actions exist whether or not they are bound, which is what lets
`:checkhealth` answer "what can be mapped" rather than only "what is
mapped", and a misspelled name is reported with the nearest match.

The which-key group label is put on the longest prefix every configured key
shares — computed, not fixed, since the plugin does not choose where these
keys live. which-key v2's `register` API is no longer used; v3's `add` is.

### Why `delete` and `rename` have no keymap

`delete` and `rename` are missing because they need a name:
`:Session delete <name>` has nothing to receive from a bare keypress. It is
not about them being destructive — `:Session save` overwrites just as readily
and is mappable. `load_tab`, `save_layout` and `load_layout` need a name too;
their key opens the command's help, which asks for it. `stale`,
`delete-stale` and the `marks` subcommands not listed above have no
keymap name.

Setting `keymaps.delete` says so explicitly rather than reporting an unknown
key, since it is a real subcommand and not a typo. Use `picker`
(`:SessionLoad`) or the commands directly.

## User commands

One command, `:Session <subcommand>` (built via
[`lib.nvim.bindings.usercmd.composer`](https://github.com/WKDSteve/lib.nvim), with
`<Tab>` completion), plus a standalone `:LastSession` convenience command.

| Command                | Purpose |
|--------------------------|---------|
| `:Session save [name]`     | Save a session (tab-completes to overwrite an existing one) |
| `:Session save-timestamp`   | Save with a timestamp suffix |
| `:Session load [name]`     | Load a session |
| `:Session delete <name>`   | Delete a session by name |
| `:Session rename <old> <new>` | Rename a session |
| `:Session list`            | List all saved sessions |
| `:Session current`         | Print the active session name |
| `:Session stale`           | List saved sessions whose recorded branch no longer exists |
| `:Session delete-stale`    | Delete every stale session, after one confirm for the whole batch |
| `:Session chip-toggle`     | Show/hide the corner chip on demand |
| `:Session toggle-track [name]` | Toggle git `skip-worktree` on a session file, so named sessions can live in a config repo without being committed on machines where the paths don't exist |
| `:Session save-tab [name]` | Save only the current tab's window layout, stored separately under `root/.tabs/` (see [Session Scoping](session-scoping.md)) |
| `:Session load-tab <name>` | Load a tab session into a new tab, leaving other tabs untouched |
| `:Session save-layout <name>` | Save the current window-split structure only, no buffers/files |
| `:Session load-layout <name>` | Rebuild a saved window-split layout in the current tab; every pane shows the current buffer |
| `:LastSession`             | Load the session named "last" (`default_name`) — the snapshot every exit writes (`save_last`), so `nvim +LastSession` works without CLI-arg quoting; with no `last` yet it resolves like a bare `:Session load` |
| `:SessionLoad`             | Open a session picker with live preview (Snacks.picker or Telescope) — see [Picker Integration](picker.md) |
| `:Session marks [menu [kind]]` | The mark list in a picker or the editable float — see [Marks](marks.md) |
| `:Session marks add [path] [--front] [--permanent]` | Mark a file (current buffer by default, or for a lone `.`) |
| `:Session marks remove [path]` | Unmark |
| `:Session marks pin [path] [--front]` / `unpin [path]` | A runtime default, and its undo |
| `:Session marks defaults sync` / `reset` | Top the list up with the defaults, or rebuild it from them |
| `:Session marks select <n>` / `preview <n>` | Jump to, or preview, entry `n` |
| `:Session marks list` / `debug` | Print the list, or dump it with scope and store path |
| `:Session marks import-harpoon [bucket]` | Take over a harpoon v2 list |

All defined in `lua/sessions/bindings/usercmds/init.lua`; registered
unconditionally by `setup()` — the `marks` routes too, which answer with one
line when `marks.enable` is off. Session-name arguments (`save`/`load`/`delete`/
`rename`/`toggle-track`) tab-complete dynamically from the current list of
saved sessions; `save-tab`/`load-tab` and `save-layout`/`load-layout`
tab-complete from their own separate name lists.

## Autocommands

### Events this plugin fires

| Event (`User`) | When | `ev.data` |
| --- | --- | --- |
| `SessionsSavePost` | After a session or tab snapshot was written (not for the `last` snapshot at exit), next to `hooks.on_save` | `{ name, path, tab, root?, root_remap? }` |
| `SessionsLoadPost` | After a session or tab snapshot was sourced, next to `hooks.on_load` | `{ name, path, tab, root?, root_remap? }` |
| `SessionsRenamePost` | After `:Session rename` moved the session file and this plugin's own sidecars | `{ old_name, old_path, name, path }` |
| `SessionsDeletePost` | After `:Session delete` removed the session file and this plugin's own sidecars | `{ name, path }` |

`tab` is `true` for `save-tab`/`load-tab`. A listener that raises does not fail the save or load.
`root` is set only with `relative_paths`: the directory the session's paths were made relative to (save)
or re-anchored to (load). `root_remap` is a copy of the configured table, present only when it is not
empty. Both let a plugin with its own sidecar store paths as portably as the session file does
(see [Portability](portability.md#sidecars-of-other-plugins)).
Any number of plugins can listen; nothing has to be registered. The rename and delete events let a plugin
that keeps its own sidecar (`.<name>.<what>.json`) move or remove it; a failed rename or delete fires nothing.

### Autocommands this plugin creates

| Group | Events | Purpose |
| --- | --- | --- |
| `SessionsNvim` | `DirChanged` | Forget the tracked current session on `:cd` |
| `SessionsNvim` | `VimEnter` | Autoload the session (`autoload`), and seed the marks list once (`marks.enable`) |
| `SessionsNvim` | `VimLeavePre` | Autosave (`autosave`), snapshot as `last` (`save_last`), flush pending mark positions (`marks.enable`) |
| `SessionsNvim` | `BufAdd`, `BufDelete`, `WinNew`, `WinClosed`, `TabNewEntered`, `TabClosed` | Mark the session dirty for the statusline (only with `autosave`) |
| `SessionsNvim` | `BufLeave` | Record the cursor position of a marked file (`marks.enable`) |
| (none) | `DirChanged` `global` | While a session is sourced, to notice that its script left the session's folder; removed right after |
| `SessionsMarksMenu` | `TextChanged`, `TextChangedI`, `BufWriteCmd`, `BufLeave`, `WinClosed` | Buffer-local in the marks menu: mark the pins, apply on `:w` and on leaving |

Saving a session also fires Neovim's own `SessionWritePost`, once the file is in its place.

## Autocmds

`lua/sessions/bindings/autocmds/init.lua` wires the autosave-on-exit and (if enabled)
autoload-on-enter behavior described in
[Configuration](configuration.md#configuration) — see that file for the
exact `autoload`/`autosave` semantics.

With `marks.enable = true` it adds three more: `BufLeave` records the cursor
position of a marked file (debounced by `marks.context_debounce_ms`),
`VimLeavePre` flushes what is still pending, and a one-shot `VimEnter`
(at once when the plugin is loaded later) seeds the list the first time its store is created — from a harpoon list
when `marks.import_harpoon` finds one, else from `marks.defaults`.
