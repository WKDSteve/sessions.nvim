---@module 'sessions.logviews'
--- Persist and reopen the open reading copies of casedesk.nvim (`:Log view`):
--- which log, the time column, the time range and the filter stack.
---
--- The copies are `nofile` scratch buffers: `:mksession` cannot write them and
--- the save's wipe closes them. So they are read BEFORE that wipe
--- (`capture()`), written to a hidden `.{name}.logviews.json` sidecar next to
--- the session file (the convention of `sessions.pins`), and opened again after
--- a load. "Open" means shown in a window: a copy closed with `q` stays hidden
--- and is not brought back.
---
--- A casedesk.nvim without `OpenOpts.filter` ignores the filter: the copy
--- opens unfiltered, nothing is reported.
---
--- Soft dependency on casedesk.nvim: nothing is read unless casedesk's reading
--- copy is loaded already (no copy can exist otherwise), and nothing is opened
--- without its `:Log` command. The sidecar is untrusted data: every field is
--- checked before it reaches casedesk.

require("sessions.@types")

local api = vim.api
local fn = vim.fn
local uv = vim.uv or vim.loop

local M = {}

--- At most this many reading copies are saved and reopened.
M.MAX_VIEWS = 16

--- At most this many filter clauses, each term at most this many bytes.
M.MAX_CLAUSES = 32
local MAX_TERM = 500

