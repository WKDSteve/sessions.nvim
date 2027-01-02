-- TESTS/backslash_names_spec.lua -- outside Windows a `\` is a letter of a name. `:mksession` writes it as `/`, and the
-- load dropped such a file as one that is gone.

return function(H)
  if vim.fn.has("win32") == 1 then
    print("n/a  a name with a backslash: it is a separator on Windows")
    return
  end
  local core = require("sessions.core")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("backslash_names")
  local home = assert(vim.uv.cwd())

  ---@param relative boolean
  ---@param project string|nil
  local function setup(relative, project)
    config.setup({
      root = dir .. "/sroot",
      branch_aware = false,
      project_aware = false,
      metadata = false,
      autosave = false,
      relative_paths = relative,
      chip = { enable = false },
      blacklist = { paths = { dir .. "/none/" } },
    })
    vim.cmd("silent! tabonly! | silent! only! | silent! %argdelete | silent! %bwipeout!")
    vim.api.nvim_set_current_dir(project or home)
  end
  ---@param command string
  ---@param path string
  local function ex(command, path)
    vim.cmd(command .. " " .. vim.fn.fnameescape(path))
  end
  ---@return string[]
  local function listed()
    local out = {}
    for _, b in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
      out[#out + 1] = b.name
    end
    table.sort(out)
    return out
  end

  local NAMES =
    { "a\\b.txt", "d\\x/c d.txt", "e\\$F.txt", "k\\%l#", "ü\\ö.txt", "arg\\1", "n.txt", "s/t.txt" }
  for _, project in ipairs({ dir .. "/plain", dir .. "/pro\\ject x" }) do
    for _, name in ipairs(NAMES) do
      local file = project .. "/" .. name
      vim.fn.mkdir(vim.fs.dirname(file), "p")
      vim.fn.writefile({ name }, file)
    end
    for _, relative in ipairs({ false, true }) do
      local what = ("%s, relative_paths %s: "):format(vim.fs.basename(project), tostring(relative))
      setup(relative, project)
      ex("argadd", "arg\\1")
      for _, name in ipairs(NAMES) do
        ex("edit", name)
      end
      ex("edit", "a\\b.txt")
      -- a window with a directory of its own: what follows is written with the whole path, and a test for the buffer
      ex("split", "d\\x/c d.txt")
      ex("lcd", project .. "/d\\x")
      vim.cmd("wincmd b")
      ex("split", project .. "/k\\%l#")
      local before = listed()
      H.eq(#before, #NAMES)
      local ok, err = core.save("s")
      H.ok(ok, what .. tostring(err))

      setup(relative, relative and project or nil)
      local loaded, why, _, stale = core.load("s")
      H.ok(loaded, what .. tostring(why))
      H.eq(#(stale or {}), 0, what .. "nothing is dropped")
      H.eq(table.concat(listed(), "\n"), table.concat(before, "\n"), what .. "every file is back")
      H.eq(vim.fn.getcwd(-1, -1), project, what .. "in the folder of the session")
      local shown, own_dir = {}, nil
      for winnr = 1, vim.fn.winnr("$") do
        shown[#shown + 1] = vim.fn.getbufline(vim.fn.winbufnr(winnr), 1)[1]
        if vim.fn.haslocaldir(winnr) == 1 then
          own_dir = vim.fn.getcwd(winnr)
        end
      end
      table.sort(shown)
      H.eq(table.concat(shown, "|"), "a\\b.txt|d\\x/c d.txt|k\\%l#", what .. "in their windows")
      H.eq(own_dir, project .. "/d\\x", what .. "the window keeps its directory")
      H.eq(vim.fn.argv(0), "arg\\1", what .. "and the argument list its file")
    end
  end

  -- moved: the placeholder stands for a folder with a backslash as for any other ---------------
  H.excludes(H.read(dir .. "/sroot/s.vim"), "ject", "no path of this folder is left")
  setup(true, dir .. "/plain")
  H.ok(core.load("s"))
  H.eq(vim.fn.getcwd(-1, -1), dir .. "/plain")
  H.contains(table.concat(listed(), "\n"), dir .. "/plain/a\\b.txt")

  -- with `a/b` open beside `a\b` a line can mean either: it is left as it was --------------------
  setup(false, dir .. "/plain")
  vim.fn.mkdir("a", "p")
  vim.fn.writefile({ "slash" }, "a/b.txt")
  ex("edit", "a\\b.txt")
  ex("edit", "a/b.txt")
  H.ok(core.save("both"))
  setup(false)
  H.ok(core.load("both"))
  H.eq(vim.api.nvim_get_current_line(), "slash", "the file that was shown is not taken for the other")

  setup(false)
  cleanup()
end
