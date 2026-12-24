-- Live check: `nvim "+Session load <name>"` (the start variant of the task startup-load-notify-without-prefix): what
-- the start shows, with the chip and without it. Every start is the `restart` step of testing.nvim, a real quit and a
-- real new editor on the same sandbox, command line `+Session load main` after the setup. The question was whether a
-- text without the `[sessions]` prefix shows up: every toast of the plugin has to carry it, and neither the toasts nor
-- `:messages` may hold the bare echo `Session load main`.
local SETUP = "dofile('TESTS/sheets/_helpers.lua'); _G.persistent(); "

return {
  id = "sessions.startup-load",
  feature = "sessions.chip",
  title = "sessions.nvim: nvim +Session load <name> shows only prefixed toasts, with the chip and without it",
  task = "sessions.nvim/startup-load-notify-without-prefix",
  sizes = { { rows = 40, cols = 120 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua").add_deps("ui.nvim")]],
      reason = "ui.nvim is not beside this repository",
    },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      _G.persistent()
      _G.repo("myrepo")
      _G.setup({ chip = { enable = false } })
      vim.cmd.edit("a.txt")
      vim.cmd("Session save main")]],
      note = "a saved session `main` in a real project",
    },
    { expect = [[_G.stored("main.vim")]] },

    -- without the chip: the loaded notify is the feedback
    {
      restart = true,
      args = { "+lua " .. SETUP .. "_G.setup({ chip = { enable = false } })", "+Session load main" },
      note = "nvim +Session load main, chip off",
    },
    { expect = [[_G.current() == "main"]], note = "the session is loaded" },
    { expect = [[_G.noted("loaded:")]], note = "the toast says it" },
    {
      expect = [[(function()
        for _, entry in ipairs(require("lib.nvim.notify.popup").history("sessions")) do
          if not tostring(entry.message):find("^%[sessions%] ") then
            return false
          end
        end
        return #require("lib.nvim.notify.popup").history("sessions") > 0
      end)()]],
      note = "every toast carries the [sessions] prefix",
    },
    {
      expect = [[not vim.fn.execute("messages"):find("Session load", 1, true)]],
      note = "and :messages holds no bare echo of the command",
    },

    -- with the chip: no loaded notify at all, the chip is the feedback
    {
      restart = true,
      args = {
        "+lua "
          .. SETUP
          .. "_G.with_ui(); _G.setup({ chip = { enable = true, timeout_ms = 60000 } })",
        "+Session load main",
      },
      note = "nvim +Session load main, chip on",
    },
    { expect = [[_G.current() == "main"]], note = "the session is loaded" },
    { expect = [[not _G.noted("loaded:")]], note = "no loaded notify: the chip replaces it" },
    {
      expect = [[(function()
        for _, entry in ipairs(require("lib.nvim.notify.popup").history("sessions")) do
          if not tostring(entry.message):find("^%[sessions%] ") then
            return false
          end
        end
        return true
      end)()]],
      note = "whatever toast there is carries the prefix",
    },
    {
      expect = [[not vim.fn.execute("messages"):find("Session load", 1, true)]],
      note = "no bare echo in :messages",
    },
  },
  manual = {
    "In a real terminal with your own config: nvim '+Session load <name>' shows nothing without the [sessions] prefix (only its own notify backend is open; a stand-in that comes at VeryLazy is sessions-lazy-startup-live)",
  },
}
