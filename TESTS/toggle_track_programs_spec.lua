-- TESTS/toggle_track_programs_spec.lua -- `toggle-track` reads the flag of the file before it sets it: that question
-- starts no program the repository's own configuration names (`lib.nvim.git`, its switches for a reading call). The
-- program of the throwaway repository only leaves a file in a temporary folder.

return function(H)
  if not pcall(require, "lib.nvim.git.safe") then
    print("n/a  this lib.nvim has no lib.nvim.git.safe: the command stays as it was")
    return
  end
  if vim.fn.has("win32") == 1 then
    print("n/a  the program of the fixture is a shell script")
    return
  end
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("toggle_track_programs")
  config.setup({
    root = dir .. "/sroot",
    branch_aware = false,
    project_aware = false,
    restore_buffer_order = false,
  })
  local root, box = config.get().root, dir .. "/box"
  local marks = box .. "/marks"
  vim.fn.mkdir(root, "p")
  vim.fn.mkdir(marks, "p")

  ---@param name string
  ---@return string path
  local function program(name)
    local path = box .. "/" .. name
    vim.fn.writefile({ "#!/bin/sh", ('echo x > "%s/%s"'):format(marks, name), "exit 1" }, path)
    vim.uv.fs_chmod(path, 493) -- 0755
    return path
  end
  ---The programs that ran since the last call.
  ---@return string
  local function ran()
    local names = {}
    for name in vim.fs.dir(marks) do
      names[#names + 1] = name
    end
    for _, name in ipairs(names) do
      vim.uv.fs_unlink(marks .. "/" .. name)
    end
    table.sort(names)
    return table.concat(names, " ")
  end

  ---@param args string[]
  ---@return string
  local function git(args)
    local res = vim.system(vim.list_extend({ "git", "-C", root }, args), { text = true }):wait()
    H.eq(res.code, 0, table.concat(args, " ") .. ": " .. (res.stderr or ""))
    return res.stdout or ""
  end
  git({ "init", "-q" })
  vim.fn.writefile({ '" a session' }, root .. "/s.vim")
  git({ "add", "--", "s.vim" })
  git({ "config", "core.fsmonitor", program("fsmonitor") })
  git({ "ls-files", "-v" })
  H.eq(ran(), "fsmonitor", "control: plain git runs it")

  local said = {}
  local restore = H.stub("lib.nvim.notify", {
    create = function()
      local function rec(msg)
        said[#said + 1] = tostring(msg)
      end
      return { info = rec, warn = rec, error = rec }
    end,
  })
  -- the second call, `update-index`, is the change the user asked for: it keeps the settings of the repository
  local after_reading
  local real_system = vim.system
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(cmd, ...)
    if vim.tbl_contains(cmd, "update-index") then
      after_reading = ran()
      H.eq(cmd[2], "update-index", "the change is asked for as it was")
    end
    return real_system(cmd, ...)
  end
  package.loaded["sessions.bindings.usercmds"] = nil
  require("sessions.bindings.usercmds").toggle_track("s")
  vim.wait(5000, function()
    return #said > 0
  end, 10)
  vim.system = real_system
  restore()
  package.loaded["sessions.bindings.usercmds"] = nil

  H.contains(said[1] or "nothing said", "marked as skip-worktree", "the flag is set")
  H.eq(after_reading, "", "reading the flag ran no program of the repository")
  cleanup()
end
