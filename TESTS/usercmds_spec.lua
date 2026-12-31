-- TESTS/usercmds_spec.lua — sessions.bindings.usercmds: the `:Session` verb,
-- `:LastSession` and `:SessionLoad`.
--
-- Driven through real `:` commands rather than by calling the route handlers,
-- so the argument parsing, the completion types and the notifications are all
-- part of what is asserted. Two things are replaced: `lib.nvim.notify`, which
-- becomes a recorder (the messages *are* the observable result of most
-- routes), and `vim.system`, because `toggle-track` is the one code path in
-- this plugin that genuinely shells out to git.

return function(H)
  local config = require("sessions.config")
  local core = require("sessions.core")

  local dir, cleanup = H.fixture("usercmds")
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = dir .. "/sroot",
    branch_aware = false,
    project_aware = false,
    metadata = true,
    restore_buffer_order = false,
  })
  local root = config.get().root

  -- The notifier is resolved once per module load and cached, so the stub goes
  -- in before the module is required.
  local said = {} ---@type { level: string, msg: string }[]
  local restore_notify = H.stub("lib.nvim.notify", {
    create = function()
      local rec = {}
      for _, level in ipairs({ "info", "warn", "error" }) do
        rec[level] = function(msg)
          said[#said + 1] = { level = level, msg = tostring(msg) }
        end
      end
      return rec
    end,
  })

  local usercmds = H.fresh("sessions.bindings.usercmds")

  ---The most recent message, as "level: text".
  ---@return string
  local function last()
    local e = said[#said]
    return e and (e.level .. ": " .. e.msg) or ""
  end

  ---@param n integer
  ---@return boolean
  local function wait_for_messages(n)
    return vim.wait(2000, function()
      return #said >= n
    end, 10)
  end

  -- -------------------------------------------------------------- registration

  usercmds.enable()
  H.eq(vim.fn.exists(":Session"), 2, ":Session is registered")
  H.eq(vim.fn.exists(":LastSession"), 2, ":LastSession too")
  H.eq(vim.fn.exists(":SessionLoad"), 2, "and :SessionLoad")

  -- ---------------------------------------------------------------- save/load

  vim.cmd("Session list")
  H.contains(last(), "No sessions saved.", "listing nothing says so")

  vim.cmd("Session current")
  H.contains(last(), "No session active.", "and so does asking for the active one")

  vim.cmd("Session save alpha")
  H.contains(last(), "info: saved: ", "saving reports the path it wrote")
  H.eq(vim.fn.filereadable(root .. "/alpha.vim"), 1, "and the session is on disk")

  vim.cmd("Session save-timestamp")
  local stamped = vim.fn.globpath(root, "sess-*.vim", false, true)
  H.eq(#stamped, 1, "save-timestamp writes a timestamped session")
  H.ok(
    vim.fn.fnamemodify(stamped[1], ":t:r"):match("^sess%-%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d$"),
    "named sess-YYYYMMDD-HHMMSS"
  )

  vim.cmd("Session current")
  H.contains(last(), "Current session: ", "the active session is reported by name")

  vim.cmd("Session list")
  H.contains(last(), "alpha", "listing names every session")
  H.contains(last(), "*", "and marks the active one")

  vim.cmd("Session load alpha")
  H.contains(last(), "info: loaded: ", "loading reports the file it sourced")
  do
    -- The full path does not fit into one line of 80 columns, and the start stopped at "Press ENTER".
    local load = core.load
    core.load = function()
      return true, vim.fn.expand("~") .. "/sessions/alpha.vim"
    end
    vim.cmd("Session load alpha")
    core.load = load
    H.contains(last(), "info: loaded: ~", "the path is named from the home directory")
  end
  H.eq(core.current(), "alpha", "and the session is active")

  vim.cmd("Session load no-such-session")
  H.contains(last(), "error: load failed: ", "loading something that is not there is an error")

  -- ------------------------------------------------------------- completion

  -- The SESSION/TAB_SESSION/LAYOUT argument types look their values up fresh
  -- on every request rather than snapshotting them at registration, because
  -- the set of sessions changes with every save and delete.
  local completions = vim.fn.getcompletion("Session load ", "cmdline")
  H.ok(vim.tbl_contains(completions, "alpha"), "a saved session completes")
  H.falsy(vim.tbl_contains(completions, "alpha.vim"), "as a name, not as a filename")

  vim.cmd("Session save alpha-two")
  local prefixed = vim.fn.getcompletion("Session load alpha-t", "cmdline")
  H.eq(table.concat(prefixed, ","), "alpha-two", "completion filters by what is typed so far")
  H.ok(
    vim.tbl_contains(vim.fn.getcompletion("Session ", "cmdline"), "save-timestamp"),
    "the subcommands complete as well"
  )

  -- --------------------------------------------------------- delete / rename

  vim.cmd("Session delete alpha-two")
  H.contains(last(), "info: deleted: alpha-two", "deleting reports the name")
  H.eq(vim.fn.filereadable(root .. "/alpha-two.vim"), 0, "and the file is gone")

  vim.cmd("Session delete no-such-session")
  H.contains(last(), "error: delete failed: ", "deleting what is not there is an error")

  -- ---------------------------------------------------- stale / delete-stale

  do
    -- find_stale() only considers a session that recorded a branch at save
    -- time, which needs branch_aware on -- scoped to this block, restored
    -- after, so it does not change what the rest of this file sees.
    -- sessions.git is stubbed rather than backed by a real repo: this file
    -- is about the usercmd-level list/delete behaviour, not
    -- branch_exists()'s own git-command logic.
    local current_branch_value = "live-branch"
    local git_stub = H.stub("sessions.git", {
      resolve_name = function()
        return "n-a"
      end,
      current_branch = function()
        return current_branch_value
      end,
      branch_exists = function(_cwd, branch)
        if branch == "gone-branch" then
          return false
        end
        if branch == "live-branch" then
          return true
        end
        return nil
      end,
    })
    config.setup({
      root = root,
      branch_aware = true,
      project_aware = false,
      metadata = true,
      restore_buffer_order = false,
    })

    vim.cmd("Session save has-a-live-branch")
    current_branch_value = "gone-branch"
    vim.cmd("Session save has-a-gone-branch")
    -- The exit snapshot also records the (now gone) branch, but it is a copy of
    -- wherever you quit and is rewritten on every exit: never "stale".
    vim.cmd("Session save last")

    vim.cmd("Session stale")
    H.contains(last(), "has-a-gone-branch", "stale lists the orphaned session")
    H.excludes(last(), "has-a-live-branch", "...but not the live one")
    H.excludes(last(), "last  [", "...and not the exit snapshot")

    -- Declining the confirm changes nothing.
    local dialog = require("lib.nvim.ui.dialog")
    local real_yesno = dialog.yesno
    dialog.yesno = function(_, _, cb)
      cb(false)
    end
    vim.cmd("Session delete-stale")
    H.eq(
      vim.fn.filereadable(root .. "/has-a-gone-branch.vim"),
      1,
      "declining the confirm deletes nothing"
    )

    -- Accepting deletes exactly the stale one.
    dialog.yesno = function(_, _, cb)
      cb(true)
    end
    vim.cmd("Session delete-stale")
    H.contains(last(), "info: deleted: has-a-gone-branch", "delete-stale reports what it removed")
    H.eq(
      vim.fn.filereadable(root .. "/has-a-gone-branch.vim"),
      0,
      "the stale session's .vim file is gone"
    )
    H.eq(vim.fn.filereadable(root .. "/.has-a-gone-branch.json"), 0, "...and its metadata sidecar")
    H.eq(vim.fn.filereadable(root .. "/has-a-live-branch.vim"), 1, "the live session is untouched")
    H.eq(vim.fn.filereadable(root .. "/last.vim"), 1, "and so is the exit snapshot")
    core.delete("last")

    vim.cmd("Session stale")
    H.contains(last(), "No stale sessions.", "nothing left to report")

    dialog.yesno = real_yesno
    git_stub()
    config.setup({
      root = root,
      branch_aware = false,
      project_aware = false,
      metadata = true,
      restore_buffer_order = false,
    })
  end

  vim.cmd("Session rename alpha renamed")
  H.contains(last(), "info: renamed ", "renaming reports both names")
  H.eq(vim.fn.filereadable(root .. "/renamed.vim"), 1, "and the file moved")

  vim.cmd("Session rename alpha renamed")
  H.contains(last(), "error: rename failed: ", "renaming a session that is gone is an error")

  -- ------------------------------------------------------------ tab sessions

  vim.cmd("silent! tabonly!")
  vim.cmd("silent! only!")
  local tabs_before = #vim.api.nvim_list_tabpages()

  vim.cmd("Session save-tab work")
  H.contains(last(), "info: tab session saved: ", "save-tab reports the path")
  H.eq(vim.fn.filereadable(root .. "/.tabs/work.vim"), 1, "storing under .tabs/")
  H.ok(
    vim.tbl_contains(vim.fn.getcompletion("Session load-tab ", "cmdline"), "work"),
    "tab sessions complete from their own directory"
  )

  vim.cmd("Session load-tab work")
  H.contains(last(), "info: tab session loaded: ", "load-tab reports success")
  H.eq(#vim.api.nvim_list_tabpages(), tabs_before + 1, "in a new tab")
  vim.cmd("tabclose")

  -- a message wider than the command line stops at "Press ENTER"
  do
    local load, load_tab, columns = core.load, core.load_tab, vim.o.columns
    local path = vim.fn.expand("~") .. "/a-folder/" .. ("sub-folder/"):rep(4) .. "work.vim"
    local long = vim.fn.expand("~") .. "/sessions/" .. ("long-näme-"):rep(12) .. "end.vim"
    vim.o.columns = 60
    for _, case in ipairs({ { path, "work.vim" }, { long, "end.vim" } }) do
      core.load = function()
        return true, case[1]
      end
      core.load_tab = core.load
      for cmd, label in pairs({ load = "loaded: ", ["load-tab"] = "tab session loaded: " }) do
        vim.cmd("Session " .. cmd .. " work")
        local text = last():gsub("^info: ", "[sessions] ")
        H.contains(text, "[sessions] " .. label, cmd .. " reports")
        H.ok(
          vim.fn.strdisplaywidth(text) <= vim.v.echospace,
          cmd .. " fits into one line: " .. text
        )
        H.eq(text:sub(-#case[2]), case[2], cmd .. " keeps the end of the name")
      end
    end
    core.load, core.load_tab, vim.o.columns = load, load_tab, columns
  end

  vim.cmd("Session load-tab nope")
  H.contains(last(), "error: tab session load failed: ", "and reports a missing one")

  -- ----------------------------------------------------------------- layouts

  vim.cmd("Session save-layout split")
  H.contains(last(), "info: layout saved: ", "save-layout reports the path")
  H.ok(
    vim.tbl_contains(vim.fn.getcompletion("Session load-layout ", "cmdline"), "split"),
    "layouts complete from their own directory"
  )

  vim.cmd("Session load-layout split")
  H.contains(last(), "info: layout restored: ", "load-layout reports success")

  vim.cmd("Session load-layout nope")
  H.contains(last(), "error: layout restore failed: ", "and reports a missing one")

  -- --------------------------------------------------------------- :LastSession

  -- Same resolution as a bare `:Session load`: whatever a save/autosave last
  -- targeted, not the literal name "last".
  vim.cmd("Session load renamed") -- which is what the state file now points at
  vim.cmd("LastSession")
  H.contains(last(), "info: loaded: ", ":LastSession resumes the remembered session")
  H.eq(core.current(), "renamed", "which is the one that was saved most recently")

  -- With the exit snapshot ("last", written by `save_last` on VimLeavePre)
  -- present, :LastSession loads that -- not whatever was remembered.
  do
    local snap = dir .. "/snap.lua"
    vim.fn.writefile({ "-- snap" }, snap)
    vim.cmd.edit(vim.fn.fnameescape(snap))
    H.ok(core.save_last(), "the exit snapshot is written")
    vim.cmd("Session load renamed")
    H.eq(core.current(), "renamed", "something else is current")
    vim.cmd("LastSession")
    H.eq(core.current(), "last", ":LastSession loads the 'last' snapshot")
    core.delete("last")
    vim.cmd("silent! %bwipeout!")
    vim.cmd("Session load renamed") -- back to what the next checks expect
  end

  -- ---------------------------------------------------------- :SessionLoad
  -- sessions.picker now goes through the same lib.nvim.notify-or-fallback
  -- notifier as every other route in this plugin (it used to call plain
  -- `vim.notify` directly), so this asserts through the shared `said`
  -- recorder like everything else in this file, not a `vim.notify` monkeypatch.

  do
    local fake = require("lib.nvim.pick").testing.fake()
    local before = #said
    vim.cmd("SessionLoad")
    H.eq(#fake.calls, 1, ":SessionLoad goes to the picker")
    H.eq(#said - before, 0, "which says nothing")
    fake:restore()
  end

  -- --------------------------------------------------------------- toggle-track

  do
    -- Not a session that exists.
    said = {}
    usercmds.toggle_track("nothing-here")
    H.contains(last(), "error: session file not found: ", "toggling an absent session is an error")

    -- A root outside any git repository. The fixture root is inside this very
    -- checkout, so the upward `.git` search would always succeed here -- the
    -- search itself is what gets replaced, not the repository.
    said = {}
    local real_find = vim.fs.find
    vim.fs.find = function()
      return {}
    end
    usercmds.toggle_track("renamed")
    vim.fs.find = real_find
    H.contains(last(), "not inside a git repo", "a root outside git explains why it cannot work")

    -- The git calls themselves. Both are captured; neither runs. The upward
    -- `.git` search is answered here too: a copy of this repository without
    -- its `.git` (a scratch checkout, an exported tree) must not turn every
    -- case below into "not inside a git repo".
    vim.fs.find = function()
      return { root .. "/.git" }
    end
    local calls = {}
    local real_system = vim.system
    local ls_stdout = "H TESTS/session.vim"
    local exit_code = 0
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(cmd, opts, on_exit)
      calls[#calls + 1] = { cmd = cmd, cwd = opts and opts.cwd }
      if vim.tbl_contains(cmd, "ls-files") then
        on_exit({ code = 0, stdout = ls_stdout })
      else
        on_exit({ code = exit_code, stdout = "" })
      end
      return { wait = function() end }
    end

    said = {}
    usercmds.toggle_track("renamed")
    H.ok(wait_for_messages(1), "the git result is reported")
    H.eq(#calls, 2, "two git calls: one to read the flag, one to set it")
    H.contains(table.concat(calls[1].cmd, " "), "ls-files", "the first reads the current state")
    H.contains(
      table.concat(calls[2].cmd, " "),
      "--skip-worktree",
      "an untracked-flag file gets set"
    )
    H.contains(last(), "marked as skip-worktree", "and that is what is reported")

    -- `S` in `git ls-files -v` output means skip-worktree is already set, so
    -- the toggle goes the other way.
    calls, said, ls_stdout = {}, {}, "S TESTS/session.vim"
    usercmds.toggle_track("renamed")
    H.ok(wait_for_messages(1), "the second git result is reported")
    H.contains(
      table.concat(calls[2].cmd, " "),
      "--no-skip-worktree",
      "an already-skipped file gets un-skipped"
    )
    H.contains(last(), "is now tracked in git", "and that is what is reported")

    -- A failing git call is reported as such rather than silently ignored.
    calls, said, exit_code = {}, {}, 1
    usercmds.toggle_track("renamed")
    H.ok(wait_for_messages(1), "a failure is reported too")
    H.contains(last(), "error: git command failed", "as an error")
    exit_code = 0

    -- A root that is a link into a repository (dotfiles): the search starts at the real folder, and git
    -- gets the real path (it refuses one that enters its work tree through a link).
    local cfg = require("sessions.config").cfg
    local plain_root, link = cfg.root, vim.fn.tempname()
    if vim.uv.fs_symlink(vim.uv.fs_realpath(plain_root), link, { dir = true }) then
      local answer_find, searched = vim.fs.find, nil
      vim.fs.find = function(names, opts)
        searched = opts.path
        return answer_find(names, opts)
      end
      calls, said = {}, {}
      cfg.root = link
      usercmds.toggle_track("renamed")
      cfg.root = plain_root
      vim.fs.find = answer_find
      H.ok(wait_for_messages(1), "a linked root reports as well")
      vim.uv.fs_unlink(link)
      local real = vim.uv.fs_realpath(plain_root)
      H.eq(searched, real, "a linked root is searched from its target")
      H.eq(calls[2].cmd[#calls[2].cmd], real .. "/renamed.vim", "git gets the real path")
    end

    -- No name: the active session, else default_name.
    calls, said = {}, {}
    usercmds.toggle_track(nil)
    H.ok(wait_for_messages(1), "a nameless toggle reports as well")
    H.contains(
      table.concat(calls[1].cmd, " "),
      "renamed.vim",
      "toggle-track with no argument uses the active session"
    )

    -- Neovim < 0.10 has no vim.system: the blocking fallback runs instead.
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = nil
    local argv = {}
    local restore_argv = H.stub("lib.nvim.cross.run_argv", {
      run_blocking_captured = function(args)
        argv[#argv + 1] = args
        return true, "S TESTS/session.vim"
      end,
      run_blocking = function(args)
        argv[#argv + 1] = args
        return true
      end,
    })
    said = {}
    usercmds.toggle_track("renamed")
    H.eq(#argv, 2, "the fallback makes the same two calls")
    H.contains(table.concat(argv[1], " "), "ls-files", "reading the flag first")
    H.contains(table.concat(argv[2], " "), "--no-skip-worktree", "then toggling it")
    H.contains(last(), "is now tracked in git", "reporting synchronously")
    restore_argv()

    -- Without vim.system *and* without lib.nvim's runner there is nothing left
    -- to run git with, and saying so beats doing nothing.
    local no_argv = H.stub("lib.nvim.cross.run_argv", false)
    said = {}
    usercmds.toggle_track("renamed")
    H.contains(last(), "vim.system() unavailable", "the last-resort case explains itself")
    no_argv()

    vim.system = real_system
    vim.fs.find = real_find
  end

  -- -------------------------------------------------------------- notify_title

  do
    -- The shared `said` recorder above never captures `opts` (its `create`
    -- stub ignores everything but `msg` -- see the H.stub call at the top
    -- of this file), so exercise the title enrichment with a dedicated
    -- recorder instead. `M.toggle_track` on a name with no session file is
    -- the cheapest route into `n()`: it reports through `n().error(...)`
    -- before touching git or the filesystem beyond one readable-file check.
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
    config.setup({ root = root, branch_aware = false, project_aware = false })
    local fresh1 = H.fresh("sessions.bindings.usercmds")
    fresh1.toggle_track("no-such-session")
    H.eq(#seen, 1, "one notification")
    H.eq(seen[1].prefix, "[sessions]", "the prefix is unchanged")
    H.eq(seen[1].opts and seen[1].opts.title, "Sessions", "and a title is attached")
    restore1()
    package.loaded["sessions.bindings.usercmds"] = nil

    -- notify_title = false: no opts at all, calling exactly as before.
    seen = {}
    local restore2 = stub_notify()
    config.setup({ root = root, branch_aware = false, project_aware = false, notify_title = false })
    local fresh2 = H.fresh("sessions.bindings.usercmds")
    fresh2.toggle_track("no-such-session")
    H.eq(#seen, 1, "one notification")
    H.eq(seen[1].prefix, "[sessions]", "same prefix")
    H.falsy(seen[1].opts, "notify_title = false attaches no opts at all")
    restore2()
    package.loaded["sessions.bindings.usercmds"] = nil
  end

  -- ---------------------------------------------------- chip active: notify skipped

  do
    -- While the chip is actually mounted, save/load's own "saved:"/"loaded:"
    -- notify is skipped entirely -- only one session-status indicator at a
    -- time (the chip already shows/pulses the same information).
    local mounted_opts, refreshed, pulsed = nil, {}, {}
    local restore_kit = H.stub("ui.kit", {
      chip = {
        mount = function(opts)
          mounted_opts = opts
        end,
        refresh = function(id)
          refreshed[#refreshed + 1] = id
        end,
        pulse = function(_id, opts)
          pulsed[#pulsed + 1] = opts
        end,
      },
    })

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

    config.setup({
      root = root,
      branch_aware = false,
      project_aware = false,
      -- pulse defaults to false since 2026-09-29 -- explicit here because
      -- this block specifically tests that save/load DOES pulse the chip.
      chip = { enable = true, pulse = true },
    })
    package.loaded["sessions.chip"] = nil
    local chip = require("sessions.chip")
    chip.ensure_mounted()
    H.ok(chip.is_active(), "chip actually mounted with ui.kit stubbed")
    H.ok(mounted_opts ~= nil and mounted_opts.id == "sessions", "kit.chip.mount was called")

    local fresh3 = H.fresh("sessions.bindings.usercmds")
    fresh3.enable()
    vim.cmd("Session save chiptest")
    H.eq(#seen, 0, "no notify at all -- the chip already shows/pulses this")
    H.ok(#refreshed > 0, "but the chip WAS refreshed")
    H.ok(#pulsed > 0, "and pulsed")

    seen, refreshed, pulsed = {}, {}, {}
    vim.cmd("Session load chiptest")
    H.eq(#seen, 0, "load is likewise silent while the chip is active")
    H.ok(#refreshed > 0 and #pulsed > 0, "and still refreshed/pulsed")

    core.delete("chiptest")
    restore3()
    restore_kit()
    package.loaded["sessions.bindings.usercmds"] = nil
    package.loaded["sessions.chip"] = nil
  end

  -- Leave nothing behind ------------------------------------------------------
  config.setup({
    root = root,
    branch_aware = false,
    project_aware = false,
    metadata = true,
    restore_buffer_order = false,
  })
  for _, p in ipairs(core.list()) do
    core.delete(vim.fn.fnamemodify(p, ":t:r"))
  end
  H.falsy(core.current(), "no session stays active")

  restore_notify()
  -- Drop the module so a later spec re-requires it with the real notifier.
  package.loaded["sessions.bindings.usercmds"] = nil
  config.setup({})
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
