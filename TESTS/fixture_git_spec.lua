-- TESTS/fixture_git_spec.lua -- the git calls of the specs (`H.git`) and of the test sheets (`_G.git`) read no git
-- configuration of the machine and follow none of git's pointers. A decoy stands in for both.
-- @cache-inputs TESTS/harness.lua TESTS/sheets/

return function(H)
  local dir, cleanup = H.fixture("fixture_git")
  vim.fn.writefile({ "[decoy]", "\tseen = yes" }, dir .. "/.gitconfig")
  vim.fn.writefile({ "[decoy]", "\tsystem = yes" }, dir .. "/system.gitconfig")

  local names = {
    "HOME",
    "USERPROFILE",
    "XDG_CONFIG_HOME",
    "GIT_CONFIG_GLOBAL",
    "GIT_CONFIG_SYSTEM",
    "GIT_CONFIG_NOSYSTEM",
    "GIT_DIR",
  }
  local saved = {}
  for _, name in ipairs(names) do
    saved[name] = vim.env[name]
  end
  vim.env.HOME, vim.env.USERPROFILE, vim.env.XDG_CONFIG_HOME = dir, dir, dir
  vim.env.GIT_CONFIG_GLOBAL, vim.env.GIT_CONFIG_NOSYSTEM, vim.env.GIT_DIR = nil, nil, nil
  vim.env.GIT_CONFIG_SYSTEM = dir .. "/system.gitconfig"

  local control = vim.system({ "git", "config", "--list" }, { cwd = dir, text = true }):wait()
  -- as in a git hook: the pointer names another repository
  vim.env.GIT_DIR = dir .. "/real/.git"
  local ok, failure = pcall(function()
    dofile(vim.fs.dirname(dir) .. "/sheets/_helpers.lua")
    local calls = {
      ["H.git"] = H.git,
      ["_G.git"] = function(root, args)
        return _G.git(args, root)
      end,
    }
    for label, git in pairs(calls) do
      local work = dir .. "/work" .. (label == "H.git" and "1" or "2")
      vim.fn.mkdir(work, "p")
      git(work, { "init", "-q" })
      H.eq(vim.fn.isdirectory(work .. "/.git"), 1, label .. ": init in the folder it was given")
      H.falsy(
        git(work, { "config", "--list" }):find("decoy.", 1, true),
        label .. " read the machine's git config"
      )
    end
    H.eq(vim.fn.isdirectory(dir .. "/real"), 0, "nothing went where $GIT_DIR points")
  end)

  for _, name in ipairs(names) do
    vim.env[name] = saved[name]
  end
  cleanup()

  local seen = control.stdout or ""
  H.ok(seen:find("decoy.seen=yes", 1, true), "control: plain git reads the decoy global config")
  H.ok(seen:find("decoy.system=yes", 1, true), "control: plain git reads the decoy system config")
  H.ok(ok, tostring(failure))
end
