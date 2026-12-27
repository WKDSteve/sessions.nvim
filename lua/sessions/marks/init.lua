---@module 'sessions.marks'
--- An ordered list of files you keep coming back to, with a cursor position
--- per file and a small set of *pinned* entries that survive a reset.
---
--- This is what a harpoon list is, minus the plugin. Its store is a JSON
--- file under the session root, one per *scope*: `"global"` (the default)
--- is one list for every project -- the same entries wherever Neovim was
--- started, which is what a list of notes, cheatsheets and a config file
--- wants -- and `"project"` keys the list by project root (and branch,
--- when `branch_aware` is on), the way sessions themselves are keyed.
---
--- Three kinds of entry, and the words used for them throughout:
---
---   * a **mark** is any entry in the live list;
---   * a **default** is a path from `marks.defaults` in the config -- the
---     committed set, expanded from `$REPOS_DIR`/`$HOME`/`$NVIM_HOME` (or any named root)
---     segments so the same config works on every machine;
---   * a **pin** is a default added at runtime (`:Session marks pin`),
---     stored machine-locally, never in the config.
---
--- Defaults and pins together are what `defaults sync` tops the list up
--- with and what `defaults reset` rebuilds it from. They are seeded once,
--- the first time the store is created; after that the list is the user's,
--- and nothing re-adds an entry that was deleted on purpose.
---
--- Every mutation writes the store. A cursor position is remembered when a
--- marked buffer is left (`sessions.bindings.autocmds`), debounced so a
--- burst of window switches costs one write.

require("sessions.@types")

---@class SessionsMarks
local M = {}

local uv = vim.uv or vim.loop
local normkey = require("lib.nvim.fs.normkey")
local json = require("lib.nvim.fs.json")
local expand_path = require("lib.nvim.cross.fs.expand_path")
local upward = require("sessions.util.upward")

---@internal
---Graceful fallback if lib.nvim's notify is absent -- see `sessions.util.notify`
---for the shared "create, or fall back" logic.
---@return table
local function notify()
  return require("sessions.util.notify").create("[sessions.marks]")
end

---@internal
---@return Sessions.Config
local function config()
  return require("sessions.config").get()
end

---@internal
---@return Sessions.Marks.Config
local function mcfg()
  return config().marks
end

-- ---------------------------------------------------------------- paths

---@internal
---@param p string
---@return boolean
local function is_absolute(p)
  return p:find("^[/\\]") ~= nil or p:find("^%a:[/\\]") ~= nil
end

---@internal
---Normalized, symlinks resolved when the file exists. `p` is a real path: a `$NAME` in it is a part of the name.
---@param p string
---@return string
local function real_form(p)
  return vim.fs.normalize(uv.fs_realpath(p) or p, { expand_env = false })
end

---Canonical absolute form of a path as a person writes it: `~` and variables expanded (once), normalized, symlinks
---resolved when the file exists. What the store holds.
---@param p string
---@return string
function M.canon(p)
  -- An existing file is taken as it is: `$HOME.md` is a file name, too.
  if is_absolute(p) and uv.fs_realpath(p) then
    return real_form(p)
  end
  -- expand_path, not vim.fn.expand (SEC-34): `p` can be a user-typed
  -- `:SessionsMark add <path>` argument, not a Vim cmdline special.
  return real_form(vim.fn.fnamemodify(expand_path(p), ":p"))
end

---@internal
---The same for a path nobody wrote: a buffer name, an entry of a store. It is not expanded, whether the file still
---exists or not. A relative one, or one with `~`, was put into the store by hand.
---@param p string
---@return string
local function stored_form(p)
  return is_absolute(p) and real_form(p) or M.canon(p)
end

---@internal
---Identity of a path for comparisons: case of a drive letter, slashes and
---symlinks all folded, via lib.nvim's `normkey`.
---@param p string
---@return string
local function key_of(p)
  return normkey(p, { realpath = true })
end

---@internal
---@param p string
---@return boolean
local function is_file(p)
  local st = uv.fs_stat(p)
  return st ~= nil and st.type == "file"
end