--- Longest time text read back (casedesk's own cap for a range text).
local MAX_TIME_TEXT = 80

---@class Sessions.LogView
---@field path string   The log file (`archive::member` for one inside an archive)
---@field tz? string    Time column: "original", "utc" or "relative"
---@field from? string  Start of the time range
---@field to? string    End of the time range
---@field range_tz? string  The clock `from`/`to` are on, when it is not `tz`
---@field filter? { field: string, mode: string, term: string, negate: boolean }[]  The filter stack
---@field focus? boolean  The cursor was in this copy

---@internal
---@param session_path string
---@return string
local function sidecar_path(session_path)
  local dir = fn.fnamemodify(session_path, ":h")
  local base = fn.fnamemodify(session_path, ":t:r")
  return dir .. "/." .. base .. ".logviews.json"
end
M.sidecar_path = sidecar_path

---@internal
---@param value any
---@return string|nil
local function time_text(value)
  if type(value) == "string" and value ~= "" and #value <= MAX_TIME_TEXT then
    return value
  end
  return nil
end

---@internal
---The clauses of a filter stack that are clauses, or nil when there are none.
---@param value any
---@return { field: string, mode: string, term: string, negate: boolean }[]|nil
local function clean_filter(value)
  if type(value) ~= "table" then
    return nil
  end
  local out = {}
  for _, c in ipairs(value) do
    if #out >= M.MAX_CLAUSES then
      break
    end
    if
      type(c) == "table"
      and type(c.field) == "string"
      and #c.field <= 32
      and type(c.term) == "string"
      and #c.term <= MAX_TERM
      and (c.mode == "substr" or c.mode == "regex")
    then
      out[#out + 1] = { field = c.field, mode = c.mode, term = c.term, negate = c.negate == true }
    end
  end
  return #out > 0 and out or nil
end

---@internal
---The fields of one entry that are safe to hand on, or nil when its path is
---none. A backtick is refused: casedesk expands the path (`expand()`), which
---would run what stands between two of them.
---@param raw any
---@return Sessions.LogView|nil
local function clean(raw)
  if type(raw) ~= "table" or type(raw.path) ~= "string" then
    return nil
  end
  if raw.path == "" or raw.path:find("[`%z\r\n]") then
    return nil
  end
  return {
    path = raw.path,
    tz = time_text(raw.tz),
    from = time_text(raw.from),
    to = time_text(raw.to),
    range_tz = time_text(raw.range_tz),
    filter = clean_filter(raw.filter),
    focus = raw.focus == true or nil,
  }
end

---@internal
---@param path string
---@return boolean  the file (the archive, for a member of one) is there
local function exists(path)
  local archive = path:match("^(.-)::")
  local stat = uv.fs_stat(archive or path)
  return stat ~= nil and stat.type == "file"
end

---What the reading copies shown right now would need to be opened again, or
---nil when there is none. Call it before anything closes them.
---@param only? integer  The copies of this tab page only (a save of one tab)
---@return Sessions.LogView[]|nil
function M.capture(only)
  local view = package.loaded["casedesk.logview.view"]
  if type(view) ~= "table" or type(view.session_state) ~= "function" then
    return nil
  end
  local out, seen = {}, {}
  local current = api.nvim_get_current_win()
  for _, tab in ipairs(only and { only } or api.nvim_list_tabpages()) do
    for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
      local buf = api.nvim_win_get_buf(win)
      if not seen[buf] and api.nvim_win_get_config(win).relative == "" then
        seen[buf] = true
        local ok, state = pcall(view.session_state, buf)
        local entry = ok and clean(state) or nil
        if entry and #out < M.MAX_VIEWS and exists(entry.path) then
          entry.focus = win == current or nil
          out[#out + 1] = entry
        end
      end
    end
  end
  return #out > 0 and out or nil
end

---Write `views` to the sidecar of `session_path`; without views the sidecar of
---an earlier save is removed.
---@param session_path string
---@param views Sessions.LogView[]|nil
---@return boolean wrote
---@return string|nil err  `"<sidecar path>: <reason>"` when the write failed
function M.save(session_path, views)
  local path = sidecar_path(session_path)
  if not views or #views == 0 then
    os.remove(path)
    return false
  end
  return require("sessions.util.sidecar").write(path, { views = views })
end

---Open every entry of `views` again. A log that is gone is skipped silently;
---without casedesk's `:Log` nothing happens. The current window stays current,
---unless the cursor was in one of the copies: that one gets it back.
---@param views Sessions.LogView[]|nil
---@return integer opened
function M.apply(views)
  if not views or #views == 0 or fn.exists(":Log") ~= 2 then
    return 0
  end
  local ok, ui = pcall(require, "casedesk.ui.log_view")
  if not ok or type(ui) ~= "table" or type(ui.open_log) ~= "function" then
    return 0
  end
  local win = api.nvim_get_current_win()
  local focused ---@type integer|nil
  local opened = 0
  for i = 1, math.min(#views, M.MAX_VIEWS) do
    local entry = clean(views[i])
    if entry and exists(entry.path) then
      local done, buf = pcall(ui.open_log, entry.path, {
        tz = entry.tz,
        from = entry.from,
        to = entry.to,
        range_tz = entry.range_tz,
        filter = entry.filter,
      })
      if done and buf then
        opened = opened + 1
        focused = entry.focus and buf or focused
      end
      if api.nvim_win_is_valid(win) then
        api.nvim_set_current_win(win)
      end
    end
  end
  local back = focused and fn.bufwinid(focused) or -1
  if back ~= -1 then
    api.nvim_set_current_win(back)
  end
  return opened
end

---Reopen the reading copies saved for `session_path`.
---@param session_path string
---@return integer opened
function M.restore(session_path)
  local data = require("lib.nvim.fs.json").read(sidecar_path(session_path))
  if type(data) ~= "table" or type(data.views) ~= "table" then
    return 0
  end
  return M.apply(data.views)
end

---Remove the sidecar for `session_path` (session deleted).
---@param session_path string
function M.delete(session_path)
  os.remove(sidecar_path(session_path))
end

---Move the sidecar alongside a renamed session file.
---@param old_path string
---@param new_path string
---@return boolean ok
---@return string|nil err
function M.rename(old_path, new_path)
  return require("sessions.util.sidecar").rename(sidecar_path(old_path), sidecar_path(new_path))
end

return M
