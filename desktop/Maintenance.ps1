param(
    [ValidateSet('Repair', 'ScheduledRepair', 'InstallTifyApp', 'ApplyTheme', 'UpdateTheme', 'RefreshCatalog', 'BackupSettings', 'UpdateCli', 'Marketplace', 'Restore')]
    [string]$Action = 'Repair',
    [string]$ThemeId,
    [int]$Variant = 0,
    [int]$CatalogSerial = 0,
    [switch]$LoadFunctions
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'Catalog.ps1')

function Get-IniValue($File, $Section, $Key) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return '' }
    $current = ''
    foreach ($line in [IO.File]::ReadAllLines($File)) {
        if ($line -match '^\s*\[([^\]]+)\]') { $current = $Matches[1]; continue }
        if ($current -eq $Section -and $line -match ('^\s*' + [regex]::Escape($Key) + '\s*=\s*(.*)$')) {
            return $Matches[1].Trim().Trim('"')
        }
    }
    return ''
}

function Get-DesktopContext {
    $configRoot = if ($env:SPICETIFY_CONFIG) { $env:SPICETIFY_CONFIG } else { Join-Path $env:APPDATA 'spicetify' }
    $config = Join-Path $configRoot 'config-xpui.ini'
    $spotify = Get-IniValue $config 'Setting' 'spotify_path'
    if (-not $spotify) { $spotify = Join-Path $env:APPDATA 'Spotify' }
    $prefs = Get-IniValue $config 'Setting' 'prefs_path'
    if (-not $prefs) { $prefs = Join-Path $env:APPDATA 'Spotify\prefs' }
    $spotify = [Environment]::ExpandEnvironmentVariables($spotify)
    $prefs = [Environment]::ExpandEnvironmentVariables($prefs)
    $apps = Join-Path $spotify 'Apps'
    $cli = Join-Path $env:LOCALAPPDATA 'spicetify\spicetify.exe'
    if (-not (Test-Path -LiteralPath $cli -PathType Leaf)) {
        $existing = Get-Command 'spicetify.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($existing) { $cli = $existing.Source }
    }
    $stateRoot = if ($env:SPICETIFY_STATE) { $env:SPICETIFY_STATE } else { Join-Path $env:APPDATA 'spicetify' }
    [pscustomobject]@{ ConfigRoot = $configRoot; Config = $config; Spotify = $spotify; Apps = $apps; Prefs = $prefs; Cli = $cli; StateRoot = $stateRoot }
}

function Get-ClientState($Context) {
    if ($Context.Spotify -match '(?i)[\\/]WindowsApps[\\/]') { return 'Store' }
    if (-not (Test-Path -LiteralPath (Join-Path $Context.Spotify 'Spotify.exe') -PathType Leaf)) {
        if (Get-AppxPackage -Name 'SpotifyAB.SpotifyMusic' -ErrorAction SilentlyContinue) { return 'Store' }
        return 'Missing'
    }
    if (Test-Path -LiteralPath (Join-Path $Context.Apps 'xpui.spa') -PathType Leaf) { return 'Stock' }
    $index = Join-Path $Context.Apps 'xpui\index.html'
    if ((Test-Path -LiteralPath $index -PathType Leaf) -and (Select-String -LiteralPath $index -Pattern 'spicetify' -Quiet)) { return 'Patched' }
    return 'Unknown'
}

function Get-SpotifyVersion($Context) {
    $lastLaunch = Get-IniValue $Context.Prefs '' 'app.last-launched-version'
    if ($lastLaunch -notmatch '^(\d+\.\d+\.\d+)') { throw 'Önce Spotify masaüstü uygulamasını açıp oturum açın. Ardından Spotifyʼı kapatın.' }
    $version = [version]$Matches[1]
    $fileVersion = (Get-Item -LiteralPath (Join-Path $Context.Spotify 'Spotify.exe')).VersionInfo.ProductVersion
    if ($fileVersion -notmatch '^(\d+\.\d+\.\d+)') { throw 'Spotify.exe sürümü okunamadı.' }
    if ([version]$Matches[1] -ne $version) {
        throw 'Spotify yeni güncellendi. Yeni sürümü bir kez açıp kapattığınızda onarım devam eder.'
    }
    $version
}

function Test-ReleaseCompatibility($Notes, [version]$SpotifyVersion) {
    $compatibility = [regex]::Match($Notes, '(?im)^-\s*Spotify for \*\*Windows(?:/Microsoft Store)?\*\*:\s*`(?<min>\d+\.\d+\.\d+)`\s*->\s*`(?<max>\d+\.\d+\.\d+)`')
    $compatibility.Success -and $SpotifyVersion -ge [version]$compatibility.Groups['min'].Value -and $SpotifyVersion -le [version]$compatibility.Groups['max'].Value
}

