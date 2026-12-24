---@module 'sessions.util.bufnames'
---@brief Buffer names in a sidecar, and the way back to the buffers.
---@description
--- A buffer name is a real path: `$NAME` in it is a part of the name. `vim.fs.normalize` puts the variable in unless
--- told otherwise, and the sidecar then named another file.

local api = vim.api

local M = {}

---@param name string
---@return string
local function plain(name)
  return vim.fs.normalize(name, { expand_env = false })
end

---The names of `bufs` in order, normalized so the match at restore survives `:mksession` rewriting the same path with
---different separators / a `~` prefix. Buffers without a name are left out.
---@param bufs any[]
---@return string[]
function M.names(bufs)
  local names = {}
  for _, b in ipairs(bufs) do
    if type(b) == "number" and api.nvim_buf_is_valid(b) then
      local name = api.nvim_buf_get_name(b)
      if name ~= "" then
        names[#names + 1] = plain(name)
      end
    end
  end
  return names
end

---The buffers among `bufs` that `saved` names, in the order of `saved`, each once.
---@param saved any[]
---@param bufs any[]
---@return integer[]
function M.resolve(saved, bufs)
  local by_name = {}
  -- A sidecar of an earlier version has the variable put in. A buffer answers to that spelling as well, once no
  -- buffer that is really called so is left to take it.
  local by_old_name = {}
  for _, b in ipairs(bufs) do
    if type(b) == "number" and api.nvim_buf_is_valid(b) then
      local name = api.nvim_buf_get_name(b)
      if name ~= "" then
        by_name[plain(name)] = b
        local old = vim.fs.normalize(name)
        if old ~= plain(name) then
          by_old_name[old] = b
        end
      end
    end
  end
  local out, placed = {}, {}
  for _, name in ipairs(saved) do
    if type(name) == "string" then
      local b = by_name[plain(name)]
      if not b or placed[b] then
        b = by_old_name[plain(name)]
      end
      if b and not placed[b] then
        out[#out + 1] = b
        placed[b] = true
      end
    end
  end
  return out
end

return M
