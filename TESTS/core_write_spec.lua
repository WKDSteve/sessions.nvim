-- TESTS/core_write_spec.lua -- a save that fails half-way must leave the session that was there: `:mksession!`
-- empties its target before it writes.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local uv = vim.uv
  local dir, cleanup = H.fixture("core_write")
  local root = dir .. "/sroot"
  vim.cmd("silent! %bwipeout!")
  vim.fn.writefile({ "one" }, dir .. "/one.txt")
  vim.fn.writefile({ "two" }, dir .. "/two.txt")

  ---@param extra table|nil
  local function setup(extra)
    config.setup(vim.tbl_extend("force", {
      root = root,
      branch_aware = false,
      project_aware = false,
      autosave = false,
      blacklist = { paths = { dir .. "/none/" } },
    }, extra or {}))
  end

  ---@param path string
  ---@return string
  local function bytes(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
  end

  --- Every file name in `folder` that looks like a leftover of a save.
  ---@param folder string
  ---@return string
  local function leftovers(folder)
    local out = {}
    for name in vim.fs.dir(folder) do
      if name:find("%.tmp") then
        out[#out + 1] = name
      end
    end
    return table.concat(out, ",")
  end

  --- `fn()` with a disk that is full after the first line: the target is emptied, then the write raises.
  ---@param fn fun()
  local function full_disk(fn)
    local had = rawget(vim.cmd, "mksession")
    rawset(vim.cmd, "mksession", function(o)
      local f = assert(io.open(o.args[1], "wb"))
      f:write("let SessionLoad = 1\n")
      f:close()
      error("E80: Error while writing", 0)
    end)
    local ok, err = pcall(fn)
    rawset(vim.cmd, "mksession", had)
    assert(ok, err)
  end

  setup()
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/one.txt"))

  -- a full session
  H.ok(core.save("full"))
  local path = root .. "/full.vim"
  local good, this = bytes(path), vim.v.this_session
  H.eq(
    vim.fs.normalize(this),
    vim.fs.normalize(path),
    "v:this_session names the session, not the temporary file"
  )
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/two.txt"))
  full_disk(function()
    local ok, err = core.save("full")
    H.falsy(ok, "a full disk fails the save")
    H.contains(err, "E80", "with the reason")
  end)
  H.eq(bytes(path), good, "the session that was there is untouched")
  H.eq(vim.v.this_session, this, "and still the one of this editor")
  H.eq(leftovers(root), "", "nothing is left beside it")

  -- a tab snapshot
  H.ok(core.save_tab("tab"))
  local tab = root .. "/.tabs/tab.vim"
  good = bytes(tab)
  full_disk(function()
    H.falsy(core.save_tab("tab"), "a full disk fails the tab save")
  end)
  H.eq(bytes(tab), good, "the tab snapshot that was there is untouched")

  -- relative_paths: the second step fails
  good, this = bytes(path), vim.v.this_session
  setup({ relative_paths = true })
  local restore = H.stub("sessions.portable", {
    make_relative = function()
      return false, "no space left"
    end,
  })
  local ok, err = core.save("full")
  restore()
  H.falsy(ok, "a failed relative_paths step fails the save")
  H.contains(err, "relative_paths post-processing failed: no space left")
  H.eq(bytes(path), good, "and leaves the session that was there")
  H.eq(vim.v.this_session, this, "v:this_session does not name the file that is gone")
  H.eq(leftovers(root), "", "nothing is left beside it")
  setup()

  -- SessionWritePost sees the finished session under its own name
  local seen
  local id = vim.api.nvim_create_autocmd("SessionWritePost", {
    callback = function()
      seen = { this = vim.v.this_session, text = bytes(path) }
    end,
  })
  H.ok(core.save("full"))
  vim.api.nvim_del_autocmd(id)
  H.ok(seen, "SessionWritePost is announced")
  H.eq(vim.fs.normalize(seen.this), vim.fs.normalize(path), "with the session's name")
  H.eq(seen.text, bytes(path), "after the file is whole")

  -- a write-protected session is not replaced
  good = bytes(path)
  assert(uv.fs_chmod(path, tonumber("444", 8)))
  if uv.fs_access(path, "W") then
    print("n/a  this user may write protected files")
  else
    ok, err = core.save("full")
    H.falsy(ok, "a write-protected session is not saved over")
    H.contains(err, "write-protected", "with the reason")
    H.eq(bytes(path), good, "and stays as it was")
    H.eq(leftovers(root), "", "nothing is left beside it")
  end
  assert(uv.fs_chmod(path, tonumber("644", 8)))

  -- a session that is a link stays one
  local real = dir .. "/dotfiles.vim"
  vim.fn.writefile({ '" old' }, real)
  if uv.fs_symlink(real, root .. "/linked.vim") then
    H.ok(core.save("linked"))
    H.eq(uv.fs_lstat(root .. "/linked.vim").type, "link", "the link is still a link")
    H.contains(bytes(real), "SessionLoad", "and what it points to is the new session")
  else
    print("n/a  links cannot be created here")
  end

  vim.cmd("silent! %bwipeout!")
  cleanup()
end
