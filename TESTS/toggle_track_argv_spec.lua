-- TESTS/toggle_track_argv_spec.lua -- the git that `toggle-track` starts itself goes through
-- `lib.nvim.cross.executable.argv`, so that Windows cannot take a git.exe of the current folder for the installed one.

return function(H)
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("toggle_track_argv")
  config.setup({
    root = dir .. "/sroot",
    branch_aware = false,
    project_aware = false,
    restore_buffer_order = false,
  })
  local root = config.get().root
  vim.fn.mkdir(root .. "/.git", "p")
  vim.fn.writefile({ '" a session' }, root .. "/s.vim")

  local saved_executable, system = package.loaded["lib.nvim.cross.executable"], vim.system
  package.loaded["lib.nvim.cross.executable"] = {
    argv = function(argv)
      local out = vim.list_extend({}, argv)
      out[1] = "resolved/" .. argv[1]
      return out
    end,
  }
  local changed, said = nil, 0
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(cmd, _, on_exit)
    if vim.tbl_contains(cmd, "update-index") then
      changed = cmd[1]
    end
    if on_exit then
      on_exit({ code = 0, signal = 0, stdout = "H s.vim", stderr = "" })
    end
    return { wait = function() end, kill = function() end }
  end
  local restore = H.stub("lib.nvim.notify", {
    create = function()
      local function rec()
        said = said + 1
      end
      return { info = rec, warn = rec, error = rec }
    end,
  })

  local ok, err = pcall(function()
    package.loaded["sessions.bindings.usercmds"] = nil
    require("sessions.bindings.usercmds").toggle_track("s")
    vim.wait(5000, function()
      return said > 0
    end, 10)
  end)

  vim.system = system
  package.loaded["lib.nvim.cross.executable"] = saved_executable
  package.loaded["sessions.bindings.usercmds"] = nil
  restore()
  cleanup()
  if not ok then
    error(err, 0)
  end
  H.eq(changed, "resolved/git", "the change takes the resolved git")
end
