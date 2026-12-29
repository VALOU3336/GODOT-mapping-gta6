[CmdletBinding()]
param(
    [string] $PaquetMapping,
    [string] $DossierMapper,
    [string] $DossierJeu = $env:GTA6_GAME_DIR,
    [string] $Vodka,
    [string] $DossierEssai,
    [string] $ArchivePreparee,
    [string] $ProfilSource,
    [string] $PlacementsMapping,
    [Alias('PortInstalle')] [string] $Port,
    [switch] $MappingCourant,
    [switch] $AvecRayTracing,
    [switch] $SansRayTracing,
    [switch] $DemarrageAutomatique,
    [switch] $VerificationSeule
)

$ErrorActionPreference = 'Stop'
if (!$DossierMapper) { $DossierMapper = $env:GTA6_MAPPER_DIR }
if (!$DossierMapper) {
    $ancestor = Get-Item -LiteralPath $PSScriptRoot
    while ($ancestor -and !(Test-Path -LiteralPath (Join-Path $ancestor.FullName 'Kit-Props-Custom-VODKA') -PathType Container)) {
        $ancestor = $ancestor.Parent
    }
    if (!$ancestor) { throw 'Indique le dossier de GTA6 Mapper avec -DossierMapper.' }
    $DossierMapper = $ancestor.FullName
}
$root = (Resolve-Path -LiteralPath $DossierMapper).Path
$kit = Join-Path $root 'Kit-Props-Custom-VODKA'
$prepare = Join-Path $kit 'Preparer.ps1'
$launch = Join-Path $kit 'Lancer.ps1'
if (!(Test-Path -LiteralPath $prepare -PathType Leaf) -or !(Test-Path -LiteralPath $launch -PathType Leaf)) {
    throw 'Indique le dossier de GTA6 Mapper avec -DossierMapper. Le kit VODKA doit etre present dans ce dossier.'
}
. (Join-Path $kit 'Commun.ps1')

$configPath = Join-Path $env:APPDATA 'app.skuza.vodka/launcher-config.json'
if ($env:VODKA_LAUNCHER_CONFIG) { $configPath = $env:VODKA_LAUNCHER_CONFIG }
$launcher = if (Test-Path -LiteralPath $configPath -PathType Leaf) { Get-Content -Raw -Encoding UTF8 -LiteralPath $configPath | ConvertFrom-Json }
if ($Port -and $Vodka) { throw 'Choisis un seul chemin vers VODKA.' }
if ($Port) { $Vodka = $Port }
if (!$Vodka) { $Vodka = $env:GTA6_VODKA_EXE }
if (!$Vodka -and $launcher.paths.larpExe) {
    try { $Vodka = Assert-Vodka $launcher.paths.larpExe } catch { $Vodka = $null }
}
if (!$Vodka) {
    if ($VerificationSeule) { throw 'Indique le chemin du port original avec -Vodka ou GTA6_VODKA_EXE.' }
    $Vodka = (Read-Host "Chemin complet vers ton vodka.exe d’origine").Trim().Trim('"')
}
if (!$Vodka) { throw 'Le chemin vers vodka.exe est requis.' }
$selectedPort = Assert-Vodka $Vodka
$portHash = (Get-FileHash -LiteralPath $selectedPort).Hash
if (!$DossierJeu -and $launcher) { $DossierJeu = $launcher.paths.gameDir }

