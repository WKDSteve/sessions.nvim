---@module 'sessions.util.names'
---@brief Names a new file cannot be saved under.
---@description
--- On Windows a `:` in a file name starts the name of an NTFS data stream: `fix:login.vim` is written into a stream of
--- an empty file `fix`. The write succeeds, and no list, completion or picker ever shows the session.
---
--- The side files of a session `x` are `.x.<kind>.json`, and the metadata of a session `x.<kind>` is that very file:
--- one was written over the other.

---@class SessionsNames
local M = {}

--- What `sessions.buforder`, `sessions.logviews`, `sessions.pins` and `sessions.treeview` put between the name of a
--- session and `.json`.
local SIDE_KINDS = { bufs = true, logviews = true, pins = true, tree = true }
M.SIDE_KINDS = SIDE_KINDS

---Why nothing new is saved under `name`, or nil when it is a name like any other.
---@param name any
---@return string|nil err
function M.refused(name)
  if type(name) == "string" and name:find(":", 1, true) and vim.fn.has("win32") == 1 then
    return ("a name cannot hold ':' on Windows: %s"):format(name)
  end
  return nil
end

---Why no session with side files gets the name `name`, or nil when it collides with none. Asked for a new name only:
---a session that has such a name already stays usable.
---@param name any
---@return string|nil err
function M.side_file(name)
  if type(name) ~= "string" then
    return nil
  end
  local base, kind = name:match("^(.+)%.(%a+)$")
  if not base then
    return nil
  end
  if vim.fn.has("win32") == 1 or vim.fn.has("mac") == 1 then
    kind = kind:lower()
  end
  if not SIDE_KINDS[kind] then
    return nil
  end
  return ("the name '%s' is not free: .%s.json is a side file of the session '%s'"):format(
    name,
    name,
    base
  )
end

return M
