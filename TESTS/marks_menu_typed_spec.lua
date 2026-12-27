-- TESTS/marks_menu_typed_spec.lua -- what is opened from the list is the file the line stands for.
--
-- A line typed into the edit menu as `$NAME/file` was stored as the file it means, and `<CR>` on it opened a new,
-- empty buffer called like the text: saved, it made a folder `$NAME`.

return function(H)
  local config = require("sessions.config")
  local marks = require("sessions.marks")
  local menu = require("sessions.marks.menu")
  local dir, cleanup = H.fixture("marks_menu_typed")
  local home = vim.fn.getcwd()
  vim.cmd("silent! %bwipeout!")
  config.setup({ root = dir .. "/sroot", marks = { enable = true, import_harpoon = false } })

  vim.fn.mkdir(dir .. "/notes", "p")
  vim.fn.writefile({ "relative" }, dir .. "/notes/rel.txt")
  vim.fn.writefile({ "variable" }, dir .. "/notes/var.txt")
  vim.env.SESSIONS_SPEC_NOTES = dir .. "/notes"
  vim.api.nvim_set_current_dir(dir)

  ---@param line string
  ---@param text string
  local function typed(line, text)
    vim.cmd("silent! %bwipeout!")
    local buf = menu.open_edit()
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { line })
    vim.api.nvim_win_set_cursor(0, { vim.api.nvim_buf_line_count(buf), 0 })
    vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
    vim.wait(50) -- the menu window closes on the next turn
    H.eq(
      vim.fs.normalize(vim.api.nvim_buf_get_name(0), { expand_env = false }),
      dir .. "/notes/" .. (text == "relative" and "rel.txt" or "var.txt"),
      line .. ": the file it stands for"
    )
    H.eq(vim.api.nvim_get_current_line(), text, line .. ": with its text")
  end

  typed("notes/rel.txt", "relative")
  typed("$SESSIONS_SPEC_NOTES/var.txt", "variable")

  -- the same for an entry written into the store by hand
  vim.cmd("silent! %bwipeout!")
  require("lib.nvim.fs.json").write(marks.store_path(), {
    version = 1,
    items = { { path = "$SESSIONS_SPEC_NOTES/var.txt" } },
  })
  local ok, err = marks.select(1)
  H.ok(ok, "select: " .. tostring(err))
  H.eq(vim.api.nvim_get_current_line(), "variable", "select opens it")

  vim.cmd("silent! %bwipeout!")
  vim.env.SESSIONS_SPEC_NOTES = nil
  vim.api.nvim_set_current_dir(home)
  cleanup()
end
