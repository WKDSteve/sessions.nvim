---@module 'sessions.meta'
--- Companion JSON metadata alongside each session file.
--- Stored as .{name}.json in the same directory so it is hidden on Unix
--- and not confused with session files by :Session list.
--- Some names are taken: `.state.json` is the pointer of `sessions.state`, and
--- `.x.<kind>.json` is a side file of a session `x`. The metadata of a session
--- `state` or `x.<kind>` (an earlier version made such names) is `.<name>.session-meta`.

require("sessions.@types")

local uv = vim.uv or vim.loop

---@class SessionsMeta
local M = {}

---@internal
---Whether `.{base}.json` is the file of `sessions.state`. Where the file system ignores case (Windows, macOS by
---default) `State` names that file too.
---@param base string
---@return boolean
local function is_state_name(base)
  if base == "state" then
    return true
  end
  return base:lower() == "state" and (vim.fn.has("win32") == 1 or vim.fn.has("mac") == 1)
end

---@internal
---Metadata that an earlier version wrote into a file that is also another's (the state file, a side file) moves to
---`path`. It is only there until that other is written; a pointer or a side file stays where it is (neither has a
---`saved_at`). Renamed, never deleted.
---@param shared string
---@param path string
local function adopt(shared, path)
  if uv.fs_lstat(path) then
    return
  end
  local data = require("lib.nvim.fs.json").read(shared)
  if type(data) == "table" and data.last_loaded == nil and type(data.saved_at) == "string" then
    require("lib.nvim.cross.fs.mutate").rename_file(shared, path)
  end
end

---@internal
---@param session_path string
---@return string
local function meta_path(session_path)
  local dir = vim.fn.fnamemodify(session_path, ":h")
  local base = vim.fn.fnamemodify(session_path, ":t:r")
  local path = dir .. "/." .. base .. ".json"
  if not (is_state_name(base) or require("sessions.util.names").side_file(base)) then
    return path
  end
  -- No sidecar of any session ends like this: they all end in `.json`.
  local own = dir .. "/." .. base .. ".session-meta"
  adopt(path, own)
  return own
end

---@internal
---Not `vim.NIL`/`lib.lua.null`'s NULL marker (JSON `null` decodes to one of
---those, not Lua `nil`) and actually a string.
---@param v any
---@return boolean
local function is_str(v)
  return type(v) == "string"
end

---@internal
---Cap on trusted `buffers` entries -- a sidecar is untrusted input (hand-
---editable, or synced in from another machine/plugin version via `:Session
---toggle-track`) and has no other natural bound on that list's length.
local MAX_BUFFERS = 2000

---@internal
---Validate a decoded sidecar against `Sessions.Meta`'s shape before it is
---trusted: every field is type-checked, and the first bad one rejects the
---whole read, the same contract `sessions.layout` already applies to its own
---persisted snapshot (`is_valid_node`). Without this, a field that decoded
---to a table (JSON `null`, or any non-string value) sailed past the
---`meta.field and ...` guards at the call sites -- both are truthy -- and
---then crashed on string concatenation or `ipairs()`.
---@param data any
---@return boolean
local function is_valid(data)
  if type(data) ~= "table" then
    return false
  end
  if data.saved_at ~= nil and not is_str(data.saved_at) then
    return false
  end
  if data.branch ~= nil and not is_str(data.branch) then
    return false
  end
  if data.cwd ~= nil and not is_str(data.cwd) then
    return false
  end
  if data.buffers ~= nil then
    if type(data.buffers) ~= "table" or #data.buffers > MAX_BUFFERS then
      return false
    end
    for _, b in ipairs(data.buffers) do
      if not is_str(b) then
        return false
      end
    end
  end
  return true
end

---Move the metadata of a session `<name>.<kind>` out of the way, before a side file of the session `<name>` at
---`session_path` is written, removed or moved.
---@param session_path string
function M.make_room(session_path)
  local stem = vim.fn.fnamemodify(session_path, ":r")
  for kind in pairs(require("sessions.util.names").SIDE_KINDS) do
    meta_path(stem .. "." .. kind .. ".vim")
  end
end

---@param session_path string
---@param data Sessions.Meta
---@return boolean ok
---@return string|nil err  `"<sidecar path>: <reason>"` when the write failed (the stale sidecar is then removed too)
---@see sessions.core
function M.write(session_path, data)
  return require("sessions.util.sidecar").write(meta_path(session_path), data)
end

---@param session_path string
---@return Sessions.Meta|nil  nil for a missing sidecar, or one that fails validation
function M.read(session_path)
  local data = require("lib.nvim.fs.json").read(meta_path(session_path))
  if not is_valid(data) then
    return nil
  end
  return data
end

---@param session_path string
function M.delete(session_path)
  os.remove(meta_path(session_path))
end

---@param old_path string
---@param new_path string
---@return boolean ok
---@return string|nil err
function M.rename(old_path, new_path)
  return require("sessions.util.sidecar").rename(meta_path(old_path), meta_path(new_path))
end

return M
