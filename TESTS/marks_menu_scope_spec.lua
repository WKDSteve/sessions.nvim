-- TESTS/marks_menu_scope_spec.lua -- the edit menu writes into the list it was opened for.
--
-- With `marks.scope = "project"` the scope follows the directory of the current tab. The question about a pinned entry
-- is answered later, and the menu can be left for a tab that stands in another project meanwhile.

return function(H)
  local config = require("sessions.config")
  local marks = require("sessions.marks")
  local menu = require("sessions.marks.menu")
  local dir, cleanup = H.fixture("marks_menu_scope")
  local home = vim.fn.getcwd()
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = dir .. "/sroot",
    marks = { enable = true, scope = "project", import_harpoon = false },
  })

  ---@param project string
  ---@param name string
  ---@return string
  local function file(project, name)
    vim.fn.writefile({ name }, dir .. "/" .. project .. "/" .. name)
    return dir .. "/" .. project .. "/" .. name
  end
  for _, project in ipairs({ "one", "two" }) do
    vim.fn.mkdir(dir .. "/" .. project .. "/.git", "p")
    vim.fn.writefile({ "ref: refs/heads/main" }, dir .. "/" .. project .. "/.git/HEAD")
  end
  local a, b = file("one", "a.txt"), file("one", "b.txt")
  local c, d = file("two", "c.txt"), file("two", "d.txt")

  ---@return string
  local function listed()
    return table.concat(
      vim.tbl_map(function(it)
        return vim.fs.basename(it.path)
      end, marks.list()),
      ","
    )
  end

  vim.api.nvim_set_current_dir(dir .. "/two")
  H.ok(marks.add(c))
  H.ok(marks.add(d))
  vim.api.nvim_set_current_dir(dir .. "/one")
  H.ok(marks.pin(a))
  H.ok(marks.add(b))

  -- tab 2 works in the other project
  vim.cmd("tabnew")
  vim.cmd.tcd(vim.fn.fnameescape(dir .. "/two"))
  vim.cmd("tabprevious")

  local answer ---@type fun(choice: integer)|nil
  local restore = H.stub("lib.nvim.ui.dialog", {
    choose = function(_, _, _, cb)
      answer = cb
    end,
  })

  -- the pinned line goes, the menu is left for the other tab, and the question is dismissed there
  local buf = menu.open_edit()
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, {})
  vim.cmd("tabnext")
  H.ok(
    vim.wait(1000, function()
      return answer ~= nil
    end),
    "the question is asked"
  )
  answer(0)
  restore()
  vim.wait(50)

  H.eq(listed(), "c.txt,d.txt", "the list of the other project is as it was")
  vim.cmd("silent! tabonly!")
  vim.api.nvim_set_current_dir(dir .. "/one")
  H.eq(listed(), "b.txt,a.txt", "the list the menu showed has the change, the pinned entry kept")

  vim.cmd("silent! only!")
  vim.cmd("silent! %bwipeout!")
  vim.api.nvim_set_current_dir(home)
  cleanup()
end
