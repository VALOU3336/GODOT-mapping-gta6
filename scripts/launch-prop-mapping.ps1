[CmdletBinding()]
param(
    [string] $PaquetMapping,
    [string] $DossierMapper,
    [string] $DossierJeu = $env:GTA6_GAME_DIR,
    [string] $Vodka,
    [string] $DossierEssai,
    [string] $ArchivePreparee,
    [string] $ProfilSource,
    [switch] $VerificationSeule
)

$ErrorActionPreference = 'Stop'
if (!$PaquetMapping) { $PaquetMapping = $PSScriptRoot }
if (!$DossierMapper) { $DossierMapper = Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$root = (Resolve-Path -LiteralPath $DossierMapper).Path
$kit = Join-Path $root 'Kit-Props-Custom-VODKA'
$prepare = Join-Path $kit 'Preparer.ps1'
$launch = Join-Path $kit 'Lancer.ps1'
if (!(Test-Path -LiteralPath $prepare -PathType Leaf) -or !(Test-Path -LiteralPath $launch -PathType Leaf)) {
    throw 'Indique le dossier de GTA6 Mapper avec -DossierMapper. Le kit VODKA doit etre present dans ce dossier.'
}
$bundle = (Resolve-Path -LiteralPath $PaquetMapping).Path
$manifest = Get-Content -Raw -LiteralPath (Join-Path $bundle 'manifest.json') | ConvertFrom-Json
if ($manifest.schema -ne 1 -or $manifest.gameBuild -ne 'xbox-series-1.0.2.1' -or $manifest.release -notmatch '^mapping-[0-9a-f]{24}$') {
    throw 'Manifeste de mapping invalide.'
}
if (!$Vodka) { $Vodka = Join-Path $root 'vodka.exe' }
if (!$DossierEssai) {
    $trials = Join-Path $root 'build/Prop-Mapping-Runtime'
    [void][IO.Directory]::CreateDirectory($trials)
    $DossierEssai = Join-Path $trials $manifest.release
}
$receipt = Join-Path $DossierEssai 'essai.json'
if (!(Test-Path -LiteralPath $receipt -PathType Leaf)) {
    if (!$DossierJeu) { $DossierJeu = Read-Host 'Dossier de GTA VI Xbox Series 1.0.2.1' }
    if (Test-Path -LiteralPath $DossierEssai) { $DossierEssai += '-' + (Get-Date -Format 'yyyyMMddHHmmssfff') }
    $prep = @{ DossierJeu = $DossierJeu; Vodka = $Vodka; DossierEssai = $DossierEssai; PaquetMapping = $bundle }
    if ($ArchivePreparee) { $prep.ArchivePreparee = $ArchivePreparee }
    & $prepare @prep
}
$preparedFiles = @{
    'mapping.rmp' = 'mapping.rmp'
    'props.rpfmod' = 'kenney.rpfmod'
    'props-albedo.png' = 'fabrication/props-albedo.png'
}
foreach ($name in $preparedFiles.Keys) {
    $entry = @($manifest.files | Where-Object name -eq $name)
    if ($entry.Count -ne 1 -or $entry[0].sha256 -notmatch '^[0-9a-f]{64}$') { throw "Manifeste incomplet - $name" }
    $file = Get-Item -LiteralPath (Join-Path $DossierEssai $preparedFiles[$name])
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Length -ne $entry[0].size -or $file.Length -gt 64MB -or
        (Get-FileHash -LiteralPath $file.FullName).Hash -ne $entry[0].sha256) {
        throw "Le fichier prepare ne correspond pas au mapping - $name"
    }
}
$run = @{ DossierEssai = $DossierEssai; VerificationSeule = $VerificationSeule }
if ($ProfilSource) { $run.ProfilSource = $ProfilSource }
$config = Join-Path $env:APPDATA 'app.skuza.vodka/launcher-config.json'
if (Test-Path -LiteralPath $config -PathType Leaf) {
    $cache = (Get-Content -Raw -LiteralPath $config | ConvertFrom-Json).paths.cacheDir
    if ($cache -and (Test-Path -LiteralPath $cache -PathType Container)) { $run.CacheVodka = $cache }
}
& $launch @run
