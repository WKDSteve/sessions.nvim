-- TESTS/state_name_spec.lua -- a session named `state` shares no file with the remembered last session.
--
-- The metadata of a session is `.{name}.json`, the pointer of `sessions.state` is `.state.json`.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local state = require("sessions.state")
  local dir, cleanup = H.fixture("state_name")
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

  -- whether this file system takes `State` and `state` for one name
  vim.fn.writefile({}, dir .. "/probe")
  local folds = vim.uv.fs_stat(dir .. "/PROBE") ~= nil

  ---@return string|nil
  local function remembered()
    return state.read(config.get()).last_loaded
  end
  ---@param name string
  ---@param msg string
  local function has_metadata(name, msg)
    local meta = core.metadata(name)
    H.ok(meta and meta.saved_at, msg)
  end

  local names = folds and { "state", "State" } or { "state" }
  for _, name in ipairs(names) do
    H.ok(core.save(name))
    H.eq(remembered(), name, name .. ": its metadata does not overwrite the pointer")
    has_metadata(name, name .. ": and it has its metadata")
    H.ok(core.load(name))
    H.eq(remembered(), name, name .. ": a load remembers it")
    has_metadata(name, name .. ": and the pointer does not overwrite the metadata")

    H.ok(core.save("other"))
    has_metadata(name, name .. ": another save leaves it")
    H.ok(core.delete(name))
    H.eq(remembered(), "other", name .. ": deleting it keeps the pointer at another session")

    -- renamed to it and away from it
    H.ok(core.rename("other", name))
    H.eq(remembered(), name, name .. ": the pointer follows a rename to it")
    has_metadata(name, name .. ": with the metadata")
    H.ok(core.rename(name, "elsewhere"))
    H.eq(remembered(), "elsewhere", name .. ": and a rename away from it")
    has_metadata("elsewhere", name .. ": with the metadata again")
    H.ok(core.delete("elsewhere"))

    -- a session without metadata, renamed to it: there is no sidecar to move, none to clear either
    H.ok(core.save("plain"))
    H.ok(os.remove(root .. "/.plain.json"))
    H.ok(core.save("other"))
    H.ok(core.rename("plain", name))
    H.eq(remembered(), "other", name .. ": the pointer stays")
    H.ok(core.delete(name))
    H.ok(core.delete("other"))
  end

  -- an existing state file is the pointer as before, and no metadata of `state`
  H.ok(core.save("state"))
  vim.fn.delete(root .. "/.state.session-meta")
  vim.fn.writefile({ '{"last_loaded":"state"}' }, root .. "/.state.json")
  H.eq(remembered(), "state")
  H.eq(core.metadata("state"), nil, "a pointer is not read as metadata")
  H.eq(remembered(), "state", "and reading leaves it where it is")

  -- metadata an earlier version wrote into that file (a save was the last thing done) is kept
  local legacy = '{"saved_at":"2026-01-01T00:00:00Z","branch":"old","buffers":[]}'
  vim.fn.writefile({ legacy }, root .. "/.state.json")
  local meta = core.metadata("state")
  H.eq(meta and meta.branch, "old", "the metadata of an existing session `state`")
  vim.fn.delete(root .. "/.state.session-meta")
  vim.fn.writefile({ legacy }, root .. "/.state.json")
  H.ok(core.rename("state", "moved"))
  meta = core.metadata("moved")
  H.eq(meta and meta.branch, "old", "moves with a rename")
  H.falsy(vim.uv.fs_stat(root .. "/.state.json"), "and is not left behind")
  H.ok(core.delete("moved"))

  vim.cmd("silent! %bwipeout!")
  config.setup({})
  cleanup()
end
