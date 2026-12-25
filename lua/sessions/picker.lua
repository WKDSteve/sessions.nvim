---@module 'sessions.picker'
---@brief :SessionLoad — session picker with live preview (buffer list + timestamp
---@description
--- + branch, from metadata) and multi-select delete. Backed by
--- Snacks.picker or telescope.nvim, whichever is available, Snacks first unless
--- pickers.nvim is set to telescope —
--- neither is a hard dependency; :SessionLoad just errors out with a clear
--- message if neither is installed.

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
---Snacks.picker backend for M.pick(); no-op (returns false) if snacks.nvim
---or its picker module isn't installed.
---@return boolean handled
local function pick_snacks()
  local ok, Snacks = pcall(require, "snacks")
  if not ok or not Snacks.picker then
    return false
  end

  local items = {}
  for i, it in ipairs(collect()) do
    items[i] = {
      idx = i,
      text = it.name,
      name = it.name,
      current = it.current,
      preview = { text = table.concat(preview_lines(it), "\n") },
    }
  end

  Snacks.picker.pick({
    title = "Sessions",
    items = items,
    format = function(item)
      local mark = item.current and "* " or "  "
      return { { mark .. item.name, item.current and "SnacksPickerSpecial" or "Normal" } }
    end,
    confirm = function(picker, item)
      picker:close()
      if item then
        load(item.name)
      end
    end,
    actions = {
      sessions_delete = function(picker)
        local sel = picker:selected({ fallback = true })
        if #sel == 0 then
          return
        end
        local names = {}
        for _, it in ipairs(sel) do
          names[#names + 1] = it.name
        end

        confirm_delete(names, function(yes)
          if not yes then
            return
          end
          local deleted = do_delete(names)
          if #deleted == 0 then
            return
          end

          local kept = {}
          for _, it in ipairs(picker.opts.items) do
            if not vim.tbl_contains(deleted, it.name) then
              kept[#kept + 1] = it
            end
          end
          picker.opts.items = kept
          picker:refresh()
        end)
      end,
    },
    win = {
      input = { keys = { ["<C-d>"] = { "sessions_delete", mode = { "n", "i" } } } },
      list = { keys = { ["<C-d>"] = "sessions_delete" } },
    },
  })
  return true
end

---@internal
---Telescope.nvim backend for M.pick(); no-op (returns false) if
---telescope.nvim isn't installed.
---@return boolean handled
local function pick_telescope()
  local ok = pcall(require, "telescope")
  if not ok then
    return false
  end

  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local previewers = require("telescope.previewers")

  local function open()
    pickers
      .new({}, {
        prompt_title = "Sessions",
        finder = finders.new_table({
          results = collect(),
          entry_maker = function(it)
            return {
              value = it,
              display = (it.current and "* " or "  ") .. it.name,
              ordinal = it.name,
            }
          end,
        }),
        sorter = conf.generic_sorter({}),
        previewer = previewers.new_buffer_previewer({
          define_preview = function(self, entry)
            vim.api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, preview_lines(entry.value))
          end,
        }),
        attach_mappings = function(prompt_bufnr, map)
          -- What is selected in THIS picker, nil until its list is there. action_state.get_selected_entry() is one global
          -- for all pickers and still names the entry of the last one until then.
          local function selected_entry()
            local picker = action_state.get_current_picker(prompt_bufnr)
            return picker and picker:get_selection()
          end

          actions.select_default:replace(function()
            local entry = selected_entry()
            actions.close(prompt_bufnr)
            if entry then
              load(entry.value.name)
            end
          end)

          -- Multi-select toggling (<Tab>/<S-Tab>) uses Telescope's own
          -- defaults; only the delete action is custom here.
          local function delete_selected()
            local picker = action_state.get_current_picker(prompt_bufnr)
            local sel = picker:get_multi_selection()
            if #sel == 0 then
              local cur = selected_entry()
              if cur then
                sel = { cur }
              end
            end
            if #sel == 0 then
              return
            end

            local names = {}
            for _, entry in ipairs(sel) do
              names[#names + 1] = entry.value.name
            end
            actions.close(prompt_bufnr)
            confirm_delete(names, function(yes)
              if yes then
                do_delete(names)
              end
              open()
            end)
          end

          map("i", "<C-d>", delete_selected)
          map("n", "<C-d>", delete_selected)

          return true
        end,
      })
      :find()
  end

  open()
  return true
end

---@type table<string, fun(): boolean>
local BACKENDS = { snacks = pick_snacks, telescope = pick_telescope }

---The backends of this list, best first: Snacks, then Telescope, with the engine set in pickers.nvim in front when it
---is one of the two (`lib.nvim.pick.auto`). A lib.nvim without it keeps this order.
---@return string[]
function M.engines()
  local order = { "snacks", "telescope" }
  local has_pick, pick = pcall(require, "lib.nvim.pick")
  if has_pick and type(pick.auto) == "function" then
    return pick.auto(order, { listed = true })
  end
  return order
end

---Open the session picker (Snacks.picker or Telescope, in the order of `M.engines`).
---<CR> loads the selected session; <C-d> deletes the (multi-)selection.
function M.pick()
  if #require("sessions.core").list() == 0 then
    notify().info("no sessions saved yet")
    return
  end
  for _, name in ipairs(M.engines()) do
    if BACKENDS[name]() then
      return
    end
  end
  notify().error(":SessionLoad requires snacks.nvim (with picker) or telescope.nvim")
end

return M
