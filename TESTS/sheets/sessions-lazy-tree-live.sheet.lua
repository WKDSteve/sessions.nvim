-- Live check with the REAL lazy.nvim (TESTS/sheets/_lazy_init.lua): the order of a config, where filetree.nvim and
-- testing.nvim come at `VeryLazy`, after `+LastSession` ran. The session needs the tree earlier: its `require` makes
-- lazy.nvim load filetree.nvim and run its setup at that moment. `sessions-tree-closed`, `-tree-git-group` and
-- `-tree-git` check the same with a hand-made order on every system; here
--   1. the head of the buffers and the group of the new files in git are closed, the files are shown, quit: both views
--      come back closed, the other group of git open;
--   2. quit on the view git: the tree is back on it.
-- lazy.nvim is what is installed on this machine; a reported skip without it. No feature.
local LAST = { "+LastSession" }

return {
  id = "sessions.lazy-tree-live",
  title = "sessions.nvim: with the real lazy.nvim, closed groups stay closed and the view git comes back after +LastSession",
  task = "sessions.nvim/abnahme-own-tree-open-nodes-in-a-session",
  minit = "TESTS/sheets/_lazy_init.lua",
  ui = "before-enter",
  sizes = { { rows = 24, cols = 100 } },
  requires = {
    { lua = "_G.lazy_found == true", reason = "lazy.nvim is not installed here" },
    {
      lua = "_G.H.add_deps('ui.nvim', 'filetree.nvim')",
      reason = "filetree.nvim or ui.nvim is not beside this repository",
    },
  },
  steps = {
    {
      wait = [[vim.tbl_contains(_G.order, "testing") and vim.tbl_contains(_G.order, "filetree")]],
      timeout = 5000,
      note = "a start without a session: everything has come",
    },
    {
      expect = [[_G.in_order("sessions", "VimEnter", "VeryLazy", "filetree") and _G.in_order("VeryLazy", "testing")]],
      note = "the tree at VeryLazy",
    },
    {
      -- a step of its own: several git processes
      lua = [[_G.repo("myrepo")
      _G.write("a.txt", { "a", "changed" })
      _G.write("c.txt", { "new" })
      vim.cmd.edit("b.txt")
      vim.cmd.edit("a.txt")]],
      note = "a project with one changed and one new file, two files in the editor",
    },

    { keys = ":Filetree source buffers<CR>", note = "the tree, on its view buffers" },
    { wait = [[_G.tree.is_open() and _G.tree_line("b.txt") ~= nil]], timeout = 10000 },
    { lua = [[_G.tree_on("Buffers")]] },
    { keys = "h", note = "close its only group" },
    { wait = [[_G.tree_line("b.txt") == nil]], note = "the buffers are folded away" },
    { keys = ":Filetree source git<CR>", note = "over to git" },
    {
      wait = [[_G.tree_line("Untracked") ~= nil and _G.tree_line("c.txt") ~= nil]],
      timeout = 10000,
      note = "git status answered",
    },
    { lua = [[_G.tree_on("Untracked")]] },
    { keys = "h", note = "close the group of the new files" },
    { wait = [[_G.tree_line("c.txt") == nil]] },
    { expect = [[_G.tree_line("a.txt") ~= nil]], note = "the other group stays open" },
    { keys = ":Filetree source files<CR>", note = "over to the files" },
    { wait = [[_G.tree.get_view() == "files" and _G.tree_line("b.txt") ~= nil]], timeout = 10000 },
    { lua = [[_G.to_editor()]] },

    { restart = true, args = LAST, note = "quit, then nvim +LastSession" },
    {
      wait = [[vim.tbl_contains(_G.order, "testing") and vim.tbl_contains(_G.order, "filetree")]],
      timeout = 5000,
    },
    {
      expect = [[_G.in_order("sessions", "filetree", "VimEnter", "VeryLazy", "testing")]],
      note = "the session had the tree loaded before VeryLazy, once",
    },
    { wait = [[_G.tree.is_open() and _G.tree_line("b.txt") ~= nil]], timeout = 10000 },
    { expect = [[_G.same(_G.tree.get_view(), "files")]], note = "the tree is back on the files" },
    { keys = ":Filetree source buffers<CR>" },
    {
      wait = [[_G.tree.get_view() == "buffers" and _G.tree_line("Buffers") ~= nil]],
      timeout = 10000,
    },
    {
      expect = [[#vim.fn.getbufinfo({ buflisted = 1 }) >= 2 and _G.tree_line("b.txt") == nil]],
      note = "there are buffers, and their group is still closed",
    },
    { keys = ":Filetree source git<CR>" },
    {
      wait = [[_G.tree_line("Untracked") ~= nil and _G.tree_line("a.txt") ~= nil]],
      timeout = 10000,
      note = "git status answered: the group of the changed files is open",
    },
    { expect = [[_G.tree_line("c.txt") == nil]], note = "the closed one is closed" },
    { expect = [[_G.same(_G.tree.get_open_nodes("git"), { "git:root", "git:changes" })]] },

    { lua = [[_G.to_editor()]], note = "this time the tree stays on git" },
    { restart = true, args = LAST, note = "quit, then nvim +LastSession" },
    {
      wait = [[vim.tbl_contains(_G.order, "testing") and vim.tbl_contains(_G.order, "filetree")]],
      timeout = 5000,
    },
    {
      wait = [[_G.tree.is_open() and _G.tree_line("Untracked") ~= nil and _G.tree_line("a.txt") ~= nil]],
      timeout = 10000,
      note = "git status answered",
    },
    { expect = [[_G.same(_G.tree.get_view(), "git")]], note = "the tree is on git again" },
    { expect = [[_G.same(_G.tree.get_open_nodes("git"), { "git:root", "git:changes" })]] },
    {
      expect = [[vim.api.nvim_get_current_win() ~= _G.tree.get_winid()]],
      note = "the focus is in the editor",
    },
  },
}
