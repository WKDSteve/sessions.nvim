-- TESTS/half_loaded_spec.lua -- one raising autocommand ends the `:source` of a session. What is on screen then is
-- half of it, and the exit saves must not write that over a good session.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("half_loaded")
  local root = dir .. "/sroot"
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = root,
    branch_aware = false,
    project_aware = false,
    metadata = false,
    blacklist = { paths = { dir .. "/none/" } },
  })
  for _, name in ipairs({ "a.txt", "b.txt", "c.txt" }) do
    vim.fn.writefile({ name }, dir .. "/" .. name)
  end

  ---@param cmd string
  ---@param name string
  local function open(cmd, name)
    vim.cmd(cmd .. " " .. vim.fn.fnameescape(dir .. "/" .. name))
  end
  local function clear()
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    vim.cmd("silent! %bwipeout!")
  end
  ---@param name string
  ---@return string
  local function text(name)
    return H.read(root .. "/" .. name .. ".vim")
  end

  open("edit", "c.txt")
  H.ok(core.save("before"))
  clear()
  open("edit", "a.txt")
  open("tabedit", "b.txt")
  open("tabedit", "c.txt")
  H.ok(core.save("work"))
  H.ok(core.save_last())
  clear()
  local work, before, last = text("work"), text("before"), text("last")

  ---@param name string
  local function fail_load(name)
    local id = vim.api.nvim_create_autocmd("BufReadPost", {
      pattern = "a.txt",
      callback = function()
        error("a plugin raises")
      end,
    })
    local ok = core.load(name)
    vim.api.nvim_del_autocmd(id)
    H.falsy(ok, "the load of " .. name .. " fails")
  end

  H.ok(core.load("before"))
  fail_load("work")
  H.falsy(core.save("work", { autosave = true }), "the autosave of the exit is refused")
  H.eq(text("work"), work, "the session that failed to load is untouched")
  H.falsy(core.save(nil, { autosave = true }), "also for the session that was active before")
  H.eq(text("before"), before, "which is untouched too")
  H.ok(core.save_last(), "the exit snapshot has a slot of its own")
  H.ok(text("last") ~= last, "and is written")
  H.ok(core.save("fresh", { autosave = true }), "a name without a session is written over nothing")

  -- the snapshot slot itself fails to load
  clear()
  open("edit", "a.txt")
  open("tabedit", "b.txt")
  H.ok(core.save("last"))
  clear()
  last = text("last")
  fail_load("last")
  H.ok(core.save("fresh2", { autosave = true }), "the autosave before it writes a new session")
  H.falsy(core.save_last(), "the snapshot is refused")
  H.eq(text("last"), last, "and the slot is untouched")

  -- until the user saves, or a load succeeds
  H.ok(core.save("work"), "a save by hand is never refused")
  H.ok(core.save("work", { autosave = true }), "and the autosave works again after it")
  fail_load("last")
  H.ok(core.load("before"))
  H.ok(core.save(nil, { autosave = true }), "as after a load that succeeds")

  clear()
  cleanup()
end
