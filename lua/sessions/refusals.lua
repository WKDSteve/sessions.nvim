---@module 'sessions.refusals'
---@brief What an exit could not save, told at the next start.
---@description
--- On the way out there is nobody to tell: a message would be gone with the editor, or hold it up. The reason goes into
--- a file of its own below `stdpath("state")` -- one per exit, so that several Neovims do not write over each other's --
--- and the next Neovim with a screen says it once and removes it.

local uv = vim.uv or vim.loop

---@class SessionsRefusals
local M = {}

---@class Sessions.Refusal
---@field time integer
---@field name string    The session that was not saved
---@field reason string

---What this Neovim has told, for `:checkhealth`: the files are gone by then.
---@type Sessions.Refusal[]
local told = {}

---@return string
function M.dir()
  return vim.fs.normalize(vim.fn.stdpath("state"), { expand_env = false })
    .. "/sessions.nvim/refused"
end

---Never raises: it runs on the way out.
---@param name string
---@param reason string
---@return boolean ok
function M.remember(name, reason)
  local ok, written = pcall(function()
    local file = ("%s/%d-%d-%d.json"):format(M.dir(), os.time(), uv.os_getpid(), uv.hrtime())
    require("lib.nvim.fs.mkdirp")(M.dir())
    return (
      require("lib.nvim.fs.json").write(file, {
        time = os.time(),
        name = name,
        reason = (reason:gsub("%s+", " ")),
      })
    )
  end)
  return ok and written == true
end

---@internal
---@param path string
---@return Sessions.Refusal|nil
local function read(path)
  local ok, data = pcall(require("lib.nvim.fs.json").read, path)
  if
    ok
    and type(data) == "table"
    and type(data.time) == "number"
    and type(data.name) == "string"
    and type(data.reason) == "string"
  then
    return data
  end
end

---@return string[] paths  the oldest first
local function files()
  return require("sessions.util.listing").files(M.dir(), ".json")
end

---What is known of: told by this Neovim, and not told yet.
---@return Sessions.Refusal[]  the oldest first
function M.known()
  local out = vim.list_extend({}, told)
  for _, path in ipairs(files()) do
    out[#out + 1] = read(path)
  end
  return out
end

---@param refusal Sessions.Refusal
---@return string
function M.describe(refusal)
  return ("'%s' was not saved on exit (%s): %s"):format(
    refusal.name,
    os.date("%Y-%m-%d %H:%M", refusal.time),
    refusal.reason
  )
end

---Say what is waiting, once.
---@param say fun(msg: string)
function M.tell(say)
  local new = {}
  for _, path in ipairs(files()) do
    local refusal = read(path)
    -- Gone meanwhile: another Neovim that started just now tells it.
    if (os.remove(path) or uv.fs_stat(path)) and refusal then
      new[#new + 1] = refusal
    end
  end
  if #new == 0 then
    return
  end
  vim.list_extend(told, new)
  local more = #new > 1 and (" (and %d more, see :checkhealth sessions)"):format(#new - 1) or ""
  say(M.describe(new[#new]) .. more)
end

return M
