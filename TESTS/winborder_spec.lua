-- TESTS/winborder_spec.lua — the edit list of the marks, and the question without ui.nvim: the border is 'winborder' when the user has set it, else ours.

return function(H)
  if vim.fn.exists("&winborder") == 0 then
    print("n/a  'winborder' came with Neovim 0.11")
    return
  end
  ---@param win integer
  ---@return string
  local function corner(win)
    local border = vim.api.nvim_win_get_config(win).border
    return type(border) == "table" and border[1] or tostring(border)
  end

  local config = require("sessions.config")
  local dir, cleanup = H.fixture("winborder")
  config.setup({ root = dir .. "/sroot", marks = { enable = true, import_harpoon = false } })
  local menu = require("sessions.marks.menu")

  local autocmds = "sessions.bindings.autocmds"
  local loaded, kit = package.loaded[autocmds], package.loaded["ui.kit"]
  package.loaded[autocmds], package.loaded["ui.kit"] = nil, nil
  package.preload["ui.kit"] = function()
    error("not installed")
  end
  local ask = require(autocmds).float_confirm
  package.preload["ui.kit"] = nil
  package.loaded[autocmds], package.loaded["ui.kit"] = loaded, kit

  local saved = vim.o.winborder
  local ok, err = pcall(function()
    for option, want in pairs({ [""] = "╭", double = "╔" }) do
      vim.o.winborder = option
      menu.open_edit()
      H.eq(corner(0), want, "marks, 'winborder' is '" .. option .. "'")
      menu.open_edit() -- closes it
      ask("Sure?", function() end)
      H.eq(corner(0), want, "question, 'winborder' is '" .. option .. "'")
      vim.api.nvim_win_close(0, true)
    end
  end)
  vim.o.winborder = saved
  cleanup()
  if not ok then
    error(err, 0)
  end
end
