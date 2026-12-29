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

  -- ------------------------------------------------------ the marks menu, on telescope

  do
    local no_snacks_again = H.stub("snacks", false)

    H.ok(core.save("gamma"))

    local built = {} ---@type table[]  # one entry per pickers.new() call
    local find_calls = 0
    local closed = {}
    local selected_entry
    local multi = {}
    local cursor_name = "gamma" ---@type string|nil

    local picker_obj = {}
    picker_obj.get_multi_selection = function()
      return multi
    end
    -- What is selected in this picker; nil as long as its list is not there.
    picker_obj.get_selection = function()
      return cursor_name
        and built[#built].finder.entry_maker({
          name = cursor_name,
          path = config.get().root .. "/" .. cursor_name .. ".vim",
          current = false,
        })
    end

    local restores = {}
    local function stub(name, value)
      restores[#restores + 1] = H.stub(name, value)
    end

    stub("telescope", {})
    stub("telescope.pickers", {
      new = function(_, o)
        built[#built + 1] = o
        return {
          find = function()
            find_calls = find_calls + 1
          end,
        }
      end,
    })
    stub("telescope.finders", {
      new_table = function(o)
        return o
      end,
    })
    stub("telescope.config", { values = { generic_sorter = function() end } })
    stub("telescope.actions", {
      select_default = {
        replace = function(_, fn)
          selected_entry = fn
        end,
      },
      close = function(bufnr)
        closed[#closed + 1] = bufnr
      end,
    })
    stub("telescope.actions.state", {
      -- one global for all pickers: the entry of the last one
      get_selected_entry = function()
        return { value = { name = "beta" }, path = "/marks/other.txt" }
      end,
      get_current_picker = function()
        return picker_obj
      end,
    })
    stub("telescope.previewers", {
      new_buffer_previewer = function(o)
        return o
      end,
    })

    -- The marks menu -----------------------------------------------------------
    -- Its keys open a mark: the selected one, and nothing before the list is there.
    local opened = {}
    stub("sessions.marks", {
      list = function()
        return { { path = "/marks/one.txt", row = 1, col = 0 } }
      end,
      index = function() end,
      label = function(path)
        return path
      end,
      scope_key = function()
        return "spec"
      end,
      is_pinned = function()
        return false
      end,
      pinned_set = function()
        return {}
      end,
      open_file = function(cmd, path)
        opened[#opened + 1] = cmd .. " " .. path
      end,
    })
    require("telescope.config").values.file_previewer = function() end
    H.fresh("sessions.marks.menu").open("telescope")
    local menu_maps = {}
    built[#built].attach_mappings(43, function(_, lhs, fn)
      menu_maps[lhs] = fn
    end)
    cursor_name = nil
    menu_maps["<C-v>"]()
    selected_entry()
    H.eq(#opened, 0, "an early key of the marks menu does not open the last picker's entry")
    cursor_name = "epsilon"
    picker_obj.get_selection = function()
      return { path = "/marks/one.txt" }
    end
    menu_maps["<C-v>"]()
    H.eq(opened[1], "vsplit /marks/one.txt", "with its list there it opens the selected mark")
    H.fresh("sessions.marks.menu")

    for _, undo in ipairs(restores) do
      undo()
    end
    no_snacks_again()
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
