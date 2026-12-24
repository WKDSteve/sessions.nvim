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
  --- The files `<path>.broken-*`.
  ---@param path string
  ---@return string[]
  local function aside(path)
    local out = {}
    for name in vim.fs.dir(vim.fs.dirname(path)) do
      if vim.startswith(name, vim.fs.basename(path) .. ".broken-") then
        out[#out + 1] = vim.fs.dirname(path) .. "/" .. name
      end
    end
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
  H.contains(warned[1] or "", "kept as global.json.broken-", "and the user is told")
  H.ok(marks.pin(c))
  H.eq(#aside(marks.pins_path()), 1, "the same for the pins")
  H.ok(marks.add(a))
  H.eq(#aside(marks.store_path()), 1, "a good store is not moved")

  -- valid JSON of something else is not ours to write over either
  vim.fn.writefile({ '{"marks": ["x"]}' }, marks.store_path())
  vim.fn.delete(kept[1])
  H.ok(marks.add(b))
  H.eq(#aside(marks.store_path()), 1, "a file with another content is kept, too")
  restore()

  cleanup()
end
