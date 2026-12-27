-- TESTS/extra_script_spec.lua -- a session runs no second file.
--
-- `:mksession` ends a script with `source <name>x.vim` when that file is there, so loading `fo` also loaded `fox`.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("extra_script")
  local root = dir .. "/sroot"

  local function setup()
    config.setup({
      root = root,
      branch_aware = false,
      project_aware = false,
      metadata = false,
      autosave = false,
      autoload = false,
      blacklist = { paths = { dir .. "/none/" } },
    })
  end

  local function clear()
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    vim.cmd("silent! %bwipeout!")
  end

  ---@return boolean
  local function open(name)
    return vim.fn.bufnr(name) ~= -1
  end

  vim.fn.mkdir(dir .. "/work", "p")
  vim.fn.writefile({ "a" }, dir .. "/work/a.txt")
  vim.fn.writefile({ "b" }, dir .. "/work/b.txt")
  local home = vim.fn.getcwd()
  setup()

  for _, kind in ipairs({
    { save = core.save, load = core.load, file = "/fo.vim" },
    { save = core.save_tab, load = core.load_tab, file = "/.tabs/fo.vim" },
  }) do
    clear()
    vim.fn.delete(root, "rf") -- the files of the round before: one is found by its name below
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/work/b.txt"))
    H.ok(kind.save("fox"))
    clear()
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/work/a.txt"))
    H.ok(kind.save("fo"))

    local found = root .. kind.file
    local text = table.concat(vim.fn.readfile(found), "\n")
    H.ok(not text:find("s:sx", 1, true), "the saved script holds no x.vim block")

    clear()
    H.ok(kind.load("fo"))
    H.ok(open("a.txt"), "the session itself is loaded")
    H.ok(not open("b.txt"), "nothing of fox")

    -- a file of an earlier version still has the block: loaded without it, and left as it is
    local lines = vim.fn.readfile(found)
    vim.list_extend(lines, {
      [[let s:sx = expand("<sfile>:p:r")."x.vim"]],
      "if filereadable(s:sx)",
      [[  exe "source " . fnameescape(s:sx)]],
      "endif",
    })
    vim.fn.writefile(lines, found)
    clear()
    H.ok(kind.load("fo"))
    H.ok(open("a.txt") and not open("b.txt"), "an old file runs no fox either")
    H.eq(
      table.concat(vim.fn.readfile(found), "|"),
      table.concat(lines, "|"),
      "the file of the user is not changed"
    )
  end

  clear()
  vim.api.nvim_set_current_dir(home)
  cleanup()
end
