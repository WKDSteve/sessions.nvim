---@module 'sessions.bindings.autocmds'
---@brief Registers the VimEnter autoload and VimLeavePre autosave autocmds.
---@description
--- Also wires the structural dirty-tracking autocmds (BufAdd/BufDelete/...)
--- that back `sessions.core.mark_dirty()` for the statusline component.

---@class SessionsBindingsAutocmds
local M = {}
local api = vim.api
local fn = vim.fn

-- lib.nvim and ui.nvim are both soft dependencies here, matching the
-- notify fallback convention used in bindings/usercmds (see health.lua).
-- bindings/keymaps has no such fallback for lib.nvim.bindings.keymap --
-- that submodule is a hard dependency once `keymaps` is configured.
local autocmd_ok, autocmd = pcall(require, "lib.nvim.bindings.autocmd")
local kit_ok, kit = pcall(require, "ui.kit")

-- `sessions.util.notify.create_titled`: `lib.nvim.notify.popup` toast when
-- lib.nvim is installed (non-focus-stealing, level-coloured, auto-dismissing
-- -- doesn't collide with the bottom-left `sessions.chip` status indicator
-- the way a bare, never-clearing `vim.notify` echo used to), plain
-- `vim.notify` fallback otherwise. `cfg.notify_title` (default true) attaches
-- a `title`, a no-op for the plain fallback and picked up by a rich
-- `vim.notify` backend when one is installed. Resolved once at module-load
-- time (see bindings/usercmds' `n()` for the lazily-memoized alternative).
local n = require("sessions.util.notify").create_titled("[sessions]")

---@internal
---@param event string
---@param callback fun(args: table)
---@param opts table
local function create_autocmd(event, callback, opts)
  if autocmd_ok then
    autocmd.create(event, callback, opts)
  else
    opts.callback = callback
    -- lib-docs: fallback
    api.nvim_create_autocmd(event, opts)
  end
end

--- Minimal floating y/n prompt for `autoload = "ask"`. Deliberately not a
--- vim.ui.select (that renders as a command-line menu, not a floating
--- window). Fallback for when ui.nvim isn't installed; float_confirm()
--- below prefers kit.confirm when it is.
---@internal
---@param question string
---@param callback fun(yes: boolean)
local function hand_rolled_confirm(question, callback)
  local text = " " .. question .. " "
  local hint = " [y]es / [n]o "
  local width = math.max(#text, #hint)
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, { text, hint })
  local win = api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = 2,
    row = math.floor((vim.o.lines - 2) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = require("sessions.util.border")("rounded"),
  })

  local done = false
  local function finish(yes)
    if done then
      return
    end
    done = true
    if api.nvim_win_is_valid(win) then
      api.nvim_win_close(win, true)
    end
    if api.nvim_buf_is_valid(buf) then
      api.nvim_buf_delete(buf, { force = true })
    end
    callback(yes)
  end

  local kopts = { buffer = buf, nowait = true, silent = true }
  for _, key in ipairs({ "y", "Y", "<CR>" }) do
    vim.keymap.set("n", key, function()
      finish(true)
    end, kopts)
  end
  for _, key in ipairs({ "n", "N", "<Esc>", "q" }) do
    vim.keymap.set("n", key, function()
      finish(false)
    end, kopts)
  end
end

---Ask `question`, answering through `callback(yes)`. Prefers ui.kit's
---confirm when installed, falls back to the hand-rolled float otherwise.
---Exported (not just used for the `autoload = "ask"` prompt below) so other
---UI-layer callers -- e.g. sessions.picker's bulk-delete confirmation --
---reuse the same primitive instead of rolling their own.
---@param question string
---@param callback fun(yes: boolean)
function M.float_confirm(question, callback)
  if kit_ok then
    kit.confirm({ question = question, on_answer = callback })
    return
  end
  hand_rolled_confirm(question, callback)
end

---@internal
---Whether Neovim was started for files (`nvim README`, `nvim -t <tag>`, `nvim -q <errors>`) or text (`nvim -`). A directory (`nvim .`) opens the project, as a bare `nvim` does.
---@return boolean
local function started_for_file()
  if require("sessions.util.jump_start")() then
    return true
  end
  -- `v:argf` is the command line; the argument list changes (`:args`, `%argdel` in a session). An older Neovim has
  -- only that one: hence read while the plugin is set up.
  local files = vim.v.argf
  if type(files) ~= "table" then
    files = fn.argv(-1)
  end
  for _, file in
    ipairs(files --[[@as string[] ]])
  do
    if fn.isdirectory(file) == 0 then
      return true
    end
  end
  return false
end

