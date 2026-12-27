-- TESTS/windows_dollar_spec.lua -- on Windows `:mksession` writes `cd C:/w/$NAME` for a folder of that name, without a
-- backslash. The load took it for a variable and went on in another project, and the autosave of the exit wrote that
-- over the session. The scripts here are written that way, so every system sees them.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local uv = vim.uv
  local dir, cleanup = H.fixture("windows_dollar")
  dir = vim.fs.normalize(assert(uv.fs_realpath(dir)), { expand_env = false })
  local home = assert(uv.cwd())
  local real_windows = vim.fn.has("win32") == 1
  vim.cmd("silent! %bwipeout!")
  vim.env.SESSIONS_SPEC_WIN = "val"
  local NAME = "$SESSIONS_SPEC_WIN"
  local OWN, OTHER, ROOT = dir .. "/w/" .. NAME, dir .. "/w/val", dir .. "/sroot"

  ---@param path string
  ---@param lines string[]
  local function put(path, lines)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines, path)
  end
  for _, project in ipairs({ OWN, OTHER }) do
    for _, name in ipairs({ "a.txt", "b.txt", "c d.txt", NAME .. ".txt", "val.txt", "sub/s.txt" }) do
      put(project .. "/" .. name, { project })
    end
  end

  ---@param got table
  ---@param want table
  ---@param msg string|nil
  local function same(got, want, msg)
    H.eq(vim.inspect(got), vim.inspect(want), msg)
  end

  local warned = {}
  local notify = H.stub("sessions.util.notify", {
    create = function()
      return {
        warn = function(msg)
          warned[#warned + 1] = msg
        end,
      }
    end,
  })
  ---@param extra table|nil
  local function setup(extra)
    config.setup(vim.tbl_extend("force", {
      root = ROOT,
      branch_aware = false,
      project_aware = false,
      autosave = false,
      save_last = false,
      chip = { enable = false },
      blacklist = { paths = { dir .. "/none/" } },
    }, extra or {}))
    config.cfg.root = extra and extra.root or ROOT -- not expanded: a folder may be called $NAME
  end
  setup()
  ---@param path string
  local function clear(path)
    vim.cmd("silent! tabonly! | silent! only! | silent! %argdelete")
    vim.cmd("silent! %bwipeout!")
    vim.cmd("cd " .. vim.fn.fnameescape(dir)) -- a `:cd` of Neovim: no window has a folder of its own any more
    assert(uv.chdir(path))
    core.forget_current_on_dir_change()
    warned = {}
  end
  ---@param path string
  local function open(path)
    local buf = vim.fn.bufadd(path)
    vim.bo[buf].buflisted = true
    vim.api.nvim_set_current_buf(buf)
  end
  ---@param name string
  ---@return string
  local function text(name)
    return H.read(ROOT .. "/" .. name .. ".vim")
  end
  ---@param lines string[]
  ---@param name string
  ---@param cwd string|nil  what the sidecar says; nil: no sidecar
  local function old_session(name, lines, cwd)
    put(ROOT .. "/" .. name .. ".vim", lines)
    os.remove(ROOT .. "/." .. name .. ".json")
    if cwd then
      H.ok(require("sessions.meta").write(ROOT .. "/" .. name .. ".vim", { cwd = cwd }))
    end
  end
  ---@return table<string, true>  the names of the listed buffers, below the folder of the spec
  local function listed()
    local out = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      local name = vim.fs.normalize(vim.api.nvim_buf_get_name(b), { expand_env = false })
      if vim.bo[b].buflisted and name ~= "" then
        out[name:sub(#dir + 1)] = true
      end
    end
    return out
  end

  -- `:mksession` of Windows, and what depends on has("win32"), on every system ------------------
  local mksession, has, fnameescape = vim.cmd.mksession, vim.fn.has, vim.fn.fnameescape
  local function windows_escape()
    rawset(vim.fn, "fnameescape", function(path)
      return (fnameescape(path):gsub("\\%$", "$"))
    end)
  end
  local function windows_save()
    windows_escape()
    rawset(vim.cmd, "mksession", function(opts)
      mksession(opts)
      local file = opts.args[1]
      vim.fn.writefile(
        vim.split((H.read(file):gsub("\\%$", "$")), "\n", { trimempty = true }),
        file
      )
    end)
  end
  local function windows_load()
    windows_escape()
    rawset(vim.fn, "has", function(feature)
      return feature == "win32" and 1 or has(feature)
    end)
  end
  local function own_system()
    rawset(vim.cmd, "mksession", mksession)
    rawset(vim.fn, "has", has)
    rawset(vim.fn, "fnameescape", fnameescape)
  end

  -- saved now: it is known what the $ is -------------------------------------------------------
  for _, relative in ipairs({ false, true }) do
    for _, system in ipairs({ "own", "windows" }) do
      local at = (" (%s, relative_paths = %s)"):format(system, tostring(relative))
      setup({ relative_paths = relative })
      clear(OWN)
      open(OWN .. "/" .. NAME .. ".txt")
      open(OWN .. "/c d.txt")
      open(OWN .. "/a.txt")
      windows_save()
      H.ok(core.save("mine"))
      H.ok(core.save_tab("part"))
      own_system()
      local stored = text("mine")
      H.contains(stored, "a $ in a path is a part of its name", "the session says so" .. at)
      clear(relative and OWN or dir)
      if system == "windows" then
        windows_load()
      end
      H.ok(core.load("mine"))
      own_system()
      H.eq(uv.cwd() and vim.fs.normalize(uv.cwd(), { expand_env = false }), OWN, "the folder" .. at)
      same(listed(), {
        ["/w/" .. NAME .. "/a.txt"] = true,
        ["/w/" .. NAME .. "/c d.txt"] = true,
        ["/w/" .. NAME .. "/" .. NAME .. ".txt"] = true,
      }, "and the files" .. at)
      H.eq(#warned, 0, "nothing to warn of" .. at)
      H.eq(text("mine"), stored, "the stored file is not changed" .. at)
      H.eq(vim.env.SESSIONS_NVIM_PATH_1, nil, "no variable is left behind" .. at)
      H.ok(core.save("mine", { autosave = true }), "the autosave goes on" .. at)
      clear(relative and OWN or dir)
      H.ok(core.load_tab("part"))
      H.eq(vim.fs.normalize(assert(uv.cwd()), { expand_env = false }), OWN, "a tab snapshot" .. at)
      vim.cmd("tabclose")
    end
  end
  -- the folder the placeholder stands for is one, too
  vim.fn.mkdir(OTHER .. "/only/this", "p")
  old_session("anchored", { "cd {{SESSION_ROOT}}", "lcd {{SESSION_ROOT}}/only/this" })
  clear(OWN)
  windows_load()
  local anchored = core.load("anchored")
  own_system()
  H.falsy(anchored, "a folder that only the other project has is not found")
  setup()
  -- the folder is gone meanwhile: that is an error, not the folder of another project
  clear(OWN)
  open(OWN .. "/a.txt")
  windows_save()
  H.ok(core.save("gone"))
  own_system()
  clear(dir)
  assert(uv.fs_rename(OWN, dir .. "/w/away"))
  H.falsy(core.load("gone"), "a saved $ is never a variable")
  H.eq(vim.fs.normalize(assert(uv.cwd()), { expand_env = false }), dir)
  assert(uv.fs_rename(dir .. "/w/away", OWN))
  -- an ordinary session is what `:mksession` wrote
  clear(OTHER)
  open(OTHER .. "/a.txt")
  H.ok(core.save("plain"))
  H.excludes(text("plain"), '" sessions.nvim: ', "no line of ours in other sessions")

  -- saved before, on Windows ---------------------------------------------------------------------
  local ALL = {
    "cd " .. OWN,
    "badd +1 " .. NAME .. ".txt",
    "badd +1 " .. OWN .. "/c\\ d.txt",
    "%argdel",
    "$argadd " .. OWN .. "/b.txt",
    "edit " .. OWN .. "/a.txt",
    "balt " .. OWN .. "/b.txt",
    "split",
    "lcd " .. OWN .. "/sub",
    ('if bufexists(fnamemodify("%s/sub/s.txt", ":p")) | buffer %s/sub/s.txt | else | edit %s/sub/s.txt | endif'):format(
      OWN,
      OWN,
      OWN
    ),
    "if &buftype ==# 'terminal'",
    "  silent file " .. OWN .. "/sub/s.txt",
    "endif",
    "balt " .. OWN .. "/a.txt",
    "tabnew",
    "tcd " .. OWN .. "/sub",
  }
  for _, system in ipairs({ "own", "windows" }) do
    local at = " (" .. system .. ")"
    local lines = vim.deepcopy(ALL)
    if system == "windows" and not real_windows then
      table.remove(lines, 5) -- `:argadd` asks the shell about the value of a variable, on Unix
      table.remove(lines, 4)
    end
    old_session("old", lines, OWN)
    clear(dir)
    if system == "windows" then
      windows_load()
    end
    local script = ""
    local id = vim.api.nvim_create_autocmd("SourcePre", {
      callback = function(args)
        script = H.read(args.file)
      end,
    })
    H.ok(core.load("old"))
    vim.api.nvim_del_autocmd(id)
    own_system()
    if system == "windows" then
      for line in script:gmatch("[^\n]+") do
        local command = line:match("^(%l+) [^(]*%$") or line:match("| (edit) [^|]*%$")
        H.eq(command, nil, "no command gets a $ that Windows would expand: " .. line)
      end
    end
    ---@param tab integer
    ---@param win integer
    local function folder(tab, win)
      return vim.fs.normalize(vim.fn.getcwd(win, tab), { expand_env = false })
    end
    H.eq(folder(-1, -1), OWN, "the folder that exists under the very name is meant" .. at)
    H.eq(folder(1, 1), OWN .. "/sub", "a window with its own" .. at)
    H.eq(folder(2, 1), OWN .. "/sub", "a tab with its own" .. at)
    H.eq(vim.fn.haslocaldir(-1, 2), 1, "which is that of the tab" .. at)
    local names = {}
    for _, name in ipairs({ NAME .. ".txt", "c d.txt", "a.txt", "b.txt", "sub/s.txt" }) do
      names["/w/" .. NAME .. "/" .. name] = true
    end
    same(listed(), names, "every file is the own one" .. at)
    if #lines == #ALL then
      local arg = vim.fs.normalize(vim.fn.fnamemodify(vim.fn.argv(0), ":p"), { expand_env = false })
      H.eq(arg, OWN .. "/b.txt", "the argument list" .. at)
    end
    H.eq(#warned, 0)
    H.ok(core.save("old", { autosave = true }), "the autosave goes on" .. at)
  end
  -- unsaved text somewhere: the same
  old_session("old", ALL, OWN)
  clear(dir)
  open(dir .. "/note.txt")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "typed" })
  H.ok(core.load("old"))
  H.falsy(listed()["/w/val/b.txt"], "with unsaved text as well")
  vim.cmd("silent! %bwipeout!")

  -- what does not exist under the very name is a variable, as before
  vim.env.SESSIONS_SPEC_DIR = OTHER
  old_session("byhand", { "cd $SESSIONS_SPEC_DIR", "edit $SESSIONS_SPEC_DIR/b.txt" }, dir)
  clear(dir)
  H.ok(core.load("byhand"))
  H.eq(vim.fs.normalize(assert(uv.cwd()), { expand_env = false }), OTHER, "a file edited by hand")
  same(listed(), { ["/w/val/b.txt"] = true })
  H.eq(#warned, 0)
  H.ok(core.save("byhand", { autosave = true }), "its autosave goes on")

  -- root_remap: a variable in it is one, whatever exists beside it, and is put in once ------------
  setup({
    root_remap = { ["/moved/away"] = dir .. "/w/" .. NAME, ["/moved/value"] = "$SESSIONS_SPEC_DIR" },
  })
  old_session("remapped", { "cd /moved/away", "edit /moved/away/a.txt" }, "/moved/away")
  clear(dir)
  H.ok(core.load("remapped"))
  H.eq(vim.fs.normalize(assert(uv.cwd()), { expand_env = false }), OTHER, "a variable is expanded")
  same(listed(), { ["/w/val/a.txt"] = true })
  H.eq(#warned, 0, "a moved folder is the folder of the session")
  H.ok(core.save("remapped", { autosave = true }))
  vim.env.SESSIONS_SPEC_DIR = OWN
  old_session("remapped", { "cd /moved/value", "edit /moved/value/a.txt" })
  clear(dir)
  H.ok(core.load("remapped"))
  H.eq(vim.fs.normalize(assert(uv.cwd()), { expand_env = false }), OWN, "but not the name in it")
  same(listed(), { ["/w/" .. NAME .. "/a.txt"] = true })
  -- an old prefix with a $ is found in both spellings
  setup({ root_remap = { ["/old/$X"] = OTHER } })
  for _, spelled in ipairs({ "/old/$X", "/old/\\$X" }) do
    old_session("remapped", { "cd " .. spelled, "edit " .. spelled .. "/a.txt" })
    clear(dir)
    H.ok(core.load("remapped"))
    same(listed(), { ["/w/val/a.txt"] = true }, spelled)
  end
  vim.env.SESSIONS_SPEC_DIR = nil

  -- `sesdir` below such a folder; an x.vim beside a session is not run -----------------------------------
  for _, project in ipairs({ OWN, OTHER }) do
    put(
      project .. "/s/sesx.vim",
      { "let g:sessions_spec_x = '" .. vim.fs.basename(project) .. "'" }
    )
  end
  put(OWN .. "/s/ses.vim", {
    [[exe "cd " . escape(expand("<sfile>:p:h"), ' ')]],
    [[let s:sx = expand("<sfile>:p:r")."x.vim"]],
    "if filereadable(s:sx)",
    [[  exe "source " . fnameescape(s:sx)]],
    "endif",
  })
  setup({ root = OWN .. "/s" })
  clear(dir)
  H.ok(core.load("ses"))
  H.eq(vim.fs.normalize(assert(uv.cwd()), { expand_env = false }), OWN .. "/s", "sesdir")
  H.eq(vim.g.sessions_spec_x, nil, "a session runs no second file")
  vim.g.sessions_spec_x = nil

  -- the net: a load that ends elsewhere is not saved over the session ---------------------------------
  setup()
  clear(dir) -- Windows does not rename the current folder
  assert(uv.fs_rename(OWN, dir .. "/w/away"))
  for _, cwd in ipairs({ OWN, false }) do
    old_session("lost", { "cd " .. OWN, "edit a.txt" }, cwd or nil)
    clear(OTHER)
    H.ok(core.save("theirs"))
    clear(dir)
    H.ok(core.load("lost"))
    H.eq(#warned, 1, "it is said")
    H.contains(warned[1] or "", OWN)
    local lost, theirs = text("lost"), text("theirs")
    H.falsy(core.save(nil, { autosave = true }), "the autosave is refused")
    H.falsy(core.save("theirs", { autosave = true }), "for every session there is")
    H.falsy(core.save("lost", { snapshot = true }), "a snapshot into it as well")
    same({ text("lost"), text("theirs") }, { lost, theirs }, "both are untouched")
    H.ok(core.save("elsewhere", { snapshot = true }), "the snapshot has a slot of its own")
    H.ok(core.save("lost"), "a save by hand is never refused")
    H.ok(core.save("lost", { autosave = true }), "and the autosave works again after it")
  end
  assert(uv.fs_rename(dir .. "/w/away", OWN))
  -- a plugin that follows the file, and a session without a folder, are no reason to refuse
  old_session("rooted", { "cd " .. OTHER, "edit a.txt" }, OTHER)
  for _, start in ipairs({ dir, OTHER }) do
    clear(start)
    local id = vim.api.nvim_create_autocmd("BufEnter", {
      pattern = "a.txt",
      command = "cd " .. vim.fn.fnameescape(OTHER .. "/sub"),
    })
    H.ok(core.load("rooted"))
    vim.api.nvim_del_autocmd(id)
    H.eq(vim.fs.normalize(assert(uv.cwd()), { expand_env = false }), OTHER .. "/sub")
    H.eq(#warned, 0, "a rooter may change the folder")
    H.ok(core.save("rooted", { autosave = true }))
    old_session("rooted", { "cd " .. OTHER, "edit a.txt" }, OTHER)
  end
  clear(dir)
  vim.cmd("noautocmd lua require('sessions.core').load('rooted')")
  H.eq(#warned, 0, "nor are ignored events one")
  old_session("nodir", { "edit " .. OTHER .. "/a.txt" }, OTHER)
  clear(dir)
  H.ok(core.load("nodir"))
  H.eq(#warned, 0)
  H.ok(core.save("nodir", { autosave = true }), "without `curdir` there is no folder to miss")

  clear(home)
  notify()
  vim.env.SESSIONS_SPEC_WIN = nil
  cleanup()
end
