# dotfiles

Manual Windows 11 setup and recovery. PowerShell 7.3+ required.

## Restore

```powershell
.\install.ps1
.\restore.ps1
```

Preview is the default. Add `-Apply` after reviewing the plan; close affected applications first.

The public snapshot in `configs/` excludes credentials, recent-file history, private paths, and third-party binary assets. Install the listed Windhawk mods first. Restore custom cursor files, icon resources and fonts from the original private backup; the public snapshot contains their configuration only. Browser sync, Obsidian and Omega Proxy Switcher are handled separately.

For the full local snapshot:

```powershell
.\restore.ps1 -PayloadPath "$env:LOCALAPPDATA\dotfiles-payload"
```

## Export

```powershell
.\backup.ps1
```

Exports are local and may contain private data. Never commit raw exports. No scheduled or automatic backup or upload is configured.

`prepare-payload.py` reconstructs the reviewed December 3 snapshot from the original exports. The `--public` option prepares the reviewed public snapshot in `configs/` only if the input matches its pinned checksum. It does not publish or overwrite a different snapshot.

Some installation and hardware-specific settings still require manual steps. Full recovery on a fresh Windows installation has not been tested.
