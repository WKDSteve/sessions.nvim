---@module 'sessions.util.shown_path'
--- The path of a session in a message, short enough that Neovim does not stop at "Press ENTER" after it.

local PREFIX = "[sessions] "

---`path` written from `~`, and with its middle left out when the message `[sessions] <label><path>` is wider than the
---command line (`v:echospace`, and the full lines above it with a higher 'cmdheight').
---@param label string  What stands between the prefix of the notifier and the path, e.g. `"loaded: "`.
---@param path string|nil
---@return string
return function(label, path)
  if not path then
    return "?"
  end
  local shown = vim.fn.fnamemodify(path, ":~")
  local space = vim.v.echospace + math.max(vim.o.cmdheight - 1, 0) * vim.o.columns
  local width = vim.fn.strdisplaywidth
  local room = space - width(PREFIX .. label)
  if width(shown) <= room then
    return shown
  end
  return require("lib.nvim.fs.path_shorten")(shown, math.max(room, 1))
end
