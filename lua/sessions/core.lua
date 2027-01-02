---@module 'sessions.core'
---@brief Save, load, list, delete, rename logic. No UI side-effects, with two
---exceptions, both warnings: a sidecar that could not be written (see
---`warn_sidecar`), because every save path -- autosave on exit included --
---would otherwise lose it without a trace, and a load that ended in another
---folder than that of the session (see `source_watched`).

require("sessions.@types")

local fn, bo, api = vim.fn, vim.bo, vim.api
local uv = vim.uv or vim.loop

--- For `:mksession` and `:source`: the path is a path. Otherwise `%` and `#` in it are expanded.
local LITERAL = { file = false, bar = false }

--- `:source` puts in the environment variables of its argument whatever `magic` says, and knows no escape
--- for a `$`: a session `$HOME notes` was looked for under another name. What a variable stands for is not
--- expanded again, so such a path is handed over as the value of one. The script itself sees the real path
--- (`<sfile>`, `v:this_session`), as with any other name.
---@param path string
---@return boolean ok
---@return string|nil err
local function source_file(path)
  if not path:find("$", 1, true) then
    return pcall(vim.cmd.source, { args = { path }, magic = LITERAL })
  end
  local before = vim.env.SESSIONS_NVIM_SOURCE -- a session that loads another one while it is sourced
  vim.env.SESSIONS_NVIM_SOURCE = path
  local ok, err = pcall(vim.cmd.source, { args = { "$SESSIONS_NVIM_SOURCE" }, magic = LITERAL })
  vim.env.SESSIONS_NVIM_SOURCE = before
  return ok, err
end

---@class SessionsCore
local M = {}

---@type string|nil
local _current = nil

---Whether `_current` is a name that project and branch do not give (`nvim_main_2`): forgotten, it cannot be found
---again by resolving.
---@type boolean
local _current_custom = false

---@type boolean
local _dirty = false

---@type boolean
local _loading = false

---The session whose load failed half-way, until a load succeeds or the user saves: the windows are neither
---that session nor the one before it, and no exit may write them over either.
---@type string|nil
local _half_loaded = nil

---The session whose load ended in the folder of another project, as long as `_half_loaded`: the same names stand for
---other files there, and no exit may write them over a session.
---@type string|nil
local _strayed = nil

---The sessions this Neovim has loaded or saved. The exit of a Neovim started for a file writes over no other one.
---@type table<string, true>
local _ours = {}

---@return string|nil
function M.current()
  return _current
end

---True when the active session's window/buffer layout has changed since the
---last save/load (i.e. an autosave, if enabled, would capture something new).
---@return boolean
function M.dirty()
  return _dirty
end

---True while a session is being sourced. Its windows are closed and opened in
---bulk then; the chip must not be drawn again in the middle of that: a float
---that reappears while `:only` closes the others ends that `:only` with E445
---in `v:errmsg`. The callers refresh it once the load is done.
---@return boolean
function M.loading()
  return _loading
end

---Mark the active session dirty. Called by structural autocmds
---(BufAdd/BufDelete/WinNew/...) registered in bindings.autocmds.
function M.mark_dirty()
  if _current then
    _dirty = true
  end
end

---Forget `_current` on a `DirChanged` (registered in `bindings.autocmds`,
---not here -- this module has no UI side-effects of its own).
---
---Found live (adversarial review): `_current` is process-global and, before
---this, never reset by anything short of an explicit save/load/delete/
---rename. A user who `:Session save`s in project A (`_current = "projA"`),
---then `:cd`s to an unrelated project B without ever loading/saving a
---session there, and then runs a bare `:Session save` in B, had it silently
---overwrite `root/projA.vim` with B's layout -- `resolve()`'s save path
---prefers `_current` unconditionally, and nothing told it the project
---actually changed underneath it. A `:cd` within the SAME project (a
---subdirectory, a build-tool-driven cd) is harmless to clear against: the
---next auto-resolve just re-derives the identical project/branch name from
---the new cwd, same as it always could.
---
---Entering a window or tab with a directory of its own (`:lcd`, `:tcd`) is a `DirChanged` as well, though nobody
---changed one. A session under a name of its own stays the active one then: forgetting it made the next bare save,
---and the autosave on exit, overwrite the session of the project instead.
---@param entered_window? boolean  `v:event.changed_window`
---@return nil
function M.forget_current_on_dir_change(entered_window)
  if entered_window and _current_custom then
    return
  end
  _current = nil
end

-- =========================================================
-- Internal helpers
-- =========================================================

---@internal
---@param p string
---@return boolean
local function is_dir(p)
  local st = uv.fs_stat(p)
  return (st ~= nil and st.type == "directory")
end

---@internal
---mkdir() raises (`E739: Cannot create directory`) when the parent cannot be
---created -- a component that already exists as a file, a read-only volume --
---and that used to reach `M.save`/`M.save_tab`'s callers unguarded, contract
---(`boolean, string|nil`) notwithstanding. Reachable from the `VimLeavePre`
---autosave, so a broken session root used to crash Neovim on quit.
---@param dir string
---@return boolean ok
---@return string|nil err
local function ensure_dir(dir)
  if is_dir(dir) then
    return true, nil
  end
  -- Returns `ok, err` instead of raising, unlike `fn.mkdir`.
  local ok, err = require("lib.nvim.fs.mkdirp")(dir)
  if not ok then
    return false, tostring(err)
  end
  return true, nil
end

