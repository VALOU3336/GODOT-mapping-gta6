[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $DossierEssai,
    [string] $ProfilSource,
    [string] $CacheVodka,
    [string] $PlacementsEnDirect,
    [string] $EmpreinteRevisionPlacements,
    [switch] $ChargeurDuKit,
    [switch] $DemarrageAutomatique,
    [switch] $AvecRayTracing,
    [switch] $VerificationSeule
)

. (Join-Path $PSScriptRoot 'Commun.ps1')
$trial = (Resolve-Path -LiteralPath $DossierEssai).Path
$config = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $trial 'essai.json') | ConvertFrom-Json
if ($config.schema -notin @(1, 2, 3, 4)) { throw 'Bac incomplet ou incompatible. Relance Preparer.ps1 dans un nouveau dossier.' }
$withStreaming = $config.schema -eq 4
$port = Assert-Vodka $config.vodka -ExportHistorique:(!$withStreaming)
if ($config.schema -ge 2 -and (Get-FileHash -LiteralPath $port).Hash -ne $config.vodkaSha256) { throw 'Le port de ce bac a change.' }
if ($withStreaming -and ($ChargeurDuKit -or $PlacementsEnDirect -or $EmpreinteRevisionPlacements)) {
    throw 'Le paquet de streaming utilise son chargeur et ses placements verifies.'
}
$withArchive = $config.schema -eq 1 -or $config.archive -eq $true
$withTexture = $config.schema -eq 1 -or $config.albedo -eq $true
if ($withTexture -and !$withArchive) { throw 'Bac de mapping incoherent.' }
if (($config.schema -eq 3 -and !$config.textureStores) -or
    ($config.textureStores -and (!$withArchive -or $withTexture -or $config.schema -ne 3))) { throw 'Bac de textures incoherent.' }

$resources = if ($withArchive) { Join-Path $trial 'resources' } else { (Resolve-Path -LiteralPath $config.jeu).Path }
$plugins = Join-Path $trial 'modules'
$profile = Join-Path $trial 'profil'
$texture = Join-Path $resources 'data/ttdb/maps/ttdb_maps_1_7.ttpf'
$title = Join-Path $resources 'game_scarlett_master.exe'
$addon = Join-Path $trial 'kenney.rpfmod'
$mapping = Join-Path $trial 'mapping.rmp'
$originalRpf = Join-Path $config.jeu 'levels.rpf'
$checks = @{
    hook = Join-Path $plugins 'ViceHook.dll'; loader = Join-Path $plugins 'MapLoader.asi'
}
if ($withArchive) { $checks.addon = $addon }
if ($withTexture) { $checks.texture = $texture }
if ($config.schema -ge 2) { $checks.mapping = $mapping }
foreach ($key in $checks.Keys) {
    if ((Get-FileHash -LiteralPath $checks[$key]).Hash -ne $config.hashes.$key) { throw "Fichier de test modifie - $key" }
}
if ($config.textureStores) {
    $stores = @($config.textureStores.PSObject.Properties)
    if ($stores.Count -lt 1 -or $stores.Count -gt 5) { throw 'Nombre de magasins préparés invalide.' }
    foreach ($store in $stores) {
        if ($store.Name -cnotmatch '^(?:maps/ttdb_maps_1_7|props/ttdb_props_[0-3]_3)\.ttpf\z' -or
            $store.Value -notmatch '^[0-9A-Fa-f]{64}\z') { throw 'Empreinte de magasin invalide.' }
        $file = Get-Item -LiteralPath (Join-Path $resources ('data/ttdb/' + $store.Name))
        if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            (Get-FileHash -LiteralPath $file.FullName).Hash -ne $store.Value) { throw "Magasin de textures modifié - $($store.Name)" }
    }
}
Assert-Titre $title
if ($withStreaming) { Verifier-RuntimeStreaming $config $trial }
if ($withArchive) {
    $native = Resolve-Premier @($config.native)
    Invoke-Outil $native @('verify-materialized-overlay', $originalRpf, $addon, (Join-Path $resources 'levels.rpf'))
    Invoke-Outil $native @('verify-rpf-tables', $originalRpf, (Join-Path $resources 'levels.rpf'), $title)
}
if ($PlacementsEnDirect) {
    if ($withArchive) { throw 'Le rechargement direct est reserve aux placements sans ressources natives.' }
    $live = Get-Item -LiteralPath $PlacementsEnDirect
    if ($live.PSIsContainer -or ($live.Attributes -band [IO.FileAttributes]::ReparsePoint) -or (Get-FileHash -LiteralPath $live.FullName).Hash -ne $config.hashes.mapping) {
        throw 'Les placements actifs ont change pendant la preparation. Relance le mapping.'
    }
    $mapping = $live.FullName
}
if ($EmpreinteRevisionPlacements) {
    if (!$config.textureStores -or $PlacementsEnDirect -or $EmpreinteRevisionPlacements -cnotmatch '^[0-9a-f]{64}\z') {
        throw 'Empreinte de révision de placements invalide.'
    }
    $revisions = Get-Item -LiteralPath (Join-Path $trial 'revisions-placements')
    if (!$revisions.PSIsContainer -or ($revisions.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Dossier des révisions de placements invalide.'
    }
    $file = Get-Item -LiteralPath (Join-Path $revisions.FullName "$EmpreinteRevisionPlacements.rmp")
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Length -le 0 -or $file.Length -gt 4MB -or
        (Get-FileHash -LiteralPath $file.FullName).Hash -ne $EmpreinteRevisionPlacements) {
        throw 'Le fichier de révision ne correspond pas à son empreinte.'
    }
    Invoke-Outil $native @('verify-prop-bindings', $originalRpf, $title, $addon, $file.FullName)
    $mapping = $file.FullName
}
if (!(Test-Path -LiteralPath $mapping -PathType Leaf)) { throw 'Le fichier de placement manque.' }

