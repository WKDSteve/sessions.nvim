-- TESTS/load_unsaved_spec.lua -- a load comes through, and unsaved text with it, from wherever it is started.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local api = vim.api
  local dir, cleanup = H.fixture("load_unsaved")
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = dir .. "/sroot",
    branch_aware = false,
    project_aware = false,
    autosave = false,
    chip = { enable = false },
    blacklist = { paths = { dir .. "/none/" } },
  })
  local hidden = vim.o.hidden
  local function clear()
    vim.o.hidden = true
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    vim.cmd("silent! %bwipeout!")
  end
  for _, name in ipairs({ "a.txt", "b.txt", "other.txt" }) do
    vim.fn.writefile({ "on disk" }, dir .. "/" .. name)
  end
  ---@param cmd string
  ---@param name string
  ---@return integer
  local function open(cmd, name)
    vim.cmd(cmd .. " " .. vim.fn.fnameescape(dir .. "/" .. name))
    return api.nvim_get_current_buf()
  end

  open("edit", "a.txt")
  open("tabedit", "b.txt")
  H.ok(core.save("two"))

  for _, option in ipairs({ true, false }) do
    for _, name in ipairs({ "a.txt", "b.txt", "other.txt" }) do
      clear()
      local what = ("%s, hidden = %s"):format(name, tostring(option))
      local buf = open("edit", name)
      api.nvim_buf_set_lines(buf, 0, -1, false, { "typed" })
      vim.o.hidden = option
      local ok, err = core.load("two")
      H.ok(ok, what .. ": " .. tostring(err))
      H.eq(vim.o.hidden, option, what .. ": the option is as it was")
      H.eq(#api.nvim_list_tabpages(), 2, what .. ": the session is whole")
      H.eq(
        api.nvim_buf_get_lines(buf, 0, 1, false)[1],
        "typed",
        what .. ": the text is still there"
      )
      H.eq(
        vim.fs.normalize(vim.v.this_session),
        dir .. "/sroot/two.vim",
        what .. ": v:this_session is the stored file"
      )
      H.ok(vim.bo[buf].modified, what .. ": and still unsaved")
      for _, b in ipairs(api.nvim_list_bufs()) do
        H.ok(
          not vim.bo[b].buflisted or api.nvim_buf_get_name(b) ~= "",
          what .. ": no empty buffer is left over"
        )
      end
    end
  end

  -- out of a floating window
  clear()
  open("edit", "other.txt")
  api.nvim_open_win(api.nvim_create_buf(false, true), true, {
    relative = "editor",
    width = 10,
    height = 2,
    row = 1,
    col = 1,
  })
  local ok, err = core.load("two")
  H.ok(ok, "a load from a floating window: " .. tostring(err))
  H.eq(#api.nvim_list_tabpages(), 2, "brings the whole session")

  -- `sesdir`: the session goes to the folder of its own file, also with unsaved text elsewhere
  clear()
  local cwd = vim.fn.getcwd()
  local sessionoptions = config.cfg.sessionoptions
  config.cfg.sessionoptions = { "blank", "buffers", "sesdir", "tabpages", "winsize" }
  open("edit", "a.txt")
  open("tabedit", "b.txt")
  H.ok(core.save("beside"))
  clear()
  local typed = open("edit", "other.txt")
  api.nvim_buf_set_lines(typed, 0, -1, false, { "typed" })
  ok, err = core.load("beside")
  H.ok(ok, "a load with sesdir: " .. tostring(err))
  H.eq(vim.fs.normalize(vim.fn.getcwd()), dir .. "/sroot", "sesdir: the folder of the session")
  H.eq(vim.fn.bufexists(dir .. "/a.txt"), 1, "sesdir: its first file is there")
  H.eq(vim.fn.bufexists(dir .. "/b.txt"), 1, "sesdir: and its second")
  vim.cmd.cd(vim.fn.fnameescape(cwd))
  config.cfg.sessionoptions = sessionoptions

  clear()
  vim.o.hidden = hidden
  cleanup()
end
