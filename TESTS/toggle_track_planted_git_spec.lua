-- TESTS/toggle_track_planted_git_spec.lua -- Windows looks for a bare program name in the current folder before $PATH.
-- `toggle-track` starts the git of $PATH, never a git.exe that lies in the project. No program is started here.

return function(H)
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("toggle_track_planted_git")
  config.setup({
    root = dir .. "/sroot",
    branch_aware = false,
    project_aware = false,
    restore_buffer_order = false,
  })
  local root = config.get().root
  vim.fn.mkdir(root .. "/.git", "p")
  vim.fn.writefile({ '" a session' }, root .. "/s.vim")
  vim.fn.writefile({}, root .. "/git.exe")

  local said = {}
  local restore_notify = H.stub("lib.nvim.notify", {
    create = function()
      local function rec(msg)
        said[#said + 1] = tostring(msg)
      end
      return { info = rec, warn = rec, error = rec }
    end,
  })
  local restore_git = H.stub("lib.nvim.git", {
    run_async = function(_, _, on_done)
      on_done({ code = 0, stdout = "H s.vim" })
    end,
  })
  local real_system, real_cwd = vim.system, vim.fn.getcwd()
  package.loaded["sessions.bindings.usercmds"] = nil
  local toggle_track = require("sessions.bindings.usercmds").toggle_track
  vim.api.nvim_set_current_dir(root)

  local cmd
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(argv, _, on_exit)
    cmd = argv
    on_exit({ code = 0, stdout = "" })
  end
  toggle_track("s")
  H.ok(
    vim.wait(5000, function()
      return #said > 0
    end, 10),
    "the change is reported"
  )
  local expected = require("lib.nvim.cross.executable").argv0("git")
  H.eq(cmd[1], expected, "the program is the one of $PATH")
  if vim.fn.has("win32") == 1 then
    H.ok(cmd[1]:find("^%a:[/\\]") ~= nil, "with its full path: " .. cmd[1])
    H.ok(
      not vim.startswith(vim.fs.normalize(cmd[1]), vim.fs.normalize(root) .. "/"),
      "not the file of the project"
    )
  end
  H.eq(cmd[2], "update-index", "the arguments are as they were")

  -- a git that cannot be started is said, not raised
  said = {}
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function()
    error("ENOENT: no such file or directory")
  end
  H.ok(pcall(toggle_track, "s"), "a missing git raises nothing")
  H.eq(said[1], "git command failed", "and is reported")

  vim.system = real_system
  vim.api.nvim_set_current_dir(real_cwd)
  restore_git()
  restore_notify()
  package.loaded["sessions.bindings.usercmds"] = nil
  cleanup()
end
