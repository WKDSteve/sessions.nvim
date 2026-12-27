-- TESTS/side_names_spec.lua -- no new session under a name that collides with a side file, or holds `:`.
--
-- The metadata of a session `x.pins` is `.x.pins.json`, the file of the pinned buffers of the session `x`: saving or
-- renaming under such a name put one over the other. The same with `.bufs`, `.tree` and `.logviews`.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("side_names")
  local root = dir .. "/sroot"
  local saved_sessionoptions = vim.o.sessionoptions
  config.setup({
    root = root,
    branch_aware = false,
    project_aware = false,
    autosave = false,
    blacklist = { paths = { dir .. "/none/" } },
  })
  vim.cmd("silent! %bwipeout!")
  vim.fn.writefile({ "x" }, dir .. "/f.txt")
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/f.txt"))

  local windows = vim.fn.has("win32") == 1
  local ignores_case = windows or vim.fn.has("mac") == 1

  ---Every file of the session root with its content, hidden ones included.
  ---@return string
  local function files()
    local out = {}
    for name, kind in vim.fs.dir(root) do
      if kind == "file" and name ~= ".state.json" then
        out[#out + 1] = name .. "=" .. H.read(root .. "/" .. name)
      end
    end
    table.sort(out)
    return table.concat(out, "\n")
  end

  H.ok(core.save("x"))
  local pins = root .. "/.x.pins.json"
  require("lib.nvim.fs.json").write(pins, { tabs = {} })
  local before = files()

  local names = { "x.pins", "x.bufs", "x.tree", "x.logviews" }
  if ignores_case then
    names[#names + 1] = "x.Pins"
  end
  for _, name in ipairs(names) do
    local ok, err = core.save(name)
    H.falsy(ok, "save " .. name .. ": refused")
    H.contains(err, name, "save " .. name .. ": says which name")
    H.contains(err, "side file", "save " .. name .. ": and why")
    H.eq(files(), before, "save " .. name .. ": nothing is written or changed")

    ok, err = core.rename("x", name)
    H.falsy(ok, "rename to " .. name .. ": refused")
    H.contains(err, "side file", "rename to " .. name .. ": and why")
    H.eq(files(), before, "rename to " .. name .. ": nothing moved")
  end
  H.eq(core.current(), "x", "the active session is the same")

  if windows then
    local ok, err = core.rename("x", "fix:login")
    H.falsy(ok, "rename to a name with ':': refused")
    H.contains(err, "':'", "and says why")
    H.eq(files(), before, "no stream, nothing moved")
  end

  -- a dot alone is no reason
  for _, name in ipairs({ "v1.2", "x.pinsx", "pins" }) do
    local ok, err = core.save(name)
    H.ok(ok, "save " .. name .. ": " .. tostring(err))
  end

  -- a session an earlier version made under such a name stays usable
  local function legacy(name)
    vim.fn.writefile(vim.fn.readfile(root .. "/x.vim"), root .. "/" .. name .. ".vim")
  end
  legacy("old.tree")
  local ok, err = core.save("old.tree")
  H.ok(ok, "it is saved again: " .. tostring(err))
  H.ok(core.load("old.tree"), "and loaded")
  H.ok(core.save(), "and saved by a bare save")
  if ignores_case then
    ok, err = core.rename("old.tree", "Old.tree")
    H.ok(ok, "another spelling is no new name: " .. tostring(err))
    H.ok(core.rename("Old.tree", "old.tree"))
  end
  ok, err = core.rename("old.tree", "old-tree")
  H.ok(ok, "it can be renamed away: " .. tostring(err))
  legacy("gone.bufs")
  H.ok(core.delete("gone.bufs"), "and deleted")

  -- `x` and `x.<kind>` side by side, with the metadata an earlier version wrote where a side file of `x` lies
  local json = require("lib.nvim.fs.json")
  local meta = require("sessions.meta")
  local function old_meta(name)
    legacy(name)
    os.remove(root .. "/." .. name .. ".session-meta")
    json.write(
      root .. "/." .. name .. ".json",
      { saved_at = "2020-01-02T03:04:05Z", cwd = name, buffers = {} }
    )
  end
  local function cwd_of(name)
    return (meta.read(root .. "/" .. name .. ".vim") or {}).cwd
  end

  H.ok(core.save("x"))
  old_meta("x.bufs")
  H.eq(cwd_of("x.bufs"), "x.bufs", "metadata of the earlier name is still read")

  old_meta("x.bufs")
  vim.t.bufs = { vim.api.nvim_get_current_buf() }
  H.ok(core.save("x"))
  vim.t.bufs = nil
  H.eq(cwd_of("x.bufs"), "x.bufs", "saving x puts its buffer order over nothing of x.bufs")
  H.eq(type((json.read(root .. "/.x.bufs.json") or {}).tabs), "table", "and x has its buffer order")
  H.ok(core.save("x.bufs"))
  H.eq(
    type((json.read(root .. "/.x.bufs.json") or {}).tabs),
    "table",
    "saving x.bufs leaves it alone"
  )

  old_meta("x.tree")
  H.ok(core.rename("x", "y"))
  H.eq(cwd_of("x.tree"), "x.tree", "renaming x takes no metadata of x.tree with it")
  H.ok(core.rename("y", "x"))

  old_meta("x.pins")
  H.ok(core.delete("x"))
  H.eq(cwd_of("x.pins"), "x.pins", "deleting x removes no metadata of x.pins")

  H.ok(core.save("x"))
  json.write(root .. "/.x.logviews.json", { views = {} })
  legacy("x.logviews")
  H.ok(core.delete("x.logviews"))
  H.ok(vim.uv.fs_stat(root .. "/.x.logviews.json"), "deleting x.logviews leaves the side file of x")

  vim.cmd("silent! %bwipeout!")
  vim.o.sessionoptions = saved_sessionoptions
  cleanup()
end
