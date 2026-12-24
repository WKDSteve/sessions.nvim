---@module 'sessions.layout'
--- Window-layout snapshots: capture/restore the split structure only (row
--- vs. col arrangement + sizes), independent of full sessions and without
--- touching buffers/files. Applied on top of whatever is currently open.

local api = vim.api
local fn = vim.fn

---@class SessionsLayout
local M = {}

---@internal
---@param cfg Sessions.Config
---@return string
local function layouts_dir(cfg)
  return cfg.root .. "/layouts"
end

---@internal
---@param cfg Sessions.Config
---@param name string
---@return string
local function layout_path(cfg, name)
  return layouts_dir(cfg) .. "/" .. name .. ".json"
end

---@internal
--- Walk winlayout()'s tree, replacing each `{"leaf", winid}` with
--- `{"leaf", {width=.., height=..}}` — winids don't survive a restart, sizes do.
---@param node any[]
---@return any[]
local function capture(node)
  if node[1] == "leaf" then
    local winid = node[2]
    return {
      "leaf",
      { width = api.nvim_win_get_width(winid), height = api.nvim_win_get_height(winid) },
    }
  end
  local kind, children = node[1], node[2]
  local out = {}
  for i, child in ipairs(children) do
    out[i] = capture(child)
  end
  return { kind, out }
end

---Capture the current tab's window layout (not its buffers) as `name`.
---@param name string
---@return boolean ok
---@return string path_or_err
---@see sessions.core
function M.save(name)
  if type(name) ~= "string" or name == "" then
    return false, "layout name required"
  end
  local cfg = require("sessions.config").cfg
  local tree = capture(vim.fn.winlayout())
  local path = layout_path(cfg, name)
  local ok, err = require("lib.nvim.fs.json").write(path, tree)
  if not ok then
    return false, "failed to write: " .. path .. " (" .. tostring(err) .. ")"
  end
  return true, path
end

---@internal
--- Split `winid`'s area into `count` sibling windows arranged as `kind`
--- ("row" = left-to-right via vsplit, "col" = top-to-bottom via split),
--- returning the resulting window ids in order.
---@param kind string
---@param winid integer
---@param count integer
---@return integer[]
local function split_children(kind, winid, count)
  api.nvim_set_current_win(winid)
  local wins = { winid }
  for i = 2, count do
    vim.cmd(kind == "row" and "rightbelow vsplit" or "rightbelow split")
    wins[i] = api.nvim_get_current_win()
  end
  return wins
end

---@internal
--- Recursively reconstruct `node` starting from `winid`, collecting each
--- resulting leaf window + its saved size into `out` for sizing once the
--- whole tree exists (sizing mid-build gets clobbered by later splits).
---@param node any[]
---@param winid integer
---@param out { win: integer, size: table }[]
local function build(node, winid, out)
  if node[1] == "leaf" then
    out[#out + 1] = { win = winid, size = type(node[2]) == "table" and node[2] or {} }
    return
  end
  local kind, children = node[1], node[2]
  local wins = split_children(kind, winid, #children)
  for i, child in ipairs(children) do
    build(child, wins[i], out)
  end
end

---@internal
---Whether `node` is a shape `build()` can walk without erroring: a `"leaf"`
---(any second element, it is only ever read as a size table), or a `"row"`/
---`"col"` whose second element is a non-empty array of valid nodes.
---
---`type(tree) ~= "table"` alone let `{}`/`[]` (valid JSON, decoded by
---`vim.json.decode`) through, since an empty table passes that check too. Both
---then hit `node[1] == "leaf"` as false, fell into the split branch with
---`children = nil`, and `#children` raised `attempt to get length of a nil
---value` -- so a truncated or otherwise-valid-but-wrong JSON file crashed
---`build()` instead of returning the "corrupt or missing layout file" this
---function promises one line above.
---@param node any
---@return boolean
local function is_valid_node(node)
  if type(node) ~= "table" then
    return false
  end
  if node[1] == "leaf" then
    return true
  end
  if node[1] ~= "row" and node[1] ~= "col" then
    return false
  end
  local children = node[2]
  if type(children) ~= "table" or #children == 0 then
    return false
  end
  for _, child in ipairs(children) do
    if not is_valid_node(child) then
      return false
    end
  end
  return true
end

---Restore a saved layout into the current tab, splitting whatever buffer(s)
---are currently open rather than touching what files are loaded.
---@param name string
---@return boolean ok
---@return string path_or_err
function M.restore(name)
  local cfg = require("sessions.config").cfg
  local path = layout_path(cfg, name)
  local tree, err = require("lib.nvim.fs.json").read(path)
  if not is_valid_node(tree) then
    return false, "corrupt or missing layout file: " .. path .. " (" .. tostring(err) .. ")"
  end

  pcall(function()
    vim.cmd("silent! only!")
  end)

  -- `build()` recurses into split_children(), which throws (e.g. `E36: Not
  -- enough room`) when the saved tree has more windows than the terminal can
  -- fit -- a real possibility since `only!` above already collapsed to one
  -- window. Every other editor call in this function is pcall-guarded; this
  -- one was the exception, which let a raw traceback escape the documented
  -- `boolean, string` contract instead of a clean `false, err`.
  local out = {}
  local build_ok, build_err = pcall(build, tree, api.nvim_get_current_win(), out)
  if not build_ok then
    return false, "failed to rebuild layout: " .. path .. " (" .. tostring(build_err) .. ")"
  end

  -- Two passes, not one: setting window N's width/height redistributes
  -- space among its row/col siblings, which can quietly undo a size already
  -- applied to an earlier sibling in the same pass. A second pass corrects
  -- what the first pass's later entries perturbed in its earlier ones -- not
  -- a proof of convergence for arbitrarily deep nesting, but a real
  -- improvement over one pass for the common 2-4 window layouts this is
  -- actually used for.
  for _ = 1, 2 do
    for _, entry in ipairs(out) do
      if entry.size.width then
        pcall(api.nvim_win_set_width, entry.win, entry.size.width)
      end
    end
    for _, entry in ipairs(out) do
      if entry.size.height then
        pcall(api.nvim_win_set_height, entry.win, entry.size.height)
      end
    end
  end

  return true, path
end

---@return string[]  Absolute paths to saved layout .json files
function M.list()
  local cfg = require("sessions.config").cfg
  local dir = layouts_dir(cfg)
  if fn.isdirectory(dir) == 0 then
    return {}
  end
  -- globpath reads its first argument as a pattern, not a path: an 8.3 short
  -- component in cfg.root (e.g. Windows' %TEMP% for a long profile name)
  -- contains a literal "~", which glob then tries to resolve as a
  -- home-directory reference and silently returns an empty list for.
  -- `true`: whatever 'wildignore' says, these are files of this plugin.
  local files = fn.globpath(require("lib.nvim.fs.globbable")(dir), "*.json", true, true)
  table.sort(files)
  return files
end

---@param name string
---@return boolean ok
---@return string|nil path_or_err
function M.delete(name)
  local cfg = require("sessions.config").cfg
  local path = layout_path(cfg, name)
  if fn.filereadable(path) == 0 then
    return false, "layout not found: " .. name
  end
  local ok = os.remove(path)
  if not ok then
    return false, "failed to delete: " .. path
  end
  return true, path
end

return M
