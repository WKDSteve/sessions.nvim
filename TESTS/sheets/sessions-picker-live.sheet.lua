-- Live check with the REAL list of lib.nvim (no pickers.nvim here), section 4 of ALL/manual-test-checklists/
-- sessions.md: `:SessionLoad` shows the list and the preview pane, two entries are selected with <Tab>, <C-d> asks once,
-- deletes both and the list opens again on the rest. `sessions-picker` checks the same with a stand-in. No feature.
local WIN_FT = [[(function(ft)
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == ft then
      return w
    end
  end
end)]]
-- the text of the first window with that filetype, "" without one
local TEXT_OF = [[(function(ft)
  local w = ]] .. WIN_FT .. [[(ft)
  if not w then
    return ""
  end
  return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false), " | ")
end)]]

local steps = {
  {
    lua = [[local h = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
    _G.with_ui()
    _G.H = h
    _G.repo("myrepo")
    vim.cmd.edit("a.txt")
    _G.setup({ chip = { enable = false } })]],
  },
  { keys = ":Session save alpha<CR>" },
  { keys = ":Session save beta<CR>" },
  { keys = ":Session save gamma<CR>" },
  { expect = [[#require("sessions.core").list() == 3]], note = "three sessions" },
  { input = ":SessionLoad<CR>", note = "lib.nvim's list" },
  { wait = WIN_FT .. [[("lib-kit-picker-results") ~= nil]], timeout = 10000, note = "the list" },
  {
    wait = TEXT_OF
      .. [[("lib-kit-picker-results"):find("alpha", 1, true) and ]]
      .. TEXT_OF
      .. [[("lib-kit-picker-results"):find("gamma", 1, true)]],
    timeout = 5000,
    note = "all three names",
  },
  {
    wait = [[(function()
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        local t = _G.text(vim.api.nvim_win_get_buf(w))
        if t:find("Saved:", 1, true) and t:find("Branch:", 1, true) then
          return true
        end
      end
      return false
    end)()]],
    timeout = 5000,
    note = "the preview pane shows the metadata",
  },
  { wait = [[vim.fn.mode() == "i"]], timeout = 5000 },
  { input = "<Tab><Tab>", note = "two entries selected" },
  { input = "<C-d>" },
  {
    wait = [[_G.text(vim.api.nvim_win_get_buf(0)):find("Delete 2 session", 1, true) ~= nil]],
    timeout = 5000,
    note = "one question for both",
  },
  { input = "y" },
  { wait = [[_G.noted("deleted:")]], timeout = 5000, note = "deleted" },
  {
    expect = [[#require("sessions.core").list() == 1]],
    note = "two of the three sessions are gone",
  },
  {
    wait = WIN_FT .. [[("lib-kit-picker-results") ~= nil]],
    timeout = 5000,
    note = "the list opens again",
  },
  { input = "<Esc><Esc>", note = "the list closes" },
  { wait = ("not %s(%q)"):format(WIN_FT, "lib-kit-picker-results"), timeout = 5000 },
}

return {
  id = "sessions.picker-live",
  title = "sessions.nvim: :SessionLoad with lib.nvim's list: preview, multi-select, <C-d>",
  task = "sessions.nvim/manual-checklist-run",
  sizes = { { rows = 30, cols = 120 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua").add_deps("ui.nvim")]],
      reason = "ui.nvim is not beside this repository",
    },
  },
  steps = steps,
}
