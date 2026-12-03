#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Windows is required.' }
$out = Join-Path $env:LOCALAPPDATA ('dotfiles-backup\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-probe-' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $out -Force | Out-Null
$roam = $env:APPDATA
$local = $env:LOCALAPPDATA
$homeDir = $env:USERPROFILE
$roots = [ordered]@{
    MakuTweaker = @((Join-Path $roam 'MakuTweaker'),(Join-Path $local 'MakuTweaker'))
    KeeWeb = @((Join-Path $roam 'KeeWeb'),(Join-Path $local 'KeeWeb'))
    Fork = @((Join-Path $roam 'Fork'),(Join-Path $local 'Fork'))
    Liner = @((Join-Path $roam '@liner'),(Join-Path $local '@linerclient-updater'))
    OpenCode = @((Join-Path $roam 'ai.opencode.desktop'),(Join-Path $local 'ai.opencode.desktop'),(Join-Path $homeDir '.config\opencode'),(Join-Path $homeDir '.local\share\opencode'))
    Windhawk = @((Join-Path $env:PROGRAMDATA 'Windhawk\Engine\ModsWritable'),(Join-Path $env:PROGRAMDATA 'Windhawk\UIData'),(Join-Path $env:PROGRAMDATA 'Windhawk\Engine'),(Join-Path $env:ProgramFiles 'Windhawk'))
    Everything = @((Join-Path $roam 'Everything'),(Join-Path $local 'Everything'))
    Helium = @((Join-Path $local 'imput\Helium\User Data'),(Join-Path $local 'Helium\User Data'),(Join-Path $local 'imputnet\Helium\User Data'))
    VisualStudio = @((Join-Path ([Environment]::GetEnvironmentVariable('ProgramFiles(x86)')) 'Microsoft Visual Studio\Installer'))
    PowerShell = @((Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell'),(Join-Path $homeDir 'Documents\PowerShell'))
    NVIDIA = @((Join-Path $env:PROGRAMDATA 'NVIDIA Corporation\Drs'),(Join-Path $local 'NVIDIA Corporation\NVIDIA App'))
}
function Get-Tree([string]$root,[int]$depth=3,[string]$prefix='') {
    if ($depth -lt 0) { return }
    $items = @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue | Select-Object -First 150)
    foreach ($item in $items) {
        $name = $item.Name
        if ($name -match '(?i)^(cache|code cache|gpucache|dawn.*cache|crashpad|logs?|temp|tmp|node_modules|\.git|indexeddb|service worker|session storage|network|blob_storage)$') { continue }
        $rel = if ($prefix) { Join-Path $prefix $name } else { $name }
        $isLink = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
        [pscustomobject]@{
            path = $rel
            directory = $item.PSIsContainer
            size = if ($item.PSIsContainer) { $null } else { $item.Length }
            reparse = $isLink
        }
        if ($item.PSIsContainer -and -not $isLink -and $depth -gt 0) {
            Get-Tree $item.FullName ($depth-1) $rel
        }
    }
}
$data = [ordered]@{}
$errors = [System.Collections.Generic.List[object]]::new()
foreach ($app in $roots.Keys) {
    Write-Host "Inspecting $app..."
    try {
        $data[$app] = @(foreach ($root in $roots[$app]) {
            $exists = Test-Path -LiteralPath $root
            [pscustomobject]@{
                root = $root
                exists = $exists
                entries = if ($exists) { @(Get-Tree $root) } else { @() }
            }
        })
    } catch { $errors.Add(@{section=$app; error=$_.Exception.Message}) }
}
try {
    $data['registry'] = @(foreach ($root in @('HKCU:\Software','HKLM:\Software','HKLM:\Software\WOW6432Node')) {
        foreach ($key in Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '(?i)fork|keeweb|liner|opencode|maku|soundpad|windhawk' }) {
            [pscustomobject]@{ path=$key.Name; valueNames=@($key.GetValueNames()); subkeys=@($key.GetSubKeyNames()) }
        }
    })
} catch { $errors.Add(@{section='registry';error=$_.Exception.Message}) }
try {
    $data['power'] = @(& powercfg.exe /query 2>&1 | ForEach-Object { "$_" })
} catch { $errors.Add(@{section='power';error=$_.Exception.Message}) }
$data['profiles'] = @(foreach ($path in @($PROFILE.CurrentUserAllHosts,$PROFILE.CurrentUserCurrentHost,(Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\profile.ps1'),(Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Microsoft.PowerShell_profile.ps1'))) {
    @{ path=$path; exists=(Test-Path -LiteralPath $path) }
})
$data['errors'] = @($errors.ToArray())
$probeFile = Join-Path $out 'probe.json'
ConvertTo-Json -InputObject $data -Depth 12 | Set-Content -LiteralPath $probeFile -Encoding UTF8
Write-Host "Probe saved: $probeFile" -ForegroundColor Green
Write-Host 'Only filenames, registry value names and power settings were collected. Review before sharing.'
