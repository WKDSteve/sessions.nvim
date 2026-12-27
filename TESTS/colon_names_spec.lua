-- TESTS/colon_names_spec.lua -- a name with `:` is not "saved" into a hidden data stream.
--
-- On Windows `fix:login.vim` is a stream of an empty file `fix`: the save succeeded, and no list showed the session.
-- Elsewhere a colon is a character like any other, and such a session is listed.

return function(H)
  local core = require("sessions.core")
  local layout = require("sessions.layout")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("colon_names")
  local root = dir .. "/sroot"
  config.setup({
    root = root,
    branch_aware = false,
    project_aware = false,
    metadata = false,
    autosave = false,
    blacklist = { paths = { dir .. "/none/" } },
  })
  vim.cmd("silent! %bwipeout!")
  vim.fn.writefile({ "x" }, dir .. "/f.txt")
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/f.txt"))

  ---Every file name below `at`, hidden ones included.
  ---@param at string
  ---@return string
  local function files(at)
    local out = {}
    for name, kind in vim.fs.dir(at) do
      if kind == "file" then
        out[#out + 1] = name
      end
    end
    table.sort(out)
    return table.concat(out, ",")
  end

  H.ok(core.save("good"))
  local before = files(root)

  local windows = vim.fn.has("win32") == 1
  for _, case in ipairs({
    {
      "save",
      function()
        return core.save("fix:login")
      end,
    },
    {
      "save_tab",
      function()
        return core.save_tab("fix:tab")
      end,
    },
    {
      "layout",
      function()
        return layout.save("fix:layout")
      end,
    },
  }) do
    local ok, err = case[2]()
    if windows then
      H.falsy(ok, case[1] .. ": refused")
      H.contains(err, "':'", case[1] .. ": says why")
    else
      H.ok(ok, case[1] .. ": saved: " .. tostring(err))
    end
  end

  if windows then
    H.eq(files(root), before, "no empty `fix` beside the sessions")
    H.eq(vim.fn.isdirectory(root .. "/layouts"), 0, "nor a layout")
    H.eq(files(root .. "/.tabs"), "", "nor a tab session")
    H.eq(core.current(), "good", "the active session is the same")
  else
    H.eq(#core.list(), 2, "listed like any other")
  end

  vim.cmd("silent! %bwipeout!")
  cleanup()
end
