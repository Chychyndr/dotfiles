#requires -Version 5.1
[CmdletBinding()]
param([switch]$Probe)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Windows is required.' }
$base = Join-Path $env:LOCALAPPDATA 'dotfiles-backup'
$out = Join-Path $base ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $out -Force | Out-Null

if ($Probe) {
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
            if ($name -match '(?i)^(cache|code cache|gpucache|dawn.*cache|crashpad|logs?|temp|tmp|node_modules|\.git|indexeddb|service worker|session storage|network|blob_storage)
$policy = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'apps.json') -Raw | ConvertFrom-Json
$approved = @($policy.apps | Where-Object { $_.install -eq $true -and $_.backup -eq $true } | Select-Object -ExpandProperty name)
$excludedNames = @('Cache','Code Cache','GPUCache','DawnCache','DawnGraphiteCache','DawnWebGPUCache','Crashpad','Crash Reports','logs','log','temp','tmp','node_modules','Local Storage','Session Storage','IndexedDB','Service Worker','Network','blob_storage','Cookies','Login Data','Web Data','History','Local State','auth.json','hosts.yml','credentials','credentials.json','tokens.json','secrets.json','stream-key','SingletonLock','settings.dat.LOG1','settings.dat.LOG2')
$maxBytes = 32MB

function Log($app,$item,$status,$detail='') {
    $log.Add([pscustomobject]@{ app=$app; item=$item; status=$status; detail=$detail })
}

function Save-Json($relative,$value) {
    $dest = Join-Path $out $relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    ConvertTo-Json -InputObject $value -Depth 20 | Set-Content -LiteralPath $dest -Encoding UTF8
}

function Copy-One($app,$source,$relative) {
    try {
        $item = Get-Item -LiteralPath $source -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { Log $app $source 'skipped' 'reparse point'; return }
        if ($excludedNames -contains $item.Name -or $item.Name -match '(?i)\.(log|dmp|kdbx|pfx|p12|pem|key|sqlite(-wal|-shm)?|ldb)$') { Log $app $source 'skipped' 'excluded type'; return }
        if ($item.PSIsContainer) {
            foreach ($child in Get-ChildItem -LiteralPath $item.FullName -Force) {
                Copy-One $app $child.FullName (Join-Path $relative $child.Name)
            }
        } else {
            if ($item.Length -gt $maxBytes) { Log $app $source 'skipped' 'over 32 MiB'; return }
            $dest = Join-Path $out $relative
            New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
            Copy-Item -LiteralPath $item.FullName -Destination $dest -Force
            Log $app $source 'copied' $relative
        }
    } catch { Log $app $source 'error' $_.Exception.Message }
}

function Save-Path($app,$source,$relative) {
    if (-not (Test-Path -LiteralPath $source)) { Log $app $source 'missing'; return }
    Copy-One $app $source $relative
}

function Save-Registry($app,$key,$relative) {
    $provider = 'Registry::' + ($key -replace '^HKLM\\','HKEY_LOCAL_MACHINE\' -replace '^HKCU\\','HKEY_CURRENT_USER\')
    if (-not (Test-Path -LiteralPath $provider)) { Log $app $key 'missing'; return }
    try {
        $dest = Join-Path $out $relative
        New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
        & reg.exe export $key $dest /y | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "reg export exit code $LASTEXITCODE" }
        Log $app $key 'copied' $relative
    } catch { Log $app $key 'error' $_.Exception.Message }
}

function Save-Values($app,$key,$names,$relative) {
    try {
        $obj = Get-Item -LiteralPath $key
        $data = [ordered]@{}
        foreach ($name in $names) {
            if ($obj.GetValueNames() -contains $name) {
                $data[$name] = @{ kind = $obj.GetValueKind($name).ToString(); value = $obj.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
            }
        }
        Save-Json $relative $data
        Log $app $key 'copied' $relative
    } catch { Log $app $key 'error' $_.Exception.Message }
}

function Save-Selected($app,$root,$relative,$paths) {
    foreach ($path in $paths) { Save-Path $app (Join-Path $root $path) (Join-Path $relative $path) }
}

$roam = $env:APPDATA
$local = $env:LOCALAPPDATA
$program = $env:PROGRAMDATA
$homeDir = $env:USERPROFILE
$docs = [Environment]::GetFolderPath('MyDocuments')
$pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')

Write-Host 'Collecting Windows settings...'
Save-Values 'Windows' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' @('AppsUseLightTheme','SystemUsesLightTheme','EnableTransparency','ColorPrevalence') 'windows\personalization.json'
Save-Values 'Windows' 'HKCU:\Software\Microsoft\Windows\DWM' @('ColorPrevalence','AccentColor','AccentColorInactive','ColorizationColor','ColorizationAfterglow') 'windows\colors.json'
Save-Values 'Windows' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' @('Hidden','HideFileExt','ShowSuperHidden','LaunchTo','TaskbarAl','TaskbarDa','TaskbarMn','ShowTaskViewButton','SeparateProcess','ShowStatusBar','TaskbarGlomLevel','MMTaskbarEnabled','MMTaskbarGlomLevel') 'windows\explorer.json'
Save-Values 'Windows' 'HKCU:\Control Panel\Desktop' @('WallPaper','WallpaperStyle','TileWallpaper','LogPixels','Win8DpiScaling','MenuShowDelay','DragFullWindows','FontSmoothing','FontSmoothingType') 'windows\desktop.json'
Save-Values 'Windows' 'HKCU:\Control Panel\Mouse' @('MouseSensitivity','MouseSpeed','MouseThreshold1','MouseThreshold2','SwapMouseButtons','DoubleClickSpeed','MouseHoverTime') 'windows\mouse.json'
Save-Values 'Windows' 'HKCU:\Control Panel\Keyboard' @('KeyboardDelay','KeyboardSpeed') 'windows\keyboard.json'
Save-Registry 'Windows' 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3' 'windows\taskbar-position.reg'
Save-Registry 'Windows' 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband' 'windows\taskbar-pins.reg'
Save-Selected 'Windows' (Join-Path $roam 'Microsoft\Internet Explorer\Quick Launch\User Pinned') 'windows\pinned-shortcuts' @('TaskBar')
$start = Join-Path $local 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'
if (Test-Path -LiteralPath $start) {
    foreach ($file in Get-ChildItem -LiteralPath $start -File -Filter 'start*.bin') { Save-Path 'Windows' $file.FullName ('windows\start-menu\' + $file.Name) }
}
try {
    $associations = foreach ($root in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts','HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations')) {
        foreach ($key in Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue) {
            $choice = Get-ItemProperty -LiteralPath (Join-Path $key.PSPath 'UserChoice') -ErrorAction SilentlyContinue
            if ($choice.ProgId) { @{ association=$key.PSChildName; progId=$choice.ProgId } }
        }
    }
    Save-Json 'windows\default-apps.json' @($associations)
    Save-Json 'windows\languages.json' @(Get-WinUserLanguageList | Select-Object LanguageTag,InputMethodTips)
    Save-Json 'windows\display.json' @(Get-CimInstance Win32_VideoController | Select-Object Name,CurrentHorizontalResolution,CurrentVerticalResolution,CurrentRefreshRate)
    Save-Json 'windows\audio-devices.json' @(Get-CimInstance Win32_SoundDevice | Select-Object Name,Manufacturer)
    $power = @(& powercfg.exe /getactivescheme)
    $guid = [regex]::Match(($power -join ' '),'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}').Value
    Save-Json 'windows\power.json' @{ active=$power; plans=@(& powercfg.exe /list) }
    if ($guid) {
        Save-Json 'windows\power-query.json' @(& powercfg.exe /query $guid)
        $powerFile = Join-Path $out 'windows\active.pow'
        & powercfg.exe /export $powerFile $guid | Out-Null
        $code = $LASTEXITCODE
        if ($code -ne 0 -or -not (Test-Path -LiteralPath $powerFile) -or (Get-Item -LiteralPath $powerFile).Length -eq 0) {
            if (Test-Path -LiteralPath $powerFile) { Remove-Item -LiteralPath $powerFile -Force }
            Log 'Windows' 'powercfg' 'error' "Export failed ($code); power-query.json retained."
        } else { Log 'Windows' 'powercfg' 'copied' 'windows\active.pow' }
    }
} catch { Log 'Windows' 'system information' 'error' $_.Exception.Message }

Write-Host 'Collecting cursor scheme and assets...'
Save-Registry 'Windows' 'HKCU\Control Panel\Cursors' 'windows\cursors.reg'
try {
    $cursor = Get-Item 'HKCU:\Control Panel\Cursors'
    $roles = @('Arrow','Help','AppStarting','Wait','Crosshair','IBeam','NWPen','No','SizeNS','SizeWE','SizeNWSE','SizeNESW','SizeAll','UpArrow','Hand','Pin','Person')
    $map = foreach ($role in $roles) {
        $raw = [string]$cursor.GetValue($role,'',[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $path = [Environment]::ExpandEnvironmentVariables($raw)
        if ($path -and [IO.Path]::GetExtension($path) -in @('.cur','.ani')) {
            $relative = 'assets\cursors\' + $role + '\' + [IO.Path]::GetFileName($path)
            Save-Path 'Windows' $path $relative
            @{ role=$role; original=$raw; backup=$relative }
        }
    }
    Save-Json 'windows\cursor-map.json' @($map)
    $wall = (Get-ItemProperty 'HKCU:\Control Panel\Desktop').WallPaper
    if ($wall) { Save-Path 'Windows' $wall ('assets\wallpapers\' + [IO.Path]::GetFileName($wall)) }
    Save-Selected 'Windows' (Join-Path $local 'Microsoft\Windows') 'assets\fonts' @('Fonts')
    Save-Json 'windows\fonts.json' @(foreach ($root in @('HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts','HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts')) {
        if (Test-Path -LiteralPath $root) { @{ scope=$root; names=@((Get-Item -LiteralPath $root).GetValueNames()) } }
    })
} catch { Log 'Windows' 'assets' 'error' $_.Exception.Message }

function Save-Browser($app,$root,$slug,$chromium=$false) {
    if ($chromium) {
        $paths = @('Preferences','Secure Preferences','Bookmarks','Custom Dictionary.txt')
        if (Test-Path -LiteralPath $root) {
            foreach ($profile in Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -eq 'Default' -or $_.Name -match '^Profile \d+$' }) {
                Save-Selected $app $profile.FullName ("apps\$slug\" + $profile.Name) $paths
            }
        } else { Log $app $root 'missing' }
    } else {
        Save-Path $app (Join-Path $root 'profiles.ini') "apps\$slug\profiles.ini"
        $profiles = Join-Path $root 'Profiles'
        if (Test-Path -LiteralPath $profiles) {
            foreach ($profile in Get-ChildItem -LiteralPath $profiles -Directory) {
                Save-Selected $app $profile.FullName ("apps\$slug\profiles\" + $profile.Name) @('prefs.js','user.js','chrome','extensions.json','extensions','search.json.mozlz4','containers.json','xulstore.json','handlers.json','persdict.dat','bookmarkbackups','extension-preferences.json','browser-extension-data')
            }
        } else { Log $app $profiles 'missing' }
    }
}

foreach ($app in $approved) {
    Write-Host "Collecting $app..."
    $before = $log.Count
    try {
        switch ($app) {
            'Windhawk' {
                foreach ($hive in @('HKLM','HKCU')) {
                    Save-Registry $app "$hive\SOFTWARE\Windhawk" "apps\windhawk\$hive.reg"
                    Save-Registry $app "$hive\SOFTWARE\WOW6432Node\Windhawk" "apps\windhawk\$hive-32.reg"
                }
                Save-Selected $app (Join-Path $program 'Windhawk') 'apps\windhawk' @('ModsSource','EditorWorkspace')
                Log $app 'Windhawk UIData / Engine' 'review' 'Registry and sources saved; UI profile and compiled engine files excluded pending review.'
                # Find referenced icon assets in all mod settings, without following directories.
                $root = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods'
                if (Test-Path -LiteralPath $root) {
                    $seen = @{}
                    foreach ($key in Get-ChildItem -LiteralPath $root -Recurse) {
                        foreach ($name in $key.GetValueNames()) {
                            $value = $key.GetValue($name)
                            if ($value -isnot [string]) { continue }
                            $p = [Environment]::ExpandEnvironmentVariables($value.Trim('"'))
                            if ($p -match '^[A-Za-z]:\\' -and [IO.Path]::GetExtension($p) -in @('.ico','.icl','.png','.dll','.cur','.ani') -and (Test-Path -LiteralPath $p -PathType Leaf) -and -not $seen.ContainsKey($p)) {
                                $seen[$p] = $true
                                Save-Path $app $p ('assets\windhawk\' + $seen.Count + '\' + [IO.Path]::GetFileName($p))
                            }
                        }
                    }
                }
            }
            'PowerToys' { Save-Selected $app (Join-Path $local 'Microsoft\PowerToys') 'apps\powertoys' @('settings.json','FancyZones','Keyboard Manager','PowerToys Run','PowerRename','Image Resizer','AlwaysOnTop','MouseUtils','File Locksmith','Shortcut Guide','Awake','ColorPicker','Peek','TextExtractor','Workspaces','AdvancedPaste','CommandPalette','MouseWithoutBorders'); Save-Selected $app (Join-Path $local 'PowerToys') 'apps\powertoys-alt' @('settings.json','FancyZones','Keyboard Manager') }
            'MakuTweaker' { Log $app (Join-Path $roam 'MakuTweaker') 'review' 'May include excluded Windows tweaks; inspect separately.' }
            'Wallpaper Engine' {
                $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
                if ($steam) { Save-Selected $app (Join-Path $steam 'steamapps\common\wallpaper_engine') 'apps\wallpaper-engine' @('config.json','projects\myprojects') }
                Log $app 'Steam libraries' 'review' 'Additional libraries and workshop subscriptions need review.'
            }
            'Everything' { Save-Selected $app (Join-Path $roam 'Everything') 'apps\everything' @('Everything.ini','Everything-1.5a.ini','Filters.csv','Bookmarks.csv','Filters-1.5a.csv','Bookmarks-1.5a.csv') }
            'ShareX' { Save-Selected $app (Join-Path $docs 'ShareX') 'apps\sharex' @('ApplicationConfig.json','HotkeysConfig.json','ImageEffects','Workflows'); Log $app 'UploadersConfig.json' 'review' 'May contain uploader secrets; deliberately omitted.' }
            'NVIDIA App / Control Panel' { Log $app 'NVIDIA DRS' 'review' 'Export GPU profiles separately; driver databases are not portable configuration.' }
            'Firefox' { Save-Browser $app (Join-Path $roam 'Mozilla\Firefox') 'firefox' }
            'Zen Browser' { Save-Browser $app (Join-Path $roam 'zen') 'zen' }
            'Helium' { Save-Browser $app (Join-Path $local 'imput\Helium\User Data') 'helium' $true; Save-Browser $app (Join-Path $local 'Helium\User Data') 'helium-alt' $true; Save-Browser $app (Join-Path $local 'imputnet\Helium\User Data') 'helium-alt2' $true }
            'Omega Proxy Switcher' { Log $app 'Browser extension' 'review' 'Export profiles from extension; browser storage may contain credentials.' }
            'VS Code' {
                Save-Selected $app (Join-Path $roam 'Code\User') 'apps\vscode' @('settings.json','keybindings.json','snippets','profiles')
                if (Get-Command code -ErrorAction SilentlyContinue) { Save-Json 'apps\vscode\extensions.json' @(& code --list-extensions --show-versions) }
            }
            'Git' { Save-Selected $app $homeDir 'apps\git' @('.gitconfig','.gitignore_global','.config\git\config','.config\git\ignore') }
            'GitHub CLI' { Save-Selected $app (Join-Path $roam 'GitHub CLI') 'apps\github-cli' @('config.yml'); if (Get-Command gh -ErrorAction SilentlyContinue) { Save-Json 'apps\github-cli\extensions.json' @(& gh extension list) } }
            'PowerShell 7' { Save-Selected $app $docs 'apps\powershell' @('PowerShell\Microsoft.PowerShell_profile.ps1','PowerShell\profile.ps1','WindowsPowerShell\Microsoft.PowerShell_profile.ps1','WindowsPowerShell\profile.ps1'); Save-Json 'apps\powershell\modules.json' @(Get-Module -ListAvailable | Select-Object Name,Version -Unique) }
            'Windows Terminal' { Save-Selected $app (Join-Path $local 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState') 'apps\terminal' @('settings.json','fragments'); Save-Selected $app (Join-Path $local 'Microsoft\Windows Terminal') 'apps\terminal-unpackaged' @('settings.json','fragments') }
            'uv' { Save-Selected $app (Join-Path $roam 'uv') 'apps\uv' @('uv.toml'); if (Get-Command uv -ErrorAction SilentlyContinue) { Save-Json 'apps\uv\tools.json' @(& uv tool list); Save-Json 'apps\uv\python.json' @(& uv python list --only-installed) } }
            'Visual Studio Build Tools 2022' {
                $installer = Join-Path $pf86 'Microsoft Visual Studio\Installer'
                $vswhere = Join-Path $installer 'vswhere.exe'
                if (Test-Path -LiteralPath $vswhere) {
                    $instances = @(& $vswhere -products Microsoft.VisualStudio.Product.BuildTools -format json | ConvertFrom-Json)
                    Save-Json 'apps\visual-studio-build-tools\instances.json' @($instances | Select-Object installationVersion,productId)
                }
                Log $app 'Visual Studio Installer' 'review' 'Export workload configuration (.vsconfig) separately.'
            }
            'OpenCode' { Save-Selected $app (Join-Path $homeDir '.config\opencode') 'apps\opencode' @('opencode.json','opencode.jsonc','AGENTS.md','agents','commands','skills','plugins'); Save-Selected $app (Join-Path $roam 'ai.opencode.desktop') 'apps\opencode-desktop' @('settings.json','config.json') }
            'Discord' { Save-Selected $app (Join-Path $roam 'discord') 'apps\discord' @('settings.json'); Log $app 'Account session' 'review' 'Sign in again; local session data omitted.' }
            'BetterDiscord' { Save-Selected $app (Join-Path $roam 'BetterDiscord') 'apps\betterdiscord' @('data\stable\settings.json','data\stable\custom.css','themes','plugins') }
            'KeeWeb' { Log $app 'KeeWeb' 'review' 'Export non-secret preferences separately; vaults and key files omitted.' }
            'Obsidian' {
                $config = Join-Path $roam 'obsidian\obsidian.json'
                if (Test-Path -LiteralPath $config) {
                    $vaults = (Get-Content -LiteralPath $config -Raw | ConvertFrom-Json).vaults
                    foreach ($vault in $vaults.PSObject.Properties) {
                        if ($vault.Value.path) {
                            Save-Selected $app (Join-Path $vault.Value.path '.obsidian') ("apps\obsidian\vaults\" + $vault.Name) @('app.json','appearance.json','hotkeys.json','core-plugins.json','community-plugins.json','themes','snippets')
                        }
                    }
                } else { Log $app $config 'missing' }
            }
            'OBS Studio' { Save-Selected $app (Join-Path $roam 'obs-studio') 'apps\obs' @('global.ini','user.ini','basic\scenes'); $profiles=Join-Path $roam 'obs-studio\basic\profiles'; if (Test-Path -LiteralPath $profiles) { foreach ($profile in Get-ChildItem -LiteralPath $profiles -Directory) { Save-Selected $app $profile.FullName ("apps\obs\profiles\" + $profile.Name) @('basic.ini','recordEncoder.json','streamEncoder.json') } }; Log $app 'service.json' 'review' 'Streaming credentials omitted.' }
            'Audacity' { Save-Selected $app (Join-Path $roam 'audacity') 'apps\audacity' @('audacity.cfg','pluginregistry.cfg','pluginsettings.cfg','Macros','EQCurves.xml') }
            'VLC' { Save-Selected $app (Join-Path $roam 'vlc') 'apps\vlc' @('vlcrc','vlc-qt-interface.ini','skins') }
            'qBittorrent' { Save-Selected $app (Join-Path $roam 'qBittorrent') 'apps\qbittorrent' @('qBittorrent.ini','qBittorrent-data.ini','categories.json','watched_folders.json'); Log $app 'BT_backup' 'review' 'Torrent history and resume data omitted.' }
            'Soundpad' { Save-Registry $app 'HKCU\Software\Leppsoft\Soundpad' 'apps\soundpad\settings.reg'; Save-Selected $app (Join-Path $roam 'Leppsoft\Soundpad') 'apps\soundpad' @('settings.ini','settings.json','soundlist.spl'); Log $app 'Sound files' 'review' 'External audio files not collected.' }
            'Steam' { $steam=(Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath; if ($steam) { Save-Selected $app $steam 'apps\steam' @('config\config.vdf','steamapps\libraryfolders.vdf') }; Log $app 'Steam userdata' 'review' 'Cloud and game-specific saves need separate review.' }
            'Prism Launcher' { Save-Selected $app (Join-Path $roam 'PrismLauncher') 'apps\prism' @('prismlauncher.cfg','themes','icons'); Log $app 'instances' 'review' 'Worlds, accounts and modpacks not included.' }
            'Liner' { Save-Selected $app (Join-Path $roam '@liner') 'apps\liner' @('config.json','settings.json','Preferences'); Log $app 'Liner' 'review' 'Exact configuration location not verified.' }
            'TgWsProxy' { Save-Selected $app (Join-Path $roam 'TgWsProxy') 'apps\tgwsproxy' @('config.json','settings.json','config.toml','config.yaml','config.yml','settings.ini','config.ini'); Log $app 'TgWsProxy' 'review' 'Proxy credentials may exist in collected files.' }
            'LosslessCut' { Save-Selected $app (Join-Path $roam 'LosslessCut') 'apps\losslesscut' @('config.json','settings.json','Preferences','shortcuts.json') }
            'Fork' { Save-Selected $app (Join-Path $roam 'Fork') 'apps\fork' @('settings.json','config.json','settings.ini','custom-commands.json','Preferences'); Save-Selected $app (Join-Path $local 'Fork') 'apps\fork-local' @('settings.json','config.json','settings.ini'); Log $app 'Fork' 'review' 'Do not publish credentials or repository history.' }
            default { Log $app 'configuration' 'review' 'No collector implemented.' }
        }
    } catch { Log $app 'collector' 'error' $_.Exception.Message }
    if ($log.Count -eq $before) { Log $app 'configuration' 'review' 'No files detected.' }
}

$summary = foreach ($app in (@('Windows') + $approved)) {
    $entries = @($log | Where-Object { $_.app -eq $app })
    [pscustomobject]@{
        app=$app
        copied=@($entries | Where-Object status -eq 'copied').Count
        missing=@($entries | Where-Object status -eq 'missing').Count
        skipped=@($entries | Where-Object status -eq 'skipped').Count
        errors=@($entries | Where-Object status -eq 'error').Count
        review=@($entries | Where-Object status -eq 'review').Count
    }
}
Save-Json 'report.json' @($log.ToArray())
Save-Json 'summary.json' @($summary)
$summary | Format-Table -AutoSize
Write-Host "Backup saved locally: $out" -ForegroundColor Green
Write-Warning 'Raw configuration may contain passwords, tokens, private URLs or paths. Do not upload this folder. Review files individually first.'
Write-Host 'No settings restored, no data uploaded.'
) { continue }
            $rel = if ($prefix) { Join-Path $prefix $name } else { $name }
            [pscustomobject]@{ path=$rel; directory=$item.PSIsContainer; size=if($item.PSIsContainer){$null}else{$item.Length}; reparse=[bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint) }
            if ($item.PSIsContainer -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $depth -gt 0) {
                Get-Tree $item.FullName ($depth-1) $rel
            }
        }
    }
    $data = [ordered]@{}
    foreach ($app in $roots.Keys) {
        Write-Host "Inspecting $app..."
        $data[$app] = @(foreach ($root in $roots[$app]) {
            $exists = Test-Path -LiteralPath $root
            [pscustomobject]@{ root=$root; exists=$exists; entries=if($exists){@(Get-Tree $root)}else{@()} }
        })
    }
    $data['registry'] = @(foreach ($root in @('HKCU:\Software','HKLM:\Software','HKLM:\Software\WOW6432Node')) {
        foreach ($key in Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '(?i)fork|keeweb|liner|opencode|maku|soundpad|windhawk' }) {
            [pscustomobject]@{ path=$key.Name; valueNames=@($key.GetValueNames()); subkeys=@($key.GetSubKeyNames()) }
        }
    })
    $data['power'] = @(& powercfg.exe /query 2>&1 | ForEach-Object { "$_" })
    $data['profiles'] = @(foreach ($path in @($PROFILE.CurrentUserAllHosts,$PROFILE.CurrentUserCurrentHost,(Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\profile.ps1'),(Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Microsoft.PowerShell_profile.ps1'))) {
        @{ path=$path; exists=(Test-Path -LiteralPath $path) }
    })
    $probeFile = Join-Path $out 'probe.json'
    ConvertTo-Json -InputObject $data -Depth 12 | Set-Content -LiteralPath $probeFile -Encoding UTF8
    Write-Host "Probe saved: $probeFile" -ForegroundColor Green
    Write-Host 'Only filenames, registry value names and power settings were collected. Review before sharing.'
    return
}

$log = [System.Collections.Generic.List[object]]::new()
$policy = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'apps.json') -Raw | ConvertFrom-Json
$approved = @($policy.apps | Where-Object { $_.install -eq $true -and $_.backup -eq $true } | Select-Object -ExpandProperty name)
$excludedNames = @('Cache','Code Cache','GPUCache','DawnCache','DawnGraphiteCache','DawnWebGPUCache','Crashpad','Crash Reports','logs','log','temp','tmp','node_modules','Local Storage','Session Storage','IndexedDB','Service Worker','Network','blob_storage','Cookies','Login Data','Web Data','History','Local State','auth.json','hosts.yml','credentials','credentials.json','tokens.json','secrets.json','stream-key','SingletonLock','settings.dat.LOG1','settings.dat.LOG2')
$maxBytes = 32MB

function Log($app,$item,$status,$detail='') {
    $log.Add([pscustomobject]@{ app=$app; item=$item; status=$status; detail=$detail })
}

function Save-Json($relative,$value) {
    $dest = Join-Path $out $relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    ConvertTo-Json -InputObject $value -Depth 20 | Set-Content -LiteralPath $dest -Encoding UTF8
}

function Copy-One($app,$source,$relative) {
    try {
        $item = Get-Item -LiteralPath $source -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { Log $app $source 'skipped' 'reparse point'; return }
        if ($excludedNames -contains $item.Name -or $item.Name -match '(?i)\.(log|dmp|kdbx|pfx|p12|pem|key|sqlite(-wal|-shm)?|ldb)$') { Log $app $source 'skipped' 'excluded type'; return }
        if ($item.PSIsContainer) {
            foreach ($child in Get-ChildItem -LiteralPath $item.FullName -Force) {
                Copy-One $app $child.FullName (Join-Path $relative $child.Name)
            }
        } else {
            if ($item.Length -gt $maxBytes) { Log $app $source 'skipped' 'over 32 MiB'; return }
            $dest = Join-Path $out $relative
            New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
            Copy-Item -LiteralPath $item.FullName -Destination $dest -Force
            Log $app $source 'copied' $relative
        }
    } catch { Log $app $source 'error' $_.Exception.Message }
}

function Save-Path($app,$source,$relative) {
    if (-not (Test-Path -LiteralPath $source)) { Log $app $source 'missing'; return }
    Copy-One $app $source $relative
}

function Save-Registry($app,$key,$relative) {
    $provider = 'Registry::' + ($key -replace '^HKLM\\','HKEY_LOCAL_MACHINE\' -replace '^HKCU\\','HKEY_CURRENT_USER\')
    if (-not (Test-Path -LiteralPath $provider)) { Log $app $key 'missing'; return }
    try {
        $dest = Join-Path $out $relative
        New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
        & reg.exe export $key $dest /y | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "reg export exit code $LASTEXITCODE" }
        Log $app $key 'copied' $relative
    } catch { Log $app $key 'error' $_.Exception.Message }
}

function Save-Values($app,$key,$names,$relative) {
    try {
        $obj = Get-Item -LiteralPath $key
        $data = [ordered]@{}
        foreach ($name in $names) {
            if ($obj.GetValueNames() -contains $name) {
                $data[$name] = @{ kind = $obj.GetValueKind($name).ToString(); value = $obj.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
            }
        }
        Save-Json $relative $data
        Log $app $key 'copied' $relative
    } catch { Log $app $key 'error' $_.Exception.Message }
}

function Save-Selected($app,$root,$relative,$paths) {
    foreach ($path in $paths) { Save-Path $app (Join-Path $root $path) (Join-Path $relative $path) }
}

$roam = $env:APPDATA
$local = $env:LOCALAPPDATA
$program = $env:PROGRAMDATA
$homeDir = $env:USERPROFILE
$docs = [Environment]::GetFolderPath('MyDocuments')
$pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')

Write-Host 'Collecting Windows settings...'
Save-Values 'Windows' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' @('AppsUseLightTheme','SystemUsesLightTheme','EnableTransparency','ColorPrevalence') 'windows\personalization.json'
Save-Values 'Windows' 'HKCU:\Software\Microsoft\Windows\DWM' @('ColorPrevalence','AccentColor','AccentColorInactive','ColorizationColor','ColorizationAfterglow') 'windows\colors.json'
Save-Values 'Windows' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' @('Hidden','HideFileExt','ShowSuperHidden','LaunchTo','TaskbarAl','TaskbarDa','TaskbarMn','ShowTaskViewButton','SeparateProcess','ShowStatusBar','TaskbarGlomLevel','MMTaskbarEnabled','MMTaskbarGlomLevel') 'windows\explorer.json'
Save-Values 'Windows' 'HKCU:\Control Panel\Desktop' @('WallPaper','WallpaperStyle','TileWallpaper','LogPixels','Win8DpiScaling','MenuShowDelay','DragFullWindows','FontSmoothing','FontSmoothingType') 'windows\desktop.json'
Save-Values 'Windows' 'HKCU:\Control Panel\Mouse' @('MouseSensitivity','MouseSpeed','MouseThreshold1','MouseThreshold2','SwapMouseButtons','DoubleClickSpeed','MouseHoverTime') 'windows\mouse.json'
Save-Values 'Windows' 'HKCU:\Control Panel\Keyboard' @('KeyboardDelay','KeyboardSpeed') 'windows\keyboard.json'
Save-Registry 'Windows' 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3' 'windows\taskbar-position.reg'
Save-Registry 'Windows' 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband' 'windows\taskbar-pins.reg'
Save-Selected 'Windows' (Join-Path $roam 'Microsoft\Internet Explorer\Quick Launch\User Pinned') 'windows\pinned-shortcuts' @('TaskBar')
$start = Join-Path $local 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'
if (Test-Path -LiteralPath $start) {
    foreach ($file in Get-ChildItem -LiteralPath $start -File -Filter 'start*.bin') { Save-Path 'Windows' $file.FullName ('windows\start-menu\' + $file.Name) }
}
try {
    $associations = foreach ($root in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts','HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations')) {
        foreach ($key in Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue) {
            $choice = Get-ItemProperty -LiteralPath (Join-Path $key.PSPath 'UserChoice') -ErrorAction SilentlyContinue
            if ($choice.ProgId) { @{ association=$key.PSChildName; progId=$choice.ProgId } }
        }
    }
    Save-Json 'windows\default-apps.json' @($associations)
    Save-Json 'windows\languages.json' @(Get-WinUserLanguageList | Select-Object LanguageTag,InputMethodTips)
    Save-Json 'windows\display.json' @(Get-CimInstance Win32_VideoController | Select-Object Name,CurrentHorizontalResolution,CurrentVerticalResolution,CurrentRefreshRate)
    Save-Json 'windows\audio-devices.json' @(Get-CimInstance Win32_SoundDevice | Select-Object Name,Manufacturer)
    $power = @(& powercfg.exe /getactivescheme)
    $guid = [regex]::Match(($power -join ' '),'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}').Value
    Save-Json 'windows\power.json' @{ active=$power; plans=@(& powercfg.exe /list) }
    if ($guid) { & powercfg.exe /export (Join-Path $out 'windows\active.pow') $guid | Out-Null; if ($LASTEXITCODE -ne 0) { Log 'Windows' 'powercfg' 'error' "$LASTEXITCODE" } }
} catch { Log 'Windows' 'system information' 'error' $_.Exception.Message }

Write-Host 'Collecting cursor scheme and assets...'
Save-Registry 'Windows' 'HKCU\Control Panel\Cursors' 'windows\cursors.reg'
try {
    $cursor = Get-Item 'HKCU:\Control Panel\Cursors'
    $roles = @('Arrow','Help','AppStarting','Wait','Crosshair','IBeam','NWPen','No','SizeNS','SizeWE','SizeNWSE','SizeNESW','SizeAll','UpArrow','Hand','Pin','Person')
    $map = foreach ($role in $roles) {
        $raw = [string]$cursor.GetValue($role,'',[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $path = [Environment]::ExpandEnvironmentVariables($raw)
        if ($path -and [IO.Path]::GetExtension($path) -in @('.cur','.ani')) {
            $relative = 'assets\cursors\' + $role + '\' + [IO.Path]::GetFileName($path)
            Save-Path 'Windows' $path $relative
            @{ role=$role; original=$raw; backup=$relative }
        }
    }
    Save-Json 'windows\cursor-map.json' @($map)
    $wall = (Get-ItemProperty 'HKCU:\Control Panel\Desktop').WallPaper
    if ($wall) { Save-Path 'Windows' $wall ('assets\wallpapers\' + [IO.Path]::GetFileName($wall)) }
    Save-Selected 'Windows' (Join-Path $local 'Microsoft\Windows') 'assets\fonts' @('Fonts')
    Save-Json 'windows\fonts.json' @(foreach ($root in @('HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts','HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts')) {
        if (Test-Path -LiteralPath $root) { @{ scope=$root; names=@((Get-Item -LiteralPath $root).GetValueNames()) } }
    })
} catch { Log 'Windows' 'assets' 'error' $_.Exception.Message }

function Save-Browser($app,$root,$slug,$chromium=$false) {
    if ($chromium) {
        $paths = @('Preferences','Secure Preferences','Bookmarks','Custom Dictionary.txt')
        if (Test-Path -LiteralPath $root) {
            foreach ($profile in Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -eq 'Default' -or $_.Name -match '^Profile \d+$' }) {
                Save-Selected $app $profile.FullName ("apps\$slug\" + $profile.Name) $paths
            }
        } else { Log $app $root 'missing' }
    } else {
        Save-Path $app (Join-Path $root 'profiles.ini') "apps\$slug\profiles.ini"
        $profiles = Join-Path $root 'Profiles'
        if (Test-Path -LiteralPath $profiles) {
            foreach ($profile in Get-ChildItem -LiteralPath $profiles -Directory) {
                Save-Selected $app $profile.FullName ("apps\$slug\profiles\" + $profile.Name) @('prefs.js','user.js','chrome','extensions.json','extensions','search.json.mozlz4','containers.json','xulstore.json','handlers.json','persdict.dat','bookmarkbackups','extension-preferences.json','browser-extension-data')
            }
        } else { Log $app $profiles 'missing' }
    }
}

foreach ($app in $approved) {
    Write-Host "Collecting $app..."
    $before = $log.Count
    try {
        switch ($app) {
            'Windhawk' {
                foreach ($hive in @('HKLM','HKCU')) {
                    Save-Registry $app "$hive\SOFTWARE\Windhawk" "apps\windhawk\$hive.reg"
                    Save-Registry $app "$hive\SOFTWARE\WOW6432Node\Windhawk" "apps\windhawk\$hive-32.reg"
                }
                Save-Selected $app (Join-Path $program 'Windhawk') 'apps\windhawk' @('ModsSource','EditorWorkspace')
                Log $app 'Windhawk UIData / Engine' 'review' 'Registry and sources saved; UI profile and compiled engine files excluded pending review.'
                # Find referenced icon assets in all mod settings, without following directories.
                $root = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods'
                if (Test-Path -LiteralPath $root) {
                    $seen = @{}
                    foreach ($key in Get-ChildItem -LiteralPath $root -Recurse) {
                        foreach ($name in $key.GetValueNames()) {
                            $value = $key.GetValue($name)
                            if ($value -isnot [string]) { continue }
                            $p = [Environment]::ExpandEnvironmentVariables($value.Trim('"'))
                            if ($p -match '^[A-Za-z]:\\' -and [IO.Path]::GetExtension($p) -in @('.ico','.icl','.png','.dll','.cur','.ani') -and (Test-Path -LiteralPath $p -PathType Leaf) -and -not $seen.ContainsKey($p)) {
                                $seen[$p] = $true
                                Save-Path $app $p ('assets\windhawk\' + $seen.Count + '\' + [IO.Path]::GetFileName($p))
                            }
                        }
                    }
                }
            }
            'PowerToys' { Save-Selected $app (Join-Path $local 'Microsoft\PowerToys') 'apps\powertoys' @('settings.json','FancyZones','Keyboard Manager','PowerToys Run','PowerRename','Image Resizer','AlwaysOnTop','MouseUtils','File Locksmith','Shortcut Guide','Awake','ColorPicker','Peek','TextExtractor','Workspaces','AdvancedPaste','CommandPalette','MouseWithoutBorders'); Save-Selected $app (Join-Path $local 'PowerToys') 'apps\powertoys-alt' @('settings.json','FancyZones','Keyboard Manager') }
            'MakuTweaker' { Log $app (Join-Path $roam 'MakuTweaker') 'review' 'May include excluded Windows tweaks; inspect separately.' }
            'Wallpaper Engine' {
                $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
                if ($steam) { Save-Selected $app (Join-Path $steam 'steamapps\common\wallpaper_engine') 'apps\wallpaper-engine' @('config.json','projects\myprojects') }
                Log $app 'Steam libraries' 'review' 'Additional libraries and workshop subscriptions need review.'
            }
            'Everything' { Save-Selected $app (Join-Path $roam 'Everything') 'apps\everything' @('Everything.ini','Everything-1.5a.ini','Filters.csv','Bookmarks.csv','Filters-1.5a.csv','Bookmarks-1.5a.csv') }
            'ShareX' { Save-Selected $app (Join-Path $docs 'ShareX') 'apps\sharex' @('ApplicationConfig.json','HotkeysConfig.json','ImageEffects','Workflows'); Log $app 'UploadersConfig.json' 'review' 'May contain uploader secrets; deliberately omitted.' }
            'NVIDIA App / Control Panel' { Log $app 'NVIDIA DRS' 'review' 'Export GPU profiles separately; driver databases are not portable configuration.' }
            'Firefox' { Save-Browser $app (Join-Path $roam 'Mozilla\Firefox') 'firefox' }
            'Zen Browser' { Save-Browser $app (Join-Path $roam 'zen') 'zen' }
            'Helium' { Save-Browser $app (Join-Path $local 'imput\Helium\User Data') 'helium' $true; Save-Browser $app (Join-Path $local 'Helium\User Data') 'helium-alt' $true; Save-Browser $app (Join-Path $local 'imputnet\Helium\User Data') 'helium-alt2' $true }
            'Omega Proxy Switcher' { Log $app 'Browser extension' 'review' 'Export profiles from extension; browser storage may contain credentials.' }
            'VS Code' {
                Save-Selected $app (Join-Path $roam 'Code\User') 'apps\vscode' @('settings.json','keybindings.json','snippets','profiles')
                if (Get-Command code -ErrorAction SilentlyContinue) { Save-Json 'apps\vscode\extensions.json' @(& code --list-extensions --show-versions) }
            }
            'Git' { Save-Selected $app $homeDir 'apps\git' @('.gitconfig','.gitignore_global','.config\git\config','.config\git\ignore') }
            'GitHub CLI' { Save-Selected $app (Join-Path $roam 'GitHub CLI') 'apps\github-cli' @('config.yml'); if (Get-Command gh -ErrorAction SilentlyContinue) { Save-Json 'apps\github-cli\extensions.json' @(& gh extension list) } }
            'PowerShell 7' { Save-Selected $app $docs 'apps\powershell' @('PowerShell\Microsoft.PowerShell_profile.ps1','PowerShell\profile.ps1','WindowsPowerShell\Microsoft.PowerShell_profile.ps1','WindowsPowerShell\profile.ps1'); Save-Json 'apps\powershell\modules.json' @(Get-Module -ListAvailable | Select-Object Name,Version -Unique) }
            'Windows Terminal' { Save-Selected $app (Join-Path $local 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState') 'apps\terminal' @('settings.json','fragments'); Save-Selected $app (Join-Path $local 'Microsoft\Windows Terminal') 'apps\terminal-unpackaged' @('settings.json','fragments') }
            'uv' { Save-Selected $app (Join-Path $roam 'uv') 'apps\uv' @('uv.toml'); if (Get-Command uv -ErrorAction SilentlyContinue) { Save-Json 'apps\uv\tools.json' @(& uv tool list); Save-Json 'apps\uv\python.json' @(& uv python list --only-installed) } }
            'Visual Studio Build Tools 2022' {
                $installer = Join-Path $pf86 'Microsoft Visual Studio\Installer'
                $vswhere = Join-Path $installer 'vswhere.exe'
                if (Test-Path -LiteralPath $vswhere) {
                    $instances = @(& $vswhere -products Microsoft.VisualStudio.Product.BuildTools -format json | ConvertFrom-Json)
                    Save-Json 'apps\visual-studio-build-tools\instances.json' @($instances | Select-Object installationVersion,productId)
                }
                Log $app 'Visual Studio Installer' 'review' 'Export workload configuration (.vsconfig) separately.'
            }
            'OpenCode' { Save-Selected $app (Join-Path $homeDir '.config\opencode') 'apps\opencode' @('opencode.json','opencode.jsonc','AGENTS.md','agents','commands','skills','plugins'); Save-Selected $app (Join-Path $roam 'ai.opencode.desktop') 'apps\opencode-desktop' @('settings.json','config.json') }
            'Discord' { Save-Selected $app (Join-Path $roam 'discord') 'apps\discord' @('settings.json'); Log $app 'Account session' 'review' 'Sign in again; local session data omitted.' }
            'BetterDiscord' { Save-Selected $app (Join-Path $roam 'BetterDiscord') 'apps\betterdiscord' @('data\stable\settings.json','data\stable\custom.css','themes','plugins') }
            'KeeWeb' { Log $app 'KeeWeb' 'review' 'Export non-secret preferences separately; vaults and key files omitted.' }
            'Obsidian' {
                $config = Join-Path $roam 'obsidian\obsidian.json'
                if (Test-Path -LiteralPath $config) {
                    $vaults = (Get-Content -LiteralPath $config -Raw | ConvertFrom-Json).vaults
                    foreach ($vault in $vaults.PSObject.Properties) {
                        if ($vault.Value.path) {
                            Save-Selected $app (Join-Path $vault.Value.path '.obsidian') ("apps\obsidian\vaults\" + $vault.Name) @('app.json','appearance.json','hotkeys.json','core-plugins.json','community-plugins.json','themes','snippets')
                        }
                    }
                } else { Log $app $config 'missing' }
            }
            'OBS Studio' { Save-Selected $app (Join-Path $roam 'obs-studio') 'apps\obs' @('global.ini','user.ini','basic\scenes'); $profiles=Join-Path $roam 'obs-studio\basic\profiles'; if (Test-Path -LiteralPath $profiles) { foreach ($profile in Get-ChildItem -LiteralPath $profiles -Directory) { Save-Selected $app $profile.FullName ("apps\obs\profiles\" + $profile.Name) @('basic.ini','recordEncoder.json','streamEncoder.json') } }; Log $app 'service.json' 'review' 'Streaming credentials omitted.' }
            'Audacity' { Save-Selected $app (Join-Path $roam 'audacity') 'apps\audacity' @('audacity.cfg','pluginregistry.cfg','pluginsettings.cfg','Macros','EQCurves.xml') }
            'VLC' { Save-Selected $app (Join-Path $roam 'vlc') 'apps\vlc' @('vlcrc','vlc-qt-interface.ini','skins') }
            'qBittorrent' { Save-Selected $app (Join-Path $roam 'qBittorrent') 'apps\qbittorrent' @('qBittorrent.ini','qBittorrent-data.ini','categories.json','watched_folders.json'); Log $app 'BT_backup' 'review' 'Torrent history and resume data omitted.' }
            'Soundpad' { Save-Registry $app 'HKCU\Software\Leppsoft\Soundpad' 'apps\soundpad\settings.reg'; Save-Selected $app (Join-Path $roam 'Leppsoft\Soundpad') 'apps\soundpad' @('settings.ini','settings.json','soundlist.spl'); Log $app 'Sound files' 'review' 'External audio files not collected.' }
            'Steam' { $steam=(Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath; if ($steam) { Save-Selected $app $steam 'apps\steam' @('config\config.vdf','steamapps\libraryfolders.vdf') }; Log $app 'Steam userdata' 'review' 'Cloud and game-specific saves need separate review.' }
            'Prism Launcher' { Save-Selected $app (Join-Path $roam 'PrismLauncher') 'apps\prism' @('prismlauncher.cfg','themes','icons'); Log $app 'instances' 'review' 'Worlds, accounts and modpacks not included.' }
            'Liner' { Save-Selected $app (Join-Path $roam '@liner') 'apps\liner' @('config.json','settings.json','Preferences'); Log $app 'Liner' 'review' 'Exact configuration location not verified.' }
            'TgWsProxy' { Save-Selected $app (Join-Path $roam 'TgWsProxy') 'apps\tgwsproxy' @('config.json','settings.json','config.toml','config.yaml','config.yml','settings.ini','config.ini'); Log $app 'TgWsProxy' 'review' 'Proxy credentials may exist in collected files.' }
            'LosslessCut' { Save-Selected $app (Join-Path $roam 'LosslessCut') 'apps\losslesscut' @('config.json','settings.json','Preferences','shortcuts.json') }
            'Fork' { Save-Selected $app (Join-Path $roam 'Fork') 'apps\fork' @('settings.json','config.json','settings.ini','custom-commands.json','Preferences'); Save-Selected $app (Join-Path $local 'Fork') 'apps\fork-local' @('settings.json','config.json','settings.ini'); Log $app 'Fork' 'review' 'Do not publish credentials or repository history.' }
            default { Log $app 'configuration' 'review' 'No collector implemented.' }
        }
    } catch { Log $app 'collector' 'error' $_.Exception.Message }
    if ($log.Count -eq $before) { Log $app 'configuration' 'review' 'No files detected.' }
}

$summary = foreach ($app in (@('Windows') + $approved)) {
    $entries = @($log | Where-Object { $_.app -eq $app })
    [pscustomobject]@{
        app=$app
        copied=@($entries | Where-Object status -eq 'copied').Count
        missing=@($entries | Where-Object status -eq 'missing').Count
        skipped=@($entries | Where-Object status -eq 'skipped').Count
        errors=@($entries | Where-Object status -eq 'error').Count
        review=@($entries | Where-Object status -eq 'review').Count
    }
}
Save-Json 'report.json' @($log.ToArray())
Save-Json 'summary.json' @($summary)
$summary | Format-Table -AutoSize
Write-Host "Backup saved locally: $out" -ForegroundColor Green
Write-Warning 'Raw configuration may contain passwords, tokens, private URLs or paths. Do not upload this folder. Review files individually first.'
Write-Host 'No settings restored, no data uploaded.'
