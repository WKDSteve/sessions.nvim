---@module 'sessions.util.listing'
---@brief The files of one kind in a folder, the folder taken by its real name.
---@description
--- `globpath()` reads its first argument as a pattern: `[`, `*`, `?`, `{` and `,` mean something in it, `$NAME` is
--- expanded and `~` is taken for a home directory. Below such a folder the lists came back empty, or with the sessions
--- of another folder; the picker and `delete-stale` go by the names in them.

local uv = vim.uv or vim.loop

local M = {}

---@param dir string
---@param ext string  With its dot: `".vim"`
---@return string[] paths  `<dir>/<name>`, sorted; hidden files are left out, as `*` does
function M.files(dir, ext)
  local entries = uv.fs_scandir(dir)
  if not entries then
    return {}
  end
  local windows = vim.fn.has("win32") == 1
  local base = dir:gsub("[/\\]+$", "")
  local out = {}
  while true do
    local name = uv.fs_scandir_next(entries)
    if not name then
      break
    end
    local tail = name:sub(-#ext)
    if name:sub(1, 1) ~= "." and (windows and tail:lower() or tail) == ext then
      out[#out + 1] = base .. "/" .. name
    end
  end
  table.sort(out)
  return out
end

return M
