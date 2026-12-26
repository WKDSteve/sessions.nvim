# What you get with the defaults

| Command | Does |
| --- | --- |
| `:Session save` / `load` | Save or restore, auto-resolved by project and branch |
| `:Session delete` / `rename` | The lifecycle commands most session plugins leave out |
| `:LastSession` | Wherever you left off — every exit writes a `last` snapshot, no manual save needed |
| `:SessionLoad` | The picker: live preview, multi-select delete |
| `:Session save-tab` / `load-tab` | Just the current tab's windows, independent of the rest |
| `:Session save-layout` / `load-layout` | Save a split arrangement and rebuild it in the current tab, without loading files (each pane shows the current buffer) |
| `:Session toggle-track` | Flip `git skip-worktree` on a session file, for syncing named sessions |
| `:Session marks …` | Opt-in (`marks.enable = true`): a numbered list of files to jump to, with pins, defaults and an editable float — see [marks.md](marks.md) |

Keymaps are off by default — [BINDINGS.md](BINDINGS.md) is both the
inventory and the list of what to switch on. Every option, including
`autoload = "ask"` for the y/n prompt on startup, is
[configuration.md](configuration.md).

`require("sessions.statusline").component()` returns the active session name
with a dirty marker when the layout has changed since the last save. See
[statusline.md](statusline.md) for the options and the lualine, heirline and
native wiring.
