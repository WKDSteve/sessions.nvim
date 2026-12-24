---@module 'sessions.util.upward'
---@brief The nearest marker (`.git`, `package.json`) from a real folder upwards.
---@description
--- `vim.fs.find`, and with it lib.nvim's `find_upward_dir`, puts in the environment variables of a path: below a folder
--- that is called `$NAME`, with NAME set, it answers with a marker of another project. Such a folder is walked here,
--- by its name; any other one is left to `vim.fs.find`.

local uv = vim.uv or vim.loop

local M = {}

---Whether `path` holds something `vim.fs` would put a variable in for.
---@param path string
---@return boolean
function M.is_literal(path)
  return path:find("$", 1, true) ~= nil
end

---@internal
---@param dir string
---@param names string[]
---@return string|nil name  The first marker `dir` holds
local function held(dir, names)
  local globs = {}
  for _, name in ipairs(names) do
    if name:find("[%*%?]") then
      globs[#globs + 1] = name
    elseif uv.fs_stat(dir .. "/" .. name) then
      return name
    end
  end
  local ok, matcher = pcall(require, "lib.nvim.fs.find_upward_dir.matcher")
  local entries = #globs > 0 and ok and uv.fs_scandir(dir) or nil
  if not entries then
    return nil
  end
  local matches = matcher.build(globs)
  for name in
    function()
      return uv.fs_scandir_next(entries)
    end
  do
    if matches(name) then
      return name
    end
  end
  return nil
end

---@param names string[]  Marker names; `*` and `?` as in lib.nvim's `find_upward_dir`
---@param from string  An absolute folder, by its real name
---@return string|nil path  The marker, `/`-separated
function M.find(names, from)
  if not M.is_literal(from) then
    return vim.fs.find(names, { path = from, upward = true, limit = 1 })[1]
  end
  local dir = vim.fs.normalize(from, { expand_env = false })
  while true do
    local name = held(dir, names)
    if name then
      return (dir:gsub("/$", "")) .. "/" .. name
    end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir or parent == "." then
      return nil
    end
    dir = parent
  end
end

return M
