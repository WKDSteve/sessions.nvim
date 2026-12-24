-- TESTS/file_start_spec.lua -- `nvim README` in a project: its exit leaves the project's session alone.
-- The same with real processes: TESTS/sheets/sessions-exit.sheet.lua.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("file_start")
  local root = dir .. "/sroot"
  vim.cmd("silent! %bwipeout!")
  local git_stub = H.stub("sessions.git", {
    resolve_name = function()
      return "proj_main"
    end,
    current_branch = function()
      return nil
    end,
  })
  ---@param extra table|nil
  local function setup(extra)
    config.setup(vim.tbl_extend("force", {
      root = root,
      branch_aware = true,
      project_aware = true,
      metadata = false,
      autosave = true,
      chip = { enable = false },
      marks = { enable = false },
      blacklist = { paths = { dir .. "/none/" } },
    }, extra or {}))
  end
  setup()
  for _, name in ipairs({ "a.txt", "b.txt", "README" }) do
    vim.fn.writefile({ name }, dir .. "/" .. name)
  end
  ---@param name string
  local function open(name)
    vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/" .. name))
  end
  ---@param name string
  ---@return string
  local function text(name)
    return H.read(root .. "/" .. name .. ".vim")
  end

  ---The exit of a Neovim that was started with `files` on its command line and did `work`.
  ---@param files string[]|nil  nil: a Neovim without `v:argf`
  ---@param work fun(core: table)|nil
  ---@param extra table|nil
  local function run(files, work, extra)
    vim.cmd("silent! only! | silent! %bwipeout!")
    setup(extra)
    local fresh = H.fresh("sessions.core") -- another process remembers nothing of this one
    rawset(vim.v, "argf", files or false)
    H.fresh("sessions.bindings.autocmds").enable()
    rawset(vim.v, "argf", nil)
    open("README")
    if work then
      work(fresh)
    end
    vim.api.nvim_exec_autocmds("VimLeavePre", { group = "SessionsNvim" })
  end

  open("a.txt")
  open("b.txt")
  H.ok(core.save("proj_main"))
  H.ok(core.save("pinned"))
  H.ok(core.save("other"))
  local big = text("proj_main")
  local readme = dir .. "/README"

  run({ readme })
  H.eq(text("proj_main"), big, "the session of the project is left alone")
  H.contains(text("last"), "README", "the snapshot has the file")
  vim.cmd("args " .. vim.fn.fnameescape(readme))
  run(nil)
  vim.cmd("silent! %argdelete")
  H.eq(text("proj_main"), big, "without v:argf, the argument list says so")
  run({ dir, readme })
  H.eq(text("proj_main"), big, "a file next to a directory is a file")
  run({ readme }, nil, { autosave_name = "pinned" })
  H.contains(text("pinned"), "b.txt", "a pinned session likewise")
  run({ readme }, function(c)
    H.ok(c.load("other"))
    c.forget_current_on_dir_change()
  end)
  H.eq(text("proj_main"), big, "another session that was loaded does not open this one")

  -- once it is the session of this Neovim, the exit saves it as ever -----------------
  local function back()
    vim.fn.writefile(vim.split(big, "\n"), root .. "/proj_main.vim")
  end
  run({ readme }, function(c)
    H.ok(c.load("proj_main"))
    open("README")
    c.forget_current_on_dir_change() -- a :cd below the project
  end)
  H.contains(text("proj_main"), "README", "loaded: the exit saves what was added")
  H.contains(text("proj_main"), "b.txt", "to what it had")
  back()
  run({ readme }, function(c)
    H.ok(c.save())
    open("a.txt")
  end)
  H.contains(text("proj_main"), "a.txt", "saved by hand: so does this one")
  back()
  run({ readme }, function(c)
    H.ok(c.load("other"))
    c.forget_current_on_dir_change()
    H.ok(c.delete("proj_main"))
    H.ok(c.rename("other", "proj_main"))
    open("README")
  end)
  H.contains(text("proj_main"), "README", "and one that was renamed to it")

  -- the other starts ------------------------------------------------------------------
  back()
  run({ readme }, function(c)
    H.ok(c.save())
    H.ok(c.delete("proj_main"))
    back() -- another Neovim writes one meanwhile
  end)
  H.excludes(text("proj_main"), "README", "a deleted one is not its own any more")
  H.ok(core.delete("proj_main"))
  run({ readme })
  H.contains(
    text("proj_main"),
    "README",
    "without a session there is nothing to lose: it is written"
  )
  back()
  run({})
  H.contains(text("proj_main"), "README", "a start without files saves as before")
  back()
  run({ dir })
  H.contains(text("proj_main"), "README", "`nvim .` opens the project: so does it")
  run({ readme }, nil, { branch_aware = false, project_aware = false, save_last = true })
  H.contains(text("last"), "README", "outside a project the snapshot is written by every exit")

  vim.api.nvim_del_augroup_by_name("SessionsNvim")
  git_stub()
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
