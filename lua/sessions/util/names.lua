---@module 'sessions.util.names'
---@brief Names a new file cannot be saved under.
---@description
--- On Windows a `:` in a file name starts the name of an NTFS data stream: `fix:login.vim` is written into a stream of
--- an empty file `fix`. The write succeeds, and no list, completion or picker ever shows the session.

---@class SessionsNames
local M = {}

---Why nothing new is saved under `name`, or nil when it is a name like any other.
---@param name any
---@return string|nil err
function M.refused(name)
  if type(name) == "string" and name:find(":", 1, true) and vim.fn.has("win32") == 1 then
    return ("a name cannot hold ':' on Windows: %s"):format(name)
  end
  return nil
end

return M
