-- TESTS/marks_write_failure_spec.lua -- a list that could not be written is not reported as saved, added or imported.

return function(H)
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("marks_write_failure")
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = dir .. "/sroot",
    marks = { enable = true, import_harpoon = false },
  })

  local said = {} ---@type string[]
  local restore_notify = H.stub("lib.nvim.notify", {
    create = function()
      local function note(msg)
        said[#said + 1] = msg
      end
      return { info = note, warn = note, error = note }
    end,
  })
  local marks = H.fresh("sessions.marks")
  local menu = H.fresh("sessions.marks.menu")

  ---@param name string
  ---@return string
  local function file(name)
    vim.fn.writefile({ name }, dir .. "/" .. name)
    return dir .. "/" .. name
  end
  local a, b, c = file("a.txt"), file("b.txt"), file("c.txt")

  ---@return string
  local function listed()
    return table.concat(
      vim.tbl_map(function(it)
        return vim.fs.basename(it.path)
      end, marks.list()),
      ","
    )
  end

  H.ok(marks.add(a))
  H.ok(marks.add(b))

  -- every write of the list fails from here on (the pins still get written)
  local json = require("lib.nvim.fs.json")
  local real_write = json.write
  json.write = function(path, ...)
    if vim.fs.basename(path) == "global.json" then
      return false, "no space left (test stub)"
    end
    return real_write(path, ...)
  end

  local done, err = marks.add(c)
  H.falsy(done, "add")
  H.contains(err, "not written", "add says why")
  done, err = marks.remove(a)
  H.falsy(done, "remove")
  H.contains(err, "not written", "remove says why")
  done, err = marks.pin(c)
  H.falsy(done, "pin does not report success")
  H.contains(err, "not written", "pin says why")
  local added, sync_err = marks.defaults_sync() -- c.txt is pinned by now and missing from the list
  H.eq(added, 0, "nothing was added")
  H.contains(sync_err, "not written", "and it says so")

  -- the edit menu: `:w` keeps the buffer modified and says nothing of a save
  local buf = menu.open_edit()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { b })
  said = {}
  vim.cmd("silent write")
  H.eq(vim.bo[buf].modified, true, "the menu stays modified")
  H.eq(vim.tbl_contains(said, "marks saved"), false, "nothing is reported as saved")
  H.contains(table.concat(said, "\n"), "cannot write", "the failure is")
  -- <CR> leaves the menu open: what was typed is nowhere else
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
  H.eq(menu.is_open(), true, "the menu is still there")

  -- writable again: the same buffer is saved, and nothing that was deleted in it comes back
  json.write = real_write
  vim.cmd("silent write")
  H.eq(vim.bo[buf].modified, false, "saved now")
  H.eq(listed(), "b.txt", "the list is what the menu shows")
  menu.open_edit()

  restore_notify()
  package.loaded["sessions.marks"] = nil
  package.loaded["sessions.marks.menu"] = nil
  cleanup()
end
