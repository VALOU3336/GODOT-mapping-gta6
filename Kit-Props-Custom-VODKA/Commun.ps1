$ErrorActionPreference = 'Stop'
if (!(Get-Command Get-FileHash -ErrorAction SilentlyContinue)) {
    Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1')
}
$VodkaHistoriqueSHA256 = @(
    '19043E468089703B21F64EFF8963138685CE194F60EF6ED1F82B6B791FE1E037'
    'F2B06D8BCC588EC130666E1B19244B726EBD2D172A4820AAA7F4288450E1C41D'
)

function Assert-Vodka([string] $File, [switch] $ExportHistorique) {
    $item = Get-Item -LiteralPath $File
    if ($item.PSIsContainer -or $item.Name -ne 'vodka.exe') {
        throw 'Sélectionne le fichier vodka.exe de ton installation originale.'
    }
    $empreinte = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
    if ($empreinte -in $VodkaHistoriqueSHA256) { return $item.FullName }
    if ($VersionsPortStreaming.Contains($empreinte)) {
        if ($ExportHistorique) {
            throw ('VODKA {0} est qualifié pour les exports avec un dossier stream/. Réexporte le mapping avec le profil de streaming.' -f $VersionsPortStreaming[$empreinte].version)
        }
        return $item.FullName
    }
    throw "Empreinte de VODKA inconnue pour ce kit ($empreinte). Les ports sont qualifiés par version."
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

function Resolve-OutilRpf {
    $parent = Split-Path -Parent $PSScriptRoot
    Resolve-Premier @((Join-Path $parent 'tools/facade-native/target/release/facade-native.exe'), (Join-Path $PSScriptRoot 'bin/facade-native.exe'))
}

function Resolve-ChargeurV3 {
    $parent = Split-Path -Parent $PSScriptRoot
    Resolve-Premier @((Join-Path $parent 'build/maploader/MapLoader-v3.asi'), (Join-Path $PSScriptRoot 'bin/MapLoader-v3.asi'))
}

. (Join-Path $PSScriptRoot "Streaming.ps1")

function Lire-PaquetMapping([string] $Dossier) {
    $folder = (Resolve-Path -LiteralPath $Dossier).Path
    $file = Get-Item -LiteralPath (Join-Path $folder 'manifest.json')
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Length -gt 1MB) { throw 'Manifeste de mapping invalide.' }
    $manifest = Get-Content -Raw -Encoding UTF8 -LiteralPath $file.FullName | ConvertFrom-Json
    if ($manifest.schema -notin @(1, 2) -or $manifest.gameBuild -cne 'xbox-series-1.0.2.1' -or
        $manifest.release -cnotmatch '^mapping-[0-9a-f]{24}\z') { throw 'Manifeste de mapping incompatible.' }
    if ($manifest.schema -eq 2) { return Lire-PaquetStreaming $folder $manifest }
    $formats = @{
        'mapping.rmp' = @('MAPLOADER_WORLD 1', 4MB)
        'mapping.rpfmod' = @('RPF9OVL1', 16MB)
        'props.rpfmod' = @('RPF9OVL1', 16MB)
        'props-albedo.png' = @('PNG', 64MB)
    }
    $textures = @{}
    $bindingModels = @{}
    if ($manifest.PSObject.Properties.Name -contains 'textures') {
        $declared = @($manifest.textures)
        if ($declared.Count -lt 1 -or $declared.Count -gt 128) { throw 'Nombre de liaisons de textures invalide.' }
        $native = Resolve-OutilRpf
        $catalogueOutput = @(& $native 'prop-resource-profiles')
        if ($LASTEXITCODE -ne 0 -or $catalogueOutput.Count -lt 2) { throw 'Le kit doit disposer des profils de ressources multi-textures.' }
        $catalogue = $catalogueOutput | ConvertFrom-Csv -Delimiter "`t"
        foreach ($texture in $declared) {
            if ($texture.key -cnotmatch '^[0-9a-f]{16}\z' -or $texture.file -cne ('diffuse-' + $texture.key + '.png') -or
                $texture.model -isnot [string] -or $texture.model -notmatch '^[0-9]{1,20}\z' -or
                $texture.store -cnotmatch '^(?:maps/ttdb_maps_1_7|props/ttdb_props_[0-3]_3)\.ttpf\z' -or
                $textures.ContainsKey($texture.file) -or $bindingModels.ContainsKey($texture.model)) {
                throw 'Liaison de texture indépendante invalide.'
            }
            $profile = @($catalogue | Where-Object { $_.key -ceq $texture.model -and $_.texture -ceq $texture.key -and $_.store -ceq $texture.store })
            if ($profile.Count -ne 1) { throw 'Le modèle et sa texture ne correspondent à aucun profil du kit.' }
            $formats[$texture.file] = @('PNG', 64MB)
            $textures[$texture.file] = $texture
            $bindingModels[$texture.model] = $profile[0].name
        }
    }
    $entries = @{}
    foreach ($entry in $manifest.files) {
        $name = [string]$entry.name
        $formatIsValid = $formats.ContainsKey($name) -and (
            $entry.format -ceq $formats[$name][0] -or ($name -ceq 'mapping.rmp' -and $entry.format -cin @('MAPLOADER_WORLD 2', 'MAPLOADER_WORLD 3')))
        if (!$formatIsValid -or $entries.ContainsKey($name) -or
            ($entry.size -isnot [int] -and $entry.size -isnot [long]) -or $entry.size -le 0 -or $entry.size -gt $formats[$name][1] -or
            $entry.sha256 -notmatch '^[0-9a-f]{64}$') { throw "Entree de mapping invalide - $name" }
        $entries[$name] = $entry
    }
    $props = $entries.ContainsKey('props.rpfmod')
    $facades = $entries.ContainsKey('mapping.rpfmod')
    $atlas = $entries.ContainsKey('props-albedo.png')
    $independent = $textures.Count -gt 0
    if (!$entries.ContainsKey('mapping.rmp') -or ($props -and ($facades -or (!$atlas -and !$independent))) -or
        (($atlas -or $independent) -and !$props -and !$facades) -or ($atlas -and $independent)) {
        throw 'Ressources de mapping manquantes ou incompatibles.'
    }
    $archive = if ($facades) { 'mapping.rpfmod' } elseif ($props) { 'props.rpfmod' } else { '' }
    if ($independent) {
        foreach ($name in $textures.Keys) {
            if (!$entries.ContainsKey($name)) { throw "Image diffuse manquante - $name" }
        }
        $mapping = Join-Path $folder 'mapping.rmp'
        Assert-FichierMapping $mapping $entries['mapping.rmp']
        $placed = @{}
        $lines = @(Get-Content -LiteralPath $mapping -Encoding UTF8)
        if ($lines.Count -lt 2 -or $lines[0] -cne $entries['mapping.rmp'].format -or $lines[0] -notin @('MAPLOADER_WORLD 2','MAPLOADER_WORLD 3')) {
            throw 'Le format des placements ne permet pas de lier leurs textures.'
        }
        foreach ($line in $lines) {
            $parts = $line.Trim() -split '\s+'
            if ($parts[0] -cne 'P') { continue }
            if ($parts.Count -ne 12 -or !$bindingModels.ContainsKey($parts[2]) -or $bindingModels[$parts[2]] -cne $parts[8]) {
                throw 'Un prop placé ne correspond pas à une liaison de texture.'
            }
            $placed[$parts[2]] = $true
        }
        if ($placed.Count -ne $bindingModels.Count) { throw 'Une texture ne correspond à aucun prop placé.' }
    }
    return @{ folder = $folder; manifest = $manifest; entries = $entries; archive = $archive; atlas = $atlas; textures = $textures; optional = (Lire-StockFacultatif $manifest) }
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
    foreach ($name in $Paquet.textures.Keys) { $paths[$name] = Join-Path $Entree ('fabrication/' + $name) }
    return $paths
}
