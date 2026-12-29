---@module 'sessions.marks.menu'
--- The ways to look at the mark list and pick from it.
---
--- `edit` is the one that can change the list: a floating scratch buffer
--- with one path per line, the pinned ones flagged at end of line. Reorder
--- lines, delete them, paste new ones -- closing the window (or `:w`) hands
--- the lines back to `sessions.marks.set_paths`. Deleting a *pinned* line
--- asks first, because a pin is a thing you decided to keep: keep it in the
--- list after all, drop it from the list only (it returns on the next
--- `defaults sync`), or unpin it too.
---
--- `kit`, `snacks`, `telescope` and `fzf` show the same list with a
--- preview and open an entry in the current window, a split, a vsplit or a
--- tab. `kit` (ui.nvim's `ui.kit.shortlist` -- a promptless list+preview,
--- no fuzzy search: this list rarely holds more than a handful of entries,
--- so there is nothing to search through) needs no picker plugin and is
--- tried first; `auto` then falls through `snacks`/`telescope`/`fzf` (the
--- first one installed) and finally `edit`, which needs nothing at all.
--- Concept and label formatting inspired by ThePrimeagen's harpoon.nvim --
--- thanks!

---@class SessionsMarksMenu
local M = {}

local marks = require("sessions.marks")

---@type string[]
M.KINDS = { "auto", "edit", "kit", "snacks", "telescope", "fzf" }

local NS = vim.api.nvim_create_namespace("sessions_marks_menu")
local HL = "SessionsMarksPin"

---@internal
---Graceful fallback if lib.nvim's notify is absent -- see `sessions.util.notify`
---for the shared "create, or fall back" logic.
---@return table
local function notify()
  return require("sessions.util.notify").create("[sessions.marks]")
end

---@internal
---@return Sessions.Marks.Config
local function mcfg()
  return require("sessions.config").get().marks
end

---@internal
---@param cmd string  edit|split|vsplit|tabedit
---@param path string
---@param pos? { row: integer, col: integer }  # put the cursor here (1-based row, 0-based col) instead of at the mark's remembered position; clamped to the file
local function open_with(cmd, path, pos)
  marks.open_file(cmd, path)
  local last = vim.api.nvim_buf_line_count(0)
  if pos then
    pcall(
      vim.api.nvim_win_set_cursor,
      0,
      { math.min(math.max(pos.row, 1), last), math.max(pos.col, 0) }
    )
    return
  end
  local at = marks.index(path)
  local items = at and marks.list() or nil
  if items and items[at] then
    pcall(vim.api.nvim_win_set_cursor, 0, {
      math.min(math.max(items[at].row, 1), last),
      math.max(items[at].col, 0),
    })
  end
end

---@internal
---Where a list was asked for. The fzf-lua window stays open while another one is entered: a pick belongs to the window it
---was opened from, or nowhere.
---@return fun(cmd: string, path: string)
local function opener_here()
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  return function(cmd, path)
    if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf then
      notify().warn("the window was closed or shows another file by now, not opened: " .. path)
      return
    end
    vim.api.nvim_set_current_win(win)
    open_with(cmd, path)
  end
end

-- ---------------------------------------------------------------- edit menu

---@type { buf: integer|nil, win: integer|nil }
local STATE = { buf = nil, win = nil }

---@internal
local function ensure_highlight()
  if vim.fn.hlexists(HL) == 0 then
    vim.api.nvim_set_hl(0, HL, { link = "DiagnosticVirtualTextWarn", default = true })
  end
end