---@internal
---@param s string
---@param list string[]
---@return boolean
local function starts_with_any(s, list)
  for i = 1, #list do
    local pref = list[i]
    if pref ~= nil and s:sub(1, #pref) == pref then
      return true
    end
  end
  return false
end

---@internal
---Apply `cfg.sessionoptions` to `vim.opt.sessionoptions` before a save/load.
local function apply_sessionoptions()
  vim.opt.sessionoptions = require("sessions.config").cfg.sessionoptions
end

---@internal
---@param opt_str string
---@return string
local function strip_tabpages(opt_str)
  local parts = {}
  for part in opt_str:gmatch("[^,]+") do
    if part ~= "tabpages" then
      parts[#parts + 1] = part
    end
  end
  return table.concat(parts, ",")
end

---@internal
---@param cfg Sessions.Config
---@return boolean
local function git_aware(cfg)
  return cfg.branch_aware or cfg.project_aware
end

---@internal
---Make `name` the active session.
---@param name string
local function set_current(name)
  local cfg = require("sessions.config").cfg
  _current = name
  _ours[name] = true
  _dirty = false
  _current_custom = name
    ~= (git_aware(cfg) and require("sessions.git").resolve_name(cfg) or cfg.default_name)
end

---@internal
---Whether `a` and `b` name one session: the same name, or, where the file system ignores case (Windows, macOS by
---default), another spelling of it. Another spelling is told by the file, so ask before it is moved or removed.
---@param a string|nil
---@param b string
---@return boolean
local function same_session(a, b)
  if a == nil or a == b then
    return a == b
  end
  local root = require("sessions.config").cfg.root
  local mutate = require("lib.nvim.cross.fs.mutate")
  -- an older lib.nvim cannot tell: the names are compared as they are
  return mutate.is_respelling ~= nil
    and mutate.is_respelling(root .. "/" .. a .. ".vim", root .. "/" .. b .. ".vim")
end

---@internal
---@param name string
---@return string[]  the spellings under which `_ours` knows the session `name`
local function our_spellings(name)
  local out = {}
  for other in pairs(_ours) do
    if same_session(other, name) then
      out[#out + 1] = other
    end
  end
  return out
end

---@internal
---@param name string|nil
---@param use_auto_resolve boolean|nil
---@param prefer_current boolean|nil  Save only: consult `_current` before re-deriving from project/branch. Default true; `M.save_tab` passes `false` -- tab snapshots are a separate namespace from the full-session `_current` tracks (see that function's own doc comment).
---@param from string|nil  Save only: the folder the name is taken from; the working directory without it
---@return Sessions.Info
---@see sessions.git, sessions.state
local function resolve(name, use_auto_resolve, prefer_current, from)
  local cfg = require("sessions.config").cfg
  local n
  if type(name) == "string" and name ~= "" then
    n = name
  elseif use_auto_resolve then
    -- Save with no explicit name: prefer the session we are ACTUALLY in
    -- (_current, set by the last load/save this process did) over
    -- re-deriving from project+branch. Without this, saving into a
    -- second named session (e.g. `nvim_main_2`, loaded on top of
    -- `nvim_main`) and then running a bare `:Session save` silently
    -- overwrote the FIRST one again, since auto-resolve always recomputes
    -- from project/branch and never looks at what is currently loaded.
    -- _current is nil only when nothing has been loaded/saved yet this
    -- process (fresh start, autoload off/no match), or after a `DirChanged`
    -- (see `M.forget_current_on_dir_change` below) -- auto-resolve from
    -- project/branch remains the right fallback for both.
    -- Not when `_current` is the exit-snapshot slot ("last", loaded by
    -- `:LastSession`) in a project/branch-aware setup: that is a copy, not the
    -- workspace -- following it made the autosave on exit write only "last"
    -- and leave the project's own session stale forever.
    local current = _current
    if current and git_aware(cfg) and M.is_snapshot_slot(current) then
      current = nil
    end
    n = (prefer_current ~= false and current)
      or (git_aware(cfg) and require("sessions.git").resolve_name(cfg, from) or cfg.default_name)
  else
    -- Load with no explicit name (bare `:Session load`, autoload). Two
    -- candidates, in priority order:
    --   1. The auto-resolved name for the project/branch we are in RIGHT
    --      NOW -- the same resolution a bare `:Session save` would use --
    --      but only when that session actually exists; a project that has
    --      never been saved has no file to prefer.
    --   2. The remembered last-loaded/saved session: `.state.json` in
    --      `cfg.root`, one pointer shared by every project. Right for a
    --      single-workspace setup (branch/project_aware off) or a custom
    --      name that auto-resolve can't reconstruct.
    -- (1) must come first: `.state.json` is global, not per-project, so
    -- preferring it unconditionally meant opening a *different* project
    -- with autoload on could silently load the previous project's session
    -- -- the file still exists, filereadable() says yes, and nothing here
    -- knew it belonged to somewhere else. See docs/configuration.md.
    local auto = git_aware(cfg) and require("sessions.git").resolve_name(cfg) or nil
    if
      auto
      and auto ~= cfg.default_name
      and fn.filereadable(cfg.root .. "/" .. auto .. ".vim") == 1
    then
      n = auto
    else
      local remembered = require("sessions.state").read(cfg).last_loaded
      if remembered and fn.filereadable(cfg.root .. "/" .. remembered .. ".vim") == 1 then
        n = remembered
      else
        n = cfg.default_name
      end
    end
  end
  return { name = n, path = cfg.root .. "/" .. n .. ".vim" }
end

---@internal
---@param bufnr integer
---@return integer|nil  Another real, listed buffer to redirect a window onto
local function find_alt_buffer(bufnr)
  local altfile = fn.bufnr("#")
  if
    altfile ~= -1
    and altfile ~= bufnr
    and api.nvim_buf_is_valid(altfile)
    and bo[altfile].buflisted
    and api.nvim_buf_get_name(altfile) ~= ""
  then
    return altfile
  end
  for _, b in ipairs(api.nvim_list_bufs()) do
    if
      b ~= bufnr
      and api.nvim_buf_is_valid(b)
      and bo[b].buflisted
      and bo[b].buftype == ""
      and api.nvim_buf_get_name(b) ~= ""
    then
      return b
    end
  end
  return nil
end

---@internal
---True when `win` is the only non-floating window in its tabpage, i.e. it
---cannot be closed without either erroring (E444, Neovim's last window) or
---taking the whole tabpage down with it.
---@param win integer
---@return boolean
local function only_window_in_tab(win)
  local tab = api.nvim_win_get_tabpage(win)
  local count = 0
  for _, w in ipairs(api.nvim_tabpage_list_wins(tab)) do
    if api.nvim_win_is_valid(w) and api.nvim_win_get_config(w).relative == "" then
      count = count + 1
      if count > 1 then
        return false
      end
    end
  end
  return true
end

---@internal
---Close every non-floating window still showing `bufnr` before it is
---force-deleted (e.g. a sidebar/filetree's buftype=nofile buffer). A closed
---window is simply gone from the saved layout, rather than left open on
---some unrelated real buffer just because that buffer happened to be
---listed -- which used to read back as though the sidebar's split had been
---silently duplicated onto whatever the user was last editing.
---
---A window that is the only one left in its tabpage can't be closed, so
---that one is redirected onto another real, listed buffer instead (the
---previous behaviour). When no such buffer exists anywhere, it is pointed
---at a fresh blank buffer *now* rather than left as-is: the caller force-
---deletes `bufnr` right after this returns, and Neovim's own substitution
---for a buffer deleted out from under its last window is to close that
---window if any other window exists anywhere in the editor -- which would
---silently take the whole tabpage down with it, defeating the reason this
---branch exists in the first place.
---@param bufnr integer
---@param tab? integer  Only the windows of this tab page
local function switch_windows_off(bufnr, tab)
  -- Only split windows are touched. A floating window on a scratch buffer
  -- (a notification toast, a keystroke HUD, a plugin's popup) is that
  -- buffer's window: nvim_buf_delete closes it along with the buffer, and
  -- closing or redirecting it first would tear down (or repurpose) UI that
  -- was never part of the saved layout to begin with.
  local wins = tab and api.nvim_tabpage_list_wins(tab) or api.nvim_list_wins()
  for _, win in ipairs(wins) do
    if
      api.nvim_win_is_valid(win)
      and api.nvim_win_get_buf(win) == bufnr
      and api.nvim_win_get_config(win).relative == ""
    then
      if only_window_in_tab(win) then
        local alt = find_alt_buffer(bufnr) or api.nvim_create_buf(true, false)
        -- A window pinned to its buffer (`winfixbuf`: a file tree, a panel) refuses the redirect
        -- (E1513), and the delete that follows then closes it after all, or leaves a window no
        -- `:edit` works in. It becomes an ordinary window here: the pin goes with its buffer.
        -- pcall: the option is younger than the oldest Neovim this runs on.
        pcall(api.nvim_set_option_value, "winfixbuf", false, { win = win })
        pcall(api.nvim_win_set_buf, win, alt)
      else
        pcall(api.nvim_win_close, win, true)
      end
    end
  end
end

---@internal
---True when a non-floating window is showing `bufnr`.
---@param bufnr integer
---@return boolean
local function shown_in_split(bufnr)
  for _, win in ipairs(api.nvim_list_wins()) do
    if
      api.nvim_win_is_valid(win)
      and api.nvim_win_get_buf(win) == bufnr
      and api.nvim_win_get_config(win).relative == ""
    then
      return true
    end
  end
  return false
end

---@internal
---True when a non-floating window OUTSIDE `tab` is showing `bufnr`.
---`nvim_list_wins()` returns windows across every tabpage, not just the
---current one, so `wipe_stale()`'s tab-scoped callers (M.load_tab, which
---promises to leave every other tab untouched) must not force-delete a
---buffer this returns true for -- doing so would still yank it out from
---under that other tab's window.
---@param bufnr integer
---@param tab integer
---@return boolean
local function shown_outside_tab(bufnr, tab)
  for _, win in ipairs(api.nvim_list_wins()) do
    if
      api.nvim_win_is_valid(win)
      and api.nvim_win_get_buf(win) == bufnr
      and api.nvim_win_get_config(win).relative == ""
      and api.nvim_win_get_tabpage(win) ~= tab
    then
      return true
    end
  end
  return false
end

---@internal
---Set 'buflisted' without an event: the buffer leaves the list for the length of one write, which no tabline and no
---dirty mark has to hear of.
---@param bufnr integer
---@param listed boolean
local function set_listed(bufnr, listed)
  local ignore = vim.o.eventignore
  vim.o.eventignore = "all"
  pcall(api.nvim_set_option_value, "buflisted", listed, { buf = bufnr })
  vim.o.eventignore = ignore
end

---@internal
---Take `bufnr` out of what is about to be saved: its windows are closed and it is deleted. A save of one tab (`tab`
---with `unlisted`) leaves the other tabs alone: a buffer one of them shows only loses its windows in `tab` and is
---unlisted, so that the session does not name it; the caller lists what is in `unlisted` again after the write.
---@param bufnr integer
---@param tab? integer
---@param unlisted? integer[]
local function drop_buffer(bufnr, tab, unlisted)
  if tab and unlisted and shown_outside_tab(bufnr, tab) then
    switch_windows_off(bufnr, tab)
    if bo[bufnr].buflisted then
      set_listed(bufnr, false)
      unlisted[#unlisted + 1] = bufnr
    end
    return
  end
  switch_windows_off(bufnr)
  pcall(api.nvim_buf_delete, bufnr, { force = true })
end

---@internal
---Force-delete any buffer matching `cfg.blacklist` (buftype, filetype, or
---path prefix) before a save, so it never ends up in the session file.
---Unloaded buffers count too: `:mksession` writes every *listed* buffer as
---`badd`, loaded or not, and a session load leaves its own `badd` entries
---unloaded until visited -- gating on "loaded" let a path added to the
---blacklist later be carried from one save to the next forever. A filetype
---is only detected on load, so for a listed buffer that was never loaded
---it is inferred from the file name (`vim.filetype.match`), the same way
---detection will resolve it once the buffer is visited; otherwise a
---`filetypes` rule could never match a `badd` entry and it too would be
---carried from save to save.
---
---A file with unsaved changes (a commit message being written, a note below the temporary directory) is
---left alone and lands in the session, as one whose file is gone does (`wipe_stale`): a save must not
---throw typed text away. On the way out it is wiped like the others, there is nothing left to keep.
---@param leaving boolean  The save of an exit
---@param tab? integer  A save of this tab only, see `drop_buffer`
---@param unlisted? integer[]
local function wipe_blacklisted(leaving, tab, unlisted)
  local bl = require("sessions.config").cfg.blacklist
  local bufs = api.nvim_list_bufs()
  for i = 1, #bufs do
    local b = bufs[i]
    if api.nvim_buf_is_valid(b) then
      local bt = bo[b].buftype
      local ft = bo[b].filetype
      local name = api.nvim_buf_get_name(b)
      -- Only for a listed, never-loaded, named buffer: an unlisted unloaded
      -- one (a `:bdelete` remnant) is never written, so it is not worth a
      -- pattern match per save.
      if
        ft == ""
        and name ~= ""
        and #bl.filetypes > 0
        and bo[b].buflisted
        and not api.nvim_buf_is_loaded(b)
      then
        local ok, guess = pcall(vim.filetype.match, { filename = name })
        ft = (ok and type(guess) == "string") and guess or ""
      end
      local bad = (bt ~= "" and vim.tbl_contains(bl.buftypes, bt))
        or (ft ~= "" and vim.tbl_contains(bl.filetypes, ft))
        or (name ~= "" and starts_with_any(name, bl.paths))
      -- Only what :mksession would otherwise record: a listed buffer, or one
      -- a split window is showing. An unlisted scratch buffer that lives in
      -- a floating window or in no window at all (a toast, a keystroke HUD,
      -- a plugin's popup) never reaches the session file, and wiping it
      -- would tear that UI down for nothing.
      local unsaved = not leaving and bo[b].modified and (bt == "" or bt == "acwrite")
      if bad and not unsaved and (bo[b].buflisted or shown_in_split(b)) then
        drop_buffer(b, tab, unlisted)
      end
    end
  end
end

---@internal
---Go to a window of the layout when the cursor is in a floating one: the `:only` of a session would have to close
---every window but the float, which Neovim refuses (E5601).
local function leave_float()
  if api.nvim_win_get_config(0).relative == "" then
    return
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_config(win).relative == "" then
      api.nvim_set_current_win(win)
      return
    end
  end
end

---@internal
---A window with a directory of its own gets `if bufexists(<name>) | buffer <name> | else | edit <name>`. On Windows
---`:buffer` does not find a name with `\%` or `\#` in it (E94), and that ended the load of every session below such a
---folder. The buffer goes by its number there.
---@param content string
---@return string
local function buffers_by_number(content)
  if fn.has("win32") ~= 1 then
    return content
  end
  local out = ("\n" .. content):gsub(
    '(\nif bufexists%((fnamemodify%("[^\n]-", ":p"%))%) | )buffer [^\n]- | else | ',
    '%1exe "buffer" bufadd(%2) | else | '
  )
  return out:sub(2)
end

---First line of a session in which a `$` without a backslash is a part of a name. `:mksession` escapes it everywhere
---but on Windows, where `cd C:/w/$NAME` is the folder of that name and reads like a variable.
local DOLLAR_IS_NAME = '" sessions.nvim: a $ in a path is a part of its name'

---@internal
---The path a line of a session script hands to a command that puts variables in.
---@param line string
---@return string|nil head  What stands before the path; nil: no such line
---@return string path
---@return string tail
local function split_path(line)
  for _, command in ipairs({
    "[lt]?cd ",
    "badd %+%d+ ",
    "%$?argadd ",
    "edit ",
    "balt ",
    "silent! balt ",
    "%s*silent file ",
  }) do
    local head, path = line:match("^(" .. command .. ")(.+)$")
    if head then
      return head, path, ""
    end
  end
  local head, path, tail = line:match("^(if bufexists%(.* | else | edit )(.-)( | endif)$")
  return head, path or "", tail or ""
end

---@internal
---@param path string  As it stands in a command
---@return boolean  whether it has a `$` without a backslash
local function has_bare_dollar(path)
  return path:gsub("\\.", ""):find("$", 1, true) ~= nil
end

---@internal
---@param content string  A session as `:mksession` wrote it: each `$` in a path is a part of a name
---@return string
local function mark_dollars(content)
  for line in content:gmatch("[^\n]+") do
    local head, path = split_path(line)
    if head and has_bare_dollar(path) then
      return DOLLAR_IS_NAME .. "\n" .. content
    end
  end
  return content
end

---@internal
---The path itself, of one that stands in a command.
---@param path string
---@return string
local function unescape(path)
  local plain = path:gsub("\\([^%w])", "%1")
  return plain:find("^%a[%w+.-]+://") and plain or vim.fs.normalize(plain, { expand_env = false })
end

---@internal
---Whether `path`, or the folder it is in when that has the `$`, exists under this very name.
---@param path string
---@param base string  The folder a relative path starts from
---@return boolean
local function exists_as_written(path, base)
  local absolute = path:find("^/") or path:find("^%a:")
  local prefix, parent = absolute and "" or base .. "/", vim.fs.dirname(path)
  return uv.fs_stat(prefix .. path) ~= nil
    or (parent:find("$", 1, true) ~= nil and uv.fs_stat(prefix .. parent) ~= nil)
end

---@internal
---A script of `:mksession` ends by sourcing `<its name>x.vim`, when there is one. Beside the session `fo` that is the
---session `fox`, which was then loaded on top of it. The block is taken out: a session never runs a second file.
---@param content string
---@return string
local function without_extra(content)
  return (
    ("\n" .. content)
      :gsub(
        '\nlet s:sx = expand%("<sfile>:p:r"%)%."x%.vim"\r?\nif filereadable%(s:sx%)\r?\n[^\n]*\nendif\r?',
        ""
      )
      :sub(2)
  )
end

---@internal
---What must not stand in a script as `:mksession` wrote it. Both are changed in a copy; the stored file stays as it is.
---
--- * `balt <file>` in the window that shows this very file has nothing to do, but with unsaved changes in the file it
---   is refused (E37) and ends the load: with unsaved buffers it may fail.
--- * `:cd` puts in the variable of a folder called `$NAME`, escaped or not, and the session went on in the folder of
---   another project. What a variable stands for is not expanded again: the folder is handed over as the value of one.
---   On Windows the commands for files put it in as well: they get the path by `nvim_cmd()`, which leaves it alone.
---   (`:badd` takes no line there: such a file opens at its top.)
---
---A `$` is a part of a name behind a backslash and in a session with the line `DOLLAR_IS_NAME`. In any other it may be
---a variable (a file edited by hand) or a name (saved on Windows before there was that line): what exists under the
---very name is meant, and else the variable.
---@param content string
---@param unsaved boolean  Whether there are unsaved buffers
---@param path string  The stored session
---@return string content
---@return table<string, string> env  The variables the script needs
---@return string|nil folder  The folder the session belongs to, when it names one
local function for_load(content, unsaved, path)
  content = without_extra(content)
  local env, count, folder = {}, 0, nil
  local windows = fn.has("win32") == 1
  local marked = content:sub(1, #DOLLAR_IS_NAME) == DOLLAR_IS_NAME
  local base = fn.getcwd()
  if unsaved then
    content = ("\n" .. content):gsub("\nbalt ", "\nsilent! balt "):sub(2)
  end

  ---@param value string
  ---@return string  the variable that has it
  local function by_value(value)
    count = count + 1
    local name = "SESSIONS_NVIM_PATH_" .. count
    env[name] = value
    return "$" .. name
  end

  ---@param command string
  ---@param arg string
  ---@return string
  local function untouched(command, arg)
    return ("call nvim_cmd({'cmd': '%s', 'args': [%s], 'magic': {'file': v:false, 'bar': v:false}}, {})"):format(
      command,
      fn.string(arg)
    )
  end

  -- Functions, not `:cd`: that one expands twice, or not at all behind a backslash, depending on the system.
  local CHDIR = {
    ["cd "] = "call nvim_set_current_dir('%s')",
    ["lcd "] = "lcd . | call chdir('%s')",
    ["tcd "] = "tcd . | call chdir('%s')",
  }

  ---@param line string
  ---@return string|nil
  local function rewrite(line)
    if line:find('exe "cd " . escape(expand("<sfile>:p:h")', 1, true) == 1 then -- `sesdir`
      folder = fn.fnamemodify(path, ":p:h")
      base = folder
      return folder:find("$", 1, true) and CHDIR["cd "]:format(by_value(folder)) or nil
    end
    local head, name, tail = split_path(line)
    if not head then
      return nil
    end
    local plain, bare = unescape(name), has_bare_dollar(name)
    local literal = not bare or marked or exists_as_written(plain, base)
    if head == "cd " then
      folder, base = plain, plain
      if not literal then
        base = vim.fs.normalize(plain)
        -- A variable written by hand is not what the session was saved with; that one is a name, and its folder is gone.
        local meta = require("sessions.meta").read(path)
        if meta and meta.cwd and vim.fs.normalize(meta.cwd, { expand_env = false }) ~= plain then
          folder = nil
        end
      end
    end
    if not literal or not plain:find("$", 1, true) then
      return nil
    end
    if CHDIR[head] then
      return CHDIR[head]:format(by_value(plain))
    elseif windows and head:find("argadd ", 1, true) then
      return head .. by_value(plain) -- the one that expands by itself, once
    elseif windows then
      local before, command = head:match("^(.-)(%l+) [%+%d ]*$")
      return before .. untouched(command, plain) .. tail
    elseif bare then
      return head .. name:gsub("\\?.", { ["$"] = "\\$" }) .. tail
    end
  end

  content = buffers_by_number(content):gsub("[^\n]+", rewrite)
  return content, env, folder
end

---@internal
---A tab session is loaded into a tab of its own, and the other tabs stay as they are: what the script would set for
---the whole editor with `:cd` is set for this tab only. A global `:cd` moved every tab without a directory of its own,
---and the exit autosave then wrote the workspace over the session of the folder the snapshot came from.
---@param content string  A session script, as `for_load` leaves it
---@return string
local function in_tab(content)
  return (
    ("\n" .. content)
      :gsub("\ncd ", "\ntcd ")
      :gsub('\nexe "cd " %. escape', '\nexe "tcd " . escape') -- `sesdir`
      :gsub("\ncall nvim_set_current_dir%(", "\ntcd . | call chdir(") -- a `$NAME` folder, see `for_load`
      :sub(2)
  )
end

---@internal
---Source the session script `source`; `path` is the stored session it is (a copy of): what the script derives from its
---own name (`<sfile>`) is that of the stored file.
---@param source string
---@param path string
---@param unsaved boolean  Whether there are unsaved buffers
---@param tab_only? boolean  A tab session: its directory is that of the current tab, see `in_tab`
---@return boolean ok
---@return string|nil err
---@return string|nil folder  The folder the session belongs to, when it names one
local function source_session(source, path, unsaved, tab_only)
  local stored, read_err = require("lib.nvim.fs.read")(source)
  if not stored then
    return false, "could not read the session: " .. tostring(read_err)
  end
  local content, env, folder = for_load(stored, unsaved, path)
  if tab_only then
    content = in_tab(content)
  end
  if content == stored then
    local ok, err = source_file(source)
    return ok, err, folder
  end
  -- `v:this_session` and the `cd` of `sesdir`: of the stored file, not of the copy.
  content = content:gsub('expand%("<sfile>([:%a]*)"%)', function(mods)
    return fn.string(fn.fnamemodify(path, mods))
  end)
  local copy = fn.tempname() .. ".vim"
  local copied, copy_err = require("lib.nvim.fs.write.atomic")(copy, content)
  if not copied then
    -- not the stored file instead: it would run what was taken out
    return false, "could not prepare the session: " .. tostring(copy_err)
  end
  for name, value in pairs(env) do
    vim.env[name] = value
  end
  local ok, err = source_file(copy)
  for name in pairs(env) do
    vim.env[name] = nil
  end
  os.remove(copy)
  return ok, err, folder
end

---@internal
---Whether the script that `source` runs leaves the working directory of `folder`. What counts is the `cd` of the script
---itself: 'autochdir' and plugins that follow the file (a "rooter") change it afterwards, and are free to.
---@param source fun(): boolean, string|nil, string|nil  returns ok, err and the folder of the session
---@return boolean ok
---@return string|nil err
---@return string|nil strayed  the folder the session belongs to, when the script went to another one
local function source_watched(source)
  local before, went = fn.getcwd(-1, -1), nil
  local id = api.nvim_create_autocmd("DirChanged", {
    pattern = "global",
    once = true,
    callback = function()
      went = fn.getcwd(-1, -1)
    end,
  })
  local ok, err, folder = source()
  pcall(api.nvim_del_autocmd, id)
  if not ok or not folder then
    return ok, err, nil
  end
  local function real(path)
    path = vim.fs.normalize(path, { expand_env = false })
    return vim.fs.normalize(uv.fs_realpath(path) or path, { expand_env = false })
  end
  local want = real(folder)
  if went then
    return ok, err, real(went) ~= want and folder or nil
  end
  -- no event: it was there already, or events are ignored
  local there = real(before) == want or real(fn.getcwd(-1, -1)) == want
  return ok, err, not there and folder or nil
end

---@internal
---Whether the name of `bufnr` is an address (`scp://host/file`, a buffer a plugin fills), which no file on this disk
---stands for. One that is loaded and blank does not count: that is what a session brings back of a buffer nobody
---fills any more.
---@param bufnr integer
---@param name string
---@return boolean
local function is_address(bufnr, name)
  if not name:find("^%a[%w+.-]+://") then
    return false
  end
  return not api.nvim_buf_is_loaded(bufnr)
    or api.nvim_buf_line_count(bufnr) > 1
    or api.nvim_buf_get_lines(bufnr, 0, 1, false)[1] ~= ""
end

---@internal
---Force-delete any listed, unmodified buffer whose backing file no longer
---exists on disk -- deleted or moved outside Neovim since the buffer was
---opened. Run before a save so the session file is never written pointing
---at a file that is already gone, and after a load so a session that
---outlived a since-deleted file does not resurrect it as an empty buffer
---sitting in the layout under its old name (see UI-71: a `:mksession`
---`badd`/`edit` for a path that no longer exists just opens a blank "[New]"
---buffer). A modified buffer is left alone even when its file is missing --
---the unsaved content is still there, and wiping it would throw that away
---instead of just tidying up the session.
---@param scope_tab? integer  Restrict to buffers not shown outside this tabpage (M.load_tab's "leave every other tab untouched" promise); omit for the global sweep save/load use.
---@param unlisted? integer[]  With `scope_tab`, for a save of that tab: see `drop_buffer`
---@return string[] removed  Names (paths) of the buffers that were wiped
local function wipe_stale(scope_tab, unlisted)
  -- A file that is only out of reach keeps its buffer: closed, it would drop out of the session for good.
  local is_gone = require("sessions.util.gone")
  local removed = {}
  local bufs = api.nvim_list_bufs()
  for i = 1, #bufs do
    local b = bufs[i]
    if api.nvim_buf_is_valid(b) and bo[b].buftype == "" and not bo[b].modified then
      local name = api.nvim_buf_get_name(b)
      if
        name ~= ""
        and is_gone(name)
        and not is_address(b, name)
        and (bo[b].buflisted or shown_in_split(b))
        and not (scope_tab and not unlisted and shown_outside_tab(b, scope_tab))
      then
        removed[#removed + 1] = name
        drop_buffer(b, scope_tab, unlisted)
      end
    end
  end
  return removed
end

---@internal
---Whether at least one listed, named, regular buffer is open -- something a
---session would actually bring back. Judged after the blacklist/stale sweep.
---A directory buffer (`nvim .` with netrw off, or before a file explorer
---replaces it) does not count: on its own it is the empty start in a project.
---@return boolean
local function has_restorable_buffer()
  local bufs = api.nvim_list_bufs()
  for i = 1, #bufs do
    local b = bufs[i]
    if api.nvim_buf_is_valid(b) and bo[b].buflisted and bo[b].buftype == "" then
      local name = api.nvim_buf_get_name(b)
      if name ~= "" and fn.isdirectory(name) == 0 then
        return true
      end
    end
  end
  return false
end

---@internal
---The names with a `\` in them that a session can mention (buffers, the arguments among them, and working
---directories), by what `:mksession` makes of them.
---@return table<string, string>
local function backslash_names()
  local names, plain = {}, {}
  ---@param name string
  local function add(name)
    if name:find("\\", 1, true) then
      names[name:gsub("\\", "/")] = name
    else
      plain[name] = true
    end
  end
  for _, b in ipairs(api.nvim_list_bufs()) do
    add(api.nvim_buf_get_name(b))
  end
  add(fn.getcwd(-1, -1))
  for _, tab in ipairs(api.nvim_list_tabpages()) do
    local tabnr = api.nvim_tabpage_get_number(tab)
    add(fn.getcwd(-1, tabnr))
    for winnr = 1, fn.tabpagewinnr(tabnr, "$") do
      add(fn.getcwd(winnr, tabnr))
    end
  end
  -- `a\b` beside an open `a/b`: the script does not say which of the two a line means.
  for name in pairs(plain) do
    names[name] = nil
  end
  return names
end

---@internal
---`:mksession` writes each `\` in a name as a `/`. Where it is no separator, `a\b.txt` became `b.txt` in a folder `a`,
---and a load dropped it as a file that is gone. The names are put back.
---@param content string  A session as `:mksession` wrote it
---@param path string  The file it was written to
---@return string
local function restore_backslashes(content, path)
  if fn.has("win32") == 1 then
    return content
  end
  local names = backslash_names()
  if not next(names) then
    return content
  end
  local base = fn.getcwd(-1, -1):gsub("\\", "/")
  return (
    content:gsub("[^\n]+", function(line)
      if line:find('exe "cd " . escape(expand("<sfile>:p:h")', 1, true) == 1 then -- `sesdir`
        base = fn.fnamemodify(path, ":p:h"):gsub("\\", "/")
        return nil
      end
      local head, spelled, tail = split_path(line)
      if not head then
        return nil
      end
      local name = unescape(spelled)
      if head == "cd " then
        base = name
      end
      local real = names[name] or names[vim.fs.joinpath(base, name)]
      if not real then
        return nil
      end
      -- From the end, where both are the same length: in front there may be a `~`, or a folder left out.
      local parts = {}
      for part in spelled:gmatch("\\?.") do
        parts[#parts + 1] = part
      end
      for back = 0, math.min(#parts, #real) - 1 do
        if parts[#parts - back] == "/" and real:sub(#real - back, #real - back) == "\\" then
          parts[#parts - back] = "\\\\"
        end
      end
      local restored = table.concat(parts)
      -- `if bufexists(...) | buffer <name> | else | edit <name>` has it in the head as well
      head = head:gsub(vim.pesc(spelled), function()
        return restored
      end)
      return head .. restored .. tail
    end)
  )
end

---@internal
--- `:mksession!` empties its target before it writes, so a full disk or a crash in the middle left half a
--- session where a good one had been. The file is written beside the target and put in its place when it is
--- whole, `relative_paths` included. Beside it, not in the temporary directory: with `sesdir` in
--- 'sessionoptions' the paths in it are relative to its folder.
---@param path string
---@param cwd string  The working directory of the save (what `relative_paths` replaces)
---@return boolean ok
---@return string|nil err
local function write_session(path, cwd)
  -- Replacing the file does not ask for its write permission, `:mksession!` did (E190).
  if uv.fs_stat(path) and not uv.fs_access(path, "W") then
    return false, "the session file is write-protected: " .. path
  end
  -- A short name: on Windows it counts against MAX_PATH like the one of the session.
  local tmp = ("%s/.s%d-%d.tmp"):format(
    fn.fnamemodify(path, ":h"),
    uv.os_getpid(),
    uv.hrtime() % 1e6
  )
  local this_session = vim.v.this_session
  -- `SessionWritePost` is held back until the session is in its place.
  local ok, err = pcall(
    vim.cmd.mksession,
    { args = { tmp }, bang = true, magic = LITERAL, mods = { noautocmd = true } }
  )
  if ok then
    local written
    written, err = require("lib.nvim.fs.read")(tmp)
    ok = written ~= nil
    local restored = written and restore_backslashes(written, tmp)
    if restored ~= written then
      ok, err = require("lib.nvim.fs.write.atomic")(tmp, restored --[[@as string]])
    end
  end
  if ok and require("sessions.config").cfg.relative_paths then
    local rel_ok, rel_err = require("sessions.portable").make_relative(tmp, cwd)
    if not rel_ok then
      ok, err = false, "relative_paths post-processing failed: " .. tostring(rel_err)
    end
  end
  if ok then
    local content
    content, err = require("lib.nvim.fs.read")(tmp)
    ok = content ~= nil
    if content then
      ok, err = require("lib.nvim.fs.write.atomic")(
        path,
        mark_dollars(buffers_by_number(without_extra(content)))
      )
    end
  end
  pcall(uv.fs_unlink, tmp)
  if not ok then
    vim.v.this_session = this_session
    return false, tostring(err)
  end
  vim.v.this_session = fn.fnamemodify(path, ":p")
  pcall(api.nvim_exec_autocmds, "SessionWritePost", { modeline = false })
  return true, nil
end

---@internal
---@return string[]
local function modified_buffer_names()
  local out = {}
  local bufs = api.nvim_list_bufs()
  for i = 1, #bufs do
    local b = bufs[i]
    if api.nvim_buf_is_loaded(b) and vim.bo[b].modified then
      local nm = api.nvim_buf_get_name(b)
      out[#out + 1] = (nm ~= "" and nm) or ("[No Name #" .. b .. "]")
    end
  end
  return out
end

---@internal
--- Tell other plugins that a session was saved or loaded, through a `User` autocommand
--- (`SessionsSavePost` / `SessionsLoadPost`; `data` = `{ name, path, tab, root?, root_remap? }`).
--- `hooks.on_save` and `hooks.on_load` are one slot each and belong to the user's config; this one
--- has any number of listeners and needs no registration, so a plugin can follow sessions without
--- touching them. A listener that raises does not fail the save or load (the session is already done
--- by then).
---
--- `root` and `root_remap` let a plugin with its own sidecar store paths the way the session file
--- does: `root` is set only with `relative_paths` (the directory the session's paths were made
--- relative to on save, or re-anchored to on load), `root_remap` only when it is configured (a copy,
--- so a listener cannot change the config).
---@param event "SessionsSavePost"|"SessionsLoadPost"
---@param name string
---@param path string
---@param tab boolean A tab snapshot (`save_tab`/`load_tab`), not a full session
---@param cwd string The working directory of the save, or the one the load re-anchored to
local function announce(event, name, path, tab, cwd)
  local cfg = require("sessions.config").cfg
  pcall(api.nvim_exec_autocmds, "User", {
    pattern = event,
    modeline = false,
    data = {
      name = name,
      path = path,
      tab = tab,
      root = (cfg.relative_paths and cwd ~= "") and cwd or nil,
      root_remap = next(cfg.root_remap) and vim.deepcopy(cfg.root_remap) or nil,
    },
  })
end

---@internal
--- Same channel for the file operations: `SessionsRenamePost` (`data` = `{ old_name, old_path,
--- name, path }`) and `SessionsDeletePost` (`data` = `{ name, path }`), fired after the session
--- file and the sidecars of this plugin were moved or removed, so a plugin that keeps its own
--- sidecar (`.<name>.<what>.json`) can follow.
---@param event "SessionsRenamePost"|"SessionsDeletePost"
---@param data table
local function announce_file(event, data)
  pcall(api.nvim_exec_autocmds, "User", { pattern = event, modeline = false, data = data })
end

---@internal
---@param branch string|nil
---@param cwd string  The folder the session belongs to
---@return Sessions.Meta
---@see sessions.meta
local function build_meta(branch, cwd)
  local buffers = {}
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(b) then
      local nm = api.nvim_buf_get_name(b)
      if nm ~= "" then
        buffers[#buffers + 1] = nm
      end
    end
  end
  return {
    saved_at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    cwd = cwd,
    branch = branch,
    buffers = buffers,
  }
end

---@internal
---Windows refuses a path of `MAX_PATH` (260) characters or more unless long
---paths are enabled for the system and the process.
local WIN_MAX_PATH = 260

---@internal
---Report a sidecar (`.<name>.json`, `.<name>.bufs.json`, `.<name>.pins.json`)
---that could not be written. The session file itself is already on disk at
---this point, so the save still succeeds -- but the metadata, buffer order or
---pins are gone, and a silent loss is what made a too-long path on Windows
---look like a working save. The notifier is resolved per call so a stubbed
---`lib.nvim.notify` is honoured.
---@param what string  Which sidecar, as shown to the user
---@param err string|nil  `"<sidecar path>: <reason>"` from the writer
local function warn_sidecar(what, err)
  local msg = ("could not write the %s sidecar: %s"):format(what, tostring(err))
  local path = err and err:match("^(.-): ") or nil
  -- The writer goes through a unique temporary file first
  -- (`<stem>.<pid>-<n>-<hrtime><ext>.tmp`, lib.nvim.fs.json `tmp_path`), so
  -- that longer path is the one Windows measures against MAX_PATH. A lib.nvim
  -- from before `tmp_path` wrote through the fixed `<path>.tmp`; measure that
  -- rather than raise in the middle of a save.
  local len = 0
  if path then
    local abs = fn.fnamemodify(path, ":p")
    local tmp_path = require("lib.nvim.fs.json").tmp_path
    len = tmp_path and #tmp_path(abs) or #abs + #".tmp"
  end
  if fn.has("win32") == 1 and len >= WIN_MAX_PATH then
    msg = msg
      .. (" (its temporary file's path is %d characters long; Windows allows %d unless long paths are enabled)"):format(
        len,
        WIN_MAX_PATH - 1
      )
      .. " -- choose a shorter `root`"
  end
  require("sessions.util.notify").create("[sessions]").warn(msg)
end

-- =========================================================
-- Public API
-- =========================================================

---@internal
---@param opts? { snapshot?: boolean, autosave?: boolean, file_start?: boolean }  The options of the save
---@return boolean  whether the save is one on the way out of Neovim
local function is_leaving(opts)
  return vim.v.exiting ~= vim.NIL or (opts ~= nil and (opts.autosave or opts.snapshot) or false)
end

---@internal
---What the tree showed when the exit autosave closed it, for the exit snapshot that follows it.
---@type Sessions.TreeState|nil
local exit_tree_state = nil
---@type Sessions.LogView[]|nil  the same for casedesk's reading copies
local exit_log_views = nil

---@internal
---`M.save` without what comes after it. `on_tree` is handed what the tree showed before the wipe
---closed it (nil: no tree). `on_views` likewise for casedesk's reading copies.
---@param name string|nil
---@param opts? { snapshot?: boolean, autosave?: boolean, file_start?: boolean }
---@param on_tree fun(state: Sessions.TreeState|nil)
---@param on_views fun(views: Sessions.LogView[]|nil)
---@return boolean ok
---@return string|nil path_or_err
---@return string[]|nil stale
local function save_session(name, opts, on_tree, on_views)
  local cfg = require("sessions.config").cfg
  local snapshot = opts and opts.snapshot or false
  apply_sessionoptions()
  local dir_ok, dir_err = ensure_dir(cfg.root)
  if not dir_ok then
    return false, dir_err
  end
  -- Before the wipe: the tree buffer is `nofile`, one of the buffers the wipe closes.
  local tree_state = cfg.restore_tree and require("sessions.treeview").capture_tabs() or nil
  -- On the way out two saves follow each other: the autosave, whose wipe closes the tree, then the
  -- snapshot `last`, which finds no tree any more. The snapshot is the editor as it was quit, so it
  -- takes what the autosave saw. Only the very next save may: any other one forgets it.
  local from_autosave = exit_tree_state
  exit_tree_state = nil
  if snapshot and tree_state == nil and cfg.restore_tree then
    tree_state = from_autosave
  elseif opts and opts.autosave then
    exit_tree_state = tree_state
  end
  on_tree(tree_state)
  -- The reading copies are `nofile` too: read them before the wipe, kept for the snapshot like the tree.
  local log_views = cfg.restore_logviews and require("sessions.logviews").capture() or nil
  local views_from_autosave = exit_log_views
  exit_log_views = nil
  if snapshot and log_views == nil and cfg.restore_logviews then
    log_views = views_from_autosave
  elseif opts and opts.autosave then
    exit_log_views = log_views
  end
  on_views(log_views)
  wipe_blacklisted(is_leaving(opts))
  local stale = wipe_stale()

  if snapshot and not has_restorable_buffer() then
    return false, "no file buffer open"
  end

  -- The folder an exit save belongs to is the editor's, not that of the tab or window one happens to quit in (`:tcd`
  -- of a `load-tab`, `:lcd`): named after that one, it wrote over the session of a folder nobody had loaded. A save by
  -- hand is meant for where one is.
  local editor_dir = opts and (opts.autosave or opts.snapshot) and fn.getcwd(-1, -1) or nil

  local si = resolve(name, true, nil, editor_dir) -- save: auto-resolve a project/branch name when unnamed

  -- An empty `nvim` in a project, quit, must not replace that project's session
  -- with an empty one. Outside any project the auto-resolved name IS
  -- `default_name`, so the same exit reaches the snapshot slot without the
  -- snapshot's own guard above: that must not erase the last real session.
  if
    opts
    and opts.autosave
    and not has_restorable_buffer()
    and (M.is_snapshot_slot(si.name) or fn.filereadable(si.path) == 1)
  then
    return false, "no file buffer open"
  end

  -- `nvim README` in a project is a look at one file, not the workspace: its autosave put that one file in the place
  -- of the project's session. Autoload leaves such a start alone for the same reason. Once the session was loaded or
  -- saved in this Neovim it is the workspace.
  if
    opts
    and opts.autosave
    and opts.file_start
    and not _ours[si.name]
    and fn.filereadable(si.path) == 1
  then
    return false, ("started for a file, '%s' was not loaded"):format(si.name)
  end

  -- The exit snapshot still goes to its own slot, unless that is the session that failed to load.
  if
    _half_loaded
    and opts
    and (opts.autosave or (snapshot and si.name == _half_loaded))
    and fn.filereadable(si.path) == 1
  then
    return false,
      ("the load of '%s' failed half-way, nothing is saved over a session"):format(_half_loaded)
  end

  if
    _strayed
    and opts
    and (opts.autosave or (snapshot and si.name == _strayed))
    and fn.filereadable(si.path) == 1
  then
    return false,
      ("the load of '%s' ended in another folder, nothing is saved over a session"):format(_strayed)
  end

  local save_cwd = editor_dir or fn.getcwd()
  local ok, err = write_session(si.path, save_cwd)
  if not ok then
    return false, err
  end

  if not snapshot then
    set_current(si.name)
    if not (opts and opts.autosave) then
      _half_loaded, _strayed = nil, nil
    end
    -- A save is as much "the session to resume next" as an explicit load --
    -- withholding this left the very first save in a project (before it was
    -- ever explicitly loaded once) unable to be found again by a bare
    -- `:Session load`/autoload, which fell through to whatever `.state.json`
    -- last remembered from a *different* project instead. See M.load() below.
    require("sessions.state").set_last_loaded(cfg, si.name)
  end

  require("sessions.meta").make_room(si.path)
  if cfg.metadata then
    local branch = git_aware(cfg) and require("sessions.git").current_branch(editor_dir) or nil
    local meta = build_meta(branch, save_cwd)
    local meta_ok, meta_err = require("sessions.meta").write(si.path, meta)
    if not meta_ok then
      warn_sidecar("metadata", meta_err)
    end
  end

  if cfg.restore_buffer_order then
    local _, order_err = require("sessions.buforder").save(si.path)
    if order_err then
      warn_sidecar("buffer-order", order_err)
    end
  end

  if cfg.restore_pinned_buffers then
    local _, pins_err = require("sessions.pins").save(si.path)
    if pins_err then
      warn_sidecar("pinned-buffers", pins_err)
    end
  end

  if cfg.restore_tree then
    -- without a state (no tree open) this removes the sidecar of an earlier save
    local _, tree_err = require("sessions.treeview").save(si.path, tree_state)
    if tree_err then
      warn_sidecar("tree", tree_err)
    end
  end

  if cfg.restore_logviews then
    local _, views_err = require("sessions.logviews").save(si.path, log_views)
    if views_err then
      warn_sidecar("reading-copy", views_err)
    end
  end

  if cfg.hooks.on_save and not snapshot then
    pcall(cfg.hooks.on_save, si.name, si.path)
  end
  if not snapshot then
    announce("SessionsSavePost", si.name, si.path, false, save_cwd)
  end

  return true, si.path, stale
end

---@param name string|nil  Explicit name; nil = auto-resolve
---@param opts? { snapshot?: boolean, autosave?: boolean, file_start?: boolean }  `snapshot`: write the file (and its sidecars) only -- do not become the current session, do not move the remembered last-loaded pointer, do not run `hooks.on_save`, and skip when no real file buffer is open (see `M.save_last`). `autosave`: the exit autosave; with no real file buffer open it never overwrites an existing session, nor writes the exit-snapshot slot. `file_start`: Neovim was started with a file argument; such an autosave overwrites no session that was not loaded or saved in this Neovim
---@return boolean ok
---@return string|nil path_or_err
---@return string[]|nil stale  Buffers dropped because their file no longer exists
---@see sessions.layout, sessions.portable, sessions.meta
function M.save(name, opts)
  -- A name somebody asked for. The exit saves (`opts`) keep the configured one they always wrote.
  if not opts then
    local names = require("sessions.util.names")
    local refused = names.refused(name)
    -- only a new one: a session an earlier version made under such a name is saved as before
    local taken = not refused and names.side_file(name)
    if
      taken and fn.filereadable(require("sessions.config").cfg.root .. "/" .. name .. ".vim") == 0
    then
      refused = taken
    end
    if refused then
      return false, refused
    end
  end
  -- The wipe closes the tree with the other `nofile` buffers. On the way out that is the end of it;
  -- after a save in the middle of work the tree comes back as it was, whatever the save itself
  -- returned (an early "no file buffer open" has closed it just the same).
  ---@type Sessions.TreeState|nil
  local tree_state = nil
  ---@type Sessions.LogView[]|nil
  local log_views = nil
  local ok, path_or_err, stale = save_session(name, opts, function(state)
    tree_state = state
  end, function(views)
    log_views = views
  end)
  local leaving = is_leaving(opts)
  if tree_state and not leaving then
    pcall(require("sessions.treeview").apply, tree_state)
  end
  if log_views and not leaving then
    pcall(require("sessions.logviews").apply, log_views)
  end
  return ok, path_or_err, stale
end

---Snapshot the exiting session under `cfg.default_name` ("last"), on top of
---whatever the regular autosave wrote -- the file `:LastSession` loads.
---Always the most recent state of the editor, whatever project or branch it
---was, and independent of `autosave`/`autosave_name`: those decide where the
---*workspace* session goes, this is the "where did I leave off" slot. A
---snapshot never becomes the current session and never moves the remembered
---last-loaded pointer (see `M.save`'s `snapshot`), and is skipped when
---`cfg.save_last` is off, or when no real file buffer is open (an empty `nvim`
---or a lone commit message must not erase the last real session). When the
---regular autosave just wrote this very name the file is simply written a
---second time: nothing here can know the layout did not change since (the
---dirty flag only runs with `autosave` on), and skipping on a guess would
---leave `last` stale after a `:LastSession` with `autosave = false`.
---@return boolean ok
---@return string|nil path_or_err
function M.save_last()
  local cfg = require("sessions.config").cfg
  if not cfg.save_last then
    return false, "disabled"
  end
  return M.save(cfg.default_name, { snapshot = true })
end

---Whether `name` is the exit-snapshot slot (`default_name` while `save_last`
---is on): a copy of "wherever you quit", not a workspace of its own.
---@param name string
---@return boolean
function M.is_snapshot_slot(name)
  local cfg = require("sessions.config").cfg
  return cfg.save_last and name == cfg.default_name or false
end

--- Tab-scoped save: only the current tab's window layout, stored separately
--- under root/.tabs/ so it can't collide with (or show up alongside) full
--- sessions. Does not touch _current/_dirty/metadata — those track the
--- full workspace session, not tab snapshots. The other tabs stay as they are;
--- in this one the tree and the reading copies are shown again, as after `save`.
---@param name string|nil  Explicit name; nil = auto-resolve
---@return boolean ok
---@return string|nil path_or_err
function M.save_tab(name)
  local refused = require("sessions.util.names").refused(name)
  if refused then
    return false, refused
  end
  local cfg = require("sessions.config").cfg
  local dir_ok, dir_err = ensure_dir(cfg.root .. "/.tabs")
  if not dir_ok then
    return false, dir_err
  end
  local tab = api.nvim_get_current_tabpage()
  -- Read before the wipe closes them, like `save` does.
  local tree_state = cfg.restore_tree and require("sessions.treeview").capture() or nil
  local log_views = cfg.restore_logviews and require("sessions.logviews").capture(tab) or nil
  local unlisted = {} ---@type integer[]
  wipe_blacklisted(is_leaving(), tab, unlisted)
  wipe_stale(tab, unlisted)

  -- prefer_current = false: tab snapshots are their own namespace, resolved
  -- straight from project/branch same as before `_current`-preference
  -- shipped for M.save -- see this function's own doc comment.
  local si = resolve(name, true, false)
  local path = cfg.root .. "/.tabs/" .. si.name .. ".vim"
  local save_cwd = fn.getcwd()

  -- Drop "tabpages" for this one save so :mksession only records the
  -- current tab's windows, regardless of the user's configured sessionoptions.
  vim.opt.sessionoptions = strip_tabpages(cfg.sessionoptions)
  local ok, err = write_session(path, save_cwd)
  apply_sessionoptions()
  for _, bufnr in ipairs(unlisted) do
    set_listed(bufnr, true)
  end
  if not is_leaving() then
    if tree_state then
      pcall(require("sessions.treeview").apply, tree_state)
    end
    if log_views then
      pcall(require("sessions.logviews").apply, log_views)
    end
  end
  if not ok then
    return false, err
  end

  if cfg.hooks.on_save then
    pcall(cfg.hooks.on_save, si.name, path)
  end
  require("sessions.util.loaded").mark("tab", path)
  announce("SessionsSavePost", si.name, path, true, save_cwd)

  return true, path
end

---@param name string|nil
---@return boolean ok
---@return string|nil path_or_err
---@return string[]|nil hidden_modified_bufs
---@return string[]|nil stale  Buffers dropped because their file no longer exists
---@see sessions.portable, sessions.state
function M.load(name)
  local cfg = require("sessions.config").cfg
  local si = resolve(name, false) -- load: fall back to the remembered last-loaded, then default_name

  if fn.filereadable(si.path) == 0 then
    return false, "no such session: " .. si.path
  end

  -- the tab that stays is rebuilt: what it held before is not its content anymore
  require("sessions.util.loaded").mark("tab", nil)
  require("sessions.util.loaded").mark("layout", nil)
  apply_sessionoptions()

  -- Collapse windows before sourcing to avoid E445 from the session's `only`/`tabonly`.
  local hidden = modified_buffer_names()
  -- The directory the placeholder is re-anchored to (the session's own `cd` then keeps it).
  local load_cwd = fn.getcwd()
  local strayed ---@type string|nil
  _loading = true
  -- Unsaved buffers are hidden, never given up: without 'hidden' the first `:edit` of the session refuses with E37.
  local hidden_option = vim.o.hidden
  vim.o.hidden = true
  local ok, err = pcall(function()
    leave_float()
    pcall(function()
      vim.cmd("silent! only!")
    end)
    pcall(function()
      vim.cmd("silent! tabonly!")
    end)
    -- `:badd` and `:edit` refuse the file one is in while it has unsaved changes, and that ended the load of any
    -- session it is part of. From an empty buffer (the session wipes it) they find it as it is, changes included.
    if bo.modified then
      vim.cmd("enew")
    end

    local source_path, is_temp = si.path, false
    if cfg.relative_paths or next(cfg.root_remap) then
      source_path, is_temp =
        require("sessions.portable").prepare_for_load(si.path, load_cwd, cfg.root_remap)
    end

    local sourced, source_err
    sourced, source_err, strayed = source_watched(function()
      return source_session(source_path, si.path, #hidden > 0)
    end)
    if is_temp then
      os.remove(source_path)
    end
    if not sourced then
      error(source_err, 0)
    end
  end)
  vim.o.hidden = hidden_option
  _loading = false
  if not ok then
    _half_loaded = si.name
    return false, err
  end
  _half_loaded = nil
  -- Neovim 0.11 names the opened file (`"a.txt" 1L, 3B`). A message of ours after it does not fit into 'cmdheight' 1,
  -- and `nvim "+Session load <name>"` stopped at "Press ENTER". Drawn here, before anything below has a word to say:
  -- the next message takes the place of that line (`:messages` keeps it).
  vim.cmd.redraw()
  _strayed = strayed and si.name or nil
  if strayed then
    require("sessions.util.notify").create("[sessions]").warn(
      ("'%s' belongs to %s, but the load ended in %s: the autosave writes over no session until you save by hand"):format(
        si.name,
        strayed,
        fn.getcwd(-1, -1)
      )
    )
  end

  -- Buffers whose file vanished (deleted/moved) since this session was
  -- saved source back as blank "[New]" buffers under their old name; drop
  -- them before buforder picks up the ordering, which already treats a
  -- buffer absent from the live list as "gone" and skips it gracefully.
  local stale = wipe_stale()

  set_current(si.name)
  require("sessions.state").set_last_loaded(cfg, si.name)

  if cfg.restore_buffer_order then
    require("sessions.buforder").restore(si.path)
  end

  -- After buforder: pin restore needs the final, stable bufnr<->path
  -- mapping buforder.restore() just settled for each tab, not the one
  -- :source alone left vim.t.bufs as.
  if cfg.restore_pinned_buffers then
    require("sessions.pins").restore(si.path)
  end

  -- Last: the tree opens next to the windows the session put back. pcall: a tree that cannot be
  -- shown must not turn a loaded session into a failed load.
  if cfg.restore_tree then
    pcall(require("sessions.treeview").restore, si.path)
  end

  -- After the tree: casedesk's reading copies open in splits of their own.
  if cfg.restore_logviews then
    pcall(require("sessions.logviews").restore, si.path)
  end

  if cfg.hooks.on_load then
    pcall(cfg.hooks.on_load, si.name, si.path)
  end
  -- The chip went with `only` and was not drawn mid-load (see M.loading()):
  -- drawn here, once, for every caller (the pickers, require("sessions").load()).
  require("sessions.chip").refresh()
  announce("SessionsLoadPost", si.name, si.path, false, load_cwd)

  return true, si.path, hidden, stale
end

--- Tab-scoped load: opens a new tab and restores a tab-scoped snapshot
--- into it, leaving every other tab untouched (unlike M.load, which
--- collapses to a single tab). Name is required — unlike full sessions,
--- tab snapshots have no "remembered last" or default_name fallback.
---@param name string  Tab-session name (as passed to M.save_tab)
---@return boolean ok
---@return string|nil path_or_err
---@return string[]|nil stale  Buffers dropped because their file no longer exists
function M.load_tab(name)
  if type(name) ~= "string" or name == "" then
    return false, "tab session name required"
  end

  local cfg = require("sessions.config").cfg
  local path = cfg.root .. "/.tabs/" .. name .. ".vim"

  if fn.filereadable(path) == 0 then
    return false, "no such tab session: " .. path
  end

  apply_sessionoptions()
  local load_cwd = fn.getcwd()
  -- The `:tcd` of the new tab raises `DirChanged`, which forgets the active session. A tab snapshot is no other
  -- workspace: the one that was active stays.
  local active, custom = _current, _current_custom
  _loading = true
  local ok, err = pcall(function()
    vim.cmd("tabnew")

    local source_path, is_temp = path, false
    if cfg.relative_paths or next(cfg.root_remap) then
      source_path, is_temp =
        require("sessions.portable").prepare_for_load(path, load_cwd, cfg.root_remap)
    end

    local sourced, source_err = source_session(source_path, path, false, true)
    if is_temp then
      os.remove(source_path)
    end
    if not sourced then
      error(source_err, 0)
    end
  end)
  _loading = false
  if not ok then
    pcall(function()
      vim.cmd("tabclose")
    end)
    _current, _current_custom = active, custom
    return false, err
  end
  _current, _current_custom = active, custom
  vim.cmd.redraw() -- see M.load(): the line with the opened file makes room for the next message
  require("sessions.util.loaded").mark("tab", path) -- the new tab

  -- Scoped to this tab: unlike M.load, load_tab promises every other tab
  -- stays untouched, so a stale buffer still shown in one of them must be
  -- left alone rather than force-deleted out from under its window.
  local stale = wipe_stale(api.nvim_get_current_tabpage())

  if cfg.hooks.on_load then
    pcall(cfg.hooks.on_load, name, path)
  end
  require("sessions.chip").refresh() -- not drawn mid-load, see M.load()
  announce("SessionsLoadPost", name, path, true, load_cwd)

  return true, path, stale
end

---Resolve what `M.load(nil)` would load, without loading it. Used by the
---`autoload = "ask"` prompt to show the target session name up front.
---@return Sessions.Info info
---@return boolean exists
function M.peek()
  local si = resolve(nil, false)
  return si, fn.filereadable(si.path) == 1
end

---@return string[]  Absolute paths to .vim session files
function M.list()
  local cfg = require("sessions.config").cfg
  if not is_dir(cfg.root) then
    return {}
  end
  return require("sessions.util.listing").files(cfg.root, ".vim")
end

---@return string[]  Absolute paths to .vim tab-session files under root/.tabs/
function M.list_tabs()
  local cfg = require("sessions.config").cfg
  local dir = cfg.root .. "/.tabs"
  if not is_dir(dir) then
    return {}
  end
  return require("sessions.util.listing").files(dir, ".vim")
end

---@param name string
---@return boolean ok
---@return string|nil path_or_err
function M.delete(name)
  local cfg = require("sessions.config").cfg
  local path = cfg.root .. "/" .. name .. ".vim"
  if fn.filereadable(path) == 0 then
    return false, "session not found: " .. name
  end
  -- All asked while the file is there, see `same_session`.
  local state = require("sessions.state")
  local remembered = state.read(cfg).last_loaded
  local was_remembered = same_session(remembered, name)
  local was_current = same_session(_current, name)
  local ours = our_spellings(name)
  local ok = os.remove(path)
  if not ok then
    return false, "failed to delete: " .. path
  end
  require("sessions.meta").make_room(path)
  require("sessions.meta").delete(path)
  require("sessions.buforder").delete(path)
  require("sessions.pins").delete(path)
  require("sessions.treeview").delete(path)
  require("sessions.logviews").delete(path)
  -- Not an error when it fails: a name without a file is passed over by a bare load.
  if was_remembered then
    state.forget(cfg, remembered)
  end
  if was_current then
    _current = nil
  end
  for _, other in ipairs(ours) do
    _ours[other] = nil
  end
  announce_file("SessionsDeletePost", { name = name, path = path })
  return true, path
end

---@internal
---What a session consists of besides its file, each with `rename(old_path, new_path) -> ok, err`.
local COMPANIONS = {
  "sessions.meta",
  "sessions.buforder",
  "sessions.pins",
  "sessions.treeview",
  "sessions.logviews",
}

---@internal
---Give the session file, its sidecars and the remembered last-loaded pointer the new name: all of them, or none. A
---step that fails takes back the ones before it, so a session is never left without what belongs to it, nor the
---pointer at a name that is gone.
---@param old_name string
---@param new_name string
---@param old_path string
---@param new_path string
---@return boolean ok
---@return string|nil err
local function move_session(old_name, new_name, old_path, new_path)
  local cfg = require("sessions.config").cfg
  ---@type (fun(from: string, to: string): boolean, string|nil)[]
  local moves = { require("lib.nvim.cross.fs.mutate").rename_file }
  for _, module in ipairs(COMPANIONS) do
    moves[#moves + 1] = require(module).rename
  end

  local pointed = same_session(require("sessions.state").read(cfg).last_loaded, old_name)
  local done, ok, err = 0, true, nil
  for i, move in ipairs(moves) do
    ok, err = move(old_path, new_path)
    if not ok then
      break
    end
    done = i
  end
  if ok and pointed then
    ok, err = require("sessions.state").set_last_loaded(cfg, new_name)
    if not ok then
      err = "the remembered session could not be updated: " .. tostring(err)
    end
  end
  if ok then
    return true, nil
  end

  for i = done, 1, -1 do
    local back, back_err = moves[i](new_path, old_path)
    if not back then
      err = ("%s; and not everything could be put back: %s"):format(err, tostring(back_err))
    end
  end
  return false, err
end

---@param old_name string
---@param new_name string
---@return boolean ok
---@return string|nil path_or_err
function M.rename(old_name, new_name)
  local cfg = require("sessions.config").cfg
  local old_path = cfg.root .. "/" .. old_name .. ".vim"
  local new_path = cfg.root .. "/" .. new_name .. ".vim"

  if fn.filereadable(old_path) == 0 then
    return false, "session not found: " .. old_name
  end
  -- A new spelling of the name is not another session in the way.
  local respelled = old_name ~= new_name and same_session(old_name, new_name)
  local names = require("sessions.util.names")
  local refused = names.refused(new_name) or (not respelled and names.side_file(new_name))
  if refused then
    return false, refused
  end
  if fn.filereadable(new_path) == 1 and not respelled then
    return false, "session already exists: " .. new_name
  end

  local was_current = same_session(_current, old_name)
  local ours = our_spellings(old_name)
  require("sessions.meta").make_room(old_path)
  require("sessions.meta").make_room(new_path)
  local ok, err = move_session(old_name, new_name, old_path, new_path)
  if not ok then
    return false, "rename failed: " .. tostring(err)
  end
  if was_current then
    local dirty = _dirty
    set_current(new_name)
    _dirty = dirty
  end
  for _, other in ipairs(ours) do
    _ours[other] = nil
  end
  _ours[new_name] = ours[1] and true or nil
  announce_file("SessionsRenamePost", {
    old_name = old_name,
    old_path = old_path,
    name = new_name,
    path = new_path,
  })
  return true, new_path
end

---@param name string
---@return Sessions.Meta|nil
function M.metadata(name)
  local cfg = require("sessions.config").cfg
  local path = cfg.root .. "/" .. name .. ".vim"
  return require("sessions.meta").read(path)
end

return M
