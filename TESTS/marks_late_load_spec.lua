-- TESTS/marks_late_load_spec.lua -- the two settings of the marks in a setup that
-- runs after `VimEnter` and has no `keymaps` table: the numbered keys are bound,
-- and the list is seeded.
--
-- A child editor, because only there the order is certain: the scheduled
-- callback runs once `VimEnter` is over, as a lazy-loaded plugin does.

return function(H)
  local dir, cleanup = H.fixture("marks-late-load")
  local dflt = vim.fs.normalize(dir .. "/default.md")
  vim.fn.writefile({ "default" }, dflt)

  local here = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h"))
  local lib = vim.api.nvim_get_runtime_file("lua/lib/nvim/notify", false)[1]
  H.ok(lib, "lib.nvim is on the runtimepath")
  lib = vim.fs.normalize(lib):gsub("/lua/lib/nvim/notify$", "")

  local out = dir .. "/result.json"
  local script = dir .. "/child.lua"
  vim.fn.writefile(
    vim.split(
      ([[
vim.opt.runtimepath:prepend(%q)
vim.opt.runtimepath:prepend(%q)
vim.g.mapleader = " "
vim.schedule(function()
  local ok, err = pcall(function()
    require("sessions").setup({
      root = %q,
      autoload = false,
      autosave = false,
      chip = { enable = false },
      marks = {
        enable = true,
        scope = "global",
        defaults = { %q },
        import_harpoon = false,
        select_key = "<leader>h%%d",
        preview_key = "<M-%%d>",
      },
    })
  end)
  local marks = require("sessions.marks")
  vim.wait(2000, function()
    return #marks.list() > 0
  end, 10)
  vim.fn.writefile({
    vim.json.encode({
      ok = ok,
      err = tostring(err),
      entered = vim.v.vim_did_enter,
      select = vim.fn.maparg(" h3", "n"),
      preview = vim.fn.maparg("<M-3>", "n"),
      listed = #marks.list(),
    }),
  }, %q)
  vim.cmd("qa!")
end)
]]):format(lib, here, dir .. "/sroot", dflt, out),
      "\n"
    ),
    script
  )

  local run = vim
    .system(
      { vim.v.progpath, "--headless", "-n", "-i", "NONE", "-u", "NONE", "-c", "luafile " .. script },
      { text = true, stdin = "" }
    )
    :wait(120000)
  H.eq(run.code, 0, "the child editor ends well: " .. tostring(run.stderr))

  local got = vim.json.decode(table.concat(vim.fn.readfile(out), "\n"))
  H.ok(got.ok, "setup: " .. got.err)
  H.eq(got.entered, 1, "setup ran after VimEnter")
  H.contains(got.select, "Session marks select 3", "select_key is bound without `keymaps`")
  H.contains(got.preview, "Session marks preview 3", "preview_key too")
  H.eq(got.listed, 1, "the list is seeded after a late load")

  cleanup()
end
