-- TESTS/sheets/_lazy_init.lua -- a small lazy.nvim config, the `minit` of the sheets sessions-lazy-*-live. Not a sheet.
-- It stands for what a config does and TESTS/minimal_init.lua does not: a plugin manager that resets the runtimepath,
-- loads sessions.nvim at the start (docs/installation.md: needed for `nvim +LastSession`), and the other
-- plugins at the event `VeryLazy`, which comes after `VimEnter` and so after the session was loaded.
--
-- lazy.nvim and which-key.nvim are looked up like the pickers of `sessions-picker-live` (`add_live`, _helpers.lua) and
-- are only read; root, lock file, state and cache of lazy.nvim are in the sandbox of the child editor, nothing is
-- installed, updated or checked. Without lazy.nvim this file does nothing and the sheet's `requires` makes it a skip.
--
-- A sheet chooses with `--cmd "let g:sheet_lazy = '<mode>'"`; without it: the tree (filetree.nvim, testing.nvim).
--   startup          chip off, a stand-in for a notification plugin comes at VeryLazy
--   startup-chip     the same with the chip of ui.nvim
--   startup-no-ui    the same without ui.nvim: the message goes to `vim.notify` of that moment
--   which-key        which-key.nvim comes at VeryLazy, sessions.nvim has keymaps below <leader>h
--
-- What the steps read: `_G.order`, the names in the order the plugins were set up, with "VimEnter" and "VeryLazy".

local this = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")
local dir = vim.fs.dirname(vim.fs.normalize(this))
local deps = dofile(vim.fs.dirname(dir) .. "/minimal_init.lua").deps
local H = dofile(dir .. "/_helpers.lua")
_G.H = H
_G.persistent()

local mode = vim.g.sheet_lazy or "tree"
local tree = mode == "tree"
if not H.add_live("lazy.nvim") then
  return
end
_G.lazy_found = true

_G.order = {}
local function came(name)
  _G.order[#_G.order + 1] = name
end

---The names of `_G.order` were set up in this order, each once (plugins of one event come in any order); an error that
---shows the order otherwise.
---@param ... string
---@return boolean
function _G.in_order(...)
  local last = 0
  for _, name in ipairs({ ... }) do
    local at
    for i, got in ipairs(_G.order) do
      if got == name then
        assert(not at, name .. " came twice: " .. table.concat(_G.order, ", "))
        at = i
      end
    end
    if not at or at < last then
      error(("%s is not in its place: %s"):format(name, table.concat(_G.order, ", ")), 0)
    end
    last = at
  end
  return true
end
vim.api.nvim_create_autocmd("VimEnter", {
  callback = function()
    came("VimEnter")
  end,
})
vim.api.nvim_create_autocmd("User", {
  pattern = "VeryLazy",
  callback = function()
    came("VeryLazy")
  end,
})

vim.g.mapleader = " "
if tree then
  vim.o.laststatus = 0
  vim.o.ruler = false
  vim.env.TESTING_TRUST = "1"
else
  -- As in a config: more messages than fit stop the start. Without ui.nvim the toast is a message, and Neovim 0.11
  -- names the opened file in a second one.
  vim.o.cmdheight = mode == "startup-no-ui" and 2 or 1
end

---What the stand-in for a notification plugin got: `{ text }`.
_G.notified = {}
local function late_backend()
  vim.notify = function(msg)
    _G.notified[#_G.notified + 1] = { text = tostring(msg) }
  end
end

---The folder of a plugin under the plugin's own name. lazy.nvim tells by the folder's name which plugin a `require`
---found; a git worktree has another one, and its setup would not run then. Such a folder gets a link in the sandbox.
---@param name string
---@param path string
---@return string
local function named(name, path)
  path = vim.fs.normalize(path)
  if vim.fs.basename(path) == name then
    return path
  end
  local links = vim.fn.stdpath("data") .. "/sheet/plugins"
  local link = links .. "/" .. name
  if not vim.uv.fs_lstat(link) then
    vim.fn.mkdir(links, "p")
    assert(vim.uv.fs_symlink(path, link, { dir = true, junction = true }))
  end
  return link
end

local specs = {
  { name = "lib.nvim", dir = named("lib.nvim", deps["lib.nvim"]), lazy = true },
  {
    name = "sessions.nvim",
    dir = named("sessions.nvim", _G.ROOT),
    lazy = false,
    config = function()
      came("sessions")
      require("sessions").setup(_G.options({
        chip = { enable = mode == "startup-chip", timeout_ms = 60000 },
        keymaps = mode == "which-key" and { save = "<leader>hs", load = "<leader>hl" } or nil,
      }))
    end,
  },
}
if deps["ui.nvim"] and mode ~= "startup-no-ui" then
  specs[#specs + 1] = { name = "ui.nvim", dir = named("ui.nvim", deps["ui.nvim"]), lazy = true }
end
if tree and deps["filetree.nvim"] then
  specs[#specs + 1] = {
    name = "filetree.nvim",
    dir = named("filetree.nvim", deps["filetree.nvim"]),
    event = "VeryLazy",
    cmd = "Filetree",
    config = function()
      came("filetree")
      _G.tree_setup()
    end,
  }
  specs[#specs + 1] = {
    name = "testing.nvim",
    dir = named("testing.nvim", deps["testing.nvim"]),
    event = "VeryLazy",
    config = function()
      came("testing")
      require("testing").setup({})
    end,
  }
end
if mode:find("^startup") then
  specs[#specs + 1] = {
    name = "late-notify",
    dir = vim.fn.stdpath("data") .. "/sheet/late-notify",
    event = "VeryLazy",
    config = function()
      came("notify")
      late_backend()
    end,
  }
  vim.fn.mkdir(vim.fn.stdpath("data") .. "/sheet/late-notify", "p")
end
if mode == "which-key" and H.add_live("which-key.nvim") then
  specs[#specs + 1] = {
    name = "which-key.nvim",
    dir = named("which-key.nvim", _G.live_dirs["which-key.nvim"]),
    event = "VeryLazy",
    config = function()
      came("which-key")
      require("which-key").setup({ delay = 0, icons = { mappings = false } })
    end,
  }
end

require("lazy").setup(specs, {
  root = vim.fn.stdpath("data") .. "/lazy",
  lockfile = vim.fn.stdpath("data") .. "/sheet/lazy-lock.json",
  local_spec = false,
  pkg = { enabled = false },
  rocks = { enabled = false },
  install = { missing = false },
  checker = { enabled = false },
  change_detection = { enabled = false },
  readme = { enabled = false },
  -- the harness calls testing.nvim's modules in this editor; set up as a plugin it is only at VeryLazy
  performance = { rtp = { paths = { deps["testing.nvim"] } } },
})
