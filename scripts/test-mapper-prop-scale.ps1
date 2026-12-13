param(
    [Parameter(Mandatory)] [string] $DossierJeu,
    [Parameter(Mandatory)] [string] $Travail,
    [switch] $PreparationSeulement,
    [switch] $RapportMapper
)

$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$trial = Join-Path $workspace 'build/Kenney-Scale-Test'
$jobs = (Resolve-Path -LiteralPath (Join-Path $trial 'jobs')).Path
$work = (Resolve-Path -LiteralPath $Travail).Path
if ((Split-Path -Parent $work) -ne $jobs) { throw 'Dossier de travail extérieur au bac Kenney.' }
if ($RapportMapper) {
    $log = Join-Path $work 'preparation.log'
    try {
        & $PSCommandPath -DossierJeu $DossierJeu -Travail $work -PreparationSeulement:$PreparationSeulement *> $log
        $result = @{ ok = $true }
    } catch {
        $_ | Out-String | Add-Content -LiteralPath $log -Encoding Unicode
        $result = @{ error = $_.Exception.Message }
    }
    $temp = Join-Path $work 'result.tmp'
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $result -Compress), [Text.UTF8Encoding]::new($false))
    [IO.File]::Move($temp, (Join-Path $work 'result.json'))
    return
}

$culture = [Globalization.CultureInfo]::InvariantCulture
$settings = Get-Content -Raw -LiteralPath (Join-Path $work 'placement.json') | ConvertFrom-Json
function Read-Metric($Value, [double] $Minimum, [double] $Maximum) {
    if ($null -eq $Value -or $Value -is [string] -or $Value -is [bool]) { throw 'Valeur de placement invalide.' }
    $number = [double] $Value
    if ([double]::IsNaN($number) -or $number -lt $Minimum -or $number -gt $Maximum) { throw 'Valeur de placement hors limites.' }
    return $number.ToString('0.000000', $culture)
}
$scale = Read-Metric $settings.scale 0.25 4
if ($settings.position.Count -ne 3) { throw 'Position XYZ requise.' }
$position = @($settings.position | ForEach-Object { Read-Metric $_ -20000 20000 }) -join ' '
$heading = Read-Metric $settings.heading 0 360
$placement = Join-Path $work 'mapping.rmp'
@('MAPLOADER_WORLD 1', "A kenney_scale 7093332492623251408 $position $heading 0 prop_barrier_windsock_01a") | Set-Content -LiteralPath $placement -Encoding ascii

$game = (Resolve-Path -LiteralPath $DossierJeu).Path
$resources = Join-Path $workspace 'build/Kenney-Story-Test/v2/resources'
$sourceRpf = Join-Path $game 'levels.rpf'
$gameExe = Join-Path $game 'game_scarlett_master.exe'
$copy = Join-Path $resources 'levels.rpf'
$native = Join-Path $workspace 'tools/facade-native/target/debug/facade-native.exe'
$openrage = Join-Path $workspace 'tools/facade-native/target/debug/openrage-cli-facade.exe'
$asset = Join-Path $workspace 'gta6mapper/data/kenney-box.glb'
if (!(Test-Path -LiteralPath $asset -PathType Leaf)) { $asset = Join-Path $workspace 'diagnostics/custom-props/kenney-box.glb' }
$seed = Join-Path $workspace 'diagnostics/prop-bench/kenney-gallery-fixed.rpfmod'
$current = Join-Path $trial 'current.rpfmod'
$pending = Join-Path $trial 'pending.rpfmod'
$port = Join-Path $workspace 'vodka.exe'
foreach ($required in @($sourceRpf, $gameExe, $copy, $native, $openrage, $asset, $port)) {
    if (!(Test-Path -LiteralPath $required -PathType Leaf)) { throw "Fichier requis introuvable - $required" }
}
$copyInfo = Get-Item -LiteralPath $copy
if ($copyInfo.Attributes -band [IO.FileAttributes]::ReparsePoint -or $copyInfo.LinkType) { throw 'Le bac doit avoir sa propre copie RPF9.' }

function Invoke-Converter([string] $Program, [string[]] $Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "La commande $([IO.Path]::GetFileName($Program)) a échoué ($LASTEXITCODE)." }
}
function Test-Overlay([string] $Addon) {
    if (!(Test-Path -LiteralPath $Addon -PathType Leaf)) { return $false }
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $native verify-materialized-overlay $sourceRpf $Addon $copy 2>&1 | Out-Null
        return $LASTEXITCODE -eq 0
    } finally { $ErrorActionPreference = $previousPreference }
}
function Publish-Overlay {
    if (Test-Path -LiteralPath $current) { [IO.File]::Replace($pending, $current, (Join-Path $trial 'previous.rpfmod')) }
    else { [IO.File]::Move($pending, $current) }
}

$lock = [IO.File]::Open((Join-Path $trial 'scale.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
    $running = Get-Process -Name 'vodka','vodka-archive-mod','vodka-tequesta','vodka-tequesta-compact' -ErrorAction SilentlyContinue |
        Where-Object { !$_.HasExited }
    if ($running) {
        throw 'Ferme la session VODKA avant de préparer cet essai.'
    }
    if (Test-Overlay $pending) { Publish-Overlay }
    $before = if (Test-Overlay $current) { $current } elseif (Test-Overlay $seed) { $seed } else { throw 'Le contenu de la copie RPF9 ne correspond à aucun paquet Kenney connu.' }

    Invoke-Converter 'node' @((Join-Path $PSScriptRoot 'prepare-kenney-lods.mjs'), $asset, $work, $scale, '--original-uv')
    $previous = Join-Path $work 'donor.zdr'
    Invoke-Converter $native @('extract-kenney-box-donor', $sourceRpf, $gameExe, $previous)
    foreach ($lod in 0..2) {
        $name = if ($lod -eq 0) { 'box-near.glb' } else { 'box-distant.glb' }
        $next = Join-Path $work "lod$lod.zdr"
        Invoke-Converter $openrage @('model', 'replace', $previous, '--geometry', "$lod/0/0", '--from', (Join-Path $work $name), '--out', $next, '--fill-missing')
        $previous = $next
    }
    $addon = Join-Path $work 'kenney-scale.rpfmod'
    Invoke-Converter $native @('export-kenney-box-trial', $sourceRpf, $gameExe, $previous, $addon, $scale)
    [IO.File]::Copy($addon, $pending, $true)
    Invoke-Converter $native @('refresh-materialized-overlay', $sourceRpf, $gameExe, $before, $pending, $copy)
    Publish-Overlay
    if (!$PreparationSeulement) {
        & (Join-Path $PSScriptRoot 'start-tequesta-addon.ps1') -Mapping -SansRayTracing -MemoireReduite -QualiteCapture `
            -DossierJeuEssai $resources -DossierProfilEssai (Join-Path $trial 'profile') -PortInstalle $port `
            -PlacementsMapping $placement -Journal (Join-Path $work 'vodka')
    }
} finally { $lock.Dispose() }