---@internal
---The leading variable of a default spec: `$HOME` and `$NVIM_HOME` (this
---plugin's own alias of the config directory) are resolved here; a `$NAME`
---that is a root of lib.nvim's named-roots registry (`$REPOS_DIR`,
---`$NVIM_CONFIG_DIR`, the user's own, those other plugins registered) goes
---through `roots.expand`. Anything else is taken literally. A registry root
---with no value (e.g. `$REPOS_DIR` unset) gives `""`, so the spec is skipped.
---@param sym string
---@return string
local function expand_var(sym)
  if sym == "$HOME" then
    return (uv.os_homedir and uv.os_homedir()) or vim.fn.expand("~")
  elseif sym == "$NVIM_HOME" then
    return vim.fn.stdpath("config")
  end
  local roots = require("lib.nvim.fs.roots")
  local expanded = roots.expand(sym)
  if expanded ~= sym then
    return expanded
  end
  local name = sym:match("^%$([%a_][%w_]*)$") or sym:match("^%${([%a_][%w_]*)}$")
  if name then
    -- status(), not names(): it also lists a configured root without a value
    for _, known in ipairs(roots.status()) do
      if known.name == name then
        return ""
      end
    end
  end
  return sym
end

---Resolve one `marks.defaults` entry -- a list of path segments, or one
---string -- to an absolute path. `""` when the leading variable is unset.
---@param spec string|string[]
---@return string
function M.resolve_spec(spec)
  if type(spec) == "string" then
    return M.canon(expand_var(spec))
  end
  if type(spec) ~= "table" or #spec == 0 then
    return ""
  end
  local head = expand_var(spec[1])
  if head == "" then
    return ""
  end
  local parts = { head }
  for i = 2, #spec do
    parts[#parts + 1] = spec[i]
  end
  return M.canon(vim.fs.joinpath(unpack(parts)))
end

-- ---------------------------------------------------------------- scope

---The scope `M.in_scope` holds while it runs.
---@type string|nil
local held_scope

---Call `fn(...)` with `key` (an earlier answer of `scope_key()`) as the scope, wherever the editor stands by now. For
---what is answered late: a list that was shown belongs to its project, not to that of the tab one has moved to.
---@param key string
---@param fn function
---@return any ...
function M.in_scope(key, fn, ...)
  local before = held_scope
  held_scope = key
  local res = { pcall(fn, ...) }
  held_scope = before
  if not res[1] then
    error(res[2], 0)
  end
  return unpack(res, 2, table.maxn(res))
end

---The key the live list is stored under: `"global"`, or the project (and
---branch) for `marks.scope = "project"`.
---@return string
function M.scope_key()
  if held_scope then
    return held_scope
  end
  local cfg = config()
  if mcfg().scope ~= "project" then
    return "global"
  end
  local cwd = uv.cwd() or vim.fn.getcwd()
  local root
  if upward.is_literal(cwd) then
    -- lib.nvim's `project_key` would answer with the project the variable in the name stands for
    local dotgit = upward.find({ ".git" }, cwd)
    root = normkey(dotgit and vim.fs.dirname(dotgit) or cwd)
  else
    root = require("lib.nvim.fs.project_key")()
  end
  local name = vim.fn.fnamemodify(root, ":t")
  if name == "" then
    name = "root"
  end
  local key = name .. "-" .. vim.fn.sha256(root):sub(1, 8)
  if cfg.branch_aware then
    -- `current_branch_no_spawn()`, not `current_branch()`: this runs off a
    -- debounced BufLeave (bindings/autocmds' flush_context(), roughly
    -- every `context_debounce_ms` while switching buffers), and
    -- current_branch() prefers a real `git` subprocess whenever
    -- lib.nvim.git is installed (which it always is here) -- the same
    -- hot-path cost sessions.chip_text's own "modern" text was found to
    -- have reintroduced on a different call, and fixed the same way.
    local branch = require("sessions.git").current_branch_no_spawn()
    if branch and branch ~= "" then
      key = key .. "-" .. require("sessions.git").sanitize(branch)
    end
  end
  return key
end

---@internal
---@return string
local function store_dir()
  return config().root .. "/marks"
end

---Where the live list of the current scope is stored.
---@return string
function M.store_path()
  return store_dir() .. "/" .. M.scope_key() .. ".json"
end

---Where the machine-local pins are stored (one file, all scopes).
---@return string
function M.pins_path()
  return store_dir() .. "/pins.json"
end

---@internal
---@return string
local function seed_marker_path()
  return store_dir() .. "/.seeded-" .. M.scope_key()
end

-- ---------------------------------------------------------------- store

---@class Sessions.Mark
---@field path string   canonical absolute path
---@field row integer   1-based, last known cursor line
---@field col integer   0-based, last known cursor column

---@internal
---Why the last read of a store failed, by path. A file that is there and cannot be read (locked, denied) is no empty
---list: what was made from that read is not written over it.
---@type table<string, string>
local unread = {}

---@internal
---@param path string
---@return string|nil text  nil: there is no such file, or `unread[path]` says why it could not be read
local function read_text(path)
  unread[path] = nil
  local text, err = require("lib.nvim.fs.read")(path)
  if not text then
    local _, _, code = uv.fs_lstat(path)
    if code ~= "ENOENT" and code ~= "ENOTDIR" then
      unread[path] = tostring(err)
    end
  end
  return text
end

---@internal
---@param text string|nil
---@return any
local function decode(text)
  if not text then
    return nil
  end
  -- a UTF-8 BOM is what PowerShell's `Out-File` puts in front
  return (require("lib.nvim.json").decode((require("lib.lua.strings.core").strip_bom(text))))
end

---@internal
---Whether every entry of a decoded list is one the reader takes. The others are dropped by the next write.
---@param list table
---@param valid fun(entry: any): boolean
---@return boolean
local function all_entries(list, valid)
  for k, entry in pairs(list) do
    if type(k) ~= "number" or not valid(entry) then
      return false
    end
  end
  return true
end

---@internal
---@param p any
---@return boolean
local function is_path(p)
  return type(p) == "string" and p ~= ""
end

---@internal
---Whether `read_items` takes everything a decoded store holds.
---@param data table
---@return boolean
local function is_store(data)
  return type(data.items) == "table"
    and all_entries(data.items, function(it)
      return is_path(type(it) == "table" and it.path or it)
    end)
end

---@internal
---The same for `read_pins`: a list of paths.
---@param data table
---@return boolean
local function is_pins(data)
  return all_entries(data, is_path)
end

---@internal
---@return Sessions.Mark[]
local function read_items()
  local data = decode(read_text(M.store_path()))
  if type(data) ~= "table" or type(data.items) ~= "table" then
    return {}
  end
  local out, seen = {}, {}
  for _, it in ipairs(data.items) do
    local path = type(it) == "table" and it.path or it
    if type(path) == "string" and path ~= "" then
      local k = key_of(path)
      if not seen[k] then
        seen[k] = true
        out[#out + 1] = {
          path = path,
          row = type(it) == "table" and tonumber(it.row) or 1,
          col = type(it) == "table" and tonumber(it.col) or 0,
        }
      end
    end
  end
  return out
end

---@internal
---A store that does not decode reads as an empty list, and the next write would put that in its place: one comma
---too many in a file edited by hand, and the whole list was gone with the next mark. The same goes for a single entry
---the reader drops. Such a file is copied beside itself first (`lib.nvim.fs.quarantine`, no earlier copy is
---overwritten); one that cannot be read or copied is not written over.
---@param path string
---@param is_ours fun(data: table): boolean
---@return boolean ok
---@return string|nil err
local function keep_unreadable(path, is_ours)
  -- the read the new content was made from
  if unread[path] then
    return false, unread[path]
  end
  local text = read_text(path)
  if not text then
    return unread[path] == nil, unread[path]
  end
  local data = decode(text)
  if vim.trim(text) == "" or (type(data) == "table" and is_ours(data)) then
    return true
  end
  local found, quarantine = pcall(require, "lib.nvim.fs.quarantine")
  if not found then
    return false, "it is broken, and lib.nvim.fs.quarantine is missing, update lib.nvim"
  end
  local backup, ok, err = quarantine(path, text)
  if not ok then
    return false, "it is broken and could not be copied: " .. tostring(err)
  end
  notify().warn(("%s was broken, kept as %s"):format(path, vim.fs.basename(backup)))
  return true
end

---@internal
---The refusals of writes nobody asked for that were told already.
---@type table<string, true>
local told = {}

---@internal
---Said to whoever asked for a change that did not get to disk (`write_items` names the reason).
local NOT_WRITTEN = "the list was not written"

---@internal
---@param items Sessions.Mark[]
---@param unasked boolean|nil  a write behind the user's back (cursor positions): say each refusal once
---@return boolean ok
local function write_items(items, unasked)
  vim.fn.mkdir(store_dir(), "p")
  local ok, err = keep_unreadable(M.store_path(), is_store)
  if ok then
    ok, err = json.write(M.store_path(), { version = 1, scope = M.scope_key(), items = items })
  end
  if not ok then
    local msg = "cannot write " .. M.store_path() .. ": " .. tostring(err)
    if not (unasked and told[msg]) then
      told[msg] = true
      notify().error(msg)
    end
  end
  return ok
end

---The live list of the current scope, in order.
---@return Sessions.Mark[]
function M.list()
  return read_items()
end

---@internal
---@param items Sessions.Mark[]
---@param path string
---@return integer|nil index
local function index_of(items, path)
  local k = key_of(path)
  for i, it in ipairs(items) do
    if key_of(it.path) == k then
      return i
    end
  end
  return nil
end

---@internal
---The position of `path`: an entry as the list shows it, or what a person writes for it. The first counts first: the
---file of an entry may be gone, and a `$NAME` in it must not be expanded then.
---@param items Sessions.Mark[]
---@param path string
---@return integer|nil index
local function find_entry(items, path)
  return index_of(items, path) or index_of(items, M.canon(path))
end

---Position of `path` in the live list, or nil.
---@param path string
---@return integer|nil
function M.index(path)
  return find_entry(read_items(), path)
end

-- ---------------------------------------------------------------- pins and defaults

---@internal
---@return string[] pins
---@return string|nil err  there may be more pins than these: the file cannot be read, or not all of it is a list of paths
local function read_pins()
  local text = read_text(M.pins_path())
  if not text then
    return {}, unread[M.pins_path()]
  end
  if vim.trim(text) == "" then
    return {}
  end
  local data = decode(text)
  if type(data) ~= "table" then
    return {}, "it does not decode"
  end
  local out = {}
  for _, p in ipairs(data) do
    if type(p) == "string" and p ~= "" then
      out[#out + 1] = p
    end
  end
  return out, not is_pins(data) and "not every entry is a path" or nil
end

---@internal
---Who wants to know that the pins file was written (`M.on_pins_changed`).
---@type table<integer, fun()>
local pin_listeners = {}
local next_pin_listener = 0

---Call `fn()` after a pin was added or removed. For readers that keep something derived from the pins
---(the sign in a tree view, `sessions.integrations.tree`). A listener that raises is skipped: it must
---not be able to fail a pin that is already written.
---@param fn fun()
---@return fun() remove
function M.on_pins_changed(fn)
  next_pin_listener = next_pin_listener + 1
  local id = next_pin_listener
  pin_listeners[id] = fn
  return function()
    pin_listeners[id] = nil
  end
end

---@internal
---@param pins string[]
---@return boolean
local function write_pins(pins)
  vim.fn.mkdir(store_dir(), "p")
  local ok, err = keep_unreadable(M.pins_path(), is_pins)
  if ok then
    ok, err = json.write(M.pins_path(), pins)
  end
  if not ok then
    notify().error("cannot write " .. M.pins_path() .. ": " .. tostring(err))
  else
    for _, fn in pairs(pin_listeners) do
      pcall(fn)
    end
  end
  return ok
end

---Every default path -- the config's `marks.defaults` in order, then the
---machine-local pins -- absolute and deduplicated. Paths that do not exist
---are kept here (so `is_pinned` still knows them) and skipped by `sync`.
---@return string[] paths
---@return string|nil err  why pins may be missing from it
function M.defaults()
  local out, seen = {}, {}
  local function push(p)
    if p == "" then
      return
    end
    local k = key_of(p)
    if not seen[k] then
      seen[k] = true
      out[#out + 1] = p
    end
  end
  for _, spec in ipairs(mcfg().defaults or {}) do
    push(M.resolve_spec(spec))
  end
  local pins, err = read_pins()
  for _, p in ipairs(pins) do
    push(stored_form(p))
  end
  return out, err
end

---Identity set of every default and pin.
---@return table<string, boolean>
function M.pinned_set()
  local set = {}
  for _, p in ipairs(M.defaults()) do
    set[key_of(p)] = true
  end
  return set
end

---Is `path` a default or a pin?
---@param path string
---@return boolean
function M.is_pinned(path)
  return M.pinned_set()[key_of(path)] == true
end

-- ---------------------------------------------------------------- mutations

---@internal
---The file a path argument names, without checking that it exists: `nil`,
---`""` and a lone `.` all mean the current buffer (a `.` would otherwise
---resolve to the working directory, which is never a markable file).
---@param path string|nil
---@return string|nil abs
---@return string|nil err
local function arg_path(path)
  if type(path) ~= "string" or path == "" or path == "." then
    path = vim.api.nvim_buf_get_name(0)
    if path == "" then
      return nil, "the current buffer has no file name"
    end
    return stored_form(path), nil
  end
  return M.canon(path), nil
end

---@internal
---A path argument (see `arg_path`). Must exist.
---@param path string|nil
---@return string|nil abs
---@return string|nil err
local function resolve_arg(path)
  local abs, aerr = arg_path(path)
  if not abs then
    return nil, aerr
  end
  if not is_file(abs) then
    return nil, "not an existing file: " .. abs
  end
  return abs, nil
end

---Add a file to the list. Already listed: a no-op, unless `front` moves
---it to slot 1. `permanent` also pins it.
---@param path string|nil   nil = current buffer
---@param opts { front?: boolean, permanent?: boolean }|nil
---@return boolean ok
---@return string|nil err
function M.add(path, opts)
  opts = opts or {}
  local abs, err = resolve_arg(path)
  if not abs then
    return false, err
  end
  if opts.permanent then
    local ok, perr = M.pin(abs, { front = opts.front, quiet = true })
    if not ok then
      return false, perr
    end
  end
  local items = read_items()
  local at = index_of(items, abs)
  local row, col = 1, 0
  if at then
    if not opts.front or at == 1 then
      return true, "already listed"
    end
    row, col = items[at].row, items[at].col
    table.remove(items, at)
  end
  local entry = { path = abs, row = row, col = col }
  if opts.front then
    table.insert(items, 1, entry)
  else
    items[#items + 1] = entry
  end
  if not write_items(items) then
    return false, NOT_WRITTEN
  end
  return true, nil
end

---Remove a file from the live list. A default or pin comes back on the
---next `defaults sync`; `unpin` is what makes that stop.
---@param path string|nil
---@return boolean removed
---@return string|nil err
function M.remove(path)
  local abs, aerr = arg_path(path)
  if not abs then
    return false, aerr
  end
  local items = read_items()
  local at = path and index_of(items, path) or index_of(items, abs)
  if not at then
    return false, "not in the list: " .. abs
  end
  table.remove(items, at)
  if not write_items(items) then
    return false, NOT_WRITTEN
  end
  return true, nil
end

---Pin a file: a machine-local default, added to the live list now.
---@param path string|nil
---@param opts { front?: boolean, quiet?: boolean }|nil
---@return boolean ok
---@return string|nil err
function M.pin(path, opts)
  opts = opts or {}
  local abs, err = resolve_arg(path)
  if not abs then
    return false, err
  end
  local pins = read_pins()
  local k = key_of(abs)
  local already = false
  for _, p in ipairs(pins) do
    if key_of(stored_form(p)) == k then
      already = true
      break
    end
  end
  if not already then
    pins[#pins + 1] = abs
    if not write_pins(pins) then
      return false, "cannot write pins"
    end
  end
  local items = read_items()
  local at = index_of(items, abs)
  local written = true
  if not at then
    local entry = { path = abs, row = 1, col = 0 }
    if opts.front then
      table.insert(items, 1, entry)
    else
      items[#items + 1] = entry
    end
    written = write_items(items)
  elseif opts.front and at ~= 1 then
    local entry = table.remove(items, at)
    table.insert(items, 1, entry)
    written = write_items(items)
  end
  if not written then
    return false, "pinned, but " .. NOT_WRITTEN
  end
  return true, already and "already pinned" or nil
end

---Stop treating a file as a default. Only a runtime pin can be unpinned; a
---config default is reported as such. The live entry stays.
---@param path string|nil
---@return boolean ok
---@return string|nil err
function M.unpin(path)
  local abs, aerr = arg_path(path)
  if not abs then
    return false, aerr
  end
  local k = key_of(abs)
  local pins, kept, removed = read_pins(), {}, false
  for _, p in ipairs(pins) do
    if path and key_of(stored_form(p)) == key_of(path) then
      k = key_of(path) -- the pin as the menu shows it, its file possibly gone
    end
  end
  for _, p in ipairs(pins) do
    if key_of(stored_form(p)) == k then
      removed = true
    else
      kept[#kept + 1] = p
    end
  end
  if not removed then
    for _, spec in ipairs(mcfg().defaults or {}) do
      if key_of(M.resolve_spec(spec)) == k then
        return false, "a config default (marks.defaults), not a runtime pin: " .. abs
      end
    end
    return false, "not a pin: " .. abs
  end
  return write_pins(kept), nil
end

---Top up: append every default or pin that is missing from the live list,
---in defaults order. Existing entries are left where they are.
---@return integer added
---@return string|nil err  there was something to add and it was not written
function M.defaults_sync()
  local items = read_items()
  local have = {}
  for _, it in ipairs(items) do
    have[key_of(it.path)] = true
  end
  local added = 0
  for _, p in ipairs(M.defaults()) do
    local k = key_of(p)
    if not have[k] and is_file(p) then
      items[#items + 1] = { path = p, row = 1, col = 0 }
      have[k] = true
      added = added + 1
    end
  end
  if added > 0 and not write_items(items) then
    return 0, NOT_WRITTEN
  end
  return added
end

---Hard reset: the live list becomes exactly the defaults and pins, in that
---order. Cursor positions of entries that stay are kept. Refused while the pins
---cannot all be read: the list would lose the marks of the missing ones.
---@return integer|nil count  nil: nothing was changed
---@return string|nil err
function M.defaults_reset()
  local defaults, err = M.defaults()
  if err then
    return nil, ("%s cannot be used, the list stays as it is: %s"):format(M.pins_path(), err)
  end
  local old = read_items()
  local items = {}
  for _, p in ipairs(defaults) do
    if is_file(p) then
      local at = index_of(old, p)
      items[#items + 1] = { path = p, row = at and old[at].row or 1, col = at and old[at].col or 0 }
    end
  end
  if not write_items(items) then
    return nil, "the list was not written"
  end
  return #items
end

---Replace the live list with `paths`, in that order -- what the editable
---menu hands back. Unknown paths are added, missing ones dropped, cursor
---positions of the survivors kept. Duplicates and blanks are ignored.
---@param paths string[]
---@return Sessions.Mark[] items
---@return boolean written  false: the store is as it was
function M.set_paths(paths)
  local old = read_items()
  local items, seen = {}, {}
  for _, raw in ipairs(paths) do
    local p = vim.trim(raw)
    if p ~= "" then
      -- A line the menu showed is that entry, whether its file still exists or not; any other one was typed.
      local at = index_of(old, p)
      local abs = at and old[at].path or M.canon(p)
      local k = key_of(abs)
      if not seen[k] then
        seen[k] = true
        at = at or index_of(old, abs)
        items[#items + 1] = {
          path = at and old[at].path or abs,
          row = at and old[at].row or 1,
          col = at and old[at].col or 0,
        }
      end
    end
  end
  local written = write_items(items)
  return items, written
end

---Remember the cursor position of several marked files at once: one store
---read and (at most) one write for the whole batch, unlike calling
---`update_context` once per file -- what `bindings.autocmds`' debounced
---`BufLeave` flush needs when the burst it coalesced touched more than one
---marked file, or the "one write" its own docs (and this module's own
---header) promise would only hold for a single-file burst.
---@param updates table<string, { row: integer, col: integer }>
---@return boolean changed
function M.update_contexts(updates)
  if type(updates) ~= "table" or next(updates) == nil then
    return false
  end
  local items = read_items()
  local changed = false
  for path, pos in pairs(updates) do
    local at = index_of(items, stored_form(path))
    if at and (items[at].row ~= pos.row or items[at].col ~= pos.col) then
      items[at].row, items[at].col = pos.row, pos.col
      changed = true
    end
  end
  if changed then
    return write_items(items, true)
  end
  return false
end

---Remember where the cursor was in a marked file. A no-op for a file that
---is not in the list, so it is safe to call from a `BufLeave` on anything.
---@param path string
---@param row integer
---@param col integer
---@return boolean changed
function M.update_context(path, row, col)
  if type(path) ~= "string" or path == "" then
    return false
  end
  return M.update_contexts({ [path] = { row = row, col = col } })
end

-- ---------------------------------------------------------------- navigation

---@internal
---The file an entry or a line of the list stands for. A typed one may say `~`, `$HOME` or a name relative to the
---working directory: the store gets what that means, and so must the editor. An absolute one (and an address) is a
---name as it is.
---@param p string
---@return string
local function file_of(p)
  if is_absolute(p) or p:find("^%a[%w+.-]+://") then
    return p
  end
  return M.canon(p)
end

---`:edit` (or `split`, `vsplit`, `tabedit`) a listed file. `:edit` on the file one is in reads it again, and refuses
---with E37 while it has unsaved changes: there is nothing to open then, only the cursor to move.
---@param cmd string
---@param path string
function M.open_file(cmd, path)
  path = file_of(path)
  local buf = vim.api.nvim_get_current_buf()
  if
    cmd == "edit"
    and vim.bo[buf].modified
    and vim.bo[buf].buftype == ""
    and key_of(vim.api.nvim_buf_get_name(buf)) == key_of(path)
  then
    return
  end
  require("lib.nvim.buffer.open_literal")(path, { cmd = cmd })
end

---Open entry `n` in the current window, cursor at its remembered position.
---@param n integer
---@return boolean ok
---@return string|nil err
function M.select(n)
  local items = read_items()
  local it = items[n]
  if not it then
    return false, ("no mark at %d (%d listed)"):format(n, #items)
  end
  local path = file_of(it.path)
  if not is_file(path) then
    return false, "file is gone: " .. it.path
  end
  M.open_file("edit", path)
  local last = vim.api.nvim_buf_line_count(0)
  pcall(
    vim.api.nvim_win_set_cursor,
    0,
    { math.min(math.max(it.row, 1), last), math.max(it.col, 0) }
  )
  return true, nil
end

-- ---------------------------------------------------------------- seeding and import

---@internal
---Claim the first run for this scope: creates the marker with `O_EXCL`, so
---of two Neovims starting together exactly one seeds.
---@return boolean first
local function claim_first_run()
  vim.fn.mkdir(store_dir(), "p")
  local fd, _, errname = uv.fs_open(seed_marker_path(), "wx", 420)
  if fd then
    uv.fs_close(fd)
    return true
  end
  return errname ~= "EEXIST"
end

---Harpoon v2's data files, newest first. Each is a JSON object keyed by
---harpoon's `settings.key()` value, whose `__harpoon_files` is a list of
---JSON-encoded items.
---@param data_dir string|nil  defaults to `stdpath("data")/harpoon`
---@return string[] paths
function M.harpoon_data_files(data_dir)
  data_dir = data_dir or (vim.fn.stdpath("data") .. "/harpoon")
  local files = {}
  local h = uv.fs_scandir(data_dir)
  if not h then
    return files
  end
  while true do
    local name, typ = uv.fs_scandir_next(h)
    if not name then
      break
    end
    if typ == "file" and name:sub(-5) == ".json" then
      local p = data_dir .. "/" .. name
      local st = uv.fs_stat(p)
      files[#files + 1] = { path = p, mtime = st and st.mtime.sec or 0 }
    end
  end
  table.sort(files, function(a, b)
    return a.mtime > b.mtime
  end)
  local out = {}
  for i, f in ipairs(files) do
    out[i] = f.path
  end
  return out
end

---Read one harpoon bucket out of a data file: the entries under `bucket`
---(compared as normalized paths), decoded. `nil` when the file holds no
---such bucket.
---@param file string
---@param bucket string
---@return { path: string, row: integer, col: integer }[]|nil
function M.read_harpoon_bucket(file, bucket)
  local data = json.read(file)
  if type(data) ~= "table" then
    return nil
  end
  local want = normkey(bucket)
  for key, value in pairs(data) do
    if type(key) == "string" and normkey(key) == want then
      local raw = type(value) == "table" and value.__harpoon_files or nil
      if type(raw) ~= "table" then
        return {}
      end
      local out = {}
      for _, encoded in ipairs(raw) do
        local ok, item = pcall(vim.json.decode, encoded)
        if ok and type(item) == "table" and type(item.value) == "string" then
          local ctx = type(item.context) == "table" and item.context or {}
          out[#out + 1] = {
            path = item.value,
            row = tonumber(ctx.row) or 1,
            col = tonumber(ctx.col) or 0,
          }
        end
      end
      return out
    end
  end
  return nil
end

---@internal
---A path harpoon recorded: a real one, relative to the working directory for most.
---@param p string
---@return string
local function recorded_form(p)
  local here = (uv.cwd() or "") .. "/" .. p
  return not is_absolute(p) and uv.fs_stat(here) and real_form(here) or stored_form(p)
end

---Import a harpoon list into the current scope's live list: harpoon's
---entries in harpoon's order, then whatever was already listed here that
---harpoon did not have. Existing files only.
---@param opts { bucket?: string, data_dir?: string }|nil  bucket defaults to `stdpath("config")`, the key a single-global-list harpoon setup uses
---@return integer imported
---@return string|nil err
function M.import_harpoon(opts)
  opts = opts or {}
  local bucket = opts.bucket or vim.fn.stdpath("config")
  local found
  for _, file in ipairs(M.harpoon_data_files(opts.data_dir)) do
    found = M.read_harpoon_bucket(file, bucket)
    if found then
      break
    end
  end
  if not found then
    return 0, "no harpoon bucket for " .. bucket
  end
  local items, seen = {}, {}
  for _, h in ipairs(found) do
    local abs = recorded_form(h.path)
    local k = key_of(abs)
    if not seen[k] and is_file(abs) then
      seen[k] = true
      items[#items + 1] = { path = abs, row = h.row, col = h.col }
    end
  end
  local imported = #items
  for _, it in ipairs(read_items()) do
    local k = key_of(it.path)
    if not seen[k] then
      seen[k] = true
      items[#items + 1] = it
    end
  end
  if not write_items(items) then
    return 0, NOT_WRITTEN
  end
  return imported, nil
end

---Seed the store the first time it exists for this scope: from harpoon's
---list when `marks.import_harpoon` is on and one is found, else from the
---defaults. Every later call is a no-op.
---@param opts { data_dir?: string, bucket?: string }|nil  passed to `import_harpoon`
---@return string|nil what  "harpoon", "defaults", or nil when nothing happened
function M.seed_once(opts)
  if not claim_first_run() then
    return nil
  end
  -- A list that was not written is not seeded: the next start tries again.
  local function again()
    uv.fs_unlink(seed_marker_path())
    return nil
  end
  if mcfg().import_harpoon ~= false then
    local n, import_err = M.import_harpoon(opts)
    if import_err == NOT_WRITTEN then
      return again()
    end
    if n > 0 then
      M.defaults_sync()
      return "harpoon"
    end
  end
  local _, err = M.defaults_sync()
  if err then
    return again()
  end
  return "defaults"
end

-- ---------------------------------------------------------------- display

---A short label for a path: `<root>/…/<parent>/<file>`.
---@param path string
---@return string
function M.label(path)
  return require("lib.nvim.fs.path_shorten")(path, nil, { style = "label" })
end

---The list as lines for a debug dump.
---@return string[]
function M.debug_lines()
  local items = read_items()
  local pinned = M.pinned_set()
  local lines = {
    ("scope: %s"):format(M.scope_key()),
    ("store: %s"):format(M.store_path()),
    ("items: %d"):format(#items),
  }
  for i, it in ipairs(items) do
    lines[#lines + 1] = ("%3d  %s%s  (%d:%d)"):format(
      i,
      pinned[key_of(it.path)] and "📌 " or "   ",
      M.label(it.path),
      it.row,
      it.col
    )
  end
  return lines
end

return M