---@internal
---Flag every line that is a default or pin. `pinned` is passed in rather
---than recomputed here (PERF-93): this runs on every `TextChanged`/
---`TextChangedI` in the edit buffer, i.e. on every keystroke, and
---`marks.pinned_set()` re-reads pins.json and re-resolves every configured
---default (a realpath syscall each) -- work whose result cannot change
---while this transient buffer is open, so the caller computes it once.
---@param buf integer
---@param pinned table<string, boolean>
local function mark_pins(buf, pinned)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  if not next(pinned) then
    return
  end
  local normkey = require("lib.nvim.fs.normkey")
  -- ERR-22: `pin_marker` is validated by config/init.lua's `validate()` only
  -- as "some value" (true in KNOWN, a leaf polymorphic enough that checking
  -- its shape there would duplicate this guard) -- so a non-string here (a
  -- config typo like `pin_marker = {}`) must degrade to the default rather
  -- than reach the `..` below, which errors on anything but a string/number.
  local raw = mcfg().menu and mcfg().menu.pin_marker
  local icon = type(raw) == "string" and raw or "📌 pin"
  for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local path = vim.trim(line)
    if path ~= "" and pinned[normkey(path, { realpath = true })] then
      pcall(vim.api.nvim_buf_set_extmark, buf, NS, i - 1, 0, {
        virt_text = { { "  " .. icon, HL } },
        virt_text_pos = "eol",
        hl_mode = "combine",
      })
    end
  end
end

---@internal
---Buffers with a removal question open: a second apply() for the same buffer waits for the answer.
---@type table<integer, true>
local PENDING = {}

---@internal
---The entries the menu showed when it was opened or last saved, by buffer. What the store holds beyond them was added
---elsewhere meanwhile (another Neovim, `:Session marks add`), not deleted here.
---@type table<integer, table<string, true>>
local SHOWN = {}

---@internal
---The scope each menu buffer shows, as it was when it was opened. The question about a pinned entry is answered
---later: by then the current tab or window may have the directory of another project (`marks.scope = "project"`),
---and the lines would be written over that project's list.
---@type table<integer, string>
local SCOPES = {}

---@internal
---@param items { path: string }[]
---@return table<string, true>
local function keys_of(items)
  local normkey = require("lib.nvim.fs.normkey")
  local out = {}
  for _, it in ipairs(items) do
    out[normkey(it.path, { realpath = true })] = true
  end
  return out
end

