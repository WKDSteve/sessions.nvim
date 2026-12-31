-- Live check with the REAL lazy.nvim (TESTS/sheets/_lazy_init.lua): `nvim "+Session load main"` while the notification
-- plugin of the config is not there yet; a stand-in takes `vim.notify` over at `VeryLazy`. Three starts, each a real
-- quit and a real new editor with its UI there from the start, as in a terminal, `cmdheight` 1: chip off, chip on, and
-- without ui.nvim, where the message goes to whatever `vim.notify` is at that moment. Everything a person can see is
-- read: the floats, `:messages`, the command line and what the stand-in got. `sessions-startup-load` checks the toasts
-- on every system. lazy.nvim is what is installed on this machine; a reported skip without it. No feature.

-- `_G.seen()`: the texts on the screen and in the messages, one per entry.
local SEEN = [[
function _G.seen()
  local out = {}
  local function add(where, text)
    if vim.trim(text) ~= "" then
      out[#out + 1] = where .. ": " .. vim.trim(text)
    end
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local cfg = vim.api.nvim_win_get_config(w)
    if cfg.relative ~= "" then
      local title = ""
      for _, part in ipairs(type(cfg.title) == "table" and cfg.title or {}) do
        title = title .. (type(part) == "table" and part[1] or part)
      end
      add("float", title .. " | " .. _G.text(vim.api.nvim_win_get_buf(w)))
    end
  end
  for _, line in ipairs(vim.split(vim.fn.execute("messages"), "\n")) do
    add("messages", line)
  end
  for _, n in ipairs(_G.notified) do
    add("notify", n.text)
  end
  local last = ""
  for col = 1, vim.o.columns do
    last = last .. vim.fn.screenstring(vim.o.lines, col)
  end
  add("command line", last)
  return out
end

---The chip of sessions.nvim: a float with the project and the branch, nothing else.
function _G.is_chip(text)
  return text:find("^float: | [^\n]*myrepo\n[^\n]*main$") ~= nil
end

---An error that shows the texts when one is not prefixed (Neovim's own aside, and the chip in the start with it).
function _G.only_prefixed(texts)
  for _, text in ipairs(texts) do
    local chip = vim.g.sheet_lazy == "startup-chip" and _G.is_chip(text)
    -- Neovim 0.11 itself says `"a.txt" 1L, 2B` for the file the session opens
    local file_info = text:find('^[%l ]+: "a.txt" %d+L, %d+B$') ~= nil
    if not chip and not file_info and not text:find("[sessions] ", 1, true) then
      error("without the prefix: " .. vim.inspect(texts), 0)
    end
  end
  return true
end
]]

---@param mode string  of _lazy_init.lua
---@return string[] args
local function start(mode)
  return { "--cmd", "let g:sheet_lazy = '" .. mode .. "'", "+Session load main" }
end

local steps = {
  {
    lua = SEEN .. [[_G.repo("myrepo")
    vim.cmd.edit("a.txt")
    vim.cmd("Session save main")
    vim.cmd("Session save-tab work")]],
    note = "a saved session `main` and a saved tab `work`",
  },
  { expect = [[_G.stored("main.vim")]] },
}

local LOADED = [[_G.has(table.concat(_G.first, " / "), "[sessions] loaded: ")]]
local CHIP =
  [[_G.is_chip(_G.first[1] or "") and not table.concat(_G.first):find("loaded:", 1, true)]]
local modes = {
  { "startup", "chip off", LOADED },
  { "startup-chip", "chip on", CHIP },
  { "startup-no-ui", "without ui.nvim", LOADED },
}
for i = 1, #modes do
  local mode, what, says = modes[i][1], modes[i][2], modes[i][3]
  local more = {
    { restart = true, args = start(mode), note = "nvim +Session load main, " .. what },
    { lua = SEEN .. "_G.first = _G.seen()", note = "what a person sees first" },
    { wait = [[vim.tbl_contains(_G.order, "notify")]], timeout = 5000 },
    {
      expect = [[_G.in_order("sessions", "VimEnter", "VeryLazy", "notify")]],
      note = "the notification plugin came after the load",
    },
    {
      expect = [[_G.current() == "main" and _G.same(_G.shown(), { "a.txt" })]],
      note = "the session is loaded",
    },
    { expect = [[_G.only_prefixed(_G.first)]], note = "nothing without [sessions]" },
    { expect = [[_G.only_prefixed(_G.seen())]], note = "nor after the plugin came" },
    { expect = says, note = "and the load was shown" },
  }
  for j = 1, #more do
    steps[#steps + 1] = more[j]
  end
end

-- the same for a tab snapshot, without ui.nvim
local tab = {
  {
    restart = true,
    args = { "--cmd", "let g:sheet_lazy = 'startup-no-ui'", "+Session load-tab work" },
    note = "nvim +Session load-tab work, without ui.nvim",
  },
  { lua = SEEN .. "_G.first = _G.seen()", note = "what a person sees first" },
  { expect = [[_G.same(_G.shown(), { "a.txt" })]], note = "the tab is loaded" },
  { expect = [[_G.only_prefixed(_G.first)]], note = "nothing without [sessions]" },
  {
    expect = [[_G.has(table.concat(_G.first, " / "), "[sessions] tab session loaded: ")]],
    note = "and the load was shown",
  },
}
for j = 1, #tab do
  steps[#steps + 1] = tab[j]
end

return {
  id = "sessions.lazy-startup-live",
  title = "sessions.nvim: with the real lazy.nvim and a late notification plugin, nvim +Session load <name> shows nothing without [sessions]",
  task = "sessions.nvim/startup-load-notify-without-prefix",
  minit = "TESTS/sheets/_lazy_init.lua",
  ui = "before-enter",
  sizes = { { rows = 24, cols = 250 } },
  args = { "--cmd", "let g:sheet_lazy = 'startup'" },
  requires = {
    { lua = "_G.lazy_found == true", reason = "lazy.nvim is not installed here" },
    { lua = "_G.H.add_deps('ui.nvim')", reason = "ui.nvim is not beside this repository" },
  },
  steps = steps,
}
