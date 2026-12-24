-- Live check with the REAL lazy.nvim (TESTS/sheets/_lazy_init.lua): testing.nvim comes at `VeryLazy`, after
-- `+LastSession` ran, so nobody has registered the view `tests` when the session is loaded. The tree shows the files
-- meanwhile; the spec file that was open is open again once the view is shown. `sessions-tree-tests` checks the same
-- with a hand-made order on every system. lazy.nvim is what is installed on this machine; a reported skip without it.
-- No feature.
return {
  id = "sessions.lazy-tests-live",
  title = "sessions.nvim: with the real lazy.nvim, the open spec file of the view tests is open again when testing.nvim comes late",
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
    },
    {
      lua = [[_G.repo("myrepo")
      _G.write("TESTS/calc_spec.lua", {
        'describe("calc", function()',
        '  it("adds", function() end)',
        "end)",
      })
      _G.write("TESTS/other_spec.lua", { 'it("stands alone", function() end)' })
      vim.cmd.edit("a.txt")]],
      note = "a project with two spec files",
    },
    { keys = ":Filetree source tests<CR>", note = "the tree, on the view tests" },
    { wait = [[_G.tree.is_open() and _G.tree_line("calc_spec.lua") ~= nil]], timeout = 10000 },
    { lua = [[_G.closed_lines = #_G.tree_lines(); _G.tree_on("calc_spec.lua")]] },
    { keys = "l", note = "open the first spec file" },
    { wait = [[#_G.tree_lines() == _G.closed_lines + 1]], note = "its describe is listed" },
    {
      lua = [[_G.kept("open", _G.tree.get_open_nodes("tests"))
      _G.kept("lines", #_G.tree_lines())
      _G.to_editor()]],
      note = "what is open is written down; back in the editor window",
    },
    { expect = [[vim.tbl_contains(_G.kept("open"), "tests:file:TESTS/calc_spec.lua")]] },

    { restart = true, args = { "+LastSession" }, note = "quit, then nvim +LastSession" },
    {
      wait = [[vim.tbl_contains(_G.order, "testing") and vim.tbl_contains(_G.order, "filetree")]],
      timeout = 5000,
    },
    {
      expect = [[_G.in_order("sessions", "filetree", "VimEnter", "VeryLazy", "testing")]],
      note = "testing.nvim came after the session was loaded",
    },
    { wait = [[_G.tree.is_open()]], timeout = 10000, note = "the tree is back" },
    { keys = ":Filetree source tests<CR>", note = "show the view" },
    {
      wait = [[_G.tree.get_view() == "tests" and _G.tree_line("calc_spec.lua") ~= nil]],
      timeout = 10000,
    },
    {
      wait = [[vim.deep_equal(_G.tree.get_open_nodes("tests"), _G.kept("open"))]],
      timeout = 5000,
      note = "the spec file is open again",
    },
    { expect = [[_G.same(#_G.tree_lines(), _G.kept("lines"))]], note = "and only that one" },
  },
}