---@internal
---The pinned entries that `lines` no longer contain, each confirmed with
---the user through the shared dialog (one question at a time). Calls
---`done(lines, left)` once with the lines to persist -- a declined removal is
---put back. Dismissing a question keeps the entry, and `left` is then true:
---entering another window dismisses it too. Over that window nothing more is
---asked, the entries still to come are kept.
---@param lines string[]
---@param listed Sessions.Mark[]  the list the menu shows, as stored
---@param done fun(lines: string[], left: boolean)
local function confirm_pinned_removals(lines, listed, done)
  local normkey = require("lib.nvim.fs.normkey")
  local pinned = marks.pinned_set()
  if not next(pinned) then
    done(lines, false)
    return
  end
  local present = {}
  for _, line in ipairs(lines) do
    local p = vim.trim(line)
    if p ~= "" then
      present[normkey(p, { realpath = true })] = true
    end
  end
  local leaving = {}
  for _, it in ipairs(listed) do
    local k = normkey(it.path, { realpath = true })
    if pinned[k] and not present[k] then
      present[k] = true
      leaving[#leaving + 1] = it
    end
  end
  if #leaving == 0 then
    done(lines, false)
    return
  end

  local dialog = require("lib.nvim.ui.dialog")
  local i = 0
  local left = false
  local menu_win ---@type integer|nil
  local function step()
    i = i + 1
    local it = leaving[i]
    if not it then
      done(lines, left)
      return
    end
    menu_win = menu_win or vim.api.nvim_get_current_win()
    local function answer(choice)
      if choice == 2 then
        local ok, err = marks.unpin(it.path)
        if not ok then
          notify().warn(tostring(err) .. " -- removed from the list only")
        end
      elseif choice == 3 or choice == 0 then
        lines[#lines + 1] = it.path
      end
      if choice == 0 then
        left = true
        if vim.api.nvim_get_current_win() ~= menu_win then
          for k = i + 1, #leaving do
            lines[#lines + 1] = leaving[k].path
          end
          i = #leaving
        end
      end
      step()
    end
    local asked, err = pcall(
      dialog.choose,
      ("A pinned entry is about to leave the list:\n%s"):format(it.path),
      { "List only", "Unpin too", "Keep it" },
      1,
      answer
    )
    if not asked then
      -- a dialog that raises must not leave the save waiting for ever: it counts as a dismissal
      notify().warn("could not ask about a pinned entry (kept): " .. tostring(err))
      answer(0)
    end
  end
  -- The first question opens on the next loop turn: asked inside the `BufWriteCmd` that called
  -- us, the dialog would lose the focus to the menu window once the write command returns.
  vim.schedule(step)
end

---@internal
---Persist the buffer's lines as the new list. A pinned entry that left the
---list is asked about first, so `done(items, left)` may run after this
---returns (at once when nothing is asked); it runs once, and not at all when
---the buffer is gone or an earlier apply() of it is still waiting for its
---answer. `left`: a question was dismissed instead of answered. `written`:
---false when the store could not be written; the buffer stays modified then.
---@param buf integer
---@param done? fun(items: table[], left: boolean, written: boolean)
local function apply(buf, done)
  if PENDING[buf] or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local scope = SCOPES[buf] or marks.scope_key()
  ---@return Sessions.Mark[]
  local function stored()
    return marks.in_scope(scope, marks.list)
  end
  -- Looked at and left: writing the lines back would undo what another Neovim did to the list meanwhile.
  if not vim.bo[buf].modified then
    if done then
      done(stored(), false, true)
    end
    return
  end
  PENDING[buf] = true
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local before = #lines
  if SHOWN[buf] then
    local here = keys_of(vim.tbl_map(function(line)
      return { path = vim.trim(line) }
    end, lines))
    for _, it in ipairs(stored()) do
      local key = next(keys_of({ it }))
      if key and not SHOWN[buf][key] and not here[key] then
        lines[#lines + 1] = it.path
      end
    end
  end
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local ok, err = pcall(confirm_pinned_removals, lines, stored(), function(out, left)
    PENDING[buf] = nil
    local alive = vim.api.nvim_buf_is_valid(buf)
    -- the answer may come late: only a buffer untouched since the question counts as saved by it
    local untouched = alive and vim.api.nvim_buf_get_changedtick(buf) == tick
    if alive and #out > before then
      -- confirm_pinned_removals() only ever appends a kept pinned path to
      -- the end of `lines` -- write those lines into the BUFFER too, or the
      -- buffer stays out of sync with the store (it still looks like the
      -- entry was removed) and the same "about to leave the list" prompt
      -- fires again on the very next apply(), e.g. a second `:w`, or
      -- leaving the window right after one.
      local kept = {}
      for i = before + 1, #out do
        kept[#kept + 1] = out[i]
      end
      local at = vim.api.nvim_buf_line_count(buf)
      vim.api.nvim_buf_set_lines(buf, at, at, false, kept)
    end
    local items, written = marks.in_scope(scope, marks.set_paths, out)
    -- not written: the list on disk is still the one the menu showed before
    if written then
      SHOWN[buf] = alive and keys_of(items) or nil
      if untouched then
        vim.bo[buf].modified = false
      end
    end
    if done then
      done(items, left, written)
    end
  end)
  if not ok then
    PENDING[buf] = nil
    error(err, 0)
  end
end

---@internal
local function close()
  if STATE.win and vim.api.nvim_win_is_valid(STATE.win) then
    pcall(vim.api.nvim_win_close, STATE.win, true)
  end
  STATE.win = nil
end

---Is the edit menu open?
---@return boolean
function M.is_open()
  return STATE.win ~= nil and vim.api.nvim_win_is_valid(STATE.win)
end

---Open the editable list. Opening it while it is open closes it.
---@return integer|nil buf
function M.open_edit()
  if M.is_open() then
    close()
    return nil
  end
  ensure_highlight()

  local scope = marks.scope_key()
  local items = marks.list()
  local lines = {}
  for i, it in ipairs(items) do
    lines[i] = it.path
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "sessions-marks"
  vim.api.nvim_buf_set_name(buf, "sessions://marks/" .. scope)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = false

  local width = math.max(60, math.min(vim.o.columns - 4, 100))
  local height = math.max(8, math.min(#lines + 2, math.floor(vim.o.lines * 0.6)))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    border = require("sessions.util.border")("rounded"),
    title = (" marks (%s) "):format(scope),
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
  })
  vim.wo[win].number = true
  vim.wo[win].cursorline = true
  STATE.buf, STATE.win = buf, win
  SHOWN = { [buf] = keys_of(items) }
  SCOPES = { [buf] = scope }

  -- Computed once for the lifetime of this menu session, not per keystroke
  -- (PERF-93) -- pins/defaults cannot change from inside this buffer.
  local pinned = marks.pinned_set()
  mark_pins(buf, pinned)

  local group = vim.api.nvim_create_augroup("SessionsMarksMenu", { clear = true })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = group,
    buffer = buf,
    callback = function()
      mark_pins(buf, pinned)
    end,
  })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = group,
    buffer = buf,
    callback = function()
      apply(buf, function(_, _, written)
        if written then
          notify().info("marks saved")
        end
      end)
    end,
  })
  -- Leaving the window is a close: harpoon's menu behaves the same, and a
  -- float that lingers behind the buffer it opened is a nuisance.
  -- While a removal question is open the dialog takes the focus; that is not
  -- leaving the menu, so the autocmd stays armed until the real close.
  vim.api.nvim_create_autocmd({ "BufLeave", "WinClosed" }, {
    group = group,
    buffer = buf,
    callback = function()
      if PENDING[buf] then
        return false
      end
      apply(buf)
      vim.schedule(close)
      return true
    end,
  })

  -- The list is saved either way. Whoever leaves the question about a pinned entry went on to something else: the entry
  -- under the cursor would be opened over that.
  local function open_line(cmd)
    local line = vim.trim(vim.api.nvim_get_current_line())
    apply(buf, function(_, left, written)
      -- the menu stays: what was typed in it is nowhere else
      if not written then
        return
      end
      close()
      if line == "" then
        return
      end
      if left then
        notify().info("marks saved, not opened since the question was left: " .. line)
        return
      end
      open_with(cmd, line)
    end)
  end
  local map = function(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
  end
  map("q", close, "sessions marks: close")
  map("<Esc>", close, "sessions marks: close")
  map("<CR>", function()
    open_line("edit")
  end, "sessions marks: open entry")
  for _, spec in ipairs({ { "<C-v>", "vsplit" }, { "<C-x>", "split" }, { "<C-t>", "tabedit" } }) do
    map(spec[1], function()
      open_line(spec[2])
    end, "sessions marks: open entry in " .. spec[2])
  end
  return buf
end

-- ---------------------------------------------------------------- pickers

---@internal
---@return { path: string, label: string, row: integer, col: integer }[]
local function entries()
  local out = {}
  for i, it in ipairs(marks.list()) do
    out[i] = { path = it.path, label = marks.label(it.path), row = it.row, col = it.col }
  end
  return out
end

---@internal
---A promptless list+preview built on ui.kit -- no external picker plugin
---needed, and no fuzzy-search prompt to type past either, which suits a
---list that rarely holds more than a handful of entries. Preview sits above
---the results (ui.kit's `shortlist` template), both full width, so a path
---label can show more than a picker's narrow results column would leave
---room for.
---@return boolean handled
local function open_kit()
  local ok, kit = pcall(require, "ui.kit")
  if not ok then
    return false
  end
  local path_shorten = require("lib.nvim.fs.path_shorten")
  local normkey = require("lib.nvim.fs.normkey")
  local preview = require("sessions.marks.preview")
  local pinned = marks.pinned_set()
  local items = entries()
  if #items == 0 then
    return false
  end

  local raw = mcfg().menu and mcfg().menu.pin_marker
  local pin_icon = type(raw) == "string" and raw or "📌 pin"

  -- `marks.menu.preview_keys` goes to the kit as it is. Validated only as far as
  -- its shape (`config/init.lua` accepts any value there): anything but a table
  -- or `false` is a config typo and degrades to the kit's own defaults.
  local preview_keys = mcfg().menu and mcfg().menu.preview_keys
  if preview_keys ~= false and type(preview_keys) ~= "table" then
    preview_keys = nil
  end

  local function pin_suffix(path)
    if not pinned[normkey(path, { realpath = true })] then
      return ""
    end
    return "  " .. pin_icon
  end

  local h = kit.shortlist({
    items = items,
    title = ("Marks (%s)"):format(marks.scope_key()),
    -- Blocks interactive edits, same spirit as the standalone
    -- `:Session marks preview` float -- `surface:set_lines()` (used below)
    -- still works, it saves/restores `modifiable` around its own write.
    -- `readonly` is deliberately left alone: unlike the standalone float
    -- (which sets it only once, after its one-time write), this pane is
    -- rewritten on every selection change, and `nvim_buf_set_lines` logs a
    -- W10 warning on a `readonly` buffer even while `modifiable` is
    -- temporarily true -- that would fire on every arrow-key move here.
    preview_bo = { modifiable = false },
    format_item = function(item, width)
      local suffix = pin_suffix(item.path)
      local budget = width - vim.fn.strdisplaywidth(suffix)
      return path_shorten(item.path, math.max(1, budget)) .. suffix
    end,
    render = function(item, surface)
      local lines, truncated = preview.read_lines(item.path)
      if not lines then
        surface:set_lines({ "cannot read " .. item.path })
        return
      end
      if truncated then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "--- preview truncated ---"
      end
      surface:set_lines(lines)
      local ft = vim.filetype.match({ filename = item.path }) or ""
      pcall(vim.api.nvim_set_option_value, "filetype", ft, { buf = surface.bufnr })
      local total = math.max(#lines, 1)
      local row = math.min(math.max(item.row or 1, 1), total)
      pcall(vim.api.nvim_win_set_cursor, surface.winid, { row, math.max(item.col or 0, 0) })
    end,
    on_submit = function(item)
      open_with("edit", item.path)
    end,
    -- <CR> inside the preview: open the file where the preview cursor is, so a
    -- line found by scrolling (or by `/`) is the line you land on.
    on_preview_submit = function(item, _idx, pos)
      open_with("edit", item.path, pos)
    end,
    preview_keys = preview_keys,
    -- harpoon-style 1-9 select the n-th mark, like `:Cases marks`
    number_keys = true,
  })
  if not h then
    return false
  end

  local mo = { buffer = h.results.bufnr, nowait = true }
  for _, spec in ipairs({ { "<C-v>", "vsplit" }, { "<C-x>", "split" }, { "<C-t>", "tabedit" } }) do
    vim.keymap.set("n", spec[1], function()
      local item = h.current_item()
      h.close()
      if item then
        open_with(spec[2], item.path)
      end
    end, mo)
  end
  return true
end

---@internal
---@return boolean handled
local function open_snacks()
  local ok, snacks = pcall(require, "snacks")
  if not ok or type(snacks.picker) ~= "table" then
    return false
  end
  local items = {}
  for i, e in ipairs(entries()) do
    items[i] = {
      idx = i,
      file = e.path,
      pos = { e.row, e.col },
      text = e.label .. " " .. e.path,
      label = e.label,
    }
  end
  snacks.picker.pick({
    source = "sessions_marks",
    title = "Marks (" .. marks.scope_key() .. ")",
    items = items,
    format = function(item)
      return { { ("%2d  "):format(item.idx), "SnacksPickerIdx" }, { item.label, "Normal" } }
    end,
    confirm = function(picker, item)
      picker:close()
      if item then
        open_with("edit", item.file)
      end
    end,
    actions = {
      marks_split = function(picker, item)
        picker:close()
        if item then
          open_with("split", item.file)
        end
      end,
      marks_vsplit = function(picker, item)
        picker:close()
        if item then
          open_with("vsplit", item.file)
        end
      end,
      marks_tab = function(picker, item)
        picker:close()
        if item then
          open_with("tabedit", item.file)
        end
      end,
    },
    win = {
      input = {
        keys = {
          ["<C-x>"] = { "marks_split", mode = { "n", "i" } },
          ["<C-v>"] = { "marks_vsplit", mode = { "n", "i" } },
          ["<C-t>"] = { "marks_tab", mode = { "n", "i" } },
        },
      },
    },
  })
  return true
end

---@internal
---@return boolean handled
local function open_telescope()
  if not pcall(require, "telescope") then
    return false
  end
  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  pickers
    .new({}, {
      prompt_title = "Marks (" .. marks.scope_key() .. ")",
      finder = finders.new_table({
        results = entries(),
        entry_maker = function(e)
          return {
            value = e,
            display = e.label,
            ordinal = e.label .. " " .. e.path,
            path = e.path,
            lnum = e.row,
          }
        end,
      }),
      sorter = conf.generic_sorter({}),
      previewer = conf.file_previewer({}),
      attach_mappings = function(pb, map)
        -- What is selected in THIS picker, nil until its list is there. action_state.get_selected_entry() is one global
        -- for all pickers and still names the entry of the last one until then.
        local function selected_entry()
          local picker = action_state.get_current_picker(pb)
          return picker and picker:get_selection()
        end

        local function with(cmd)
          return function()
            local e = selected_entry()
            actions.close(pb)
            if e then
              open_with(cmd, e.path)
            end
          end
        end
        actions.select_default:replace(with("edit"))
        for _, mode in ipairs({ "i", "n" }) do
          map(mode, "<C-v>", with("vsplit"))
          map(mode, "<C-x>", with("split"))
          map(mode, "<C-t>", with("tabedit"))
        end
        return true
      end,
    })
    :find()
  return true
end

---@internal
---@return boolean handled
---The path behind the tab of an fzf menu line `label<Tab>path`, or nil. The separator was a NUL once, and that
---failed twice: LuaJIT ends a pattern at an embedded NUL (`line:match("\0(.*)$")` matched the empty string, so a
---pick named no file), and fzf hands the line to the preview command on its command line, which ends at a NUL
---(the previewer saw the label only). A tab survives both; a label or a path holds none.
---Exposed for the spec; not API.
---@param line string|nil
---@return string|nil
function M._fzf_path(line)
  local at = type(line) == "string" and line:find("\t", 1, true) or nil
  local p = at and line:sub(at + 1) or nil
  return p ~= "" and p or nil
end

---@internal
---The previewer of the fzf-lua menu. fzf shows the label (`--with-nth=1`) but hands the whole line `label<Tab>path`
---to the previewer, and fzf-lua's builtin one reads a file name out of the whole line -- under a shortened label
---there is none, so its pane stayed empty. This one is the builtin file previewer reading the path behind the
---tab (and the mark's line). An fzf-lua without the previewer class falls back to `"builtin"`.
---Exposed for the spec; not API.
---@param at table<string, { row?: integer, col?: integer }> mark position by path
---@return string|table spec for fzf-lua's `previewer` option
function M._fzf_previewer(at)
  local ok, builtin = pcall(require, "fzf-lua.previewer.builtin")
  local base = ok and type(builtin) == "table" and builtin.buffer_or_file or nil
  if type(base) ~= "table" or type(base.extend) ~= "function" then
    return "builtin"
  end
  local Marks = base:extend()
  ---@param entry_str string
  ---@return table
  function Marks:entry_to_file(entry_str) -- luacheck: no unused args
    local p = M._fzf_path(entry_str) or entry_str
    local pos = at[p] or {}
    return { path = p, line = pos.row or 1, col = (pos.col or 0) + 1 }
  end
  local function ctor()
    return Marks
  end
  -- Both names: fzf-lua merges its builtin previewer's defaults into this table, and those carry a `_new` of their
  -- own, which it asks before `_ctor`.
  return { _new = ctor, _ctor = ctor }
end

local function open_fzf()
  local ok, fzf = pcall(require, "fzf-lua")
  if not ok then
    return false
  end
  local lines = {}
  local at = {} ---@type table<string, { row?: integer, col?: integer }>
  for i, e in ipairs(entries()) do
    lines[i] = ("%s\t%s"):format(e.label, e.path)
    at[e.path] = { row = e.row, col = e.col }
  end
  local open_there = opener_here()
  local function act(cmd)
    return function(selected)
      local p = M._fzf_path(selected[1])
      if p then
        open_there(cmd, p)
      end
    end
  end
  fzf.fzf_exec(lines, {
    prompt = "Marks> ",
    fzf_opts = { ["--with-nth"] = "1", ["--delimiter"] = "\t" },
    previewer = M._fzf_previewer(at),
    actions = {
      ["default"] = act("edit"),
      ["ctrl-x"] = act("split"),
      ["ctrl-v"] = act("vsplit"),
      ["ctrl-t"] = act("tabedit"),
    },
  })
  return true
end

---`order` with the engine set in pickers.nvim in front, when this plugin has a list for it
---(`lib.nvim.pick.auto`; a lib.nvim without it keeps the order of this plugin).
---@param order string[]
---@return string[]
local function auto_order(order)
  local has_pick, pick = pcall(require, "lib.nvim.pick")
  if has_pick and type(pick.auto) == "function" then
    return pick.auto(order, { listed = true })
  end
  return order
end

---The list of an engine (`lib.nvim.pick` names).
---@type table<string, fun(): boolean>
local OPENERS = {
  kit = open_kit,
  snacks = open_snacks,
  telescope = open_telescope,
  ["fzf-lua"] = open_fzf,
}

---Open the list in `kind`, or in the configured/first available UI.
---@param kind string|nil  one of `M.KINDS`
function M.open(kind)
  kind = kind or (mcfg().menu and mcfg().menu.ui) or "auto"
  if #marks.list() == 0 and kind ~= "edit" then
    notify().info("no marks yet -- `:Session marks add`, or `:Session marks menu edit`")
    return
  end
  if kind == "edit" then
    M.open_edit()
    return
  end
  -- "auto": the plugin's own order, with the engine set in pickers.nvim in front
  if kind == "auto" then
    for _, engine in ipairs(auto_order({ "kit", "snacks", "telescope", "fzf-lua" })) do
      local open = OPENERS[engine]
      if open and open() then
        return
      end
    end
  elseif kind == "kit" then
    if open_kit() then
      return
    end
    notify().warn("ui.nvim not available -- opening the edit menu")
  elseif kind == "snacks" then
    if open_snacks() then
      return
    end
    notify().warn("snacks.nvim not available -- opening the edit menu")
  elseif kind == "telescope" then
    if open_telescope() then
      return
    end
    notify().warn("telescope.nvim not available -- opening the edit menu")
  elseif kind == "fzf" then
    if open_fzf() then
      return
    end
    notify().warn("fzf-lua not available -- opening the edit menu")
  end
  M.open_edit()
end

return M
