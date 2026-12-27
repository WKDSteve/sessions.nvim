-- TESTS/marks_context_scope_spec.lua -- with `marks.scope = "project"` a cursor position goes to the list of the
-- project it was taken in.
--
-- The list was picked when the debounced write ran: a change of the tab or a `:cd` in between wrote the position into
-- the list of another project, which has no such file, and it was lost.

return function(H)
  local api = vim.api
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("marks_ctx_scope")
  local home = vim.fn.getcwd()
  vim.cmd("silent! %bwipeout!")

  local function file(name)
    local p = dir .. "/" .. name
    vim.fn.mkdir(vim.fs.dirname(p), "p")
    vim.fn.writefile({ "l1", "l2", "l3", "l4", "l5" }, p)
    return vim.fs.normalize(p)
  end
  vim.fn.mkdir(dir .. "/alpha/.git", "p")
  vim.fn.mkdir(dir .. "/beta/.git", "p")
  local a, b, shared = file("alpha/a.md"), file("beta/b.md"), file("shared.md")
  local other = file("other.md")

  config.setup({
    root = dir .. "/sroot",
    branch_aware = false,
    project_aware = false,
    marks = {
      enable = true,
      scope = "project",
      defaults = {},
      import_harpoon = false,
      context_debounce_ms = 60,
    },
  })
  local marks = H.fresh("sessions.marks")

  ---@param project string
  local function cd(project)
    vim.api.nvim_set_current_dir(dir .. "/" .. project)
  end

  local keys = {}
  for _, project in ipairs({ "alpha", "beta" }) do
    cd(project)
    keys[project] = marks.scope_key()
    marks.add(project == "alpha" and a or b)
    marks.add(shared)
  end
  H.ok(keys.alpha ~= keys.beta, "fixture: two projects, two lists")

  local aug = api.nvim_create_augroup("sessions_marks_ctx_scope_spec", { clear = true })
  require("sessions.bindings.autocmds").enable_marks(config.get(), aug)

  ---@param project string
  ---@param path string
  ---@return integer|nil row  as the list of `project` has it
  local function row_of(project, path)
    return marks.in_scope(keys[project], function()
      local at = marks.index(path)
      return at and marks.list()[at].row
    end)
  end

  ---Let the debounced write happen, then expect `row`.
  local function expect(project, path, row, label)
    vim.wait(1000, function()
      return row_of(project, path) == row
    end, 10)
    H.eq(row_of(project, path), row, label)
  end

  local function edit(path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))
  end

  local function leave_at(path, row)
    edit(path)
    api.nvim_win_set_cursor(0, { row, 0 })
    edit(other)
  end

  -- a `:cd` within the debounce
  cd("alpha")
  leave_at(a, 3)
  cd("beta")
  expect("alpha", a, 3, ":cd after leaving: the list of the project it was left in")

  -- a change of the tab: the other one has a directory of its own
  cd("alpha")
  edit(a)
  local first = api.nvim_get_current_tabpage()
  vim.cmd("tabnew")
  vim.cmd.tcd(vim.fn.fnameescape(dir .. "/beta"))
  edit(b)
  local second = api.nvim_get_current_tabpage()
  api.nvim_set_current_tabpage(first)
  api.nvim_win_set_cursor(0, { 4, 0 })
  api.nvim_set_current_tabpage(second)
  expect("alpha", a, 4, "leaving a tab: the list of its project, not of the next tab")

  -- one file in both lists, left in both projects within one burst
  vim.cmd("tabonly")
  cd("alpha")
  vim.cmd.tcd(vim.fn.fnameescape(dir .. "/alpha"))
  leave_at(shared, 2)
  vim.cmd.tcd(vim.fn.fnameescape(dir .. "/beta"))
  leave_at(shared, 5)
  cd("alpha")
  expect("beta", shared, 5, "the position of the second project")
  expect("alpha", shared, 2, "and that of the first, each in its own list")

  pcall(api.nvim_del_augroup_by_id, aug)
  vim.cmd("silent! %bwipeout!")
  vim.api.nvim_set_current_dir(home)
  cleanup()
end
