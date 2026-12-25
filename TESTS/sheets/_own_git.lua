-- TESTS/sheets/_own_git.lua -- the environment for the git calls of specs and sheets: an empty global file of their
-- own and no system file, so that nothing of the machine's git setup (signing key, global hooks) has a say in a
-- throwaway repository. Not a sheet (`testing.sheet` only reads *.sheet.lua).

---@return table<string, string> env for `vim.system`, merged over the editor's own
return function()
  local file = vim.fn.tempname() .. "-gitconfig"
  vim.fn.writefile({}, file)
  return { GIT_CONFIG_GLOBAL = file, GIT_CONFIG_NOSYSTEM = "1" }
end
