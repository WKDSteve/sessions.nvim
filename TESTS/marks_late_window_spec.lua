-- TESTS/marks_late_window_spec.lua -- the mark lists stay on screen while another window is entered: what is picked
-- there never takes the place of the file shown in that one.

return function(H)
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("marks_late")
  local api = vim.api
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = dir .. "/sroot",
    marks = { enable = true, import_harpoon = false, context_debounce_ms = 0 },
  })

  local said = {}
  local restore = H.stub("lib.nvim.notify", {
    create = function()
      local function note(msg)
        said[#said + 1] = msg
      end
      return { info = note, warn = note, error = note }
    end,
  })
  local marks = H.fresh("sessions.marks")
  local menu = H.fresh("sessions.marks.menu")

  local function file(name)
    vim.fn.writefile({ name }, dir .. "/" .. name)
    return vim.fs.normalize(dir .. "/" .. name)
  end
  local a, b, p1, p2 = file("a.txt"), file("b.txt"), file("p1.txt"), file("p2.txt")
  local mine, theirs = file("mine.txt"), file("theirs.txt")

  local function shown(win)
    return vim.fs.normalize(api.nvim_buf_get_name(api.nvim_win_get_buf(win)))
  end

  --- `mine` in the window the list is asked for in, `theirs` in another one.
  ---@return integer asked, integer other
  local function windows()
    vim.cmd("silent! tabonly! | silent! only!")
    vim.cmd.edit(vim.fn.fnameescape(theirs))
    local other = api.nvim_get_current_win()
    vim.cmd("split")
    vim.cmd.edit(vim.fn.fnameescape(mine))
    return api.nvim_get_current_win(), other
  end

  -- the question about a pinned entry that leaves the list ------------------------
  local dialog = require("lib.nvim.ui.dialog")
  local real_choose = dialog.choose
  local questions
  dialog.choose = function(_, _, _, cb)
    questions[#questions + 1] = cb
  end
  H.ok(marks.pin(p1) and marks.pin(p2))

  --- The menu with only `lines` left in it, and `key` pressed on the first one.
  local function press(key, lines)
    questions = {}
    marks.set_paths({ a, b, p1, p2 })
    local buf = assert(menu.open_edit())
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    api.nvim_win_set_cursor(0, { 1, 0 })
    api.nvim_feedkeys(vim.keycode(key), "mx", false)
    vim.wait(1000, function()
      return #questions > 0
    end, 5)
    H.eq(#questions, 1, key .. " asks about the pinned entry")
  end

  local ok, err = pcall(function()
    for _, key in ipairs({ "<CR>", "<C-v>", "<C-x>", "<C-t>" }) do
      local asked, other = windows()
      press(key, { a, p2 })
      said = {}
      -- as the dialog does it: leaving it dismisses it, in the window gone to
      api.nvim_set_current_win(other)
      questions[1](0)
      vim.wait(30)
      H.eq(shown(other), theirs, key .. ": the file of the window gone to stays")
      H.eq(shown(asked), mine, key .. ": the one the menu was opened over, too")
      H.eq(#api.nvim_list_wins(), 2, key .. ": no window is opened, the menu is closed")
      H.eq(#api.nvim_list_tabpages(), 1, key .. ": no tab either")
      H.eq(api.nvim_get_current_win(), other, key .. ": the cursor stays where it went")
      local list = vim.tbl_map(function(it)
        return vim.fs.basename(it.path)
      end, marks.list())
      H.eq(table.concat(list, ","), "a.txt,p2.txt,p1.txt", key .. ": the list is saved")
      H.contains(table.concat(said, "\n"), "not opened since the question was left", key)
    end

    local _, other = windows()
    press("<CR>", { a })
    api.nvim_set_current_win(other)
    questions[1](0)
    vim.wait(30)
    H.eq(#questions, 1, "a second entry is not asked about over the window gone to")
    H.eq(#marks.list(), 3, "it is kept as well")

    local asked
    asked, other = windows()
    press("<CR>", { a })
    questions[1](1)
    H.eq(#questions, 2, "an answer goes on to the next entry")
    questions[2](1)
    H.eq(shown(asked), a, "answered to the end, the entry is opened as before")
    H.eq(shown(other), theirs, "in the window the menu was opened over")

    -- the fzf-lua window, which stays open -----------------------------------------
    local captured
    package.loaded["fzf-lua"] = {
      fzf_exec = function(_, opts)
        captured = opts.actions
      end,
    }
    local line = "a.txt\t" .. a
    for _, case in ipairs({
      { "default", 2, 1 },
      { "ctrl-x", 3, 1 },
      { "ctrl-v", 3, 1 },
      { "ctrl-t", 1, 2 },
    }) do
      local name, wins, tabs = case[1], case[2], case[3]
      asked, other = windows()
      menu.open("fzf")
      api.nvim_set_current_win(other)
      captured[name]({ line })
      H.eq(shown(other), theirs, name .. ": the file of the window gone to stays")
      H.eq(shown(api.nvim_get_current_win()), a, name .. ": the pick is opened")
      H.eq(#api.nvim_list_wins() - (tabs - 1) * 2, wins, name .. ": in as many windows as it asks")
      H.eq(#api.nvim_list_tabpages(), tabs, name .. ": and tabs")
      H.eq(shown(asked), name == "default" and a or mine, name .. ": from the window asked in")
    end

    asked, other = windows()
    menu.open("fzf")
    vim.cmd.edit(vim.fn.fnameescape(b))
    api.nvim_set_current_win(other)
    said = {}
    captured["default"]({ line })
    H.eq(shown(asked), b, "a window that shows another file by now keeps it")
    H.eq(shown(other), theirs, "and so does the one gone to")
    H.contains(said[1] or "", "not opened: ", "it is said")
  end)
  package.loaded["fzf-lua"] = nil
  dialog.choose = real_choose

  vim.cmd("silent! tabonly! | silent! only!")
  vim.cmd("silent! %bwipeout!")
  restore()
  H.fresh("sessions.marks")
  H.fresh("sessions.marks.menu")
  config.setup({})
  cleanup()
  if not ok then
    error(err, 0)
  end
end
