-- TESTS/stale_unreachable_spec.lua -- a folder that is only out of reach makes no session stale.
--
-- `:Session delete-stale` deletes what `branch_exists` says no to. A project on a drive or stick that is not connected
-- answered like a removed worktree, and its sessions were offered for deletion.

return function(H)
  local git = require("sessions.git")
  local dir, cleanup = H.fixture("stale_unreachable")
  local uv = vim.uv or vim.loop

  H.eq(git.branch_exists(dir .. "/removed", "main"), false, "a folder that is deleted: gone")
  vim.fn.writefile({ "x" }, dir .. "/file")
  H.eq(git.branch_exists(dir .. "/file", "main"), false, "a file where the folder was: gone")

  -- A folder the system will not answer for (no permission, a mount that hangs), on every platform.
  local locked = dir .. "/locked"
  local real_stat = uv.fs_stat
  local function refusing(path)
    if path == locked then
      return nil, "EACCES: permission denied: " .. path, "EACCES"
    end
    return real_stat(path)
  end
  uv.fs_stat = refusing
  local ok, answer = pcall(git.branch_exists, locked, "main")
  uv.fs_stat = real_stat
  H.ok(ok, tostring(answer))
  H.eq(answer, true, "a folder that cannot be asked about: not gone")

  -- A drive that is not there. Windows has drive letters; elsewhere a missing mount point reads as deleted.
  local drive ---@type string|nil
  if vim.fn.has("win32") == 1 then
    for letter in ("ZYXWVUTSRQPONMLKJ"):gmatch(".") do
      if not uv.fs_stat(letter .. ":/") then
        drive = letter .. ":"
        break
      end
    end
  end
  if drive then
    H.eq(
      git.branch_exists(drive .. "/projects/app", "main"),
      true,
      "a folder on a drive that is not connected: not gone"
    )
    -- a linked worktree whose main repository is on such a drive
    local tree = dir .. "/tree"
    vim.fn.mkdir(tree, "p")
    vim.fn.writefile({ "gitdir: " .. drive .. "/app/.git/worktrees/tree" }, tree .. "/.git")
    H.eq(git.branch_exists(tree, "main"), true, "a worktree of a repository there: not gone")
    -- and one whose main repository was deleted
    vim.fn.writefile({ "gitdir: " .. dir .. "/deleted/.git/worktrees/tree" }, tree .. "/.git")
    H.eq(git.branch_exists(tree, "main"), false, "a worktree of a deleted repository: gone")
  end

  cleanup()
end
