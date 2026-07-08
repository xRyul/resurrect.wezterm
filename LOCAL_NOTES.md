# Local WezTerm restore setup

This fork adds local restore metadata support for WezTerm panes that are running interactive agent sessions or tracked shell commands.

It is intended to be used from a WezTerm config that loads this checkout as a local plugin, for example:

```lua
local resurrect = wezterm.plugin.require('file:///path/to/resurrect.wezterm')
```

A separate WezTerm config module can wire the plugin into keybindings and command-palette entries.

## Suggested keybindings

- `Ctrl+Cmd+S` — save the current workspace.
- `Ctrl+Shift+Cmd+S` — save the current workspace under a custom name.
- `Ctrl+Cmd+R` — fuzzy restore saved workspace/window/tab state.

## Pi and shell restore metadata

Pane save can look up the pane TTY in local runtime registries such as:

```text
~/.pi/agent/logs/pi-jump-tree/runtime/by-tty/<sanitized-tty>.json
~/.config/terminal-session/commands/by-tty/<sanitized-tty>.json
```

Restore priority:

1. Pi pane metadata: run `pi --jump <session-id>:<leaf-id>`.
2. Active shell command metadata: rerun the exact recorded command.
3. Original resurrect alt-screen restore.
4. Original visible text restore.

The TTY key removes a leading `/dev/` and replaces non-filename characters with `_`, matching the runtime registry naming convention.

If the TTY registry is missing, restore falls back to parsing the latest Pi footer in saved pane text (`<session-id>:<leaf-id>`). This lets older saved workspaces recover Pi panes whose registry was not written before saving.

On native Windows with WSL panes, WezTerm may not expose the WSL TTY to Lua. The fork therefore uses the configured WSL home/distro for registry checks when a TTY is available, and otherwise scans visible pane text for Pi's footer and saves only the `pi --jump` command.

## Shell command tracking

Shell command restore expects an external shell hook to write active-command metadata into:

```text
~/.config/terminal-session/commands/by-tty/<sanitized-tty>.json
```

A typical setup marks a command active in `preexec` and inactive in `precmd`, so idle shells do not rerun the last completed command.

## Save feedback and tab colors

A WezTerm config wrapper can show save feedback, write a local save marker, and include summary counts for windows, tabs, panes, tab colors, Pi restores, and shell-command restores.

Custom tab background colors can be saved as `custom_background` and restored onto new tab IDs. Tracking colors by both tab ID and tab title helps restore colors even when WezTerm GUI tab IDs and mux tab IDs differ.

## Save names and overwrite behavior

- Saving a workspace under its current workspace name overwrites that workspace save file.
- Saving a workspace under a custom name writes `state/workspace/<name>.json` and overwrites the same name if reused.
- Use timestamped names like `main-2026-07-02` when snapshots are preferred over overwriting.

## Caveats

- Saved WezTerm state is plaintext JSON and can contain visible shell output, commands, paths, and other sensitive data.
- Restore intentionally reruns active commands. Do not restore untrusted state files.
- When developing against a local checkout, reload local `resurrect.*` submodules from the WezTerm config so config reloads do not keep stale plugin-cache modules.
