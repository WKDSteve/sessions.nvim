-- TESTS/toggle_track_name_spec.lua -- `toggle-track` on a session whose name git would read as a pattern: the flag
-- asked for is that of this file, not of the neighbour the pattern matches.

return function(H)
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("toggle_track_name")
  config.setup({
    root = dir .. "/sroot",
    branch_aware = false,
    project_aware = false,
    restore_buffer_order = false,
  })
  local root = config.get().root
  vim.fn.mkdir(root, "p")

  ---@param args string[]
  ---@return string
  local function git(args)
    local res = vim.system(vim.list_extend({ "git", "-C", root }, args), { text = true }):wait()
    H.eq(res.code, 0, table.concat(args, " ") .. ": " .. (res.stderr or ""))
    return res.stdout or ""
  end
  git({ "init", "-q" })
  for _, name in ipairs({ "s1.vim", "s[12].vim" }) do
    vim.fn.writefile({ '" a session' }, root .. "/" .. name)
  end
  git({ "--literal-pathspecs", "add", "--", "s1.vim", "s[12].vim" })
  -- `s1.vim` sorts first and carries the flag already
  git({ "update-index", "--skip-worktree", "--", "s1.vim" })

  local said = {}
  local restore = H.stub("lib.nvim.notify", {
    create = function()
      local function rec(msg)
        said[#said + 1] = tostring(msg)
      end
      return { info = rec, warn = rec, error = rec }
    end,
  })
  package.loaded["sessions.bindings.usercmds"] = nil
  require("sessions.bindings.usercmds").toggle_track("s[12]")
  vim.wait(5000, function()
    return #said > 0
  end, 10)
  restore()
  package.loaded["sessions.bindings.usercmds"] = nil

  H.contains(said[1] or "nothing said", "marked as skip-worktree", "the file had no flag yet")
  local flags = git({ "ls-files", "-v" })
  H.contains(flags, "S s[12].vim", "and has it now")
  H.contains(flags, "S s1.vim", "the neighbour keeps its own")
  cleanup()
end
