#requires -Version 7.3
[CmdletBinding()]
param(
    [string]$PayloadPath = (Join-Path $PSScriptRoot 'configs'),
    [ValidateSet('Windows','Apps','Power','Browsers','Extensions','Windhawk','WindhawkSources')]
    [string[]]$Section = @('Windows','Apps','Power','Browsers','Extensions','Windhawk'),
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Windows is required.' }
$PSNativeCommandUseErrorActionPreference = $false
$root = (Resolve-Path -LiteralPath $PayloadPath).Path
$policy = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'apps.json') -Raw | ConvertFrom-Json
$approved = @($policy.apps | Where-Object { $_.install -eq $true -and $_.backup -eq $true } | Select-Object -ExpandProperty name)
$manifest = Get-Content -LiteralPath (Join-Path $root 'manifest.json') -Raw | ConvertFrom-Json
if ($manifest.schemaVersion -ne 1) { throw 'Unsupported payload schema.' }
$base = Join-Path $env:LOCALAPPDATA 'dotfiles-rollback'
$rollback = Join-Path $base ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
$results = [System.Collections.Generic.List[object]]::new()
$undo = [System.Collections.Generic.List[object]]::new()
$isAdmin = ([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$destRoots = @{
    APPDATA = $env:APPDATA
    LOCALAPPDATA = $env:LOCALAPPDATA
    DOCUMENTS = [Environment]::GetFolderPath('MyDocuments')
    USERPROFILE = $env:USERPROFILE
    PROGRAMDATA = $env:PROGRAMDATA
    'ProgramFiles(x86)' = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    ProgramFiles = $env:ProgramFiles
}
function Result($group,$target,$status,$detail='') {
    $results.Add([pscustomobject]@{ section=$group; target=$target; status=$status; detail=$detail })
}
function Read-Json([string]$path) {
    Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
}
function Assert-Within([string]$basePath,[string]$candidate) {
    $fullBase = [IO.Path]::GetFullPath($basePath).TrimEnd('\') + '\'
    $full = [IO.Path]::GetFullPath($candidate)
    if (-not $full.StartsWith($fullBase,[StringComparison]::OrdinalIgnoreCase)) { throw "Path escapes allowed root: $candidate" }
    return $full
}
function Source-Path([string]$relative) {
    if ([IO.Path]::IsPathRooted($relative)) { throw "Absolute payload path: $relative" }
    Assert-Within $root (Join-Path $root $relative)
}
function Destination-Path([string]$template) {
    if ($template -notmatch '^%([^%]+)%\\(.+)$') { throw "Unsupported destination: $template" }
    $key = $Matches[1]
    $tail = $Matches[2]
    if (-not $destRoots.ContainsKey($key) -or -not $destRoots[$key]) { throw "Unsupported destination root: $key" }
    Assert-Within $destRoots[$key] (Join-Path $destRoots[$key] $tail)
}
function Assert-NoLink([string]$path) {
    $current = $path
    while ($current) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Reparse point requires manual handling: $current" }
        }
        $parent = Split-Path -Parent $current
        if (-not $parent -or $parent -eq $current) { break }
        $current = $parent
    }
}
function Save-Previous([string]$path) {
    $index = $undo.Count
    $existed = Test-Path -LiteralPath $path -PathType Leaf
    $saved = $null
    if ($existed) {
        $saved = Join-Path $rollback ("files\" + $index)
        New-Item -ItemType Directory -Path (Split-Path -Parent $saved) -Force | Out-Null
        Copy-Item -LiteralPath $path -Destination $saved
    }
    $undo.Add([pscustomobject]@{ type='file'; target=$path; existed=$existed; backup=$saved })
}
function Save-Reg([string]$path) {
    $provider = 'Registry::' + $path
    if (-not (Test-Path -LiteralPath $provider)) { throw "Registry key missing: $path" }
    $saved = Join-Path $rollback ("registry\" + $undo.Count + '.reg')
    New-Item -ItemType Directory -Path (Split-Path -Parent $saved) -Force | Out-Null
    & reg.exe export $path $saved /y | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Registry backup failed: $path" }
    $undo.Add([pscustomobject]@{ type='registry'; target=$path; existed=$true; backup=$saved })
}
function Merge-Json($old,$patch) {
    foreach ($key in $patch.Keys) {
        if ($old[$key] -is [System.Collections.IDictionary] -and $patch[$key] -is [System.Collections.IDictionary]) {
            Merge-Json $old[$key] $patch[$key]
        } else { $old[$key] = $patch[$key] }
    }
}
function Restore-File([string]$group,[string]$src,[string]$dst,[string]$mode) {
    try {
        Assert-NoLink $dst
        if ($mode -notin @('copy','merge-json','append-user-js')) { throw "Unsupported mode: $mode" }
        if ($dst.StartsWith($env:PROGRAMDATA + '\',[StringComparison]::OrdinalIgnoreCase) -and -not $isAdmin -and $Apply) { Result $group $dst 'manual' 'Administrator required'; return }
        if (-not $Apply) { Result $group $dst 'planned' $mode; return }
        $content = $null
        if ($mode -eq 'merge-json') {
            $patch = Read-Json $src
            if ($patch -isnot [System.Collections.IDictionary]) { throw 'Expected a JSON object.' }
            $old = if (Test-Path -LiteralPath $dst) { Read-Json $dst } else { @{} }
            if ($old -isnot [System.Collections.IDictionary]) { throw 'Existing config is not a JSON object.' }
            Merge-Json $old $patch
            $content = ConvertTo-Json -InputObject $old -Depth 100
        } elseif ($mode -eq 'append-user-js') {
            $patch = Get-Content -LiteralPath $src -Raw
            $existing = if (Test-Path -LiteralPath $dst) { Get-Content -LiteralPath $dst -Raw } else { '' }
            $existing = [regex]::Replace($existing,'(?ms)^// dotfiles BEGIN\r?\n.*?^// dotfiles END\r?\n?','')
            $content = $existing.TrimEnd() + [Environment]::NewLine + '// dotfiles BEGIN' + [Environment]::NewLine + $patch.TrimEnd() + [Environment]::NewLine + '// dotfiles END'
        }
        if ($mode -eq 'copy' -and (Test-Path -LiteralPath $dst -PathType Leaf) -and (Get-FileHash -LiteralPath $src).Hash -eq (Get-FileHash -LiteralPath $dst).Hash) {
            Result $group $dst 'unchanged'; return
        }
        Save-Previous $dst
        New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
        if ($mode -eq 'copy') { Copy-Item -LiteralPath $src -Destination $dst -Force }
        else { Set-Content -LiteralPath $dst -Value $content -Encoding utf8 }
        Result $group $dst 'restored'
    } catch { Result $group $dst 'error' $_.Exception.Message }
}

# Preflight the entire manifest before any configuration is changed.
if ($manifest.checksums) {
    foreach ($property in $manifest.checksums.PSObject.Properties) {
        $src = Source-Path $property.Name
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "Payload file missing: $src" }
        Assert-NoLink $src
        if ((Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash -ne $property.Value) { throw "Payload checksum mismatch: $src" }
    }
}
$targets = @{}
foreach ($entry in $manifest.files) {
    if ($entry.app -ne 'Windows' -and $entry.app -notin $approved) { throw "Unapproved payload application: $($entry.app)" }
    if ($entry.section -notin @('Windows','Apps','Windhawk','WindhawkSources')) { throw 'Unexpected manifest section.' }
    $src = Source-Path $entry.source
    $dst = Destination-Path $entry.destination
    if ($targets.ContainsKey($dst)) { throw "Duplicate destination: $dst" }
    $targets[$dst] = $true
    if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "Payload file missing: $src" }
    Assert-NoLink $src
    if ((Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash -ne $entry.sha256) { throw "Payload checksum mismatch: $src" }
}
if ($Apply) {
    New-Item -ItemType Directory -Path $rollback -Force | Out-Null
    Write-Host "Previous settings will be saved in $rollback"
    Write-Warning 'Close applications before restoring. Windhawk mods must be installed first.'
}

$running = @{
    'VS Code'=@('Code'); 'Firefox'=@('firefox'); 'Zen Browser'=@('zen'); 'Helium'=@('helium')
    'PowerToys'=@('PowerToys'); 'ShareX'=@('ShareX'); 'Everything'=@('Everything','Everything64')
    'Discord'=@('Discord'); 'BetterDiscord'=@('Discord'); 'OBS Studio'=@('obs64'); 'VLC'=@('vlc')
    'Audacity'=@('Audacity'); 'qBittorrent'=@('qbittorrent'); 'LosslessCut'=@('LosslessCut')
    'KeeWeb'=@('KeeWeb'); 'Prism Launcher'=@('prismlauncher')
    'Fork'=@('Fork'); 'Liner'=@('Liner'); 'OpenCode'=@('opencode')
    'TgWsProxy'=@('TgWsProxy'); 'NVIDIA App / Control Panel'=@('NVIDIA app','NVIDIAApp')
}
$windhawkRoot = 'HKLM:\SOFTWARE\Windhawk'
$modList = Join-Path $root 'windhawk\mods.json'
$mods = if (Test-Path -LiteralPath $modList) { @(Read-Json $modList) } else { @() }
$modsMissing = @($mods | Where-Object { -not (Test-Path -LiteralPath (Join-Path "$windhawkRoot\Engine\Mods" $_.id)) })
foreach ($entry in $manifest.files) {
    if ($entry.section -notin $Section) { continue }
    $src = Source-Path $entry.source
    $dst = Destination-Path $entry.destination
    if ($entry.section -eq 'Windhawk' -and ($mods.Count -eq 0 -or $modsMissing.Count -gt 0)) { Result 'Windhawk' $dst 'manual' 'Install all listed Windhawk mods first'; continue }
    if ($Apply -and $entry.app -eq 'Windows Terminal' -and @(Get-Process -Name WindowsTerminal -ErrorAction SilentlyContinue).Count) { Result $entry.app $dst 'manual' 'Run from classic PowerShell console with Windows Terminal closed'; continue }
    if ($Apply -and $running.ContainsKey($entry.app) -and @(Get-Process -Name $running[$entry.app] -ErrorAction SilentlyContinue).Count) { Result $entry.app $dst 'manual' 'Application still running'; continue }
    Restore-File $entry.app $src $dst $entry.mode
}

if ('Windows' -in $Section) {
    $win = Read-Json (Join-Path $PSScriptRoot 'windows\settings.json')
    foreach ($key in $win.registry.Keys) {
        try {
            if ($key -notmatch '^HKCU:\\') { throw 'Only current-user Windows keys are allowed.' }
            if ($Apply) {
                Save-Reg ($key -replace '^HKCU:\\','HKEY_CURRENT_USER\')
                foreach ($name in $win.registry[$key].Keys) {
                    $v = $win.registry[$key][$name]
                    New-ItemProperty -LiteralPath $key -Name $name -Value $v.value -PropertyType $v.kind -Force | Out-Null
                }
            }
            Result 'Windows' $key $(if ($Apply) {'restored'} else {'planned'})
        } catch { Result 'Windows' $key 'error' $_.Exception.Message }
    }
    $wall = [Environment]::ExpandEnvironmentVariables($win.wallpaper)
    if (Test-Path -LiteralPath $wall -PathType Leaf) {
        if ($Apply) { Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name WallPaper -Value $wall }
        Result 'Windows' 'Wallpaper' $(if ($Apply) {'restored'} else {'planned'}) $wall
    } else { Result 'Windows' 'Wallpaper' 'manual' 'Original image not present on this Windows installation.' }
    $cursorKey = 'HKCU:\Control Panel\Cursors'
    $roles = @('Arrow','Help','AppStarting','Wait','Crosshair','IBeam','NWPen','No','SizeNS','SizeWE','SizeNWSE','SizeNESW','SizeAll','UpArrow','Hand','Pin','Person')
    $cursorDir = Join-Path $env:LOCALAPPDATA 'dotfiles-assets\cursors'
    $cursorFiles = @($roles | ForEach-Object { Join-Path $cursorDir $win.cursor.roles[$_] })
    $missing = @($cursorFiles | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })
    try {
        $cursorPayload = @($manifest.files | Where-Object { $_.section -eq 'Windows' -and $_.source -like 'assets/cursors/*' })
        if ($missing.Count -gt 0 -and ($Apply -or $cursorPayload.Count -ne $roles.Count)) {
            Result 'Windows' 'Cursor scheme' 'manual' 'Install the saved cursor files from the original local payload first.'
        } else {
        if ($Apply) {
            Save-Reg 'HKEY_CURRENT_USER\Control Panel\Cursors'
            $reg = Get-Item -LiteralPath $cursorKey
            for ($i=0; $i -lt $roles.Count; $i++) { $reg.SetValue($roles[$i],$cursorFiles[$i],[Microsoft.Win32.RegistryValueKind]::ExpandString) }
            $reg.SetValue('',$win.cursor.scheme)
            $reg.SetValue('CursorBaseSize',[int]$win.cursor.size,[Microsoft.Win32.RegistryValueKind]::DWord)
            $reg.SetValue('Scheme Source',1,[Microsoft.Win32.RegistryValueKind]::DWord)
            $schemeKey = Join-Path $cursorKey 'Schemes'
            if (-not (Test-Path -LiteralPath $schemeKey)) { New-Item -Path $schemeKey | Out-Null }
            New-ItemProperty -LiteralPath $schemeKey -Name $win.cursor.scheme -Value ($cursorFiles -join ',') -PropertyType String -Force | Out-Null
        }
        Result 'Windows' 'Cursor scheme' $(if ($Apply) {'restored'} else {'planned'}) $win.cursor.scheme
        }
    } catch { Result 'Windows' 'Cursor scheme' 'error' $_.Exception.Message }
    Result 'Windows' 'Default apps / display / audio / fonts / pins' 'manual' 'See payload inventories; Windows-protected and hardware-specific settings are not forced.'
}

if ('Browsers' -in $Section) {
    foreach ($browser in @(@{slug='firefox';app='Firefox';folder='Mozilla\Firefox';process='firefox'},@{slug='zen';app='Zen Browser';folder='zen';process='zen'})) {
        $src = Join-Path $root ("browsers\" + $browser.slug + '\user.js')
        $profileRoot = Join-Path $env:APPDATA ($browser.folder + '\Profiles')
        $profiles = @(Get-ChildItem -LiteralPath $profileRoot -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'prefs.js') })
        if (-not (Test-Path -LiteralPath $src)) { Result $browser.app $src 'manual' 'No saved UI preferences'; continue }
        if ($profiles.Count -ne 1) { Result $browser.app $profileRoot 'manual' 'Start browser once; select the correct profile manually if several exist'; continue }
        if ($Apply -and @(Get-Process -Name $browser.process -ErrorAction SilentlyContinue).Count) { Result $browser.app $profileRoot 'manual' 'Close browser first'; continue }
        Restore-File $browser.app $src (Join-Path $profiles[0].FullName 'user.js') 'append-user-js'
        Result $browser.app 'Extensions' 'manual' 'Restore using browser sync or saved extension ID list.'
    }
}
if ('Extensions' -in $Section) {
    $file = Join-Path $root 'apps\vscode\extensions.json'
    if (Test-Path -LiteralPath $file) {
        foreach ($extension in @(Read-Json $file)) {
            $id = ($extension -split '@',2)[0]
            if ($id -notmatch '^[A-Za-z0-9_-]+\.[A-Za-z0-9_.-]+$') { Result 'VS Code' $id 'error' 'Invalid extension ID'; continue }
            if (-not $Apply) { Result 'VS Code' $id 'planned' 'Install extension'; continue }
            if (-not (Get-Command code -ErrorAction SilentlyContinue)) { Result 'VS Code' $id 'manual' 'VS Code CLI unavailable'; continue }
            $installed = @(& code --list-extensions)
            if ($id -in $installed) { Result 'VS Code' $id 'unchanged'; continue }
            & code --install-extension $id | Out-Host
            Result 'VS Code' $id $(if ($LASTEXITCODE -eq 0) {'restored'} else {'error'})
        }
    }
}
if ('Windhawk' -in $Section) {
    $regFile = Join-Path $root 'windhawk\settings.reg'
    if ($mods.Count -eq 0 -or $modsMissing.Count -gt 0) {
        Result 'Windhawk' 'Mod installation' 'manual' ('Install missing mods first: ' + ($modsMissing.id -join ', '))
    } elseif (-not (Test-Path -LiteralPath $regFile)) { Result 'Windhawk' $regFile 'error' 'Missing settings export' }
    elseif (-not $isAdmin -and $Apply) { Result 'Windhawk' 'Registry' 'manual' 'Administrator required' }
    else {
        try {
            $raw = Get-Content -LiteralPath $regFile -Raw
            $headers = [regex]::Matches($raw,'(?m)^\[([^\]\r\n]+)\]\r?$')
            if ($headers.Count -eq 0 -or $raw -match '(?m)^\s*(?:\[-|(?:"[^"]+"|@)=-\s*$)') { throw 'Invalid or destructive Windhawk registry export.' }
            foreach ($header in $headers) {
                $k = $header.Groups[1].Value
                if ($k -notmatch '^HKEY_LOCAL_MACHINE\\SOFTWARE\\Windhawk\\(?:(?:Engine\\)?Settings|Engine\\Mods\\[a-z0-9-]+\\Settings|Engine\\ModsWritable\\[a-z0-9-]+\\LocalStorage)$') { throw "Unexpected registry key: $k" }
            }
            if ($Apply) {
                Save-Reg 'HKEY_LOCAL_MACHINE\SOFTWARE\Windhawk'
                & reg.exe import $regFile /reg:64 | Out-Null
                if ($LASTEXITCODE -ne 0) { throw 'Windhawk registry import failed.' }
                foreach ($mod in $mods) {
                    $key = Join-Path "$windhawkRoot\Engine\Mods" $mod.id
                    New-ItemProperty -LiteralPath $key -Name Disabled -Value ([int][bool]$mod.disabled) -PropertyType DWord -Force | Out-Null
                }
            }
            Result 'Windhawk' 'Mod and global settings' $(if ($Apply) {'restored'} else {'planned'}) 'Restart Windhawk manually afterward.'
        } catch { Result 'Windhawk' 'Registry' 'error' $_.Exception.Message }
    }
}
if ('Power' -in $Section) {
    $power = Read-Json (Join-Path $PSScriptRoot 'windows\power.json')
    try {
        if (-not $Apply) { Result 'Power' $power.name 'planned' "$($power.settings.Count) AC/DC settings" }
        elseif (-not $isAdmin) { Result 'Power' $power.name 'manual' 'Administrator required' }
        else {
            $active = @(& powercfg.exe /getactivescheme)
            $previous = [regex]::Match(($active -join ' '),'[0-9a-fA-F-]{36}').Value
            $old = Join-Path $rollback 'power-before.txt'
            & powercfg.exe /query | Set-Content -LiteralPath $old -Encoding utf8
            $undo.Add([pscustomobject]@{type='power';target=$previous;backup=$old;existed=$true})
            $schemes = (& powercfg.exe /list) -join ' '
            if ($schemes -match [regex]::Escape($power.guid)) {
                Result 'Power' $power.name 'manual' 'Saved scheme already exists; preserve its current values.'
            } else {
                & powercfg.exe /duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61 $power.guid | Out-Host
                if ($LASTEXITCODE -ne 0) { throw 'Cannot create Ultimate Performance scheme.' }
                try {
                    $failed = 0
                    foreach ($setting in $power.settings) {
                        & powercfg.exe /setacvalueindex $power.guid $setting.subgroup $setting.setting $setting.ac | Out-Null
                        if ($LASTEXITCODE -ne 0) { $failed++ }
                        & powercfg.exe /setdcvalueindex $power.guid $setting.subgroup $setting.setting $setting.dc | Out-Null
                        if ($LASTEXITCODE -ne 0) { $failed++ }
                    }
                    if ($failed) { throw "$failed unsupported or failed power values; target was not activated." }
                    & powercfg.exe /setactive $power.guid | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw 'Cannot activate target power scheme.' }
                    Result 'Power' $power.name 'restored'
                } catch {
                    & powercfg.exe /delete $power.guid | Out-Null
                    throw
                }
            }
        }
    } catch { Result 'Power' $power.name 'error' $_.Exception.Message }
}
$results | Format-Table -AutoSize
if ($Apply) {
    ConvertTo-Json -InputObject @($undo.ToArray()) -Depth 6 | Set-Content -LiteralPath (Join-Path $rollback 'undo.json') -Encoding utf8
    ConvertTo-Json -InputObject @($results.ToArray()) -Depth 6 | Set-Content -LiteralPath (Join-Path $rollback 'report.json') -Encoding utf8
    Write-Host "Report and previous values: $rollback"
    Write-Host 'Sign out and back in to reload Windows appearance. Restart affected apps.'
} else { Write-Host 'Preview only. No settings changed. Add -Apply after reviewing the plan.' }
if (@($results | Where-Object status -eq 'error').Count) { exit 1 }
