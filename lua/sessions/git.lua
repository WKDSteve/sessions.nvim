---@module 'sessions.git'
---@brief Git helpers for branch/project-aware session naming.
---@description
--- Prefers lib.nvim when available; falls back to direct vim.fn calls.

local upward = require("sessions.util.upward")

---@class SessionsGit
local M = {}

---@internal
---Find the `.git` entry for `start_path` (searching upward), resolving a
---worktree/submodule's `.git` FILE ("gitdir: <path>") down to the real git
---directory. Purely filesystem-based -- no process spawn, so nothing here
---can fail because the `git` *binary* itself is unavailable, refused
---(`safe.directory`), or slow (a stale network mount): those failure modes
---are exactly what made a `git`-spawning version of this check unable to
---tell "genuinely no repo here" apart from "the command itself failed" --
---see `M.branch_exists()`'s own doc comment for why that distinction
---matters enough to have rewritten it around this instead of `lib.nvim.git`.
---@param start_path string
---@return string|nil  # the real git directory, or nil if none was found/resolvable
local function find_gitdir(start_path)
  local dotgit = upward.find({ ".git" }, start_path)
  if not dotgit then
    return nil
  end

  local uv = vim.uv or vim.loop
  local stat = uv.fs_stat(dotgit)
  if not stat then
    return nil
  end

  if stat.type == "file" then
    -- Worktree/submodule: .git is a file holding "gitdir: <path>".
    local ok_lines, gl = pcall(vim.fn.readfile, dotgit, "", 1)
    local gitdir = ok_lines and gl and gl[1] and gl[1]:match("^gitdir:%s*(.+)$")
    if not gitdir then
      return nil
    end
    if not gitdir:match("^[/\\]") and not gitdir:match("^%a:") then
      gitdir = vim.fs.dirname(dotgit) .. "/" .. gitdir
    end
    dotgit = gitdir
  end

  return dotgit
end

