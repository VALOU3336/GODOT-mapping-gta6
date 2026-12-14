[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $DossierJeu,
    [Parameter(Mandatory)] [string] $Vodka,
    [Parameter(Mandatory)] [string] $DossierEssai,
    [ValidateRange(25, 400)] [int] $Taille = 200,
    [string] $Projet,
    [switch] $Galerie,
    [string] $PaquetMapping,
    [string] $ArchivePreparee,
    [switch] $VerificationSeule
)

. (Join-Path $PSScriptRoot 'Commun.ps1')
$game = (Resolve-Path -LiteralPath $DossierJeu).Path.TrimEnd('\')
$port = Assert-Vodka $Vodka
$title = Join-Path $game 'game_scarlett_master.exe'
$rpf = Join-Path $game 'levels.rpf'
$relativeTtp = 'data/ttdb/maps/ttdb_maps_1_7.ttpf'
$texture = Join-Path $game $relativeTtp
foreach ($file in @($title, $rpf, $texture)) { if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Fichier manquant - $file" } }
Assert-Titre $title

$repo = Split-Path -Parent $PSScriptRoot
$native = Resolve-Premier @((Join-Path $PSScriptRoot 'bin/facade-native.exe'), (Join-Path $repo 'tools/facade-native/target/release/facade-native.exe'))
$openrage = Resolve-Premier @((Join-Path $PSScriptRoot 'bin/openrage-cli-facade.exe'), (Join-Path $repo 'tools/facade-native/target/release/openrage-cli-facade.exe'))
if ($PaquetMapping -and ($Galerie -or $Projet -or $PSBoundParameters.ContainsKey('Taille'))) { throw 'Le paquet contient déjà le maillage et les placements du projet.' }
if ($Galerie -and ($Projet -or $PSBoundParameters.ContainsKey('Taille'))) { throw 'La galerie utilise les dimensions du pack Kenney. Utilise -Projet ou -Taille pour la caisse seule.' }

$position = @(-1127.4, -1730.56, 3.129)
$heading = 0.0
$scale = $Taille / 100.0
if ($Projet) {
    if ($PSBoundParameters.ContainsKey('Taille')) { throw 'Choisis -Taille ou -Projet.' }
    $document = Get-Content -Raw -LiteralPath $Projet | ConvertFrom-Json
    $props = @($document.objects | Where-Object { $_.model -eq 'kenney_box' -and $_.enabled -ne $false })
    if ($props.Count -ne 1 -or $props[0].visual_basis -or $props[0].pos.Count -ne 3) { throw 'Le projet doit avoir une caisse Kenney active sans inclinaison.' }
    $prop = $props[0]
    $position = $prop.pos
    $heading = $prop.rot
    $scale = if ($null -eq $prop.size_factor) { 1.0 } else { $prop.size_factor }
}
$invariant = [Globalization.CultureInfo]::InvariantCulture
function Format-Mesure($Value, [double] $Min, [double] $Max) {
    if ($null -eq $Value -or $Value -is [string] -or $Value -is [bool]) { throw 'Valeur de placement invalide.' }
    $valueNumber = [double]$Value
    if ([double]::IsNaN($valueNumber) -or $valueNumber -lt $Min -or $valueNumber -gt $Max) { throw 'Valeur de placement hors limites.' }
    return $valueNumber.ToString('0.000000', $invariant)
}
$factor = Format-Mesure $scale 0.25 4
$xyz = @($position | ForEach-Object { Format-Mesure $_ -20000 20000 }) -join ' '
$cap = Format-Mesure $heading 0 360

$out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DossierEssai)
if (Test-Path -LiteralPath $out) { throw 'Choisis un dossier de sortie encore inexistant.' }
$ancestor = Get-Item -LiteralPath (Split-Path -Parent $out)
while ($ancestor) {
    if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Le dossier du test doit etre en dehors des liens et jonctions.' }
    $ancestor = $ancestor.Parent
}
if ($out.Equals($game, 'OrdinalIgnoreCase') -or $out.StartsWith($game.TrimEnd('\') + '\', 'OrdinalIgnoreCase')) {
    throw 'Le dossier du test doit être en dehors du dossier du jeu.'
}
$build = Join-Path $out 'fabrication'
[void][IO.Directory]::CreateDirectory($build)
$addon = Join-Path $out 'kenney.rpfmod'
$placement = Join-Path $out 'mapping.rmp'
if ($PaquetMapping) {
    $bundle = (Resolve-Path -LiteralPath $PaquetMapping).Path
    $manifest = Get-Content -Raw -LiteralPath (Join-Path $bundle 'manifest.json') | ConvertFrom-Json
    if ($manifest.schema -ne 1 -or $manifest.gameBuild -ne 'xbox-series-1.0.2.1') { throw 'Paquet de mapping incompatible.' }
    $atlas = 'props-albedo.png'
    $targets = @{ 'mapping.rmp' = $placement; 'props.rpfmod' = $addon; 'props-albedo.png' = (Join-Path $build $atlas) }
    foreach ($name in $targets.Keys) {
        $entry = @($manifest.files | Where-Object name -eq $name)
        if ($entry.Count -ne 1 -or $entry[0].sha256 -notmatch '^[0-9a-f]{64}$') { throw "Manifest incomplet - $name" }
        $entryFile = Get-Item -LiteralPath (Join-Path $bundle $name)
        if ($entryFile.PSIsContainer -or ($entryFile.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $entryFile.Length -ne $entry[0].size -or $entryFile.Length -gt 64MB) {
            throw "Fichier invalide - $name"
        }
        [IO.File]::Copy($entryFile.FullName, $targets[$name], $false)
        if ((Get-FileHash -LiteralPath $targets[$name]).Hash -ne $entry[0].sha256) { throw "Empreinte invalide - $name" }
    }
} else {
$node = (Get-Command node.exe -ErrorAction Stop).Source
$asset = Resolve-Premier @((Join-Path $PSScriptRoot 'kenney-box.glb'), (Join-Path $repo 'gta6mapper/data/kenney-box.glb'))
@('MAPLOADER_WORLD 1', "A kenney_kit 7093332492623251408 $xyz $cap 0 prop_barrier_windsock_01a") | Set-Content -LiteralPath $placement -Encoding ascii
$exportArgs = @()
if ($Galerie) {
    $prepare = Resolve-Premier @((Join-Path $PSScriptRoot 'prepare-kenney-bench.mjs'), (Join-Path $repo 'scripts/prepare-kenney-bench.mjs'))
    $bucket = Resolve-Premier @((Join-Path $PSScriptRoot 'bucket.glb'))
    $signpost = Resolve-Premier @((Join-Path $PSScriptRoot 'signpost.glb'))
    Invoke-Outil $node @($prepare, $asset, $bucket, $signpost, $build)
    $nearModel = 'near.glb'
    $distantModel = 'distant.glb'
    $atlas = 'palette.png'
    $exportCommand = 'export-kenney-bench-trial'
} else {
    $prepare = Resolve-Premier @((Join-Path $PSScriptRoot 'prepare-kenney-lods.mjs'), (Join-Path $repo 'scripts/prepare-kenney-lods.mjs'))
    Invoke-Outil $node @($prepare, $asset, $build, $factor, '--original-uv')
    $nearModel = 'box-near.glb'
    $distantModel = 'box-distant.glb'
    $atlas = 'kenney-original.png'
    $exportCommand = 'export-kenney-box-trial'
    $exportArgs += $factor
}
$previous = Join-Path $build 'donor.zdr'
Invoke-Outil $native @('extract-kenney-box-donor', $rpf, $title, $previous)
foreach ($lod in 0..2) {
    $model = if ($lod -eq 0) { $nearModel } else { $distantModel }
    $next = Join-Path $build "lod$lod.zdr"
    Invoke-Outil $openrage @('model', 'replace', $previous, '--geometry', "$lod/0/0", '--from', (Join-Path $build $model), '--out', $next, '--fill-missing')
    $previous = $next
}
Invoke-Outil $native (@($exportCommand, $rpf, $title, $previous, $addon) + $exportArgs)
}
if ($VerificationSeule) { Write-Output "Paquet verifie : $addon"; return }

$resources = Join-Path $out 'resources'
$plugins = Join-Path $out 'modules'
$profile = Join-Path $out 'profil'
$vicehook = Resolve-Premier @((Join-Path $PSScriptRoot 'bin/ViceHook.dll'), (Join-Path $repo 'mods/ViceHook.dll'))
$loader = Resolve-Premier @((Join-Path $PSScriptRoot 'bin/MapLoader.asi'), (Join-Path $repo 'mods/MapLoader.asi'))
foreach ($path in @($resources, (Join-Path $plugins 'CustomMap'), $profile)) { [void][IO.Directory]::CreateDirectory($path) }
Copy-Item -LiteralPath $vicehook -Destination (Join-Path $plugins 'ViceHook.dll')
Copy-Item -LiteralPath $loader -Destination (Join-Path $plugins 'MapLoader.asi')

if (!('KenneyKit.Liens' -as [type])) {
    Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
namespace KenneyKit {
    public static class Liens {
        [DllImport("kernel32.dll", EntryPoint = "CreateSymbolicLinkW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.U1)]
        public static extern bool Create(string path, string target, int flags);
    }
}
'@
}

function Link-Resource([string] $Path, [string] $Target, [bool] $Directory) {
    $flags = 2 -bor [int]$Directory
    if (![KenneyKit.Liens]::Create($Path, $Target, $flags)) {
        $errorCode = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "Impossible de creer le lien $Path (Windows $errorCode). Verifie que Windows autorise les liens symboliques."
    }
}

function Link-Entries([string] $Source, [string] $Destination, [string[]] $Except) {
    foreach ($entry in Get-ChildItem -LiteralPath $Source -Force) {
        if ($entry.Name -in $Except) { continue }
        Link-Resource (Join-Path $Destination $entry.Name) $entry.FullName $entry.PSIsContainer
    }
}

Link-Entries $game $resources @('levels.rpf', 'data')
foreach ($directory in @('data', 'data/ttdb', 'data/ttdb/maps')) { [void][IO.Directory]::CreateDirectory((Join-Path $resources $directory)) }
Link-Entries (Join-Path $game 'data') (Join-Path $resources 'data') @('ttdb')
Link-Entries (Join-Path $game 'data/ttdb') (Join-Path $resources 'data/ttdb') @('maps')
Link-Entries (Join-Path $game 'data/ttdb/maps') (Join-Path $resources 'data/ttdb/maps') @('ttdb_maps_1_7.ttpf')
$localTexture = Join-Path $resources $relativeTtp
Invoke-Outil $openrage @('texture', 'replace', $texture, 'hash_BF87340BA0DDC5E9', (Join-Path $build $atlas), '--out', $localTexture, '--resize', '--quality', 'high', '--filter', 'lanczos3', '--srgb')

$localRpf = Join-Path $resources 'levels.rpf'
if ($ArchivePreparee) {
    $existing = (Resolve-Path -LiteralPath $ArchivePreparee).Path
    Invoke-Outil $native @('verify-materialized-overlay', $rpf, $addon, $existing)
    Invoke-Outil $native @('verify-rpf-tables', $rpf, $existing, $title)
    Link-Resource $localRpf $existing $false
} else {
    Invoke-Outil $native @('materialize-resource-overlay', $rpf, $title, $addon, $localRpf)
}
$hashes = @{
    addon = (Get-FileHash -LiteralPath $addon).Hash
    texture = (Get-FileHash -LiteralPath $localTexture).Hash
    hook = (Get-FileHash -LiteralPath (Join-Path $plugins 'ViceHook.dll')).Hash
    loader = (Get-FileHash -LiteralPath (Join-Path $plugins 'MapLoader.asi')).Hash
}
@{ schema = 1; jeu = $game; vodka = $port; native = $native; hashes = $hashes } | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $out 'essai.json') -Encoding UTF8
Write-Output "Bac pret : $out"