---Register the `VimEnter` autoload and `VimLeavePre` autosave autocmds
---(plus the dirty-tracking structural autocmds) per `cfg.autoload`/`cfg.autosave`.
---@return nil
---@see sessions.core
function M.enable()
  local cfg = require("sessions.config").cfg

  require("sessions.chip").ensure_mounted()

  local file_start = started_for_file()

  local aug = autocmd_ok and autocmd.group("SessionsNvim", true)
    or api.nvim_create_augroup("SessionsNvim", { clear = true })

  -- Unconditional (not gated on autoload/autosave): `core.resolve()`'s
  -- save path prefers `_current` over re-deriving from project/branch, and
  -- `_current` is process-global -- without this, saving in project A, then
  -- `:cd`-ing to an unrelated project B and running a bare `:Session save`
  -- there (with no load/save of B's own session first) silently overwrote
  -- A's session file with B's layout. `:cd` within the same project is
  -- harmless to clear against: auto-resolve re-derives the identical name
  -- from the new cwd.
  create_autocmd("DirChanged", function()
    require("sessions.core").forget_current_on_dir_change(vim.v.event.changed_window == true)
  end, {
    group = aug,
    desc = "sessions.nvim: forget the tracked current session on :cd",
  })

  -- `cmd | nvim` reads the text without a `-`, so `v:argv` does not show it.
  local stdin_read = false
  if cfg.autoload or cfg.autosave then
    create_autocmd("StdinReadPre", function()
      stdin_read, file_start = true, true
    end, {
      group = aug,
      desc = "sessions.nvim: text from stdin is no start for the project",
      once = true,
    })
  end

  if cfg.autoload then
    create_autocmd("VimEnter", function()
      -- Only autoload when Neovim starts without explicit file arguments, and not at a tag, an error or text from stdin.
      if fn.argc(-1) ~= 0 or stdin_read or require("sessions.util.jump_start")() then
        return
      end

      local core = require("sessions.core")

      ---@param name? string  The session a question named; without one the load resolves it.
      local function do_autoload(name)
        local ok, path, _, stale = core.load(name)
        if ok then
          if not require("sessions.chip").is_active() then
            n.info("autoloaded: " .. require("sessions.util.shown_path")("autoloaded: ", path))
          end
          if stale and #stale > 0 then
            n.warn("dropped (file no longer exists): " .. table.concat(stale, ", "))
          end
          require("sessions.chip").refresh()
          require("sessions.chip").pulse()
        elseif name or select(2, core.peek()) then
          -- There is a session and it did not come back whole: said, or the half on screen is taken for it.
          n.error("autoload failed: " .. tostring(path))
        end
      end

      if cfg.autoload == "ask" then
        local si, exists = core.peek()
        if not exists then
          return
        end
        -- The hand-rolled float stays open while another window is entered. A yes means the session it names, and that
        -- one is anchored to the directory it was found from.
        local cwd = fn.getcwd()
        M.float_confirm(("Restore session '%s'?"):format(si.name), function(yes)
          if not yes then
            return
          end
          if fn.getcwd() ~= cwd then
            n.warn(
              ("'%s' not restored: the directory is another one by now. `:Session load %s` restores it"):format(
                si.name,
                si.name
              )
            )
            return
          end
          do_autoload(si.name)
        end)
      else
        do_autoload()
      end
    end, {
      group = aug,
      desc = "sessions.nvim: autoload contextual session on startup",
      once = true,
      nested = true,
    })
  end

  if cfg.autosave then
    create_autocmd("VimLeavePre", function()
      local an = cfg.autosave_name
      if an == true then
        -- Same resolution a bare `:Session save` uses (branch/project-aware
        -- when configured): autosave then targets *this* project's session
        -- instead of one name shared by every project (see core.lua's
        -- resolve() and docs/configuration.md).
        require("sessions.core").save(nil, { autosave = true, file_start = file_start })
      elseif type(an) == "string" and an ~= "" then
        -- Opt-in: pin autosave to one fixed name regardless of project/branch.
        require("sessions.core").save(an, { autosave = true, file_start = file_start })
      end
      -- an == false/nil: autosave configured off despite cfg.autosave.
    end, {
      group = aug,
      desc = "sessions.nvim: autosave to fixed session name on exit",
    })

    -- Structural layout changes are what the next autosave would actually
    -- capture, so mark the session dirty for statusline consumers
    -- (see sessions.statusline) rather than tracking buffer `modified`.
    --- CDX: dirty-tracking is registered only when `autosave` is on, so the
    --- statusline `dirty_icon` never appears with `autosave = false`. The
    --- module header describes this wiring unconditionally.
    for _, event in ipairs({
      "BufAdd",
      "BufDelete",
      "WinNew",
      "WinClosed",
      "TabNewEntered",
      "TabClosed",
    }) do
      create_autocmd(event, function()
        local core = require("sessions.core")
        core.mark_dirty()
        -- Not mid-load: see core.loading(). The load's caller refreshes afterwards.
        if not core.loading() then
          require("sessions.chip").refresh()
        end
      end, {
        group = aug,
        desc = "sessions.nvim: mark session dirty for statusline",
      })
    end
  end

  -- Registered after the autosave handler on purpose: autocmds of one event
  -- run in registration order, and the snapshot should see the state the
  -- autosave left (and skip itself when that wrote the very same name).
  if cfg.save_last then
    create_autocmd("VimLeavePre", function()
      pcall(require("sessions.core").save_last)
    end, {
      group = aug,
      desc = "sessions.nvim: snapshot the exiting session as 'last' (what :LastSession loads)",
    })
  end

  if cfg.marks and cfg.marks.enable then
    M.enable_marks(cfg, aug)
  end
end

---Cursor positions not written yet: by list (`marks.scope_key()` at the time the buffer was left), then by file.
---@type table<string, table<string, { row: integer, col: integer }>>
local pending_context = {}
---The list of each working directory asked about since the last write: with `marks.scope = "project"` a `BufLeave`
---looks it up once per folder, not once per buffer.
---@type table<string, string>
local scope_of = {}
---@type Lib.Debounce.Handle|nil
local context_debounce = nil

---@internal
---Write every remembered cursor position at once -- one store read and at
---most one write per list (`marks.update_contexts`), not one
---read/write pair per pending file: a burst that touched several marked
---buffers used to cost one store rewrite per file instead of the single
---write this module's own doc comment promises.
---
---Into the list that was the one when the buffer was left (`marks.in_scope`): by now the editor may be in another tab
---or directory, and with that in another project.
local function flush_context()
  if context_debounce then
    context_debounce.cancel()
  end
  local marks = require("sessions.marks")
  local pending = pending_context
  pending_context, scope_of = {}, {}
  for key, updates in pairs(pending) do
    pcall(marks.in_scope, key, marks.update_contexts, updates)
  end
end

---The mark-list autocmds: the first-run seed, and the cursor position of a
---marked file remembered when its buffer is left -- debounced, so a burst
---of window switches costs one store write.
---@param cfg Sessions.Config
---@param aug integer
function M.enable_marks(cfg, aug)
  local ms = cfg.marks.context_debounce_ms
  if type(ms) ~= "number" or ms < 0 then
    ms = 200
  end

  if context_debounce then
    context_debounce.cancel()
  end
  context_debounce = require("lib.nvim.debounce").new(flush_context, ms)

  create_autocmd("BufLeave", function(ev)
    if vim.bo[ev.buf].buftype ~= "" then
      return
    end
    local name = api.nvim_buf_get_name(ev.buf)
    if name == "" then
      return
    end
    local ok, pos = pcall(api.nvim_win_get_cursor, 0)
    if not ok then
      return
    end
    -- Still the directory of the window that is left: a change of the tab moves it after `BufLeave`.
    local cwd = (vim.uv or vim.loop).cwd() or fn.getcwd()
    if not scope_of[cwd] then
      local found, key = pcall(require("sessions.marks").scope_key)
      if not found then
        return
      end
      scope_of[cwd] = key
    end
    local key = scope_of[cwd]
    pending_context[key] = pending_context[key] or {}
    pending_context[key][name] = { row = pos[1], col = pos[2] }
    if ms == 0 then
      flush_context()
      return
    end
    context_debounce.call()
  end, {
    group = aug,
    desc = "sessions.nvim: remember the cursor position of a marked file",
  })

  create_autocmd("VimLeavePre", function()
    flush_context()
  end, {
    group = aug,
    desc = "sessions.nvim: flush remembered mark positions on exit",
  })

  -- Seeding waits for VimEnter and one tick: the first run may import
  -- harpoon's list, which needs the data directory readable and nothing
  -- else racing for it, and a plugin manager may still be loading.
  local function seed()
    vim.schedule(function()
      local what = require("sessions.marks").seed_once()
      if what then
        n.info(("marks: list seeded from %s"):format(what))
      end
    end)
  end
  -- Loaded late: `VimEnter` is over and will not fire again.
  if vim.v.vim_did_enter == 1 then
    seed()
  else
    create_autocmd("VimEnter", seed, {
      group = aug,
      desc = "sessions.nvim: seed the mark list on first use",
      once = true,
    })
  end
end

return M
