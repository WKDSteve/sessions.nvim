-- TESTS/literal_names_spec.lua -- a folder may really be called `$NAME`. With NAME set, `vim.fs` answers for the
-- folder the variable names: another project, whose session a save then wrote over.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local git = require("sessions.git")
  local uv = vim.uv
  local dir, cleanup = H.fixture("literal_names")
  dir = vim.fs.normalize(assert(uv.fs_realpath(dir)), { expand_env = false })
  local home = assert(uv.cwd())
  vim.cmd("silent! %bwipeout!")
  vim.env.SESSIONS_SPEC_LIT = "val"
  local OWN, OTHER = dir .. "/w/$SESSIONS_SPEC_LIT", dir .. "/w/val"

  ---@param path string
  ---@param text string
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(vim.split(text, "\n"), path)
  end
  ---@param project string
  ---@param branch string
  local function repo(project, branch)
    put(project .. "/.git/HEAD", "ref: refs/heads/" .. branch)
    put(project .. "/.git/refs/heads/" .. branch, ("a"):rep(40))
    put(project .. "/src/a.txt", "a")
  end
  repo(OWN, "own")
  repo(OTHER, "own") -- the same branch: the names differ in the project only

  local function setup(extra)
    config.setup(vim.tbl_extend("force", {
      root = dir .. "/sroot",
      branch_aware = true,
      project_aware = true,
      autosave = false,
      save_last = false,
      chip = { enable = false },
      blacklist = { paths = { dir .. "/none/" } },
    }, extra or {}))
  end
  setup()
  ---Neovim's own `:cd` puts the variable in as well.
  ---@param path string
  local function cd(path)
    assert(uv.chdir(path))
    core.forget_current_on_dir_change()
  end
  ---@param path string
  local function open(path)
    local buf = vim.fn.bufadd(path)
    vim.bo[buf].buflisted = true
    vim.api.nvim_set_current_buf(buf)
  end

  -- the session of the other project is not written over -------------------------------
  cd(OTHER .. "/src")
  open(OTHER .. "/src/a.txt")
  H.ok(core.save())
  local other = dir .. "/sroot/val_own.vim"
  local before = H.read(other)
  vim.cmd("silent! %bwipeout!")
  cd(OWN .. "/src")
  open(OWN .. "/src/a.txt")
  local ok, path = core.save()
  H.ok(ok)
  H.eq(H.read(other), before, "the session of the project the variable names is untouched")
  H.eq(vim.fs.basename(path or ""), "SESSIONS_SPEC_LIT_own.vim", "the own one has the own name")

  -- the root, by every way to it --------------------------------------------------------
  H.eq(git.project_root({ ".git" }), OWN, "the project is found by its real name")
  put(OWN .. "/x.rockspec", "")
  H.eq(git.project_root({ "*.rockspec" }), OWN, "by a pattern as well")
  H.eq(git.project_root({ "no-such-marker-5b1e" }), nil, "a marker nothing carries finds no root")
  local no_lib = H.stub("lib.nvim.fs.find_upward_dir", false)
  H.eq(git.project_root({ ".git" }), OWN, "and without lib.nvim")
  no_lib()

  -- the branch, and what is asked about it ----------------------------------------------
  put(OWN .. "/.git/HEAD", "ref: refs/heads/only-here")
  put(OWN .. "/.git/refs/heads/only-here", ("b"):rep(40))
  H.eq(git.current_branch(), "only-here", "the branch is that of this folder")
  H.ok(
    git.branch_exists(OWN, "only-here"),
    "delete-stale does not take its session for a stale one"
  )
  H.falsy(git.branch_exists(OTHER, "only-here"))

  -- the marks of the project ---------------------------------------------------------------
  put(OWN .. "/.git/HEAD", "ref: refs/heads/own") -- the branch is a part of the key, too
  local marks = require("sessions.marks")
  setup({ marks = { enable = true, scope = "project", defaults = {}, import_harpoon = false } })
  cd(OTHER .. "/src")
  H.ok(marks.add(OTHER .. "/src/a.txt"))
  local their_store = marks.store_path()
  local theirs = H.read(their_store)
  cd(OWN .. "/src")
  H.ok(marks.add(OWN .. "/src/a.txt"))
  H.eq(H.read(their_store), theirs, "the list of the other project is untouched")
  H.eq(#marks.list(), 1, "the own list has the own mark only")
  local from_src = marks.store_path()
  cd(OWN)
  H.eq(marks.store_path(), from_src, "one list for the whole project")
  -- (an ordinary project keeps the key lib.nvim gives it: its list is found again)
  cd(OTHER .. "/src")
  local key = require("lib.nvim.fs.project_key")()
  H.contains(marks.scope_key(), "val-" .. vim.fn.sha256(key):sub(1, 8))
  cd(OWN .. "/src")

  -- toggle-track asks the repository the session is in ------------------------------------
  put(OWN .. "/dots/s.vim", "")
  setup({ root = dir .. "/unused" })
  config.cfg.root = OWN .. "/dots"
  local real_system, cwds, said = vim.system, {}, 0
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(cmd, opts, on_exit)
    -- the folder git is asked in: `-C <dir>`, or the working directory
    cwds[#cwds + 1] = opts.cwd or cmd[vim.fn.index(cmd, "-C") + 2]
    on_exit({ code = 0, stdout = "H s.vim" })
    return { wait = function() end }
  end
  local notify = H.stub("lib.nvim.notify", {
    create = function()
      local function rec()
        said = said + 1
      end
      return { info = rec, warn = rec, error = rec }
    end,
  })
  H.fresh("sessions.bindings.usercmds").toggle_track("s")
  vim.wait(5000, function()
    return said > 0
  end, 10)
  vim.system = real_system
  notify()
  package.loaded["sessions.bindings.usercmds"] = nil
  H.eq(#cwds, 2, "the flag is read and set")
  H.eq(cwds[1], OWN, "it is read in the own repository")
  H.eq(cwds[2], OWN, "and set there")

  -- a load from elsewhere goes on in the folder of the session --------------------------------
  if vim.fn.has("win32") == 1 then
    print("n/a  loading a session of a $NAME folder: `:edit` puts the variable in on Windows")
  else
    for _, relative in ipairs({ false, true }) do
      setup({ relative_paths = relative })
      vim.cmd("silent! %bwipeout!")
      cd(OWN)
      open(OWN .. "/src/a.txt")
      H.ok(core.save("mine"))
      H.ok(core.save_tab("part"))
      vim.cmd("silent! %bwipeout!")
      cd(relative and OWN or dir)
      local stored = H.read(dir .. "/sroot/mine.vim")
      H.ok(core.load("mine"))
      H.eq(uv.cwd(), OWN, "the working directory is the own folder")
      H.eq(vim.api.nvim_buf_get_name(0), OWN .. "/src/a.txt", "with the own file")
      if not relative then
        H.eq(vim.v.this_session, dir .. "/sroot/mine.vim", "v:this_session is the stored file")
        cd(dir)
        H.ok(core.load_tab("part"))
        H.eq(uv.cwd(), OWN, "the same for a tab snapshot")
        vim.cmd("tabclose")
      end
      H.eq(H.read(dir .. "/sroot/mine.vim"), stored, "the stored file is not changed")
      H.eq(vim.env.SESSIONS_NVIM_PATH_1, nil, "no variable is left behind")
    end
    -- a variable the user wrote for a moved folder is one
    vim.env.SESSIONS_SPEC_NEW = OTHER
    setup({ root_remap = { ["/moved/away"] = "$SESSIONS_SPEC_NEW" } })
    put(dir .. "/sroot/remapped.vim", "cd /moved/away/src")
    cd(dir)
    H.ok(core.load("remapped"))
    H.eq(uv.cwd(), OTHER .. "/src", "root_remap is expanded")
    vim.env.SESSIONS_SPEC_NEW = nil
    cd(dir)
  end

  -- ordinary projects keep their names ------------------------------------------------------
  setup()
  for name, want in pairs({
    app = "app_main",
    ["My Project"] = "My-Project_main",
    ["a.b_c"] = "a-b_c_main",
    ["~tilde"] = "tilde_main",
    ["50%"] = "50_main",
  }) do
    repo(dir .. "/plain/" .. name, "main")
    cd(dir .. "/plain/" .. name .. "/src")
    H.eq(git.resolve_name(config.cfg), want, name .. " is called as ever")
  end

  -- what the user writes is expanded, and once ------------------------------------------------
  vim.env.SESSIONS_SPEC_OUTER = dir .. "/w/$SESSIONS_SPEC_LIT"
  setup({ root = "$SESSIONS_SPEC_OUTER/typed" })
  H.eq(
    config.cfg.root,
    OWN .. "/typed",
    "a configured root: its variable, not the name in the value"
  )
  setup({ root = "~/sessions-spec-unused" })
  H.excludes(config.cfg.root, "~", "and the tilde")
  vim.env.SESSIONS_SPEC_OUTER = nil

  assert(uv.chdir(home))
  vim.env.SESSIONS_SPEC_LIT = nil
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
