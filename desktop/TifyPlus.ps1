$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Tify Plus Desktop uygulamasını normal kullanıcı olarak açın.'
    }
    $base = Join-Path $env:LOCALAPPDATA 'TifyPlus'
    $packageId = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'release.txt') -Raw).Trim()
    $worker = Join-Path $PSScriptRoot 'Maintenance.ps1'
    . $worker -LoadFunctions
    $script:selection = Get-ThemeCatalog $base
    $favoriteFile = Join-Path $base 'favorites.json'
    $script:favorites = @()
    if (Test-Path -LiteralPath $favoriteFile) {
        try { $script:favorites = @((Get-Content -LiteralPath $favoriteFile -Raw -Encoding UTF8 | ConvertFrom-Json)) }
        catch { $script:favorites = @() }
    }
    [xml]$xaml = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'TifyPlus.xaml') -Raw -Encoding UTF8
    $reader = [System.Xml.XmlNodeReader]::new($xaml)
    try { $window = [Windows.Markup.XamlReader]::Load($reader) }
    finally { $reader.Dispose() }
    $ui = @{}
    foreach ($id in @('OpenWeb', 'OpenLog', 'SystemStatus', 'StatusMessage', 'ThemeList', 'VariantList', 'Preview',
            'ThemeName', 'ThemeAuthor', 'ThemeDescription', 'ApplyTheme', 'ThemeSource', 'EnableRepair', 'RepairNow',
            'UpdateCli', 'UpdateMarketplace', 'RestoreSpotify', 'Search', 'Category', 'FavoritesOnly', 'Favorite',
            'RefreshCatalog', 'UpdateTheme', 'LargePreview', 'Compatibility', 'BackupSettings', 'OpenBackups', 'CatalogStatus')) {
        $ui[$id] = $window.FindName($id)
    }
    $taskName = 'TifyPlus-SpotifyRepair-' + $identity.User.Value
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $script:process = $null
    $script:launchTime = $null
    $script:updatingCheck = $false
    $script:reportStamp = $null
    $statusFile = Join-Path $base 'status.json'
    $logFile = Join-Path $base 'maintenance.log'
    $controls = @('ApplyTheme', 'RepairNow', 'UpdateCli', 'UpdateMarketplace', 'RestoreSpotify', 'EnableRepair',
        'RefreshCatalog', 'UpdateTheme', 'BackupSettings')
    $lifecycleTimer = [Windows.Threading.DispatcherTimer]::new()
    $lifecycleTimer.Interval = [TimeSpan]::FromMilliseconds(500)

    function Set-Busy([bool]$Busy) {
        foreach ($id in $controls) { $ui[$id].IsEnabled = -not $Busy }
        Set-ThemeActions
    }

    function Set-ThemeActions {
        $theme = $ui.ThemeList.SelectedItem
        $available = $null -ne $theme
        $canApply = $available -and $theme.compatibility -ne 'outdated' -and -not $script:process
        $ui.ApplyTheme.IsEnabled = $canApply
        $ui.UpdateTheme.IsEnabled = $canApply
        $ui.ThemeSource.IsEnabled = $available
        $ui.Favorite.IsEnabled = $available
        $ui.LargePreview.IsEnabled = $null -ne $ui.Preview.Source
    }

    function Update-SystemStatus {
        $context = Get-DesktopContext
        $client = switch (Get-ClientState $context) {
            'Patched' { 'Spicetify uygulanmış' }
            'Stock' { 'Spotify özgün durumda' }
            'Store' { 'Microsoft Store Spotify' }
            'Missing' { 'Spotify kurulumu bulunamadı' }
            default { 'Spotify durumu okunamadı' }
        }
        $spotifyExe = Join-Path $context.Spotify 'Spotify.exe'
        if (Test-Path -LiteralPath $spotifyExe -PathType Leaf) {
            $client = 'Spotify ' + (Get-Item -LiteralPath $spotifyExe).VersionInfo.ProductVersion + ' · ' + $client
        }
        try {
            $cliVersion = Get-CliVersion $context
            $cli = if ($cliVersion) { "Spicetify CLI $cliVersion" } else { 'Spicetify CLI eksik' }
        } catch { $cli = 'Spicetify CLI sürümü okunamadı' }
        $market = if (Test-Path -LiteralPath (Join-Path $context.ConfigRoot 'CustomApps\marketplace\index.js') -PathType Leaf) {
            if (Test-MarketplaceEnabled $context) { 'Marketplace etkin' } else { 'Marketplace kurulu · devre dışı' }
        } else { 'Marketplace eksik' }
        $theme = Get-IniValue $context.Config 'Setting' 'current_theme'
        if (-not $theme) { $theme = 'Varsayılan' }
        $ui.SystemStatus.Text = @($client, $cli, $market, ('Tema · ' + $theme)) -join [Environment]::NewLine
    }

    function Show-LastResult {
        if (-not (Test-Path -LiteralPath $statusFile -PathType Leaf)) { return }
        try {
            $report = Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($report.time -eq $script:reportStamp) { return }
            $script:reportStamp = $report.time
            $ui.StatusMessage.Text = $report.message
            if ($report.success -and $report.action -eq 'RefreshCatalog') {
                $script:selection = Get-ThemeCatalog $base
                Update-ThemeList
            }
            if ($report.success -and $report.action -eq 'Restore' -and (Test-Path -LiteralPath (Join-Path $base 'repair-paused'))) {
                Set-AutomaticRepair $false
                $script:updatingCheck = $true
                $ui.EnableRepair.IsChecked = $false
                $script:updatingCheck = $false
            }
            Update-SystemStatus
        } catch { return }
    }

    function Set-AutomaticRepair([bool]$Enable) {
        if (-not $Enable) {
            if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
                Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
            }
            return
        }
        if ($packageId -notmatch '^[0-9a-f]{16}$') { throw 'Uygulama paketi kimliği okunamadı.' }
        $permanent = Join-Path $base "app-$packageId"
        if (-not (Test-Path -LiteralPath (Join-Path $permanent 'Maintenance.ps1') -PathType Leaf)) {
            $temp = Join-Path $base ([guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $temp -Force | Out-Null
            try {
                Copy-Item -LiteralPath $worker -Destination $temp
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Catalog.ps1') -Destination $temp
                Copy-Item -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'TifyPlus.exe') -Destination $temp
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'theme-catalog') -Destination $temp -Recurse
                Move-Item -LiteralPath $temp -Destination $permanent
            } finally {
                if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
            }
        }
        $action = New-ScheduledTaskAction -Execute (Join-Path $permanent 'TifyPlus.exe') -Argument '--scheduled' -WorkingDirectory $permanent
        $logon = New-ScheduledTaskTrigger -AtLogOn -User $identity.Name
        $repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5)
        $user = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType Interactive -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 25)
        Register-ScheduledTask -TaskName $taskName -Action $action -Trigger @($logon, $repeat) -Principal $user -Settings $settings -Force | Out-Null
        $pauseFile = Join-Path $base 'repair-paused'
        if (Test-Path -LiteralPath $pauseFile) { Remove-Item -LiteralPath $pauseFile -Force }
    }

    function Invoke-UiWork([string]$RequestedAction, [string]$Id = '', [int]$Variant = 0) {
        if ($script:process -and -not $script:process.HasExited) { return }
        $tail = if ($Id -match '^[a-z][a-z0-9-]{0,35}$') {
            " -ThemeId $Id -Variant $Variant -CatalogSerial " + $script:selection.Catalog.serial
        } else { '' }
        $start = [Diagnostics.ProcessStartInfo]::new($powershell)
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $worker + '" -Action ' + $RequestedAction + $tail
        $script:launchTime = [datetime]::UtcNow
        $script:process = [Diagnostics.Process]::Start($start)
        $ui.StatusMessage.Text = 'İşlem sürüyor…'
        Set-Busy $true
    }

    function Show-SelectedPreview {
        $variant = $ui.VariantList.SelectedItem
        $ui.Preview.Source = $null
        if ($variant) {
            try {
                $path = Join-Path $script:selection.Root $variant.image
                $bitmap = [Windows.Media.Imaging.BitmapImage]::new()
                $bitmap.BeginInit()
                $bitmap.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                $bitmap.UriSource = [Uri]::new($path)
                $bitmap.EndInit()
                $ui.Preview.Source = $bitmap
                $ui.Preview.SetValue([Windows.Automation.AutomationProperties]::NameProperty, $variant.scheme + ' ön izlemesi')
            } catch { $ui.StatusMessage.Text = 'Tema ön izlemesi açılamadı.' }
        }
        Set-ThemeActions
    }

    function Update-ThemeList {
        $previous = $ui.ThemeList.SelectedItem.id
        $query = $ui.Search.Text.Trim()
        $group = $ui.Category.SelectedItem.Tag
        $items = @($script:selection.Catalog.themes | Where-Object {
            (-not $group -or $_.group -eq $group) -and
            (-not $ui.FavoritesOnly.IsChecked -or $_.id -in $script:favorites) -and
            ("$($_.name) $($_.author) $($_.variants.scheme -join ' ')".IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -ge 0)
        })
        $ui.ThemeList.ItemsSource = $items
        $ui.CatalogStatus.Text = if ($items.Count) { "$($items.Count) tema" } else { 'Eşleşen tema yok.' }
        $selected = $items | Where-Object id -eq $previous | Select-Object -First 1
        if ($selected) { $ui.ThemeList.SelectedItem = $selected }
        elseif ($items.Count) { $ui.ThemeList.SelectedIndex = 0 }
        Set-ThemeActions
    }

    $ui.ThemeList.Add_SelectionChanged({
        $theme = $ui.ThemeList.SelectedItem
        $ui.ThemeName.Text = $theme.name
        $ui.ThemeDescription.Text = $theme.description.tr
        $ui.ThemeAuthor.Text = $theme.author
        $ui.Compatibility.Text = if (-not $theme) { '' } elseif ($theme.compatibility -eq 'outdated') {
            'Güncel değil · Yalnızca ön izleme'
        } else { 'Tema uyumluluğu doğrulanmadı.' }
        $ui.Favorite.Content = if ($theme.id -in $script:favorites) { 'Favoriden çıkar' } else { 'Favoriye ekle' }
        $ui.VariantList.ItemsSource = $theme.variants
        if ($theme) { $ui.VariantList.SelectedIndex = 0 }
        else { Show-SelectedPreview }
    })
    $ui.VariantList.Add_SelectionChanged({ Show-SelectedPreview })
    $ui.ApplyTheme.Add_Click({
        if ($ui.ThemeList.SelectedItem -and $ui.VariantList.SelectedIndex -ge 0) {
            $answer = [Windows.MessageBox]::Show($window, 'Tema bu Spotify sürümünde görsel olarak doğrulanmadı. Tema uygulansın mı?', 'Temayı uygula', 'YesNo', 'Question')
            if ($answer -eq 'Yes') { Invoke-UiWork 'ApplyTheme' $ui.ThemeList.SelectedItem.id $ui.VariantList.SelectedIndex }
        }
    })
    $ui.UpdateTheme.Add_Click({ Invoke-UiWork 'UpdateTheme' $ui.ThemeList.SelectedItem.id $ui.VariantList.SelectedIndex })
    $ui.RefreshCatalog.Add_Click({ Invoke-UiWork 'RefreshCatalog' })
    $ui.BackupSettings.Add_Click({ Invoke-UiWork 'BackupSettings' })
    $ui.OpenBackups.Add_Click({
        $path = Join-Path $base 'backups'
        if (Test-Path -LiteralPath $path) { Start-Process explorer.exe -ArgumentList ('"' + $path + '"') }
        else { $ui.StatusMessage.Text = 'Henüz ayar yedeği yok.' }
    })
    $ui.Favorite.Add_Click({
        $id = $ui.ThemeList.SelectedItem.id
        if ($id -in $script:favorites) { $script:favorites = @($script:favorites | Where-Object { $_ -ne $id }) }
        else { $script:favorites += $id }
        try {
            [IO.Directory]::CreateDirectory($base) | Out-Null
            Write-JsonFile $script:favorites $favoriteFile
        } catch { $ui.StatusMessage.Text = $_.Exception.Message }
        Update-ThemeList
    })
    $ui.Search.Add_TextChanged({ Update-ThemeList })
    $ui.Category.Add_SelectionChanged({ Update-ThemeList })
    $ui.FavoritesOnly.Add_Checked({ Update-ThemeList })
    $ui.FavoritesOnly.Add_Unchecked({ Update-ThemeList })
    $ui.LargePreview.Add_Click({
        if (-not $ui.Preview.Source) { return }
        $zoom = [Windows.Window]::new()
        $zoom.Owner = $window
        $zoom.WindowStartupLocation = 'CenterOwner'
        $zoom.WindowState = 'Maximized'
        $zoom.Title = $ui.ThemeName.Text + ' · ' + $ui.VariantList.SelectedItem.scheme
        $zoom.Background = $window.Background
        $image = [Windows.Controls.Image]::new()
        $image.Source = $ui.Preview.Source
        $image.Stretch = 'Uniform'
        $zoom.Content = $image
        $zoom.Add_PreviewKeyDown({ if ($_.Key -eq 'Escape') { $this.Close() } })
        [void]$zoom.ShowDialog()
        $ui.LargePreview.Focus() | Out-Null
    })
    $ui.ThemeSource.Add_Click({
        $source = $ui.ThemeList.SelectedItem.source
        if ($source -cmatch '^https://github\.com/spicetify/spicetify-themes/tree/[a-f0-9]{40}/[A-Za-z0-9_-]+$') { Start-Process $source }
    })
    $ui.OpenWeb.Add_Click({ Start-Process 'https://tifyplus.com/themes/?lang=tr' })
    $ui.OpenLog.Add_Click({
        if (Test-Path -LiteralPath $logFile -PathType Leaf) { Start-Process notepad.exe -ArgumentList ('"' + $logFile + '"') }
        else { $ui.StatusMessage.Text = 'Henüz bir işlem kaydı yok.' }
    })
    $ui.RepairNow.Add_Click({ Invoke-UiWork 'Repair' })
    $ui.UpdateCli.Add_Click({ Invoke-UiWork 'UpdateCli' })
    $ui.UpdateMarketplace.Add_Click({ Invoke-UiWork 'Marketplace' })
    $ui.RestoreSpotify.Add_Click({
        $answer = [Windows.MessageBox]::Show($window, 'Spotify özgün görünüme dönecek ve otomatik onarım kapatılacak.', 'Spotify görünümünü sıfırla', 'YesNo', 'Question')
        if ($answer -eq 'Yes') {
            Invoke-UiWork 'Restore'
        }
    })
    $repairChanged = {
        if ($script:updatingCheck) { return }
        $enable = [bool]$ui.EnableRepair.IsChecked
        try {
            Set-AutomaticRepair $enable
            $ui.StatusMessage.Text = if ($enable) { 'Otomatik onarım açıldı.' } else { 'Otomatik onarım kapatıldı.' }
        } catch {
            $ui.StatusMessage.Text = $_.Exception.Message
            $script:updatingCheck = $true
            $ui.EnableRepair.IsChecked = -not $enable
            $script:updatingCheck = $false
        }
    }
    $script:updatingCheck = $true
    $ui.EnableRepair.IsChecked = [bool](Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)
    $script:updatingCheck = $false
    $ui.EnableRepair.Add_Checked($repairChanged)
    $ui.EnableRepair.Add_Unchecked($repairChanged)

    $lifecycleTimer.Add_Tick({
        if ($script:process -and $script:process.HasExited) {
            $result = $script:process.ExitCode
            $script:process.Dispose()
            $script:process = $null
            Set-Busy $false
            if ($result -eq 2) { $ui.StatusMessage.Text = 'Bir onarım zaten çalışıyor. Biraz sonra tekrar deneyin.' }
            elseif ((Test-Path -LiteralPath $statusFile) -and (Get-Item -LiteralPath $statusFile).LastWriteTimeUtc -ge $script:launchTime) { Show-LastResult }
            else { $ui.StatusMessage.Text = 'İşlem sonucu alınamadı. Windows görev geçmişini kontrol edin.' }
        } elseif (-not $script:process) { Show-LastResult }
    })
    $window.Add_Closed({ $lifecycleTimer.Stop() })
    Update-ThemeList
    Update-SystemStatus
    $ui.StatusMessage.Text = 'Uygulamadan önce Spotify masaüstü uygulamasını kapatın.'
    Show-LastResult
    $lifecycleTimer.Start()
    [void]$window.ShowDialog()
} catch {
    [void][Windows.MessageBox]::Show($_.Exception.Message, 'Tify Plus Desktop', 'OK', 'Error')
    exit 1
}
