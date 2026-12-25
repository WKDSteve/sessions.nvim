---@module 'sessions.health'
---@brief :checkhealth report: Neovim/API prerequisites, lib.nvim (a hard dependency)
---@description
--- status, current configuration, and registered commands.

---@class SessionsHealth
local M = {}

---Run the sessions.nvim :checkhealth report.
---@see sessions.core
function M.check()
  vim.health.start("sessions.nvim")

  -- Neovim version
  if vim.fn.has("nvim-0.11") == 1 then
    vim.health.ok("Neovim >= 0.11")
  else
    vim.health.error("Neovim 0.11+ required (by lib.nvim)", { "Upgrade Neovim to 0.11+" })
  end

  -- vim.json (used for metadata)
  if vim.json and vim.json.encode then
    vim.health.ok("vim.json available (metadata enabled)")
  else
    vim.health.warn("vim.json unavailable — metadata will be disabled")
  end

  -- libuv
  if vim.uv or vim.loop then
    vim.health.ok("libuv available (" .. (vim.uv and "vim.uv" or "vim.loop") .. ")")
  else
    vim.health.error("libuv not found -- session read/write will fail")
  end

  -- vim.system (Neovim 0.10+, used for git operations)
  if vim.system then
    vim.health.ok("vim.system available (Neovim 0.10+)")
  else
    vim.health.info("vim.system unavailable — git ops fall back to vim.fn.system")
  end

  -- setup called
  if vim.g.loaded_sessions_nvim then
    vim.health.ok("plugin loaded (setup() called)")
  else
    vim.health.info("plugin not loaded (call require('sessions').setup())")
  end

  -- lib.nvim: required for the :Session/:LastSession commands (built on
  -- lib.nvim.bindings.usercmd.composer); notify/map/git submodules stay soft-guarded.
  vim.health.start("sessions.nvim — lib.nvim")

  local lib_composer_ok = pcall(require, "lib.nvim.bindings.usercmd.composer")
  if lib_composer_ok then
    vim.health.ok("lib.nvim found — :Session/:LastSession available")
  else
    vim.health.error(
      "lib.nvim not found — :Session/:LastSession will fail to load",
      { 'Install "WKDSteve/lib.nvim"' }
    )
  end

  local lib_notify_ok = pcall(require, "lib.nvim.notify")
  if lib_notify_ok then
    vim.health.ok("lib.nvim.notify available (enhanced notifications)")
  else
    vim.health.info("lib.nvim.notify not found — using vim.notify fallback")
  end

  local lib_map_ok = pcall(require, "lib.nvim.bindings.keymap")
  if lib_map_ok then
    vim.health.ok("lib.nvim.bindings.keymap available (enhanced keymaps)")
  else
    -- Unlike lib.nvim.notify above, sessions.bindings.keymaps has no
    -- fallback for this submodule (bare require) -- it only ever runs when
    -- `cfg.keymaps` is configured, but once it is, a missing submodule
    -- throws instead of degrading.
    vim.health.warn(
      "lib.nvim.bindings.keymap not found -- there is no fallback: "
        .. "setup({ keymaps = {...} }) will throw if this submodule is missing",
      { "Update lib.nvim to a checkout that includes lib.nvim.bindings.keymap" }
    )
  end

  local lib_portable_ok = pcall(require, "lib.nvim.fs.portable")
  if lib_portable_ok then
    vim.health.ok("lib.nvim.fs.portable available (relative_paths)")
  else
    vim.health.warn(
      "lib.nvim.fs.portable not found -- there is no fallback: "
        .. "saving a session throws while it is missing",
      { "Update lib.nvim to a checkout that includes lib.nvim.fs.portable" }
    )
  end

  local lib_git_ok = pcall(require, "lib.nvim.git")
  if lib_git_ok then
    vim.health.ok("lib.nvim.git available (branch detection)")
  else
    vim.health.info("lib.nvim.git not found — using git CLI fallback")
  end

  local ui_kit_ok = pcall(require, "ui.kit")
  if ui_kit_ok then
    vim.health.ok(
      'ui.nvim found — autoload = "ask" uses ui.kit.confirm; marks.menu.ui = "kit" available'
    )
  else
    vim.health.info(
      'ui.nvim not found — autoload = "ask" uses a hand-rolled float fallback; '
        .. 'marks.menu.ui = "kit" falls back to "edit"'
    )
  end

  if pcall(require, "which-key") then
    vim.health.ok("which-key available (keymap group label registered)")
  else
    vim.health.info("which-key not found (optional; keymap `desc` fields still work standalone)")
  end

  local snacks_ok = pcall(require, "snacks")
  local telescope_ok = pcall(require, "telescope")
  -- the backend the list opens: the first of its order that is installed
  local backend
  local has_picker, picker = pcall(require, "sessions.picker")
  for _, name in ipairs(has_picker and picker.engines() or { "snacks", "telescope" }) do
    if (name == "snacks" and snacks_ok) or (name == "telescope" and telescope_ok) then
      backend = name
      break
    end
  end
  if backend == "snacks" then
    vim.health.ok("snacks.nvim found — :SessionLoad uses Snacks.picker")
  elseif backend == "telescope" then
    vim.health.ok("telescope.nvim found — :SessionLoad uses Telescope")
  else
    vim.health.info(
      "neither snacks.nvim nor telescope.nvim found — :SessionLoad will error until one is installed"
    )
  end

  if pcall(require, "fzf-lua") then
    vim.health.ok('fzf-lua found — marks.menu.ui = "fzf" available')
  else
    vim.health.info('fzf-lua not installed — marks.menu.ui = "fzf" is unavailable')
  end

  -- Asked without loading them: saving a session never loads either.
  local req_ok, req = pcall(require, "lib.nvim.require")
  if req_ok and req.installed then
    if req.installed("filetree", { repo = "filetree.nvim" }) then
      vim.health.ok("filetree.nvim found — a session keeps the state of its own file tree")
    else
      vim.health.info(
        "filetree.nvim not installed (optional) — sessions do not restore a file tree"
      )
    end
    if req.installed("casedesk", { repo = "casedesk.nvim" }) then
      vim.health.ok("casedesk.nvim found — a session keeps its open log views")
    else
      vim.health.info("casedesk.nvim not installed (optional) — no log views to restore")
    end
  end

  -- configuration
  vim.health.start("sessions.nvim — configuration")

  local cfg_ok, cfg_mod = pcall(require, "sessions.config")
  if not cfg_ok then
    vim.health.error("sessions.config failed to load")
    return
  end

  local cfg = cfg_mod.get()

  if type(cfg_mod.issues) == "function" then
    local setup_issues = cfg_mod.issues()
    if #setup_issues > 0 then
      for _, msg in ipairs(setup_issues) do
        vim.health.warn(msg)
      end
    else
      vim.health.ok("setup() options: no unknown keys, nothing invalid")
    end
  end

  vim.health.info("root: " .. cfg.root)
  vim.health.info("default_name: " .. cfg.default_name)
  vim.health.info("branch_aware: " .. tostring(cfg.branch_aware))
  vim.health.info("project_aware: " .. tostring(cfg.project_aware))
  vim.health.info("autoload: " .. tostring(cfg.autoload))
  vim.health.info("autosave: " .. tostring(cfg.autosave))
  vim.health.info("save_last: " .. tostring(cfg.save_last))
  vim.health.info("metadata: " .. tostring(cfg.metadata))
  vim.health.info("restore_buffer_order: " .. tostring(cfg.restore_buffer_order))

  -- Check root accessibility
  local uv = vim.uv or vim.loop
  local st = uv.fs_stat(cfg.root)
  if st and st.type == "directory" then
    vim.health.ok("session root exists: " .. cfg.root)
    local sessions = require("sessions.core").list()
    vim.health.info(("%d session(s) stored"):format(#sessions))
  else
    vim.health.info("session root does not exist yet (will be created on first save): " .. cfg.root)
  end

  -- sessionoptions sanity
  local opts = cfg.sessionoptions
  if opts and opts ~= "" then
    vim.health.ok("sessionoptions: " .. opts)
  else
    vim.health.warn("sessionoptions is empty", { "Set vim.o.sessionoptions or cfg.sessionoptions" })
  end

  -- commands
  vim.health.start("sessions.nvim — commands")
  if vim.fn.exists(":Session") == 2 then
    vim.health.ok(
      ":Session registered (save, save-timestamp, load, delete, stale, delete-stale, rename, list, "
        .. "current, chip-toggle, toggle-track, save-tab, load-tab, save-layout, load-layout, marks)"
    )
  else
    vim.health.info(":Session not found (call setup() first)")
  end
  if vim.fn.exists(":LastSession") == 2 then
    vim.health.ok(":LastSession registered")
  else
    vim.health.info(":LastSession not found (call setup() first)")
  end
  if vim.fn.exists(":SessionLoad") == 2 then
    vim.health.ok(":SessionLoad registered")
  else
    vim.health.info(":SessionLoad not found (call setup() first)")
  end

  -- Guarded by the same `lib_composer_ok` checked above: without it this is
  -- exactly the missing-dependency branch already reported as an error a few
  -- lines up, and calling straight into a module that failed to `require`
  -- would crash the whole `:checkhealth` report instead of degrading to the
  -- warning already issued. BUG, now fixed: this used to run unconditionally.
  if lib_composer_ok then
    require("lib.nvim.bindings.usercmd.composer").checkhealth("Session")
  end

  -- marks
  vim.health.start("sessions.nvim — marks")
  local mc = cfg.marks
  if not (mc and mc.enable) then
    vim.health.info(
      "marks off (marks.enable = false) — :Session marks and its keymaps are inactive"
    )
    return
  end
  local marks_ok, marks = pcall(require, "sessions.marks")
  if not marks_ok then
    vim.health.error("sessions.marks failed to load: " .. tostring(marks))
    return
  end
  vim.health.info(("scope: %s (%s)"):format(mc.scope, marks.scope_key()))
  vim.health.info("store: " .. marks.store_path())
  local items = marks.list()
  local defaults = marks.defaults()
  local missing = {}
  for _, p in ipairs(defaults) do
    if not (uv.fs_stat(p) or {}).type then
      missing[#missing + 1] = p
    end
  end
  vim.health.ok(("%d mark(s) listed, %d default(s)/pin(s)"):format(#items, #defaults))
  if #missing > 0 then
    vim.health.warn(
      ("%d default(s) point at no file and are skipped by sync:"):format(#missing),
      missing
    )
  end
  local ui = mc.menu and mc.menu.ui or "auto"
  vim.health.info(
    ("menu: %s; select_key: %s; preview_key: %s"):format(
      ui,
      tostring(mc.select_key),
      tostring(mc.preview_key)
    )
  )
  if mc.import_harpoon ~= false then
    local files = marks.harpoon_data_files()
    if #files > 0 then
      vim.health.info(
        ("harpoon data present (%d file(s)) — :Session marks import-harpoon can take it over"):format(
          #files
        )
      )
    end
  end
end

return M
