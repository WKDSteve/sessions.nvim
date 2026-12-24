---@module 'sessions.portable'
--- Cross-device/cross-OS session portability. Neovim's own `:mksession`
--- already writes buffer paths relative to `cwd` when possible (with
--- "curdir" in 'sessionoptions'), but the embedded `cd`/`lcd` line and any
--- paths outside `cwd` stay host-absolute. This module post-processes the
--- plain-text .vim file to close that gap, rather than touching
--- Neovim's own session-writing internals.
---
--- The work itself -- boundary-aware placeholder substitution, the temporary
--- copy that never touches the stored file, `root_remap` -- is
--- `lib.nvim.fs.portable`; this module only fixes the placeholder and the
--- session-specific contract (an unreadable or empty file is an error on save).

local portable = require("lib.nvim.fs.portable")

---@class SessionsPortable
local M = {}

local PLACEHOLDER = "{{SESSION_ROOT}}"

---A control character in a path that is put into a script stands there by its number: a line break would end the
---command, and what follows it in the name would be the next one. `M.decode` turns it back once the line is read.
---@param path string  With or without a backslash before the character
---@return string
local function encode(path)
  return (
    path:gsub("\\?(%c)", function(char)
      return ("{{SESSION_CHAR_%d}}"):format(char:byte())
    end)
  )
end

---@param path string  From a script that `M.prepare_for_load` made
---@return string
---@see sessions.core
function M.decode(path)
  return (
    path:gsub("{{SESSION_CHAR_(%d%d?%d?)}}", function(byte)
      local code = tonumber(byte)
      return (code > 0 and code < 128) and string.char(code) or nil
    end)
  )
end

---@param cwd string
---@return Lib.Fs.Portable.Root[]
local function roots(cwd)
  return { { path = cwd, placeholder = PLACEHOLDER } }
end

---@internal
---How `:mksession` spells a path in a command: a space, `%`, `#` and the like behind a backslash. lib.nvim's
---substitution is one of plain text and knows nothing of that: a session saved below `my project` kept the whole path
---of its machine, and one loaded below `50%` got a `:cd` that expands the `%`.
---@param path string
---@return string
local function command_spelling(path)
  return vim.fn.fnameescape((path:gsub("\\", "/")))
end

---@internal
---`path` for a script that is about to be sourced: a `$` in it is a part of a name. `fnameescape()` leaves it alone on
---Windows, where the script then reads like one with a variable. Control characters: see `encode`.
---@param path string
---@return string
local function literal_spelling(path)
  return encode((command_spelling(path):gsub("\\?.", { ["$"] = "\\$" })))
end

