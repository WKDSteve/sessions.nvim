---@module 'sessions'
---@brief Entry point for sessions.nvim — setup + public API.
---
--- Minimal usage:
---   require("sessions").setup()
---
--- Every option and its default lives in docs/configuration.md; the full
--- accepted shape is `Sessions.Opts` in sessions/@types.

require("sessions.@types")

---@class SessionsAPI
local M = {}

local _setup_done = false

---Configure and activate sessions.nvim (idempotent).
---@param opts? Sessions.Opts
function M.setup(opts)
  if _setup_done then
    return
  end
  _setup_done = true

  require("sessions.config").setup(opts)

  require("sessions.bindings.usercmds").enable()
  require("sessions.bindings.autocmds").enable()

  local cfg = require("sessions.config").cfg
  -- The numbered mark jumps are templates in the `marks` block: a set one is
  -- bound whether or not there is a `keymaps` table.
  local marks = cfg.marks
  local mark_keys = marks and marks.enable and (marks.select_key or marks.preview_key)
  if cfg.keymaps ~= false or mark_keys then
    -- The group label comes with declaring the keys now; `which_key.enable`
    -- only decides whether it is offered at all.
    require("sessions.bindings.keymaps").attach(
      cfg.keymaps or {},
      not (cfg.which_key and cfg.which_key.enable == false)
    )
  end

  -- A sign on pinned files in a tree view: one entry at lib.nvim's registry, read by filetree.nvim's
  -- own tree when there is one. Registering reads nothing; `tree = false` leaves it out.
  pcall(function()
    local integration = require("sessions.integrations.tree")
    local tree = cfg.tree
    if tree == false then
      integration.unregister()
    else
      integration.register(type(tree) == "table" and tree or nil)
    end
  end)

  vim.g.loaded_sessions_nvim = 1
end

-- =========================================================
-- Public API (thin wrappers around core — useful for other plugins/keymaps)
-- =========================================================

---Save a session.
---@param name? string  Explicit name; nil = auto-resolve (project/branch-aware)
---@return boolean ok
---@return string|nil path_or_err
---@return string[]|nil stale  Buffers dropped because their file no longer exists
function M.save(name)
  return require("sessions.core").save(name)
end

---Load a session.
---@param name? string
---@return boolean, string|nil, string[]|nil, string[]|nil
function M.load(name)
  return require("sessions.core").load(name)
end

---List all saved session file paths.
---@return string[]
function M.list()
  return require("sessions.core").list()
end

---Delete a session by name.
---@param name string
---@return boolean, string|nil
function M.delete(name)
  return require("sessions.core").delete(name)
end

---Rename a session.
---@param old_name string
---@param new_name string
---@return boolean, string|nil
function M.rename(old_name, new_name)
  return require("sessions.core").rename(old_name, new_name)
end

---Return the name of the currently active session (nil if none loaded).
---Suitable for use in a statusline component.
---@return string|nil
function M.current()
  return require("sessions.core").current()
end

---Return the metadata for a saved session.
---@param name string
---@return Sessions.Meta|nil
function M.metadata(name)
  return require("sessions.core").metadata(name)
end

---Open the session picker (Snacks.picker or telescope.nvim, whichever is
---installed) with live preview and multi-select delete. Same as :SessionLoad.
function M.pick()
  require("sessions.picker").pick()
end

return M
