-- TESTS/autocmds_spec.lua — sessions.bindings.autocmds: the VimEnter autoload,
-- the VimLeavePre autosave, and the structural autocmds behind the statusline's
-- dirty marker.
--
-- Fired with `nvim_exec_autocmds` rather than by calling the callbacks, so the
-- registration itself -- event, group, `once`, and the conditions each handler
-- checks -- is part of what is asserted. `ui.kit` is stubbed in one direction
-- only: it is genuinely not installed here, so the hand-rolled fallback is the
-- default path and the ui.nvim path is the one that needs standing up.

return function(H)
  local config = require("sessions.config")
  local core = require("sessions.core")

  local dir, cleanup = H.fixture("autocmds")
  vim.cmd("silent! %bwipeout!")

  ---@param extra table|nil
  local function setup(extra)
    config.setup(vim.tbl_deep_extend("force", {
      root = dir .. "/sroot",
      branch_aware = false,
      project_aware = false,
      metadata = false,
      restore_buffer_order = false,
      autoload = false,
      autosave = false,
      save_last = false, -- opt in per test: it adds a VimLeavePre autocmd of its own
    }, extra or {}))
  end

  ---Load the module with whatever stubs are in place right now; it resolves
  ---lib.nvim/ui.nvim once, at load time.
  ---@return table
  local function load_module()
    return H.fresh("sessions.bindings.autocmds")
  end

  ---Every autocmd in the plugin's group.
  ---@return table[]
  local function registered()
    local ok, list = pcall(vim.api.nvim_get_autocmds, { group = "SessionsNvim" })
    return ok and list or {}
  end

  ---@param event string
  ---@return integer
  local function count(event)
    local n = 0
    for _, a in ipairs(registered()) do
      if a.event == event then
        n = n + 1
      end
    end
    return n
  end

  -- ------------------------------------------------- everything switched off

  setup()
  load_module().enable()
  -- DirChanged (forgetting _current on :cd) is unconditional -- unlike
  -- autoload/autosave, it is not a feature toggle; it protects a bare
  -- `:Session save`'s own name resolution, which explicit save/load
  -- commands can trigger regardless of either setting.
  H.eq(#registered(), 1, "with autoload and autosave off, only DirChanged is registered")
  H.eq(count("DirChanged"), 1, "...specifically DirChanged")

  -- Firing it actually forgets the tracked session (the wiring, not just
  -- the registration) -- see core_spec.lua for the full save/:cd/save
  -- scenario this protects.
  H.ok(core.save("dirchangetest"), "a session to be current")
  H.eq(core.current(), "dirchangetest", "current before :cd")
  vim.api.nvim_exec_autocmds("DirChanged", {})
  H.falsy(core.current(), "DirChanged forgets it")
  core.delete("dirchangetest")

  -- ----------------------------------------------------------------- autosave

  setup({ autosave = true })
  load_module().enable()
  H.eq(count("VimLeavePre"), 1, "autosave registers one VimLeavePre autocmd")
  H.ok(count("BufAdd") > 0, "and the structural dirty-tracking autocmds")
  H.ok(count("WinClosed") > 0, "for windows as well as buffers")

  -- The dirty marker, driven by a real event rather than by calling
  -- core.mark_dirty() directly.
  H.ok(core.save("dirtycheck"), "a session is active")
  H.falsy(core.dirty(), "and clean")
  vim.api.nvim_exec_autocmds("BufAdd", {})
  H.ok(core.dirty(), "a structural change marks it dirty")

  -- autosave_name = true resolves a name the way a bare `:Session save` does,
  -- rather than writing every project into one shared slot.
  core.delete("dirtycheck")
  local git_stub = H.stub("sessions.git", {
    resolve_name = function()
      return "resolved-by-git"
    end,
    current_branch = function()
      return nil
    end,
  })
  setup({ autosave = true, autosave_name = true, branch_aware = true })
  load_module().enable()
  vim.api.nvim_exec_autocmds("VimLeavePre", {})
  H.eq(
    vim.fn.filereadable(config.get().root .. "/resolved-by-git.vim"),
    1,
    "autosave_name = true saves under the auto-resolved name"
  )
  git_stub()

  -- A string pins autosave to one fixed name regardless of project/branch.
  setup({ autosave = true, autosave_name = "pinned" })
  load_module().enable()
  vim.api.nvim_exec_autocmds("VimLeavePre", {})
  H.eq(vim.fn.filereadable(config.get().root .. "/pinned.vim"), 1, "a string pins the name")

  -- And `false` disables autosave even though `autosave` itself is on -- the
  -- dirty tracking stays, which is what the statusline marker needs.
  setup({ autosave = true, autosave_name = false })
  load_module().enable()
  local before = #core.list()
  vim.api.nvim_exec_autocmds("VimLeavePre", {})
  H.eq(#core.list(), before, "autosave_name = false writes nothing on exit")
  H.ok(count("BufAdd") > 0, "while the dirty tracking is still registered")

  -- ---------------------------------------------------------------- save_last

  do
    local root = function()
      return config.get().root
    end
    local last_file = function()
      return root() .. "/" .. config.get().default_name .. ".vim"
    end
    local file = dir .. "/lastfile.lua"
    vim.fn.writefile({ "-- x" }, file)

    -- Independent of `autosave`: with it off, the exit snapshot is all there is.
    setup({ autosave = false, save_last = true })
    load_module().enable()
    H.eq(count("VimLeavePre"), 1, "save_last registers its own VimLeavePre autocmd")

    vim.cmd("silent! %bwipeout!")
    vim.api.nvim_exec_autocmds("VimLeavePre", {})
    H.eq(vim.fn.filereadable(last_file()), 0, "nothing to restore: an empty editor writes nothing")

    vim.cmd.edit(vim.fn.fnameescape(file))
    core.forget_current_on_dir_change()
    local pointer = require("sessions.state").read(config.get()).last_loaded
    vim.api.nvim_exec_autocmds("VimLeavePre", {})
    H.eq(vim.fn.filereadable(last_file()), 1, "with a file open, the exit snapshot is written")
    H.falsy(core.current(), "a snapshot never becomes the current session")
    H.eq(
      require("sessions.state").read(config.get()).last_loaded,
      pointer,
      "and leaves the remembered last-loaded pointer alone"
    )

    -- Next to a regular autosave: both are written.
    core.delete("last")
    setup({ autosave = true, autosave_name = "pinned", save_last = true })
    load_module().enable()
    vim.api.nvim_exec_autocmds("VimLeavePre", {})
    H.eq(
      vim.fn.filereadable(root() .. "/pinned.vim"),
      1,
      "the autosave still lands where it should"
    )
    H.eq(vim.fn.filereadable(last_file()), 1, "and 'last' is written as well")
    core.delete("pinned")
    core.delete("last")
    core.forget_current_on_dir_change()

    -- When the autosave itself wrote 'last', it is not rewritten a second time.
    setup({ autosave = true, autosave_name = "last", save_last = true })
    load_module().enable()
    vim.api.nvim_exec_autocmds("VimLeavePre", {})
    H.eq(vim.fn.filereadable(last_file()), 1, "autosave_name = 'last' still yields the file")
    H.ok(select(1, core.save_last()), "and save_last may simply write it again")
    core.delete("last")
    core.forget_current_on_dir_change()

    -- Outside any project the autosave resolves to 'last' itself: an empty editor must not erase
    -- the last real session through that door either (the snapshot's own guard does not see it).
    do
      setup({ autosave = true, save_last = true })
      load_module().enable()
      vim.fn.mkdir(root(), "p")
      vim.fn.writefile({ "the last real session" }, last_file())
      vim.cmd("silent! %bwipeout!")
      vim.api.nvim_exec_autocmds("VimLeavePre", {})
      H.eq(
        vim.fn.readfile(last_file())[1],
        "the last real session",
        "an empty exit outside a project leaves 'last' alone"
      )
      H.falsy(core.current(), "and no session became current")

      vim.cmd.edit(vim.fn.fnameescape(file))
      vim.api.nvim_exec_autocmds("VimLeavePre", {})
      H.ok(
        vim.fn.readfile(last_file())[1] ~= "the last real session",
        "with a file open, the same exit writes it"
      )
      core.delete("last")
      core.forget_current_on_dir_change()
    end

    -- A load with the chip visible: `only` closes it, the structural autocmds must not draw it again
    -- in the middle (:only would end with a second window, E445 in v:errmsg). A float stands in for it.
    do
      setup({ autosave = true })
      -- Like the real chip: every refresh puts a float on screen, even while the old one is closing.
      local redrawn = 0
      -- Refreshes asked for while the load runs, and once it is over.
      local mid, after = 0, 0
      local floats = {}
      local drawing = false
      local function draw()
        if core.loading() then
          mid = mid + 1
        else
          after = after + 1
        end
        -- (a budget: without the guard under test, :only would chase new floats for ever)
        if drawing or redrawn >= 3 then
          return
        end
        drawing = true
        floats[#floats + 1] = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, {
          relative = "editor",
          row = 0,
          col = 0,
          width = 4,
          height = 1,
          focusable = false,
        })
        drawing = false
        redrawn = redrawn + 1
      end
      local chip_stub = H.stub("sessions.chip", {
        ensure_mounted = function() end,
        refresh = draw,
        pulse = function() end,
        is_active = function()
          return true
        end,
      })
      load_module().enable()
      vim.cmd.edit(vim.fn.fnameescape(file))
      H.ok(core.save("chip_load"), "a session to load")
      draw()
      redrawn, after = 0, 0
      vim.v.errmsg = ""
      H.ok(core.load("chip_load"), "it loads")
      H.eq(vim.v.errmsg, "", "no E445 left behind")
      H.eq(mid, 0, "the chip is not drawn again in the middle of the load")
      H.falsy(core.loading(), "and the load is over")
      -- `only` closed it: the load draws it again itself, the pickers and require("sessions").load()
      -- call core.load() and refresh nothing of their own.
      H.ok(after >= 1, "the chip is drawn again once the load is over")
      H.ok(core.save_tab("chip_tab"), "a tab session")
      vim.v.errmsg, after = "", 0
      H.ok(core.load_tab("chip_tab"), "a tab load")
      H.eq(vim.v.errmsg, "", "the same for a tab load")
      H.eq(mid, 0, "a tab load does not draw it in the middle either")
      H.ok(after >= 1, "and draws it again once it is over")
      vim.cmd("silent! tabonly!")
      for _, win in ipairs(floats) do
        if vim.api.nvim_win_is_valid(win) then
          vim.api.nvim_win_close(win, true)
        end
      end
      core.delete("chip_load")
      vim.fn.delete(root() .. "/.tabs", "rf")
      core.forget_current_on_dir_change()
      chip_stub()
    end

    -- In a project too: an empty editor must not replace the project's session with an empty one.
    do
      local stub = H.stub("sessions.git", {
        resolve_name = function()
          return "proj_empty"
        end,
        current_branch = function()
          return nil
        end,
      })
      setup({ autosave = true, branch_aware = true })
      load_module().enable()
      local project_file = root() .. "/proj_empty.vim"
      vim.cmd("silent! %bwipeout!")
      vim.api.nvim_exec_autocmds("VimLeavePre", {})
      H.eq(vim.fn.filereadable(project_file), 1, "no session yet: the empty exit still writes one")
      vim.fn.writefile({ "the project's real session" }, project_file)
      vim.api.nvim_exec_autocmds("VimLeavePre", {})
      H.eq(
        vim.fn.readfile(project_file)[1],
        "the project's real session",
        "an empty exit leaves an existing project session alone"
      )
      -- `nvim .`: a directory listing alone is no file a session brings back either.
      vim.cmd("silent! edit " .. vim.fn.fnameescape(vim.fn.fnamemodify(file, ":h")))
      vim.api.nvim_exec_autocmds("VimLeavePre", {})
      H.eq(
        vim.fn.readfile(project_file)[1],
        "the project's real session",
        "a directory buffer alone is an empty exit too"
      )
      vim.cmd("silent! %bwipeout!")
      vim.cmd.edit(vim.fn.fnameescape(file))
      vim.api.nvim_exec_autocmds("VimLeavePre", {})
      H.ok(
        vim.fn.readfile(project_file)[1] ~= "the project's real session",
        "with a file open, the same exit writes it"
      )
      core.delete("proj_empty")
      core.forget_current_on_dir_change()
      stub()
    end

    -- :LastSession must not turn "last" into the workspace: after loading it, a
    -- bare save (and so the autosave on exit) still goes to the project/branch
    -- session instead of overwriting only "last".
    do
      local snap_git_stub = H.stub("sessions.git", {
        resolve_name = function()
          return "proj_main"
        end,
        current_branch = function()
          return nil
        end,
      })
      setup({ autosave = false, save_last = true, branch_aware = true })
      H.ok(core.save_last(), "a snapshot to load")
      H.ok(core.load("last"), "loaded like :LastSession does")
      H.eq(core.current(), "last", "it is shown as the active session")
      H.ok(core.save(nil), "a bare save")
      H.eq(
        vim.fn.filereadable(root() .. "/proj_main.vim"),
        1,
        "goes to the project session, not back into 'last'"
      )
      core.delete("proj_main")
      core.delete("last")
      core.forget_current_on_dir_change()
      snap_git_stub()

      -- ...and with autosave off, exiting after that load still refreshes "last".
      setup({ autosave = false, save_last = true })
      H.ok(core.save_last(), "write last")
      H.ok(core.load("last"), "load it (current = last)")
      vim.fn.delete(last_file())
      vim.api.nvim_exec_autocmds("VimLeavePre", {})
      H.eq(
        vim.fn.filereadable(last_file()),
        0 + 1,
        "exit rewrites 'last' even when it is the current session"
      )
      core.delete("last")
      core.forget_current_on_dir_change()
    end

    -- Off means off.
    setup({ autosave = false, save_last = false })
    load_module().enable()
    H.eq(count("VimLeavePre"), 0, "save_last = false registers nothing")
    vim.api.nvim_exec_autocmds("VimLeavePre", {})
    H.eq(vim.fn.filereadable(last_file()), 0, "and writes nothing")
    vim.cmd("silent! %bwipeout!")
  end

  -- ----------------------------------------------------------------- autoload

  -- The group is cleared on every enable(), so a re-`setup()` cannot end up
  -- with two autoloads racing each other.
  setup({ autoload = true, autosave = true })
  load_module().enable()
  H.eq(count("VimEnter"), 1, "autoload registers exactly one VimEnter autocmd")
  load_module().enable()
  H.eq(count("VimEnter"), 1, "and enabling again replaces it rather than adding a second")

  local vim_enter = nil
  for _, a in ipairs(registered()) do
    if a.event == "VimEnter" then
      vim_enter = a
    end
  end
  H.ok(vim_enter, "the autoload autocmd is in the plugin's group")
  ---@cast vim_enter -nil
  H.ok(vim_enter.once, "and fires only once")

  -- Firing it restores the remembered session.
  H.ok(core.save("autoloaded"), "the session to autoload exists")
  require("sessions.state").set_last_loaded(config.get(), "autoloaded")
  vim.cmd("silent! %bwipeout!")

  local loaded_notices, warned_notices = {}, {}
  local restore_notify = H.stub("lib.nvim.notify", {
    create = function()
      return {
        info = function(msg)
          loaded_notices[#loaded_notices + 1] = tostring(msg)
        end,
        warn = function(msg)
          warned_notices[#warned_notices + 1] = tostring(msg)
        end,
        error = function() end,
      }
    end,
  })
  setup({ autoload = true, autosave = true })
  load_module().enable()
  local columns = vim.o.columns
  vim.o.columns = 40
  vim.api.nvim_exec_autocmds("VimEnter", {})
  local room = vim.v.echospace
  vim.o.columns = columns
  H.eq(core.current(), "autoloaded", "VimEnter autoloads the remembered session")
  H.eq(#loaded_notices, 1, "and says so once")
  H.contains(loaded_notices[1], "autoloaded: ", "naming what it restored")
  H.ok(
    vim.fn.strdisplaywidth("[sessions] " .. loaded_notices[1]) <= room,
    "in one line of the command line: " .. loaded_notices[1]
  )

  -- ------------------------------------------------------- autoload = "ask"

  do
    -- ui.nvim is not installed here, so the module's own `pcall(require,
    -- "ui.kit")` normally fails and the hand-rolled float answers. With a stub
    -- in place at load time, the ui.kit path runs instead.
    local asked = {}
    local answer = true
    local restore_kit = H.stub("ui.kit", {
      confirm = function(opts)
        asked[#asked + 1] = opts.question
        opts.on_answer(answer)
      end,
    })

    setup({ autoload = "ask", autosave = false })
    load_module().enable()

    core.delete("autoloaded")
    H.ok(core.save("asked"))
    require("sessions.state").set_last_loaded(config.get(), "asked")
    vim.cmd("silent! %bwipeout!")

    vim.api.nvim_exec_autocmds("VimEnter", {})
    H.eq(#asked, 1, 'autoload = "ask" asks before restoring anything')
    H.contains(asked[1], "Restore session 'asked'?", "naming the session it would restore")
    H.eq(core.current(), "asked", "and a yes restores it")

    -- A no restores nothing. The observable is the notification: `core.save`
    -- makes its session the current one, so `current()` cannot tell a restore
    -- from the save that set it up.
    answer = false
    core.delete("asked")
    H.ok(core.save("declinable"))
    require("sessions.state").set_last_loaded(config.get(), "declinable")
    local notices_before = #loaded_notices
    load_module().enable()
    vim.api.nvim_exec_autocmds("VimEnter", {})
    H.eq(#asked, 2, "the question is asked again")
    H.eq(#loaded_notices, notices_before, "and a no restores nothing")

    -- Nothing to restore: no question is asked at all.
    asked = {}
    for _, p in ipairs(core.list()) do
      core.delete(vim.fn.fnamemodify(p, ":t:r"))
    end
    require("sessions.state").set_last_loaded(config.get(), "gone")
    load_module().enable()
    vim.api.nvim_exec_autocmds("VimEnter", {})
    H.eq(#asked, 0, "with nothing saved, no question is asked")

    restore_kit()
  end

  -- ----------------------------------------- autoload = "ask", no ui.nvim

  do
    -- The fallback float: a real window with real buffer-local keymaps, driven
    -- by real keystrokes.
    local no_kit = H.stub("ui.kit", false)
    setup({ autoload = "ask", autosave = false })
    load_module().enable()

    H.ok(core.save("hand-rolled"))
    require("sessions.state").set_last_loaded(config.get(), "hand-rolled")
    vim.cmd("silent! %bwipeout!")

    local notices_before = #loaded_notices
    local wins_before = #vim.api.nvim_list_wins()
    vim.api.nvim_exec_autocmds("VimEnter", {})
    H.eq(#vim.api.nvim_list_wins(), wins_before + 1, "a float is opened to ask")

    local float = vim.api.nvim_get_current_win()
    local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(float), 0, -1, false)
    H.contains(lines[1], "Restore session 'hand-rolled'?", "the float asks the question")
    H.contains(lines[2], "[y]es / [n]o", "and offers the two answers")

    -- `n` closes it and restores nothing.
    vim.api.nvim_feedkeys("n", "x", false)
    H.eq(#vim.api.nvim_list_wins(), wins_before, "answering closes the float")
    H.eq(#loaded_notices, notices_before, "and a no restores nothing")

    -- `y` restores.
    load_module().enable()
    vim.api.nvim_exec_autocmds("VimEnter", {})
    vim.api.nvim_feedkeys("y", "x", false)
    H.eq(#vim.api.nvim_list_wins(), wins_before, "the float is closed again")
    H.eq(#loaded_notices, notices_before + 1, "and a yes restores the session")
    H.eq(core.current(), "hand-rolled", "which is the remembered one")

    -- The float stays open while the user goes elsewhere: a yes is about the session it names.
    H.ok(core.save("other-one"))
    require("sessions.state").set_last_loaded(config.get(), "hand-rolled")
    load_module().enable()
    vim.api.nvim_exec_autocmds("VimEnter", {})
    require("sessions.state").set_last_loaded(config.get(), "other-one")
    vim.api.nvim_feedkeys("y", "x", false)
    H.eq(core.current(), "hand-rolled", "the session of the question is restored, not another one")

    -- In another directory it would be anchored to that one: nothing is restored, and it is said.
    local cwd = vim.fn.getcwd()
    H.ok(core.save("other-one"))
    require("sessions.state").set_last_loaded(config.get(), "hand-rolled")
    load_module().enable()
    vim.api.nvim_exec_autocmds("VimEnter", {})
    vim.cmd.cd(vim.fn.fnameescape(vim.fn.fnamemodify(cwd, ":h")))
    local current = core.current()
    vim.api.nvim_feedkeys("y", "x", false)
    local now = core.current()
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    H.eq(now, current, "a yes in another directory restores nothing")
    H.contains(
      table.concat(warned_notices, "\n"),
      "`:Session load hand-rolled`",
      "naming the way to it"
    )
    core.delete("other-one")

    no_kit()
  end

  -- -------------------------------------------------------------- notify_title

  do
    -- Dedicated to this module's own notifier: it is built once at
    -- module-load time (unlike bindings/usercmds' lazily-memoized `n()` --
    -- see that module's own comment), and the shared `loaded_notices` stub
    -- above never captures `opts`, so exercise the title enrichment with a
    -- recorder that does.
    restore_notify()

    local seen
    local function stub_notify()
      return H.stub("lib.nvim.notify", {
        create = function(prefix)
          local rec = {}
          for _, level in ipairs({ "info", "warn", "error" }) do
            rec[level] = function(msg, opts)
              seen[#seen + 1] = { prefix = prefix, msg = msg, opts = opts }
            end
          end
          return rec
        end,
      })
    end

    -- Default: a title, for rich notify backends to key off of.
    seen = {}
    local restore1 = stub_notify()
    setup({ autoload = true, autosave = false })
    H.ok(core.save("titlecheck"))
    require("sessions.state").set_last_loaded(config.get(), "titlecheck")
    vim.cmd("silent! %bwipeout!")
    load_module().enable()
    vim.api.nvim_exec_autocmds("VimEnter", {})
    H.eq(#seen, 1, "one notification")
    H.eq(seen[1].opts and seen[1].opts.title, "Sessions", "a title is attached")
    restore1()

    -- notify_title = false: no opts at all, calling exactly as before.
    seen = {}
    local restore2 = stub_notify()
    core.delete("titlecheck")
    setup({ autoload = true, autosave = false, notify_title = false })
    H.ok(core.save("titlecheck2"))
    require("sessions.state").set_last_loaded(config.get(), "titlecheck2")
    vim.cmd("silent! %bwipeout!")
    load_module().enable()
    vim.api.nvim_exec_autocmds("VimEnter", {})
    H.eq(#seen, 1, "one notification")
    H.falsy(seen[1].opts, "notify_title = false attaches no opts at all")
    restore2()

    core.delete("titlecheck2")
  end

  -- -------------------------------------------------- chip active: notify skipped

  do
    -- While the chip is actually mounted (ensure_mounted() runs at the top of
    -- enable()), autoload's own "autoloaded:" notify is skipped entirely --
    -- only one session-status indicator at a time.
    restore_notify()
    local seen = {}
    local restore3 = H.stub("lib.nvim.notify", {
      create = function()
        local rec = {}
        for _, level in ipairs({ "info", "warn", "error" }) do
          rec[level] = function(msg)
            seen[#seen + 1] = { level = level, msg = tostring(msg) }
          end
        end
        return rec
      end,
    })
    local refreshed, pulsed = {}, {}
    local restore_kit = H.stub("ui.kit", {
      chip = {
        mount = function() end,
        refresh = function(id)
          refreshed[#refreshed + 1] = id
        end,
        pulse = function(_id, opts)
          pulsed[#pulsed + 1] = opts
        end,
      },
    })

    -- pulse defaults to false since 2026-09-29 -- explicit here because
    -- this block specifically asserts that autoload DOES pulse the chip.
    setup({ autoload = true, autosave = false, chip = { pulse = true } })
    H.ok(core.save("chipcheck"))
    require("sessions.state").set_last_loaded(config.get(), "chipcheck")
    vim.cmd("silent! %bwipeout!")
    package.loaded["sessions.chip"] = nil
    load_module().enable()
    H.ok(require("sessions.chip").is_active(), "chip actually mounted with ui.kit stubbed")

    vim.api.nvim_exec_autocmds("VimEnter", {})
    H.eq(#seen, 0, "no notify at all -- the chip already shows/pulses this")
    H.ok(#refreshed > 0 and #pulsed > 0, "but the chip was refreshed and pulsed")

    core.delete("chipcheck")
    restore_kit()
    restore3()
    package.loaded["sessions.chip"] = nil
  end

  restore_notify()

  -- Leave nothing behind ------------------------------------------------------
  pcall(vim.api.nvim_del_augroup_by_name, "SessionsNvim")
  for _, p in ipairs(core.list()) do
    core.delete(vim.fn.fnamemodify(p, ":t:r"))
  end
  H.falsy(core.current(), "no session stays active")

  package.loaded["sessions.bindings.autocmds"] = nil
  config.setup({})
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
