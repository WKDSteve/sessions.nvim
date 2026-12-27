---@module 'sessions.util.loaded'
--- Which tab snapshot and which layout the current tab holds, and the question before `:Session save-tab <name>` or
--- `:Session save-layout <name>` replaces another one that is there.

local api = vim.api
local uv = vim.uv or vim.loop

---@alias SessionsLoadedKind "tab"|"layout"

---@class SessionsLoaded
local M = {}

---@param kind SessionsLoadedKind
---@param name string
---@return string
function M.path(kind, name)
  local root = require("sessions.config").cfg.root
  if kind == "tab" then
    return root .. "/.tabs/" .. name .. ".vim"
  end
  return root .. "/layouts/" .. name .. ".json"
end

--- Remember, for the current tab, the file its content was loaded from or saved to; nil forgets it.
---@param kind SessionsLoadedKind
---@param path string|nil
function M.mark(kind, path)
  vim.t["sessions_" .. kind .. "_file"] = path
end

---@internal
---@param kind SessionsLoadedKind
---@param path string  # a file that is there
---@return boolean
local function is_own(kind, path)
  local own = vim.t["sessions_" .. kind .. "_file"]
  -- the real paths: another spelling of the name is the same file where the file system ignores case
  return type(own) == "string" and uv.fs_realpath(own) == uv.fs_realpath(path)
end

--- Run `save`, after a yes where `name` is a file that is there and is not what this tab holds. No answer yes, no save.
---@param kind SessionsLoadedKind
---@param name string|nil  # as typed; without one the name is resolved by the save itself and nothing is asked
---@param force boolean  # the command's `!`
---@param notify table
---@param save fun()
function M.guard(kind, name, force, notify, save)
  if force or not name or name == "" or require("sessions.util.names").refused(name) then
    return save()
  end
  local path = M.path(kind, name)
  if not uv.fs_stat(path) or is_own(kind, path) then
    return save()
  end
  local what = kind == "tab" and "tab session" or "layout"
  if #api.nvim_list_uis() == 0 then
    notify.warn(
      ("%s '%s' exists and was not overwritten (to overwrite: :Session! save-%s)"):format(
        what,
        name,
        kind
      )
    )
    return
  end
  local tab = api.nvim_get_current_tabpage()
  require("lib.nvim.ui.dialog").ask({
    question = ("The %s '%s' exists.\nOverwrite it?"):format(what, name),
    default = 2,
    kind = "danger",
    on_answer = function(yes)
      if not yes then
        notify.info(("%s '%s' is as it was"):format(what, name))
      elseif api.nvim_get_current_tabpage() ~= tab then
        notify.warn(
          ("%s '%s' was not overwritten: the tab page changed meanwhile"):format(what, name)
        )
      else
        save()
      end
    end,
  })
end

return M
