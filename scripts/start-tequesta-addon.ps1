param(
    [switch] $SansMod,
    [switch] $Ds17,
    [switch] $Mapping,
    [switch] $SuburbsSouth,
    [switch] $ProfilHabituel,
    [switch] $SansRayTracing,
    [switch] $MemoireReduite,
    [switch] $QualiteCapture,
    [string] $DossierProfilEssai,
    [string] $DossierJeuEssai,
    [string] $PortInstalle,
    [string] $PaquetMapping,
    [string] $PlacementsMapping,
    [string] $Journal
)

$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$trial = Join-Path $workspace 'build\Tequesta-Test'
$game = $env:GTA6_GAME_DIR
$engine = Join-Path $workspace 'vodka-tequesta-compact.exe'
$configPath = Join-Path $env:APPDATA 'app.skuza.vodka\launcher-config.json'
$config = Get-Content -Raw -LiteralPath $configPath | ConvertFrom-Json
if (([int]$SansMod.IsPresent + [int]$Ds17.IsPresent + [int]$Mapping.IsPresent + [int]$SuburbsSouth.IsPresent) -gt 1) { throw 'Choisis un seul mode de lancement.' }
if ($PaquetMapping -and (-not $Mapping -or -not (Test-Path -LiteralPath $PaquetMapping -PathType Leaf))) {
    throw 'Le paquet alternatif doit exister et être lancé en mode Mapping.'
}
if ($PlacementsMapping -and (-not $Mapping -or -not (Test-Path -LiteralPath $PlacementsMapping -PathType Leaf))) {
    throw 'Le fichier de placements alternatif doit exister et être lancé en mode Mapping.'
}
if ($DossierProfilEssai -and ($ProfilHabituel -or -not (Test-Path -LiteralPath $DossierProfilEssai -PathType Container))) {
    throw "Sélectionne un dossier de profil existant sans l’option ProfilHabituel."
}
if ($DossierJeuEssai) {
    if (-not $Mapping -or $PaquetMapping -or -not $DossierProfilEssai -or -not (Test-Path -LiteralPath $DossierJeuEssai -PathType Container)) {
        throw "Le lancement de ressources préparées exige le mode Mapping, un dossier de jeu et un profil de test."
    }
    $game = (Resolve-Path -LiteralPath $DossierJeuEssai).Path
}
if ($PortInstalle) {
    if ([IO.Path]::GetExtension($PortInstalle) -ne '.exe' -or -not (Test-Path -LiteralPath $PortInstalle -PathType Leaf)) {
        throw "Le chemin du port doit désigner un exécutable existant."
    }
    $engine = (Resolve-Path -LiteralPath $PortInstalle).Path
}

$engineNames = @('vodka', 'vodka-archive-mod', 'vodka-tequesta', 'vodka-tequesta-compact', [IO.Path]::GetFileNameWithoutExtension($engine))
$memoryWait = [System.Diagnostics.Stopwatch]::StartNew()
while ($true) {
    $sessions = @(Get-Process -Name $engineNames -ErrorAction SilentlyContinue)
    if ($sessions | Where-Object { -not $_.HasExited }) {
        throw 'Ferme la partie VODKA en cours avant de lancer cet essai.'
    }

    # Windows can still charge the allocation of an exited VODKA session.
    # Use its observed allocation to estimate what another start could need.
    $retainedBytes = ($sessions | Measure-Object -Property PrivateMemorySize64 -Maximum).Maximum
    if (-not $retainedBytes) { break }
    $estimatedStartupBytes = 0.9 * $retainedBytes
    if ($MemoireReduite) { $estimatedStartupBytes = [Math]::Min($estimatedStartupBytes, 15GB) }
    $memory = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
    if (-not $memory -or ($memory.CommitLimit - $memory.CommittedBytes) -ge $estimatedStartupBytes) { break }

    if ($memoryWait.Elapsed.TotalSeconds -ge 60) {
        throw 'Une ancienne session VODKA retient encore de la mémoire. Attends que Windows la libère avant de relancer le jeu.'
    }
    if ($memoryWait.Elapsed.TotalSeconds -lt 3) {
        Write-Host 'Attente de la libération de la mémoire par Windows…'
    }
    Start-Sleep -Seconds 3
}

if ([string]::IsNullOrWhiteSpace($game)) { throw 'Renseigne GTA6_GAME_DIR ou selectionne une copie de ressources avec -DossierJeuEssai.' }
$exe = Join-Path $game 'game_scarlett_master.exe'
foreach ($file in @($engine, $exe, (Join-Path $game 'levels.rpf'))) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Fichier introuvable : $file" }
}

