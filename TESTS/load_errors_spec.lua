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
  local picked
  local restore_snacks = H.stub("snacks", {
    picker = {
      pick = function(opts)
        picked = opts
      end,
    },
  })
  local picker = H.fresh("sessions.picker")
  picker.pick()
  picked.confirm({ close = quiet }, picked.items[1])
  restore_snacks()
  H.eq(#errors, 2, "the snacks picker reports it")
  H.contains(errors[2], "load failed: ")

  local restores = { H.stub("snacks", false) }
  local on_select
  for name, mod in pairs({
    ["telescope"] = {},
    ["telescope.pickers"] = {
      new = function(_, opts)
        return {
          find = function()
            opts.attach_mappings(1, quiet)
          end,
        }
      end,
    },
    ["telescope.finders"] = { new_table = quiet },
    ["telescope.config"] = { values = { generic_sorter = quiet } },
    ["telescope.actions"] = {
      close = quiet,
      select_default = {
        replace = function(_, fn)
          on_select = fn
        end,
      },
    },
    ["telescope.actions.state"] = {
      get_current_picker = function()
        return {
          get_selection = function()
            return { value = { name = "last" } }
          end,
        }
      end,
    },
    ["telescope.previewers"] = { new_buffer_previewer = quiet },
  }) do
    restores[#restores + 1] = H.stub(name, mod)
  end
  picker.pick()
  on_select()
  for _, restore in ipairs(restores) do
    restore()
  end
  H.eq(#errors, 3, "and so does the telescope one")

  restore_notify()
  vim.api.nvim_del_augroup_by_name("SessionsNvim")
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