function Export-LegacyMapping([string] $Placement, [string] $Overlay) {
    $local = Join-Path $root ('build/Mapping-Local/' + [Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($local)
    $mapping = Join-Path $local 'mapping.rmp'
    if ($Placement -and [IO.Path]::GetExtension($Placement) -ne '.txt') {
        [IO.File]::Copy((Resolve-Path -LiteralPath $Placement).Path, $mapping)
    } else {
        $rows = [Collections.Generic.List[string]]::new()
        $rows.Add('MAPLOADER_WORLD 1')
        if ($Placement) {
            $legacy = Get-Item -LiteralPath $Placement
            if ($legacy.PSIsContainer -or ($legacy.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $legacy.Length -gt 4MB) { throw 'Fichier de placements historique invalide.' }
            $line = 0
            foreach ($text in [IO.File]::ReadLines($legacy.FullName)) {
                $line++
                $trimmed = $text.Trim()
                if ($trimmed -and !$trimmed.StartsWith('#')) { $rows.Add("A legacy_$line $trimmed") }
            }
        }
        [IO.File]::WriteAllLines($mapping, $rows, [Text.Encoding]::ASCII)
    }
    $formats = [ordered]@{ 'mapping.rmp' = 'MAPLOADER_WORLD 1' }
    if ($Overlay) {
        [IO.File]::Copy((Resolve-Path -LiteralPath $Overlay).Path, (Join-Path $local 'mapping.rpfmod'))
        $formats['mapping.rpfmod'] = 'RPF9OVL1'
    }
    $entries = foreach ($name in $formats.Keys) {
        $file = Get-Item -LiteralPath (Join-Path $local $name)
        @{ name = $name; format = $formats[$name]; size = $file.Length; sha256 = (Get-FileHash -LiteralPath $file.FullName).Hash }
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $revision = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes(($entries.sha256 -join '/')))).Replace('-', '').Substring(0, 24).ToLowerInvariant() }
    finally { $sha.Dispose() }
    @{ schema = 1; gameBuild = 'xbox-series-1.0.2.1'; files = @($entries); release = "mapping-$revision" } |
        ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $local 'manifest.json') -Encoding UTF8
    return $local
}

$livePlacements = ''
if ($MappingCourant -and !$PaquetMapping -and !$PlacementsMapping) {
    $pointer = Join-Path $root 'exports/current-mapping.txt'
    if (Test-Path -LiteralPath $pointer -PathType Leaf) {
        $name = (Get-Content -LiteralPath $pointer -Raw -Encoding UTF8).Trim()
        if ($name -ne 'placements') {
            if ([IO.Path]::GetFileName($name) -cne $name -or $name -notmatch ' - Export(?: \(\d+\))?$') { throw 'Revision de mapping active invalide.' }
            $PaquetMapping = Join-Path $root "exports/$name"
        }
    }
}
if ($MappingCourant -and (!$PaquetMapping -or (Test-Path -LiteralPath $PaquetMapping -PathType Leaf))) {
    $overlay = $PaquetMapping
    if (!$overlay) {
        $active = Join-Path $root 'mods/MapperFacades/files/mapping.rpfmod'
        if (Test-Path -LiteralPath $active -PathType Leaf) { $overlay = $active }
    }
    if (!$PlacementsMapping) {
        $active = Join-Path $root 'mods/CustomMap/mapping.rmp'
        $legacy = Join-Path $root 'mods/CustomMap/placements.txt'
        if (Test-Path -LiteralPath $active -PathType Leaf) { $PlacementsMapping = $active }
        elseif (Test-Path -LiteralPath $legacy -PathType Leaf) { $PlacementsMapping = $legacy }
    }
    if (!$overlay -and $PlacementsMapping -and [IO.Path]::GetExtension($PlacementsMapping) -ne '.txt') { $livePlacements = $PlacementsMapping }
    $PaquetMapping = Export-LegacyMapping $PlacementsMapping $overlay
} elseif ($PlacementsMapping) {
    throw 'Le dossier exporte contient deja les placements de son mapping.'
}
if (!$PaquetMapping) { $PaquetMapping = $PSScriptRoot }
$bundle = Choisir-StockStreaming (Lire-PaquetMapping $PaquetMapping) $portHash
foreach ($name in $bundle.entries.Keys) { Assert-FichierMapping (Join-Path $bundle.folder $name) $bundle.entries[$name] }
if ($bundle.stream) {
    if ($ArchivePreparee -or $PlacementsMapping) {
        throw 'Le paquet de streaming utilise ses propres placements et les archives du jeu.'
    }
    if (!$DossierJeu) {
        if ($VerificationSeule) { throw 'Indique le dossier Xbox Series 1.0.2.1 avec -DossierJeu.' }
        $DossierJeu = Read-Host 'Dossier de GTA VI Xbox Series 1.0.2.1'
    }
    $game = (Resolve-Path -LiteralPath $DossierJeu).Path.TrimEnd('\')
    if (!$DossierEssai) {
        $DossierEssai = Join-Path $root ("build/Prop-Mapping-Runtime/" + $bundle.manifest.release + "-" + $portHash.Substring(0, 12).ToLowerInvariant())
    }
    $receipt = Join-Path $DossierEssai 'essai.json'
    if (!(Test-Path -LiteralPath $receipt -PathType Leaf)) {
        $DossierEssai = Nouveau-BacStreaming $bundle $game $selectedPort $DossierEssai
    }
    $prepared = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $DossierEssai 'essai.json') | ConvertFrom-Json
    if ($prepared.schema -ne 4 -or $prepared.release -cne $bundle.manifest.release -or
        $prepared.portOriginal -ine $selectedPort -or $prepared.jeu -ine $game) {
        throw 'Ce bac correspond a un autre export, port ou dossier du jeu.'
    }
    $preparedEntries = Lire-EntreesStreaming $prepared.streamFiles
    if ($preparedEntries.Count -ne $bundle.entries.Count) { throw 'Le contenu du bac a change.' }
    foreach ($name in $bundle.entries.Keys) {
        if (!$preparedEntries.ContainsKey($name) -or $preparedEntries[$name].sha256 -ine $bundle.entries[$name].sha256 -or
            $preparedEntries[$name].size -ne $bundle.entries[$name].size) { throw "Ressource de test invalide - $name" }
    }
    $run = @{ DossierEssai = $DossierEssai; VerificationSeule = $VerificationSeule
        AvecRayTracing = ($AvecRayTracing -and !$SansRayTracing); DemarrageAutomatique = $DemarrageAutomatique }
    if ($ProfilSource) { $run.ProfilSource = $ProfilSource }
    $cache = $launcher.paths.cacheDir
    if ($cache -and (Test-Path -LiteralPath $cache -PathType Container)) { $run.CacheVodka = $cache }
    & $launch @run
    return
}


