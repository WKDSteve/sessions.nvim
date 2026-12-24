-- TESTS/refusals_spec.lua -- an exit whose autosave was refused says so at the next start, once, and never holds up the
-- exit. The same with real processes: TESTS/sheets/sessions-exit.sheet.lua.

return function(H)
  local config = require("sessions.config")
  local uv = vim.uv
  local dir, cleanup = H.fixture("refusals")
  local root, state = dir .. "/sroot", dir .. "/state"
  vim.cmd("silent! %bwipeout!")
  local stdpath = vim.fn.stdpath
  rawset(vim.fn, "stdpath", function(what)
    return what == "state" and state or stdpath(what)
  end)
  local said, uis = {}, {}
  local notify = H.stub("sessions.util.notify", {
    create = function()
      return { info = function() end, warn = function() end, error = function() end }
    end,
    create_titled = function()
      return {
        info = function() end,
        error = function() end,
        warn = function(msg)
          said[#said + 1] = msg
        end,
      }
    end,
  })
  local list_uis = vim.api.nvim_list_uis
  rawset(vim.api, "nvim_list_uis", function()
    return uis
  end)
  rawset(vim.v, "vim_did_enter", 1)

  ---@return string[]
  local function waiting()
    return require("sessions.util.listing").files(state .. "/sessions.nvim/refused", ".json")
  end
  vim.fn.writefile({ "a" }, dir .. "/a.txt")
  vim.fn.writefile({ "b" }, dir .. "/b.txt")
  ---@param extra table|nil
  local function setup(extra)
    config.setup(vim.tbl_extend("force", {
      root = root,
      branch_aware = false,
      project_aware = false,
      metadata = false,
      autosave = true,
      autosave_name = "work",
      save_last = false,
      chip = { enable = false },
      marks = { enable = false },
      blacklist = { paths = { dir .. "/none/" } },
    }, extra or {}))
  end
  ---One Neovim, from its start to its exit; what it said is in `said`.
  ---@param extra table|nil
  ---@param work fun(core: table)|nil
  ---@param files string[]|nil  its arguments
  local function run(extra, work, files)
    vim.cmd("silent! only! | silent! %bwipeout!")
    said = {}
    setup(extra)
    local core = H.fresh("sessions.core")
    H.fresh("sessions.refusals")
    rawset(vim.v, "argf", files or {})
    H.fresh("sessions.bindings.autocmds").enable()
    rawset(vim.v, "argf", nil)
    local done = false
    vim.schedule(function() -- after what the start has scheduled
      done = true
    end)
    vim.wait(5000, function()
      return done
    end, 5)
    vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/a.txt"))
    if work then
      work(core)
    end
    vim.v.errmsg = ""
    vim.api.nvim_exec_autocmds("VimLeavePre", { group = "SessionsNvim" })
    H.eq(vim.v.errmsg, "", "the exit is silent")
  end
  ---Every way a save can be refused, by what `core.save` answers.
  ---@param answer fun(): any
  ---@return fun(core: table)
  local function answers(answer)
    return function(core)
      core.save = answer
    end
  end

  -- nothing to tell ------------------------------------------------------------------------------------
  run()
  H.eq(#waiting(), 0, "a save that works leaves nothing")
  run(nil, function()
    vim.cmd("silent! %bwipeout!")
  end)
  H.eq(#waiting(), 0, "nor does an exit with no file open")
  run({ blacklist = { paths = { vim.fs.normalize(vim.fn.fnamemodify(dir, ":p")) } } })
  H.eq(#waiting(), 0, "nor one with files of an excluded folder only")
  run(nil, nil, { dir .. "/a.txt" })
  H.eq(#waiting(), 0, "nor a look at one file")
  local refuse = answers(function()
    return false, "broken"
  end)
  run({ autosave = false }, refuse)
  run({ autosave_name = false }, refuse)
  H.eq(#waiting(), 0, "nor an autosave that is off")

  -- told by the next one, once ---------------------------------------------------------------------------
  local function half(core)
    vim.fn.writefile({ "throw 'half'" }, root .. "/bad.vim")
    H.falsy(core.load("bad"))
    vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/a.txt"))
  end
  run(nil, half)
  H.eq(#waiting(), 1, "a refused one is remembered")
  run() -- nobody at the screen
  H.eq(#said, 0, "a headless start does not say it")
  H.eq(#waiting(), 1, "and leaves it for the next")
  uis = { {} }
  run()
  H.eq(#said, 1, "the next start with a screen says it")
  H.contains(said[1] or "", "'work' was not saved on exit (")
  H.contains(said[1] or "", "failed half-way")
  H.eq(#waiting(), 0, "it is forgotten then")
  local health, warned = vim.health, {}
  local function noop() end
  vim.health = {
    start = noop,
    ok = noop,
    info = noop,
    error = noop,
    warn = function(msg)
      warned[#warned + 1] = msg
    end,
  }
  local function in_health()
    warned = {}
    require("sessions.health").check()
    return #vim.tbl_filter(function(msg)
      return msg:find("was not saved on exit", 1, true) ~= nil
    end, warned)
  end
  H.eq(in_health(), 1, ":checkhealth has it as long as this Neovim is open")
  run()
  H.eq(#said, 0, "and the one after says nothing")
  H.eq(in_health(), 0)

  -- a screen that comes later (the plugin is loaded before the UI is there)
  run(nil, refuse)
  uis = {}
  run(nil, function()
    vim.api.nvim_exec_autocmds("UIEnter", { group = "SessionsNvim" })
    vim.wait(5000, function()
      return #said > 0
    end, 5)
  end)
  H.eq(#said, 1, "UIEnter says it")
  H.contains(said[1] or "", "broken")

  -- every reason, one per exit ----------------------------------------------------------------------------
  run(
    nil,
    answers(function()
      error("a plugin\nraises")
    end)
  )
  H.eq(#waiting(), 1, "an error is a reason as well")
  H.contains(H.read(waiting()[1]), "a plugin raises")
  H.eq(in_health(), 1, "waiting ones are in :checkhealth too")
  run({ save_last = true }, refuse)
  H.eq(#waiting(), 2, "autosave and snapshot of one exit are one message")
  run({ autosave = false, save_last = true }, refuse)
  H.eq(#waiting(), 3, "the snapshot alone counts, too")
  vim.fn.writefile({ "x" }, dir .. "/file")
  run({ root = dir .. "/file/below" })
  H.eq(#waiting(), 4, "a folder that cannot be made")

  -- several exits: none writes over another, and all are there -----------------------------------------------
  uis = { {} }
  run()
  H.eq(#said, 1, "one message for all of them")
  H.contains(said[1] or "", "and 3 more")
  H.excludes(said[1] or "", "\n", "in one line")
  H.eq(in_health(), 4)
  H.eq(#waiting(), 0)
  -- one that another Neovim took meanwhile, and a file that is none
  local refusals = require("sessions.refusals")
  H.ok(refusals.remember("a", "one"))
  H.ok(refusals.remember("b", "two"))
  H.eq(#waiting(), 2, "the same second, the same process: two files")
  local taken = waiting()[1]
  local remove = os.remove
  rawset(os, "remove", function(path)
    if path == taken then
      remove(path)
    end
    return remove(path)
  end)
  said = {}
  refusals.tell(function(msg)
    said[#said + 1] = msg
  end)
  rawset(os, "remove", remove)
  H.eq(#said, 1)
  H.excludes(said[1] or "", "more", "each is told by one of them only")
  vim.fn.writefile({ "{" }, state .. "/sessions.nvim/refused/1.json")
  said = {}
  refusals.tell(function(msg)
    said[#said + 1] = msg
  end)
  H.eq(#said, 0, "a broken file is dropped")
  H.eq(#waiting(), 0)

  -- a state folder that cannot be written does not hold up the exit
  state = dir .. "/file"
  run(nil, refuse)
  local mkdirp = H.stub("lib.nvim.fs.mkdirp", function()
    error("no")
  end)
  run(nil, refuse)
  mkdirp()

  vim.health = health
  rawset(vim.fn, "stdpath", stdpath)
  rawset(vim.api, "nvim_list_uis", list_uis)
  rawset(vim.v, "vim_did_enter", nil)
  vim.api.nvim_del_augroup_by_name("SessionsNvim")
  notify()
  for _, name in ipairs({ "refusals", "core", "bindings.autocmds" }) do
    H.fresh("sessions." .. name)
  end
  vim.cmd("silent! %bwipeout!")
  H.ok(uv.fs_stat(dir) ~= nil)
  cleanup()
end
