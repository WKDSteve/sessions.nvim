-- TESTS/marks_open_literal_spec.lua — a mark opens its own file, in every kind of window, whatever a folder on the way
-- is called: a blank, a `$NAME` with that variable set, a line break, a leading `+`, `%`, `#`, `|`.

return function(H)
  local NAME = "SESSIONS_NVIM_OPEN_SPEC"
  local MARK = "let sessions_open_spec = 1" -- a global variable; without `g:`, as Windows takes no `:` in a name
  local names = { "a b", "$" .. NAME, "+" .. MARK, "50%", "a#b", "a'b" }
  if vim.fn.has("win32") == 0 then
    -- the last one: `:edit` reads "`=" in its argument as the start of an expression, escaped or not
    vim.list_extend(names, { "a\n" .. MARK, "a|" .. MARK, "`=(`" })
  end

  local dir, cleanup = H.fixture("marks_open_literal")
  dir = assert(vim.uv.fs_realpath(dir)):gsub("\\", "/")
  for _, name in ipairs(vim.list_extend({ "val" }, names)) do
    vim.fn.mkdir(dir .. "/" .. name, "p")
    vim.fn.writefile({ "x" }, dir .. "/" .. name .. "/a.txt")
  end
  local marks = require("sessions.marks")
  vim.env[NAME] = "val"

  local bad = {}
  for _, name in ipairs(names) do
    for cmd, count in pairs({ edit = 1, split = 2, vsplit = 2, tabedit = 1 }) do
      vim.cmd("silent! tabonly!")
      vim.cmd("silent! only!")
      vim.cmd("silent! %bwipeout!")
      local path = dir .. "/" .. name .. "/a.txt"
      local ok, err = pcall(marks.open_file, cmd, path)
      local shown = vim.api.nvim_buf_get_name(0):gsub("\\", "/")
      local tabs = #vim.api.nvim_list_tabpages()
      if
        not ok
        or shown ~= path
        or #vim.api.nvim_tabpage_list_wins(0) ~= count
        or tabs ~= (cmd == "tabedit" and 2 or 1)
        or vim.g.sessions_open_spec
      then
        bad[#bad + 1] = ("%s in %s: %s, shown %s"):format(
          cmd,
          vim.inspect(name),
          tostring(err),
          shown
        )
      end
      vim.g.sessions_open_spec = nil
    end
  end

  vim.cmd("silent! tabonly!")
  vim.cmd("silent! only!")
  vim.cmd("silent! %bwipeout!")
  vim.env[NAME] = nil
  cleanup()
  H.eq(table.concat(bad, "\n"), "", "every mark opened its own file")
end
