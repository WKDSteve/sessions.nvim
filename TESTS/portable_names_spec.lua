-- TESTS/portable_names_spec.lua -- `relative_paths` in folders whose name `:mksession` writes with backslashes.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local portable = require("sessions.portable")
  local dir, cleanup = H.fixture("portable_names")
  local home = vim.fn.getcwd()
  local root = dir .. "/sroot"
  config.setup({
    root = root,
    branch_aware = false,
    project_aware = false,
    metadata = false,
    autosave = false,
    relative_paths = true,
    blacklist = { paths = { dir .. "/none/" } },
  })
  local function clear()
    vim.cmd("silent! only!")
    vim.cmd("silent! %bwipeout!")
  end

  local folders = { "plain", "with space", "50%#1", "übung ö" }
  for _, name in ipairs(folders) do
    vim.fn.mkdir(dir .. "/" .. name .. "/sub dir", "p")
    vim.fn.writefile({ "inside " .. name }, dir .. "/" .. name .. "/sub dir/f.txt")
  end

  for _, from in ipairs(folders) do
    clear()
    vim.api.nvim_set_current_dir(dir .. "/" .. from)
    vim.cmd.edit(vim.fn.fnameescape("sub dir/f.txt"))
    -- a window with a directory of its own: the paths in the file are absolute then
    vim.cmd("vsplit")
    vim.cmd.lcd(vim.fn.fnameescape("sub dir"))
    vim.cmd("wincmd p")
    H.ok(core.save("moved"))
    local stored = H.read(root .. "/moved.vim")
    H.contains(stored, "cd {{SESSION_ROOT}}\n", from .. ": the folder is a placeholder")
    H.excludes(stored, vim.fs.basename(dir), from .. ": and no path of this machine is left")
    for _, to in ipairs(folders) do
      clear()
      vim.api.nvim_set_current_dir(dir .. "/" .. to)
      local ok, err = core.load("moved")
      local what = ("%s -> %s"):format(from, to)
      H.ok(ok, what .. ": " .. tostring(err))
      H.eq(
        vim.api.nvim_get_current_line(),
        "inside " .. to,
        what .. ": the file of the new folder is shown"
      )
      H.eq(vim.fs.normalize(vim.fn.getcwd(-1, -1)), dir .. "/" .. to, what .. ": in the new folder")
    end
  end

  -- a folder that only starts with the same text keeps its path
  local cwd = dir .. "/with space"
  local spelled = vim.fn.fnameescape(cwd)
  local file = dir .. "/lines.vim"
  local others =
    { spelled .. "-old/a", spelled .. "\\ 2/a", spelled .. "ü/a", "/mnt" .. spelled .. "/a" }
  vim.fn.writefile(vim.list_extend({ "edit " .. spelled .. "/a" }, others), file)
  H.ok(portable.make_relative(file, cwd))
  local lines = vim.fn.readfile(file)
  H.eq(lines[1], "edit {{SESSION_ROOT}}/a", "the folder itself is replaced")
  for i, other in ipairs(others) do
    H.eq(lines[i + 1], other, "another one is not")
  end

  -- root_remap ---------------------------------------------------------------------
  vim.fn.writefile({ "badd +1 /old\\ disk/a", "badd +1 /srv/b", "badd +1 /spelled\\ out/c" }, file)
  local source = portable.prepare_for_load(file, home, {
    ["/old disk"] = "/new",
    ["/srv"] = "/my disk/50%",
    ["/spelled\\ out"] = "/as\\ before",
  })
  lines = vim.fn.readfile(source)
  vim.fn.delete(source)
  H.eq(lines[1], "badd +1 /new/a", "a prefix with a space is found")
  H.eq(lines[2], "badd +1 /my\\ disk/50\\%/b", "and one is put in as a command needs it")
  H.eq(lines[3], "badd +1 /as\\ before/c", "what is spelled that way already stays")

  clear()
  vim.api.nvim_set_current_dir(home)
  cleanup()
end
