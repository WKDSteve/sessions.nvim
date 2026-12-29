-- TESTS/load_errors_spec.lua -- a load that fails says so, wherever it was started from.

return function(H)
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("load_errors")
  local root = dir .. "/sroot"
  vim.cmd("silent! %bwipeout!")

  local errors = {}
  local function quiet() end
  local restore_notify = H.stub("lib.nvim.notify", {
    create = function()
      return {
        info = quiet,
        warn = quiet,
        error = function(msg)
          errors[#errors + 1] = msg
        end,
      }
    end,
  })
  config.setup({
    root = root,
    branch_aware = false,
    project_aware = false,
    autosave = false,
    save_last = false,
    autoload = true,
    chip = { enable = false },
  })

  -- autoload ---------------------------------------------------------------------
  H.fresh("sessions.bindings.autocmds").enable()
  local id = vim.api.nvim_get_autocmds({ group = "SessionsNvim", event = "VimEnter" })[1].id
  H.ok(id, "autoload is registered")
  vim.api.nvim_exec_autocmds("VimEnter", { group = "SessionsNvim" })
  H.eq(#errors, 0, "a start without any session is no error")

  vim.fn.mkdir(root, "p")
  vim.fn.writefile({ "throw 'half-way'" }, root .. "/last.vim")
  H.fresh("sessions.bindings.autocmds").enable()
  vim.api.nvim_exec_autocmds("VimEnter", { group = "SessionsNvim" })
  H.eq(#errors, 1, "a session that breaks while it loads is reported")
  H.contains(errors[1], "autoload failed: ")
  H.contains(errors[1], "half-way", "with the reason")

  -- the pickers --------------------------------------------------------------------
  local pick = require("lib.nvim.pick")
  local fake = pick.testing.fake()
  local picker = H.fresh("sessions.picker")
  picker.pick()
  fake:pick(fake.calls[#fake.calls].opts.items[1])
  fake:restore()
  H.eq(#errors, 2, "the picker reports it")
  H.contains(errors[2], "load failed: ")

  restore_notify()
  vim.api.nvim_del_augroup_by_name("SessionsNvim")
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