if ($ChargeurDuKit -and (Get-Content -LiteralPath $mapping -TotalCount 1) -ceq 'MAPLOADER_WORLD 3') {
    $currentLoader = Resolve-ChargeurV3
    $currentHash = (Get-FileHash -LiteralPath $currentLoader).Hash
    if ($currentHash -cne $config.hashes.loader) {
        $folder = 'modules-' + $currentHash.Substring(0, 12) + '-' + $config.hashes.hook.Substring(0, 12)
        $currentPlugins = Join-Path $trial $folder
        if (!(Test-Path -LiteralPath $currentPlugins) -and !$VerificationSeule) {
            $stage = Join-Path $trial ('modules-preparation-' + [Guid]::NewGuid().ToString('N'))
            [void][IO.Directory]::CreateDirectory($stage)
            try {
                [IO.File]::Copy($checks.hook, (Join-Path $stage 'ViceHook.dll'))
                [IO.File]::Copy($currentLoader, (Join-Path $stage 'MapLoader.asi'))
                try { [IO.Directory]::Move($stage, $currentPlugins) }
                catch [IO.IOException] { if (!(Test-Path -LiteralPath $currentPlugins -PathType Container)) { throw } }
            } finally {
                if (Test-Path -LiteralPath $stage -PathType Container) {
                    [IO.File]::Delete((Join-Path $stage 'ViceHook.dll'))
                    [IO.File]::Delete((Join-Path $stage 'MapLoader.asi'))
                    [IO.Directory]::Delete($stage)
                }
            }
        }
        if (Test-Path -LiteralPath $currentPlugins) {
            $item = Get-Item -LiteralPath $currentPlugins
            if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Le dossier du chargeur est invalide.'
            }
            foreach ($entry in @{ 'ViceHook.dll' = $config.hashes.hook; 'MapLoader.asi' = $currentHash }.GetEnumerator()) {
                $file = Get-Item -LiteralPath (Join-Path $currentPlugins $entry.Key)
                if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    (Get-FileHash -LiteralPath $file.FullName).Hash -cne $entry.Value) {
                    throw "Module de jeu modifié - $($entry.Key)"
                }
            }
            $plugins = $currentPlugins
        }
    }
}
if ($withStreaming -and (Test-Vodka091 $config.vodkaSha256)) {
    Sync-Vodka091 $trial $config
    Start-Vodka091 $trial $config -SaveSource $ProfilSource -CheckOnly:$VerificationSeule
    return
}
if ($VerificationSeule) { Write-Output "Fichiers, archive et executable verifies : $trial"; return }

$journalMapping = Join-Path $plugins 'CustomMap/MapLoader.log'
if ($DemarrageAutomatique) {
    $ffmpeg = Get-Command ffmpeg.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (!$ffmpeg) { throw 'Le demarrage automatique requiert FFmpeg avec le filtre gfxcapture.' }
    $filters = & $ffmpeg.Source -hide_banner -filters
    if ($LASTEXITCODE -ne 0 -or !($filters -match '\bgfxcapture\b')) { throw 'Ce FFmpeg ne fournit pas le filtre gfxcapture.' }
    $confirm = Join-Path $PSScriptRoot 'Confirmer-Profil.ps1'
    if (!(Test-Path -LiteralPath $confirm -PathType Leaf)) { throw 'Le module de confirmation de profil manque dans le kit.' }
    $prefixeJournal = if (Test-Path -LiteralPath $journalMapping -PathType Leaf) { (Get-Item -LiteralPath $journalMapping).Length } else { 0 }
}
$running = Get-Process -Name 'vodka' -ErrorAction SilentlyContinue | Where-Object { !$_.HasExited }
if ($running) { throw 'Ferme le jeu avant de lancer cet essai.' }
[void][IO.Directory]::CreateDirectory((Join-Path $plugins 'CustomMap'))

