---@module 'sessions.util.start_argv'
--- Windows looks for a bare program name in the current folder before $PATH, and so do `vim.system` and `jobstart`:
--- a program of that name in a cloned project would be started in place of the installed one. A start takes its
--- argv from here (`lib.nvim.cross.executable.argv`). With an older lib.nvim the argv is unchanged.

---@param argv string[]
---@return string[]
return function(argv)
  local ok, executable = pcall(require, "lib.nvim.cross.executable")
  if ok and type(executable.argv) == "function" then
    return executable.argv(argv)
  end
  return argv
end
