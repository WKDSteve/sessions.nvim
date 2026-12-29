# Picker Integration

`:SessionLoad` opens a session picker with live preview — a `lib.nvim.pick`
list: the engine of [pickers.nvim](https://github.com/WKDSteve/pickers.nvim)
where it answers, else
lib.nvim's own list, so no picker plugin is needed.

```vim
:SessionLoad
```

Or from Lua: `require("sessions").pick()`.

- The currently active session is marked with `*` in the list.
- The preview pane shows the buffer list, save timestamp, branch, and cwd
  from the session's [metadata](metadata.md) (without it, only the name and a
  "no metadata recorded" note).
- `<CR>` loads the selected session.
- `<C-d>` deletes the selection — multi-select first with `<Tab>` to delete
  several sessions at once. The list closes, a single yes/no confirmation
  names every session about to be removed, and the list opens again on what
  is left.

Which engine is used follows pickers.nvim; without it the list is lib.nvim's
own.
