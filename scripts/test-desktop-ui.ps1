param(
    [string]$Package = (Join-Path $PSScriptRoot '..\dist\downloads\TifyPlus-Desktop.zip'),
    [string]$Screenshot,
    [switch]$TestScheduler
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$fixture = Join-Path $env:TEMP ('TifyPlus-ui-test-' + [guid]::NewGuid().ToString('N'))
$config = Join-Path $fixture 'spicetify'
$appData = Join-Path $fixture 'local'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$taskName = 'TifyPlus-SpotifyRepair-' + $identity.User.Value
$ownedTask = $false
$process = $null

function Wait-Value([scriptblock]$Check, [string]$Label) {
    for ($attempt = 0; $attempt -lt 35; $attempt++) {
        $value = & $Check
        if ($value) { return $value }
        Start-Sleep -Milliseconds 200
    }
    throw "Timed out: $Label"
}

function Control([string]$Name) {
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty, $Name)
    $element = $window.FindFirst([Windows.Automation.TreeScope]::Descendants, $condition)
    if (-not $element) { throw "Missing control: $Name" }
    $element
}

function Invoke-Control([string]$Name) {
    (Control $Name).GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}

try {
    Expand-Archive -LiteralPath $Package -DestinationPath $fixture
    New-Item -ItemType Directory -Force -Path $config, $appData | Out-Null
    Set-Content -LiteralPath (Join-Path $config 'config-xpui.ini') -Value '[Setting]', 'current_theme = Flow'
    $launcher = Join-Path $fixture 'TifyPlus-Desktop\TifyPlus.exe'
    $start = [Diagnostics.ProcessStartInfo]::new($launcher)
    $start.Arguments = '--studio'
    $start.UseShellExecute = $false
    $start.EnvironmentVariables['LOCALAPPDATA'] = $appData
    $start.EnvironmentVariables['SPICETIFY_CONFIG'] = $config
    $start.EnvironmentVariables['SPICETIFY_STATE'] = $config
    $process = [Diagnostics.Process]::Start($start)
    $handle = Wait-Value {
        $process.Refresh()
        if ($process.HasExited) { throw "Tify Plus exited with code $($process.ExitCode)." }
        if ($process.MainWindowHandle -ne [IntPtr]::Zero) { $process.MainWindowHandle }
    } 'native window'
    $window = [Windows.Automation.AutomationElement]::FromHandle($handle)
    $search = (Control Search).GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
    $workers = Get-CimInstance Win32_Process -Filter "ParentProcessId = $($process.Id)" | Where-Object Name -eq 'powershell.exe'
    if ($workers) { throw 'PowerShell started with the user interface.' }
    'PASS: native window opens without starting PowerShell'

    if ($Screenshot) {
        Add-Type -AssemblyName System.Drawing
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class StudioCapture {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
}
'@
        $rect = $window.Current.BoundingRectangle
        $bitmap = [Drawing.Bitmap]::new([int]$rect.Width, [int]$rect.Height)
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $context = $graphics.GetHdc()
        try {
            if (-not [StudioCapture]::PrintWindow($handle, $context, 2)) { throw 'Unable to capture the studio window' }
        } finally {
            $graphics.ReleaseHdc($context)
            $graphics.Dispose()
        }
        $bitmap.Save($Screenshot, [Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose()
    }

    $search.SetValue('Dreary')
    Wait-Value { (Control ThemeName).Current.Name -eq 'Dreary' } 'search result' | Out-Null
    if ((Control ApplyTheme).Current.IsEnabled) { throw 'Outdated theme can be applied.' }
    $search.SetValue('Flow')
    Wait-Value { (Control ThemeName).Current.Name -eq 'Flow' } 'Flow search result' | Out-Null
    $oceanName = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, 'Ocean')
    $ocean = $window.FindFirst([Windows.Automation.TreeScope]::Descendants, $oceanName)
    $ocean.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Wait-Value { (Control Preview).Current.Name -like '*Ocean*' } 'color variant' | Out-Null
    Invoke-Control Favorite
    $favoriteFile = Join-Path $appData 'TifyPlus\favorites.json'
    Wait-Value { (Test-Path -LiteralPath $favoriteFile) -and ((Get-Content -LiteralPath $favoriteFile -Raw | ConvertFrom-Json) -contains 'flow') } 'favorite saved' | Out-Null
    Invoke-Control Favorites
    Wait-Value { (Control PageTitle).Current.Name -eq 'Favoriler' } 'favorites page' | Out-Null
    $previewTitle = (Control Preview).Current.Name -replace ' ön izlemesi$', ''
    Invoke-Control LargePreview
    $preview = Wait-Value {
        $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $previewTitle)
        $kind = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Window)
        [Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Descendants, [Windows.Automation.AndCondition]::new($condition, $kind))
    } 'preview dialog'
    $preview.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
    'PASS: search, color variants, compatibility, favorites, and large preview'

    Invoke-Control SystemNav
    try { Wait-Value { (Control RepairState).Current.Name } 'system panel' | Out-Null }
    catch { throw "System status was unavailable. $((Control Status).Current.Name)" }
    Invoke-Control BackupSettings
    Wait-Value { Get-ChildItem -LiteralPath (Join-Path $appData 'TifyPlus\backups') -Directory -ErrorAction SilentlyContinue } 'settings backup' | Out-Null
    'PASS: system panel and background settings backup'

    if ($TestScheduler -and -not (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)) {
        $ownedTask = $true
        Invoke-Control EnableRepair
        $task = Wait-Value { Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue } 'task registered'
        if ($task.Actions.Arguments -ne '--scheduled' -or $task.Triggers[1].Repetition.Interval -ne 'PT5M') {
            throw 'Unexpected task configuration'
        }
        Wait-Value { (Control EnableRepair).Current.IsEnabled } 'task toggle ready' | Out-Null
        Invoke-Control EnableRepair
        Wait-Value { -not (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) } 'task removed' | Out-Null
        'PASS: limited interactive repair task registration and removal'
    }
} finally {
    if ($ownedTask -and (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)) {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
    }
    if ($process -and -not $process.HasExited) {
        [void]$process.CloseMainWindow()
        [void]$process.WaitForExit(2500)
    }
    if ((-not $process -or $process.HasExited) -and (Test-Path -LiteralPath $fixture) -and
        (Get-Item -LiteralPath $fixture).FullName -eq $fixture) {
        [IO.Directory]::Delete($fixture, $true)
    }
}
