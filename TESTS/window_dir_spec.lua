-- TESTS/window_dir_spec.lua -- entering a window with a directory of its own fires `DirChanged` too. A session under
-- a name of its own must stay the active one, or the next bare save goes to the session of the project.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("window_dir")
  local home = vim.fn.getcwd()
  vim.cmd("silent! %bwipeout!")
  vim.fn.mkdir(dir .. "/sub", "p")
  vim.fn.writefile({ "a" }, dir .. "/a.txt")
  vim.fn.writefile({ "b" }, dir .. "/b.txt")
  local restore = H.stub("sessions.git", {
    resolve_name = function()
      return "proj_main"
    end,
    current_branch = function()
      return "main"
    end,
  })
  config.setup({
    root = dir .. "/sroot",
    autosave = false,
    save_last = false,
    chip = { enable = false },
    blacklist = { paths = { dir .. "/none/" } },
  })
  require("sessions.bindings.autocmds").enable()

  vim.cmd.edit(vim.fn.fnameescape(dir .. "/a.txt"))
  vim.cmd("split " .. vim.fn.fnameescape(dir .. "/b.txt"))
  vim.cmd.lcd(vim.fn.fnameescape(dir .. "/sub"))

  H.ok(core.save("proj_main_2"))
  vim.cmd("wincmd w")
  H.eq(core.current(), "proj_main_2", "leaving the window with its own directory keeps the session")
  vim.cmd("wincmd w")
  H.eq(core.current(), "proj_main_2", "and so does entering it")
  local _, path = core.save()
  H.eq(vim.fs.basename(path), "proj_main_2.vim", "a bare save goes to it")

  H.ok(core.load("proj_main_2"))
  vim.cmd("wincmd w")
  H.eq(core.current(), "proj_main_2", "the same after a load")

  H.ok(core.rename("proj_main_2", "mine"))
  vim.cmd("wincmd w")
  H.eq(core.current(), "mine", "and after a rename")

  -- a directory that was really changed, and a name the project gives, are forgotten as before
  vim.cmd.lcd(vim.fn.fnameescape(dir))
  H.eq(core.current(), nil, "a :lcd by the user forgets it")
  H.ok(core.save("proj_main"))
  vim.cmd("wincmd w")
  H.eq(core.current(), nil, "a name that is resolved again is forgotten")
  H.ok(core.save("proj_main"))
  H.ok(core.rename("proj_main", "own"))
  vim.cmd("wincmd w")
  H.eq(core.current(), "own", "one that was renamed to a name of its own is not")

  restore()
  vim.api.nvim_del_augroup_by_name("SessionsNvim")
  vim.cmd("silent! only!")
  vim.cmd.cd(vim.fn.fnameescape(home))
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