---@internal
---`.git/HEAD` carries the same information a `git symbolic-ref --short
---HEAD` subprocess would: "ref: refs/heads/<branch>" on a branch, a raw
---SHA when detached (in which case there is no branch name and nil is
---correct). Shared by `M.current_branch()`'s own no-`lib.nvim.git`
---fallback and `M.current_branch_no_spawn()` below.
---
---The second value says how sure that answer is: "branch" (a name), "detached" (a raw object id: git has no
---branch either), "none" (no `.git` above `start_path`: git finds no repository either) or "unknown" (a `.git`
---whose HEAD cannot be read or names something else, and the reftable format, whose HEAD is the placeholder
---`ref: refs/heads/.invalid`: only git itself knows the branch there).
---@param start_path string
---@return string|nil branch
---@return "branch"|"detached"|"none"|"unknown" state
local function read_branch_from_head(start_path)
  local dotgit = find_gitdir(start_path)
  if not dotgit then
    return nil, "none"
  end

  local ok_head, head = pcall(vim.fn.readfile, dotgit .. "/HEAD", "", 1)
  if not ok_head or not head or not head[1] then
    return nil, "unknown"
  end

  local line = vim.trim(head[1])
  local branch = line:match("^ref:%s*refs/heads/(.+)$")
  if branch == ".invalid" then
    return nil, "unknown"
  end
  if branch and branch ~= "" then
    return branch, "branch"
  end
  -- a SHA-1 (40) or SHA-256 (64) object id
  if line:match("^%x+$") and (#line == 40 or #line == 64) then
    return nil, "detached"
  end
  return nil, "unknown"
end

---@param from? string  The folder asked about; the working directory without it
---@return string|nil
function M.current_branch(from)
  -- The file read first: `lib.nvim.git` starts a `git` process (~150 ms on Windows, on every save and name
  -- resolution). Where the file already gives git's own answer (a branch, a detached HEAD, no repository) no
  -- process starts; lib.nvim answers only what the file cannot know: an unreadable HEAD, the reftable format, and a
  -- `GIT_DIR` in the environment (git then reads a repository the upward search does not see). A bare repository as
  -- the working directory counts as no repository (sessions are not kept there).
  if (vim.env.GIT_DIR or "") == "" then
    local direct, state = read_branch_from_head(from or vim.fn.getcwd())
    if state ~= "unknown" then
      return direct
    end
  end
  local ok, git = pcall(require, "lib.nvim.git")
  if ok then
    local branch = git.current_branch(from and { dir = from } or nil)
    -- Guard against lib.nvim returning a message: no branch name holds a space or a colon. Looking for the word
    -- "error" refused `fix/error-message` too.
    return (branch and branch ~= "" and not branch:find("[%s:]")) and branch or nil
  end
  -- Fallback without spawning a process -- `lib.nvim.git` isn't installed,
  -- so this is the only way to answer at all. Runs on every session name
  -- resolution, which is the whole reason a process spawn had to go.
  return (read_branch_from_head(from or vim.fn.getcwd()))
end

--- Same question as `M.current_branch()`, but NEVER through
--- `lib.nvim.git` -- always the direct `.git/HEAD` read, even when
--- `lib.nvim.git` is installed and `current_branch()` above would prefer
--- it. For a caller on a much higher-frequency path than session-name
--- resolution (`sessions.chip_text`'s "modern" text, re-read on every
--- `ui.kit.chip` refresh -- an editing-rate event, BufAdd/BufDelete/
--- WinNew/WinClosed/TabNewEntered/TabClosed), where `current_branch()`'s
--- own default of *preferring* a real `git` subprocess would be a real,
--- measurable cost: `lib.nvim`'s own docs call that runner "by a wide
--- margin, the biggest source of UI freezes" across the plugins built on
--- it. The direct file read is the same mechanism `current_branch()`'s
--- own fallback already trusts as correct whenever `lib.nvim.git` isn't
--- around at all -- just used unconditionally here instead of only when
--- there is no other option.
---@return string|nil
function M.current_branch_no_spawn()
  return (read_branch_from_head(vim.fn.getcwd()))
end

---@param markers string[]
---@param from? string  The folder asked about; the working directory without it
---@return string|nil
function M.project_root(markers, from)
  from = from or vim.fn.getcwd()
  local ok, find_upward = pcall(require, "lib.nvim.fs.find_upward_dir")
  -- (not below a folder called `$NAME`: lib.nvim would look into the project the variable names)
  if ok and not upward.is_literal(from) then
    local root = find_upward(markers, from)
    -- Guard against lib.nvim returning a message: a folder found from the working directory is an absolute path.
    -- Looking for the word "error" refused every project below `error-reports/`, and their sessions shared one name.
    if root and (root:find("^[/\\]") or root:find("^%a:[/\\]")) then
      return root
    end
    return nil
  end
  local found = upward.find(markers, from)
  if found then
    local dir = vim.fs.dirname(found)
    if dir and dir ~= "" then
      return dir
    end
  end
  return nil
end

--- Whether `branch` still exists as a local branch in the repo recorded at
--- `cwd`. Used to detect a stale session (`:Session stale`/`delete-stale`):
--- its own recorded `cwd`/`branch` no longer add up to a real, checkoutable
--- branch, most often because the worktree that `cwd` pointed at was
--- removed after its branch got merged.
---
--- Deliberately filesystem-only (`find_gitdir()` + a loose/packed ref read),
--- never `lib.nvim.git`/a `git` subprocess -- an earlier version of this
--- went through `lib.nvim.git.in_git_repo()`/`.refs()`, on the theory that a
--- raised Lua error from those would signal "the lookup itself failed" so it
--- could be told apart from "confirmed gone". That theory did not hold:
--- `lib.nvim.git`'s own `git_system()` swallows *every* subprocess failure
--- (missing binary, a `safe.directory` refusal, a stale/disconnected network
--- mount the worktree lived on, ...) into a plain `nil`/`{}` -- it never
--- raises -- so the "ambiguous" branch was never actually reachable, and a
--- transient git failure on a perfectly healthy, still-checked-out session
--- silently read as confirmed-stale. Reading the ref straight off disk (the
--- same approach `current_branch()`'s own fallback above already uses, for
--- an unrelated reason -- avoiding a process spawn on the session-naming hot
--- path) sidesteps the whole class of failure: there is no external binary
--- to be missing, refuse, or hang.
---
--- Still returns `false` (not `nil`) rather than raising for input that
--- fails outright: an empty `cwd`/`branch`, or `cwd` not existing at all
--- (the same `false` git would eventually have answered anyway, and Issue
--- 5's own worked example is exactly "a removed worktree directory").
---@param cwd string
---@param branch string
---@return boolean
function M.branch_exists(cwd, branch)
  if type(cwd) ~= "string" or cwd == "" or type(branch) ~= "string" or branch == "" then
    return false
  end
  local uv = vim.uv or vim.loop
  local gone = require("sessions.util.gone")
  if vim.fn.isdirectory(cwd) == 0 then
    -- The directory itself is gone, or only out of reach (its drive is not connected): then nothing says that the
    -- branch is, and `delete-stale` must not offer the session.
    return uv.fs_stat(cwd) == nil and not gone(cwd)
  end
  local dotgit = find_gitdir(cwd)
  if not dotgit then
    return false -- no repo (anywhere upward from cwd) anymore
  end

  -- Checked out and without a commit yet: no ref says so, only HEAD.
  if read_branch_from_head(cwd) == branch then
    return true
  end

  -- A linked worktree has its own HEAD, but its branches live in the main repository, which
  -- `commondir` names (relative to the worktree's git directory).
  local ok_common, common = pcall(vim.fn.readfile, dotgit .. "/commondir", "", 1)
  if ok_common and common and common[1] and common[1] ~= "" then
    local dir = common[1]
    local absolute = dir:match("^[/\\]") or dir:match("^%a:")
    dotgit = absolute and dir or (dotgit .. "/" .. dir)
  end
  -- The main repository of a worktree (or the git directory a `.git` file names) on a drive that is not connected.
  if not uv.fs_stat(dotgit) and not gone(dotgit) then
    return true
  end
  -- The reftable format keeps the branches in a binary table only git reads: not gone, as far as can be told here.
  if uv.fs_stat(dotgit .. "/reftable") then
    return true
  end
  -- The common case: a loose ref file for a recently-active branch.
  if uv.fs_stat(dotgit .. "/refs/heads/" .. branch) then
    return true
  end

  -- git periodically folds loose refs into a single `packed-refs` file
  -- (e.g. after `git gc`), so an older or less-active branch can be real
  -- and only live there: "<sha> refs/heads/<branch>" per line, a space
  -- between the two, plus comment lines (leading "#") and, on the line
  -- right *after* an annotated tag's own entry, a separate "^<sha>" peeled
  -- line -- neither format a plain trailing-string match on its own would
  -- reliably tell apart from a false match.
  --
  -- The space is required, not just a trailing match on "refs/heads/
  -- <branch>" alone: a branch whose own name happens to embed the literal
  -- substring "refs/heads/" as a path component (legal, if unusual --
  -- e.g. "sub/refs/heads/login") would otherwise satisfy a bare suffix
  -- check for an unrelated, shorter, nonexistent branch name too.
  local ok_lines, lines = pcall(vim.fn.readfile, dotgit .. "/packed-refs")
  if ok_lines and lines then
    local needle = " refs/heads/" .. branch
    for _, line in ipairs(lines) do
      if line:sub(1, 1) ~= "#" and line:sub(-#needle) == needle then
        return true
      end
    end
  end

  return false -- a real repo, but this branch genuinely isn't in it
end

--- Sanitize a string into a filesystem-safe session name segment: whitelist
--- word chars, dash and underscore; everything else becomes a dash.
---@param s string|nil  nil or empty -> ""
---@return string
function M.sanitize(s)
  if not s or s == "" then
    return ""
  end

  -- Strip ANSI escapes before trimming, or a trailing reset sequence keeps
  -- the string non-empty.
  s = s:gsub("\27%[[0-9;]*m", "")
  s = vim.trim(s)

  if s == "" then
    return ""
  end

  s = s:gsub("[^%w%-_]", "-") -- slashes, spaces, punctuation -> dash
  s = s:gsub("-+", "-")
  s = s:gsub("^-+", ""):gsub("-+$", "")

  return s
end

---@internal
--- `sanitize` for one part of an automatic name. A name without a single ASCII letter or digit (`日本`) leaves
--- nothing: the part was dropped, and the sessions of all such projects shared the name of their branch. It becomes a
--- short hash of the name.
---@param s string
---@return string
local function name_part(s)
  local out = M.sanitize(s)
  if out == "" and s:find("[\128-\255]") then
    out = "x" .. vim.fn.sha256(s):sub(1, 8)
  end
  return out
end

--- Resolve auto session name from project root and/or branch.
--- Returns default_name if no valid parts found (safe fallback).
---@param cfg Sessions.Config
---@param from? string  The folder to name; the working directory without it
---@return string
---@see sessions.core
function M.resolve_name(cfg, from)
  local parts = {}

  if cfg.project_aware then
    local root = M.project_root(cfg.project_markers, from)
    if root and root ~= "" then
      local basename = vim.fn.fnamemodify(root, ":t")
      if basename and basename ~= "" then
        local sanitized = name_part(basename)
        if sanitized ~= "" then
          parts[#parts + 1] = sanitized
        end
      end
    end
  end

  if cfg.branch_aware then
    local branch = M.current_branch(from)
    if branch and branch ~= "" then
      local sanitized = name_part(branch)
      if sanitized ~= "" then
        parts[#parts + 1] = sanitized
      end
    end
  end

  -- Only return auto-resolved name if we have valid parts
  -- Otherwise fall back to default_name (safe, prevents errors)
  if #parts > 0 then
    local resolved = table.concat(parts, "_")
    -- Final sanity check: resolved name should be mostly alphanumeric
    if resolved ~= "" and not resolved:match("^%-+$") then
      return resolved
    end
  end

  return cfg.default_name
end

return M
