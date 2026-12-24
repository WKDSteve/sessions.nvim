-- TESTS/literal_sidecars_spec.lua -- `$NAME` in the path of an open file is a part of its name: the sidecars and the
-- mark stores hold it as it is, and what an earlier version wrote is still understood.

return function(H)
  local config = require("sessions.config")
  local buforder = require("sessions.buforder")
  local pins = require("sessions.pins")
  local json = require("lib.nvim.fs.json")
  local uv = vim.uv
  local dir, cleanup = H.fixture("literal_sidecars")
  dir = vim.fs.normalize(assert(uv.fs_realpath(dir)), { expand_env = false })
  local home = assert(uv.cwd())
  vim.cmd("silent! %bwipeout!")
  vim.env.SESSIONS_SPEC_LIT = "val"
  local OWN, OTHER = dir .. "/$SESSIONS_SPEC_LIT", dir .. "/val"
  for _, folder in ipairs({ OWN, OTHER }) do
    vim.fn.mkdir(folder, "p")
    for _, name in ipairs({ "a.txt", "b.txt" }) do
      vim.fn.writefile({ folder }, folder .. "/" .. name)
    end
  end
  config.setup({
    root = dir .. "/sroot",
    marks = { enable = true, scope = "global", defaults = {}, import_harpoon = false },
  })
  vim.fn.mkdir(dir .. "/sroot", "p")
  ---@param path string
  ---@return integer
  local function add(path)
    local buf = vim.fn.bufadd(path)
    vim.bo[buf].buflisted = true
    return buf
  end
  local session = dir .. "/sroot/s.vim"

  -- buffer order and pins ------------------------------------------------------------
  local own_a, own_b, other_a = add(OWN .. "/a.txt"), add(OWN .. "/b.txt"), add(OTHER .. "/a.txt")
  local all, order = { own_a, own_b, other_a }, { other_a, own_b, own_a }
  local names = { OTHER .. "/a.txt", OWN .. "/b.txt", OWN .. "/a.txt" }
  local old_names = { OTHER .. "/a.txt", OTHER .. "/b.txt", OTHER .. "/a.txt" }
  local pinned
  local ui = H.stub("ui.bindings.keymaps.tabufline.state", {
    pinned_bufs_for_tab = function()
      return pinned
    end,
    set_pinned_list_for_tab = function(_, list)
      pinned = list
    end,
  })

  vim.t.bufs = order
  H.ok(buforder.save(session))
  H.eq(vim.inspect(json.read(dir .. "/sroot/.s.bufs.json").tabs[1]), vim.inspect(names))
  vim.t.bufs = all
  H.ok(buforder.restore(session))
  H.eq(
    vim.inspect(vim.t.bufs),
    vim.inspect(order),
    "the order comes back, two files of one name apart"
  )
  json.write(dir .. "/sroot/.s.bufs.json", { tabs = { old_names } })
  vim.t.bufs = all
  H.ok(buforder.restore(session))
  H.eq(vim.inspect(vim.t.bufs), vim.inspect(order), "also from a sidecar of an earlier version")

  pinned = order
  H.ok(pins.save(session))
  H.eq(vim.inspect(json.read(dir .. "/sroot/.s.pins.json").tabs[1]), vim.inspect(names))
  vim.t.bufs, pinned = all, {}
  H.ok(pins.restore(session))
  H.eq(vim.inspect(pinned), vim.inspect(order), "the pins come back")
  json.write(dir .. "/sroot/.s.pins.json", { tabs = { { OTHER .. "/b.txt" } } })
  pinned = {}
  H.ok(pins.restore(session))
  H.eq(vim.inspect(pinned), vim.inspect({ own_b }), "also from an earlier version")
  ui()

  -- the tree ----------------------------------------------------------------------------
  local tree = H.stub("filetree", {
    adapter = function()
      return {
        name = "native",
        is_open = function()
          return true
        end,
        get_root_path = function()
          return OWN
        end,
        get_expanded_paths = function()
          return { OWN .. "/src" }
        end,
      }
    end,
  })
  local state = require("sessions.treeview").capture() or {}
  tree()
  H.eq(state.root, OWN, "the root of the tree is the folder shown")
  H.eq((state.expanded or {})[1], OWN .. "/src", "and the open folders are those of it")

  -- marks ---------------------------------------------------------------------------------
  local marks = require("sessions.marks")
  ---@return string
  local function list()
    return table.concat(
      vim.tbl_map(function(it)
        return it.path
      end, marks.list()),
      "|"
    )
  end
  vim.api.nvim_set_current_buf(own_a)
  H.ok(marks.pin())
  H.eq(list(), OWN .. "/a.txt", "the current buffer is marked under its name")
  -- its file goes (a branch without it): the mark is still that one
  H.ok(os.remove(OWN .. "/a.txt"))
  H.eq(marks.defaults()[1], OWN .. "/a.txt", "a pin does not become the other file")
  H.eq(marks.index(OWN .. "/a.txt"), 1)
  H.ok(marks.update_context(OWN .. "/a.txt", 3, 1), "its position is remembered")
  marks.set_paths({ OWN .. "/a.txt", OTHER .. "/b.txt" })
  H.eq(list(), OWN .. "/a.txt|" .. OTHER .. "/b.txt", "the menu gives back what it showed")
  local _, err = marks.add()
  H.contains(tostring(err), OWN, "a buffer without a file is named as it is")
  H.ok(marks.pin(OTHER .. "/a.txt"))
  H.ok(marks.unpin(OWN .. "/a.txt"))
  H.ok(marks.is_pinned(OTHER .. "/a.txt"), "the pin of the other file stays")
  H.ok(marks.remove(OWN .. "/a.txt"))
  H.eq(list(), OTHER .. "/b.txt|" .. OTHER .. "/a.txt", "and so does its mark")

  -- harpoon records paths relative to the working directory
  assert(uv.chdir(dir))
  vim.fn.mkdir(dir .. "/harpoon", "p")
  json.write(dir .. "/harpoon/x.json", {
    bucket = { __harpoon_files = { vim.json.encode({ value = "$SESSIONS_SPEC_LIT/b.txt" }) } },
  })
  marks.set_paths({})
  H.eq(marks.import_harpoon({ bucket = "bucket", data_dir = dir .. "/harpoon" }), 1)
  H.eq(list(), OWN .. "/b.txt", "an imported file is the one harpoon had")

  -- what a person types is expanded, and once -----------------------------------------------
  marks.set_paths({})
  vim.env.SESSIONS_SPEC_OUTER = dir .. "/$SESSIONS_SPEC_LIT"
  H.ok(marks.add("$SESSIONS_SPEC_LIT/a.txt"))
  H.eq(list(), OTHER .. "/a.txt", "a variable in an argument is put in")
  H.eq(marks.canon("$SESSIONS_SPEC_OUTER/gone"), OWN .. "/gone", "the name in its value is not")
  marks.set_paths({ "$SESSIONS_SPEC_OUTER/b.txt" })
  H.eq(list(), OWN .. "/b.txt", "the same for a line typed into the menu")
  H.excludes(marks.canon("~/sessions-spec-none"), "~", "and the tilde")
  vim.env.SESSIONS_SPEC_OUTER = nil

  assert(uv.chdir(home))
  vim.t.bufs = nil
  vim.env.SESSIONS_SPEC_LIT = nil
  vim.cmd("silent! %bwipeout!")
  cleanup()
end
