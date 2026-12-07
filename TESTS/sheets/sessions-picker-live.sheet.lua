-- Live check with the REAL Snacks.picker and telescope.nvim, section 4 of ALL/manual-test-checklists/sessions.md:
-- `:SessionLoad` shows the list and the preview pane, two entries are selected with <Tab>, <C-d> asks once and
-- deletes both. `sessions-picker` checks the same with a stand-in on every system. The pickers come from
-- $<NAME>_DIR, .deps, siblings or what lazy.nvim installed; a reported skip without them. No feature.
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

local function delete_two(list_ft, input_ft)
  return {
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
    { input = "<Esc>" },
    { wait = [[vim.fn.mode() == "n"]] },
    { input = "<Esc>" },
    {
      wait = ("not %s(%q) and not %s(%q)"):format(WIN_FT, list_ft, WIN_FT, input_ft),
      timeout = 5000,
      note = "the picker closes",
    },
  }
end

local function save_three()
  return {
    {
      lua = [[_G.forget(); for _, n in ipairs(require("sessions.core").list()) do
      require("sessions.core").delete(type(n) == "table" and n.name or n)
    end]],
    },
    { keys = ":Session save alpha<CR>" },
    { keys = ":Session save beta<CR>" },
    { keys = ":Session save gamma<CR>" },
    { expect = [[#require("sessions.core").list() == 3]], note = "three sessions" },
  }
end

local steps = {
  {
    lua = [[local h = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
    _G.with_ui()
    _G.H = h
    assert(h.add_live("snacks.nvim"))
    require("snacks").setup({ picker = { enabled = true } })
    _G.repo("myrepo")
    vim.cmd.edit("a.txt")
    _G.setup({ chip = { enable = false } })]],
    note = "Snacks.picker on the runtimepath (telescope not yet)",
  },
}
local parts = {
  save_three(),
  {
    { keys = ":SessionLoad<CR>", note = "Snacks.picker" },
    { wait = WIN_FT .. [[("snacks_picker_list") ~= nil]], timeout = 10000, note = "the list" },
    {
      wait = TEXT_OF
        .. [[("snacks_picker_list"):find("alpha", 1, true) and ]]
        .. TEXT_OF
        .. [[("snacks_picker_list"):find("gamma", 1, true)]],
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
  },
  delete_two("snacks_picker_list", "snacks_picker_input"),
  {
    {
      lua = [[package.loaded["snacks"] = nil
      _G.Snacks = nil
      vim.opt.rtp:remove(vim.tbl_filter(function(p) return p:find("snacks.nvim", 1, true) end, vim.opt.rtp:get()))
      assert(_G.H.add_live("plenary.nvim", "telescope.nvim"))
      require("telescope").setup({})]],
      note = "now Telescope alone",
    },
  },
  save_three(),
  {
    { keys = ":SessionLoad<CR>", note = "Telescope" },
    { wait = WIN_FT .. [[("TelescopeResults") ~= nil]], timeout = 10000, note = "the list" },
    {
      wait = TEXT_OF
        .. [[("TelescopeResults"):find("alpha", 1, true) and ]]
        .. TEXT_OF
        .. [[("TelescopeResults"):find("gamma", 1, true)]],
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
  },
  delete_two("TelescopeResults", "TelescopePrompt"),
}
for i_part = 1, #parts do
  local part = parts[i_part]
  for i_step = 1, #part do
    steps[#steps + 1] = part[i_step]
  end
end

return {
  id = "sessions.picker-live",
  title = "sessions.nvim: :SessionLoad with the real Snacks.picker and Telescope: list, preview, multi-select, <C-d>",
  task = "sessions.nvim/manual-checklist-run",
  sizes = { { rows = 30, cols = 120 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua").add_deps("ui.nvim")]],
      reason = "ui.nvim is not beside this repository",
    },
    {
      lua = [[(function()
        local h = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        local rtp = vim.o.runtimepath
        local ok = h.add_live("snacks.nvim", "plenary.nvim", "telescope.nvim")
        vim.o.runtimepath = rtp
        return ok
      end)()]],
      reason = "snacks.nvim, telescope.nvim or plenary.nvim is not installed here",
    },
  },
  steps = steps,
}
