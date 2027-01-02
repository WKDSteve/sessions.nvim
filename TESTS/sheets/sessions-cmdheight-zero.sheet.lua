-- Live check: `nvim "+Session load <name>"` with 'cmdheight' 0. Neovim stops at "Press ENTER" after any message of its
-- start then, so what the plugin says waits until the editor is up. Real quits and real new editors with their UI there
-- from the start, as in a terminal; without ui.nvim, where the toast is a message. Read from the screen and the mode.
local SETUP = "+lua dofile('TESTS/sheets/_helpers.lua'); vim.o.cmdheight = 0; _G.persistent(); "
  .. "_G.setup({ chip = { enable = false } })"

local steps = {
  {
    lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
    _G.persistent()
    _G.repo("myrepo")
    _G.setup({ chip = { enable = false } })
    vim.cmd.edit("a.txt")
    vim.cmd("Session save main")
    vim.cmd("Session save-tab work")]],
    note = "a saved session `main` and a saved tab `work`",
  },
  { expect = [[_G.stored("main.vim")]] },
}
local cases = {
  { "+Session load main", "[sessions] loaded: " },
  { "+Session load-tab work", "[sessions] tab session loaded: " },
}
for i = 1, #cases do
  local command, says = cases[i][1], cases[i][2]
  local more = {
    {
      restart = true,
      args = { SETUP, command },
      note = "nvim " .. command .. ", cmdheight 0",
    },
    { expect = "vim.o.cmdheight == 0" },
    { expect = [[not vim.api.nvim_get_mode().blocking]], note = 'no "Press ENTER"' },
    {
      expect = [[_G.has(vim.fn.execute("messages"), "]] .. says .. [[")]],
      note = "the load was reported",
    },
    { expect = [[_G.same(_G.shown(), { "a.txt" })]], note = "and the file is there" },
  }
  for j = 1, #more do
    steps[#steps + 1] = more[j]
  end
end

return {
  id = "sessions.cmdheight-zero",
  title = "sessions.nvim: with cmdheight 0, nvim +Session load <name> does not stop at Press ENTER",
  ui = "before-enter",
  sizes = { { rows = 24, cols = 250 } },
  steps = steps,
}