if (!$DossierEssai) {
    $trials = Join-Path $root 'build/Prop-Mapping-Runtime'
    [void][IO.Directory]::CreateDirectory($trials)
    $name = $bundle.manifest.release + '-' + $portHash.Substring(0, 12).ToLowerInvariant()
    if ($DossierJeu -and $bundle.textures.Count) {
        $gamePath = (Resolve-Path -LiteralPath $DossierJeu).Path.TrimEnd('\')
        $identity = @($bundle.manifest.gameBuild, $gamePath.ToLowerInvariant(), $selectedPort.ToLowerInvariant(), $portHash)
        $identity += @($bundle.entries.Keys | Where-Object { $_ -cne 'mapping.rmp' } | Sort-Object | ForEach-Object {
            "$_ $($bundle.entries[$_].sha256.ToLowerInvariant())"
        })
        $hasher = [Security.Cryptography.SHA256]::Create()
        try { $identityHash = [BitConverter]::ToString($hasher.ComputeHash([Text.Encoding]::UTF8.GetBytes(($identity -join "`n")))).Replace('-', '').ToLowerInvariant() }
        finally { $hasher.Dispose() }
        $name = 'ressources-' + $identityHash.Substring(0, 32)
    }
    $DossierEssai = Join-Path $trials $name
}
$receipt = Join-Path $DossierEssai 'essai.json'
if (!(Test-Path -LiteralPath $receipt -PathType Leaf)) {
    if (!$DossierJeu) { $DossierJeu = Read-Host 'Dossier de GTA VI Xbox Series 1.0.2.1' }
    $DossierEssai = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DossierEssai)
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $DossierEssai))
    if (Test-Path -LiteralPath $DossierEssai) { $DossierEssai += '-' + [Guid]::NewGuid().ToString('N') }
    $prep = @{ DossierJeu = $DossierJeu; Vodka = $selectedPort; DossierEssai = $DossierEssai; PaquetMapping = $bundle.folder }
    if ($ArchivePreparee) { $prep.ArchivePreparee = $ArchivePreparee }
    & $prepare @prep
}
$DossierEssai = (Resolve-Path -LiteralPath $DossierEssai).Path
$prepared = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $DossierEssai 'essai.json') | ConvertFrom-Json
if ($prepared.vodka -ne $selectedPort) { throw 'Ce bac a ete prepare avec un autre executable VODKA.' }
if ($DossierJeu -and $prepared.jeu -ne (Resolve-Path -LiteralPath $DossierJeu).Path.TrimEnd('\')) { throw 'Ce bac a ete prepare depuis une autre installation du jeu.' }
$preparedArchive = $prepared.schema -eq 1 -or $prepared.archive -eq $true
$preparedAtlas = $prepared.schema -eq 1 -or $prepared.albedo -eq $true
if ($preparedArchive -ne [bool]$bundle.archive -or $preparedAtlas -ne $bundle.atlas) { throw 'Ce bac ne correspond pas aux ressources du mapping.' }
$expectedStores = @($bundle.textures.Values | ForEach-Object { $_.store } | Select-Object -Unique)
$preparedStores = @()
if ($prepared.textureStores) { $preparedStores = @($prepared.textureStores.PSObject.Properties.Name) }
if ($expectedStores.Count -ne $preparedStores.Count -or @($expectedStores | Where-Object { $_ -notin $preparedStores }).Count -ne 0) {
    throw 'Ce bac ne correspond pas aux dépendances de textures du mapping.'
}
$preparedFiles = Chemins-PaquetPrepare $bundle $DossierEssai
foreach ($name in $preparedFiles.Keys | Where-Object { $_ -cne 'mapping.rmp' }) {
    Assert-FichierMapping $preparedFiles[$name] $bundle.entries[$name]
}
$mappingEntry = $bundle.entries['mapping.rmp']
$mappingSource = $preparedFiles['mapping.rmp']
$revision = ''
if ($bundle.textures.Count -and $mappingEntry.sha256 -ne $prepared.hashes.mapping) {
    $mappingSource = Join-Path $bundle.folder 'mapping.rmp'
    if (!$VerificationSeule) {
        $gameRoot = $prepared.jeu.TrimEnd('\')
        if ($DossierEssai.Equals($gameRoot, 'OrdinalIgnoreCase') -or $DossierEssai.StartsWith($gameRoot + '\', 'OrdinalIgnoreCase')) {
            throw 'Le dossier du test doit être en dehors du dossier du jeu.'
        }
        $ancestor = Get-Item -LiteralPath $DossierEssai
        while ($ancestor) {
            if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Les révisions doivent être conservées hors des liens et jonctions.' }
            $ancestor = $ancestor.Parent
        }
        $revision = $mappingEntry.sha256.ToLowerInvariant()
        $revisions = Join-Path $DossierEssai 'revisions-placements'
        [void][IO.Directory]::CreateDirectory($revisions)
        if ((Get-Item -LiteralPath $revisions).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Dossier des révisions de placements invalide.'
        }
        $snapshot = Join-Path $revisions "$revision.rmp"
        if (!(Test-Path -LiteralPath $snapshot)) {
            $pending = Join-Path $revisions ([Guid]::NewGuid().ToString('N') + '.pending')
            try {
                [IO.File]::Copy($mappingSource, $pending)
                Assert-FichierMapping $pending $mappingEntry
                try { [IO.File]::Move($pending, $snapshot) }
                catch [IO.IOException] { if (!(Test-Path -LiteralPath $snapshot -PathType Leaf)) { throw } }
            } finally { [IO.File]::Delete($pending) }
        }
        $mappingSource = $snapshot
    }
}
Assert-FichierMapping $mappingSource $mappingEntry
if ($bundle.textures.Count) {
    Invoke-Outil (Resolve-OutilRpf) @('verify-prop-bindings', (Join-Path $prepared.jeu 'levels.rpf'),
        (Join-Path $prepared.jeu 'game_scarlett_master.exe'), $preparedFiles[$bundle.archive], $mappingSource)
}
$run = @{ DossierEssai = $DossierEssai; VerificationSeule = $VerificationSeule; AvecRayTracing = ($AvecRayTracing -and !$SansRayTracing); ChargeurDuKit = $true }
if ($DemarrageAutomatique) { $run.DemarrageAutomatique = $true }
if ($revision) { $run.EmpreinteRevisionPlacements = $revision }
if ($ProfilSource) { $run.ProfilSource = $ProfilSource }
if ($livePlacements) { $run.PlacementsEnDirect = $livePlacements }
$cache = $launcher.paths.cacheDir
if ($cache -and (Test-Path -LiteralPath $cache -PathType Container)) { $run.CacheVodka = $cache }
& $launch @run