---@internal
---Replace `needle` by the placeholder where it is a whole path or the head of one.
---@param content string
---@param needle string
---@return string
local function replace_root(content, needle)
  local out, pos = {}, 1
  while true do
    local s, e = content:find(needle, pos, true)
    if not s then
      out[#out + 1] = content:sub(pos)
      return table.concat(out)
    end
    local before, after = content:sub(s - 1, s - 1), content:sub(e + 1, e + 1)
    if s > 1 and before:find("[%w_%-%.~/\\\128-\255]") or after:find("[%w_%-%.~\\\128-\255]") then
      out[#out + 1] = content:sub(pos, e)
    else
      out[#out + 1] = content:sub(pos, s - 1) .. PLACEHOLDER
    end
    pos = e + 1
  end
end

---`root_remap` with each key also in the other spelling of the home directory:
---:mksession writes a path below it as `~/...`, the user writes the key as they
---know the path (and may write `~/...` for a file edited by hand).
---@param remap table<string, string>|nil
---@return table<string, string>|nil
local function with_home_spellings(remap)
  if not remap or not next(remap) then
    return remap
  end
  local home = vim.fs.normalize(vim.fn.expand("~")):gsub("/+$", "")
  local fold = vim.fn.has("win32") == 1 and string.lower or function(s)
    return s
  end
  local out = {}
  for old_root, new_root in pairs(remap) do
    out[old_root] = new_root
    if type(old_root) == "string" then
      local key = old_root:gsub("\\", "/"):gsub("/+$", "")
      local head = fold(key:sub(1, #home))
      if head == fold(home) and (#key == #home or key:sub(#home + 1, #home + 1) == "/") then
        out["~" .. key:sub(#home + 1)] = new_root
      elseif key:sub(1, 2) == "~/" then
        out[home .. key:sub(2)] = new_root
      end
    end
  end
  return out
end

---@internal
---`remap` in the spelling of a command as well: a prefix with a space, `%` or `#` in it stands in the file behind
---backslashes, and a `%` put in without one is expanded. What the user spelled that way already stays.
---
---A variable in a new prefix is put in here, once: in the script it could not be told from a folder called `$NAME`. An
---old prefix is what stands in the file, where such a folder is written with a backslash or (on Windows) without.
---@param remap table<string, string>|nil
---@return table<string, string>|nil
local function with_command_spellings(remap)
  if not remap then
    return remap
  end
  ---@param path any
  ---@return any
  local function spell(path)
    if type(path) ~= "string" or path:find("\\[ %%#]") then
      return path
    end
    return (path:gsub("[ %%#]", "\\%0"))
  end
  ---@param path any
  ---@return any
  local function expand(path)
    if type(path) ~= "string" then
      return path
    end
    return (
      path:gsub("(\\*)%$({?)([%w_]*)(}?)", function(before, open, name, close)
        if #before % 2 == 1 then
          return nil
        end
        local value = name ~= "" and (open == "" or close ~= "") and vim.env[name] or nil
        if not value then
          return before .. "\\$" .. open .. name .. close
        end
        value = value:gsub("\\", "/"):gsub("[ %%#$]", "\\%0")
        return before .. value .. (open == "" and close or "")
      end)
    )
  end
  local out = {}
  for old_root, new_root in pairs(remap) do
    local key, value = spell(old_root), expand(spell(new_root))
    value = type(value) == "string" and encode(value) or value
    out[key] = value
    if type(key) == "string" and key:find("$", 1, true) then
      out[key:gsub("\\?.", { ["$"] = "\\$" })] = value
    end
  end
  return out
end

---Replace every occurrence of `cwd` (in the spellings :mksession may use)
---in the saved session file with a portable placeholder, so the file no
---longer pins itself to the machine it was saved on.
---@param session_path string
---@param cwd string
---@return boolean ok
---@return string|nil err
---@see sessions.core
function M.make_relative(session_path, cwd)
  if cwd == "" then
    return false, "empty cwd: " .. session_path
  end
  local content, read_err = require("lib.nvim.fs.read")(session_path)
  if content == nil or content == "" then
    return false, read_err or ("empty session file: " .. session_path)
  end
  local made = content
  for _, spelling in ipairs({ cwd, vim.fn.fnamemodify(cwd, ":~") }) do
    local needle = command_spelling(spelling)
    if needle ~= (spelling:gsub("\\", "/")) then
      made = replace_root(made, needle)
    end
  end
  if made ~= content then
    local ok, err = require("lib.nvim.fs.write.atomic")(session_path, made)
    if not ok then
      return false, err
    end
  end
  return portable.make_file(session_path, roots(cwd))
end

---Build a load-ready copy of `session_path` with the placeholder re-anchored
---to `cwd` and any `root_remap` prefixes translated, without mutating the
---stored file (so it stays correct for other machines/OSes that may share
---it, e.g. via `:Session toggle-track`). Returns the original path
---unchanged if no rewriting was needed.
---@param session_path string
---@param cwd string
---@param root_remap table<string, string>|nil
---@return string path_to_source
---@return boolean is_temp_copy
---@return string|nil err  Set when a read/write failure fell back to `session_path`
function M.prepare_for_load(session_path, cwd, root_remap)
  if cwd == "" then
    return session_path, false, "empty cwd"
  end
  local remap = with_command_spellings(with_home_spellings(root_remap))
  local spelled = literal_spelling(cwd)
  local content = spelled ~= (cwd:gsub("\\", "/")) and require("lib.nvim.fs.read")(session_path)
    or nil
  if content and content:find(PLACEHOLDER, 1, true) then
    content = content:gsub(vim.pesc(PLACEHOLDER), function()
      return spelled
    end)
    local tmp = vim.fn.tempname() .. ".vim"
    local ok, err =
      require("lib.nvim.fs.write.atomic")(tmp, portable.resolve(content, {}, { remap = remap }))
    if not ok then
      return session_path, false, err
    end
    return tmp, true, nil
  end
  return portable.resolve_file(session_path, roots(cwd), { remap = remap, suffix = ".vim" })
end

return M
