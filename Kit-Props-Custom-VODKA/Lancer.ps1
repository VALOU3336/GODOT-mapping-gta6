[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $DossierEssai,
    [string] $ProfilSource,
    [string] $CacheVodka,
    [string] $PlacementsEnDirect,
    [switch] $AvecRayTracing,
    [switch] $VerificationSeule
)

. (Join-Path $PSScriptRoot 'Commun.ps1')
$trial = (Resolve-Path -LiteralPath $DossierEssai).Path
$config = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $trial 'essai.json') | ConvertFrom-Json
if ($config.schema -notin @(1, 2)) { throw 'Bac incomplet ou incompatible. Relance Preparer.ps1 dans un nouveau dossier.' }
$port = Assert-Vodka $config.vodka
if ($config.schema -eq 2 -and (Get-FileHash -LiteralPath $port).Hash -ne $config.vodkaSha256) { throw 'Le port de ce bac a change.' }
$withArchive = $config.schema -eq 1 -or $config.archive -eq $true
$withTexture = $config.schema -eq 1 -or $config.albedo -eq $true
if ($withTexture -and !$withArchive) { throw 'Bac de mapping incoherent.' }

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
if ($config.schema -eq 2) { $checks.mapping = $mapping }
foreach ($key in $checks.Keys) {
    if ((Get-FileHash -LiteralPath $checks[$key]).Hash -ne $config.hashes.$key) { throw "Fichier de test modifie - $key" }
}
Assert-Titre $title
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
if (!(Test-Path -LiteralPath $mapping -PathType Leaf)) { throw 'Le fichier de placement manque.' }
if ($VerificationSeule) { Write-Output "Fichiers, archive et executable verifies : $trial"; return }

$running = Get-Process -Name 'vodka' -ErrorAction SilentlyContinue | Where-Object { !$_.HasExited }
if ($running) { throw 'Ferme le jeu avant de lancer cet essai.' }
[void][IO.Directory]::CreateDirectory((Join-Path $plugins 'CustomMap'))

if ($ProfilSource) {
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
$before = @{}
foreach ($key in $envValues.Keys) { $before[$key] = [Environment]::GetEnvironmentVariable($key, 'Process') }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmssfff'
try {
    foreach ($key in $envValues.Keys) { [Environment]::SetEnvironmentVariable($key, $envValues[$key], 'Process') }
    Start-Process -FilePath $port -WorkingDirectory $trial -WindowStyle Hidden -PassThru `
        -ArgumentList @('run', ('"' + $title + '"'), '--execute', '--console', 'series-s') `
        -RedirectStandardOutput (Join-Path $trial "vodka-$stamp.log") -RedirectStandardError (Join-Path $trial "vodka-$stamp-errors.log") |
        Select-Object Name, Id
} finally {
    foreach ($key in $before.Keys) { [Environment]::SetEnvironmentVariable($key, $before[$key], 'Process') }
}