function Get-UpstreamRelease([ValidateSet('cli', 'marketplace')]$Project, [string]$Tag = 'latest') {
    if ($Tag -ne 'latest' -and $Tag -notmatch '^v\d+\.\d+\.\d+$') { throw 'Spicetify sürüm etiketi okunamadı.' }
    $endpoint = if ($Tag -eq 'latest') { 'latest' } else { "tags/$Tag" }
    Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/spicetify/$Project/releases/$endpoint" -UserAgent 'TifyPlus-Desktop' -TimeoutSec 20
}

function Receive-Release($Release, [ValidateSet('cli', 'marketplace')]$Project, [string]$AssetName, [string]$Destination) {
    if ($Release.tag_name -notmatch '^v\d+\.\d+\.\d+$') { throw 'Sürüm etiketi doğrulanamadı.' }
    $asset = $Release.assets | Where-Object name -eq $AssetName | Select-Object -First 1
    $expectedUrl = "https://github.com/spicetify/$Project/releases/download/$($Release.tag_name)/$AssetName"
    if (-not $asset -or $asset.browser_download_url -cne $expectedUrl -or $asset.digest -notmatch '^sha256:([a-f0-9]{64})$') { throw 'Yayın arşivi veya SHA-256 özeti doğrulanamadı.' }
    $expectedHash = $Matches[1]
    $archive = Join-Path $script:Temp $AssetName
    Invoke-WebRequest -UseBasicParsing -Uri $expectedUrl -OutFile $archive -TimeoutSec 90
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $expectedHash) {
        throw 'İndirilen arşivin SHA-256 özeti eşleşmiyor.'
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    # ExtractToDirectory checks that each destination stays within the staging directory.
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, $Destination)
}

function Invoke-Spice($Context, [string[]]$Commands) {
    $oldPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $messages = & $Context.Cli @Commands 2>&1
        $exitCode = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldPreference }
    if ($messages) {
        $script:Trace.Add((($messages | Out-String).Trim() -replace '\x1B\[[0-?]*[ -/]*[@-~]', ''))
    }
    if ($exitCode -ne 0) { throw "Spicetify işlemi tamamlanamadı ($exitCode). Ayrıntılar işlem günlüğünde." }
}

function Get-CliVersion($Context) {
    if (-not (Test-Path -LiteralPath $Context.Cli -PathType Leaf)) { return $null }
    $version = & $Context.Cli --version | Out-String
    if ($LASTEXITCODE -ne 0 -or $version -notmatch '(\d+\.\d+\.\d+)') { throw 'Kurulu Spicetify sürümü okunamadı.' }
    return [version]$Matches[1]
}

function Install-Spicetify($Context, $Release) {
    $architecture = switch ($env:PROCESSOR_ARCHITECTURE) {
        'ARM64' { 'arm64' }
        'AMD64' { 'x64' }
        'x86' { 'x32' }
        default { throw 'Bu Windows mimarisi desteklenmiyor.' }
    }
    $version = $Release.tag_name.TrimStart('v')
    $extract = Join-Path $script:Temp 'cli'
    Receive-Release $Release 'cli' "spicetify-$version-windows-$architecture.zip" $extract
    if (Get-Process -Name Spotify -ErrorAction SilentlyContinue) { throw 'Spotify açık. Önce Spotifyʼı kapatın.' }
    $installed = Split-Path -Parent $Context.Cli
    $standard = Join-Path $env:LOCALAPPDATA 'spicetify'
    if ($installed -ne $standard) { throw 'Spicetify bir paket yöneticisiyle kurulmuş. Güncellemeyi aynı paket yöneticisinden yapın.' }
    $source = Get-ChildItem -LiteralPath $extract -Filter 'spicetify.exe' -File -Recurse | Select-Object -First 1
    if (-not $source) { throw 'Spicetify arşivinde uygulama bulunamadı.' }

    $stage = Join-Path $script:Temp 'cli-stage'
    if (Test-Path -LiteralPath $installed) { Copy-Item -LiteralPath $installed -Destination $stage -Recurse }
    else { New-Item -ItemType Directory -Path $stage | Out-Null }
    Copy-Item -Path (Join-Path $source.Directory.FullName '*') -Destination $stage -Recurse -Force
    Set-Replacement $stage $installed 'cli-previous'
}

function Set-Replacement([string]$Source, [string]$Destination, [string]$BackupName) {
    $previous = Join-Path $script:Temp $BackupName
    $hadTarget = Test-Path -LiteralPath $Destination
    $script:Replacements.Add([pscustomobject]@{ Target = $Destination; Previous = $previous; HadTarget = $hadTarget })
    Write-RecoveryJournal
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Destination)) | Out-Null
    if ($hadTarget) { Move-Item -LiteralPath $Destination -Destination $previous }
    Move-Item -LiteralPath $Source -Destination $Destination
}

