-- TESTS/sheets/_own_git.lua -- the environment for the git calls of specs and sheets: an empty global file of their
-- own and no system file, so that nothing of the machine's git setup (signing key, global hooks) has a say in a
-- throwaway repository, and none of git's pointers: a run from a git hook has `$GIT_DIR`, and a fixture's commit would
-- go to the real repository. Not a sheet (`testing.sheet` only reads *.sheet.lua).

local DROPPED = {
  GIT_DIR = true,
  GIT_WORK_TREE = true,
  GIT_INDEX_FILE = true,
  GIT_COMMON_DIR = true,
  GIT_OBJECT_DIRECTORY = true,
  GIT_NAMESPACE = true,
  GIT_CONFIG = true,
  GIT_CONFIG_COUNT = true,
  GIT_CONFIG_PARAMETERS = true,
}

---@return table<string, string> env the whole environment for `vim.system` with `clear_env = true`
return function()
  local file = vim.fn.tempname() .. "-gitconfig"
  vim.fn.writefile({}, file)
  local env = {}
  for name, value in pairs(vim.fn.environ()) do
    if not DROPPED[name:upper()] then
      env[name] = value
    end
  end
  env.GIT_CONFIG_GLOBAL, env.GIT_CONFIG_NOSYSTEM = file, "1"
  return env
end
