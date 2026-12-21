-- TESTS/logviews_spec.lua — sessions.logviews: casedesk.nvim's reading copies across a session.
--
-- casedesk.nvim is not installed here: `casedesk.logview.view` (which copy a buffer is),
-- `casedesk.ui.log_view` (which opens one) and `:Log` are doubles. The buffers are real
-- `nofile` scratch buffers in real splits, so the save's wipe closes them as it closes the
-- real reading copies.

---@diagnostic disable: need-check-nil

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local logviews = require("sessions.logviews")
  local api = vim.api

  local dir, cleanup = H.fixture("logviews")
  local root = dir .. "/sroot"
  local saved_sessionoptions = vim.o.sessionoptions
  vim.cmd("silent! %bwipeout!")

  local function setup(extra)
    config.setup(vim.tbl_deep_extend("force", {
      root = root,
      branch_aware = false,
      project_aware = false,
      metadata = false,
      restore_buffer_order = false,
      autosave = false,
    }, extra or {}))
  end

  local function write_file(name, text)
    local path = dir .. "/" .. name
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
    return path
  end

  local log = write_file("app.log", "one\n")
  local other = write_file("other.log", "two\n")
  local real = write_file("a.lua", "return 1\n")

  -- the doubles ---------------------------------------------------------------
  local states = {} ---@type table<integer, table>
  local opened = {} ---@type table[]

  ---@return integer buf
  local function reading_copy(state)
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    vim.cmd("botright split")
    api.nvim_win_set_buf(0, buf)
    states[buf] = state
    vim.cmd("wincmd p")
    return buf
  end

  local restore_view = H.stub("casedesk.logview.view", {
    session_state = function(buf)
      return states[buf]
    end,
  })
  local restore_ui = H.stub("casedesk.ui.log_view", {
    open_log = function(path, opts)
      opened[#opened + 1] = vim.tbl_extend("error", { path = path }, opts or {})
      return reading_copy(vim.tbl_extend("error", { path = path }, opts or {}))
    end,
  })
  api.nvim_create_user_command("Log", function() end, { nargs = "*" })

  setup()
  vim.cmd("silent! only")
  vim.cmd.edit(vim.fn.fnameescape(real))

  -- a session with no copy writes no sidecar ----------------------------------
  H.ok(core.save("alpha"))
  local session = root .. "/alpha.vim"
  local sidecar = root .. "/.alpha.logviews.json"
  H.eq(logviews.sidecar_path(session), sidecar, "hidden, next to the session")
  H.eq(vim.fn.filereadable(sidecar), 0, "no copy, no sidecar")

  -- save: the copy is read before the wipe closes it, and comes back after ----
  reading_copy({
    path = log,
    tz = "utc",
    from = "2026-03-02 23:00:00.000",
    to = "2026-03-03 00:00:00.000",
    range_tz = "original",
    filter = { { field = "text", mode = "substr", term = "x", negate = false } },
  })
  reading_copy({ path = other, tz = "original" })
  local hidden = api.nvim_create_buf(false, true)
  vim.bo[hidden].buftype = "nofile"
  states[hidden] = { path = real, tz = "original" }
  local float = api.nvim_create_buf(false, true)
  vim.bo[float].buftype = "nofile"
  states[float] = { path = real, tz = "original" }
  api.nvim_open_win(float, false, { relative = "editor", row = 1, col = 1, width = 5, height = 1 })
  reading_copy({ path = dir .. "/never-there.log", tz = "utc" })
  opened = {}
  local before = api.nvim_get_current_win()
  H.ok(core.save("alpha"))
  local data = require("lib.nvim.fs.json").read(sidecar)
  H.eq(
    #data.views,
    2,
    "the copies shown in a split over a file, not the hidden, floating or gone one"
  )
  H.eq(#opened, 2, "a save in the middle of work opens them again")
  H.eq(api.nvim_get_current_win(), before, "and leaves the cursor where it was")

  -- the cursor in a copy comes back with it -----------------------------------
  local copy_win = vim.fn.win_findbuf(vim.iter(api.nvim_list_bufs()):find(function(b)
    return states[b] and states[b].path == log and vim.fn.bufwinid(b) ~= -1
  end))[1]
  api.nvim_set_current_win(copy_win)
  opened = {}
  H.ok(core.save("alpha"))
  H.eq(states[api.nvim_get_current_buf()].path, log, "the cursor is in the reopened copy")
  vim.cmd("wincmd t")

  -- load ----------------------------------------------------------------------
  vim.cmd("silent! only")
  opened = {}
  H.ok(core.load("alpha"))
  H.eq(#opened, 2, "both copies are opened by the load")
  local by_path = {}
  for _, o in ipairs(opened) do
    by_path[o.path] = o
  end
  H.eq(by_path[log].tz, "utc")
  H.eq(by_path[log].from, "2026-03-02 23:00:00.000")
  H.eq(by_path[log].to, "2026-03-03 00:00:00.000")
  H.eq(by_path[log].range_tz, "original")
  H.eq(#by_path[log].filter, 1, "the filter stack comes back with it")
  H.eq(by_path[log].filter[1].field, "text")
  H.eq(by_path[log].filter[1].term, "x")
  H.eq(by_path[other].filter, nil)
  H.eq(by_path[other].tz, "original")
  H.eq(by_path[other].from, nil)

  -- a gone log is skipped silently, a member of an archive needs the archive --
  local notes = {}
  local saved_notify = vim.notify
  vim.notify = function(m)
    notes[#notes + 1] = m
  end
  opened = {}
  H.eq(
    logviews.apply({
      { path = dir .. "/gone.log", tz = "utc" },
      { path = dir .. "/gone.zip::a.log" },
      { path = log .. "::inner.log" },
    }),
    1
  )
  H.eq(opened[1].path, log .. "::inner.log")
  H.eq(#notes, 0, "nothing is reported")
  vim.notify = saved_notify

  -- the sidecar is untrusted --------------------------------------------------
  opened = {}
  local evil = write_file("x`echo`.log", "n\n")
  H.eq(
    logviews.apply({
      { path = evil },
      { path = 7 },
      "nonsense",
      { path = log, tz = { "utc" }, from = string.rep("1", 200) },
    }),
    1,
    "a backtick path and a non-entry are refused"
  )
  H.eq(opened[1].tz, nil)
  H.eq(opened[1].from, nil)

  opened = {}
  logviews.apply({
    {
      path = log,
      filter = {
        { field = "level", mode = "regex", term = "err", negate = true },
        { field = "text", mode = "nonsense", term = "x" },
        { field = "text", mode = "substr", term = string.rep("a", 600) },
        "junk",
      },
    },
    { path = other, filter = "text" },
  })
  H.eq(#opened[1].filter, 1, "only the clauses that are clauses")
  H.eq(opened[1].filter[1].negate, true)
  H.eq(opened[2].filter, nil)

  -- without casedesk's :Log nothing happens -----------------------------------
  api.nvim_del_user_command("Log")
  opened = {}
  H.eq(logviews.restore(session), 0)
  H.eq(#opened, 0)
  api.nvim_create_user_command("Log", function() end, { nargs = "*" })

  -- off by config -------------------------------------------------------------
  setup({ restore_logviews = false })
  opened = {}
  H.ok(core.load("alpha"))
  H.eq(#opened, 0, "restore_logviews = false")
  setup({ restore_logviews = true })

  -- rename and delete carry the sidecar ---------------------------------------
  H.ok(core.rename("alpha", "beta"))
  H.eq(vim.fn.filereadable(sidecar), 0)
  H.eq(vim.fn.filereadable(root .. "/.beta.logviews.json"), 1, "renamed with the session")
  H.ok(core.delete("beta"))
  H.eq(vim.fn.filereadable(root .. "/.beta.logviews.json"), 0, "deleted with it")

  -- the exit snapshot takes what the autosave saw -----------------------------
  vim.cmd("silent! only")
  reading_copy({ path = log, tz = "utc" })
  H.ok(core.save("gamma", { autosave = true }))
  H.ok(core.save_last())
  local last = require("lib.nvim.fs.json").read(root .. "/." .. "last" .. ".logviews.json")
  H.eq(last and #last.views, 1, "the snapshot keeps the copy the autosave closed")

  restore_view()
  restore_ui()
  api.nvim_del_user_command("Log")
  vim.o.sessionoptions = saved_sessionoptions
  vim.cmd("silent! only")
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