function Install-Theme($Context, [string]$Id, [int]$VariantIndex, [bool]$UpdateOnly) {
    if ($Id -notmatch '^[a-z][a-z0-9-]{0,35}$') { throw 'Tema kimliği geçersiz.' }
    $selection = Get-ThemeCatalog $base
    $catalog = $selection.Catalog
    if ($CatalogSerial -and $CatalogSerial -ne $catalog.serial) { throw 'Katalog değişti. Güncelleyip temayı tekrar seçin.' }
    $theme = $catalog.themes | Where-Object id -CEQ $Id | Select-Object -First 1
    if ($catalog.schema -ne 1 -or -not $theme -or $VariantIndex -lt 0 -or $VariantIndex -ge $theme.variants.Count) {
        throw 'Tema veya renk seçeneği katalogda bulunamadı.'
    }
    if ($theme.compatibility -eq 'outdated') { throw 'Bu tema güncel değil ve yalnızca ön izlenebilir.' }
    $scheme = [string]$theme.variants[$VariantIndex].scheme
    if ($scheme -notmatch '^[A-Za-z0-9][A-Za-z0-9 -]{0,60}$') { throw 'Renk seçeneği geçersiz.' }
    $themeFolder = Join-Path $selection.Root $Id
    $themeName = 'TifyPlus-' + $Id
    $currentTheme = Get-IniValue $Context.Config 'Setting' 'current_theme'
    $marketTheme = Join-Path $Context.ConfigRoot 'Themes\marketplace'
    $marker = Join-Path $marketTheme 'tifyplus-theme.txt'
    $marketId = if (Test-Path -LiteralPath $marker -PathType Leaf) { (Get-Content -LiteralPath $marker -Raw).Trim() } else { '' }
    $active = $currentTheme -eq $themeName -or ($currentTheme -eq 'marketplace' -and $marketId -ceq $Id)
    $useMarketplace = (Test-MarketplaceEnabled $Context) -and (-not $UpdateOnly -or $active)
    $target = if ($useMarketplace) { $marketTheme } else { Join-Path $Context.ConfigRoot "Themes\$themeName" }
    $targetName = if ($useMarketplace) { 'marketplace' } else { $themeName }
    $installed = Test-Path -LiteralPath $target -PathType Container
    if ($UpdateOnly -and -not ($installed -or $active)) { throw 'Önce seçilen temayı uygulayın.' }
    if ($UpdateOnly -and $active) {
        $currentScheme = Get-IniValue $Context.Config 'Setting' 'color_scheme'
        if ($currentScheme -notin $theme.variants.scheme) { throw 'Bu güncellemede etkin renk bulunamadı. Uygulamak için bir renk seçin.' }
        $scheme = $currentScheme
    }
    $payload = @('user.css', 'color.ini', 'LICENSE.txt')
    if ($UpdateOnly) {
        $changed = $payload | Where-Object {
            $file = Join-Path $target $_
            -not (Test-Path -LiteralPath $file -PathType Leaf) -or
            (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $theme.files.PSObject.Properties[$_].Value
        }
        if (-not $changed -and (-not $useMarketplace -or $marketId -ceq $Id)) { return 'Current' }
    }
    $stage = Join-Path $script:Temp 'theme-stage'
    if ($installed) { Copy-Item -LiteralPath $target -Destination $stage -Recurse }
    else { New-Item -ItemType Directory -Path $stage | Out-Null }
    if ($useMarketplace) {
        # Marketplace loads user.css as its fallback. It removes that link when
        # a Marketplace theme is active, then restores it when that theme is removed.
        if (-not $marketId -and $installed) {
            $original = Join-Path $stage 'tifyplus-original'
            New-Item -ItemType Directory -Path $original -Force | Out-Null
            foreach ($name in $payload) {
                $existing = Join-Path $target $name
                if (Test-Path -LiteralPath $existing -PathType Leaf) {
                    Copy-Item -LiteralPath $existing -Destination $original -Force
                }
            }
        }
        Set-Content -LiteralPath (Join-Path $stage 'tifyplus-theme.txt') -Value $Id -Encoding ASCII
    }
    foreach ($name in $payload) {
        $file = Join-Path $themeFolder $name
        Assert-ThemeFile $theme $name $file
        Copy-Item -LiteralPath $file -Destination $stage -Force
    }
    Set-Replacement $stage $target 'theme-previous'
    if ($UpdateOnly -and -not $active) { return 'Updated' }
    if (-not $UpdateOnly -or $currentTheme -ne $targetName) {
        Invoke-Spice $Context @('config', 'current_theme', $targetName, 'color_scheme', $scheme, 'inject_css', '1', 'replace_colors', '1')
    }
    if ((Get-IniValue $Context.Config 'Setting' 'current_theme') -ne $targetName -or (Get-IniValue $Context.Config 'Setting' 'color_scheme') -ne $scheme) {
        throw 'Spicetify seçilen tema ayarını kaydetmedi.'
    }
    'Apply'
}

function Install-Marketplace($Context) {
    $release = Get-UpstreamRelease 'marketplace'
    $extract = Join-Path $script:Temp 'marketplace'
    Receive-Release $release 'marketplace' 'marketplace.zip' $extract
    $source = Join-Path $extract 'marketplace-dist'
    if (-not (Test-Path -LiteralPath (Join-Path $source 'index.js') -PathType Leaf)) { throw 'Marketplace yayın arşivi beklenen dosyaları içermiyor.' }
    $target = Join-Path $Context.ConfigRoot 'CustomApps\marketplace'
    Set-Replacement $source $target 'marketplace-previous'
    if (-not (Test-MarketplaceEnabled $Context)) {
        Invoke-Spice $Context @('config', 'custom_apps', 'marketplace')
    }
    if (-not (Test-MarketplaceEnabled $Context)) { throw 'Marketplace ayarı kaydedilemedi.' }
    if (-not (Get-IniValue $Context.Config 'Setting' 'current_theme')) {
        $marketTheme = Join-Path $Context.ConfigRoot 'Themes\marketplace'
        if (-not (Test-Path -LiteralPath $marketTheme)) {
            $stage = Join-Path $script:Temp 'marketplace-theme'
            New-Item -ItemType Directory -Path $stage | Out-Null
            Set-Content -LiteralPath (Join-Path $stage 'color.ini') -Value '[Marketplace]' -Encoding ASCII
            Set-Replacement $stage $marketTheme 'marketplace-theme-previous'
        }
        Invoke-Spice $Context @('config', 'current_theme', 'marketplace', 'inject_css', '1', 'replace_colors', '1')
    }
}

function Test-MarketplaceEnabled($Context) {
    'marketplace' -in ((Get-IniValue $Context.Config 'AdditionalOptions' 'custom_apps') -split '\|')
}

function Test-TifyAppReady($Context) {
    if ('tifyplus' -notin ((Get-IniValue $Context.Config 'AdditionalOptions' 'custom_apps') -split '\|') -or
        -not (Test-Path -LiteralPath (Join-Path $Context.Apps 'xpui\spicetify-routes-tifyplus.js') -PathType Leaf)) { return $false }
    $installed = Join-Path $Context.ConfigRoot 'CustomApps\tifyplus'
    $source = Join-Path $PSScriptRoot 'tifyplus'
    foreach ($name in @('manifest.json', 'runtime.js')) {
        $file = Join-Path $installed $name
        $expected = Join-Path $source $name
        if (-not (Test-Path -LiteralPath $file -PathType Leaf) -or -not (Test-Path -LiteralPath $expected -PathType Leaf) -or
            (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $expected -Algorithm SHA256).Hash) { return $false }
    }
    $keyFile = Join-Path $base 'bridge.key'
    $index = Join-Path $installed 'index.js'
    $template = Join-Path $source 'index.js'
    if (-not (Test-Path -LiteralPath $keyFile -PathType Leaf) -or -not (Test-Path -LiteralPath $index -PathType Leaf) -or
        -not (Test-Path -LiteralPath $template -PathType Leaf)) { return $false }
    $key = [IO.File]::ReadAllText($keyFile).Trim()
    [IO.File]::ReadAllText($index) -ceq [IO.File]::ReadAllText($template).Replace('__TIFY_BRIDGE_KEY__', $key)
}

function Install-TifyApp($Context) {
    $source = Join-Path $PSScriptRoot 'tifyplus'
    if (-not (Test-Path -LiteralPath (Join-Path $source 'index.js') -PathType Leaf)) {
        throw 'Spotify içi Tify Plus paketi bulunamadı.'
    }
    $keyFile = Join-Path $base 'bridge.key'
    if (-not (Test-Path -LiteralPath $keyFile -PathType Leaf)) {
        $bytes = New-Object byte[] 32
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
        [IO.File]::WriteAllText($keyFile, ([BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()))
    }
    $key = [IO.File]::ReadAllText($keyFile).Trim()
    if ($key -notmatch '^[a-f0-9]{64}$') { throw 'Yerel bağlantı anahtarı geçersiz.' }
    $stage = Join-Path $script:Temp 'tifyplus-stage'
    Copy-Item -LiteralPath $source -Destination $stage -Recurse
    $index = Join-Path $stage 'index.js'
    $content = [IO.File]::ReadAllText($index)
    if (-not $content.Contains('__TIFY_BRIDGE_KEY__')) { throw 'Spotify uygulaması bağlantı şablonu geçersiz.' }
    [IO.File]::WriteAllText($index, $content.Replace('__TIFY_BRIDGE_KEY__', $key), [Text.UTF8Encoding]::new($false))
    Set-Replacement $stage (Join-Path $Context.ConfigRoot 'CustomApps\tifyplus') 'tifyplus-previous'
    if ('tifyplus' -notin ((Get-IniValue $Context.Config 'AdditionalOptions' 'custom_apps') -split '\|')) {
        Invoke-Spice $Context @('config', 'custom_apps', 'tifyplus')
    }
    if ('tifyplus' -notin ((Get-IniValue $Context.Config 'AdditionalOptions' 'custom_apps') -split '\|')) {
        throw 'Tify Plus uygulama ayarı kaydedilemedi.'
    }
}

function Test-MarketplaceNeedsRepair($Context) {
    $desired = (Test-MarketplaceEnabled $Context) -or (Test-Path -LiteralPath (Join-Path $base 'marketplace-enabled') -PathType Leaf)
    $desired -and (
        -not (Test-MarketplaceEnabled $Context) -or
        -not (Test-Path -LiteralPath (Join-Path $Context.ConfigRoot 'CustomApps\marketplace\index.js') -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $Context.Apps 'xpui\spicetify-routes-marketplace.js') -PathType Leaf)
    )
}

function Save-ProtectionConfig($Context) {
    if (Test-Path -LiteralPath $Context.Config -PathType Leaf) {
        Copy-Item -LiteralPath $Context.Config -Destination (Join-Path $base 'last-good-config.ini') -Force
    }
}

function Save-DirectorySnapshot([string]$Target, [string]$Name) {
    $snapshot = Join-Path $script:Temp $Name
    if (Test-Path -LiteralPath $Target -PathType Container) {
        $robocopy = Join-Path $env:SystemRoot 'System32\robocopy.exe'
        & $robocopy $Target $snapshot /E /SJ /SL /R:0 /W:0 /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "Dosya yedeği alınamadı: $Target" }
    }
    $script:Snapshots.Add([pscustomobject]@{ Target = $Target; Snapshot = $snapshot })
}

