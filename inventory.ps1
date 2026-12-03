#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Windows is required.' }
$out = Join-Path $env:LOCALAPPDATA ('dotfiles-inventory\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $out -Force | Out-Null
$report = [ordered]@{}
$errors = [System.Collections.Generic.List[object]]::new()

function Collect($name, [scriptblock]$action) {
    Write-Host "Collecting $name..."
    try { $report[$name] = & $action }
    catch {
        $errors.Add([pscustomobject]@{ section = $name; error = $_.Exception.GetType().Name })
        Write-Warning "$name failed; continuing."
    }
}

function SafePath([string]$path) {
    if (-not $path) { return $path }
    foreach ($key in @('LOCALAPPDATA','APPDATA','USERPROFILE','PROGRAMDATA','SystemRoot','ProgramFiles(x86)','ProgramFiles')) {
        $value = [Environment]::GetEnvironmentVariable($key)
        if ($value -and ($path.Equals($value, [StringComparison]::OrdinalIgnoreCase) -or $path.StartsWith($value.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase))) {
            return ('%' + $key + '%' + $path.Substring($value.Length))
        }
    }
    return $path
}

function RegistryValues($path, [string[]]$names) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    $key = Get-Item -LiteralPath $path
    $result = [ordered]@{}
    foreach ($name in $names) {
        if ($key.GetValueNames() -contains $name) { $result[$name] = $key.GetValue($name) }
    }
    return $result
}

Collect 'windows' {
    $os = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    @{ edition = $os.EditionID; displayVersion = $os.DisplayVersion; build = "$($os.CurrentBuild).$($os.UBR)"; architecture = $env:PROCESSOR_ARCHITECTURE }
}

Collect 'desktopApps' {
    $roots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    $apps = foreach ($root in $roots) {
        if (Test-Path $root) {
            foreach ($item in Get-ChildItem $root) {
                $a = Get-ItemProperty -LiteralPath $item.PSPath
                if ($a.DisplayName) {
                    [pscustomobject]@{ name = $a.DisplayName; version = $a.DisplayVersion; publisher = $a.Publisher; scope = if ($root.StartsWith('HKCU')) {'user'} else {'machine'} }
                }
            }
        }
    }
    $apps | Sort-Object name, version, publisher, scope -Unique
}

Collect 'storeApps' {
    Get-AppxPackage | Where-Object { -not $_.IsFramework -and -not $_.IsResourcePackage } |
        Select-Object Name, Version, NonRemovable | Sort-Object Name
}

Collect 'winget' {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { return @{ available = $false } }
    $export = Join-Path $out 'winget.json'
    $oldPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $messages = @(& winget.exe export --output $export --include-versions --accept-source-agreements --disable-interactivity 2>&1)
        $exitCode = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldPreference }
    $messages | ForEach-Object { "$_" } | Set-Content -LiteralPath (Join-Path $out 'winget.log') -Encoding UTF8
    @{ available = $true; exitCode = $exitCode; exported = (Test-Path -LiteralPath $export) }
}

Collect 'defaultApps' {
    $roots = [ordered]@{
        extensions = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts'
        protocols = 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations'
    }
    foreach ($type in $roots.Keys) {
        if (Test-Path $roots[$type]) {
            foreach ($item in Get-ChildItem $roots[$type]) {
                $choice = Get-ItemProperty -LiteralPath (Join-Path $item.PSPath 'UserChoice') -ErrorAction SilentlyContinue
                if ($choice.ProgId) {
                    [pscustomobject]@{ type = $type; association = $item.PSChildName; progId = $choice.ProgId }
                }
            }
        }
    }
}

