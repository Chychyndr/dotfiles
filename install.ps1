#requires -Version 7.3
[CmdletBinding()]
param(
    [switch]$Apply,
    [string[]]$Name = @()
)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Windows is required.' }
$policy = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'apps.json') -Raw | ConvertFrom-Json
$apps = @($policy.apps | Where-Object { $_.install -eq $true -and ($Name.Count -eq 0 -or $_.name -in $Name) })
if ($Name.Count -gt 0) {
    $unknown = @($Name | Where-Object { $_ -notin $apps.name })
    if ($unknown.Count) { throw "Unknown or excluded applications: $($unknown -join ', ')" }
}

# Candidate IDs are checked against the selected source at runtime.
$candidates = @{
    'Firefox' = 'Mozilla.Firefox'
    'Discord' = 'Discord.Discord'
    'qBittorrent' = 'qBittorrent.qBittorrent'
    'uv' = 'astral-sh.uv'
    'LosslessCut' = 'mifi.losslesscut'
}
$plan = foreach ($app in $apps) {
    $id = $app.packageId
    $source = $app.source
    if ($candidates.ContainsKey($app.name)) {
        $id = $candidates[$app.name]
        $source = 'winget'
    }
    [pscustomobject]@{ name=$app.name; source=$source; packageId=$id; method=if ($id -and $source -in @('winget','msstore')) { 'winget' } else { 'manual' } }
}
$plan | Format-Table -AutoSize
if (-not $Apply) {
    Write-Host 'Preview only. Add -Apply to install. No changes were made.'
    return
}
if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw 'Install App Installer from Microsoft Store first.' }
$PSNativeCommandUseErrorActionPreference = $false
$results = foreach ($item in $plan) {
    Write-Host "Processing $($item.name)..."
    if ($item.method -eq 'manual') {
        [pscustomobject]@{ name=$item.name; status='manual'; detail=$item.source }
        continue
    }
    $id = $item.packageId
    $source = $item.source
    & winget.exe show --id $id --exact --source $source --accept-source-agreements --disable-interactivity | Out-Host
    if ($LASTEXITCODE -ne 0) {
        [pscustomobject]@{ name=$item.name; status='manual'; detail='Exact package unavailable' }
        continue
    }
    $found = @(& winget.exe list --id $id --exact --source $source --accept-source-agreements --disable-interactivity)
    $foundCode = $LASTEXITCODE
    if ($foundCode -eq 0 -and (($found -join [Environment]::NewLine) -match [regex]::Escape($id))) {
        [pscustomobject]@{ name=$item.name; status='already-installed'; detail=$id }
        continue
    }
    & winget.exe install --id $id --exact --source $source --accept-source-agreements --accept-package-agreements --disable-interactivity | Out-Host
    $code = $LASTEXITCODE
    [pscustomobject]@{ name=$item.name; status=if ($code -eq 0) { 'installed' } else { 'error' }; detail="$id ($code)" }
}
$report = Join-Path $env:LOCALAPPDATA 'dotfiles-install-report.json'
ConvertTo-Json -InputObject @($results) -Depth 4 | Set-Content -LiteralPath $report -Encoding utf8
$results | Format-Table -AutoSize
Write-Host "Report: $report"
if (@($results | Where-Object status -eq 'error').Count) { exit 1 }
