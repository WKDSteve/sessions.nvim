---@module 'sessions.treeview'
---@brief Save and restore what the file tree showed: its root, the view on screen and the open folders.
---@description
--- `:mksession` cannot carry a tree window (its buffer is `nofile`, and `sessions.core` closes it before
--- the session is written), so a restored session came back without the tree, or with a tree at the
--- working directory and every folder closed. This module writes what the tree showed to a hidden
--- `.{name}.tree.json` next to the session file (the convention of `sessions.buforder` and
--- `sessions.pins`) and puts it back after the session was sourced. A save in the middle of work
--- closes the tree too; `sessions.core` shows it again at once from the state it just captured.
---
--- Which tree: the own tree of filetree.nvim (`adapter = "native"`), the one with views (files,
--- buffers, git, the views other plugins register). Read and written through filetree.nvim's public
--- adapter (`require("filetree").adapter()`: `is_open`, `get_root_path`, `get_expanded_paths`,
--- `set_root`, `expand_paths`, `open_cwd`) and, for the view, `adapter.get_view` / `adapter.show_view`
--- when the adapter has them, else the feature `source_switcher` (`current` / `switch`), else the
--- buffer variable `filetree_view` (read only). What is open in a view of other sources (the groups of
--- the buffers, of git, of the tests) goes through `adapter.get_open_nodes` / `adapter.set_open_nodes`,
--- when the adapter has both; an older filetree.nvim has neither, and the field is left out. An
--- adapter that also has `knows_open_nodes` tells a view nothing is known of (nil) from one with
--- everything closed (an empty list): then every list is kept, also an empty one.
---
--- One place per session: filetree.nvim's own `session` feature keeps root and open folders per
--- PROJECT and knows nothing of the view. Before it restores, this module tells that feature to step
--- back (`feature("session").skip_restore()`), so the named session wins. A filetree.nvim that has no
--- `skip_restore` yet cannot be told: there, leave its `session` feature off (its default), or the two
--- restore over each other.
---
--- Soft in both directions. `capture` never loads filetree.nvim (a tree that was never opened has
--- nothing to save); `restore` loads it only when the session has a tree sidecar, that is when a tree
--- was open at the time of the save. A sidecar is untrusted data: every field is checked before it
--- reaches the tree.

require("sessions.@types")

local fn = vim.fn

local M = {}

---At most this many tabs get their tree back.
M.MAX_TABS = 64

---At most this many open folders are saved and restored.
M.MAX_EXPANDED = 5000

---At most this many views carry open nodes, and at most this many nodes per view.
M.MAX_VIEWS = 64
M.MAX_OPEN_NODES = 5000

---An id longer than this is not one a tree hands out.
local MAX_ID_LEN = 4096

---@class Sessions.TreeState
---@field v integer            Format version (1).
---@field adapter string       "native".
---@field root? string         The root folder of the tree.
---@field view? string         The view on screen ("files", "buffers", "git", ...).
---@field expanded string[]    The open folders of the files view.
---@field open_nodes? table<string, (string|number)[]>  Per view of other sources: the ids of its open nodes, top to bottom.
---@field tabs? Sessions.TreeState[]  With a tree in another tab: one state per such tab (see `capture_tabs`).
---@field tab? integer        In `tabs`, on disk: the number of the tab.
---@field handle? integer     In `tabs`, in memory: the tabpage.

---@internal
---Whether `name` is the name of a view: a word, handed to the tree as a name and never run.
---@param name any
---@return boolean
local function is_view_name(name)
  return type(name) == "string" and #name <= 64 and name:match("^[%w_.:-]+$") ~= nil
end

