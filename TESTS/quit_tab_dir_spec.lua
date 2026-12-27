-- TESTS/quit_tab_dir_spec.lua -- quitting from a tab or window with a directory of its own writes the session of the
-- editor's directory, not that of the folder the tab is in.
--
-- `load-tab` gives its tab the directory of the snapshot (`:tcd`). Quit there, the autosave named the session after
-- that folder and wrote the whole workspace over a session nobody had loaded.

return function(H)
  local api = vim.api
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("quit_tab_dir")
  local home = vim.fn.getcwd()
  local root = dir .. "/sroot"
  local saved_sessionoptions = vim.o.sessionoptions

  local function setup(extra)
    config.setup(vim.tbl_deep_extend("force", {
      root = root,
      branch_aware = true,
      project_aware = true,
      autosave = false,
      autoload = false,
      blacklist = { paths = { dir .. "/none/" } },
    }, extra or {}))
  end
  setup()

  -- two projects, each on a branch of its own
  for folder, branch in pairs({ here = "one", there = "two" }) do
    vim.fn.mkdir(dir .. "/" .. folder .. "/.git", "p")
    vim.fn.writefile({ "ref: refs/heads/" .. branch }, dir .. "/" .. folder .. "/.git/HEAD")
    vim.fn.writefile({ folder }, dir .. "/" .. folder .. "/" .. folder .. ".txt")
  end

  local function clear()
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    vim.cmd("silent! %bwipeout!")
  end

  ---A Neovim that was just started in `folder`: nothing loaded or saved yet.
  ---@return table core
  local function start(folder)
    clear()
    vim.api.nvim_set_current_dir(dir .. "/" .. folder)
    local core = H.fresh("sessions.core")
    vim.cmd("edit " .. folder .. ".txt")
    return core
  end

  ---@param path string
  ---@return string
  local function real(path)
    return vim.fs.normalize(vim.uv.fs_realpath(path) or path, { expand_env = false })
  end

  ---@param name string
  ---@return string
  local function stored(name)
    return H.read(root .. "/" .. name .. ".vim")
  end

  require("sessions.bindings.autocmds").enable()

  -- the other project has a session, and a tab snapshot was taken in it
  local core = start("there")
  H.ok(core.save())
  H.eq(core.current(), "there_two", "fixture: its session")
  H.ok(core.save_tab("snap"))
  local theirs = stored("there_two")

  ---What quitting does, and what it must leave behind.
  local function quit(label)
    local ok, path = core.save(nil, { autosave = true })
    H.ok(ok, label .. ": " .. tostring(path))
    H.eq(vim.fs.basename(path), "here_one.vim", label .. ": the session of the editor's directory")
    H.eq(stored("there_two"), theirs, label .. ": the other one is as it was")
    local meta = core.metadata("here_one")
    H.eq(real(meta.cwd), real(dir .. "/here"), label .. ": it says where it belongs")
    H.eq(meta.branch, "one", label .. ": and on which branch")
    H.ok(core.save_last())
    local last = core.metadata("last")
    H.eq(real(last.cwd), real(dir .. "/here"), label .. ": the snapshot too")
    H.eq(last.branch, "one", label .. ": with its branch")
  end

  -- nothing loaded, then `load-tab`, quit in that tab
  core = start("here")
  H.ok(core.load_tab("snap"))
  H.eq(real(vim.fn.getcwd(0, 0)), real(dir .. "/there"), "fixture: the tab is in the other folder")
  quit("after load-tab")

  -- a session loaded, then `load-tab`, a look at the first tab (that forgets the active session) and back
  core = start("here")
  H.ok(core.save())
  core = start("here")
  H.ok(core.load("here_one"))
  H.ok(core.load_tab("snap"))
  vim.cmd("tabprevious")
  vim.cmd("tabnext")
  H.eq(core.current(), nil, "fixture: no active session by now")
  quit("after a change of the tab")

  -- a `:tcd` and an `:lcd` of one's own
  for _, command in ipairs({ "tcd", "lcd" }) do
    core = start("here")
    vim.cmd("tabnew")
    vim.cmd[command](vim.fn.fnameescape(dir .. "/there"))
    vim.cmd("edit there.txt")
    quit(command)
  end

  -- with `relative_paths` the directory of the editor is what stands for the project
  setup({ relative_paths = true })
  core = start("here")
  H.ok(core.load_tab("snap"))
  quit("relative_paths")
  local content = stored("here_one")
  H.ok(
    content:find("\ncd {{SESSION_ROOT}}", 1, true),
    "the editor's directory moves with the session"
  )
  H.ok(content:find("tcd [^\n]*there"), "and the tab keeps the other folder")
  setup()

  -- by hand it is the tab one is in, as before
  core = start("here")
  H.ok(core.load_tab("snap"))
  H.ok(core.save())
  H.eq(core.current(), "there_two", "a save by hand names the folder of the tab")

  clear()
  pcall(api.nvim_del_augroup_by_name, "SessionsNvim")
  vim.api.nvim_set_current_dir(home)
  vim.o.sessionoptions = saved_sessionoptions
  cleanup()
end
