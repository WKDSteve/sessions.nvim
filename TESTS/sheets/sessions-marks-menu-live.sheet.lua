-- Live check with the REAL Snacks.picker, telescope.nvim and fzf-lua (with the fzf program), section 16 of
-- ALL/manual-test-checklists/sessions.md: `:Session marks menu snacks|telescope|fzf` show the same two marks with
-- their shortened labels and a preview of the file (fzf too, since sessions.nvim/marks-menue-mit-fzf-zeigt-keine-dateivorschau).
-- `sessions-marks-kit` checks the kit menu and the fallback on every system. The pickers come from $<NAME>_DIR, .deps, siblings or what lazy.nvim installed; a reported skip without
-- them. No feature: it runs only where they are installed.

-- every window's text, joined; the fzf terminal draws list and preview into its own buffers
local ALL_TEXT = [[(function()
  local out = {}
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    out[#out + 1] = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false), " | ")
  end
  return table.concat(out, " || ")
end)()]]
local FLOATS =
  [[#vim.tbl_filter(function(w) return vim.api.nvim_win_get_config(w).relative ~= "" end,
  vim.api.nvim_list_wins())]]

---@param preview boolean  whether the file's preview is checked
local function engine(kind, wait_ms, preview)
  local steps = {
    { lua = [[_G.reset()]] },
    { keys = (":Session marks menu %s<CR>"):format(kind), note = kind },
    {
      wait = ALL_TEXT
        .. [[:find(_G.label_one, 1, true) ~= nil and ]]
        .. ALL_TEXT
        .. [[:find(_G.label_two, 1, true) ~= nil]],
      timeout = wait_ms,
      note = kind .. ": both marks by their labels",
    },
  }
  if preview then
    steps[#steps + 1] = {
      wait = ALL_TEXT .. [[:find("line 3", 1, true) ~= nil]],
      timeout = wait_ms,
      note = kind .. ": a preview of the file",
    }
  end
  local rest = {
    { expect = [[not _G.noted("not available")]], note = kind .. ": no fallback" },
    { input = "<Esc>" },
    { wait = [[vim.fn.mode() == "n" or vim.fn.mode() == "t"]] },
    { input = "<Esc>" },
    { wait = FLOATS .. " == 0", timeout = 10000, note = kind .. ": closed" },
  }
  for i = 1, #rest do
    steps[#steps + 1] = rest[i]
  end
  return steps
end

local steps = {
  {
    lua = [[local h = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
    _G.with_ui()
    assert(h.add_live("snacks.nvim", "plenary.nvim", "telescope.nvim", "fzf-lua"))
    -- fzf-lua starts an RPC server when it loads; under nested temp dirs the Unix socket path is too long.
    if vim.fn.has("win32") == 0 then
      vim.g.fzf_lua_server = vim.fn.serverstart("/tmp/sessions-marks-" .. vim.fn.getpid())
    end
    require("snacks").setup({ picker = { enabled = true } })
    require("telescope").setup({})
    _G.dir = _G.repo("myrepo")
    local long = {}
    for i = 1, 50 do
      long[i] = "line " .. i
    end
    vim.fn.mkdir(_G.dir .. "/deep/er", "p")
    _G.write(_G.dir .. "/deep/er/one.txt", long)
    _G.write(_G.dir .. "/two.txt", long)
    _G.setup({ chip = { enable = false }, marks = { enable = true } })
    vim.cmd.edit("a.txt")
    local marks = require("sessions.marks")
    marks.add(_G.dir .. "/deep/er/one.txt")
    marks.add(_G.dir .. "/two.txt")
    _G.label_one = marks.label(_G.dir .. "/deep/er/one.txt")
    _G.label_two = marks.label(_G.dir .. "/two.txt")
    _G.reset = function()
      vim.cmd("silent! tabonly | silent! only")
      vim.cmd.edit("a.txt")
    end]],
    note = "two marks, one deep in the tree; all three pickers on the runtimepath",
  },
  {
    expect = [[#_G.label_one < #(_G.dir .. "/deep/er/one.txt") and _G.label_one:find("one.txt", 1, true)]],
    note = "the labels are shortened paths",
  },
}
-- fzf with its preview as well: the line handed to the previewer is `label<Tab>path`, and the menu's own previewer
-- reads the path behind the tab (sessions.nvim/marks-menue-mit-fzf-zeigt-keine-dateivorschau).
local parts =
  { engine("snacks", 10000, true), engine("telescope", 10000, true), engine("fzf", 30000, true) }
for i_part = 1, #parts do
  local part = parts[i_part]
  for i_step = 1, #part do
    steps[#steps + 1] = part[i_step]
  end
end

return {
  id = "sessions.marks-menu-live",
  title = "sessions.nvim: :Session marks menu snacks|telescope|fzf with the real pickers: labels and a preview",
  task = "sessions.nvim/manual-checklist-run",
  sizes = { { rows = 40, cols = 140 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua").add_deps("ui.nvim")]],
      reason = "ui.nvim is not beside this repository",
    },
    { lua = [[vim.fn.executable("fzf") == 1]], reason = "the fzf program is not on PATH" },
    {
      lua = [[(function()
        local h = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        local rtp = vim.o.runtimepath
        local ok = h.add_live("snacks.nvim", "plenary.nvim", "telescope.nvim", "fzf-lua")
        vim.o.runtimepath = rtp
        return ok
      end)()]],
      reason = "snacks.nvim, telescope.nvim, plenary.nvim or fzf-lua is not installed here",
    },
  },
  steps = steps,
}
