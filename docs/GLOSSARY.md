# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in sessions.nvim and where to read
more. How to use the command is in [commands.md](commands.md).

- [Sessions](#sessions)
- [Saving and moving](#saving-and-moving)
- [Marks](#marks)
- [Status display](#status-display)
- [Neovim](#neovim)
- [Tools and libraries](#tools-and-libraries)

## Sessions

| Term | Meaning here | More |
| --- | --- | --- |
| **Session** | A saved workspace: a `.vim` file under `root`, written with `:mksession`, plus sidecar files. | [FEATURES.md](FEATURES.md) |
| **Contextual name** | The name used when you give none: project root plus git branch, for example `myapp_feature-login`. | [configuration.md](configuration.md#session-naming) |
| **Current session** | The one this Neovim last saved or loaded; a bare `:Session save` goes to it. | [commands.md](commands.md) |
| **Last-loaded session** | The remembered name a bare `:Session load` falls back to when the project has no session of its own. | [FEATURES.md](FEATURES.md#remembered-last-loaded-session) |
| **`last` snapshot** (`:LastSession`) | Written on every exit with a real file open (`save_last`): the editor as you quit it, from any project. | [FEATURES.md](FEATURES.md#lastsession) |
| **Autosave, autoload** | Saving on exit (on by default) and loading on a start without arguments (off by default). | [FEATURES.md](FEATURES.md#autoload--autosave) |
| **Stale session** | A session whose recorded git branch no longer exists. | [commands.md](commands.md#stale-sessions) |
| **Tab session** | Only the windows of the current tab page (`save-tab`), stored apart from full sessions. | [session-scoping.md](session-scoping.md#tab-scoped-sessions) |
| **Window-layout snapshot** | Only the split structure (`save-layout`), no files; rebuilt in the current tab, every pane showing the current buffer. | [session-scoping.md](session-scoping.md#window-layout-snapshots) |

## Saving and moving

| Term | Meaning here | More |
| --- | --- | --- |
| **Clean save** (`blacklist`) | Buffers of certain types, filetypes and paths are wiped before saving, so they do not come back. | [FEATURES.md](FEATURES.md#clean-save) |
| **Sidecar** | A small file beside a session for what `:mksession` cannot carry: buffer order, pins, file tree, log views. | [FEATURES.md](FEATURES.md#the-file-tree-comes-back-with-a-session) |
| **Metadata** | The hidden `.{name}.json` with save time, directory, branch and buffer list. | [metadata.md](metadata.md) |
| **`relative_paths`** | Stores the session's directory as a placeholder that becomes the current directory on load. | [portability.md](portability.md#relative_paths) |
| **`root_remap`** | Old-to-new path prefixes applied when loading, for a session from another machine. | [portability.md](portability.md#root_remap) |
| **Toggle-track** | Flips git `skip-worktree` on a session file, so git ignores your local changes to it. | [git-integration.md](git-integration.md) |

## Marks

| Term | Meaning here | More |
| --- | --- | --- |
| **Mark list** | An ordered list of files you jump to by number, with the cursor position remembered. Off by default (`marks.enable`). | [marks.md](marks.md) |
| **Mark, default, pin** | A mark is added at runtime; a default comes from your configuration; a pin is a runtime default stored on this machine. | [marks.md](marks.md#the-three-kinds-of-entry) |
| **Scope** (`marks.scope`) | One list for everything (`global`, default) or one per project and branch (`project`). | [marks.md](marks.md#scope) |
| **Menu** (`edit`, `kit`) | `edit` is a float where each line is a path and saving changes the list; `kit` is the list with a preview. | [marks.md](marks.md#the-menus) |

## Status display

| Term | Meaning here | More |
| --- | --- | --- |
| **Dirty marker** | Shows that the buffer, window or tab layout changed since the last save or load. It is not about unsaved text. | [statusline.md](statusline.md#what-dirty-means-here) |
| **Corner chip** | A short-lived corner label with project and branch, or the session name; it replaces the notification. Needs ui.nvim. | [statusline.md](statusline.md#corner-chip-replaces-the-notify-while-active) |

## Neovim

| Term | Meaning here | More |
| --- | --- | --- |
| **`:mksession`** | Neovim's own session writer, which the plugin builds on. It keeps no tab variables and no tree windows. | [`:help :mksession`](https://neovim.io/doc/user/starting/#%3Amksession) |
| **Health check** | `:checkhealth sessions`: version, optional plugins, configuration, session folder. | [troubleshooting.md](troubleshooting.md) |

## Tools and libraries

| Term | Meaning here | More |
| --- | --- | --- |
| **lib.nvim** | Shared base of the plugins of this family: command layer, notifications, file writes, progress. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **ui.nvim** | Optional: its `ui.kit` draws the corner chip, confirmations and the `kit` mark menu. | [ui.nvim](https://github.com/WKDSteve/ui.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs headless. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