Remove-Item Env:\LARP_LEVELS_RPF_OVERRIDE,Env:\LARP_LEVELS_RPF_PATCH -ErrorAction SilentlyContinue
if (-not $SansMod -and -not $DossierJeuEssai) {
    $relativeAddon = if ($Mapping) { 'mods\MapperFacades\files\mapping.rpfmod' }
        elseif ($Ds17) { 'mods\DS17Facade\files\ds17.rpfmod' }
        elseif ($SuburbsSouth) { 'diagnostics\facade-house-from-project.rpfmod' }
        else { 'mods\TequestaFacade\files\tequesta.rpfmod' }
    $addon = if ($PaquetMapping) { $PaquetMapping } else { Join-Path $workspace $relativeAddon }
    if (-not $Mapping -or (Test-Path -LiteralPath $addon -PathType Leaf)) {
        $env:LARP_LEVELS_RPF_PATCH = (Resolve-Path -LiteralPath $addon).Path
    }
}
$env:LARP_GAME_DIR = $game
$env:LARP_DATA_DIR = Join-Path $trial 'profile'
if ($DossierProfilEssai) {
    $env:LARP_DATA_DIR = (Resolve-Path -LiteralPath $DossierProfilEssai).Path
}
if ($ProfilHabituel) {
    $legacy = Get-Content -LiteralPath (Join-Path $trial 'vodka-launcher-config-before-Tequesta.json') -Raw | ConvertFrom-Json
    $env:LARP_DATA_DIR = $legacy.paths.dataDir
}
$env:LARP_CACHE_DIR = $config.paths.cacheDir
$env:LARP_MNK_BINDINGS = Join-Path $workspace 'bindings.ini'
$env:LARP_DLSS_PATH = Join-Path $workspace 'dlss'
$env:LARP_STREAMLINE_DIR = Join-Path $workspace 'streamline'
$env:LARP_MFG_UNLOCKER = Join-Path $workspace 'mfg\MFGUnlocker.dll'
$env:LARP_FSR_PATH = Join-Path $workspace 'fsr'
$env:LARP_XESS_PATH = Join-Path $workspace 'xess'
$env:LARP_SHADER_REPLACE = if ($config.paths.shaderReplace) { $config.paths.shaderReplace } else { Join-Path $workspace 'shader-replace' }
$env:LARP_RT = if ($SansRayTracing) { 'off' } else { 'hardware' }
$env:LARP_UPSCALER = 'dlss'
$env:LARP_UPSCALER_SCALE = if ($QualiteCapture) { '1.0' } else { '0.77' }
$env:LARP_FRAME_GENERATOR = 'dlss'
$env:LARP_FRAME_GENERATION = if ($QualiteCapture) { 'off' } else { '2x' }
$env:LARP_SUBRENDER_WORKERS = [string] $config.launch.subrenderWorkers
$env:LARP_LAZY_PIPELINES = [string] [int] [bool] $config.launch.lazyPipelines
if ($MemoireReduite) {
    $env:LARP_PRELOAD_NO_DEPTH = 'off'
    $env:LARP_PIPELINE_WORKERS = '2'
    $env:LARP_IN_WORLD_PIPELINE_WORKERS = '1'
    $env:LARP_DSTORAGE_WORKERS = '2'
}
$env:LARP_PERF_OVERLAY = [string] [int] [bool] $config.launch.perfOverlay
if (-not $config.launch.asyncCompute) { $env:LARP_ASYNC_COMPUTE = '0' }
if (-not $config.launch.allowTearing) { $env:LARP_NO_TEARING = '1' }
if ($config.launch.vsync) { $env:LARP_VSYNC = '1' }
if ($config.launch.resolution -and $config.launch.resolution -ne 'default') { $env:LARP_RESOLUTION = $config.launch.resolution }
Remove-Item Env:\LARP_NO_MODS -ErrorAction SilentlyContinue
Remove-Item Env:\MAPPER_PLACEMENTS -ErrorAction SilentlyContinue
if ($PlacementsMapping) { $env:MAPPER_PLACEMENTS = (Resolve-Path -LiteralPath $PlacementsMapping).Path }

$arguments = @('run', ('"' + $exe + '"'), '--execute', '--console', 'series-s')
if ($config.launch.skipIntro) { $arguments += @('--', '-skipToIIS') }
$options = @{
    FilePath = $engine
    ArgumentList = $arguments
    WorkingDirectory = $workspace
    WindowStyle = 'Hidden'
    PassThru = $true
}
if ($Journal) {
    $env:LARP_LOG = 'info'
    $env:NO_COLOR = '1'
    $options.RedirectStandardOutput = "$Journal.log"
    $options.RedirectStandardError = "$Journal-errors.log"
}
Start-Process @options | Select-Object Name, Id
