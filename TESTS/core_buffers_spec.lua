-- TESTS/core_buffers_spec.lua -- which buffers a save may close on its way to the session file.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local api = vim.api
  local dir, cleanup = H.fixture("core_buffers")
  vim.cmd("silent! %bwipeout!")
  vim.fn.mkdir(dir .. "/tmp", "p")
  for _, name in ipairs({ "one.txt", "tmp/note.txt", "tmp/clean.txt", "tmp/COMMIT_EDITMSG" }) do
    vim.fn.writefile({ "x" }, dir .. "/" .. name)
  end
  config.setup({
    root = dir .. "/sroot",
    branch_aware = false,
    project_aware = false,
    autosave = false,
    blacklist = { paths = { dir .. "/tmp/", (dir:gsub("/", "\\")) .. "\\tmp\\" } },
  })

  ---@param name string
  ---@return integer
  local function open(name)
    vim.cmd("split " .. vim.fn.fnameescape(dir .. "/" .. name))
    return api.nvim_get_current_buf()
  end

  -- unsaved text in a blacklisted file ------------------------------------------
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/one.txt"))
  local clean, note, commit =
    open("tmp/clean.txt"), open("tmp/note.txt"), open("tmp/COMMIT_EDITMSG")
  vim.bo[commit].filetype = "gitcommit"
  api.nvim_buf_set_lines(note, 0, -1, false, { "typed, not saved" })
  api.nvim_buf_set_lines(commit, 0, -1, false, { "fix: a long message" })

  for what, save in pairs({ save = core.save, save_tab = core.save_tab }) do
    H.ok(save("mid"), what)
    H.ok(api.nvim_buf_is_valid(note), what .. ": the unsaved note is still open")
    H.eq(
      api.nvim_buf_get_lines(note, 0, 1, false)[1],
      "typed, not saved",
      what .. ": with its text"
    )
    H.ok(api.nvim_buf_is_valid(commit), what .. ": and so is the commit message")
    H.ok(vim.fn.bufwinid(note) ~= -1, what .. ": in its window")
    H.falsy(api.nvim_buf_is_valid(clean), what .. ": one without changes is wiped as before")
  end

  -- on the way out the text is gone either way: the session stays free of it
  H.ok(core.save("exit", { autosave = true }))
  H.falsy(api.nvim_buf_is_valid(note), "the autosave of an exit wipes it")
  H.excludes(H.read(dir .. "/sroot/exit.vim"), "note.txt", "and does not record it")

  -- a buffer named by an address is not a file that was deleted -----------------
  ---@param name string
  ---@param lines string[]
  ---@return integer
  local function address(name, lines)
    local b = api.nvim_create_buf(true, false)
    api.nvim_buf_set_name(b, name)
    api.nvim_buf_set_lines(b, 0, -1, false, lines)
    vim.bo[b].modified = false
    return b
  end
  local remote = address("audit://host/remote.txt", { "remote text" })
  local blank = address("audit://host/blank.txt", {})
  vim.cmd("split")
  api.nvim_win_set_buf(0, remote)
  local ok, _, dropped = core.save("addresses")
  H.ok(ok)
  H.ok(api.nvim_buf_is_valid(remote), "a remote file with text stays open")
  H.falsy(api.nvim_buf_is_valid(blank), "one without text is dropped, as after a load")
  H.eq(#dropped, 1, "and only that one is reported")

  -- a file that cannot be asked about is not a deleted one ------------------------
  local asleep = open("one.txt")
  local real_stat = vim.uv.fs_stat
  ---@param code string
  ---@return string[]
  local function save_with(code)
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.uv.fs_stat = function(path, ...)
      if vim.fs.basename(path) == "one.txt" then
        return nil, code .. ": stubbed", code
      end
      return real_stat(path, ...)
    end
    local done, _, _, stale = pcall(core.save, "asleep")
    vim.uv.fs_stat = real_stat
    H.ok(done)
    return stale
  end
  for _, code in ipairs({ "EACCES", "EIO", "ENOTCONN" }) do
    H.eq(#save_with(code), 0, code .. ": nothing is dropped")
    H.ok(api.nvim_buf_is_valid(asleep), code .. ": the buffer stays")
  end
  H.eq(#save_with("ENOENT"), 1, "a file that is gone is dropped as before")

  -- Windows: a drive that is not connected answers ENOENT for every file on it
  if vim.fn.has("win32") == 1 then
    local free
    for letter in ("QRSTUVWXYZ"):gmatch(".") do
      free = free or (not real_stat(letter .. ":/") and letter) or nil
    end
    if free then
      open("one.txt")
      local away = vim.fn.bufadd(free .. ":/away/three.txt")
      vim.bo[away].buflisted = true
      local done, _, stale = core.save("away")
      H.ok(done)
      H.eq(#stale, 0, "a file on a missing drive is not dropped")
      H.ok(api.nvim_buf_is_valid(away), "and its buffer stays")
    end
  end

  vim.cmd("silent! %bwipeout!")
  cleanup()
end
