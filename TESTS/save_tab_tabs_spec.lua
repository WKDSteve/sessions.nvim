-- TESTS/save_tab_tabs_spec.lua -- `:Session save-tab` is about one tab: the others stay as they are.
--
-- The save closes what a session cannot hold (tree, reading copies, blacklisted and deleted files). `save-tab` did so
-- in every tab and opened none of it again. filetree.nvim (one tree per tab) and casedesk.nvim are doubles.

return function(H)
  local api = vim.api
  local core = require("sessions.core")
  local config = require("sessions.config")
  local dir, cleanup = H.fixture("save_tab_tabs")
  local root = dir .. "/sroot"
  local saved_sessionoptions = vim.o.sessionoptions
  vim.cmd("silent! %bwipeout!")

  config.setup({
    root = root,
    branch_aware = false,
    project_aware = false,
    metadata = false,
    restore_buffer_order = false,
    restore_pinned_buffers = false,
    autosave = false,
    blacklist = { paths = { dir .. "/junk/" } },
  })

  ---@param name string
  ---@return string path
  local function file(name)
    local path = dir .. "/" .. name
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({ name }, path)
    return path
  end

  -- the doubles ---------------------------------------------------------------
  local trees = {} ---@type table<integer, integer>  buffer of the tree of each tab

  ---@param buf integer
  ---@return integer|nil win  of the current tab
  local function win_here(buf)
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if api.nvim_win_get_buf(win) == buf then
        return win
      end
    end
  end

  ---@return integer buf
  local function scratch(command)
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    local back = api.nvim_get_current_win()
    vim.cmd(command)
    api.nvim_win_set_buf(0, buf)
    api.nvim_set_current_win(back)
    return buf
  end

  local function tree_shown()
    local buf = trees[api.nvim_get_current_tabpage()]
    return buf ~= nil and api.nvim_buf_is_valid(buf) and win_here(buf) ~= nil
  end

  local restore_tree = H.stub("filetree", {
    adapter = function()
      return {
        name = "native",
        is_open = tree_shown,
        get_root_path = function()
          return dir
        end,
        get_expanded_paths = function()
          return {}
        end,
        open_cwd = function()
          if not tree_shown() then
            trees[api.nvim_get_current_tabpage()] = scratch("topleft vsplit")
          end
          return true
        end,
      }
    end,
  })

  local states = {} ---@type table<integer, table>
  local function reading_copy(path)
    local buf = scratch("botright split")
    states[buf] = { path = path }
    return buf
  end
  local restore_view = H.stub("casedesk.logview.view", {
    session_state = function(buf)
      return states[buf]
    end,
  })
  local restore_ui = H.stub("casedesk.ui.log_view", {
    open_log = function(path)
      return reading_copy(path)
    end,
  })
  api.nvim_create_user_command("Log", function() end, { nargs = "*" })

  ---What a tab shows, as text: one word per window.
  ---@param tab integer
  ---@return string
  local function shown(tab)
    local out = {}
    for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
      local buf = api.nvim_win_get_buf(win)
      if states[buf] then
        out[#out + 1] = "log:" .. vim.fs.basename(states[buf].path)
      elseif buf == trees[tab] then
        out[#out + 1] = "tree"
      else
        out[#out + 1] = vim.fs.basename(api.nvim_buf_get_name(buf))
      end
    end
    table.sort(out)
    return table.concat(out, ",")
  end

  ---@param path string
  ---@param command? string
  local function edit(path, command)
    vim.cmd[command or "edit"](vim.fn.fnameescape(path))
  end

  local log1, log2 = file("one.log"), file("two.log")

  -- the other tab: its tree, a reading copy, a blacklisted file and one that is deleted by now
  edit(file("b.lua"))
  edit(file("junk/j.txt"), "split")
  local junk = api.nvim_get_current_buf()
  edit(file("gone.txt"), "split")
  local gone = api.nvim_get_current_buf()
  vim.fn.delete(dir .. "/gone.txt")
  require("filetree").adapter().open_cwd()
  reading_copy(log2)
  local other = api.nvim_get_current_tabpage()

  -- the tab that is saved: the same blacklisted file, its own tree and reading copy
  vim.cmd("tabnew")
  edit(file("a.lua"))
  local a_win = api.nvim_get_current_win()
  edit(dir .. "/junk/j.txt", "split")
  require("filetree").adapter().open_cwd()
  reading_copy(log1)
  api.nvim_set_current_win(a_win)
  local here = api.nvim_get_current_tabpage()

  local others = shown(other)
  local other_wins = api.nvim_tabpage_list_wins(other)
  H.eq(others, "b.lua,gone.txt,j.txt,log:two.log,tree", "fixture: the other tab")
  H.eq(shown(here), "a.lua,j.txt,log:one.log,tree", "fixture: this tab")

  local ignore = vim.o.eventignore

  local ok, path = core.save_tab("one")
  H.ok(ok, tostring(path))

  local function check(label)
    H.eq(shown(other), others, label .. ": the other tab shows what it showed")
    H.eq(
      table.concat(api.nvim_tabpage_list_wins(other), ","),
      table.concat(other_wins, ","),
      label .. ": in the same windows"
    )
    H.eq(shown(here), "a.lua,log:one.log,tree", label .. ": tree and copy of this tab are back")
    H.eq(api.nvim_get_current_tabpage(), here, label .. ": the same tab")
    H.eq(api.nvim_get_current_win(), a_win, label .. ": the same window")
    H.ok(vim.bo[junk].buflisted, label .. ": the file of the other tab is still listed")
    H.ok(vim.bo[gone].buflisted, label .. ": and the deleted one")
    H.eq(vim.o.eventignore, ignore, label .. ": events are on again")
  end
  check("save-tab")

  local content = H.read(path)
  H.contains(content, "a.lua", "the file of the tab is in the session")
  H.excludes(content, "j.txt", "no blacklisted one")
  H.excludes(content, "gone.txt", "nor a deleted one")
  H.excludes(content, "two.log", "nor anything of the other tab's copy")

  -- a write that fails leaves the same editor
  local restore_write = H.stub("lib.nvim.fs.write.atomic", function()
    return false, "disk full (test)"
  end)
  local failed, err = core.save_tab("two")
  restore_write()
  H.falsy(failed, "the write failed")
  H.contains(err, "disk full", "and says why")
  check("failed write")

  -- a tab without a tree gets none, also when another tab has one
  vim.cmd("tabnew")
  edit(file("c.lua"))
  local bare = api.nvim_get_current_tabpage()
  H.ok(core.save_tab("bare"))
  H.eq(shown(bare), "c.lua", "no tree, no copy in a tab that had none")
  H.eq(shown(other), others, "and the other tab still has its own")

  restore_tree()
  restore_view()
  restore_ui()
  api.nvim_del_user_command("Log")
  vim.o.sessionoptions = saved_sessionoptions
  vim.cmd("silent! tabonly!")
  vim.cmd("silent! only!")
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
