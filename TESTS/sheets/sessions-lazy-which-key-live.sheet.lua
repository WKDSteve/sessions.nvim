-- Live check with the REAL lazy.nvim and which-key.nvim (TESTS/sheets/_lazy_init.lua): sessions.nvim binds its keymaps
-- below <leader>h at the start, which-key.nvim comes at `VeryLazy`: the group label has to wait for it.
-- `sessions-keymaps` checks the label with a stand-in on every system. Both plugins are what is installed on this
-- machine; a reported skip without them. No feature.
return {
  id = "sessions.lazy-which-key-live",
  title = "sessions.nvim: the real which-key.nvim, loaded late by lazy.nvim, shows the group Session on <leader>h",
  task = "sessions.nvim/manual-checklist-run",
  minit = "TESTS/sheets/_lazy_init.lua",
  ui = "before-enter",
  sizes = { { rows = 24, cols = 100 } },
  args = { "--cmd", "let g:sheet_lazy = 'which-key'" },
  requires = {
    { lua = "_G.lazy_found == true", reason = "lazy.nvim is not installed here" },
    {
      lua = "_G.live_dirs['which-key.nvim'] ~= nil",
      reason = "which-key.nvim is not installed here",
    },
  },
  steps = {
    { wait = [[vim.tbl_contains(_G.order, "which-key")]], timeout = 5000 },
    {
      expect = [[_G.in_order("sessions", "VimEnter", "VeryLazy", "which-key")]],
      note = "which-key.nvim came after the keymaps were bound",
    },
    {
      lua = [[function _G.popup(pattern)
        for _, w in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_get_config(w).relative ~= "" then
            for _, line in ipairs(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false)) do
              if line:find(pattern) then
                return true
              end
            end
          end
        end
        return false
      end]],
    },
    { input = "<Space>", note = "<leader>" },
    {
      wait = [[_G.popup("^%s*h%s.*%+Session")]],
      timeout = 5000,
      note = "the popup shows h with the group Session",
    },
    { input = "h" },
    {
      wait = [[_G.popup("^%s*l%s.*Session: load") and _G.popup("%f[%w]s%s.*Session: save")]],
      timeout = 5000,
      note = "and below it the two keys",
    },
    { input = "<Esc>" },
  },
}
