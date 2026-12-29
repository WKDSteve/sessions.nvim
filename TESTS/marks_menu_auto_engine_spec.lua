-- TESTS/marks_menu_auto_engine_spec.lua -- `marks.menu.ui = "auto"` opens the list of the engine set in pickers.nvim.

return function(H)
  local pick = require("lib.nvim.pick")
  if type(pick.auto) ~= "function" then
    print("n/a  marks_menu_auto_engine_spec: this lib.nvim has no pick.auto")
    return
  end
  local config = require("sessions.config")
  local marks = require("sessions.marks")
  local menu = require("sessions.marks.menu")
  local dir, cleanup = H.fixture("marks_menu_auto_engine")
  vim.cmd("silent! %bwipeout!")
  config.setup({
    root = dir .. "/sroot",
    marks = { enable = true, scope = "global", import_harpoon = false },
  })
  vim.fn.writefile({ "a" }, dir .. "/a.txt")
  H.ok(marks.add(dir .. "/a.txt"))

  local opened
  local real_list, real_serves = pick.list, pick.serves
  pick.serves = function()
    return true
  end
  pick.list = function(opts)
    opened = opts.engine
    return {}
  end
  pick.register("sessions-spec", {
    engine = function()
      return "fzf-lua"
    end,
  })

  local ok, err = pcall(menu.open, "auto")

  pick.unregister("sessions-spec")
  pick.list, pick.serves = real_list, real_serves
  vim.cmd("silent! fclose!")
  cleanup()
  if not ok then
    error(err, 0)
  end
  H.eq(opened, "fzf-lua", "the chosen engine goes in front of the plugin's own order")
end
