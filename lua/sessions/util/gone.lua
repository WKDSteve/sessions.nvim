---@module 'sessions.util.gone'
---@brief Whether a path is deleted, as opposed to out of reach.
---@description
--- What cannot be asked about right now (a network mount that does not answer, a folder without permission) is not
--- gone. Windows says ENOENT as well when the whole drive is missing (a stick, a mapped share that is not connected).

local uv = vim.uv or vim.loop

---Whether there is no `path`.
---@param path string
---@return boolean
return function(path)
  local stat, _, code = uv.fs_stat(path)
  if stat ~= nil or (code ~= "ENOENT" and code ~= "ENOTDIR") then
    return false
  end
  local drive = vim.fn.has("win32") == 1 and path:match("^%a:")
  return not drive or uv.fs_stat(drive .. "/") ~= nil
end
