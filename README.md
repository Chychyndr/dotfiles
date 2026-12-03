# dotfiles

Windows 11 setup and recovery

PowerShell 7.3+ required. Preview is the default.

```powershell
.\install.ps1
.\restore.ps1 -PayloadPath "$env:LOCALAPPDATA\dotfiles-payload"
```

Add `-Apply` only after reviewing the plan. Close affected applications before restoring. Install the listed Windhawk mods first; administrator rights are needed for machine-level settings.

Keep the processed configuration archive and original backups outside this repository. Do not commit raw exports, credentials, or third-party assets.

Applications that require manual installation or protected/hardware-specific settings are listed in the reports. Browser sync, Obsidian, and Omega Proxy Switcher are handled separately. Font files remain in the original local backup.

`backup.ps1` collects local configuration snapshots. It does not publish them.
