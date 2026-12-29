---@module 'sessions.util.border'
---@brief The border of a float: a default of ours, unless the user has set 'winborder'.
---@description
--- `lib.nvim.window.border`; without lib.nvim the default stands.

---@param default string
---@return string|nil
return function(default)
  local ok, border = pcall(require, "lib.nvim.window.border")
  if ok then
    return border(default)
  end
  return default
end
