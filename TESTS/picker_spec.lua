-- Test code: the captured picker options must exist by the time they are read;
-- a nil there is the failure this spec is for.
---@diagnostic disable: need-check-nil
---@diagnostic disable: missing-fields
-- TESTS/picker_spec.lua — sessions.picker: what `:SessionLoad` hands to a
-- picker backend, and what its actions do when they come back.
--
-- Neither snacks.nvim nor telescope.nvim is a dependency of this plugin, and
-- neither is installed in the test runtime. Both are stood up as stubs in
-- `package.loaded` -- not to simulate a picker, but because everything worth
-- testing here happens on this side of the boundary: the item list, the
-- preview text, the delete action's bookkeeping, and the fallback chain when
-- no backend is installed at all. The rendering itself is the backend's job
-- and is deliberately not covered.

return function(H)
  local picker = require("sessions.picker")
  local core = require("sessions.core")
  local config = require("sessions.config")

  local dir, cleanup = H.fixture("picker")
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = dir,
    branch_aware = false,
    project_aware = false,
    metadata = true,
    restore_buffer_order = false,
  })

  -- Notifications go through vim.notify; captured so a headless run stays
  -- quiet and so the "nothing installed" message can be asserted.
  local notified = {}
  local real_notify = vim.notify
  vim.notify = function(msg, level)
    notified[#notified + 1] = { msg = msg, level = level }
  end

  -- <C-d> asks for confirmation (UI-01) through sessions.bindings.autocmds'
  -- float_confirm before deleting anything; stubbed so the spec controls the
  -- answer instead of driving a real floating window.
  local confirm_questions = {}
  local confirm_answer = true
  local restore_confirm = H.stub("sessions.bindings.autocmds", {
    float_confirm = function(question, callback)
      confirm_questions[#confirm_questions + 1] = question
      callback(confirm_answer)
    end,
  })

  -- ------------------------------------------------------------ no sessions

  picker.pick()
  H.eq(#notified, 1, "with nothing saved, the picker says so instead of opening")
  H.contains(notified[1].msg, "no sessions saved yet", "with that message")

  -- --------------------------------------------------------- the list

  H.ok(core.save("alpha"))
  H.ok(core.save("beta"))
  core.load("alpha") -- `alpha` is the current session for the rest of the spec

  do
    local pick = require("lib.nvim.pick")
    local fake = pick.testing.fake()
    local function latest()
      return fake.calls[#fake.calls]
    end

    picker.pick()
    H.eq(#fake.calls, 1, "the list opens through lib.nvim.pick")
    local call = latest()
    local opts = call.opts
    H.eq(opts.title, "Sessions", "with a title")
    H.eq(opts.engine, nil, "no engine of its own: pickers.nvim's, else lib.nvim's list")
    H.eq(#opts.items, 2, "and one item per saved session")

    local by_name = {}
    for _, item in ipairs(opts.items) do
      by_name[item.name] = item
    end
    H.ok(by_name.alpha, "alpha is offered")
    H.ok(by_name.beta, "beta too")
    H.ok(by_name.alpha.current, "the loaded session is flagged as current")
    H.falsy(by_name.beta.current, "the other one is not")
    H.eq(opts.text(by_name.alpha), "alpha", "the searchable text is the session name")
    H.eq(opts.key(by_name.alpha), "alpha", "and so is the identity")

    -- Preview ------------------------------------------------------------
    local preview = table.concat(opts.preview(by_name.alpha, {}).lines, "\n")
    H.contains(preview, "Session: alpha", "the preview names the session")
    H.contains(preview, "Saved:", "and when it was saved")
    H.contains(preview, "Cwd:", "and where from")
    H.contains(preview, "Buffers:", "and which buffers it holds")

    -- Format ---------------------------------------------------------------
    local marked = opts.format(by_name.alpha)
    H.eq(marked[1][1], "* alpha", "the current session is marked in the list")
    H.eq(marked[1][2], "Special", "and highlighted")
    H.eq(opts.format(by_name.beta)[1][1], "  beta", "the others are indented to match")

    -- Choose ---------------------------------------------------------------
    fake:pick(by_name.beta)
    H.eq(core.current(), "beta", "choosing loads the session")

    -- Delete action --------------------------------------------------------
    picker.pick()
    local delete = latest().opts.actions.delete
    H.eq(delete.key, "<C-d>", "<C-d> deletes")
    local function press(items)
      delete.fn({ items = items }, latest().handle)
    end

    -- Nothing selected: neither a question nor a delete.
    local n = #fake.calls
    press({})
    H.eq(#confirm_questions, 0, "deleting an empty selection does not even ask")
    H.eq(#fake.calls, n, "and opens nothing")

    -- A "no" answer asks, but deletes nothing; the list comes back.
    confirm_answer = false
    press({ by_name.alpha })
    H.eq(#confirm_questions, 1, "<C-d> asks for confirmation before deleting anything")
    H.contains(confirm_questions[1], "alpha", "naming what would be deleted")
    H.eq(vim.fn.filereadable(config.get().root .. "/alpha.vim"), 1, "a decline deletes nothing")
    H.eq(#fake.calls, n + 1, "and opens the list again")

    -- A "yes" answer actually deletes, and the list comes back without it.
    confirm_answer = true
    delete = latest().opts.actions.delete
    press({ by_name.alpha })
    H.eq(
      vim.fn.filereadable(config.get().root .. "/alpha.vim"),
      0,
      "a confirmed <C-d> deletes the selection"
    )
    H.eq(#latest().opts.items, 1, "the list opens again without it")
    H.eq(latest().opts.items[1].name, "beta", "leaving the others")

    -- The last one: nothing left to list.
    n = #fake.calls
    delete = latest().opts.actions.delete
    press({ by_name.beta })
    H.eq(#core.list(), 0, "every session is gone")
    H.eq(#fake.calls, n, "and no empty list opens")

    fake:restore()
    confirm_questions = {}
    H.ok(core.save("beta"))
  end

  -- Leave nothing behind ------------------------------------------------------
  for _, p in ipairs(core.list()) do
    core.delete(vim.fn.fnamemodify(p, ":t:r"))
  end
  H.falsy(core.current(), "no session stays active")

  restore_confirm()
  vim.notify = real_notify
  config.setup({})
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
