$ErrorActionPreference = 'Stop'
if (!(Get-Command Get-FileHash -ErrorAction SilentlyContinue)) {
    Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1')
}
$VodkaSHA256 = @(
    '19043E468089703B21F64EFF8963138685CE194F60EF6ED1F82B6B791FE1E037'
    'F2B06D8BCC588EC130666E1B19244B726EBD2D172A4820AAA7F4288450E1C41D'
)

function Assert-Vodka([string] $File) {
    $item = Get-Item -LiteralPath $File
    if ($item.PSIsContainer -or $item.Name -ne 'vodka.exe' -or (Get-FileHash -LiteralPath $item.FullName).Hash -notin $VodkaSHA256) {
        throw 'Ce vodka.exe ne correspond a aucune version qualifiee du port original.'
    }
    return $item.FullName
}

function Assert-Titre([string] $File) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($File))
    try {
        $reader.BaseStream.Position = 0x3c
        $offset = $reader.ReadUInt32()
        if ($offset -gt $reader.BaseStream.Length - 12) { throw 'En-tete PE invalide.' }
        $reader.BaseStream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550) { throw 'Exécutable Xbox invalide.' }
        [void] $reader.ReadUInt32()
        if ($reader.ReadUInt32() -ne 1794606036) { throw 'Version Xbox attendue : 1.0.2.1 (PE 1794606036).' }
    } finally { $reader.Dispose() }
}

function Invoke-Outil([string] $Program, [string[]] $ToolArgs) {
    & $Program @ToolArgs
    if ($LASTEXITCODE -ne 0) { throw "Echec de $([IO.Path]::GetFileName($Program)) ($LASTEXITCODE)." }
}

function Resolve-Premier([string[]] $Fichiers) {
    foreach ($file in $Fichiers) {
        if ($file -and (Test-Path -LiteralPath $file -PathType Leaf)) { return (Resolve-Path -LiteralPath $file).Path }
    }
    throw "Fichier manquant - $($Fichiers[0])"
}

function Lire-PaquetMapping([string] $Dossier) {
    $folder = (Resolve-Path -LiteralPath $Dossier).Path
    $file = Get-Item -LiteralPath (Join-Path $folder 'manifest.json')
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Length -gt 1MB) { throw 'Manifeste de mapping invalide.' }
    $manifest = Get-Content -Raw -Encoding UTF8 -LiteralPath $file.FullName | ConvertFrom-Json
    if ($manifest.schema -ne 1 -or $manifest.gameBuild -ne 'xbox-series-1.0.2.1' -or $manifest.release -notmatch '^mapping-[0-9a-f]{24}$') { throw 'Manifeste de mapping incompatible.' }
    $formats = @{
        'mapping.rmp' = @('MAPLOADER_WORLD 1', 4MB)
        'mapping.rpfmod' = @('RPF9OVL1', 16MB)
        'props.rpfmod' = @('RPF9OVL1', 16MB)
        'props-albedo.png' = @('PNG', 64MB)
    }
    $entries = @{}
    foreach ($entry in $manifest.files) {
        $name = [string]$entry.name
        $formatIsValid = $formats.ContainsKey($name) -and (
            $entry.format -ceq $formats[$name][0] -or ($name -ceq 'mapping.rmp' -and $entry.format -ceq 'MAPLOADER_WORLD 2'))
        if (!$formatIsValid -or $entries.ContainsKey($name) -or
            ($entry.size -isnot [int] -and $entry.size -isnot [long]) -or $entry.size -le 0 -or $entry.size -gt $formats[$name][1] -or
            $entry.sha256 -notmatch '^[0-9a-f]{64}$') { throw "Entree de mapping invalide - $name" }
        $entries[$name] = $entry
    }
    $props = $entries.ContainsKey('props.rpfmod')
    $facades = $entries.ContainsKey('mapping.rpfmod')
    $atlas = $entries.ContainsKey('props-albedo.png')
    if (!$entries.ContainsKey('mapping.rmp') -or ($props -and ($facades -or !$atlas)) -or ($atlas -and !$props -and !$facades)) {
        throw 'Ressources de mapping manquantes ou incompatibles.'
    }
    $archive = if ($facades) { 'mapping.rpfmod' } elseif ($props) { 'props.rpfmod' } else { '' }
    return @{ folder = $folder; manifest = $manifest; entries = $entries; archive = $archive; atlas = $atlas }
}

function Assert-FichierMapping([string] $Path, $Entry) {
    $file = Get-Item -LiteralPath $Path
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Length -ne $Entry.size -or
        (Get-FileHash -LiteralPath $file.FullName).Hash -ne $Entry.sha256) {
        throw "Le fichier ne correspond pas au manifeste du mapping - $($Entry.name)"
    }
}

function Chemins-PaquetPrepare($Paquet, [string] $Entree) {
    $paths = @{ 'mapping.rmp' = (Join-Path $Entree 'mapping.rmp') }
    if ($Paquet.archive) { $paths[$Paquet.archive] = Join-Path $Entree 'kenney.rpfmod' }
    if ($Paquet.atlas) { $paths['props-albedo.png'] = Join-Path $Entree 'fabrication/props-albedo.png' }
    return $paths
}
