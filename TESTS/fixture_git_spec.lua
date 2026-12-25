-- TESTS/fixture_git_spec.lua -- the git calls of the specs (`H.git`) and of the test sheets (`_G.git`) read no global
-- git configuration of the machine. A decoy home with a marked configuration stands in for it.
-- @cache-inputs TESTS/harness.lua TESTS/sheets/

return function(H)
  local dir, cleanup = H.fixture("fixture_git")
  vim.fn.writefile({ "[decoy]", "\tseen = yes" }, dir .. "/.gitconfig")

  local saved = {}
  for _, name in ipairs({ "HOME", "USERPROFILE", "XDG_CONFIG_HOME", "GIT_CONFIG_GLOBAL", "TEMP" }) do
    saved[name] = vim.env[name]
  end
  vim.env.HOME, vim.env.USERPROFILE, vim.env.XDG_CONFIG_HOME = dir, dir, dir
  vim.env.GIT_CONFIG_GLOBAL = nil

  local query = { "config", "--get", "decoy.seen" }
  local control = vim.system(vim.list_extend({ "git" }, query), { cwd = dir, text = true }):wait()
  local spec_ok, spec_seen = pcall(H.git, dir, query)
  dofile(vim.fs.dirname(dir) .. "/sheets/_helpers.lua")
  local sheet_ok, sheet_seen = pcall(_G.git, query, dir)

  for _, name in ipairs({ "HOME", "USERPROFILE", "XDG_CONFIG_HOME", "GIT_CONFIG_GLOBAL", "TEMP" }) do
    vim.env[name] = saved[name]
  end
  cleanup()

  H.eq(vim.trim(control.stdout or ""), "yes", "control: plain git reads the decoy")
  H.falsy(spec_ok, "H.git read the global configuration: " .. tostring(spec_seen))
  H.falsy(sheet_ok, "_G.git of the sheets read the global configuration: " .. tostring(sheet_seen))
end
