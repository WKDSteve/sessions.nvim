-- TESTS/first_word_spec.lua -- a name typed with a space must not be cut to its first word.
--
-- `:Session delete my set` must either act on "my set" or be refused; it must never act on "my".
-- Driven through the real `:Session` command. `sessions.core`, `sessions.layout`, the chip and the notifier are
-- recorders, so nothing is written, renamed or deleted.

---@param H table harness from TESTS/harness.lua
return function(H)
  local calls = {} ---@type string[]
  local function record(op, result)
    return function(...)
      local parts = { op }
      for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring((select(i, ...)))
      end
      calls[#calls + 1] = table.concat(parts, "|")
      return true, result
    end
  end
  local function empty()
    return {}
  end
  local function nothing() end

  local restores = {
    H.stub("sessions.core", {
      save = record("save", "path"),
      delete = record("delete"),
      rename = record("rename"),
      save_tab = record("save_tab", "path"),
      list = function()
        calls[#calls + 1] = "list"
        return {}
      end,
      list_tabs = empty,
      current = nothing,
    }),
    H.stub("sessions.layout", { save = record("save_layout", "path"), list = empty }),
    H.stub("sessions.chip", {
      is_active = function()
        return false
      end,
      refresh = nothing,
      pulse = nothing,
      toggle = record("chip_toggle"),
    }),
    H.stub("sessions.util.notify", {
      create_titled = function()
        return { info = nothing, warn = nothing, error = nothing }
      end,
    }),
  }

  H.fresh("sessions.bindings.usercmds").enable()

  ---@param cmd string
  ---@return string[]
  local function run(cmd)
    calls = {}
    -- A refusal may surface as an error of the command; the recorded calls are the verdict.
    pcall(vim.api.nvim_command, cmd)
    return calls
  end

  local routes = {
    { cmd = "Session save %s", call = "save|%s" },
    { cmd = "Session delete %s", call = "delete|%s" },
    { cmd = "Session rename alpha %s", call = "rename|alpha|%s" },
    { cmd = "Session save-tab %s", call = "save_tab|%s" },
    { cmd = "Session save-layout %s", call = "save_layout|%s" },
  }

  local failures = {}
  local ok, err = pcall(function()
    -- Controls: one word, and an escaped space, arrive whole.
    for _, r in ipairs(routes) do
      for typed, name in pairs({ ["alpha-2"] = "alpha-2", ["my\\ set"] = "my set" }) do
        local cmd = r.cmd:format(typed)
        H.eq(table.concat(run(cmd), " ; "), r.call:format(name), "control: " .. cmd)
      end
    end

    -- Two words: the whole name, or nothing at all.
    for _, r in ipairs(routes) do
      local cmd = r.cmd:format("my set")
      local got = table.concat(run(cmd), " ; ")
      if got ~= "" and got ~= r.call:format("my set") then
        failures[#failures + 1] = (":%s ran %s"):format(cmd, got)
      end
    end

    -- Surplus words where no argument takes them: refused, nothing runs. `rename` has two
    -- arguments, so an old name with a blank must not rename "my" to "set".
    H.eq(table.concat(run("Session delete-stale"), " ; "), "list", "control: delete-stale")
    for _, cmd in ipairs({
      "Session save-timestamp now",
      "Session delete-stale now",
      "Session chip-toggle now",
      "Session rename my set neu",
      "Session rename alpha my set",
    }) do
      local got = table.concat(run(cmd), " ; ")
      if got ~= "" then
        failures[#failures + 1] = (":%s ran %s"):format(cmd, got)
      end
    end

    -- A refused rename says how a name with a blank is written. The wording is lib.nvim's (a newer one shows
    -- the whole call), so only the escaped blank is asked for.
    local notes = {} ---@type string[]
    local notify = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg)
      notes[#notes + 1] = tostring(msg)
    end
    local shown_ok, shown_err = pcall(function()
      for _, cmd in ipairs({ "Session rename my set neu", "Session rename alpha my set" }) do
        notes = {}
        run(cmd)
        vim.wait(20)
        H.contains(table.concat(notes, "\n"), "\\ ", "refusal of :" .. cmd)
      end
    end)
    vim.notify = notify
    H.ok(shown_ok, tostring(shown_err))
  end)

  for _, restore in ipairs(restores) do
    restore()
  end
  package.loaded["sessions.bindings.usercmds"] = nil
  for _, command in ipairs({ "Session", "LastSession", "SessionLoad" }) do
    pcall(vim.api.nvim_del_user_command, command)
  end
  H.ok(ok, tostring(err))
  H.eq(#failures, 0, "cut to the first word:\n  " .. table.concat(failures, "\n  "))
end
