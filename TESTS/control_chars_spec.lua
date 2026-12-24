-- TESTS/control_chars_spec.lua -- a line break in the name of a folder ends the command it stands in, and what follows
-- it in the name is the next command of the session script. The one here is `so.evil`: it leaves a file behind.

return function(H)
  if vim.fn.has("win32") == 1 then
    print("n/a  no control character is allowed in a file name on Windows")
    return
  end
  local core = require("sessions.core")
  local config = require("sessions.config")
  local uv = vim.uv
  local dir, cleanup = H.fixture("control_chars")
  dir = vim.fs.normalize(assert(uv.fs_realpath(dir)))
  local home = assert(uv.cwd())
  vim.cmd("silent! %bwipeout!")
  local ROOT, MARK = dir .. "/sroot", dir .. "/ran"

  ---@param path string
  ---@param text string
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
  end
  -- the first half of the name exists as well, with and without the backslash of the script: the `cd` works then
  local TORN = dir .. "/w/x\nso.evil"
  for _, folder in ipairs({ dir, dir .. "/w/x", dir .. "/w/x\\", TORN }) do
    put(folder .. "/.evil", ("call writefile(['ran'], '%s')\n"):format(MARK))
    for _, name in ipairs({ "a.txt", "b.txt", "$b.txt", "sub/s.txt" }) do
      put(folder .. "/" .. name, "text")
    end
  end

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
    config.cfg.root = extra and extra.root or ROOT
  end
  ---@param path string
  local function clear(path)
    vim.cmd("silent! tabonly! | silent! only! | silent! %argdelete")
    vim.cmd("silent! %bwipeout!")
    vim.cmd("cd " .. vim.fn.fnameescape(dir))
    assert(uv.chdir(path))
    core.forget_current_on_dir_change()
  end
  ---@param path string
  local function open(path)
    local buf = vim.fn.bufadd(path)
    vim.bo[buf].buflisted = true
    vim.api.nvim_set_current_buf(buf)
  end
  ---@param msg string
  local function nothing_ran(msg)
    H.eq(uv.fs_stat(MARK) == nil, true, "nothing of the name ran: " .. msg)
    os.remove(MARK)
  end
  ---@param path string
  ---@return boolean
  local function has_buffer(path)
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_get_name(buf) == path and vim.bo[buf].buflisted then
        return true
      end
    end
    return false
  end

  -- the script does run what follows a line break: what is looked for below can happen
  put(dir .. "/plain.vim", "cd " .. dir .. "/w/x\nso.evil\n")
  vim.cmd("source " .. dir .. "/plain.vim")
  H.ok(uv.fs_stat(MARK) ~= nil)
  os.remove(MARK)

  -- a save that `:mksession` cannot write is refused, and leaves the session that is there ----------
  setup()
  clear(dir)
  open(dir .. "/a.txt")
  H.ok(core.save("work"))
  H.ok(core.save_tab("part"))
  local files = {}
  for _, file in ipairs({ "/work.vim", "/.work.json", "/.tabs/part.vim" }) do
    files[file] = H.read(ROOT .. file)
  end
  ---@param msg string
  ---@param how fun()
  local function refused(msg, how)
    clear(dir)
    open(dir .. "/a.txt")
    how()
    local this = vim.v.this_session
    for _, opts in ipairs({ {}, { autosave = true }, { snapshot = true } }) do
      local ok, err = core.save("work", opts)
      H.falsy(ok, msg)
      H.contains(tostring(err), "line break", msg)
    end
    H.falsy(core.save_tab("part"), msg)
    H.falsy(core.save("new"), msg)
    H.eq(vim.fn.filereadable(ROOT .. "/new.vim"), 0, "no half of a new one: " .. msg)
    for file, text in pairs(files) do
      H.eq(H.read(ROOT .. file), text, file .. " is untouched: " .. msg)
    end
    H.eq(vim.v.this_session, this, msg)
    H.eq(#vim.fn.glob(ROOT .. "/.s*.tmp", false, true), 0, "nothing is left behind: " .. msg)
  end
  refused("the working directory", function()
    assert(uv.chdir(TORN))
  end)
  refused("a file", function()
    open(TORN .. "/b.txt")
    open(dir .. "/a.txt")
  end)
  refused("a file that is called like a drive", function()
    put(dir .. "/C:\n", "text")
    open("C:\n") -- as it is typed: `:mksession` writes it without the folder
    open(dir .. "/a.txt")
  end)
  refused("the folder of a window", function()
    vim.cmd("split")
    vim.api.nvim_cmd({ cmd = "lcd", args = { TORN }, magic = { file = false, bar = false } }, {})
  end)
  refused("a CTRL-V takes the next line into the name", function()
    open(dir .. "/a\22")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "typed" })
    open(dir .. "/a.txt")
  end)

  -- one that is stored already is not run, and the windows stay ---------------------------------------
  for msg, text in pairs({
    cd = "cd " .. dir .. "/w/x\\\nso.evil\n",
    badd = "badd +1 " .. dir .. "/w/x\\\nso.evil\n",
    edit = "edit " .. dir .. "/w/x\\\nso.evil\n",
    argadd = "$argadd " .. dir .. "/w/x\\\nso.evil\n",
    balt = "enew\nbalt " .. dir .. "/w/x\\\nso.evil\n",
    lcd = "lcd " .. dir .. "/w/x\\\nso.evil\n",
    window = ('if bufexists(fnamemodify("%s/w/x\\\nso.evil/a.txt", ":p")) | buffer %s/w/x\\\nso.evil\n'):format(
      dir,
      dir
    ),
  }) do
    put(ROOT .. "/torn.vim", text)
    put(ROOT .. "/.tabs/torn.vim", text)
    clear(dir)
    open(dir .. "/a.txt")
    vim.cmd("split")
    local ok, err = core.load("torn")
    H.falsy(ok, msg)
    H.contains(tostring(err), "line break", msg)
    H.eq(vim.fn.winnr("$"), 2, "the windows are as they were: " .. msg)
    H.ok(core.save("still", { autosave = true }), "nor is it a load that failed half-way")
    H.ok(core.save("still", { autosave = true }))
    H.falsy(core.load_tab("torn"), msg)
    H.eq(vim.fn.tabpagenr("$"), 1)
    nothing_ran(msg)
  end
  -- a drive in front does not make it whole: with slashes, before a line that is no command, or escaped
  for _, path in ipairs({
    "C:/work/x\\",
    "C:/\\",
    "C:\\",
    "C:\\work\\",
    "C:\\\\work\\",
    "C:\\ work\\",
  }) do
    local by_hand = path == "C:\\" or path:find("^C:\\%w")
    local follow = by_hand and "so.evil" or "enew"
    put(ROOT .. "/torn.vim", ("badd +1 %s\n%s\nedit %s/a.txt\n"):format(path, follow, dir))
    clear(dir)
    local ok, err = core.load("torn")
    H.falsy(ok, path)
    H.contains(tostring(err), "line break", path)
    nothing_ran(path)
  end
  -- what only looks like one
  for _, text in ipairs({
    "badd +1 " .. dir .. "/a\\\\\nbadd +1 " .. dir .. "/a.txt\nedit " .. dir .. "/a.txt\n",
    "let g:sessions_spec_dir = 'cd C:\\'\nedit " .. dir .. "/a.txt\n",
    "if 0\nlcd C:\\work\\\nendif\nedit " .. dir .. "/a.txt\n",
    'if 0\ncd C:\\\n\nbadd +1 C:\\my work\\\n" a comment\nlcd C:\\a\\\n%argdel\nendif\nedit '
      .. dir
      .. "/a.txt\n",
  }) do
    put(ROOT .. "/whole.vim", text)
    clear(dir)
    local ok, err = core.load("whole")
    H.ok(ok, tostring(err))
  end
  vim.g.sessions_spec_dir = nil

  -- the folder one is in, put in for the placeholder -------------------------------------------------
  local ALL = table.concat({
    "cd {{SESSION_ROOT}}",
    "badd +1 {{SESSION_ROOT}}/b.txt",
    "%argdel",
    "$argadd {{SESSION_ROOT}}/$b.txt",
    "edit {{SESSION_ROOT}}/a.txt",
    "balt {{SESSION_ROOT}}/b.txt",
    "split",
    "lcd {{SESSION_ROOT}}/sub",
    'if bufexists(fnamemodify("{{SESSION_ROOT}}/sub/s.txt", ":p")) | buffer {{SESSION_ROOT}}/sub/s.txt | else | edit {{SESSION_ROOT}}/sub/s.txt | endif',
    "if &buftype ==# 'terminal'",
    "  silent file {{SESSION_ROOT}}/sub/s.txt",
    "endif",
    "balt {{SESSION_ROOT}}/a.txt",
    "",
  }, "\n")
  vim.env.b = nil
  ---@param folder string
  ---@param name string
  ---@param msg string
  local function arrives(folder, name, msg)
    local ok, err = core.load(name)
    H.ok(ok, msg .. tostring(err))
    nothing_ran(msg)
    H.eq(vim.fn.getcwd(-1, -1), folder, msg)
    H.eq(vim.fn.getcwd(1), folder .. "/sub", msg)
    for _, file in ipairs({ "/a.txt", "/b.txt", "/$b.txt", "/sub/s.txt" }) do
      H.ok(has_buffer(folder .. file), msg .. " has " .. file)
    end
    H.eq(vim.fn.bufname(vim.fn.winbufnr(1)) ~= "", true)
    H.eq(vim.api.nvim_buf_get_name(0), folder .. "/sub/s.txt", msg)
    H.eq(vim.fn.fnamemodify(vim.fn.argv(0), ":t"), "$b.txt", msg)
    H.eq(vim.env.SESSIONS_NVIM_PATH_1, nil, "no variable is left behind")
    H.eq(vim.env.SESSIONS_NVIM_FILE_1, nil)
  end
  put(ROOT .. "/placed.vim", ALL)
  put(ROOT .. "/.tabs/placed.vim", ALL)
  for _, char in ipairs({ "\n", "\r", "\t", "\27", "\1", "\127", "\22" }) do
    local folder = char == "\n" and TORN or dir .. "/w/c" .. char .. "z" .. char
    for _, name in ipairs({ "a.txt", "b.txt", "$b.txt", "sub/s.txt" }) do
      put(folder .. "/" .. name, "text")
    end
    local msg = ("byte %d"):format(char:byte())
    setup({ relative_paths = true })
    clear(folder)
    arrives(folder, "placed", "placeholder, " .. msg)
    clear(folder)
    H.ok(core.load_tab("placed"), msg)
    nothing_ran("a tab snapshot, " .. msg)
    H.eq(vim.fn.getcwd(-1, -1), folder)
    -- saved there and loaded there
    clear(folder)
    open(folder .. "/b.txt")
    open(folder .. "/a.txt")
    local ok, err = core.save("own")
    H.ok(ok, msg .. ": below the placeholder there is nothing to tear " .. tostring(err))
    clear(folder)
    H.ok(core.load("own"), msg)
    H.eq(vim.api.nvim_buf_get_name(0), folder .. "/a.txt")
    nothing_ran("own, " .. msg)

    -- the new root of a moved folder, as it is and out of a variable
    for _, value in ipairs({ folder, "$SESSIONS_SPEC_CC" }) do
      vim.env.SESSIONS_SPEC_CC = folder
      setup({ root_remap = { ["/moved"] = value } })
      put(ROOT .. "/moved.vim", (ALL:gsub("{{SESSION_ROOT}}", "/moved"):gsub("/%$b", "/\\$b")))
      clear(dir)
      arrives(folder, "moved", "root_remap, " .. msg)
    end
  end
  vim.env.SESSIONS_SPEC_CC = nil
  -- the others are written by `:mksession` as they are, and read again
  setup()
  for _, char in ipairs({ "\r", "\t", "\27", "\1", "\127", "\22" }) do
    local folder = dir .. "/w/n" .. char .. "z"
    put(folder .. "/a" .. char .. "z.txt", "text")
    clear(folder)
    open(folder .. "/a" .. char .. "z.txt")
    local saved, save_err = core.save("native")
    H.ok(saved, tostring(save_err))
    clear(dir)
    local loaded, load_err = core.load("native")
    H.ok(loaded, tostring(load_err))
    H.eq(uv.cwd(), folder)
    H.eq(vim.api.nvim_buf_get_name(0), folder .. "/a" .. char .. "z.txt")
  end

  -- the folder of the sessions itself ------------------------------------------------------------------
  put(TORN .. "/s/sesx.vim", "let g:sessions_spec_x = 1\n")
  put(
    TORN .. "/s/ses.vim",
    table.concat({
      'let v:this_session=expand("<sfile>:p")',
      [[exe "cd " . escape(expand("<sfile>:p:h"), ' ')]],
      [[let s:sx = expand("<sfile>:p:r")."x.vim"]],
      "if filereadable(s:sx)",
      [[  exe "source " . fnameescape(s:sx)]],
      "endif",
      "",
    }, "\n")
  )
  setup({ root = TORN .. "/s" })
  clear(dir)
  local ok, err = core.load("ses")
  H.ok(ok, tostring(err))
  nothing_ran("sesdir")
  H.eq(uv.cwd(), TORN .. "/s")
  H.eq(vim.v.this_session, TORN .. "/s/ses.vim")
  H.eq(vim.g.sessions_spec_x, 1, "and the x.vim beside it")
  vim.g.sessions_spec_x = nil

  clear(home)
  cleanup()
end
