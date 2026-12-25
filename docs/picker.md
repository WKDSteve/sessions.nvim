# Picker Integration

`:SessionLoad` opens a session picker with live preview — backed by
[Snacks.picker](https://github.com/folke/snacks.nvim) if available,
otherwise [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim).
With pickers.nvim set to one of the two, that one goes first.
Neither is a hard dependency: if you have neither installed, `:SessionLoad`
just prints an error telling you so; every other `:Session` command works
without them.

```vim
:SessionLoad
```

Or from Lua: `require("sessions").pick()`.

- The currently active session is marked with `*` in the list.
- The preview pane shows the buffer list, save timestamp, branch, and cwd
  from the session's [metadata](metadata.md) (blank if `metadata = false`).
- `<CR>` loads the selected session.
- `<C-d>` deletes the selection — multi-select first (`<Tab>` in
  Telescope; check your Snacks.picker multi-select mapping) to delete
  several sessions at once. Asks for a single yes/no confirmation naming
  every session about to be removed before anything is deleted.

Which backend is used is decided automatically: Snacks first, then
Telescope. There's no config option of sessions.nvim for it: the `engine` of
[pickers.nvim](https://github.com/WKDSteve/pickers.nvim) puts Snacks or
Telescope in front, when that one is installed (this needs a lib.nvim with
`pick.auto`). With another engine there (`auto`, `fzf`, `native`) the order
stays: this list has no fzf-lua form.
