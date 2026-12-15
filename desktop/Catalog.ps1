function Read-ThemeCatalog([string]$Path) {
    $catalog = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($catalog.schema -ne 1 -or $catalog.serial -notmatch '^[1-9][0-9]{0,8}$' -or
        @($catalog.themes).Count -notin (1..50)) {
        throw 'Tema kataloğu biçimi desteklenmiyor.'
    }
    $catalog
}

function Get-ThemeCatalog([string]$Base) {
    $bundled = Join-Path $PSScriptRoot 'theme-catalog'
    $catalog = Read-ThemeCatalog (Join-Path $bundled 'catalog.json')
    $cached = Join-Path $Base 'catalog-cache'
    $path = Join-Path $cached 'catalog.json'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        try {
            $copy = Read-ThemeCatalog $path
            if ([int]$copy.serial -gt [int]$catalog.serial) {
                return [pscustomobject]@{ Root = $cached; Catalog = $copy }
            }
        } catch { Write-Verbose 'Cached catalog is unavailable.' }
    }
    [pscustomobject]@{ Root = $bundled; Catalog = $catalog }
}

function Expand-ThemeCatalog([string]$Zip, [string]$Destination) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Directory]::CreateDirectory($Destination) | Out-Null
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $entries = @{}
        [long]$total = 0
        foreach ($entry in $archive.Entries) {
            if ($entry.FullName -cnotmatch '^(catalog\.json|[a-z][a-z0-9-]{0,35}/(user\.css|color\.ini|LICENSE\.txt|[a-z0-9_-]+\.(jpg|png)))$' -or
                $entries.ContainsKey($entry.FullName) -or $entry.Length -gt 8MB) {
                throw 'Tema kataloğunda beklenmeyen arşiv girdisi var.'
            }
            $total += $entry.Length
            $entries.Add($entry.FullName, $entry)
        }
        if (-not $entries.ContainsKey('catalog.json') -or $entries['catalog.json'].Length -gt 512KB -or $total -gt 48MB) {
            throw 'Tema kataloğunun arşiv boyutu veya içeriği geçersiz.'
        }
        $manifest = Join-Path $Destination 'catalog.json'
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entries['catalog.json'], $manifest)
        $catalog = Read-ThemeCatalog $manifest
        $seen = @{}
        foreach ($theme in $catalog.themes) {
            $id = [string]$theme.id
            if ($id -cnotmatch '^[a-z][a-z0-9-]{0,35}$' -or $seen.ContainsKey($id) -or
                $theme.source -cnotmatch '^https://github\.com/(spicetify/spicetify-themes|byspacex/tifyplus)/tree/[a-f0-9]{40}/[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*$' -or
                ($theme.collection -and $theme.collection -notin @('marketplace', 'community', 'tifyplus')) -or
                $theme.compatibility -notin @('unverified', 'outdated') -or @($theme.variants).Count -notin (1..25)) {
                throw 'Tema kaynağı veya kimliği geçersiz.'
            }
            $seen.Add($id, $true)
            $names = @('user.css', 'color.ini', 'LICENSE.txt')
            foreach ($variant in $theme.variants) {
                if ($variant.image -cnotmatch ('^' + $id + '/([a-z0-9_-]+\.(jpg|png))$') -or
                    $variant.scheme -notmatch '^[A-Za-z0-9][A-Za-z0-9 -]{0,60}$') { throw 'Tema renk seçeneği geçersiz.' }
                $names += ($variant.image -split '/')[1]
            }
            $folder = Join-Path $Destination $id
            [IO.Directory]::CreateDirectory($folder) | Out-Null
            foreach ($name in ($names | Select-Object -Unique)) {
                $entry = $entries["$id/$name"]
                if (-not $entry) { throw "Tema dosyası eksik: $id/$name" }
                $file = Join-Path $folder $name
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $file)
                Assert-ThemeFile $theme $name $file
            }
        }
        $catalog
    } finally { $archive.Dispose() }
}

function Assert-ThemeFile($Theme, [string]$Name, [string]$Path) {
    $expected = $Theme.files.PSObject.Properties[$Name].Value
    if ($expected -notmatch '^[a-f0-9]{64}$' -or (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $expected) {
        throw "Tema dosyası doğrulanamadı: $($Theme.id)/$Name"
    }
}

function Update-ThemeCatalog([string]$Base) {
    $current = Get-ThemeCatalog $Base
    $zip = Join-Path $script:Temp 'catalog.zip'
    $extracted = Join-Path $script:Temp 'catalog-next'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://tifyplus.com/downloads/theme-catalog.zip' -MaximumRedirection 0 -TimeoutSec 50 -OutFile $zip
    if ((Get-Item -LiteralPath $zip).Length -gt 48MB) { throw 'Tema kataloğu indirme boyutu geçersiz.' }
    $catalog = Expand-ThemeCatalog $zip $extracted
    if ([int]$catalog.serial -le [int]$current.Catalog.serial) { return $false }
    Set-Replacement $extracted (Join-Path $Base 'catalog-cache') 'catalog-previous'
    $true
}
