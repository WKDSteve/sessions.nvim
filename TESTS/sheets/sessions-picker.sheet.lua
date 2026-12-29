-- Live check: section 4 of ALL/manual-test-checklists/sessions.md. :SessionLoad is a lib.nvim.pick list: the stand-in
-- of lib.nvim takes what it hands over and plays its actions back. The real engines: sessions-picker-live.
return {
  id = "sessions.picker",
  feature = "sessions.picker",
  title = "sessions.nvim: :SessionLoad hands over items and previews, <CR> loads, <C-d> deletes the selection",
  task = "sessions.nvim/manual-checklist-run",
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua").add_deps("ui.nvim")]],
      reason = "ui.nvim is not beside this repository",
    },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      _G.with_ui()
      _G.repo("myrepo")
      vim.cmd.edit("a.txt")
      _G.setup({ chip = { enable = false } })]],
    },
    { keys = ":SessionLoad<CR>", note = "zero sessions" },
    { expect = [[_G.noted("no sessions saved yet")]], note = "a note, no picker window" },
    {
      expect = [[#vim.tbl_filter(function(w)
        return vim.api.nvim_win_get_config(w).relative ~= "" and
          vim.bo[vim.api.nvim_win_get_buf(w)].buftype == "prompt"
      end, vim.api.nvim_list_wins()) == 0]],
    },

    { keys = ":Session save with-meta<CR>" },
    { keys = ":Session save other<CR>" },
    { keys = ":Session save third<CR>" },
    { lua = [[os.remove(_G.STORE .. "/.other.json")]], note = "a session with no metadata" },
    {
      lua = [[_G.fake = require("lib.nvim.pick").testing.fake()
      _G.call = function() return _G.fake.calls[#_G.fake.calls] end
      _G.item = function(name)
        for _, it in ipairs(_G.call().opts.items) do
          if it.name == name then
            return it
          end
        end
      end
      _G.preview = function(name)
        return table.concat(_G.call().opts.preview(_G.item(name), {}).lines, "\n")
      end]],
    },
    { keys = ":SessionLoad<CR>", note = "the stand-in takes it" },
    { expect = [[#_G.call().opts.items == 3]] },
    {
      expect = [[(function()
        local p = _G.preview("with-meta")
        return _G.has(p, "Saved:") and _G.has(p, "Branch: main") and _G.has(p, "Cwd:")
          and _G.has(p, "Buffers:") and _G.has(p, "a.txt")
      end)()]],
      note = "the preview: timestamp, branch, cwd, buffers",
    },
    {
      expect = [[_G.has(_G.preview("other"), "(no metadata recorded")]],
      note = "no metadata says so, no blank pane",
    },
    {
      lua = [[vim.cmd.edit("b.txt")
      _G.fake:pick(_G.item("with-meta"))]],
      note = "<CR> on an entry",
    },
    { expect = [[_G.current() == "with-meta" and vim.deep_equal(_G.shown(), { "a.txt" })]] },

    { lua = [[_G.forget()]] },
    { keys = ":SessionLoad<CR>" },
    {
      lua = [[_G.call().opts.actions.delete.fn({ items = { _G.item("other"), _G.item("third") } }, _G.call().handle)]],
      note = "<C-d> with two selected",
    },
    {
      wait = [[vim.api.nvim_get_current_win() ~= nil and
        _G.text(vim.api.nvim_win_get_buf(0)):find("Delete 2 session", 1, true) ~= nil]],
      note = "one question for both",
    },
    { keys = "y" },
    { wait = [[_G.noted("deleted: other, third")]], note = "every deleted name" },
    { expect = [[not _G.stored("other.vim") and not _G.stored("third.vim")]] },
    {
      expect = [[#_G.call().opts.items == 1 and _G.item("with-meta") ~= nil]],
      note = "the list opens again without them",
    },
    { lua = [[_G.fake:restore()]] },
  },
  -- The real engines: sessions-picker-live, where they are installed.
}
