# Quick Start

## Save a session
```bash
nvim my-file.lua          # work on files...
# :Session save           # inside Neovim; or just exit: autosave writes the session if the
#                         # project has none yet (see the workflow example below)
```

## Restore the session
```bash
# Exactly where you quit, any project or branch — no quoting, own command:
nvim +LastSession

# The session of the project and branch you are in — needs quoting:
nvim '+Session load'

# Explicit session name — needs quoting:
nvim '+Session load myntest'
nvim '+Session load myapp_feature-login'
```

> `:Session` is one command with subcommands (`load`, `save`, …), built via
> `lib.nvim.bindings.usercmd.composer`. A bare Neovim CLI `+cmd` flag is one shell
> word, so any invocation with a space — `Session load`, `Session load
> <name>` — needs to be quoted as a single argument. `:LastSession` is a
> plain, separate, single-word command specifically so the single most common
> case (restore wherever you left off) doesn't need quoting — it resolves
> the `last` snapshot written on every exit (`save_last`, see
> docs/configuration.md), not the per-project session a bare `:Session load`
> resolves to.

## Workflow example (with autosave enabled)

Autosave and branch/project-aware naming are both on by default, so there's
nothing to configure — this is only here to show it explicitly:
```lua
require("sessions").setup({
  autosave = true,
  autosave_name = true, -- resolve by branch/project, like a bare :Session save
})
```

Then use it:
```bash
nvim                     # work, then exit (autosaved under this project/branch's name,
                         # plus a `last` snapshot of exactly how you left things)
nvim src/main.lua        # the same, but a session the project already has is only
                         # overwritten once you loaded or saved it in this Neovim
nvim +LastSession        # restore that snapshot
```

Switch branches and restore the right session:
```bash
# Session auto-named by branch: "myapp_main"
git checkout main
nvim '+Session load'        # loads "myapp_main" (auto-resolved)

# Switch to feature branch: "myapp_feature-auth"
git checkout feature-auth
nvim '+Session load'        # loads "myapp_feature-auth"
```

**Requirements for `nvim +LastSession` / `nvim '+Session load ...'`:**
the command has to exist when Neovim runs `+cmd`: use `lazy = false` in your plugin spec, or
lazy.nvim's `cmd = { ... }` trigger with that command listed (see [Installation](installation.md)).
