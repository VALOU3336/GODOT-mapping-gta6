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
$bundle = if ($PaquetMapping) { Lire-PaquetMapping $PaquetMapping }
$port = Assert-Vodka $Vodka -ExportHistorique:(!($bundle -and $bundle.stream))
if ($bundle -and $bundle.stream) {
    if ($Projet -or $Galerie -or $ArchivePreparee -or $PSBoundParameters.ContainsKey('Taille')) {
        throw 'Le paquet de streaming contient deja les ressources et les placements du projet.'
    }
    $ready = Nouveau-BacStreaming $bundle $game $port $DossierEssai
    if ($VerificationSeule) { & (Join-Path $PSScriptRoot 'Lancer.ps1') -DossierEssai $ready -VerificationSeule }
    else { Write-Output "Bac pret : $ready" }
    return
}

$withArchive = !$bundle -or [bool]$bundle.archive
$withTexture = !$bundle -or $bundle.atlas
$independent = @()
if ($bundle) { $independent = @($bundle.textures.Values | Sort-Object -Property file) }
$withIndependentTextures = $independent.Count -gt 0
if ($ArchivePreparee -and !$withArchive) { throw 'Ce mapping de placements utilise les archives du jeu directement.' }
$title = Join-Path $game 'game_scarlett_master.exe'
$rpf = Join-Path $game 'levels.rpf'
$relativeTtp = 'data/ttdb/maps/ttdb_maps_1_7.ttpf'
$texture = Join-Path $game $relativeTtp
foreach ($file in @($title, $rpf)) { if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Fichier manquant - $file" } }
if ($withTexture -and !(Test-Path -LiteralPath $texture -PathType Leaf)) { throw "Fichier manquant - $texture" }
foreach ($store in ($independent.store | Select-Object -Unique)) {
    $original = Join-Path $game ('data/ttdb/' + $store)
    if (!(Test-Path -LiteralPath $original -PathType Leaf)) { throw "Magasin de textures manquant - $store" }
}
Assert-Titre $title

$repo = Split-Path -Parent $PSScriptRoot
if ($withArchive) { $native = Resolve-OutilRpf }
if ($withTexture -or $withIndependentTextures) { $openrage = Resolve-Premier @((Join-Path $repo 'tools/facade-native/target/release/openrage-cli-facade.exe'), (Join-Path $PSScriptRoot 'bin/openrage-cli-facade.exe')) }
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
    $atlas = 'props-albedo.png'
    $targets = Chemins-PaquetPrepare $bundle $out
    foreach ($name in $targets.Keys) {
        $inputFile = Join-Path $bundle.folder $name
        Assert-FichierMapping $inputFile $bundle.entries[$name]
        [IO.File]::Copy($inputFile, $targets[$name], $false)
        Assert-FichierMapping $targets[$name] $bundle.entries[$name]
    }
    if ($withIndependentTextures) {
        Invoke-Outil $native @('verify-prop-bindings', $rpf, $title, $addon, $placement)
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
if ($VerificationSeule) { Write-Output "Paquet verifie : $out"; return }

$resources = Join-Path $out 'resources'
$plugins = Join-Path $out 'modules'
$profile = Join-Path $out 'profil'
$vicehook = Resolve-Premier @((Join-Path $PSScriptRoot 'bin/ViceHook.dll'), (Join-Path $repo 'mods/ViceHook.dll'))
$loader = if ($bundle -and $bundle.entries['mapping.rmp'].format -ceq 'MAPLOADER_WORLD 3') {
    Resolve-ChargeurV3
} else {
    Resolve-Premier @((Join-Path $PSScriptRoot 'bin/MapLoader.asi'), (Join-Path $repo 'mods/MapLoader.asi'))
}
foreach ($path in @((Join-Path $plugins 'CustomMap'), $profile)) { [void][IO.Directory]::CreateDirectory($path) }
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

$hashes = @{
    mapping = (Get-FileHash -LiteralPath $placement).Hash
    hook = (Get-FileHash -LiteralPath (Join-Path $plugins 'ViceHook.dll')).Hash
    loader = (Get-FileHash -LiteralPath (Join-Path $plugins 'MapLoader.asi')).Hash
}
if ($withArchive) {
    [void][IO.Directory]::CreateDirectory($resources)
    $except = @('levels.rpf')
    if ($withTexture -or $withIndependentTextures) { $except += 'data' }
    Link-Entries $game $resources $except
}
if ($withTexture) {
    foreach ($directory in @('data', 'data/ttdb', 'data/ttdb/maps')) { [void][IO.Directory]::CreateDirectory((Join-Path $resources $directory)) }
    Link-Entries (Join-Path $game 'data') (Join-Path $resources 'data') @('ttdb')
    Link-Entries (Join-Path $game 'data/ttdb') (Join-Path $resources 'data/ttdb') @('maps')
    Link-Entries (Join-Path $game 'data/ttdb/maps') (Join-Path $resources 'data/ttdb/maps') @('ttdb_maps_1_7.ttpf')
    $localTexture = Join-Path $resources $relativeTtp
    Invoke-Outil $openrage @('texture', 'replace', $texture, 'hash_BF87340BA0DDC5E9', (Join-Path $build $atlas), '--out', $localTexture, '--resize', '--quality', 'high', '--filter', 'lanczos3', '--srgb')
    $hashes.texture = (Get-FileHash -LiteralPath $localTexture).Hash
}
$stores = @{}
if ($withIndependentTextures) {
    $storeGroups = @($independent | Group-Object -Property store)
    $directories = @($storeGroups | ForEach-Object { ($_.Name -split '/')[0] } | Select-Object -Unique)
    $localData = Join-Path $resources 'data'
    $localTtdb = Join-Path $localData 'ttdb'
    $sourceTtdb = Join-Path $game 'data/ttdb'
    [void][IO.Directory]::CreateDirectory($localTtdb)
    Link-Entries (Join-Path $game 'data') $localData @('ttdb')
    Link-Entries $sourceTtdb $localTtdb $directories
    foreach ($directory in $directories) {
        $localDirectory = Join-Path $localTtdb $directory
        [void][IO.Directory]::CreateDirectory($localDirectory)
        $excluded = @($storeGroups | Where-Object { $_.Name.StartsWith($directory + '/') } | ForEach-Object { Split-Path -Leaf $_.Name })
        Link-Entries (Join-Path $sourceTtdb $directory) $localDirectory $excluded
    }
    foreach ($group in $storeGroups) {
        $current = Join-Path $sourceTtdb $group.Name
        $local = Join-Path $localTtdb $group.Name
        $stage = $null
        for ($i = 0; $i -lt $group.Count; $i++) {
            $entry = $group.Group[$i]
            $next = if ($i -eq $group.Count - 1) { $local } else { Join-Path $build ('texture-stage-' + [Guid]::NewGuid().ToString('N') + '.ttpf') }
            Invoke-Outil $openrage @('texture', 'replace', $current, ('hash_' + $entry.key), (Join-Path $build $entry.file),
                '--out', $next, '--resize', '--quality', 'high', '--filter', 'lanczos3', '--srgb')
            if ($stage) { Remove-Item -LiteralPath $stage }
            $current = $next
            $stage = $next
        }
        $stores[$group.Name] = (Get-FileHash -LiteralPath $local).Hash
    }
}
if ($withArchive) {
    $localRpf = Join-Path $resources 'levels.rpf'
    if ($ArchivePreparee) {
        $existing = (Resolve-Path -LiteralPath $ArchivePreparee).Path
        Invoke-Outil $native @('verify-materialized-overlay', $rpf, $addon, $existing)
        Invoke-Outil $native @('verify-rpf-tables', $rpf, $existing, $title)
        Link-Resource $localRpf $existing $false
    } else {
        Invoke-Outil $native @('materialize-resource-overlay', $rpf, $title, $addon, $localRpf)
    }
    $hashes.addon = (Get-FileHash -LiteralPath $addon).Hash
}
$receipt = @{ schema = 2; jeu = $game; vodka = $port; vodkaSha256 = (Get-FileHash -LiteralPath $port).Hash; native = $native; archive = $withArchive; albedo = $withTexture; hashes = $hashes }
if ($withIndependentTextures) {
    $receipt.schema = 3
    $receipt.textureStores = $stores
}
$receipt | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $out 'essai.tmp') -Encoding UTF8
[IO.File]::Move((Join-Path $out 'essai.tmp'), (Join-Path $out 'essai.json'))
Write-Output "Bac pret : $out"