if ($withStreaming) {
    if ($ProfilSource) {
        Copier-SauvegardesStreaming $ProfilSource $profile
    } else {
        $launcherConfig = Join-Path $env:APPDATA 'app.skuza.vodka/launcher-config.json'
        if (Test-Path -LiteralPath $launcherConfig -PathType Leaf) {
            $launcher = Get-Content -Raw -Encoding UTF8 -LiteralPath $launcherConfig | ConvertFrom-Json
            $dataDir = [string]$launcher.paths.dataDir
            $gameDir = [string]$launcher.paths.gameDir
            if ($dataDir -and $gameDir -and (Test-Path -LiteralPath $dataDir -PathType Container) -and
                (Test-Path -LiteralPath $gameDir -PathType Container) -and
                (Resolve-Path -LiteralPath $gameDir).Path.TrimEnd([IO.Path]::DirectorySeparatorChar) -ieq $resources.TrimEnd([IO.Path]::DirectorySeparatorChar)) {
                Copier-SauvegardesStreaming $dataDir $profile -Automatique
            }
        }
    }
} elseif ($ProfilSource) {
    $from = Join-Path (Resolve-Path -LiteralPath $ProfilSource).Path '7952987A/saves'
    $storage = Join-Path $profile '7952987A'
    $into = Join-Path $storage 'saves'
    if (!(Test-Path -LiteralPath $from -PathType Container)) { throw 'Sauvegardes introuvables dans le profil fourni.' }
    if (Test-Path -LiteralPath $into) { throw 'Ce profil de test contient deja des sauvegardes. Retire -ProfilSource pour le rejouer.' }
    [void][IO.Directory]::CreateDirectory($storage)
    Copy-Item -LiteralPath $from -Destination $into -Recurse
}

$envValues = @{
    LARP_GAME_DIR = $resources; LARP_DATA_DIR = $profile; LARP_MODS_DIR = $plugins
    MAPPER_PLACEMENTS = $mapping; LARP_LEVELS_RPF_OVERRIDE = $null; LARP_LEVELS_RPF_PATCH = $null
    LARP_NO_MODS = $null; LARP_RT = if ($AvecRayTracing) { 'hardware' } else { 'off' }; LARP_FRAME_GENERATION = 'off'
    LARP_PRELOAD_NO_DEPTH = 'off'; LARP_PIPELINE_WORKERS = '2'; LARP_IN_WORLD_PIPELINE_WORKERS = '1'
    LARP_DSTORAGE_WORKERS = '2'; LARP_LOG = 'info'; NO_COLOR = '1'
}
if ($CacheVodka) { $envValues.LARP_CACHE_DIR = (Resolve-Path -LiteralPath $CacheVodka).Path }
if ($withStreaming) {
    $shaderPath = Join-Path (Split-Path -Parent $config.portOriginal) 'shader-replace'
    Assert-DossierStreaming $shaderPath
    $envValues.LARP_SHADER_REPLACE = $shaderPath
}

$before = @{}
foreach ($key in $envValues.Keys) { $before[$key] = [Environment]::GetEnvironmentVariable($key, 'Process') }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmssfff'
try {
    foreach ($key in $envValues.Keys) { [Environment]::SetEnvironmentVariable($key, $envValues[$key], 'Process') }
    $process = Start-Process -FilePath $port -WorkingDirectory $trial -WindowStyle Hidden -PassThru `
        -ArgumentList @('run', ('"' + $title + '"'), '--execute', '--console', 'series-s') `
        -RedirectStandardOutput (Join-Path $trial "vodka-$stamp.log") -RedirectStandardError (Join-Path $trial "vodka-$stamp-errors.log")
} finally {
    foreach ($key in $before.Keys) { [Environment]::SetEnvironmentVariable($key, $before[$key], 'Process') }
}
if ($DemarrageAutomatique) {
    $windowsPowerShell = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $parametres = @('-NoProfile', '-File', $confirm, '-PortId', $process.Id, '-Port', $port, '-Ffmpeg', $ffmpeg.Source,
        '-Journal', (Join-Path $trial "demarrage-$stamp.log"), '-JournalMapping', $journalMapping, '-PositionJournalMapping', $prefixeJournal)
    & $windowsPowerShell @parametres
    if ($LASTEXITCODE -ne 0) { throw "Le demarrage automatique a echoue. Journal demarrage-$stamp.log dans $trial" }
}
$process | Select-Object Name, Id
