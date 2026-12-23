-- Live check: abnahme-offene-lesekopien-nach-echtem-neovim-neustart, the part that belongs to sessions.nvim: the open
-- reading copies of casedesk.nvim (`:Log view`) with their time column, range and filter come back after a real quit and
-- a real new editor, and a save in the middle of work leaves them standing. casedesk.nvim itself is private and not in
-- the public CI: its side is the stand-in of TESTS/sheets/_casedesk_double.lua (`session_state`, `open_log`, `:Log`).
-- The `restart` step quits as a person does (VimLeavePre writes the session) and starts again on the same sandbox.
local SETUP =
  "dofile('TESTS/sheets/_helpers.lua'); _G.persistent(); _G.setup({ chip = { enable = false } }); "

return {
  id = "sessions.logviews-restart",
  feature = "sessions.autosave",
  title = "sessions.nvim: open reading copies with range and filter come back after quit and restart",
  task = "sessions.nvim/abnahme-offene-lesekopien-nach-echtem-neovim-neustart",
  sizes = { { rows = 40, cols = 120 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      _G.persistent()
      _G.dir = _G.repo("myrepo")
      _G.setup({ chip = { enable = false } })
      dofile(_G.ROOT .. "/TESTS/sheets/_casedesk_double.lua")
      _G.write(_G.dir .. "/app.log", { "one" })
      _G.write(_G.dir .. "/other.log", { "two" })
      vim.cmd.edit("a.txt")
      _G.open_copy(_G.dir .. "/app.log", {
        tz = "utc",
        from = "2026-03-02 23:00:00.000",
        to = "2026-03-03 00:00:00.000",
        range_tz = "original",
        filter = { { field = "text", mode = "substr", term = "x", negate = false } },
      })
      _G.open_copy(_G.dir .. "/other.log", { tz = "original" })]],
      note = "a project with a file and two reading copies: one with time column, range and filter",
    },
    { expect = [[vim.tbl_count(_G.copies()) == 2 and #_G.wins() == 3]], note = "three windows" },

    -- a save in the middle of work, the cursor in a copy
    {
      lua = [[for _, w in ipairs(_G.wins()) do
        local state = vim.b[vim.api.nvim_win_get_buf(w)].sheet_copy
        if state and state.path:find("app.log", 1, true) then
          vim.api.nvim_set_current_win(w)
        end
      end
      vim.cmd("Session save logs")]],
      note = "Session save with the cursor in the copy",
    },
    {
      expect = [[vim.tbl_count(_G.copies()) == 2 and #_G.wins() == 3]],
      note = "both copies are still there, no doubled split",
    },
    {
      expect = [[vim.b.sheet_copy ~= nil and vim.b.sheet_copy.path:find("app.log", 1, true) ~= nil]],
      note = "and the cursor is in the copy it was in",
    },
    {
      expect = [[_G.stored(".logs.logviews.json")]],
      note = "the sidecar of the session is written",
    },

    {
      restart = true,
      args = {
        "+lua " .. SETUP .. "dofile('TESTS/sheets/_casedesk_double.lua')",
        "+LastSession",
      },
      note = "quit, then nvim +LastSession",
    },
    { expect = [[vim.tbl_count(_G.copies()) == 2]], note = "both copies are open again" },
    { expect = [[#_G.wins() == 3]], note = "in a layout with no doubled splits" },
    {
      expect = [[(function()
        local c = _G.copies()
        local app
        for path, state in pairs(c) do
          if path:find("app.log", 1, true) then
            app = state
          end
        end
        return app ~= nil
          and app.tz == "utc"
          and app.from == "2026-03-02 23:00:00.000"
          and app.to == "2026-03-03 00:00:00.000"
          and app.range_tz == "original"
          and app.filter ~= nil
          and #app.filter == 1
          and app.filter[1].term == "x"
      end)()]],
      note = "log, time column, range and filter are the ones of the quit",
    },
    {
      expect = [[vim.b.sheet_copy ~= nil and vim.b.sheet_copy.path:find("app.log", 1, true) ~= nil]],
      note = "the cursor is in the copy it was in",
    },
  },
  manual = {
    "With the real casedesk.nvim and your own config (both lazy = false): :Log view <file>, gz and gf, quit, start, load the session: copy, range, time mode and filter are there",
  },
}
