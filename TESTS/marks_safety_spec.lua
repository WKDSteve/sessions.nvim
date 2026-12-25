-- TESTS/marks_safety_spec.lua -- what must not cost the user a mark or typed text.

return function(H)
  local config = require("sessions.config")
  local marks = require("sessions.marks")
  local dir, cleanup = H.fixture("marks_safety")
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = dir .. "/sroot",
    marks = { enable = true, import_harpoon = false },
  })

  ---@param name string
  ---@return string
  local function file(name)
    vim.fn.writefile({ "1 " .. name, "2", "3" }, dir .. "/" .. name)
    return dir .. "/" .. name
  end
  local a, b, c = file("a.txt"), file("b.txt"), file("c.txt")

  ---@param list string[]
  ---@return string
  local function names(list)
    return table.concat(vim.tbl_map(vim.fs.basename, list), ",")
  end
  ---@return string
  local function listed()
    return names(vim.tbl_map(function(it)
      return it.path
    end, marks.list()))
  end
  --- The files `<path>.corrupt*`, sorted.
  ---@param path string
  ---@return string[]
  local function aside(path)
    local out = {}
    for name in vim.fs.dir(vim.fs.dirname(path)) do
      if vim.startswith(name, vim.fs.basename(path) .. ".corrupt") then
        out[#out + 1] = vim.fs.dirname(path) .. "/" .. name
      end
    end
    table.sort(out)
    return out
  end

  -- a store that does not decode ------------------------------------------------
  local warned = {}
  local restore = H.stub("lib.nvim.notify", {
    create = function()
      local function note(msg)
        warned[#warned + 1] = msg
      end
      return { info = note, warn = note, error = note }
    end,
  })
  for _, p in ipairs({ a, b }) do
    H.ok(marks.pin(p))
  end
  for _, path in ipairs({ marks.store_path(), marks.pins_path() }) do
    vim.fn.writefile({ (H.read(path):gsub("%]", ",]", 1)) }, path)
  end
  local broken = H.read(marks.store_path())
  H.ok(marks.add(c))
  H.eq(listed(), "c.txt", "the list starts again")
  local kept = aside(marks.store_path())
  H.eq(#kept, 1, "the store that did not decode is kept beside it")
  H.eq(H.read(kept[1]), broken, "as it was")
  H.contains(warned[1] or "", "kept as global.json.corrupt", "and the user is told")
  H.ok(marks.pin(c))
  H.eq(#aside(marks.pins_path()), 1, "the same for the pins")
  H.ok(marks.add(a))
  H.eq(#aside(marks.store_path()), 1, "a good store is not copied")

  -- valid JSON of something else is not ours to write over either
  vim.fn.writefile({ '{"marks": ["x"]}' }, marks.store_path())
  H.ok(marks.add(b))
  kept = aside(marks.store_path())
  H.eq(#kept, 2, "a file with another content is kept, too, beside the first one")
  H.eq(H.read(kept[1]), broken, "which is still there, although both broke within a second")
  H.contains(H.read(kept[2]), '{"marks": ["x"]}', "each with its own bytes")
  vim.fn.writefile({ '{"a": "b"}' }, marks.pins_path())
  H.ok(marks.pin(c))
  H.eq(#aside(marks.pins_path()), 2, "an object is no list of pins")

  -- without a copy the file stays
  local restore_quarantine = H.stub("lib.nvim.fs.quarantine", function(path)
    return path .. ".corrupt.3", false, "ENOSPC"
  end)
  vim.fn.writefile({ "{ no room for a copy" }, marks.store_path())
  warned = {}
  marks.add(a)
  restore_quarantine()
  H.contains(
    H.read(marks.store_path()),
    "{ no room for a copy",
    "a store that cannot be copied is not replaced"
  )
  H.contains(warned[1] or "", "ENOSPC", "and the reason is told")

  -- a store that cannot be read for a moment is no empty one, also when it can be read again at the write
  vim.fn.delete(marks.store_path())
  marks.set_paths({ a, b })
  local before = H.read(marks.store_path())
  local real_read = require("lib.nvim.fs.read")
  local store, denied = marks.store_path(), 1
  local restore_read = H.stub("lib.nvim.fs.read", function(path)
    if path == store and denied > 0 then
      denied = denied - 1
      return nil, "open failed: Permission denied"
    end
    return real_read(path)
  end)
  warned = {}
  marks.add(c)
  restore_read()
  H.eq(H.read(marks.store_path()), before, "a list that could not be read is not written over")
  H.contains(warned[1] or "", "Permission denied", "which is told")

  -- one entry the reader drops is copied, too
  local copies = #aside(marks.store_path())
  vim.fn.writefile(
    { vim.json.encode({ items = { { path = a }, { file = "typo.txt" }, { path = b } } }) },
    marks.store_path()
  )
  before = H.read(marks.store_path())
  H.ok(marks.add(c))
  H.eq(listed(), "a.txt,b.txt,c.txt", "the good entries stay in the list")
  kept = aside(marks.store_path())
  H.eq(#kept, copies + 1, "a store with one wrong entry is kept")
  H.eq(H.read(kept[#kept]), before, "with that entry")
  copies = #aside(marks.pins_path())
  vim.fn.writefile({ vim.json.encode({ a, { path = b } }) }, marks.pins_path())
  H.ok(marks.pin(c))
  H.eq(#aside(marks.pins_path()), copies + 1, "the same for the pins")

  -- a refused write of cursor positions, which nobody asked for, is told once
  vim.fn.writefile(
    { vim.json.encode({ items = { { path = a }, { file = "typo.txt" } } }) },
    marks.store_path()
  )
  restore_quarantine = H.stub("lib.nvim.fs.quarantine", function(path)
    return path .. ".corrupt", false, "EDQUOT"
  end)
  warned = {}
  H.falsy(marks.update_context(a, 2, 0))
  H.falsy(marks.update_context(a, 3, 0))
  restore_quarantine()
  H.eq(#warned, 1, "one notice for the same cause")

  -- a reset without all the pins would drop their marks
  vim.fn.delete(marks.store_path())
  vim.fn.delete(marks.pins_path())
  for _, p in ipairs({ a, b }) do
    H.ok(marks.pin(p))
  end
  local good_pins = H.read(marks.pins_path())
  before = H.read(marks.store_path())
  for _, text in ipairs({ "[ broken", '{"a": "b"}', vim.json.encode({ a, { path = b } }) }) do
    vim.fn.writefile({ text }, marks.pins_path())
    local count, reset_err = marks.defaults_reset()
    H.eq(count, nil, "no reset with the pins " .. text)
    H.contains(reset_err or "", "pins.json", "the reason names the file")
    H.eq(H.read(marks.store_path()), before, "the list stays")
  end
  vim.fn.writefile(vim.split(good_pins, "\n"), marks.pins_path())
  local pins_file = marks.pins_path()
  restore_read = H.stub("lib.nvim.fs.read", function(path)
    if path == pins_file then
      return nil, "open failed: Permission denied"
    end
    return real_read(path)
  end)
  local locked, locked_err = marks.defaults_reset()
  restore_read()
  H.eq(locked, nil, "no reset with pins that cannot be read")
  H.contains(locked_err or "", "Permission denied")
  H.eq(H.read(marks.store_path()), before, "the list stays")
  H.eq(marks.defaults_reset(), 2, "with good pins it works")
  restore()

  -- the edit menu over a list another Neovim changes ------------------------------
  local menu = require("sessions.marks.menu")
  local d = file("d.txt")
  -- no pins left from above: the menu asks before a pinned line leaves the list, and the answer comes later
  vim.fn.delete(marks.pins_path())
  H.eq(next(marks.pinned_set()), nil, "nothing is pinned")
  marks.set_paths({ a, b })
  ---@return integer buf
  local function open()
    return assert(menu.open_edit())
  end
  local function leave()
    vim.api.nvim_win_close(0, true)
    vim.wait(1000, function()
      return not menu.is_open()
    end)
  end

  open()
  marks.set_paths({ b, a, d }) -- as another Neovim does
  leave()
  H.eq(listed(), "b.txt,a.txt,d.txt", "a menu that was only looked at writes nothing")

  marks.set_paths({ a, b })
  local buf = open()
  H.ok(marks.add(d)) -- as another Neovim does
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, {})
  vim.cmd("silent write")
  H.eq(listed(), "b.txt,d.txt", "an edit drops its line and keeps what came from elsewhere")
  H.eq(vim.api.nvim_buf_line_count(buf), 2, "which the menu shows from then on")
  vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
  leave()
  H.eq(listed(), "b.txt", "and can be deleted there")

  -- a jump to the file one is typing in --------------------------------------------
  marks.set_paths({ a, b })
  marks.update_context(a, 2, 0)
  vim.cmd.edit(vim.fn.fnameescape(a))
  vim.api.nvim_buf_set_lines(0, 0, 1, false, { "typed" })
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  local jumped, ok, err = pcall(marks.select, 1)
  H.ok(jumped and ok, "the jump does not fail: " .. tostring(jumped and err or ok))
  H.eq(vim.api.nvim_get_current_line(), "2", "the cursor goes to the mark")
  H.eq(vim.api.nvim_buf_get_lines(0, 0, 1, false)[1], "typed", "the text stays")
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  open()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "mx", false)
  H.eq(vim.api.nvim_get_current_line(), "2", "the same from the menu")
  H.ok(marks.select(2), "another file is opened as before")
  H.eq(vim.fn.expand("%:t"), "b.txt")
  H.ok(marks.select(1))
  vim.bo.modified = false

  vim.cmd("silent! %bwipeout!")
  cleanup()
end
