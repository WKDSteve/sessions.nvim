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

  local no_snacks = H.stub("snacks", false)
  local no_telescope = H.stub("telescope", false)

  picker.pick()
  H.eq(#notified, 1, "with nothing saved, the picker says so instead of opening")
  H.contains(notified[1].msg, "no sessions saved yet", "with that message")

  -- ----------------------------------------------------- no backend installed

  H.ok(core.save("alpha"))
  H.ok(core.save("beta"))
  core.load("alpha") -- `alpha` is the current session for the rest of the spec

  notified = {}
  picker.pick()
  H.eq(#notified, 1, "with sessions but no backend, one error is reported")
  H.contains(notified[1].msg, "requires snacks.nvim", "naming what to install")
  H.eq(notified[1].level, vim.log.levels.ERROR, "as an error")

  no_snacks()
  no_telescope()

  -- --------------------------------------------------------- Snacks backend

  do
    local opts
    local restore = H.stub("snacks", {
      picker = {
        pick = function(o)
          opts = o
        end,
      },
    })

    picker.pick()
    H.ok(opts, "Snacks.picker.pick is called when snacks is installed")
    H.eq(opts.title, "Sessions", "with a title")
    H.eq(#opts.items, 2, "and one item per saved session")

    local by_name = {}
    for _, item in ipairs(opts.items) do
      by_name[item.name] = item
    end
    H.ok(by_name.alpha, "alpha is offered")
    H.ok(by_name.beta, "beta too")
    H.ok(by_name.alpha.current, "the loaded session is flagged as current")
    H.falsy(by_name.beta.current, "the other one is not")
    H.eq(by_name.alpha.text, "alpha", "the searchable text is the session name")

    -- Preview ------------------------------------------------------------
    local preview = by_name.alpha.preview.text
    H.contains(preview, "Session: alpha", "the preview names the session")
    H.contains(preview, "Saved:", "and when it was saved")
    H.contains(preview, "Cwd:", "and where from")
    H.contains(preview, "Buffers:", "and which buffers it holds")

    -- Format ---------------------------------------------------------------
    local marked = opts.format(by_name.alpha)
    H.eq(marked[1][1], "* alpha", "the current session is marked in the list")
    H.eq(marked[1][2], "SnacksPickerSpecial", "and highlighted")
    H.eq(opts.format(by_name.beta)[1][1], "  beta", "the others are indented to match")

    -- Confirm --------------------------------------------------------------
    local fake = { opts = opts, closed = false, refreshed = false }
    function fake:close()
      self.closed = true
    end
    function fake:refresh()
      self.refreshed = true
    end

    opts.confirm(fake, by_name.beta)
    H.ok(fake.closed, "confirming closes the picker")
    H.eq(core.current(), "beta", "and loads the chosen session")

    -- Confirming with nothing selected must close and do nothing else.
    fake.closed = false
    opts.confirm(fake, nil)
    H.ok(fake.closed, "confirming an empty list still closes the picker")
    H.eq(core.current(), "beta", "and loads nothing")

    -- Delete action --------------------------------------------------------
    local selection = { by_name.alpha }
    fake.selected = function()
      return selection
    end

    -- A "no" answer asks, but deletes nothing.
    confirm_answer = false
    opts.actions.sessions_delete(fake)
    H.eq(#confirm_questions, 1, "<C-d> asks for confirmation before deleting anything")
    H.contains(confirm_questions[1], "alpha", "naming what would be deleted")
    H.eq(vim.fn.filereadable(config.get().root .. "/alpha.vim"), 1, "a decline deletes nothing")
    H.falsy(fake.refreshed, "and does not touch the open picker's list")

    -- A "yes" answer actually deletes.
    confirm_answer = true
    opts.actions.sessions_delete(fake)
    H.eq(
      vim.fn.filereadable(config.get().root .. "/alpha.vim"),
      0,
      "a confirmed <C-d> deletes the selection"
    )
    H.ok(fake.refreshed, "and refreshes the picker")
    H.eq(#fake.opts.items, 1, "the deleted session is dropped from the open list")
    H.eq(fake.opts.items[1].name, "beta", "leaving the others")

    -- Nothing selected: a no-op, not a delete-everything -- and no prompt either.
    selection = {}
    fake.refreshed = false
    confirm_questions = {}
    opts.actions.sessions_delete(fake)
    H.eq(#confirm_questions, 0, "deleting an empty selection does not even ask")
    H.falsy(fake.refreshed, "deleting an empty selection does nothing at all")
    H.eq(#core.list(), 1, "and removes nothing")

    restore()
  end

  -- ------------------------------------------------------ Telescope backend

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

    picker.pick()
    H.eq(#built, 1, "telescope is used when snacks is not installed")
    H.eq(find_calls, 1, "and the picker is opened")
    H.eq(built[1].prompt_title, "Sessions", "with a title")

    -- The finder's entries --------------------------------------------------
    local entries = built[1].finder.results
    H.eq(#entries, 2, "one entry per saved session")
    local entry = built[1].finder.entry_maker({ name = "beta", current = true })
    H.eq(entry.display, "* beta", "the current session is marked")
    H.eq(entry.ordinal, "beta", "and sorts under its own name")

    -- The previewer ---------------------------------------------------------
    local buf = vim.api.nvim_create_buf(false, true)
    built[1].previewer.define_preview({ state = { bufnr = buf } }, { value = entries[1] })
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.contains(lines[1], "Session: ", "the preview buffer is filled with the session's details")
    vim.api.nvim_buf_delete(buf, { force = true })

    -- The mappings ----------------------------------------------------------
    local mapped = {}
    local attached = built[1].attach_mappings(42, function(mode, lhs, fn)
      mapped[mode .. lhs] = fn
    end)
    H.ok(attached, "attach_mappings keeps telescope's own defaults")
    H.ok(selected_entry, "<CR> is replaced with a session load")
    H.ok(mapped["i<C-d>"], "<C-d> is mapped in insert mode")
    H.ok(mapped["n<C-d>"], "and in normal mode")

    selected_entry()
    H.eq(closed[#closed], 42, "selecting closes the prompt")
    H.eq(core.current(), "gamma", "and loads the selected session")

    -- A key before the list is there: nothing is selected yet, and the entry
    -- of the last picker (beta) is not what the key means.
    cursor_name = nil
    confirm_questions = {}
    mapped["i<C-d>"]()
    H.eq(#confirm_questions, 0, "an early <C-d> does not ask about the last picker's session")
    H.eq(#core.list(), 2, "and deletes nothing")
    H.eq(#built, 1, "the picker stays")
    selected_entry()
    H.eq(core.current(), "gamma", "an early <CR> does not load the last picker's session")

    -- Delete, with an explicit multi-selection. A decline asks but deletes
    -- nothing, though the picker still reopens (the prompt was already
    -- closed to show the confirmation float).
    multi = {
      { value = { name = "beta" } },
      { value = { name = "gamma" } },
    }
    confirm_questions = {}
    confirm_answer = false
    mapped["n<C-d>"]()
    H.eq(#confirm_questions, 1, "<C-d> asks before a multi-select delete too")
    H.contains(confirm_questions[1], "beta", "naming both selected sessions")
    H.eq(#core.list(), 2, "and a decline deletes nothing")
    H.eq(#built, 2, "but the picker reopens either way")

    confirm_answer = true
    mapped["n<C-d>"]()
    H.eq(#core.list(), 0, "a confirmed <C-d> deletes every multi-selected session")
    H.eq(#built, 3, "and reopens the picker on the shortened list")

    -- With nothing multi-selected it falls back to the entry under the cursor,
    -- which `get_selection` above answers.
    multi = {}
    cursor_name = "delta"
    H.ok(core.save("delta"))
    mapped["n<C-d>"]()
    H.eq(#built, 4, "with no multi-selection the picker reopens too")
    H.eq(#core.list(), 0, "having deleted the entry under the cursor")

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

  -- The engine of pickers.nvim ------------------------------------------------

  do
    local pick = require("lib.nvim.pick")
    if type(pick.auto) ~= "function" then
      print("n/a  the engine of pickers.nvim: this lib.nvim has no pick.auto")
    else
      H.ok(core.save("alpha"))
      local opened = {} ---@type string[]
      local undo = {
        H.stub("snacks", {
          picker = {
            pick = function()
              opened[#opened + 1] = "snacks"
            end,
          },
        }),
        H.stub("telescope", {}),
        H.stub("telescope.pickers", {
          new = function()
            return {
              find = function()
                opened[#opened + 1] = "telescope"
              end,
            }
          end,
        }),
        H.stub("telescope.finders", { new_table = function() end }),
        H.stub("telescope.config", { values = { generic_sorter = function() end } }),
        H.stub("telescope.actions", {}),
        H.stub("telescope.actions.state", {}),
        H.stub("telescope.previewers", { new_buffer_previewer = function() end }),
      }

      ---Which backend `pick()` opens with a provider that is `provider`, and how often it was asked.
      ---@param chosen (fun(): any)|nil  nil: a pickers.nvim without `engine()`
      local function open_with(chosen)
        opened = {}
        local asked = 0
        pick.register("sessions-pickers", {
          engine = chosen and function()
            asked = asked + 1
            return chosen()
          end,
        })
        local ok, err = pcall(picker.pick)
        pick.unregister("sessions-pickers")
        assert(ok, err)
        return table.concat(opened, " "), asked
      end
      local function says(name)
        return function()
          return name
        end
      end

      notified = {}
      picker.pick()
      H.eq(table.concat(opened, " "), "snacks", "without pickers.nvim: snacks, as before")
      H.eq((open_with(says("telescope"))), "telescope", "pickers.nvim on telescope: telescope")
      H.eq((open_with(says("snacks"))), "snacks", "pickers.nvim on snacks: snacks")
      for what, chosen in pairs({
        ['on "auto"'] = says(nil),
        ["on fzf-lua, which this list has no form for"] = says("fzf-lua"),
        ["on its native list"] = says("native"),
        ["with an engine() that raises"] = function()
          error("no config", 0)
        end,
        ["with a name lib.nvim.pick does not know"] = says("fzf"),
      }) do
        H.eq((open_with(chosen)), "snacks", "pickers.nvim " .. what .. ": as before")
      end
      H.eq((open_with(nil)), "snacks", "a pickers.nvim without engine(): as before")
      H.eq(#notified, 0, "and not a word about any of it")

      -- chosen but not installed: the other one of the list
      local gone = H.stub("telescope", false)
      H.eq(
        (open_with(says("telescope"))),
        "snacks",
        "a chosen backend that is not installed: the other one"
      )
      gone()

      local real_auto = pick.auto
      pick.auto = nil
      local got, asked = open_with(says("telescope"))
      pick.auto = real_auto
      H.eq(got, "snacks", "a lib.nvim without pick.auto: as before")
      H.eq(asked, 0, "and nobody is asked")

      -- the marks menu has its own order (`marks.menu.ui`) and asks nobody
      local autos = 0
      pick.auto = function(...)
        autos = autos + 1
        return real_auto(...)
      end
      local undo_marks = H.stub("sessions.marks", {
        list = function()
          return { { path = "/marks/one.txt", row = 1, col = 0 } }
        end,
        label = function(path)
          return path
        end,
        scope_key = function()
          return "spec"
        end,
      })
      H.fresh("sessions.marks.menu").open("snacks")
      H.fresh("sessions.marks.menu")
      undo_marks()
      pick.auto = real_auto
      H.eq(autos, 0, "the marks menu does not follow pickers.nvim")
      H.eq(opened[#opened], "snacks", "and opens what it is told to")

      H.eq(package.loaded["pickers"], nil, "pickers.nvim is not loaded for any of it")
      H.eq(package.loaded["pickers.pick_provider"], nil, "nor its provider")

      for i = #undo, 1, -1 do
        undo[i]()
      end
      for _, p in ipairs(core.list()) do
        core.delete(vim.fn.fnamemodify(p, ":t:r"))
      end
    end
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