function Write-JsonFile($Value, [string]$Path) {
    $next = $Path + '.new'
    [IO.File]::WriteAllText($next, (ConvertTo-Json -InputObject $Value -Depth 8), [Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $Path -PathType Leaf) { [IO.File]::Replace($next, $Path, [NullString]::Value) }
    else { [IO.File]::Move($next, $Path) }
}

function Write-RecoveryJournal {
    Write-JsonFile @{
        temp = $script:Temp; config = $context.Config; hadConfig = $hadConfig; configTracked = $configTracked
        applyStarted = $script:ApplyStarted
        replacements = $script:Replacements.ToArray()
        snapshots = $script:Snapshots.ToArray()
    } $journalPath
}

function Backup-Settings($Context) {
    $destination = Join-Path $base ('backups\' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
    $stage = Join-Path $script:Temp 'settings-backup'
    New-Item -ItemType Directory -Path $stage | Out-Null
    foreach ($name in @('config-xpui.ini', 'Themes', 'Extensions', 'CustomApps')) {
        $source = Join-Path $Context.ConfigRoot $name
        if (Test-Path -LiteralPath $source) { Copy-Item -LiteralPath $source -Destination $stage -Recurse }
    }
    if (Test-Path -LiteralPath $Context.Prefs -PathType Leaf) {
        Copy-Item -LiteralPath $Context.Prefs -Destination $stage
    }
    if (-not (Get-ChildItem -LiteralPath $stage)) { throw 'Yedeklenecek Spotify veya Spicetify ayarı bulunamadı.' }
    [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
    Move-Item -LiteralPath $stage -Destination $destination
    $destination
}

function Invoke-Apply($Context, [string]$State, [bool]$UpdatedCli) {
    if (Get-Process -Name Spotify -ErrorAction SilentlyContinue) { throw 'Spotify açık. Önce Spotifyʼı kapatın.' }
    if ($State -eq 'Stock') { $commands = @('--no-restart', 'backup', 'apply') }
    elseif ($UpdatedCli) { $commands = @('--no-restart', 'restore', 'backup', 'apply') }
    else { $commands = @('--no-restart', 'apply') }
    Save-DirectorySnapshot $Context.Apps 'apps-snapshot'
    if ('backup' -in $commands) {
        Save-DirectorySnapshot (Join-Path $Context.StateRoot 'Backup') 'backup-snapshot'
        Save-DirectorySnapshot (Join-Path $Context.StateRoot 'Extracted') 'extracted-snapshot'
    }
    if (Get-Process -Name Spotify -ErrorAction SilentlyContinue) { throw 'Spotify açık. Önce Spotifyʼı kapatın.' }
    $script:ApplyStarted = $true
    Write-RecoveryJournal
    Invoke-Spice $Context $commands
    if ((Get-ClientState $Context) -ne 'Patched' -or (Test-MarketplaceNeedsRepair $Context)) {
        throw 'Spotify dosyalarında uygulama sonucu doğrulanamadı.'
    }
}

function Restore-SpotifyAppearance($Context, [string]$State) {
    if ($State -ne 'Stock') {
        Save-DirectorySnapshot $Context.Apps 'apps-snapshot'
        if (Get-Process -Name Spotify -ErrorAction SilentlyContinue) { throw 'Spotify açık. Önce Spotifyʼı kapatın.' }
        $script:ApplyStarted = $true
        Write-RecoveryJournal
        Invoke-Spice $Context @('--no-restart', 'restore')
    }
    if ((Get-ClientState $Context) -ne 'Stock') { throw 'Özgün görünümün geri yüklendiği doğrulanamadı.' }
}

function Undo-Changes($Journal) {
    if ($Journal.applyStarted -and (Get-Process -Name Spotify -ErrorAction SilentlyContinue)) {
        throw 'Spotify yeniden açıldığı için geri alma ertelendi.'
    }
    for ($index = $Journal.replacements.Count - 1; $index -ge 0; $index--) {
        $record = $Journal.replacements[$index]
        $hasPrevious = Test-Path -LiteralPath $record.Previous
        if (($hasPrevious -or -not $record.HadTarget) -and (Test-Path -LiteralPath $record.Target)) {
            [IO.Directory]::Delete($record.Target, $true)
        }
        if ($hasPrevious) { Move-Item -LiteralPath $record.Previous -Destination $record.Target }
    }
    if ($Journal.applyStarted) {
        foreach ($record in $Journal.snapshots) {
            if (Test-Path -LiteralPath $record.Target) { [IO.Directory]::Delete($record.Target, $true) }
            if (Test-Path -LiteralPath $record.Snapshot) {
                $robocopy = Join-Path $env:SystemRoot 'System32\robocopy.exe'
                & $robocopy $record.Snapshot $record.Target /E /SJ /SL /R:0 /W:0 /NFL /NDL /NJH /NJS /NP | Out-Null
                if ($LASTEXITCODE -ge 8) { throw "Dosya yedeği geri yüklenemedi: $($record.Target)" }
            }
        }
    }
    if ($Journal.configTracked) {
        if ($Journal.hadConfig) { Copy-Item -LiteralPath (Join-Path $Journal.temp 'config-xpui.ini') -Destination $Journal.config -Force }
        elseif (Test-Path -LiteralPath $Journal.config) { Remove-Item -LiteralPath $Journal.config -Force }
    }
}

if ($LoadFunctions) { return }

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$base = Join-Path $env:LOCALAPPDATA 'TifyPlus'
$journalPath = Join-Path $base 'recovery.json'
$retryFile = Join-Path $base 'retry.json'
$pauseFile = Join-Path $base 'repair-paused'
New-Item -ItemType Directory -Path $base -Force | Out-Null
$script:Trace = [Collections.Generic.List[string]]::new()
$script:Replacements = [Collections.Generic.List[object]]::new()
$script:Snapshots = [Collections.Generic.List[object]]::new()
$script:ApplyStarted = $false
$script:Temp = Join-Path $base ([guid]::NewGuid().ToString('N'))
$exitCode = 0
$message = $null
$context = $null
$initialState = ''
$hadConfig = $false
$configTracked = $false
$ownsMutex = $false
$keepRecovery = $false
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$mutex = [Threading.Mutex]::new($false, "Global\TifyPlusMaintenance-$sid")

try {
    try { $ownsMutex = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
    if (-not $ownsMutex) { exit 2 }

    $context = Get-DesktopContext
    $automatic = $Action -eq 'ScheduledRepair'
    if (Test-Path -LiteralPath $journalPath) {
        $journal = Get-Content -LiteralPath $journalPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($journal.applyStarted -and (Get-Process -Name Spotify -ErrorAction SilentlyContinue)) {
            if ($automatic) { return }
            throw 'Önceki işlemin geri alınması için Spotifyʼı kapatın.'
        }
        Undo-Changes $journal
        Remove-Item -LiteralPath $journalPath -Force
        if (Test-Path -LiteralPath $journal.temp) { [IO.Directory]::Delete($journal.temp, $true) }
        $message = 'Yarım kalan işlem geri alındı. İsterseniz işlemi yeniden başlatın.'
        return
    }
    if ($automatic -and (Test-Path -LiteralPath $pauseFile)) { return }
    if ($Action -eq 'BackupSettings') {
        $message = 'Ayar yedeği kaydedildi. ' + (Backup-Settings $context)
        return
    }
    if ($Action -eq 'RefreshCatalog') {
        New-Item -ItemType Directory -Path $script:Temp | Out-Null
        $message = if (Update-ThemeCatalog $base) { 'Tema kataloğu güncellendi.' } else { 'Tema kataloğu güncel.' }
        return
    }

    $tifyEnabled = Test-Path -LiteralPath (Join-Path $base 'tify-app-enabled') -PathType Leaf
    if ($automatic -and $tifyEnabled -and (Test-MarketplaceEnabled $context) -and
        -not (Test-Path -LiteralPath (Join-Path $base 'marketplace-enabled') -PathType Leaf)) {
        [IO.File]::WriteAllText((Join-Path $base 'marketplace-enabled'), '1')
    }
    if ($automatic -and $tifyEnabled -and -not (Test-Path -LiteralPath $context.Config -PathType Leaf)) {
        $saved = Join-Path $base 'last-good-config.ini'
        if ((Test-Path -LiteralPath $saved -PathType Leaf) -and
            -not (Get-Process -Name Spotify -ErrorAction SilentlyContinue) -and
            ('tifyplus' -in ((Get-IniValue $saved 'AdditionalOptions' 'custom_apps') -split '\|'))) {
            [IO.Directory]::CreateDirectory($context.ConfigRoot) | Out-Null
            Copy-Item -LiteralPath $saved -Destination $context.Config
        }
    }
    $initialState = Get-ClientState $context
    $tifyNeedsRepair = $tifyEnabled -and -not (Test-TifyAppReady $context)
    if ($automatic -and ($initialState -in @('Missing', 'Store', 'Unknown') -or
        ($initialState -eq 'Patched' -and -not (Test-MarketplaceNeedsRepair $context) -and -not $tifyNeedsRepair))) {
        if ($initialState -eq 'Patched' -and $tifyEnabled) { Save-ProtectionConfig $context }
        return
    }
    if ($automatic -and (-not (Test-Path -LiteralPath $context.Config) -or
        -not (Test-Path -LiteralPath (Join-Path $context.StateRoot 'Backup')))) { return }
    if (Get-Process -Name Spotify -ErrorAction SilentlyContinue) {
        if ($automatic) { return }
        throw 'Spotify açık. Çalışmanızı bitirip Spotifyʼı kapattıktan sonra tekrar deneyin.'
    }
    if ($initialState -in @('Missing', 'Store', 'Unknown')) {
        throw 'Webʼden yüklenen Spotify masaüstü sürümü bulunamadı veya kurulum durumu tanınamadı.'
    }
    if ($automatic) {
        if (Test-Path -LiteralPath $retryFile) {
            try {
                $retry = Get-Content -LiteralPath $retryFile -Raw | ConvertFrom-Json
                if ($retry.Key -eq (Get-Item -LiteralPath (Join-Path $context.Spotify 'Spotify.exe')).VersionInfo.ProductVersion -and [datetime]$retry.After -gt [datetime]::UtcNow) { return }
            } catch { $script:Trace.Add('Önceki yeniden deneme kaydı okunamadı.') }
        }
    }

    New-Item -ItemType Directory -Path $script:Temp | Out-Null
    $configSnapshot = Join-Path $script:Temp 'config-xpui.ini'
    $hadConfig = Test-Path -LiteralPath $context.Config -PathType Leaf
    if ($hadConfig) { Copy-Item -LiteralPath $context.Config -Destination $configSnapshot }
    $configTracked = $true
    $null = Backup-Settings $context
    if ($Action -eq 'Restore') {
        Restore-SpotifyAppearance $context $initialState
        [IO.File]::WriteAllText($pauseFile, (Get-Date -Format o))
        $message = 'Spotify özgün görünümüne döndürüldü.'
        return
    }

    $currentCli = Get-CliVersion $context
    $spotifyVersion = Get-SpotifyVersion $context
    $updateCli = $false
    $installedRelease = $null
    if ($initialState -eq 'Stock' -or $Action -eq 'UpdateCli' -or -not $currentCli) {
        $latest = Get-UpstreamRelease 'cli'
        $latestVersion = [version]$latest.tag_name.TrimStart('v')
        $canUpdate = (-not $currentCli -or $latestVersion -gt $currentCli) -and
            $context.Cli -eq (Join-Path $env:LOCALAPPDATA 'spicetify\spicetify.exe')
        if (($canUpdate -or $latestVersion -eq $currentCli) -and (Test-ReleaseCompatibility $latest.body $spotifyVersion)) {
            $installedRelease = $latest
            $updateCli = $canUpdate
        }
    }
    if (-not $installedRelease -and $currentCli) {
        $candidate = Get-UpstreamRelease 'cli' "v$currentCli"
        if (Test-ReleaseCompatibility $candidate.body $spotifyVersion) { $installedRelease = $candidate }
    }
    if (-not $installedRelease) {
        throw "Spotify $spotifyVersion için Spicetify uyumluluğu doğrulanamadı. Yeni uyumlu sürüm bekleniyor."
    }
    if ($updateCli) { Install-Spicetify $context $installedRelease }
    if (Get-Process -Name Spotify -ErrorAction SilentlyContinue) { throw 'Spotify açık. Önce Spotifyʼı kapatın.' }

    $themeChange = ''
    if ($Action -in @('ApplyTheme', 'UpdateTheme')) {
        $themeChange = Install-Theme $context $ThemeId $Variant ($Action -eq 'UpdateTheme')
        if ($themeChange -eq 'Current') { $message = 'Seçilen tema güncel.'; return }
        if ($themeChange -eq 'Updated') { $message = 'Seçilen tema güncellendi.'; return }
    }
    if ($Action -eq 'Marketplace' -or ($Action -eq 'InstallTifyApp' -and -not (Test-MarketplaceEnabled $context)) -or (
        (Test-MarketplaceEnabled $context) -and
        -not (Test-Path -LiteralPath (Join-Path $context.ConfigRoot 'CustomApps\marketplace\index.js') -PathType Leaf)
    )) { Install-Marketplace $context }
    if ($automatic -and (Test-MarketplaceNeedsRepair $context) -and
        -not (Test-MarketplaceEnabled $context) -and
        (Test-Path -LiteralPath (Join-Path $context.ConfigRoot 'CustomApps\marketplace\index.js') -PathType Leaf)) {
        Invoke-Spice $context @('config', 'custom_apps', 'marketplace')
    }
    if ($automatic -and (Test-MarketplaceNeedsRepair $context) -and
        -not (Test-Path -LiteralPath (Join-Path $context.ConfigRoot 'CustomApps\marketplace\index.js') -PathType Leaf)) {
        Install-Marketplace $context
    }
    if ($Action -eq 'InstallTifyApp' -or $tifyNeedsRepair) { Install-TifyApp $context }
    if (($themeChange -eq 'Apply' -or $Action -eq 'Marketplace' -or $updateCli) -or
        $initialState -eq 'Stock' -or (Test-MarketplaceNeedsRepair $context) -or
        $Action -eq 'InstallTifyApp' -or $tifyNeedsRepair) {
        Invoke-Apply $context $initialState $updateCli
        $message = switch ($Action) {
            'ApplyTheme' { 'Tema uygulandı. Spotifyʼı açabilirsiniz.' }
            'UpdateTheme' { 'Tema mevcut renk seçeneğiyle güncellendi.' }
            'Marketplace' { 'Marketplace kuruldu veya güncellendi.' }
            'UpdateCli' { 'Spicetify ve mevcut ayarlar uygulandı.' }
            'InstallTifyApp' { 'Tify Plus Spotify içine kuruldu.' }
            default { 'Spicetify ve kurulu özelleştirmeler yeniden uygulandı.' }
        }
    } else { $message = 'Spicetify zaten uygulanmış durumda.' }
    if ($Action -eq 'InstallTifyApp') {
        [IO.File]::WriteAllText((Join-Path $base 'tify-app-enabled'), '1')
        if (Test-MarketplaceEnabled $context) { [IO.File]::WriteAllText((Join-Path $base 'marketplace-enabled'), '1') }
    }
    if ($tifyEnabled -or $Action -eq 'InstallTifyApp') { Save-ProtectionConfig $context }
    if ($automatic -and (Test-Path -LiteralPath $retryFile)) { Remove-Item -LiteralPath $retryFile -Force }
} catch {
    $exitCode = 1
    $message = $_.Exception.Message
    $script:Trace.Add($_.ScriptStackTrace)
    if (Test-Path -LiteralPath $journalPath) {
        try {
            $journal = Get-Content -LiteralPath $journalPath -Raw -Encoding UTF8 | ConvertFrom-Json
            Undo-Changes $journal
            Remove-Item -LiteralPath $journalPath -Force
            $message += ' Değişiklikler geri alındı.'
        }
        catch {
            $keepRecovery = $true
            $message += " Geri alma tamamlanamadı. Yedek konumu: $script:Temp"
            $script:Trace.Add("Geri alma hatası: $($_.Exception.Message)")
        }
    }
    if ($Action -eq 'ScheduledRepair' -and $context -and $initialState -in @('Stock', 'Patched')) {
        $retry = @{ Key = (Get-Item -LiteralPath (Join-Path $context.Spotify 'Spotify.exe') -ErrorAction SilentlyContinue).VersionInfo.ProductVersion; After = [datetime]::UtcNow.AddHours(2).ToString('o') }
        $retry | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $base 'retry.json') -Encoding UTF8
    }
} finally {
    if ($ownsMutex) {
        try {
            if ($exitCode -eq 0 -and (Test-Path -LiteralPath $journalPath) -and $message -notlike 'Önceki işlemin*') {
                Remove-Item -LiteralPath $journalPath -Force
            }
            if ($message) {
                $result = @{ action = $Action; message = $message; success = $exitCode -eq 0; time = [datetime]::UtcNow.ToString('o') }
                Write-JsonFile $result (Join-Path $base 'status.json')
                $log = Join-Path $base 'maintenance.log'
                if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 1MB) {
                    Move-Item -LiteralPath $log -Destination (Join-Path $base 'maintenance.previous.log') -Force
                }
                @("[$((Get-Date).ToString('s'))] $Action", $message) + $script:Trace.ToArray() | Add-Content -LiteralPath $log -Encoding UTF8
            }
            if (-not $keepRecovery -and (Test-Path -LiteralPath $script:Temp)) { [IO.Directory]::Delete($script:Temp, $true) }
        } finally { $mutex.ReleaseMutex() }
    }
    $mutex.Dispose()
}
exit $exitCode
