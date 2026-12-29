# Checks how the kit reads packages that replace files of the game. No game, port or tool is started.
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Dossier)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $Dossier) { throw 'Choisis un dossier de test encore inexistant.' }
. (Join-Path $PSScriptRoot '../../Kit-Props-Custom-VODKA/Commun.ps1')
$script:echecs = 0
$script:numero = 0
$qualifie = '19043E468089703B21F64EFF8963138685CE194F60EF6ED1F82B6B791FE1E037'
$props = 'B9DF5FB8354F0C940C2549E86C330996F026F0B571927F3E58C8B7A2148AA346'

function Verifier([string] $Nom, [scriptblock] $Essai) {
    try { $ok = [bool](& $Essai) } catch { $ok = $false; Write-Output "  $_" }
    if (!$ok) { $script:echecs++ }
    Write-Output ("{0} {1}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $Nom)
}

function Refuse([scriptblock] $Essai) {
    try { [void](& $Essai); return $false } catch { return $true }
}

function Entree([string] $Racine, [string] $Nom, [string] $Format) {
    $fichier = Get-Item -LiteralPath (Join-Path $Racine $Nom)
    return @{ name = $Nom; format = $Format; size = $fichier.Length; sha256 = (Get-FileHash -LiteralPath $fichier.FullName).Hash.ToLowerInvariant() }
}

function Nouveau-Paquet([int] $Schema, [string[]] $Stock, [string] $Liaisons = 'STOCK-BINDINGS2', [switch] $Facultatif, [scriptblock] $Changer, [switch] $Projet) {
    $script:numero++
    $racine = Join-Path $Dossier "paquet-$script:numero"
    [void][IO.Directory]::CreateDirectory((Join-Path $racine 'stream/stock'))
    $version = if ($Schema -eq 2) { 'MAPLOADER_WORLD 3' } else { 'MAPLOADER_WORLD 1' }
    [IO.File]::WriteAllText((Join-Path $racine 'mapping.rmp'), "$version`n")
    $lignes = ''
    foreach ($nom in $Stock) {
        [IO.File]::WriteAllText((Join-Path $racine "stream/stock/$nom"), "RSC8$nom")
        $lignes += "$nom`t00000000000000aa`t00000000000000bb`t$('c' * 64)`n"
    }
    [IO.File]::WriteAllText((Join-Path $racine 'stream/stock/facades.txt'), $lignes)
    if ($Changer) { & $Changer $racine }
    $fichiers = @(Entree $racine 'mapping.rmp' $version)
    $stockes = @(Entree $racine 'stream/stock/facades.txt' $Liaisons)
    foreach ($nom in $Stock) { $stockes += Entree $racine "stream/stock/$nom" ('RSC8-STOCK-' + $nom.Split('.')[-1].ToUpperInvariant()) }
    if ($Projet) { $stockes += Entree $racine 'stream/stock/projet.txt' 'MAPPER-PROJET1' }
    $manifeste = @{ schema = $Schema; gameBuild = 'xbox-series-1.0.2.1'; release = 'mapping-' + ('a' * 24); files = $fichiers }
    if ($Schema -eq 2) { $manifeste.streamProfile = $ProfilStreaming }
    if ($Facultatif) { $manifeste.optionalFiles = $stockes } else { $manifeste.files = $fichiers + $stockes }
    $manifeste | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $racine 'manifest.json') -Encoding UTF8
    return $racine
}

