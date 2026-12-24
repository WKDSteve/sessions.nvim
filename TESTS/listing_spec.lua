-- TESTS/listing_spec.lua -- the root is a folder, not a pattern: what is listed below it is what is in it. The lists
-- are what the picker and `delete-stale` delete from.

return function(H)
  local core = require("sessions.core")
  local layout = require("sessions.layout")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("listing")
  dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)), { expand_env = false })
  vim.cmd("silent! %bwipeout!")
  vim.env.SESSIONS_SPEC_LIT = "val"

  ---@param path string
  local function put(path)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({ "{}" }, path)
  end
  ---The names in a list, and that each path is the one of the file below `root`.
  ---@param paths string[]
  ---@param folder string
  ---@return string
  local function names(paths, folder)
    return table.concat(
      vim.tbl_map(function(path)
        H.eq(vim.fs.normalize(vim.fs.dirname(path), { expand_env = false }), folder)
        return vim.fs.basename(path)
      end, paths),
      "|"
    )
  end

  -- the folder, and the one a pattern of that name finds instead
  local roots = {
    { "plain", nil },
    { "with space", nil },
    { "$SESSIONS_SPEC_LIT", "val" },
    { "s[12]", "s1" },
    { "a{b,c}", "ab" },
    { "x,y", "x" },
    { "~old", nil },
    { "p[q r] $SESSIONS_SPEC_LIT", "pq val" },
  }
  if vim.fn.has("win32") == 1 then
    print("n/a  a root with * or ? in its name: no such folder on Windows")
  else
    roots[#roots + 1] = { "st*r?", "starx" }
  end

  for _, pair in ipairs(roots) do
    local root = dir .. "/" .. pair[1]
    if pair[2] then
      for _, file in ipairs({ "/foreign.vim", "/.tabs/foreign.vim", "/layouts/foreign.json" }) do
        put(dir .. "/" .. pair[2] .. file)
      end
    end
    for _, name in ipairs({ "b [1] $SESSIONS_SPEC_LIT", "a", ".hidden" }) do
      put(root .. "/" .. name .. ".vim")
      put(root .. "/.tabs/" .. name .. ".vim")
      put(root .. "/layouts/" .. name .. ".json")
    end
    put(root .. "/a.txt")
    config.setup({ root = dir .. "/unused", chip = { enable = false } })
    config.cfg.root = root -- as it is: setup() would put the variable in, once and rightly

    local want = "a.vim|b [1] $SESSIONS_SPEC_LIT.vim"
    H.eq(names(core.list(), root), want, pair[1] .. ": its sessions")
    H.eq(names(core.list_tabs(), root .. "/.tabs"), want, pair[1] .. ": its tab snapshots")
    H.eq(
      names(layout.list(), root .. "/layouts"),
      (want:gsub("%.vim", ".json")),
      pair[1] .. ": its layouts"
    )

    -- and what is listed can be deleted, there and nowhere else
    for _, path in ipairs(core.list()) do
      H.ok(core.delete(vim.fn.fnamemodify(path, ":t:r")), pair[1] .. ": " .. path)
    end
    H.eq(#core.list(), 0, pair[1] .. ": all of them are gone")
    if pair[2] then
      H.ok(vim.uv.fs_stat(dir .. "/" .. pair[2] .. "/foreign.vim"), pair[1] .. ": not the other's")
    end
  end

  config.cfg.root = dir .. "/plain/"
  put(dir .. "/plain/c.vim")
  H.eq(core.list()[1], dir .. "/plain/c.vim", "a root with a slash at its end gives plain paths")

  vim.env.SESSIONS_SPEC_LIT = nil
  cleanup()
end
