-- TESTS/rename_spec.lua -- core.rename moves a session as a whole: file, sidecars, remembered pointer. Or nothing.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local state = require("sessions.state")
  local mutate = require("lib.nvim.cross.fs.mutate")
  local json = require("lib.nvim.fs.json")
  local dir, cleanup = H.fixture("rename")
  local root = dir .. "/sroot"
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = root,
    branch_aware = false,
    project_aware = false,
    save_last = false,
    chip = { enable = false },
    blacklist = { paths = { dir .. "/none/" } },
  })
  vim.fn.writefile({ "a" }, dir .. "/a.txt")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/a.txt"))

  local KINDS = { "", ".bufs", ".pins", ".tree", ".logviews" }
  ---@param name string
  ---@param kind string
  ---@return string
  local function sidecar(name, kind)
    return ("%s/.%s%s.json"):format(root, name, kind)
  end
  ---A session `name` with every sidecar there is; the text of each says whose it is.
  ---@param name string
  local function make(name)
    H.ok(core.save(name))
    for _, kind in ipairs(KINDS) do
      vim.fn.writefile({ '{"of":"' .. name .. kind .. '"}' }, sidecar(name, kind))
    end
  end
  ---Every file below the root with its content.
  ---@return table<string, string>
  local function snapshot()
    local out = {}
    for name in vim.fs.dir(root) do
      out[name] = H.read(root .. "/" .. name)
    end
    return out
  end

  -- all of it moves ------------------------------------------------------------------
  make("old")
  H.eq(state.read(config.get()).last_loaded, "old")
  H.ok(core.rename("old", "new"))
  for _, kind in ipairs(KINDS) do
    H.falsy(vim.uv.fs_stat(sidecar("old", kind)), "nothing is left under the old name: " .. kind)
    H.contains(H.read(sidecar("new", kind)), '"old' .. kind .. '"', "moved: " .. kind)
  end
  H.eq(state.read(config.get()).last_loaded, "new", "the remembered session is found again")
  H.eq(core.peek().name, "new", "so a bare load and autoload resume it")

  -- a pointer at another session stays
  make("other")
  H.ok(core.rename("new", "newer"))
  H.eq(state.read(config.get()).last_loaded, "other", "a pointer at another session is not touched")

  -- what a session that is gone left under the target name is not taken over ----------
  for _, kind in ipairs(KINDS) do
    H.ok(os.remove(sidecar("newer", kind)))
    vim.fn.writefile({ '{"of":"a session that is gone"}' }, sidecar("target", kind))
  end
  H.ok(core.rename("newer", "target"))
  for _, kind in ipairs(KINDS) do
    H.falsy(vim.uv.fs_stat(sidecar("target", kind)), "a leftover is no part of it: " .. kind)
  end

  -- a target that exists: refused, nothing moves --------------------------------------
  make("mine")
  local before = snapshot()
  H.falsy(core.rename("mine", "other"))
  H.ok(vim.deep_equal(snapshot(), before), "a refused rename changes nothing")

  -- any step that fails: everything is back under the old name -------------------------
  local real_rename, real_write = mutate.rename_file, json.write
  local steps = { root .. "/mine.vim" }
  for _, kind in ipairs(KINDS) do
    steps[#steps + 1] = sidecar("mine", kind)
  end
  for _, failing in ipairs(steps) do
    mutate.rename_file = function(src, dst, opts)
      if vim.fs.normalize(src) == vim.fs.normalize(failing) then
        return false, "EBUSY: stubbed"
      end
      return real_rename(src, dst, opts)
    end
    local ok, err = core.rename("mine", "moved")
    mutate.rename_file = real_rename
    local what = vim.fs.basename(failing)
    H.falsy(ok, what .. ": the rename fails")
    H.contains(tostring(err), "EBUSY", what .. ": with the reason")
    H.ok(vim.deep_equal(snapshot(), before), what .. ": nothing is torn apart")
    H.eq(core.current(), "mine", what .. ": the active session keeps its name")
  end

  json.write = function(path, ...)
    if vim.fs.basename(path) == ".state.json" then
      return false, "ENOSPC: stubbed"
    end
    return real_write(path, ...)
  end
  local ok, err = core.rename("mine", "moved")
  json.write = real_write
  H.falsy(ok, "a pointer that cannot be written fails the rename")
  H.contains(tostring(err), "ENOSPC", "with the reason")
  H.ok(vim.deep_equal(snapshot(), before), "and everything is back")

  H.ok(core.rename("mine", "moved"), "without the fault it goes through")
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
