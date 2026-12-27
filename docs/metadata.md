# Metadata

When `metadata = true` a hidden `.{name}.json` is written alongside each
`.vim` file:

```json
{
  "saved_at": "2025-12-31T12:00:00Z",
  "cwd":      "/home/user/myapp",
  "branch":   "feature/login",
  "buffers":  ["/home/user/myapp/src/main.lua"]
}
```

For a session named `state` the file is `.state.session-meta` instead
(`State` too on Windows and macOS): `.state.json` is where sessions.nvim
remembers the last loaded session. Metadata an earlier version left in
`.state.json` is moved over the first time it is read.

`branch` is only populated when `branch_aware` or `project_aware` is enabled
(sessions.git is lazy-loaded and never shells out to `git` otherwise).

Used by `:Session list` for timestamps and branch display. Access it in Lua:
```lua
local meta = require("sessions").metadata("myapp_feature-login")
-- meta.saved_at, meta.branch, meta.buffers, ...
```

## Other sidecars

`.{name}.bufs.json` is a separate companion, written when
`restore_buffer_order = true` (the default) **and** a tabline that keeps an
ordered `vim.t.bufs` list (NvChad's tabufline, …) is in use. It holds each
tabpage's buffer order so `:mksession` — which cannot serialize a tab-local
variable — does not lose it. See
[FEATURES.md](FEATURES.md#tabline-buffer-order-vimtbufs).

Three more follow the same pattern, each only when there is something to
record: `.{name}.pins.json` (`restore_pinned_buffers`), `.{name}.tree.json`
(`restore_tree`) and `.{name}.logviews.json` (`restore_logviews`). All of
them, like the metadata file itself, are moved by `:Session rename` and removed
by `:Session delete`.

A session an earlier version made as `x.pins` (or `.bufs`, `.tree`, `.logviews`)
keeps its metadata in `.x.pins.session-meta`, so that it and the session `x` do
not write over each other. An older `.x.pins.json` with metadata in it is renamed
when it is next read or written.
