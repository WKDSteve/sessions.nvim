-- TESTS/save_named_overwrite_spec.lua -- `:Session save-tab <name>` and `save-layout <name>` replace a snapshot that
-- is there only after a yes, unless it is the one this tab holds; `!` does not ask.
--
-- Driven through the real `:Session` command; the user interface and the question are stand-ins.

---@param H table harness from TESTS/harness.lua
return function(H)
  local api = vim.api
  local config = require("sessions.config")
  local dialog = require("lib.nvim.ui.dialog")

  local dir, cleanup = H.fixture("save-named")
  config.setup({ root = dir .. "/sroot", branch_aware = false, project_aware = false })
  local root = config.get().root

  local real = { ask = dialog.ask, uis = api.nvim_list_uis, notify = vim.notify }
  local asked, answer, ui = {}, false, true
  dialog.ask = function(opts)
    asked[#asked + 1] = opts
    opts.on_answer(answer)
  end
  api.nvim_list_uis = function()
    return ui and { {} } or {}
  end
  vim.notify = function() end
  H.fresh("sessions.bindings.usercmds").enable()

  local function content(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
  end

  local ok, err = pcall(function()
    vim.cmd("silent! only!")
    for _, case in ipairs({
      { sub = "save-tab", load = "load-tab", kind = "tab", file = root .. "/.tabs/work.vim" },
      {
        sub = "save-layout",
        load = "load-layout",
        kind = "layout",
        file = root .. "/layouts/work.json",
      },
    }) do
      local what = case.sub
      local function reset(yes, has_ui)
        vim.fn.mkdir(vim.fs.dirname(case.file), "p")
        local f = assert(io.open(case.file, "wb"))
        f:write("old")
        f:close()
        vim.t["sessions_" .. case.kind .. "_file"] = nil
        asked, answer, ui = {}, yes, has_ui ~= false
      end
      local function save(bang)
        vim.cmd(("Session%s %s work"):format(bang or "", case.sub))
      end

      reset(false)
      save()
      H.eq(#asked, 1, what .. ", no: asked once")
      H.eq(asked[1] and asked[1].default, 2, what .. ": No is preselected")
      H.eq(content(case.file), "old", what .. ", no: the file is as it was")

      reset(true, false)
      save()
      H.eq(#asked, 0, what .. ", no UI: nobody is asked")
      H.eq(content(case.file), "old", what .. ", no UI: the file is as it was")

      reset(false)
      save("!")
      H.eq(#asked, 0, what .. ", `!`: no question")
      H.ok(content(case.file) ~= "old", what .. ", `!`: replaced")

      reset(true)
      save()
      H.eq(#asked, 1, what .. ", yes: asked once")
      H.ok(content(case.file) ~= "old", what .. ", yes: replaced")

      -- what the tab holds now is saved again without a question
      asked, answer = {}, false
      save()
      H.eq(#asked, 0, what .. ", saved here before: no question")

      -- and so is what was loaded into it
      vim.t["sessions_" .. case.kind .. "_file"] = nil
      vim.cmd(("Session %s work"):format(case.load))
      asked = {}
      save()
      H.eq(#asked, 0, what .. ", loaded: no question")

      -- another tab does not hold it
      vim.cmd("tabnew")
      asked = {}
      save()
      H.eq(#asked, 1, what .. ", another tab: asked")
      vim.cmd("silent! tabonly!")
      vim.cmd("silent! only!")

      vim.fn.delete(case.file)
      asked = {}
      save()
      H.eq(#asked, 0, what .. ", a free name: no question")
      H.eq(vim.fn.filereadable(case.file), 1, what .. ", a free name: written")
    end
  end)

  dialog.ask, api.nvim_list_uis, vim.notify = real.ask, real.uis, real.notify
  package.loaded["sessions.bindings.usercmds"] = nil
  for _, command in ipairs({ "Session", "LastSession", "SessionLoad" }) do
    pcall(api.nvim_del_user_command, command)
  end
  config.setup({})
  cleanup()
  H.ok(ok, tostring(err))
end
