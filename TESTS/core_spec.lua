-- Test code: a fixture read or a metadata sidecar coming back nil here must
-- crash and name itself rather than be guarded away.
---@diagnostic disable: need-check-nil
-- TESTS/core_spec.lua — sessions.core: the whole save/load/list/delete/rename
-- surface, plus the two resolution rules everything else depends on.
--
-- Real sessions on disk, written by Neovim's own `:mksession` into a fixture
-- root and sourced back. The one thing that is stubbed is `sessions.git`:
-- core only requires it when `branch_aware`/`project_aware` ask it to, and
-- what a *checkout* happens to be called or be branched on is not what these
-- assertions are about (git_spec.lua covers the real resolution).

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local api = vim.api

  local dir, cleanup = H.fixture("core")
  local root = dir .. "/sroot"
  local saved_sessionoptions = vim.o.sessionoptions

  -- Start from no buffers: `:mksession` records whatever is open, and an
  -- earlier spec's fixture files (already deleted by its cleanup) would be
  -- written into every session this spec saves and then complained about
  -- ("E211: File … no longer available") on every load.
  vim.cmd("silent! %bwipeout!")

  ---Configure sessions with a fixture root and everything optional off,
  ---then apply `extra` on top.
  ---@param extra table|nil
  ---@return Sessions.Config
  local function setup(extra)
    config.setup(vim.tbl_deep_extend("force", {
      root = root,
      branch_aware = false,
      project_aware = false,
      metadata = false,
      restore_buffer_order = false,
      autosave = false,
    }, extra or {}))
    return config.get()
  end

  ---@param name string
  ---@return string
  local function session_file(name)
    return config.get().root .. "/" .. name .. ".vim"
  end

  -- ------------------------------------------------------------ list, empty

  setup()
  H.eq(#core.list(), 0, "a root that does not exist yet lists no sessions")
  H.eq(#core.list_tabs(), 0, "and no tab sessions either")
  H.falsy(core.metadata("nothing"), "metadata for a session that was never saved is nothing")

  -- ------------------------------------------------------- save, the basics

  local ok, path = core.save("alpha")
  H.ok(ok, "save reports success")
  H.eq(path, session_file("alpha"), "returning the file it wrote")
  H.eq(vim.fn.filereadable(path), 1, "which exists")
  H.contains(H.read(path), "let SessionLoad = 1", "and is a Vim session file")
  H.eq(core.current(), "alpha", "the saved session becomes the current one")

  -- A save is as much "resume this next" as an explicit load: without it the
  -- very first save in a project could not be found again by a bare
  -- `:Session load`, which would fall back to another project's pointer.
  H.eq(
    require("sessions.state").read(config.get()).last_loaded,
    "alpha",
    "and is remembered as the last-loaded session"
  )

  -- dirty tracking ------------------------------------------------------------
  H.falsy(core.dirty(), "a freshly saved session is not dirty")
  core.mark_dirty()
  H.ok(core.dirty(), "a structural change marks it dirty")
  core.save("alpha")
  H.falsy(core.dirty(), "and saving clears that again")

  -- metadata = false means no sidecar at all, not an empty one.
  H.eq(vim.fn.filereadable(config.get().root .. "/.alpha.json"), 0, "metadata = false writes none")
  H.falsy(core.metadata("alpha"), "so there is nothing to read back")

  -- ------------------------------------------- bare save prefers the current

  do
    local git_stub = H.stub("sessions.git", {
      resolve_name = function()
        return "autoname"
      end,
    })
    setup({ branch_aware = true })

    H.ok(core.save("first"))
    H.eq(core.current(), "first", "an explicit name becomes current")

    H.ok(core.save("second"))
    H.eq(core.current(), "second", "saving under a second explicit name moves current to it")

    -- Regression: a bare `:Session save` (no name) used to always re-derive
    -- from project/branch, ignoring which session was actually loaded/saved
    -- last -- so saving "second" on top of "first" and then running a bare
    -- save silently overwrote "first" again instead of updating "second".
    local bare_ok, bare_path = core.save(nil)
    H.ok(bare_ok, "a bare save still succeeds")
    H.eq(bare_path, session_file("second"), "...and targets the currently active session")
    H.eq(core.current(), "second", "not the project/branch auto-resolved name")
    H.eq(
      vim.fn.filereadable(session_file("autoname")),
      0,
      "the auto-resolved name is never created by a bare save while a session is current"
    )

    core.delete("first")
    core.delete("second")
    git_stub()
    setup()
  end

  -- ------------------------------------- forget_current_on_dir_change (:cd)

  do
    -- Regression, found live (adversarial review, high severity): preferring
    -- `_current` on a bare save is only correct while it still reflects
    -- what the user is actually in. Without this reset, saving in project A
    -- (_current = "projA"), then `:cd`-ing to an unrelated project B
    -- without ever loading/saving a session there, and then running a bare
    -- `:Session save` in B, silently overwrote root/projA.vim with B's
    -- layout -- `_current` stayed "projA" forever, since nothing but an
    -- explicit save/load/delete/rename ever touched it before this.
    -- bindings.autocmds wires this to the real `DirChanged` event; this
    -- exercises the underlying function directly, the same split core_spec
    -- already keeps between "the logic" (here) and "the wiring"
    -- (autocmds_spec.lua).
    local git_stub = H.stub("sessions.git", {
      resolve_name = function()
        return "autoname"
      end,
    })
    setup({ branch_aware = true })

    H.ok(core.save("projA"))
    H.eq(core.current(), "projA", "current after an explicit save")

    core.forget_current_on_dir_change()
    H.falsy(core.current(), "cleared by the :cd hook")

    local bare_ok, bare_path = core.save(nil)
    H.ok(bare_ok, "a bare save after :cd still succeeds")
    H.eq(
      bare_path,
      session_file("autoname"),
      "...and re-derives from project/branch, not the stale projA"
    )
    H.eq(core.current(), "autoname", "current now tracks the freshly-derived name")

    core.delete("projA")
    core.delete("autoname")
    git_stub()
    setup()
  end

  -- ------------------------------- save_tab does not prefer _current either

  do
    -- Regression, found live (adversarial review, medium severity):
    -- save_tab(nil) routes through the same shared resolve() helper as
    -- save(nil) -- the _current-preferring fix for the latter silently
    -- changed the former's auto-naming too, even though save_tab's own doc
    -- comment says it "does not touch _current/_dirty/metadata" (about not
    -- MUTATING those, but resolve() reading _current is a different thing
    -- entirely, and nothing here was checking that). A full session loaded
    -- (_current set) must not redirect a bare `:Session save-tab` onto the
    -- full session's own name -- tab snapshots are their own namespace.
    local git_stub = H.stub("sessions.git", {
      resolve_name = function()
        return "autotab"
      end,
    })
    setup({ branch_aware = true })

    H.ok(core.save("fullsession"))
    H.eq(core.current(), "fullsession", "a full session is current")

    local tab_ok, tab_path = core.save_tab(nil)
    H.ok(tab_ok, "a bare save-tab still succeeds")
    H.eq(
      tab_path,
      config.get().root .. "/.tabs/autotab.vim",
      "...and still auto-resolves from project/branch, not the current full session's name"
    )
    H.eq(core.current(), "fullsession", "save_tab never touches _current")

    core.delete("fullsession")
    -- No M.delete_tab() exists; remove the tab snapshot file directly --
    -- left behind otherwise, which throws off the exact list_tabs() counts
    -- the "t1"/"sibling-check" tab tests further down assert.
    os.remove(tab_path)
    git_stub()
    setup()
  end

  -- ---------------------------------------------------------------- metadata

  do
    local git_stub = H.stub("sessions.git", {
      resolve_name = function()
        return "autoname"
      end,
      current_branch = function()
        return "meta-branch"
      end,
    })
    setup({ metadata = true, branch_aware = true })

    H.ok(core.save("beta"))
    local meta = core.metadata("beta")
    H.ok(meta, "metadata = true writes a sidecar")
    H.eq(meta.branch, "meta-branch", "carrying the branch it was saved on")
    H.eq(meta.cwd, vim.fn.getcwd(), "and the cwd")
    H.ok(meta.saved_at:match("^%d%d%d%d%-%d%d%-%d%dT"), "and an ISO-8601 timestamp")
    H.eq(type(meta.buffers), "table", "and the list of open buffers")

    git_stub()
    setup()
  end

  -- ------------------------------------------------- a sidecar that cannot be written

  -- A sidecar whose write fails (on Windows: a path of 260 characters or more
  -- without long-path support) used to be dropped without a word: the save
  -- reported success and the metadata / buffer order were simply gone. The
  -- failure is provoked portably here by a directory sitting where the
  -- writer's temporary file has to go.
  do
    local said = {} ---@type string[]
    local restore_notify = H.stub("lib.nvim.notify", {
      create = function(prefix)
        local rec = {}
        for _, level in ipairs({ "info", "warn", "error" }) do
          rec[level] = function(msg)
            said[#said + 1] = level .. ": " .. prefix .. " " .. tostring(msg)
          end
        end
        return rec
      end,
    })
    setup({ metadata = true, restore_buffer_order = true })
    local file = dir .. "/blocked.lua"
    vim.fn.writefile({ "-- blocked" }, file)
    vim.cmd.edit(vim.fn.fnameescape(file))
    vim.t.bufs = { api.nvim_get_current_buf() }

    -- An earlier, working save leaves both sidecars behind ...
    H.ok(core.save("blocked"), "the first save writes normally")
    H.eq(vim.fn.filereadable(root .. "/.blocked.json"), 1, "with its metadata sidecar")
    H.eq(vim.fn.filereadable(root .. "/.blocked.bufs.json"), 1, "and its buffer-order sidecar")
    said = {}

    local restore_json = H.fail_json_writes({ ".blocked.json", ".blocked.bufs.json" })
    local saved = core.save("blocked")
    restore_json()
    local all = table.concat(said, "\n")
    H.ok(saved, "the session file itself is written, so the save still succeeds")
    H.contains(
      all,
      "warn: [sessions] could not write the metadata sidecar",
      "the lost metadata is reported"
    )
    H.contains(all, ".blocked.json", "naming the sidecar")
    H.contains(all, "could not write the buffer-order sidecar", "and so is the lost buffer order")
    H.contains(all, ".blocked.bufs.json", "naming that sidecar too")
    -- ... and the failed save must not leave them to be applied to the new
    -- session file on the next load.
    H.eq(vim.fn.filereadable(root .. "/.blocked.json"), 0, "the stale metadata sidecar is gone")
    H.falsy(core.metadata("blocked"), "so no previous saved_at / buffers are reported")
    H.eq(
      vim.fn.filereadable(root .. "/.blocked.bufs.json"),
      0,
      "the stale buffer-order sidecar is gone"
    )

    vim.t.bufs = nil
    restore_notify()
    core.delete("blocked")
    vim.cmd("silent! %bwipeout!")
    os.remove(file)
    setup()
  end

  -- The Windows MAX_PATH hint has to measure the writer's temporary file
  -- (lib.nvim.fs.json `tmp_path`: `<stem>.<pid>-<n>-<hrtime><ext>.tmp`), the
  -- path that actually fails: a sidecar of 245 characters is fine on its own,
  -- and so would be `<sidecar>.tmp` (249), but the unique temporary name is
  -- 260 or longer. The writer is stubbed with such a path, and `has("win32")`
  -- is forced so the branch runs everywhere.
  do
    local said = {} ---@type string[]
    local restore_notify = H.stub("lib.nvim.notify", {
      create = function(prefix)
        local rec = {}
        for _, level in ipairs({ "info", "warn", "error" }) do
          rec[level] = function(msg)
            said[#said + 1] = level .. ": " .. prefix .. " " .. tostring(msg)
          end
        end
        return rec
      end,
    })
    local drive = vim.fn.has("win32") == 1 and "C:/" or "/"
    local long = drive .. string.rep("x", 245 - #drive - #".json") .. ".json"
    H.eq(#vim.fn.fnamemodify(long, ":p"), 245, "the fake sidecar path is 245 characters")
    H.ok(
      #require("lib.nvim.fs.json").tmp_path(long) >= 260,
      "its unique temporary file's path reaches MAX_PATH"
    )
    local restore_meta = H.stub("sessions.meta", {
      make_room = function() end,
      write = function()
        return false, long .. ": rename failed"
      end,
    })
    local real_has = vim.fn.has
    vim.fn.has = function(feature)
      if feature == "win32" then
        return 1
      end
      return real_has(feature)
    end
    setup({ metadata = true })

    local hint_ok, hint_err = pcall(core.save, "hint")
    vim.fn.has = real_has
    restore_meta()
    restore_notify()
    H.ok(hint_ok, "save does not raise: " .. tostring(hint_err))
    local all = table.concat(said, "\n")
    H.contains(all, "could not write the metadata sidecar", "the lost metadata is reported")
    local reported = tonumber(all:match("its temporary file's path is (%d+) characters long"))
    H.ok(
      reported and reported >= 260,
      "with the length of the unique temporary file's path: " .. tostring(reported)
    )
    H.contains(all, "choose a shorter `root`", "and the hint to shorten root")

    core.delete("hint")
    setup()
  end

  -- A lib.nvim checkout from before `tmp_path` existed writes through the
  -- fixed `<sidecar>.tmp`. The hint must measure that instead of raising
  -- inside the save: a failed metadata write would otherwise abort the rest
  -- of the save (the other sidecars, `hooks.on_save`, SessionsSavePost).
  do
    local said = {} ---@type string[]
    local restore_notify = H.stub("lib.nvim.notify", {
      create = function(prefix)
        local rec = {}
        for _, level in ipairs({ "info", "warn", "error" }) do
          rec[level] = function(msg)
            said[#said + 1] = level .. ": " .. prefix .. " " .. tostring(msg)
          end
        end
        return rec
      end,
    })
    local real_json = require("lib.nvim.fs.json")
    local restore_json =
      H.stub("lib.nvim.fs.json", { read = real_json.read, write = real_json.write })
    local drive = vim.fn.has("win32") == 1 and "C:/" or "/"
    local long = drive .. string.rep("x", 256 - #drive - #".json") .. ".json"
    H.eq(#vim.fn.fnamemodify(long, ":p"), 256, "the fake sidecar path is 256 characters")
    local restore_meta = H.stub("sessions.meta", {
      make_room = function() end,
      write = function()
        return false, long .. ": rename failed"
      end,
    })
    local real_has = vim.fn.has
    vim.fn.has = function(feature)
      if feature == "win32" then
        return 1
      end
      return real_has(feature)
    end
    setup({ metadata = true })

    local old_ok, old_err = pcall(core.save, "oldlib")
    vim.fn.has = real_has
    restore_meta()
    restore_json()
    restore_notify()
    H.ok(old_ok, "save does not raise with an older lib.nvim: " .. tostring(old_err))
    local all = table.concat(said, "\n")
    H.contains(all, "could not write the metadata sidecar", "the lost metadata is reported")
    H.contains(all, "is 260 characters long", "measured as the fixed `<sidecar>.tmp`")

    core.delete("oldlib")
    setup()
  end

  -- ------------------------------------------------------------------- list

  H.ok(core.save("gamma"))
  local listed = core.list()
  H.eq(#listed, 3, "every saved session is listed")
  local names = vim.tbl_map(function(p)
    return vim.fn.fnamemodify(p, ":t:r")
  end, listed)
  H.eq(table.concat(names, ","), "alpha,beta,gamma", "sorted, and by name")
  -- The sidecars live in the same directory on purpose (hidden, dot-prefixed);
  -- listing must not mistake one for a session.
  H.excludes(table.concat(listed, "|"), ".beta.json", "sidecars are not sessions")
  H.excludes(table.concat(listed, "|"), ".state.json", "and neither is the state file")

  -- ------------------------------------------------------- blacklisted buffers

  do
    local junk_dir = dir .. "/junkdir"
    vim.fn.mkdir(junk_dir, "p")
    local junk_file = junk_dir .. "/secret.lua"
    vim.fn.writefile({ "-- junk" }, junk_file)
    local commit_file = dir .. "/COMMIT_EDITMSG"
    vim.fn.writefile({ "wip" }, commit_file)

    setup({
      blacklist = {
        buftypes = { "nofile" },
        filetypes = { "gitcommit" },
        -- Both separators: the prefix compare only ever matches the exact
        -- spelling a buffer name carries, and which one that is depends on
        -- how the buffer was opened (see config_spec.lua's %TEMP% block).
        paths = { junk_dir, (junk_dir:gsub("/", "\\")) },
      },
    })

    ---`bufadd` creates an *unlisted* buffer, and `:mksession` records only
    ---listed ones -- without this the "it is not in the file" assertions
    ---below would hold for the wrong reason.
    ---@param p string
    ---@return integer
    local function listed_buf(p)
      local b = vim.fn.bufadd(p)
      vim.fn.bufload(b)
      vim.bo[b].buflisted = true
      return b
    end

    local by_path = listed_buf(junk_file)
    local by_ft = listed_buf(commit_file)
    vim.bo[by_ft].filetype = "gitcommit"
    local by_buftype = api.nvim_create_buf(true, false)
    vim.fn.bufload(by_buftype)
    vim.bo[by_buftype].buftype = "nofile"

    local keeper = dir .. "/keepme.lua"
    vim.fn.writefile({ "-- keep" }, keeper)
    local kept = listed_buf(keeper)

    H.ok(core.save("clean"))

    H.falsy(api.nvim_buf_is_valid(by_path), "a buffer under a blacklisted path is wiped")
    H.falsy(api.nvim_buf_is_valid(by_ft), "and one with a blacklisted filetype")
    H.falsy(api.nvim_buf_is_valid(by_buftype), "and one with a blacklisted buftype")
    H.ok(api.nvim_buf_is_valid(kept), "an ordinary buffer is left alone")

    local content = H.read(session_file("clean"))
    H.excludes(content, "secret.lua", "the blacklisted path never reaches the session file")
    H.excludes(content, "COMMIT_EDITMSG", "nor the commit message buffer")
    H.contains(content, "keepme.lua", "while the ordinary buffer is recorded")

    core.delete("clean")
    api.nvim_buf_delete(kept, { force = true })
    setup()
  end

  -- ------------------------------------- blacklisted buffer, visible window (UI-55)

  do
    -- A visible window showing a blacklisted buffer (e.g. a sidebar) must be
    -- closed *before* the force-delete, not left open on some other real
    -- buffer that happened to be listed -- which used to read back as the
    -- sidebar's split silently duplicating whatever the user was editing.
    setup({ blacklist = { buftypes = { "nofile" } } })

    local keeper = dir .. "/visible-keep.lua"
    vim.fn.writefile({ "-- keep" }, keeper)
    local kept_buf = vim.fn.bufadd(keeper)
    vim.fn.bufload(kept_buf)
    vim.bo[kept_buf].buflisted = true
    api.nvim_set_current_buf(kept_buf)

    vim.cmd("vsplit")
    local sidebar_win = api.nvim_get_current_win()
    local sidebar_buf = api.nvim_create_buf(false, true)
    vim.bo[sidebar_buf].buftype = "nofile"
    api.nvim_win_set_buf(sidebar_win, sidebar_buf)

    local wins_before = #api.nvim_list_wins()
    H.ok(core.save("visible"))

    H.eq(#api.nvim_list_wins(), wins_before - 1, "the sidebar window is closed, not duplicated")
    H.falsy(api.nvim_buf_is_valid(sidebar_buf), "the blacklisted buffer is still wiped")
    H.falsy(api.nvim_win_is_valid(sidebar_win), "and the window is gone")

    core.delete("visible")
    api.nvim_buf_delete(kept_buf, { force = true })
    setup()
  end

  -- ---------------------- blacklisted buffer, last window in its tab (UI-55)

  do
    -- A blacklisted buffer filling the *only* window in a tab can't have
    -- that window closed (E444, or it would take the tab down with it), so
    -- it falls back to the previous behaviour: redirect onto another real,
    -- listed buffer instead of Neovim's own scratch substitution.
    setup({ blacklist = { buftypes = { "nofile" } } })

    local keeper = dir .. "/lastwin-keep.lua"
    vim.fn.writefile({ "-- keep" }, keeper)
    local kept_buf = vim.fn.bufadd(keeper)
    vim.fn.bufload(kept_buf)
    vim.bo[kept_buf].buflisted = true
    api.nvim_set_current_buf(kept_buf)

    vim.cmd("tabnew")
    local lone_win = api.nvim_get_current_win()
    local lone_buf = api.nvim_create_buf(false, true)
    vim.bo[lone_buf].buftype = "nofile"
    api.nvim_win_set_buf(lone_win, lone_buf)

    H.ok(core.save("lastwin"))

    H.falsy(api.nvim_buf_is_valid(lone_buf), "the blacklisted buffer is still wiped")
    H.ok(api.nvim_win_is_valid(lone_win), "the tab's only window survives")
    H.eq(
      api.nvim_win_get_buf(lone_win),
      kept_buf,
      "redirected to another real buffer since the window itself could not close"
    )

    core.delete("lastwin")
    vim.cmd("tabclose")
    api.nvim_buf_delete(kept_buf, { force = true })
    setup()
  end

  -- -------- the same, in a window pinned to its buffer (`winfixbuf`: a file tree)

  if vim.fn.exists("+winfixbuf") == 1 then
    -- A file tree pins its window to its buffer. When that window is the only one left in the tab
    -- it becomes an ordinary window on another buffer, and the pin must go with the tree buffer:
    -- a window that kept it refuses every `:edit` (E1513), and `nvim_win_set_buf` refuses the
    -- redirect itself.
    setup({ blacklist = { buftypes = { "nofile" } } })

    local keeper = dir .. "/fixbuf-keep.lua"
    vim.fn.writefile({ "-- keep" }, keeper)
    local kept_buf = vim.fn.bufadd(keeper)
    vim.fn.bufload(kept_buf)
    vim.bo[kept_buf].buflisted = true
    api.nvim_set_current_buf(kept_buf)

    vim.cmd("tabnew")
    local lone_win = api.nvim_get_current_win()
    local lone_buf = api.nvim_create_buf(false, true)
    vim.bo[lone_buf].buftype = "nofile"
    api.nvim_win_set_buf(lone_win, lone_buf)
    vim.wo[lone_win].winfixbuf = true

    H.ok(core.save("fixbuf"))

    H.falsy(api.nvim_buf_is_valid(lone_buf), "the pinned buffer is wiped")
    H.ok(api.nvim_win_is_valid(lone_win), "the tab's only window survives")
    H.eq(api.nvim_win_get_buf(lone_win), kept_buf, "redirected to another real buffer")
    H.eq(vim.wo[lone_win].winfixbuf, false, "and no longer pinned to a buffer")

    core.delete("fixbuf")
    vim.cmd("tabclose")
    api.nvim_buf_delete(kept_buf, { force = true })
    setup()
  end

  -- ------ blacklisted buffer, last window in its tab, no alternate anywhere

  do
    -- Same shape as the case above, but with no other real, named buffer
    -- open anywhere in the editor. switch_windows_off must hand the window
    -- a fresh blank buffer itself rather than leave the substitution to the
    -- caller's nvim_buf_delete: deleting a buffer out from under its last
    -- window, with no alternate, closes that window whenever any other
    -- window exists anywhere else in the editor -- silently taking the
    -- whole tabpage down with it, exactly what the "last window in its
    -- tab" guard above exists to prevent.
    setup({ blacklist = { buftypes = { "nofile" } } })
    vim.cmd("silent! %bwipeout!")

    -- A second tab elsewhere, so the lone window below is not literally the
    -- editor's last window (that's the E444 case, not this one).
    vim.cmd("tabnew")

    vim.cmd("tabnew")
    local tabs_before = #api.nvim_list_tabpages()
    local lone_win = api.nvim_get_current_win()
    local lone_buf = api.nvim_create_buf(false, true)
    vim.bo[lone_buf].buftype = "nofile"
    api.nvim_win_set_buf(lone_win, lone_buf)

    H.ok(core.save("no-alt"))

    H.falsy(api.nvim_buf_is_valid(lone_buf), "the blacklisted buffer is still wiped")
    H.eq(#api.nvim_list_tabpages(), tabs_before, "the tab is not silently closed")
    H.ok(api.nvim_win_is_valid(lone_win), "the tab's only window survives")
    H.ok(
      api.nvim_win_get_buf(lone_win) ~= lone_buf,
      "showing something other than the wiped buffer"
    )

    core.delete("no-alt")
    vim.cmd("tabclose") -- the lone tab
    vim.cmd("tabclose") -- the extra tab
    setup()
  end

  -- An unlisted scratch buffer in a *floating* window (a toast, a HUD, a
  -- popup) never reaches the session file, so the save leaves it -- and
  -- its float -- alone instead of wiping it and moving the float onto a
  -- file.
  do
    setup({ blacklist = { buftypes = { "nofile" } } })
    local keeper = dir .. "/keeper2.lua"
    vim.fn.writefile({ "-- keep" }, keeper)
    local kept_buf = vim.fn.bufadd(keeper)
    vim.fn.bufload(kept_buf)
    vim.bo[kept_buf].buflisted = true
    api.nvim_set_current_buf(kept_buf)

    local hud_buf = api.nvim_create_buf(false, true)
    vim.bo[hud_buf].buftype = "nofile"
    local hud_win = api.nvim_open_win(hud_buf, false, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 10,
      height = 1,
      style = "minimal",
    })

    H.ok(core.save("floating"))

    H.ok(api.nvim_buf_is_valid(hud_buf), "the unlisted scratch buffer is left alone")
    H.ok(api.nvim_win_is_valid(hud_win), "its float stays open")
    H.eq(api.nvim_win_get_buf(hud_win), hud_buf, "and still shows that buffer, not a file")
    H.eq(api.nvim_win_get_buf(0), kept_buf, "the real window is untouched")

    api.nvim_win_close(hud_win, true)
    core.delete("floating")
    api.nvim_buf_delete(kept_buf, { force = true })
    setup()
  end

  -- A listed but *unloaded* buffer (what a session load leaves behind for
  -- every `badd`, or a plain `:badd`) is still written by `:mksession`; a
  -- blacklisted path must be wiped whether the buffer was ever loaded.
  do
    local junk_dir = dir .. "/junkdir-unloaded"
    vim.fn.mkdir(junk_dir, "p")
    local junk_file = junk_dir .. "/stale.lua"
    vim.fn.writefile({ "-- junk" }, junk_file)
    setup({ blacklist = { paths = { junk_dir, (junk_dir:gsub("/", "\\")) } } })

    local stale = vim.fn.bufadd(junk_file)
    vim.bo[stale].buflisted = true
    H.falsy(api.nvim_buf_is_loaded(stale), "precondition: listed, never loaded")

    H.ok(core.save("unloaded"))

    H.falsy(
      api.nvim_buf_is_valid(stale),
      "an unloaded listed buffer under a blacklisted path is wiped"
    )
    H.excludes(H.read(session_file("unloaded")), "stale.lua", "and never reaches the session file")

    core.delete("unloaded")
    setup()
  end

  -- The same for a filetype rule. An unloaded buffer has no filetype yet
  -- (detection runs on load), so `bo.filetype` alone would let a `badd`
  -- entry for a blacklisted filetype through on every save; the filetype is
  -- inferred from the file name instead.
  do
    local msg_dir = dir .. "/ftdir-unloaded/.git"
    vim.fn.mkdir(msg_dir, "p")
    local msg_file = msg_dir .. "/COMMIT_EDITMSG"
    vim.fn.writefile({ "wip" }, msg_file)
    setup({ blacklist = { filetypes = { "gitcommit" } } })

    local stale = vim.fn.bufadd(msg_file)
    vim.bo[stale].buflisted = true
    H.falsy(api.nvim_buf_is_loaded(stale), "precondition: listed, never loaded")
    H.eq(vim.bo[stale].filetype, "", "precondition: no filetype until loaded")

    H.ok(core.save("unloaded-ft"))

    H.falsy(
      api.nvim_buf_is_valid(stale),
      "an unloaded listed buffer whose name resolves to a blacklisted filetype is wiped"
    )
    H.excludes(
      H.read(session_file("unloaded-ft")),
      "COMMIT_EDITMSG",
      "and never reaches the session file"
    )

    core.delete("unloaded-ft")
    setup()
  end

  -- --------------------------------------------------------- resolution order

  do
    -- Two candidates for a bare `:Session load`: the name this project/branch
    -- resolves to right now, and the globally remembered last-loaded one. The
    -- auto-resolved one must win -- `.state.json` is shared by every project,
    -- so preferring it meant opening project B could silently restore
    -- project A's session.
    local git_stub = H.stub("sessions.git", {
      resolve_name = function()
        return "autoname"
      end,
      current_branch = function()
        return nil
      end,
    })
    setup({ branch_aware = true, project_aware = true })

    require("sessions.state").set_last_loaded(config.get(), "gamma")

    local peeked, exists = core.peek()
    H.eq(peeked.name, "gamma", "with no auto-resolved session saved, the remembered one is used")
    H.ok(exists, "and it exists")

    H.ok(core.save("autoname"), "now save the project's own session")
    require("sessions.state").set_last_loaded(config.get(), "gamma")
    peeked, exists = core.peek()
    H.eq(peeked.name, "autoname", "the project's own session wins over the global pointer")
    H.ok(exists)

    -- Neither candidate available: default_name, which may well not exist yet.
    vim.fn.delete(session_file("autoname"))
    require("sessions.state").set_last_loaded(config.get(), "vanished")
    peeked, exists = core.peek()
    H.eq(peeked.name, config.get().default_name, "with neither, default_name is the target")
    H.falsy(exists, "and peek reports that there is nothing there")

    -- An auto-resolver that just gives back default_name is not a candidate:
    -- it carries no project information, so the remembered pointer is better.
    git_stub()
    local default_stub = H.stub("sessions.git", {
      resolve_name = function()
        return config.get().default_name
      end,
      current_branch = function()
        return nil
      end,
    })
    require("sessions.state").set_last_loaded(config.get(), "gamma")
    peeked = core.peek()
    H.eq(peeked.name, "gamma", "an auto-resolved default_name does not outrank the pointer")
    default_stub()

    setup()
  end

  -- --------------------------------------------------------- stale buffers

  do
    -- Save time: a buffer whose backing file was deleted (or moved) before
    -- the save must never be written into the session file at all.
    local vanishing = dir .. "/vanishing.lua"
    vim.fn.writefile({ "-- gone soon" }, vanishing)
    local vbuf = vim.fn.bufadd(vanishing)
    vim.fn.bufload(vbuf)
    vim.bo[vbuf].buflisted = true
    vim.fn.delete(vanishing)

    setup()
    local save_ok, _, save_stale = core.save("stale-on-save")
    H.ok(save_ok, "save still succeeds")
    H.eq(#save_stale, 1, "the buffer whose file is gone is reported")
    H.eq(save_stale[1], vanishing, "naming it")
    H.falsy(api.nvim_buf_is_valid(vbuf), "and wiped")
    H.excludes(
      H.read(session_file("stale-on-save")),
      "vanishing.lua",
      "so it never reaches the session file"
    )
    core.delete("stale-on-save")

    -- Load time (UI-71): the file existed when the session was saved, and
    -- is deleted afterwards -- the reported bug. Without the fix, sourcing
    -- the session re-`edit`s the now-missing path into a blank "[New]"
    -- buffer that just sits in the layout under its old name.
    local ghost = dir .. "/ghost.lua"
    vim.fn.writefile({ "-- will vanish after save" }, ghost)
    local gbuf = vim.fn.bufadd(ghost)
    vim.fn.bufload(gbuf)
    vim.bo[gbuf].buflisted = true
    api.nvim_set_current_buf(gbuf)

    H.ok(core.save("ghost"))

    -- Close the buffer and delete the file, so sourcing the session below
    -- has to resurrect it from scratch -- exactly what a fresh Neovim start
    -- would do, and exactly where the blank buffer used to appear.
    api.nvim_buf_delete(gbuf, { force = true })
    vim.fn.delete(ghost)

    local load_ok, _, _, load_stale = core.load("ghost")
    H.ok(load_ok, "load still succeeds even though a file it names is now gone")
    H.eq(#load_stale, 1, "the resurrected-but-blank buffer is reported")
    -- Compared as absolute, normalized paths: `:mksession` writes a file under
    -- $HOME as `~/...`, so the buffer name comes back absolute when this
    -- checkout lives below the home directory and relative otherwise.
    local function abs(p)
      return vim.fs.normalize(vim.fn.fnamemodify(p, ":p"))
    end
    H.eq(abs(load_stale[1]), abs(ghost), "naming the missing file")
    H.falsy(
      vim.fn.bufexists(ghost) == 1,
      "and is not left behind as a blank buffer under the old name"
    )

    core.delete("ghost")
    vim.cmd("silent! %bwipeout!")
    setup()
  end

  -- ------------------------------------------------------------------- load

  do
    local bad_ok, bad_err = core.load("does-not-exist")
    H.falsy(bad_ok, "loading a session that is not there fails")
    H.contains(bad_err, "no such session:", "with a message naming the path")

    -- A modified, unnamed buffer cannot be written by the session and is
    -- reported back so the caller can warn about it.
    vim.cmd("enew")
    api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved work" })
    H.ok(vim.bo.modified, "the fixture buffer is modified")

    local load_ok, load_path, hidden = core.load("gamma")
    H.ok(load_ok, "load reports success")
    H.eq(load_path, session_file("gamma"), "naming the file it sourced")
    H.eq(type(hidden), "table", "and returns the modified buffers it had to hide")
    H.ok(#hidden > 0, "the unsaved buffer is among them")
    H.eq(core.current(), "gamma", "the loaded session is now the current one")
    H.falsy(core.dirty(), "and is not dirty")

    -- A session file that is not sourceable fails with the error rather than
    -- leaving the caller thinking it loaded.
    vim.fn.writefile({ "this is not vimscript at all" }, session_file("broken"))
    local broken_ok, broken_err = core.load("broken")
    H.falsy(broken_ok, "an unsourceable session file fails")
    H.ok(broken_err and #broken_err > 0, "with the error Vim raised")
    core.delete("broken")

    vim.cmd("silent! %bwipeout!")
  end

  -- ------------------------------------------------------------------ hooks

  do
    local seen = {}
    setup({
      hooks = {
        on_save = function(name, p)
          seen.save = name .. "|" .. p
        end,
        on_load = function(name, p)
          seen.load = name .. "|" .. p
        end,
      },
    })
    H.ok(core.save("hooked"))
    H.eq(seen.save, "hooked|" .. session_file("hooked"), "on_save gets the name and the path")
    H.ok(core.load("hooked"))
    H.eq(seen.load, "hooked|" .. session_file("hooked"), "on_load too")

    -- A user hook that raises must not turn a successful save into a failure:
    -- the session is already on disk by then.
    setup({
      hooks = {
        on_save = function()
          error("hook blew up")
        end,
      },
    })
    local hook_ok = core.save("hooked")
    H.ok(hook_ok, "a raising hook does not fail the save")
    core.delete("hooked")
    setup()
  end

  -- ------------------------------------------------------ User events

  do
    setup()
    local events = {}
    local group = api.nvim_create_augroup("SessionsSpecEvents", { clear = true })
    for _, pattern in ipairs({ "SessionsSavePost", "SessionsLoadPost" }) do
      api.nvim_create_autocmd("User", {
        group = group,
        pattern = pattern,
        callback = function(ev)
          events[#events + 1] = pattern
            .. "|"
            .. ev.data.name
            .. "|"
            .. ev.data.path
            .. "|"
            .. tostring(ev.data.tab)
        end,
      })
    end
    H.ok(core.save("evented"))
    H.eq(
      events[#events],
      "SessionsSavePost|evented|" .. session_file("evented") .. "|false",
      "save announces itself"
    )
    H.ok(core.load("evented"))
    H.eq(
      events[#events],
      "SessionsLoadPost|evented|" .. session_file("evented") .. "|false",
      "load announces itself"
    )

    local before = #events
    core.save("evented", { snapshot = true })
    H.eq(#events, before, "a snapshot save (save_last) announces nothing, like hooks.on_save")

    H.ok(core.save_tab("evented-tab"))
    H.contains(events[#events], "SessionsSavePost|evented-tab|", "a tab snapshot announces itself")
    H.contains(events[#events], "|true", "and says it is a tab")

    api.nvim_del_augroup_by_name("SessionsSpecEvents")
    os.remove(root .. "/.tabs/evented-tab.vim") -- list_tabs() counts below are exact
    core.delete("evented")
    setup()
  end

  -- ------------------------------------------------- rename / delete events

  do
    setup()
    local seen = {}
    local group = api.nvim_create_augroup("SessionsSpecFileEvents", { clear = true })
    for _, pattern in ipairs({ "SessionsRenamePost", "SessionsDeletePost" }) do
      api.nvim_create_autocmd("User", {
        group = group,
        pattern = pattern,
        callback = function(ev)
          seen[#seen + 1] = { pattern = pattern, data = ev.data }
        end,
      })
    end
    H.ok(core.save("evt-old"))

    local bad = core.rename("evt-old", "evt-old")
    H.ok(not bad, "renaming onto itself fails")
    H.eq(#seen, 0, "a failed rename announces nothing")

    H.ok(core.rename("evt-old", "evt-new"))
    H.eq(#seen, 1, "rename announces itself once")
    H.eq(seen[1].pattern, "SessionsRenamePost")
    H.eq(seen[1].data.old_name, "evt-old")
    H.eq(seen[1].data.old_path, session_file("evt-old"))
    H.eq(seen[1].data.name, "evt-new")
    H.eq(seen[1].data.path, session_file("evt-new"))

    H.ok(not core.delete("evt-missing"), "deleting an unknown session fails")
    H.eq(#seen, 1, "a failed delete announces nothing")

    H.ok(core.delete("evt-new"))
    H.eq(#seen, 2, "delete announces itself once")
    H.eq(seen[2].pattern, "SessionsDeletePost")
    H.eq(seen[2].data.name, "evt-new")
    H.eq(seen[2].data.path, session_file("evt-new"))

    api.nvim_del_augroup_by_name("SessionsSpecFileEvents")
    setup()
  end

  -- -------------------------------------------------------- relative_paths

  do
    setup({ relative_paths = true })
    H.ok(core.save("portable"))
    local content = H.read(session_file("portable"))
    H.contains(content, "{{SESSION_ROOT}}", "relative_paths rewrites the cwd to a placeholder")
    H.excludes(content, vim.fs.normalize(vim.fn.getcwd()), "so the file does not pin this machine")

    -- And it still loads: prepare_for_load re-anchors the placeholder into a
    -- temporary copy, leaving the stored file portable.
    H.ok(core.load("portable"), "a placeholder session still loads")
    H.contains(
      H.read(session_file("portable")),
      "{{SESSION_ROOT}}",
      "and the stored file keeps its placeholder"
    )
    core.delete("portable")
    setup()
    vim.cmd("silent! %bwipeout!")
  end

  -- ------------------------------------ root / root_remap in the User events

  do
    local seen = {}
    local group = api.nvim_create_augroup("SessionsSpecRootEvents", { clear = true })
    for _, pattern in ipairs({ "SessionsSavePost", "SessionsLoadPost" }) do
      api.nvim_create_autocmd("User", {
        group = group,
        pattern = pattern,
        callback = function(ev)
          seen[#seen + 1] = { pattern = pattern, data = ev.data }
        end,
      })
    end

    setup()
    H.ok(core.save("rooted"))
    H.eq(seen[#seen].data.root, nil, "without relative_paths a save names no root")
    H.eq(seen[#seen].data.root_remap, nil, "nor a remap that is not configured")

    local remap = { ["/old/home"] = "/new/home" }
    setup({ relative_paths = true, root_remap = remap })
    local cwd = vim.fn.getcwd()
    H.ok(core.save("rooted"))
    H.eq(seen[#seen].pattern, "SessionsSavePost")
    H.eq(
      seen[#seen].data.root,
      cwd,
      "relative_paths: the save names the directory it made paths relative to"
    )
    H.ok(vim.deep_equal(seen[#seen].data.root_remap, remap), "and the configured remap")
    seen[#seen].data.root_remap["/old/home"] = "/tampered"
    H.eq(
      config.get().root_remap["/old/home"],
      "/new/home",
      "a listener gets a copy, not the config"
    )

    H.ok(core.load("rooted"))
    H.eq(seen[#seen].pattern, "SessionsLoadPost")
    H.eq(seen[#seen].data.root, cwd, "the load names the directory it re-anchored to")
    H.ok(vim.deep_equal(seen[#seen].data.root_remap, remap), "the load names the remap too")

    H.ok(core.save_tab("rooted-tab"))
    H.eq(seen[#seen].data.root, cwd, "a tab snapshot names its root too")
    H.ok(core.load_tab("rooted-tab"))
    H.eq(seen[#seen].data.root, cwd)
    vim.cmd("silent! tabonly!")

    setup({ root_remap = remap })
    H.ok(core.load("rooted"))
    H.eq(seen[#seen].data.root, nil, "root_remap alone names no root")
    H.ok(vim.deep_equal(seen[#seen].data.root_remap, remap), "but the remap")

    api.nvim_del_augroup_by_name("SessionsSpecRootEvents")
    os.remove(config.get().root .. "/.tabs/rooted-tab.vim")
    core.delete("rooted")
    setup()
    vim.cmd("silent! %bwipeout!")
  end

  -- --------------------------------------------------------- delete, rename

  do
    setup({ metadata = true })
    H.ok(core.save("victim"))
    H.ok(core.metadata("victim"), "the session has a metadata sidecar")

    local del_miss, del_miss_err = core.delete("not-there")
    H.falsy(del_miss, "deleting a session that is not there fails")
    H.contains(del_miss_err, "session not found:", "with a reason")

    H.eq(core.current(), "victim", "the session is the current one before deleting it")
    local del_ok, del_path = core.delete("victim")
    H.ok(del_ok, "delete reports success")
    H.eq(del_path, session_file("victim"), "naming the file it removed")
    H.eq(vim.fn.filereadable(del_path), 0, "the session file is gone")
    H.eq(vim.fn.filereadable(config.get().root .. "/.victim.json"), 0, "and so is its sidecar")
    H.falsy(core.current(), "deleting the active session clears the current one")
    H.eq(
      require("sessions.state").read(config.get()).last_loaded,
      nil,
      "nor is it the one to resume: another session may get its name"
    )

    -- rename ------------------------------------------------------------------
    H.ok(core.save("old"))
    H.falsy(core.rename("missing", "whatever"), "renaming a session that is not there fails")

    H.ok(core.save("occupied"))
    local clash_ok, clash_err = core.rename("old", "occupied")
    H.falsy(clash_ok, "renaming onto an existing name is refused")
    H.contains(clash_err, "session already exists:", "rather than overwriting it")

    core.save("old") -- make `old` the current session again
    local ren_ok, ren_path = core.rename("old", "new")
    H.ok(ren_ok, "rename reports success")
    H.eq(ren_path, session_file("new"), "naming the new file")
    H.eq(vim.fn.filereadable(session_file("old")), 0, "the old file is gone")
    H.eq(vim.fn.filereadable(ren_path), 1, "the new one is there")
    H.ok(core.metadata("new"), "the sidecar moved with it")
    H.falsy(core.metadata("old"), "and is no longer under the old name")
    H.eq(core.current(), "new", "renaming the active session renames the current one too")

    H.eq(
      require("sessions.state").read(config.get()).last_loaded,
      "new",
      "and what a bare load resumes is found under the new name (see rename_spec.lua)"
    )

    core.delete("new")
    core.delete("occupied")
    setup()
  end

  -- ------------------------------------------------------------ tab sessions

  do
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    local tabs_before = #api.nvim_list_tabpages()

    H.falsy(core.load_tab(""), "a tab session needs a name")
    ---@diagnostic disable-next-line: param-type-mismatch
    local _, name_err = core.load_tab(nil)
    H.eq(name_err, "tab session name required", "and says so")
    local miss_ok, miss_err = core.load_tab("nope")
    H.falsy(miss_ok, "loading a tab session that is not there fails")
    H.contains(miss_err, "no such tab session:", "with a reason")

    -- A second tab, so "only this tab was captured" is a real claim: with
    -- `tabpages` still in sessionoptions, :mksession would write a `tabnew`
    -- line for it. The windows show a real file because `blank` is not in the
    -- configured sessionoptions -- a window on an empty unnamed buffer is not
    -- recorded at all, and the snapshot would hold no split to assert on.
    local tabfile = dir .. "/tabfile.lua"
    vim.fn.writefile({ "-- tab" }, tabfile)
    vim.cmd("tabnew " .. vim.fn.fnameescape(tabfile))
    vim.cmd("vsplit")
    local tab_ok, tab_path = core.save_tab("t1")
    H.ok(tab_ok, "save_tab reports success")
    H.eq(tab_path, config.get().root .. "/.tabs/t1.vim", "storing under <root>/.tabs/")
    H.eq(
      vim.o.sessionoptions,
      config.get().sessionoptions,
      "and puts sessionoptions back afterwards -- `tabpages` is dropped for that one save only"
    )
    local snapshot = H.read(tab_path)
    H.excludes(snapshot, "tabnew", "the snapshot holds no other tab")
    H.contains(snapshot, "vsplit", "but does hold this tab's split")
    vim.cmd("tabclose")
    H.eq(#api.nvim_list_tabpages(), tabs_before, "back to where the block started")

    -- A tab session is deliberately invisible to the normal session list.
    H.eq(#core.list_tabs(), 1, "list_tabs sees it")
    local wildignore, full = vim.o.wildignore, #core.list()
    vim.o.wildignore = "*.vim,*/sroot/*"
    local shown, shown_tabs = #core.list(), #core.list_tabs()
    vim.o.wildignore = wildignore
    H.ok(full > 0, "there are full sessions as well")
    H.eq(shown, full, "'wildignore' hides no session")
    H.eq(shown_tabs, 1, "and no tab session")
    H.excludes(table.concat(core.list(), "|"), "t1.vim", "while list() does not")

    -- Unlike a full load, this one leaves the other tabs alone.
    H.ok(core.load_tab("t1"), "load_tab reports success")
    H.eq(#api.nvim_list_tabpages(), tabs_before + 1, "restoring a tab session opens a new tab")
    vim.cmd("tabclose")

    -- A snapshot that will not source closes the tab it just opened again,
    -- rather than leaving an empty one behind.
    vim.fn.writefile({ "this is not vimscript at all" }, config.get().root .. "/.tabs/bad.vim")
    local bad_ok = core.load_tab("bad")
    H.falsy(bad_ok, "an unsourceable tab snapshot fails")
    H.eq(#api.nvim_list_tabpages(), tabs_before, "and the tab it opened is closed again")

    vim.cmd("silent! only!")
  end

  -- --------------------------------------------- load_tab leaves other tabs alone

  do
    -- Regression: wipe_stale() must not reach into a tab load_tab never
    -- touches. Before the scoping fix, the sweep was global, so a stale
    -- buffer only shown in an unrelated tab's window got force-deleted
    -- anyway -- breaking load_tab's own "leaves every other tab untouched"
    -- promise.
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    local home_win = api.nvim_get_current_win()

    local other_tabfile = dir .. "/other-tab.lua"
    vim.fn.writefile({ "-- other" }, other_tabfile)
    vim.cmd("tabnew " .. vim.fn.fnameescape(other_tabfile))
    H.ok(core.save_tab("sibling-check"))
    vim.cmd("tabclose")

    -- Only now does the home tab get its stale buffer -- after save_tab's
    -- own (global, pre-existing) sweep already ran, so it does not eat it.
    local sibling = dir .. "/sibling.lua"
    vim.fn.writefile({ "-- sibling" }, sibling)
    local sibling_buf = vim.fn.bufadd(sibling)
    vim.fn.bufload(sibling_buf)
    vim.bo[sibling_buf].buflisted = true
    api.nvim_win_set_buf(home_win, sibling_buf)
    vim.fn.delete(sibling)

    local load_ok, _, stale = core.load_tab("sibling-check")
    H.ok(load_ok, "load_tab reports success")
    H.ok(api.nvim_buf_is_valid(sibling_buf), "the unrelated tab's stale buffer survives")
    H.eq(
      api.nvim_win_get_buf(home_win),
      sibling_buf,
      "and its window is not redirected out from under it"
    )
    H.falsy(vim.tbl_contains(stale or {}, sibling), "load_tab does not report it as dropped")

    vim.cmd("tabclose") -- close the tab load_tab just opened
    api.nvim_buf_delete(sibling_buf, { force = true })
    vim.cmd("silent! only!")
  end

  -- ------------------------------------------------------- an unwritable root

  do
    local blocker = dir .. "/blocker"
    vim.fn.writefile({ "i am a file, not a directory" }, blocker)
    setup({ root = blocker })

    H.eq(#core.list(), 0, "a root that is not a directory lists nothing")

    -- Regression: `M.save` promises `(boolean ok, string|nil path_or_err)` and
    -- every caller reports the second value as "save failed: …". The
    -- `:mksession` call was pcall'd accordingly, but `ensure_dir()` above it
    -- was not, so a root that cannot be created (a file in the way, a
    -- read-only volume, a path component that is itself a file) used to
    -- escape as a raw `E739: Cannot create directory` -- including from the
    -- VimLeavePre autosave, where it surfaced as an error traceback while
    -- Neovim was quitting. `ensure_dir` now returns `(ok, err)` and both
    -- `save`/`save_tab` report it through the same contract as every other
    -- failure, instead of raising.
    local pcall_ok, save_ok, save_err = pcall(core.save, "nope")
    H.ok(pcall_ok, "an uncreatable root no longer raises")
    H.falsy(save_ok, "…save() itself reports failure")
    H.ok(save_err and save_err ~= "", "…with a message, not a bare false")

    local tab_pcall_ok, tab_ok, tab_err = pcall(core.save_tab, "nope")
    H.ok(tab_pcall_ok, "save_tab no longer raises, for the same reason")
    H.falsy(tab_ok, "…and reports failure the same way")
    H.ok(tab_err and tab_err ~= "", "…with a message too")
  end

  -- `%` and `#` are characters of a name, not something for the command line to expand.
  do
    setup()
    local file = dir .. "/literal.txt"
    vim.fn.writefile({ "x" }, file)
    vim.cmd.edit(vim.fn.fnameescape(file))
    for _, name in ipairs({ "50% done", "c# notes" }) do
      local done, res = core.save(name)
      H.ok(done, ("save %q: %s"):format(name, tostring(res)))
      H.eq(vim.fn.filereadable(session_file(name)), 1, name .. " is written under its own name")
      done, res = core.load(name)
      H.ok(done, ("load %q: %s"):format(name, tostring(res)))
      done, res = core.save_tab(name)
      H.ok(done, ("save_tab %q: %s"):format(name, tostring(res)))
      done, res = core.load_tab(name)
      H.ok(done, ("load_tab %q: %s"):format(name, tostring(res)))
      vim.cmd("silent! tabonly")
    end
  end

  -- A `$NAME` of a set variable in the name or the root is part of the path as well, for the stored file and for the
  -- translated copy of a portable session; the script and its listeners see what they see for any other name.
  do
    local seen = {}
    local group = vim.api.nvim_create_augroup("SessionsEnvSpec", { clear = true })
    vim.api.nvim_create_autocmd("SourcePost", {
      group = group,
      callback = function(args)
        seen.sourced = args.file
      end,
    })
    vim.api.nvim_create_autocmd("SessionLoadPost", {
      group = group,
      callback = function()
        seen.this = vim.v.this_session
      end,
    })
    vim.env.SESSIONS_ENV_SPEC = "other"
    for _, case in ipairs({
      { root = dir, name = "$SESSIONS_ENV_SPEC notes" },
      { root = dir .. "/$SESSIONS_ENV_SPEC", name = "plain" },
      { root = dir, name = "$SESSIONS_ENV_SPEC portable", relative = true },
      { root = dir, name = "without", relative = true },
    }) do
      config.setup({ root = case.root, relative_paths = case.relative or false })
      local label = case.root:sub(#dir + 1) .. "/" .. case.name
      vim.cmd.edit(vim.fn.fnameescape(dir .. "/literal.txt"))
      local done, res = core.save(case.name)
      H.ok(done, ("save %s: %s"):format(label, tostring(res)))
      vim.cmd("enew")
      seen.this, seen.sourced = nil, nil
      done, res = core.load(case.name)
      H.ok(done, ("load %s: %s"):format(label, tostring(res)))
      H.eq(vim.fn.expand("%:t"), "literal.txt", label .. ": the session is back")
      H.ok(seen.this ~= nil, label .. ": SessionLoadPost ran")
      H.eq(seen.this, vim.v.this_session, label .. ": v:this_session is set by then, and stays")
      -- Neovim 0.13 on Windows: the name of a sourced file has `/`, v:this_session `\`
      H.eq(
        vim.fs.normalize(seen.sourced, { expand_env = false }),
        vim.fs.normalize(seen.this, { expand_env = false }),
        label .. ": the script ran under that name"
      )
      if not case.relative then
        H.eq(vim.fn.filereadable(seen.this), 1, label .. ": v:this_session is a file")
        H.eq(vim.fs.basename(seen.this), case.name .. ".vim", label .. ": ...the stored one")
      end
      done, res = core.save_tab(case.name)
      H.ok(done, ("save_tab %s: %s"):format(label, tostring(res)))
      done, res = core.load_tab(case.name)
      H.ok(done, ("load_tab %s: %s"):format(label, tostring(res)))
      vim.cmd("silent! tabonly")
      core.delete(case.name)
    end
    H.eq(vim.env.SESSIONS_NVIM_SOURCE, nil, "the helper variable is gone afterwards")
    vim.env.SESSIONS_ENV_SPEC = nil
    vim.api.nvim_del_augroup_by_id(group)
  end

  -- Leave no session active: statusline_spec's premise (and any later spec's)
  -- is that a headless run has none.
  setup()
  for _, p in ipairs(core.list()) do
    core.delete(vim.fn.fnamemodify(p, ":t:r"))
  end
  H.falsy(core.current(), "the spec leaves no session behind")

  config.setup({})
  vim.o.sessionoptions = saved_sessionoptions
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
