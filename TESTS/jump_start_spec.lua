-- TESTS/jump_start_spec.lua -- `nvim -t <tag>` and `nvim -q <errors>` start at a file, `nvim -` and `cmd | nvim` with
-- text from stdin, though the argument list is empty: autoload puts no session over it, and the exit leaves the project's session alone. With real Neovims.

return function(H)
  local jump_start = require("sessions.util.jump_start")

  -- which command lines are one ---------------------------------------------------------------
  for line, expected in pairs({
    [""] = false,
    ["-t tag"] = true,
    ["-ttag"] = true,
    ["-q errors"] = true,
    ["-qerrors"] = true,
    ["-q"] = true,
    ["-nRq errors"] = true,
    ["--embed --cmd x -u init -n -t tag"] = true,
    ["-es -t tag"] = true,
    ["-c x -i NONE -t tag"] = true,
    ["+x -V1 -t tag"] = true,
    ["-"] = true,
    ["-n -R -"] = true,
    ["--headless - t.txt"] = true,
    -- input that is commands, not text
    ["-s -"] = false,
    ["-es -"] = false,
    ["-e -"] = false,
    ["-- -"] = false,
    -- the value of another option, or a file, that only looks like it
    ["-u -t"] = false,
    ["--cmd -q"] = false,
    ["--listen -t"] = false,
    ["-c -t"] = false,
    ["-cquit"] = false,
    ["-S -q"] = false,
    ["-i quiet -utest"] = false,
    ["-V1quiet"] = false,
    ["-- -t"] = false,
    ["-l script -t"] = false,
    ["--clean --headless -n -d tags quit"] = false,
    ["+set\tnoet"] = false,
  }) do
    local argv = vim.list_extend({ "nvim" }, vim.split(line, " ", { trimempty = true }))
    H.eq(jump_start(argv), expected, ("nvim %s"):format(line))
  end

  -- the starts themselves -----------------------------------------------------------------------
  local dir, cleanup = H.fixture("jump_start")
  local project, root, out = dir .. "/proj", dir .. "/sroot", dir .. "/out"
  vim.fn.mkdir(project .. "/.git", "p")
  vim.fn.writefile({ "ref: refs/heads/main" }, project .. "/.git/HEAD")
  vim.fn.writefile({ "a" }, project .. "/a.txt")
  vim.fn.writefile({ "one", "func" }, project .. "/t.txt")
  vim.fn.writefile({ "func\tt.txt\t2" }, project .. "/tags")
  vim.fn.writefile({ "t.txt:2:1: wrong" }, project .. "/errors")
  local lib = vim.fn.fnamemodify(
    vim.api.nvim_get_runtime_file("lua/lib/nvim/fs/read.lua", false)[1]
      or vim.api.nvim_get_runtime_file("lua/lib/nvim/fs/read/init.lua", false)[1],
    ":p"
  ):match("^(.*)/lua/lib/")
  local own = vim.fs.normalize(debug.getinfo(1, "S").source:sub(2))
  own = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(own, ":p")))
  vim.fn.writefile(
    vim.split(
      ([[
vim.opt.rtp:prepend(%q)
vim.opt.rtp:prepend(%q)
vim.o.swapfile = false
require("sessions").setup({
  root = %q, branch_aware = true, project_aware = true, autoload = true, autosave = true,
  save_last = false, chip = { enable = false }, blacklist = { paths = { "/none/" } },
})
if vim.g.sessions_spec_stdin then
  vim.cmd.doautocmd("StdinReadPre")
end
vim.api.nvim_create_autocmd("VimEnter", { callback = function()
  vim.schedule(function()
    vim.fn.writefile({ vim.fn.expand("%%:t"), vim.fn.getline(1) }, %q)
    if vim.env.SESSIONS_SPEC_FIRST then
      vim.cmd.edit("a.txt")
    end
    vim.cmd("qall!")
  end)
end })]]):format(lib, own, root, out),
      "\n"
    ),
    dir .. "/init.lua"
  )
  ---@param args string[]
  ---@param first? boolean
  ---@param text? string  For stdin
  ---@return string shown  The name of the file
  ---@return string line  Its first line
  local function start(args, first, text)
    vim.fn.delete(out)
    local cmd = { vim.v.progpath, "--headless", "-n", "-i", "NONE", "-u", dir .. "/init.lua" }
    local res = vim
      .system(vim.list_extend(cmd, args), {
        cwd = project,
        stdin = text or false,
        env = { SESSIONS_SPEC_FIRST = first and "1" or nil },
      })
      :wait(20000)
    H.eq(res.code, 0, table.concat(args, " ") .. ": " .. tostring(res.stderr))
    local shown = vim.fn.readfile(out)
    return shown[1], shown[2]
  end

  H.eq((start({}, true)), "", "the first start has no session to load")
  local stored = root .. "/proj_main.vim"
  local before = H.read(stored)
  H.contains(before, "a.txt", "its exit saves one")
  for _, args in ipairs({ { "-t", "func" }, { "-q", "errors" }, { "t.txt" } }) do
    local what = "nvim " .. table.concat(args, " ")
    H.eq((start(args)), "t.txt", what .. " shows its file")
    H.eq(H.read(stored), before, what .. " leaves the session of the project as it was")
  end
  local name, line = start({ "-" }, false, "typed\n")
  H.eq(name .. "|" .. line, "|typed", "nvim - shows the text from stdin")
  H.eq(H.read(stored), before, "nvim - leaves the session of the project as it was")
  -- `cmd | nvim` needs a terminal to read it without the `-`. What tells it from a bare start is the event.
  H.eq((start({ "--cmd", "let g:sessions_spec_stdin = 1" })), "", "cmd | nvim loads no session")
  H.eq(H.read(stored), before, "cmd | nvim leaves the session of the project as it was")
  H.eq((start({})), "a.txt", "a bare start loads it as before")
  cleanup()
end
