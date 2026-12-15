$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$framework = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319'
if (-not (Test-Path -LiteralPath $framework)) { $framework = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319' }
$dotnet = (Get-Command dotnet -CommandType Application | Select-Object -First 1).Source
$sdk = (& $dotnet --version | Select-Object -First 1).Trim()
$csc = Join-Path (Split-Path -Parent $dotnet) "sdk\$sdk\Roslyn\bincore\csc.dll"
$icon = Join-Path ([IO.Path]::GetTempPath()) ('tify-' + [guid]::NewGuid().ToString('N') + '.ico')
$png = [IO.File]::ReadAllBytes((Join-Path $root 'public\brand\tify-plus-mark-192.png'))
$file = [IO.File]::Create($icon)
try {
    $writer = [IO.BinaryWriter]::new($file)
    $writer.Write([uint16]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]1)
    $writer.Write([byte[]]@(192, 192, 0, 0))
    $writer.Write([uint16]1)
    $writer.Write([uint16]32)
    $writer.Write([uint32]$png.Length)
    $writer.Write([uint32]22)
    $writer.Write($png)
    $writer.Flush()
} finally { $file.Dispose() }

try {
    $desktop = Join-Path $root 'desktop'
    $arguments = @(
        $csc, '/nologo', '/noconfig', '/nostdlib+', '/target:winexe', '/platform:anycpu', '/optimize+', '/deterministic+'
        "/win32icon:$icon", "/out:$(Join-Path $desktop 'TifyPlus.exe')"
        "/pathmap:$root=."
    )
    $arguments += @('mscorlib.dll', 'System.dll', 'System.Core.dll', 'System.Xaml.dll', 'System.Xml.dll',
        'System.Web.Extensions.dll', 'Microsoft.CSharp.dll', 'WPF\WindowsBase.dll', 'WPF\PresentationCore.dll',
        'WPF\PresentationFramework.dll', 'WPF\UIAutomationTypes.dll') | ForEach-Object { "/reference:$(Join-Path $framework $_)" }
    $arguments += @('TifyPlusLauncher.cs', 'StudioWindow.cs', 'DesktopServices.cs', 'SpotifyBridge.cs', 'SetupWindow.cs') | ForEach-Object { Join-Path $desktop $_ }
    & $dotnet @arguments
    if ($LASTEXITCODE -ne 0) { throw 'Windows launcher compilation failed.' }
} finally { Remove-Item -LiteralPath $icon -Force }
