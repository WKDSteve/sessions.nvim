---@module 'sessions.util.sidecar'
---@brief The one write path for the JSON sidecars next to a session file.
---@description
--- `sessions.meta`, `sessions.buforder` and `sessions.pins` each keep a hidden
--- `.<name>[.<kind>].json` beside the session file. All three write it the
--- same way, and all three have to handle a failed write the same way: the
--- reason goes back to the caller (`sessions.core` reports it), and a sidecar
--- left over from an EARLIER save is removed. Without that removal the next
--- load would apply the previous save's order / pins / metadata to the new
--- session file as if they belonged to it.

local uv = vim.uv or vim.loop

local M = {}

---Write `data` as JSON to the sidecar at `path`. On failure the stale
---sidecar at `path` (from an earlier save) is removed, best effort -- a
---target that is locked or unreachable stays, there is nothing else to do.
---@param path string  Absolute sidecar path
---@param data table
---@return boolean ok
---@return string|nil err  `"<path>: <reason>"` when the write failed
function M.write(path, data)
  local ok, err = require("lib.nvim.fs.json").write(path, data)
  if ok then
    return true, nil
  end
  os.remove(path)
  return false, path .. ": " .. tostring(err)
end

---Move the sidecar at `old` to `new`, in one step: it is under one of the two names whatever happens. What lies at
---`new` belonged to a session that is gone; it is replaced, and removed when there is nothing to move, or the renamed
---session would take over its order, pins or metadata.
---@param old string  Absolute sidecar path
---@param new string
---@return boolean ok
---@return string|nil err  `"<path>: <reason>"` when it failed
function M.rename(old, new)
  local mutate = require("lib.nvim.cross.fs.mutate")
  local path, ok, err = old, true, nil
  if uv.fs_lstat(old) then
    ok, err = mutate.rename_file(old, new)
  elseif uv.fs_lstat(new) then
    path = new
    ok, err = mutate.delete_file(new)
  end
  if ok then
    return true, nil
  end
  return false, path .. ": " .. tostring(err)
end

return M
