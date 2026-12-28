# Dotfiles

My configuration files, managed with [chezmoi](https://www.chezmoi.io/). The repo is a
chezmoi **source directory**: files are named for their target paths relative to `$HOME`
(`dot_config/nvim` → `~/.config/nvim`, `dot_gitconfig.tmpl` → `~/.gitconfig`, ...). One source
tree serves both Windows and Linux.

## Usage

- First time on a machine: `chezmoi init --apply brian-guerrero/dotfiles`
- Pull + apply updates: `chezmoi update`
- Preview pending changes: `chezmoi diff`
- Edit a config: `chezmoi edit ~/.config/nvim/init.lua` then `chezmoi apply`
- Pick up an out-of-band change (an app or Omarchy edited a file): `chezmoi diff`, then
  `chezmoi re-add <file>`. Templates (Git, herdr) are skipped by `re-add`; edit their source.

To keep the clone somewhere other than `~/.local/share/chezmoi`, set `sourceDir` in
`~/.config/chezmoi/chezmoi.toml`.

## Packages (Windows)

`.chezmoidata/packages.yaml` is the source of truth for what this setup installs, split by
manager:

- **scoop** owns CLI tools (`scoop:` key). `run_onchange_before_windows-scoop-packages.ps1.tmpl`
  installs scoop if missing, adds the buckets, and installs the apps.
- **winget** owns GUI apps and toolchains scoop doesn't carry well (`winget:` key).
  `run_onchange_before_windows-winget-packages.ps1.tmpl` installs each id that isn't already
  present. Large packages (Visual Studio, Docker Desktop) may raise a UAC prompt.

Both scripts run on `chezmoi apply`, re-run whenever their slice of the YAML changes, and
skip anything already installed. To add a tool: install it by hand, add the id to the
right list, `chezmoi apply`. Regenerate a list from the current machine:

```powershell
# scoop
(scoop export | ConvertFrom-Json).apps | Where-Object Source |
  ForEach-Object { "    - $($_.Source)/$($_.Name)" }
# winget (curate the result — export also dumps runtime deps and OS components)
(winget export -o - | ConvertFrom-Json).Sources.Packages.PackageIdentifier |
  ForEach-Object { "    - $_" }
```

## What gets deployed

| Config | Target (Linux) | Target (Windows) |
|---|---|---|
| Git | `~/.gitconfig`, `~/.config/git/ignore` | same |
| SSH hosts | `~/.ssh/config` | same |
| herdr | `~/.config/herdr/config.toml` | `%APPDATA%\herdr\config.toml` |
| Oh My Posh theme | `~/.config/oh-my-posh/brianguerrero.omp.json` | same |
| PowerShell profile | `~/.config/powershell/Microsoft.PowerShell_profile.ps1` | `…/Documents/PowerShell/Microsoft.PowerShell_profile.ps1` |
| Neovim | `~/.config/nvim` | n/a |
| Ghostty | `~/.config/ghostty/config` | n/a (no Windows build) |
| Omarchy: bindings, bar, own plugins, rain-fox colors | `~/.config/hypr`, `~/.config/omarchy` | n/a |

## Platform notes

- **Git** is a template: line endings (`autocrlf`) and credential helpers differ per OS.
- **PowerShell profile on Windows**: `$PROFILE` is fixed under Documents (and this account's
  Documents is OneDrive-redirected), so `run_onchange_after_windows-powershell-profile.ps1.tmpl`
  writes the profile to the real path resolved via `[Environment]::GetFolderPath('MyDocuments')`.
  On Linux the profile is deployed normally to `~/.config/powershell/`.
- **herdr** is one shared config, `.chezmoitemplates/herdr.toml`. On Windows herdr reads
  `%APPDATA%\herdr\config.toml`, next to its own runtime state, so
  `run_onchange_after_windows-herdr-config.ps1.tmpl` writes the config there whenever it
  changes. This is one-way (source → `%APPDATA%`): edit the template, not the deployed file.
- **Omarchy**: only personal files are tracked. Stock files, including tmux, stay with
  Omarchy so its updates keep working. Ghostty takes its colors from the current Omarchy
  theme, and Omarchy generates them for rain-fox from its `colors.toml`. The rain-fox
  wallpapers aren't in the repo.
- **Line endings**: `.gitattributes` keeps every file LF on both machines.