Collect 'cursors' {
    $key = Get-Item 'HKCU:\Control Panel\Cursors'
    $roles = @('Arrow','Help','AppStarting','Wait','Crosshair','IBeam','NWPen','No','SizeNS','SizeWE','SizeNWSE','SizeNESW','SizeAll','UpArrow','Hand','Pin','Person')
    $files = foreach ($role in $roles) {
        $raw = $key.GetValue($role, '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $path = [Environment]::ExpandEnvironmentVariables([string]$raw)
        [pscustomobject]@{ role = $role; path = SafePath $path; exists = if ($path) { Test-Path -LiteralPath $path -PathType Leaf } else { $null } }
    }
    $schemes = 'HKCU:\Control Panel\Cursors\Schemes'
    @{
        activeScheme = $key.GetValue('')
        settings = RegistryValues 'HKCU:\Control Panel\Cursors' @('CursorBaseSize','Scheme Source','ContactVisualization','GestureVisualization')
        roles = @($files)
        savedSchemes = if (Test-Path $schemes) { @((Get-Item $schemes).GetValueNames()) } else { @() }
    }
}

Collect 'appearance' {
    @{
        theme = RegistryValues 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' @('AppsUseLightTheme','SystemUsesLightTheme','EnableTransparency','ColorPrevalence')
        colors = RegistryValues 'HKCU:\Software\Microsoft\Windows\DWM' @('ColorPrevalence','AccentColor','AccentColorInactive','ColorizationColor')
        wallpaper = SafePath ((Get-ItemProperty 'HKCU:\Control Panel\Desktop').WallPaper)
        explorer = RegistryValues 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' @('Hidden','HideFileExt','ShowSuperHidden','LaunchTo','TaskbarAl','TaskbarDa','TaskbarMn','ShowTaskViewButton')
        mouse = RegistryValues 'HKCU:\Control Panel\Mouse' @('MouseSensitivity','MouseSpeed','MouseThreshold1','MouseThreshold2','SwapMouseButtons','DoubleClickSpeed')
        keyboard = RegistryValues 'HKCU:\Control Panel\Keyboard' @('KeyboardDelay','KeyboardSpeed')
        layouts = @(Get-WinUserLanguageList | Select-Object LanguageTag, InputMethodTips)
    }
}

$baseDirs = @($env:PROGRAMDATA,$env:APPDATA,$env:LOCALAPPDATA,$env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)')) | Where-Object { $_ }

Collect 'windhawk' {
    $roots = @('HKLM:\SOFTWARE\Windhawk','HKCU:\SOFTWARE\Windhawk','HKLM:\SOFTWARE\WOW6432Node\Windhawk','HKCU:\SOFTWARE\WOW6432Node\Windhawk')
    $registry = foreach ($root in $roots) {
        if (Test-Path $root) {
            $mods = foreach ($relative in @('Engine\Mods','Engine\ModsWritable')) {
                $location = Join-Path $root $relative
                if (Test-Path $location) {
                    foreach ($mod in Get-ChildItem $location) {
                        [pscustomobject]@{
                            id = $mod.PSChildName
                            store = $relative
                            version = $mod.GetValue('Version')
                            disabled = $mod.GetValue('Disabled')
                            hasSettings = Test-Path -LiteralPath (Join-Path $mod.PSPath 'Settings')
                            hasLocalStorage = Test-Path -LiteralPath (Join-Path $mod.PSPath 'LocalStorage')
                        }
                    }
                }
            }
            [pscustomobject]@{ root = $root; hasAppSettings = Test-Path (Join-Path $root 'Settings'); hasEngineSettings = Test-Path (Join-Path $root 'Engine\Settings'); mods = @($mods) }
        }
    }
    $dirs = foreach ($base in $baseDirs) {
        $dir = Join-Path $base 'Windhawk'
        if (Test-Path -LiteralPath $dir) {
            [pscustomobject]@{
                path = SafePath $dir
                folders = @(Get-ChildItem -LiteralPath $dir -Directory -Force | Select-Object -ExpandProperty Name)
                sources = @(foreach ($rel in @('ModsSource','AppData\ModsSource')) {
                    $src = Join-Path $dir $rel
                    if (Test-Path -LiteralPath $src) { Get-ChildItem -LiteralPath $src -File -Filter '*.wh.cpp' | Select-Object -ExpandProperty Name }
                })
            }
        }
    }
    @{ registry = @($registry); directories = @($dirs) }
}

Collect 'configCandidates' {
    foreach ($base in $baseDirs) {
        if (Test-Path -LiteralPath $base) {
            [pscustomobject]@{ root = SafePath $base; directories = @(Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name | Sort-Object) }
        }
    }
}

Collect 'hardware' {
    @{
        cpu = @(Get-CimInstance Win32_Processor | Select-Object Name,NumberOfCores,NumberOfLogicalProcessors)
        gpu = @(Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,CurrentHorizontalResolution,CurrentVerticalResolution,CurrentRefreshRate)
        motherboard = @(Get-CimInstance Win32_BaseBoard | Select-Object Manufacturer,Product)
        bios = @(Get-CimInstance Win32_BIOS | Select-Object SMBIOSBIOSVersion)
        ramBytes = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
    }
}

Collect 'power' {
    @{ active = (@(& powercfg.exe /getactivescheme) -join ' '); plans = @(& powercfg.exe /list) }
}

Collect 'audio' {
    Get-CimInstance Win32_SoundDevice | Select-Object Name,Manufacturer
}

Collect 'fonts' {
    foreach ($root in @('HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts','HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts')) {
        if (Test-Path $root) {
            [pscustomobject]@{ scope = $root.Substring(0,4); names = @((Get-Item $root).GetValueNames() | Sort-Object) }
        }
    }
}

Collect 'development' {
    $tools = foreach ($name in @('git','gh','pwsh','python','py','uv','node','npm','code','rg','cargo','rustc','go','dotnet')) {
        $command = Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command -and $command.CommandType -eq 'Application') {
            [pscustomobject]@{ name = $name; path = SafePath $command.Source }
        }
    }
    $paths = @(
        (Join-Path $HOME '.gitconfig'),
        (Join-Path $HOME '.gitignore_global'),
        (Join-Path $HOME '.config\git\config'),
        (Join-Path $env:APPDATA 'Code\User\settings.json'),
        (Join-Path $env:APPDATA 'Code\User\keybindings.json'),
        (Join-Path $env:APPDATA 'Code\User\snippets'),
        (Join-Path $env:APPDATA 'uv\uv.toml'),
        (Join-Path $env:APPDATA 'GitHub CLI\config.yml'),
        $PROFILE.CurrentUserAllHosts,
        $PROFILE.CurrentUserCurrentHost,
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json')
    )
    @{
        tools = @($tools)
        configs = @(foreach ($path in $paths) { if (Test-Path -LiteralPath $path) { SafePath $path } })
        vscodeExtensions = @(if (Test-Path (Join-Path $HOME '.vscode\extensions')) { Get-ChildItem (Join-Path $HOME '.vscode\extensions') -Directory | Select-Object -ExpandProperty Name })
        uvTools = @(if (Get-Command uv -CommandType Application -ErrorAction SilentlyContinue) { & uv tool list })
    }
}

$report['errors'] = @($errors.ToArray())
$report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $out 'inventory.json') -Encoding UTF8
Write-Host ""
Write-Host "Inventory saved to: $out" -ForegroundColor Green
Write-Host 'Review inventory.json and winget files before sharing. Nothing has been uploaded.'
