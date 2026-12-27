-- TESTS/load_tab_cwd_spec.lua -- a tab session brings its directory into its own tab, not into the whole editor.
--
-- The script of a tab snapshot holds a global `:cd`. It moved every tab without a directory of its own, the active
-- session was forgotten, and the exit autosave wrote the workspace over the session of the folder the snapshot was
-- saved in.

return function(H)
  local core = require("sessions.core")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("load_tab_cwd")
  local home = vim.fn.getcwd()
  local root = dir .. "/sroot"
  local options = "buffers,curdir,tabpages,winsize,help,folds"

  ---@param sessionoptions string
  local function setup(sessionoptions)
    config.setup({
      root = root,
      branch_aware = false,
      project_aware = false,
      metadata = false,
      autosave = false,
      autoload = false,
      sessionoptions = sessionoptions,
      blacklist = { paths = { dir .. "/none/" } },
    })
  end
  setup(options)
  require("sessions.bindings.autocmds").enable()

  local function clear()
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    vim.cmd("silent! %bwipeout!")
  end

  ---@param path string
  ---@return string
  local function real(path)
    return vim.fs.normalize(vim.uv.fs_realpath(path) or path, { expand_env = false })
  end

  vim.fn.mkdir(dir .. "/here", "p")
  vim.fn.writefile({ "here" }, dir .. "/here/h.txt")
  vim.env.SNAPDIR = "elsewhere"
  -- a plain folder, and one whose name reads like a variable (its `cd` is written another way)
  local folders = { "there", "$SNAPDIR" }
  for _, name in ipairs(folders) do
    vim.fn.mkdir(dir .. "/" .. name, "p")
    vim.fn.writefile({ name }, dir .. "/" .. name .. "/t.txt")
  end

  ---`:cd` by the real name: what a variable stands for is not expanded again.
  ---@param path string
  local function cd(path)
    vim.env.SESSIONS_SPEC_DIR = path
    vim.api.nvim_set_current_dir("$SESSIONS_SPEC_DIR")
    vim.env.SESSIONS_SPEC_DIR = nil
  end

  ---The directory the snapshot is saved in, then the workspace in `here`, then the load.
  ---@param snapshot string
  ---@param folder string
  local function load_from(snapshot, folder)
    clear()
    cd(dir .. "/" .. folder)
    vim.cmd("edit t.txt")
    H.ok(core.save_tab(snapshot))

    clear()
    cd(dir .. "/here")
    vim.cmd("edit h.txt")
    H.ok(core.save("work"))
    local ok, err = core.load_tab(snapshot)
    H.ok(ok, ("load_tab %s: %s"):format(folder, tostring(err)))
  end

  ---@param label string
  local function check(label)
    H.eq(real(vim.fn.getcwd(-1, -1)), real(dir .. "/here"), label .. ": the editor did not move")
    H.eq(real(vim.fn.getcwd(-1, 1)), real(dir .. "/here"), label .. ": nor did the first tab")
    H.eq(core.current(), "work", label .. ": the active session is the same")
    H.eq(vim.api.nvim_get_current_line() ~= "", true, label .. ": the snapshot's file is shown")
  end

  for i, folder in ipairs(folders) do
    load_from("snap" .. i, folder)
    check(folder)
    H.eq(real(vim.fn.getcwd(0, 0)), real(dir .. "/" .. folder), folder .. ": the new tab is in it")
    H.eq(vim.api.nvim_get_current_line(), folder, folder .. ": and shows its file")
  end

  -- with `sesdir` the script changes to the folder of the snapshot file
  setup("buffers,sesdir,tabpages,winsize,help,folds")
  load_from("snapsesdir", "there")
  check("sesdir")

  clear()
  vim.env.SNAPDIR = nil
  vim.api.nvim_set_current_dir(home)
  cleanup()
end
