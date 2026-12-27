-- TESTS/name_case_spec.lua -- where the file system ignores case, `Foo` and `foo` are one session for delete and
-- rename. Where it does not, they stay two.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local state = require("sessions.state")
  local dir, cleanup = H.fixture("name_case")
  local root = dir .. "/sroot"
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = root,
    branch_aware = false,
    project_aware = false,
    save_last = false,
    autosave = false,
    chip = { enable = false },
    blacklist = { paths = { dir .. "/none/" } },
  })
  vim.fn.writefile({ "a" }, dir .. "/a.txt")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/a.txt"))

  vim.fn.writefile({}, dir .. "/probe")
  local folds = vim.uv.fs_stat(dir .. "/PROBE") ~= nil

  ---@return string|nil
  local function remembered()
    return state.read(config.get()).last_loaded
  end
  ---The names in the root as they are written there.
  ---@return table<string, true>
  local function entries()
    local out = {}
    for name in vim.fs.dir(root) do
      out[name] = true
    end
    return out
  end

  -- delete under another spelling ----------------------------------------------------
  H.ok(core.save("foo"))
  if folds then
    H.ok(core.delete("Foo"))
    H.eq(core.current(), nil, "the deleted session is not the active one any more")
    H.eq(remembered(), nil, "nor the remembered one")
    core.save(nil, { autosave = true })
    H.falsy(entries()["foo.vim"], "and the autosave does not bring it back")

    -- loaded under another spelling, deleted under its own
    H.ok(core.save("bar"))
    H.ok(core.load("BAR"))
    H.ok(core.delete("bar"))
    H.eq(core.current(), nil, "loaded as BAR, deleted as bar")
    H.eq(remembered(), nil, "and forgotten")

    -- a session of that name that turns up again is not one of this editor
    H.ok(core.save("last"))
    H.ok(core.delete("LAST"))
    vim.fn.writefile({ '" written by another Neovim' }, root .. "/last.vim")
    H.falsy(core.save(nil, { autosave = true, file_start = true }), "it is not written over")
    H.ok(core.delete("last"))
  else
    H.falsy(core.delete("Foo"), "there is no `Foo` here")
    H.eq(core.current(), "foo")
    H.ok(core.save("Foo"))
    H.ok(core.save("foo"))
    H.ok(core.delete("Foo"))
    H.eq(core.current(), "foo", "another session of this name is not the active one")
    H.eq(remembered(), "foo")
    H.ok(core.delete("foo"))
  end

  -- a rename that only changes the case -----------------------------------------------
  H.ok(core.save("baz"))
  local ok, err = core.rename("baz", "Baz")
  H.ok(ok, tostring(err))
  local names = entries()
  H.ok(names["Baz.vim"] and names[".Baz.json"], "the files have the new spelling")
  H.falsy(names["baz.vim"] or names[".baz.json"], "and not the old one")
  H.eq(core.current(), "Baz")
  H.eq(remembered(), "Baz")
  H.falsy(core.rename("Baz", "Baz"), "a rename to the same name is still refused")

  if folds then
    -- the old name typed in another spelling than the file has
    H.ok(core.rename("BAZ", "qux"))
    H.eq(core.current(), "qux", "the active session goes along")
    H.eq(remembered(), "qux", "and the remembered one")
    local saved, why = core.save(nil, { autosave = true, file_start = true })
    H.ok(saved, "and it is still a session of this editor: " .. tostring(why))
  else
    H.ok(core.save("baz"))
    H.falsy(core.rename("baz", "Baz"), "two sessions: one does not take the place of the other")
    H.ok(entries()["baz.vim"] and entries()["Baz.vim"])
  end

  vim.cmd("silent! %bwipeout!")
  config.setup({})
  cleanup()
end
