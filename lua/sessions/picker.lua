---@module 'sessions.picker'
---@brief :SessionLoad — session picker with live preview (buffer list + timestamp
---@description
--- + branch, from metadata) and multi-select delete. The list is that of
--- `lib.nvim.pick`, so no picker plugin is needed.

---@class SessionsPicker
local M = {}

---@internal
---Graceful fallback if lib.nvim's notify is absent -- see `sessions.util.notify`
---for the shared "create, or fall back" logic.
---@return table
local function notify()
  return require("sessions.util.notify").create("[sessions]")
end

---@internal
---@param name string
---@see sessions.core
local function load(name)
  local ok, err = require("sessions.core").load(name)
  if not ok then
    notify().error("load failed: " .. tostring(err))
  end
end

---@class Sessions.PickerItem
---@field name string
---@field path string
---@field current boolean
---@field meta Sessions.Meta|nil

---@internal
---@return Sessions.PickerItem[]
---@see sessions.core
local function collect()
  local core = require("sessions.core")
  local current = core.current()
  local items = {}
  for _, path in ipairs(core.list()) do
    local name = vim.fn.fnamemodify(path, ":t:r")
    items[#items + 1] = {
      name = name,
      path = path,
      current = (name == current),
      meta = core.metadata(name),
    }
  end
  return items
end

---@internal
---@param item Sessions.PickerItem
---@return string[]
local function preview_lines(item)
  local lines = { "Session: " .. item.name, "" }
  local meta = item.meta
  if meta then
    if meta.saved_at then
      lines[#lines + 1] = "Saved:  " .. meta.saved_at
    end
    if meta.branch then
      lines[#lines + 1] = "Branch: " .. meta.branch
    end
    if meta.cwd then
      lines[#lines + 1] = "Cwd:    " .. meta.cwd
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Buffers:"
    for _, b in ipairs(meta.buffers or {}) do
      lines[#lines + 1] = "  " .. b
    end
  else
    lines[#lines + 1] =
      "(no metadata recorded — enable `metadata = true` for buffer list/timestamp/branch)"
  end
  return lines
end

---@internal
---Delete every name in `names`, reporting exactly what was and wasn't
---removed -- `core.delete` can fail per-name (read-only file, held open by
---another process), and the caller must know which ones actually left disk
---to keep an open picker's item list in sync with reality.
---@param names string[]
---@return string[] deleted  The subset that was actually removed
---@see sessions.core
local function do_delete(names)
  local core = require("sessions.core")
  local n = notify()
  local deleted, failed = {}, {}
  for _, name in ipairs(names) do
    local ok, err = core.delete(name)
    if ok then
      deleted[#deleted + 1] = name
    else
      failed[#failed + 1] = name .. " (" .. tostring(err) .. ")"
    end
  end
  if #deleted > 0 then
    n.info("deleted: " .. table.concat(deleted, ", "))
  end
  if #failed > 0 then
    n.warn("failed to delete: " .. table.concat(failed, ", "))
  end
  return deleted
end

---@internal
---A single confirmation for a bulk/destructive delete (UI-01) -- reuses the
---float the `autoload = "ask"` prompt already ships instead of rolling a
---second one.
---@param names string[]
---@param on_answer fun(yes: boolean)
local function confirm_delete(names, on_answer)
  local question = ("Delete %d session(s): %s?"):format(#names, table.concat(names, ", "))
  require("sessions.bindings.autocmds").float_confirm(question, on_answer)
end

---@internal
---Open the list; again after a delete, on what is left.
---@param pick table lib.nvim.pick
local function open_list(pick)
  local handle, reason = pick.list({
    title = "Sessions",
    items = collect(),
    key = function(item)
      return item.name
    end,
    text = function(item)
      return item.name
    end,
    format = function(item)
      local mark = item.current and "* " or "  "
      return { { mark .. item.name, item.current and "Special" or "Normal" } }
    end,
    preview = function(item)
      return { lines = preview_lines(item) }
    end,
    on_select = function(item)
      load(item.name)
    end,
    actions = {
      delete = {
        key = "<C-d>",
        desc = "delete",
        -- the list closes before the question is asked and opens again on what is left
        fn = function(sel)
          local names = {}
          for _, item in ipairs(sel.items) do
            names[#names + 1] = item.name
          end
          if #names == 0 then
            return
          end
          confirm_delete(names, function(yes)
            if yes then
              do_delete(names)
            end
            if #require("sessions.core").list() > 0 then
              open_list(pick)
            end
          end)
        end,
      },
    },
  })
  if not handle then
    notify().error("the session picker did not open: " .. tostring(reason))
  end
end

---Open the session picker (`lib.nvim.pick`: the engine of pickers.nvim, else lib.nvim's own list).
---<CR> loads the selected session; <C-d> deletes the (multi-)selection.
function M.pick()
  if #require("sessions.core").list() == 0 then
    notify().info("no sessions saved yet")
    return
  end
  local ok, pick = pcall(require, "lib.nvim.pick")
  if not ok or type(pick.list) ~= "function" then
    notify().error(":SessionLoad requires lib.nvim (lib.nvim.pick.list)")
    return
  end
  open_list(pick)
end

return M