$parcelle = @('nm_16_hd_0_18_26.zmap', 'nm_16_slod1_children.zdd', 'nm_16_7.zbn', 'hi@nm_16_2.zbn', 'nm_16_structure3_str.zdr')
Verifier 'Une parcelle vidée est lue avec ses cartes et ses dictionnaires' {
    $lu = Lire-PaquetMapping (Nouveau-Paquet 2 $parcelle)
    foreach ($nom in $lu.entries.Keys) { Assert-FichierMapping (Join-Path $lu.folder $nom) $lu.entries[$nom] }
    $lu.stream -and $lu.entries.Count -eq 7 -and $lu.optional.Count -eq 0
}
Verifier 'Une seule carte suffit pour une parcelle' { (Lire-PaquetMapping (Nouveau-Paquet 2 @('nm2_occl.zmap'))).entries.Count -eq 3 }
Verifier 'Les façades restent un maillage et sa collision' {
    (Lire-PaquetMapping (Nouveau-Paquet 2 @('a.zdr', 'a.zbn') 'STOCK-FACADES1')).entries.Count -eq 4 -and
        (Refuse { Lire-PaquetMapping (Nouveau-Paquet 2 @('a.zdr') 'STOCK-FACADES1') }) -and
        (Refuse { Lire-PaquetMapping (Nouveau-Paquet 2 @('a.zdr', 'a.zbn', 'a.zmap') 'STOCK-FACADES1') })
}
Verifier 'Un type ou un nom inattendu est refusé' {
    (Refuse { Lire-PaquetMapping (Nouveau-Paquet 2 @('a.zmap', 'a.ztyp')) }) -and (Refuse { Lire-PaquetMapping (Nouveau-Paquet 2 @('mapper_a.zmap')) })
}
Verifier 'Un fichier ajouté ou sans provenance est refusé' {
    (Refuse { Lire-PaquetMapping (Nouveau-Paquet 2 $parcelle -Changer { param($r) [IO.File]::WriteAllText("$r/stream/stock/autre.zmap", 'RSC8') }) }) -and
        (Refuse { Lire-PaquetMapping (Nouveau-Paquet 2 $parcelle -Changer { param($r) [IO.File]::WriteAllText("$r/stream/stock/facades.txt", "nm_16_7.zbn`t00000000000000aa`t00000000000000bb`t$('c' * 64)`n") }) }) -and
        (Refuse { Lire-PaquetMapping (Nouveau-Paquet 2 @('a.zmap') -Changer { param($r) [IO.File]::WriteAllText("$r/stream/stock/facades.txt", "a.zmap`taa`tbb`tcc`n") }) })
}
Verifier "Un contenu modifié après l’export est refusé" {
    $racine = Nouveau-Paquet 2 $parcelle
    [IO.File]::WriteAllText((Join-Path $racine 'stream/stock/nm_16_7.zbn'), 'RSC8nm_16_8.zbn')
    $lu = Lire-PaquetMapping $racine
    Refuse { Assert-FichierMapping (Join-Path $racine 'stream/stock/nm_16_7.zbn') $lu.entries['stream/stock/nm_16_7.zbn'] }
}
Verifier 'Un port limité aux props refuse une parcelle' {
    $lu = Choisir-StockStreaming (Lire-PaquetMapping (Nouveau-Paquet 2 $parcelle)) $props
    'stream/stock/facades.txt' -cin @($lu.entries.Values.name)
}
Verifier "Les corrections d’occlusion facultatives suivent le port" {
    $lu = Lire-PaquetMapping (Nouveau-Paquet 1 @('nm2_occl.zmap') -Facultatif)
    $sans = Choisir-StockStreaming $lu $qualifie 3>$null
    $lu.entries.Count -eq 1 -and $lu.optional.Count -eq 2 -and $sans.entries.Count -eq 1 -and $sans.optional.Count -eq 0
}
Verifier 'Un port qualifié les charge avec un paquet de streaming' {
    $lu = @{ stream = $true; entries = @{ 'mapping.rmp' = [pscustomobject](@{ name = 'mapping.rmp'; format = 'MAPLOADER_WORLD 3'; size = 1; sha256 = 'a' * 64 }) }
        optional = (Lire-PaquetMapping (Nouveau-Paquet 1 @('nm2_occl.zmap') -Facultatif)).optional }
    $avec = Choisir-StockStreaming $lu $qualifie
    $sans = Choisir-StockStreaming $lu $props 3>$null
    $avec.entries.Count -eq 3 -and $avec.optional.Count -eq 0 -and $sans.entries.Count -eq 1 -and $lu.entries.Count -eq 1
}
Verifier "L’avertissement dit si c’est le port ou le contenu qui manque" {
    $lu = Lire-PaquetMapping (Nouveau-Paquet 1 @('nm2_occl.zmap') -Facultatif)
    $contenu = (Choisir-StockStreaming $lu $qualifie 3>&1 | Where-Object { $_ -is [Management.Automation.WarningRecord] }).Message
    $port = (Choisir-StockStreaming $lu $props 3>&1 | Where-Object { $_ -is [Management.Automation.WarningRecord] }).Message
    $contenu -like '*Ce port convient*' -and $port -like '*avec ce port*'
}
Verifier 'Le nom du projet accompagne les ressources stock sans en être une' {
    $ajouter = { param($r) [IO.File]::WriteAllText("$r/stream/stock/projet.txt", "MAPPER_PROJECT1`t$('a' * 32)`n") }
    $lu = Lire-PaquetMapping (Nouveau-Paquet 2 $parcelle -Changer $ajouter -Projet)
    $lu.entries.Count -eq 8 -and $lu.entries['stream/stock/projet.txt'].format -ceq 'MAPPER-PROJET1' -and
        (Refuse { Lire-PaquetMapping (Nouveau-Paquet 2 $parcelle -Changer $ajouter) }) -and
        (Lire-PaquetMapping (Nouveau-Paquet 1 @('nm2_occl.zmap') -Facultatif -Changer $ajouter -Projet)).optional.Count -eq 3
}
Verifier 'Les fichiers facultatifs se limitent aux ressources stock' {
    $racine = Nouveau-Paquet 1 @('a.zmap') -Facultatif
    $texte = [IO.File]::ReadAllText((Join-Path $racine 'manifest.json')).Replace('stream/stock/a.zmap', 'stream/addon/mapper_a.zdr').Replace('RSC8-STOCK-ZMAP', 'RSC8-ZDR')
    [IO.File]::WriteAllText((Join-Path $racine 'manifest.json'), $texte)
    Refuse { Lire-PaquetMapping $racine }
}
Remove-Item -LiteralPath $Dossier -Recurse -Force
Write-Output "STREAMING STOCK TESTS echecs=$script:echecs"
if ($script:echecs) { exit 1 }
