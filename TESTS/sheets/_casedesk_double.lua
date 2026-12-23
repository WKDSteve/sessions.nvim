-- TESTS/sheets/_casedesk_double.lua -- a stand-in for the reading copies of casedesk.nvim (`:Log view`), for the sheets
-- of sessions.logviews. casedesk.nvim is private, the public CI cannot fetch it: what the stand-in keeps is the part the
-- contract of sessions.nvim needs (`casedesk.logview.view.session_state`, `casedesk.ui.log_view.open_log`, `:Log`). The
-- copies are real `nofile` scratch buffers in real splits. Not a sheet; run it with `dofile` in every editor of the
-- sheet (a restart starts a new one), after the project exists.

local M = {}

---Every call of `open_log` of this editor: `{ path, opts }`.
_G.opened = {}

local function open(path, opts)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.b[buf].sheet_copy = vim.tbl_extend("error", { path = path }, opts or {})
  local win = vim.api.nvim_get_current_win()
  vim.cmd("botright split")
  vim.api.nvim_win_set_buf(0, buf)
  vim.api.nvim_set_current_win(win)
  return buf
end

---What the person did in the copy: a log with a time column, a range and a filter.
---@param path string
---@param opts table
---@return integer buf
function _G.open_copy(path, opts)
  return open(path, opts)
end

package.loaded["casedesk.logview.view"] = {
  session_state = function(buf)
    return vim.b[buf].sheet_copy
  end,
}
package.loaded["casedesk.ui.log_view"] = {
  open_log = function(path, opts)
    _G.opened[#_G.opened + 1] = { path = path, opts = opts }
    return open(path, opts)
  end,
}
pcall(vim.api.nvim_del_user_command, "Log")
vim.api.nvim_create_user_command("Log", function() end, { nargs = "*" })

---The copies shown in a normal window of this tab, by their log file.
---@return table<string, table>
function _G.copies()
  local out = {}
  for _, w in ipairs(_G.wins()) do
    local state = vim.b[vim.api.nvim_win_get_buf(w)].sheet_copy
    if state then
      out[state.path] = state
    end
  end
  return out
end

return M