---@internal
---The ids of `list` that can be written down and handed back: strings and numbers, capped.
---@param list any
---@return (string|number)[]
local function clean_ids(list)
  local out = {}
  if type(list) ~= "table" then
    return out
  end
  for _, id in ipairs(list) do
    if #out >= M.MAX_OPEN_NODES then
      break
    end
    local kind = type(id)
    -- a number JSON can carry: one that is not finite would fail the write of the whole sidecar
    local finite = kind == "number" and id == id and id ~= math.huge and id ~= -math.huge
    if finite or (kind == "string" and #id <= MAX_ID_LEN and not id:find("%z")) then
      out[#out + 1] = id
    end
  end
  return out
end

---@internal
---@param session_path string
---@return string
local function sidecar_path(session_path)
  local dir = fn.fnamemodify(session_path, ":h")
  local base = fn.fnamemodify(session_path, ":t:r")
  return dir .. "/." .. base .. ".tree.json"
end
M.sidecar_path = sidecar_path

---@internal
---The adapter of a filetree.nvim that is set up on its own tree, or nil.
---@param filetree table|nil  the module `filetree`
---@return table|nil adapter
local function native_adapter(filetree)
  if type(filetree) ~= "table" or type(filetree.adapter) ~= "function" then
    return nil
  end
  local ok, adapter = pcall(filetree.adapter)
  if not ok or type(adapter) ~= "table" or adapter.name ~= "native" then
    return nil
  end
  return adapter
end

---@internal
---@param filetree table
---@return table|nil switcher  the feature `source_switcher`, when it is active
local function switcher_of(filetree)
  if type(filetree.feature) ~= "function" then
    return nil
  end
  local ok, feature = pcall(filetree.feature, "source_switcher")
  return ok and type(feature) == "table" and feature or nil
end

---@internal
---The view the tree shows.
---@param filetree table
---@param adapter table
---@return string|nil
local function current_view(filetree, adapter)
  local view
  if type(adapter.get_view) == "function" then
    local ok, name = pcall(adapter.get_view)
    view = ok and name or nil
  end
  if type(view) ~= "string" then
    local switcher = switcher_of(filetree)
    if switcher and type(switcher.current) == "function" then
      local ok, name = pcall(switcher.current)
      view = ok and name or nil
    end
  end
  if type(view) ~= "string" and type(adapter.get_bufnr) == "function" then
    local ok, buf = pcall(adapter.get_bufnr)
    if ok and type(buf) == "number" and vim.api.nvim_buf_is_valid(buf) then
      view = vim.b[buf].filetree_view
    end
  end
  return type(view) == "string" and view ~= "" and view or nil
end

---@internal
---The names of the views whose open nodes the last restore set. A view nobody registered yet (its
---plugin is set up later) is not among the views of the tree, but the tree keeps what was set for it:
---the next save asks for these names too, so their open nodes are not lost by saving before that
---plugin came.
---@type table<string, true>
local restored_names = {}

---@internal
---The open nodes of the views of other sources, or nil when the tree cannot say (an older
---filetree.nvim) or there is nothing to keep.
---
---An adapter with `knows_open_nodes` answers nil for a view nothing is known of (never shown,
---nothing set) and a list for the others, also an empty one: everything closed. Exactly the lists are
---kept.
---
---An adapter without it answers an empty list for a view that was never shown as well. Setting an
---empty list closes the heads a view opens by itself, so there an empty list is kept only for the
---view on screen (that one was shown, for sure); the others come back as the tree draws them.
---@param adapter table
---@param on_screen string|nil
---@return table<string, (string|number)[]>|nil
local function open_nodes_of(adapter, on_screen)
  -- both or neither: what cannot be set again is not worth a field in the file
  if type(adapter.get_open_nodes) ~= "function" or type(adapter.set_open_nodes) ~= "function" then
    return nil
  end
  local tells_unknown = type(adapter.knows_open_nodes) == "function"
  local names, seen = {}, {}
  ---@param name any
  local function add(name)
    if is_view_name(name) and name ~= "files" and not seen[name] and #names < M.MAX_VIEWS then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  add(on_screen)
  -- `package.loaded`: with the own tree open this module is loaded; saving loads nothing
  local native = package.loaded["filetree.native"]
  if type(native) == "table" and type(native.views) == "function" then
    local ok, specs = pcall(native.views)
    if ok and type(specs) == "table" then
      for _, spec in ipairs(specs) do
        add(type(spec) == "table" and spec.name or nil)
      end
    end
  end
  if tells_unknown then
    local kept = vim.tbl_keys(restored_names)
    table.sort(kept)
    for _, name in ipairs(kept) do
      add(name)
    end
  end
  local out, any = {}, false
  for _, name in ipairs(names) do
    local ok, ids = pcall(adapter.get_open_nodes, name)
    if ok and type(ids) == "table" then
      local clean = clean_ids(ids)
      if tells_unknown or #clean > 0 or name == on_screen then
        out[name] = clean
        any = true
      end
    end
  end
  return any and out or nil
end

---What the tree shows right now, or nil when there is nothing to save: filetree.nvim was never
---loaded, it drives another tree plugin, or its tree is closed. Call it BEFORE the session's
---blacklisted buffers are wiped: the tree buffer is one of them.
---@return Sessions.TreeState|nil
function M.capture()
  -- `package.loaded`, not `require`: saving a session must not load a plugin
  local filetree = package.loaded["filetree"]
  local adapter = native_adapter(filetree)
  if not adapter or type(adapter.is_open) ~= "function" then
    return nil
  end
  local ok, open = pcall(adapter.is_open)
  if not ok or not open then
    return nil
  end
  ---@type Sessions.TreeState
  local state = { v = 1, adapter = "native", expanded = {} }
  if type(adapter.get_root_path) == "function" then
    local root_ok, root = pcall(adapter.get_root_path)
    if root_ok and type(root) == "string" and root ~= "" then
      -- a real folder: `$NAME` in it is its name, not a variable
      state.root = vim.fs.normalize(root, { expand_env = false })
    end
  end
  state.view = current_view(filetree, adapter)
  if type(adapter.get_expanded_paths) == "function" then
    local exp_ok, expanded = pcall(adapter.get_expanded_paths)
    if exp_ok and type(expanded) == "table" then
      for _, path in ipairs(expanded) do
        if type(path) == "string" and #state.expanded < M.MAX_EXPANDED then
          state.expanded[#state.expanded + 1] = vim.fs.normalize(path, { expand_env = false })
        end
      end
    end
  end
  state.open_nodes = open_nodes_of(adapter, state.view)
  return state
end

---What the trees of all tabs show (filetree.nvim has one per tab). With no tree but the current tab's this is what
---`capture` returns. Else `tabs` holds one state per tab with a tree, its `handle` the tabpage; the fields beside it
---are the current tab's (or the first one's), for a reader that knows one tree only.
---@return Sessions.TreeState|nil
function M.capture_tabs()
  if not package.loaded["filetree"] then
    return nil
  end
  local current = vim.api.nvim_get_current_tabpage()
  local tabs, own = {}, nil
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    local state = vim.api.nvim_win_call(vim.api.nvim_tabpage_get_win(tab), M.capture)
    if state then
      state.handle = tab
      tabs[#tabs + 1] = state
      own = tab == current and state or own
    end
  end
  if #tabs == 0 or (#tabs == 1 and own) then
    return own
  end
  local all = vim.tbl_extend("force", {}, own or tabs[1])
  all.tabs = tabs
  return all
end

---@internal
---`state` as it goes to disk: a tabpage handle means nothing to the next Neovim, its number does. A tab closed since
---the capture is left out.
---@param state table
---@return table
local function numbered(state)
  if not state.tabs then
    return state
  end
  local out = vim.tbl_extend("force", {}, state)
  out.handle, out.tabs = nil, {}
  for _, entry in ipairs(state.tabs) do
    if vim.api.nvim_tabpage_is_valid(entry.handle) then
      local copy = vim.tbl_extend("force", {}, entry)
      copy.handle, copy.tab = nil, vim.api.nvim_tabpage_get_number(entry.handle)
      out.tabs[#out.tabs + 1] = copy
    end
  end
  return out
end

---Write `state` to the sidecar of `session_path`; without a state the sidecar of an earlier save is
---removed (the tree was closed this time, and must not come back from an older save).
---@param session_path string
---@param state Sessions.TreeState|nil
---@return boolean wrote
---@return string|nil err  `"<sidecar path>: <reason>"` when the write failed
function M.save(session_path, state)
  local path = sidecar_path(session_path)
  if type(state) ~= "table" then
    os.remove(path)
    return false
  end
  return require("sessions.util.sidecar").write(path, numbered(state))
end

---@internal
---A sidecar as read from disk, with everything dropped that is not what `capture` writes.
---@param data any
---@return Sessions.TreeState|nil
local function checked(data)
  if type(data) ~= "table" or data.adapter ~= "native" then
    return nil
  end
  ---@type Sessions.TreeState
  local state = { v = 1, adapter = "native", expanded = {} }
  if type(data.root) == "string" and data.root ~= "" and not data.root:find("%z") then
    state.root = data.root
  end
  -- a view name is a word: it is handed to the tree as a name, never run
  if is_view_name(data.view) then
    state.view = data.view
  end
  if type(data.open_nodes) == "table" then
    local names = {}
    for name, ids in pairs(data.open_nodes) do
      if is_view_name(name) and name ~= "files" and type(ids) == "table" then
        names[#names + 1] = name
      end
    end
    -- in a fixed order, so a file with more views than the cap keeps the same ones every time
    table.sort(names)
    for i = 1, math.min(#names, M.MAX_VIEWS) do
      state.open_nodes = state.open_nodes or {}
      state.open_nodes[names[i]] = clean_ids(data.open_nodes[names[i]])
    end
  end
  if type(data.expanded) == "table" then
    for _, path in ipairs(data.expanded) do
      if #state.expanded >= M.MAX_EXPANDED then
        break
      end
      if type(path) == "string" and path ~= "" and not path:find("%z") then
        state.expanded[#state.expanded + 1] = path
      end
    end
  end
  return state
end

---Show the tree again as the session saved it: open it at the saved root, open the saved folders,
---set the open nodes of the other views, switch to the saved view. A no-op without a sidecar, without filetree.nvim, or when filetree.nvim
---is not set up on its own tree. The window that had the focus keeps it. See `M.apply`.
---@param session_path string
---@return boolean applied
function M.restore(session_path)
  return M.apply(require("lib.nvim.fs.json").read(sidecar_path(session_path)))
end

---@internal
---Show the tree of the current tab as `state` describes it; it is checked here.
---@param state any
---@return boolean applied
local function apply_here(state)
  state = checked(state)
  if not state then
    return false
  end
  -- the session had a tree open: now filetree.nvim may be loaded
  local ok, filetree = pcall(require, "filetree")
  local adapter = ok and native_adapter(filetree) or nil
  if not adapter then
    return false
  end
  -- filetree.nvim's own per-project restore steps back: it would run a moment after the tree is
  -- attached and put its root and folders over the ones of this session. Soft: the feature is off
  -- by default (nil then), and an older filetree.nvim has no `skip_restore`.
  if type(filetree.feature) == "function" then
    local feature_ok, feature = pcall(filetree.feature, "session")
    if feature_ok and type(feature) == "table" and type(feature.skip_restore) == "function" then
      pcall(feature.skip_restore)
    end
  end
  local win = vim.api.nvim_get_current_win()
  local opened = false
  if state.root and fn.isdirectory(state.root) == 1 and type(adapter.set_root) == "function" then
    pcall(adapter.set_root, state.root)
  end
  if type(adapter.open_cwd) == "function" then
    local open_ok, result = pcall(adapter.open_cwd)
    opened = open_ok and result ~= false
  end
  if not opened then
    return false
  end
  if #state.expanded > 0 and type(adapter.expand_paths) == "function" then
    pcall(adapter.expand_paths, state.expanded)
  end
  -- before the view is shown: a view that is not on screen yet takes its open nodes over when it is,
  -- and is drawn once. A view nobody registered (yet) is kept by a tree that can, for the plugin that
  -- is set up later, and refused by name by an older one.
  if state.open_nodes and type(adapter.set_open_nodes) == "function" then
    local names = vim.tbl_keys(state.open_nodes)
    table.sort(names)
    for _, name in ipairs(names) do
      -- true also for a view nobody registered yet, with a tree that keeps the ids for it
      local set_ok, kept = pcall(adapter.set_open_nodes, name, state.open_nodes[name])
      if set_ok and kept == true then
        restored_names[name] = true
      end
    end
  end
  if state.view and state.view ~= "files" then
    if type(adapter.show_view) == "function" then
      pcall(adapter.show_view, state.view)
    else
      local switcher = switcher_of(filetree)
      if switcher and type(switcher.switch) == "function" then
        -- a view that no longer exists (its plugin is gone) is refused by name; the files stay
        pcall(switcher.switch, state.view, { keep_focus = true })
      end
    end
  end
  if vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_set_current_win, win)
  end
  return true
end

---Show the tree (or, with `tabs`, the tree of each tab) as `state` describes it (what `capture` or `capture_tabs`
---returned, or a sidecar as read from disk: it is checked here either way). The current tab stays current.
---`sessions.core` calls it right after a save in the middle of work, which closed the trees with the other `nofile`
---buffers.
---@param state any
---@return boolean applied
function M.apply(state)
  if type(state) ~= "table" then
    return false
  end
  local tabs = type(state.tabs) == "table" and state.tabs or nil
  -- what the last restore set is remembered for all tabs of this one together
  for _, entry in ipairs(tabs or { state }) do
    if type(entry) == "table" and type(entry.open_nodes) == "table" then
      restored_names = {}
      break
    end
  end
  if not tabs then
    return apply_here(state)
  end
  local back = vim.api.nvim_get_current_tabpage()
  local pages = vim.api.nvim_list_tabpages()
  local applied = false
  for i = 1, math.min(#tabs, M.MAX_TABS) do
    local entry = tabs[i]
    if type(entry) == "table" then
      local tab = pages[entry.tab]
      if type(entry.handle) == "number" then
        tab = entry.handle
      end
      if
        tab
        and vim.api.nvim_tabpage_is_valid(tab)
        and pcall(vim.api.nvim_set_current_tabpage, tab)
      then
        applied = apply_here(entry) or applied
      end
    end
  end
  if vim.api.nvim_tabpage_is_valid(back) then
    pcall(vim.api.nvim_set_current_tabpage, back)
  end
  return applied
end

---Remove the sidecar for `session_path` (session deleted).
---@param session_path string
function M.delete(session_path)
  os.remove(sidecar_path(session_path))
end

---Move the sidecar alongside a renamed session file.
---@param old_path string
---@param new_path string
---@return boolean ok
---@return string|nil err
function M.rename(old_path, new_path)
  return require("sessions.util.sidecar").rename(sidecar_path(old_path), sidecar_path(new_path))
end

return M
