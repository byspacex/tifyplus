param([string]$Package = (Join-Path $PSScriptRoot '..\dist\downloads\TifyPlus-Desktop.zip'))

$ErrorActionPreference = 'Stop'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('TifyPlus-QA-' + [guid]::NewGuid().ToString('N'))
$packagePath = (Resolve-Path -LiteralPath $Package).Path

function Assert-Test([bool]$Condition, [string]$Name) {
    if (-not $Condition) { throw "FAIL: $Name" }
    Write-Output "PASS: $Name"
}

try {
    Expand-Archive -LiteralPath $packagePath -DestinationPath $fixture
    $app = Join-Path $fixture 'TifyPlus-Desktop\app'
    . (Join-Path $app 'Maintenance.ps1') -LoadFunctions

    # Use temporary paths and a test CLI. No Spotify processes or files are touched.
    function Get-Process($Name, $ErrorAction) {
        if ($Name -ne 'Spotify') { throw 'Unexpected process lookup' }
        if ($script:spotifyOpen) { [pscustomobject]@{ ProcessName = 'Spotify' } }
    }
    function Invoke-Spice($Context, [string[]]$Commands) {
        if ($Commands[0] -eq 'config') {
            $settings = "[Setting]" + [Environment]::NewLine +
                "current_theme = $($Commands[2])" + [Environment]::NewLine +
                "color_scheme = $($Commands[4])" + [Environment]::NewLine +
                "[AdditionalOptions]" + [Environment]::NewLine + "extensions = timer.js" + [Environment]::NewLine +
                ('custom_apps = ' + (Get-IniValue $Context.Config 'AdditionalOptions' 'custom_apps'))
            Set-Content -LiteralPath $Context.Config -Value $settings -Encoding ASCII
            return
        }
        if ($Commands -contains 'apply') {
            Remove-Item -LiteralPath (Join-Path $Context.Apps 'xpui.spa') -ErrorAction SilentlyContinue
            New-Item -ItemType Directory -Force -Path (Join-Path $Context.Apps 'xpui') | Out-Null
            Set-Content -LiteralPath (Join-Path $Context.Apps 'xpui\index.html') -Value 'spicetify'
        }
        if ($Commands -contains 'restore') {
            Remove-Item -LiteralPath (Join-Path $Context.Apps 'xpui\index.html')
            Set-Content -LiteralPath (Join-Path $Context.Apps 'xpui.spa') -Value 'stock'
        }
        if ($script:simulateFailure) {
            Set-Content -LiteralPath (Join-Path $Context.Apps 'partial-write') -Value 'incomplete'
            throw 'Simulated CLI failure'
        }
    }

    $base = Join-Path $fixture 'state'
    $spotify = Join-Path $fixture 'spotify'
    $apps = Join-Path $spotify 'Apps'
    $config = Join-Path $base 'config-xpui.ini'
    $journalPath = Join-Path $base 'recovery.json'
    $script:Temp = Join-Path $base 'transaction'
    $context = [pscustomobject]@{ Spotify = $spotify; Apps = $apps; Config = $config; ConfigRoot = $base; StateRoot = $base; Prefs = (Join-Path $spotify 'prefs') }
    $hadConfig = $true
    $configTracked = $true
    $script:Replacements = [Collections.Generic.List[object]]::new()
    $script:Snapshots = [Collections.Generic.List[object]]::new()
    $script:ApplyStarted = $false
    New-Item -ItemType Directory -Path $apps, $script:Temp | Out-Null
    Set-Content -LiteralPath (Join-Path $spotify 'Spotify.exe') -Value 'fixture'
    Set-Content -LiteralPath (Join-Path $apps 'xpui.spa') -Value 'stock'
    Set-Content -LiteralPath $config -Value @('[Setting]', 'current_theme = Existing', '[AdditionalOptions]', 'extensions = timer.js')
    Copy-Item -LiteralPath $config -Destination (Join-Path $script:Temp 'config-xpui.ini')
    $backup = Backup-Settings $context
    Assert-Test ((Get-Content (Join-Path $backup 'config-xpui.ini') -Raw) -match 'extensions = timer.js') 'settings backup'

    $tick = [char]96
    $notes = '- Spotify for **Windows/Microsoft Store**: {0}1.2.14{0} -> {0}1.3.9{0}' -f $tick
    Assert-Test ((Test-ReleaseCompatibility $notes ([version]'1.3.9')) -and
        -not (Test-ReleaseCompatibility $notes ([version]'1.3.13'))) 'compatibility blocks unsupported versions'

    $expanded = Expand-ThemeCatalog (Join-Path (Split-Path -Parent $packagePath) 'theme-catalog.zip') (Join-Path $fixture 'catalog')
    Assert-Test ($expanded.themes.Count -ge 8) 'shared catalog archive and payload hashes'
    Assert-Test ((Install-Theme $context 'flow' 1 $false) -eq 'Apply') 'theme install'
    Assert-Test ((Get-IniValue $config 'Setting' 'color_scheme') -eq 'Ocean') 'preset selection'
    $originalCss = Join-Path $app 'theme-catalog\flow\user.css'
    $targetCss = Join-Path $base 'Themes\TifyPlus-flow\user.css'
    Assert-Test (((Get-FileHash $targetCss).Hash -eq (Get-FileHash $originalCss).Hash) -and
        (Get-IniValue $config 'AdditionalOptions' 'extensions') -eq 'timer.js') 'installed bytes and extensions'

    $script:spotifyOpen = $true
    try { Invoke-Apply $context 'Stock' $false; throw 'Spotify open did not block apply' }
    catch { Assert-Test ((Test-Path (Join-Path $apps 'xpui.spa')) -and -not $script:ApplyStarted) 'apply waits while Spotify is open' }
    $script:spotifyOpen = $false
    $script:simulateFailure = $true
    try { Invoke-Apply $context 'Stock' $false; throw 'Expected CLI failure' }
    catch { if ($_.Exception.Message -ne 'Simulated CLI failure') { throw } }
    $journal = Get-Content -LiteralPath $journalPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Undo-Changes $journal
    Undo-Changes $journal
    Assert-Test (((Get-IniValue $config 'Setting' 'current_theme') -eq 'Existing') -and
        (Get-ClientState $context) -eq 'Stock' -and
        -not (Test-Path (Join-Path $apps 'partial-write')) -and -not (Test-Path $targetCss)) 'rollback restores files and config, including on retry'

    $script:Temp = Join-Path $base 'retry-transaction'
    $script:Replacements.Clear()
    $script:Snapshots.Clear()
    $script:ApplyStarted = $false
    $script:simulateFailure = $false
    $settings = Get-Content -LiteralPath $config -Raw
    Invoke-Apply $context 'Stock' $false
    Assert-Test (((Get-ClientState $context) -eq 'Patched') -and
        (Get-Content -LiteralPath $config -Raw) -eq $settings) 'repair reapplies customization with existing preferences'

    $script:Temp = Join-Path $base 'restore-transaction'
    $script:Snapshots.Clear()
    $script:ApplyStarted = $false
    Restore-SpotifyAppearance $context 'Patched'
    Assert-Test (((Get-ClientState $context) -eq 'Stock') -and
        (Get-Content -LiteralPath $config -Raw) -eq $settings) 'original Spotify appearance restored with settings preserved'

    $script:Temp = Join-Path $base 'marketplace-transaction'
    $script:Snapshots.Clear()
    $script:ApplyStarted = $false
    Add-Content -LiteralPath $config -Value 'custom_apps = marketplace|other-app'
    $market = Join-Path $base 'Themes\marketplace'
    New-Item -ItemType Directory -Force -Path $market, $script:Temp | Out-Null
    Set-Content -LiteralPath (Join-Path $market 'user.css') -Value '/* previous local Marketplace stylesheet */'
    Assert-Test ((Install-Theme $context 'flow' 0 $false) -eq 'Apply') 'Marketplace fallback installed'
    Assert-Test (((Get-IniValue $config 'Setting' 'current_theme') -eq 'marketplace') -and
        ((Get-IniValue $config 'Setting' 'color_scheme') -eq 'Violet') -and
        ((Get-IniValue $config 'AdditionalOptions' 'custom_apps') -eq 'marketplace|other-app') -and
        ((Get-Content -LiteralPath (Join-Path $market 'tifyplus-theme.txt') -Raw).Trim() -eq 'flow') -and
        (Test-Path -LiteralPath (Join-Path $market 'tifyplus-original\user.css'))) 'Marketplace keeps its theme installer enabled and preserves the old fallback'
} finally {
    if ((Test-Path -LiteralPath $fixture) -and (Get-Item -LiteralPath $fixture).FullName -eq $fixture) {
        [IO.Directory]::Delete($fixture, $true)
    }
}
