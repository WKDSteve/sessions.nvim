---@module 'sessions.util.jump_start'
--- Whether Neovim was started at a place in a file (`nvim -t <tag>`, `nvim -q <errors>`) or with text from stdin
--- (`nvim -`). None of them is in the argument list (`argc()`, `v:argf`), they are only in `v:argv`.

---Options that take the next argument, whole (`--cmd`) or as a letter (`-u`). The letters also take what is attached
---to them (`-c<cmd>`), and then not the next one.
local WITH_ARGUMENT = {
  ["--cmd"] = true,
  ["--listen"] = true,
  ["--startuptime"] = true,
  c = true,
  i = true,
  s = true,
  S = true,
  T = true,
  u = true,
  U = true,
  w = true,
  W = true,
}

---@param argv? string[]  Default: `v:argv`
---@return boolean
return function(argv)
  argv = argv or vim.v.argv
  local i = 2
  local ex = false -- after `-e`, a `-` means commands, not text
  while i <= #argv do
    local arg = argv[i]
    if arg == "--" then
      return false -- only files after it
    elseif arg == "-" then
      if not ex then
        return true
      end
    elseif arg:sub(1, 2) == "--" then
      i = i + (WITH_ARGUMENT[arg] and 1 or 0)
    elseif arg:sub(1, 1) == "-" then
      local silent = false -- `-es`: the `s` is no script
      for at = 2, #arg do
        local letter = arg:sub(at, at)
        if letter == "t" or letter == "q" then
          return true
        elseif letter == "l" then
          return false -- a script, and the rest is its own
        elseif letter == "V" then
          break -- `-V10<file>`
        elseif letter == "e" or letter == "E" then
          silent, ex = true, true
        elseif WITH_ARGUMENT[letter] and not (letter == "s" and silent) then
          i = i + (at == #arg and 1 or 0)
          break
        end
      end
    end
    i = i + 1
  end
  return false
end
