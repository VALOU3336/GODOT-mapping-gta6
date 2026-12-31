. (Join-Path $PSScriptRoot 'Vodka091.ps1')
$ProfilStreaming = 'vodka-vise-xbox-1.0.2.1'
$VersionsPortStreaming = [ordered]@{
    'B9DF5FB8354F0C940C2549E86C330996F026F0B571927F3E58C8B7A2148AA346' = @{ version = '0.9.1'; facades = $false }
    '19043E468089703B21F64EFF8963138685CE194F60EF6ED1F82B6B791FE1E037' = @{ version = '0.5.5'; facades = $true }
    'A9E9DE63B5BA54604B1FAD86ADB5F776DAC4CED64834AC7D458F73F0EDE126BE' = @{ version = '0.7.6'; facades = $false }
}
$EmpreinteChargeurStreamingPrecedent = '19F32EDBC9585AB4CC2470D26D07994DF205FCE3620DF3CE0818FFF18B261447'

$ModulesStreaming = [ordered]@{
    'vise_core.dll' = @('vise_core.dll', '45745D771DB08738CE2C3B02765139205C3A1AF18E705F8E17E80CB850B65C30')
    'plugins/vise-vfs.asi' = @('vise-vfs.asi', '70E479F9AB52779BFFC76D3B5CB906F4AF508123689F19CA54C4F24B47839401')
    'modules/mapper-vise-bootstrap.dll' = @('mapper-vise-bootstrap.dll', '13A2C00483D1EC1D0A73DD960119A59CE43948C1C995318E75731ACCC864FD4B')
    'modules/MapLoader.asi' = @('MapLoader.asi', 'CC5F27A0374375ED8FC7B449483FFFD449BC267B4F23A9E9A430274620DBB43E')
    'modules/ViceHook.dll' = @('ViceHook.dll', 'D571AABB9C8A4484B10B4F12C00E023DBA1FB975E47DBE9B6AC34BFC93E2C284')
    'profiles/1.0.2.1.json' = @('1.0.2.1.json', '4716AFF968E8541F5920D983673C901961A6A1DB96353110E928FF70D6BDFA22')
    'profiles/natives.1.0.2.1.json' = @('natives.1.0.2.1.json', '2AE5631F14F1C71BA3309EC6371226841128AF288C10C6068C3819B2E24E15FD')
}
$BibliothequesPortStreaming = [ordered]@{
    'SDL3.dll' = '66844F10251CC1C10619ED5D8E4E3224F564900EE6D69BA87D63DE782ADDAE40'
    'D3D12/D3D12Core.dll' = '70A6D47D335B4A15180544C01A35B84474522A369DC582D85FE057313A3AEAA0'
}
$ConfigurationStreaming = [ordered]@{
    'vise.ini' = @('[vise]', 'enable_overlay = false', 'enable_save_blob = false', 'enable_luau_watch = false',
        'enable_plugin_watch = false', 'log_level = info')
    'vise-vfs.ini' = @('[vfs]', 'enabled = false', 'allow_rpf_overrides = false', 'enable_stream_overrides = true',
        'stream_dir = mods/stream', 'log_first_hits = true', 'max_files = 128')
}

function Resolve-OutilStreaming {
    $parent = Split-Path -Parent $PSScriptRoot
    Resolve-Premier @((Join-Path $PSScriptRoot 'bin/stream/facade-native.exe'), (Join-Path $parent 'tools/facade-native/target/release/facade-native.exe'))
}

function Assert-DossierStreaming([string] $Path) {
    $item = Get-Item -LiteralPath $Path
    if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Le dossier de streaming est invalide - $Path"
    }
}

# STOCK-FACADES1 : ouvertures (.zdr et .zbn). STOCK-BINDINGS2 : parcelles et occlusion (.zmap et .zdd en plus).
# MAPPER-PROJET1 : nom du projet d’origine, lu par le Mapper quand il réexporte.
function Limite-FichiersTerrain($Fichiers) {
    $paths = @($Fichiers.name)
    if (($paths -clike 'stream/addon/mapper_t3_*.zdr') -and
        @($paths -cmatch '\.(zdr|ztyp|zmap|zbn|zdd)$').Count -gt 128) { return 256 }
    return 128
}

function Lignes-ConfigurationStreaming([string] $Nom, $Fichiers) {
    if ($Nom -ceq 'vise-vfs.ini' -and (Limite-FichiersTerrain $Fichiers) -eq 256) {
        return ($ConfigurationStreaming[$Nom] -creplace '^max_files = 128$', 'max_files = 256')
    }
    return $ConfigurationStreaming[$Nom]
}

function Lire-EntreesStreaming($Files) {
    $entries = @{}
    $maillages = 0
    $registres = 0
    $facades = 0
    $cartes = 0
    $parcelles = $false
    $octets = 0L
    foreach ($entry in $Files) {
        $name = $entry.name
        if ($name -isnot [string]) { throw 'Nom de ressource invalide.' }
        $format = ''
        $limit = 4MB
        if ($name -ceq 'mapping.rmp') { $format = 'MAPLOADER_WORLD 3' }
        elseif ($name -cmatch '^stream/addon/mapper_[a-z0-9_]{1,56}\.zdr\z') { $format = 'RSC8-ZDR'; $limit = 128MB; $maillages++ }
        elseif ($name -cmatch '^stream/am_(electronics|chairs|tables)\.ztyp\z') { $format = 'RSC8-ZTYP'; $limit = 1MB; $registres++ }
        elseif ($name -ceq 'stream/stock/facades.txt') {
            $format = 'STOCK-FACADES1'; $limit = 32KB
            if ($entry.format -ceq 'STOCK-BINDINGS2') { $format = $entry.format; $parcelles = $true }
        }
        elseif ($name -ceq 'stream/stock/projet.txt') { $format = 'MAPPER-PROJET1'; $limit = 128 }
        elseif ($name -cmatch '^stream/stock/(?!mapper_)(?:hi@)?[a-z0-9_-]{1,112}\.(zdr|zbn|zmap|zdd)\z') {
            $format = 'RSC8-STOCK-' + $Matches[1].ToUpperInvariant(); $limit = 128MB; $facades++
            if ($Matches[1] -cin @('zmap', 'zdd')) { $cartes++ }
        }
        if (!$format -or $entry.format -cne $format -or $entries.ContainsKey($name) -or
            ($entry.size -isnot [int] -and $entry.size -isnot [long]) -or $entry.size -le 0 -or $entry.size -gt $limit -or
            $entry.sha256 -notmatch '^[0-9a-f]{64}\z') {
            throw "Entree de streaming invalide - $name"
        }
        $entries[$name] = $entry
        $octets += $entry.size
    }
    $maximum = Limite-FichiersTerrain $entries.Values
    if (!$entries.ContainsKey('mapping.rmp') -or ($maillages -eq 0 -and $facades -eq 0) -or $maillages -gt ($maximum - 3) -or
        $registres -ne [Math]::Min(3, $maillages) -or $maillages + $registres + $facades -gt $maximum -or $octets -gt 512MB -or
        (($facades -gt 0) -ne $entries.ContainsKey('stream/stock/facades.txt')) -or $facades -gt 96 -or
        ($entries.ContainsKey('stream/stock/projet.txt') -and $facades -eq 0) -or
        (!$parcelles -and ($facades -eq 1 -or $cartes -gt 0))) {
        throw 'Dépendances du paquet de streaming invalides.'
    }
    return $entries
}

# Corrections d’occlusion ajoutées par le Mapper : le mapping se lance aussi sans elles.
function Lire-StockFacultatif($Manifest) {
    if ($Manifest.PSObject.Properties.Name -cnotcontains 'optionalFiles') { return @{} }
    $placements = [pscustomobject]@{ name = 'mapping.rmp'; format = 'MAPLOADER_WORLD 3'; size = 1; sha256 = '0' * 64 }
    $entries = Lire-EntreesStreaming (@($placements) + @($Manifest.optionalFiles))
    $entries.Remove('mapping.rmp')
    if (@($entries.Keys | Where-Object { !$_.StartsWith('stream/stock/', 'Ordinal') }).Count) { throw 'Fichiers facultatifs du mapping invalides.' }
    return $entries
}

function Choisir-StockStreaming($Bundle, [string] $EmpreintePort) {
    if (!$Bundle.optional -or $Bundle.optional.Count -eq 0) { return $Bundle }
    $choisi = $Bundle.Clone()
    $choisi.optional = @{}
    $profil = $VersionsPortStreaming[$EmpreintePort]
    if ($Bundle.stream -and $profil -and $profil.facades) {
        $choisi.entries = Lire-EntreesStreaming (@($Bundle.entries.Values) + @($Bundle.optional.Values))
    } elseif ($profil -and $profil.facades) {
        Write-Warning "Les corrections d’occlusion de ce mapping ne sont pas chargées : en mode Histoire, elles demandent au moins un prop personnalisé, une façade ou une parcelle en streaming. Ce port convient. Le mapping est lancé sans elles."
    } else {
        Write-Warning "Les corrections d’occlusion de ce mapping ne sont pas chargées avec ce port. Le mapping est lancé sans elles."
    }
    return $choisi
}

function Lire-PaquetStreaming([string] $Folder, $Manifest) {
    if ($Manifest.streamProfile -cne $ProfilStreaming -or $Manifest.PSObject.Properties.Name -contains 'textures') {
        throw 'Le profil de streaming du paquet est incompatible.'
    }
    Assert-DossierStreaming $Folder
    Assert-DossierStreaming (Join-Path $Folder 'stream')
    $entries = Lire-EntreesStreaming $Manifest.files
    if ($entries.Values.format -ccontains 'RSC8-ZDR') {
        Assert-DossierStreaming (Join-Path $Folder 'stream/addon')
    }
    $optional = Lire-StockFacultatif $Manifest
    $present = $entries
    if ($optional.Count) { $present = Lire-EntreesStreaming (@($entries.Values) + @($optional.Values)) }
    Assert-FacadesDuPaquet (Join-Path $Folder 'stream') $present
    return @{ folder = $Folder; manifest = $Manifest; entries = $entries; optional = $optional; stream = $true }
}

function Assert-FacadesDuPaquet([string] $Stream, $Entries) {
    $stock = Join-Path $Stream 'stock'
    $present = [bool](Test-Path -LiteralPath $stock)
    if ($present -ne $Entries.ContainsKey('stream/stock/facades.txt')) {
        throw 'Dossier stock et manifeste de façade incompatibles.'
    }
    if (!$present) { return }
    Assert-DossierStreaming $stock
    foreach ($item in (Get-ChildItem -LiteralPath $stock -Force)) {
        $name = 'stream/stock/' + $item.Name
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or !$Entries.ContainsKey($name)) {
            throw "Ressource stock inattendue - $($item.Name)"
        }
    }
    Assert-LiaisonsStock (Join-Path $stock 'facades.txt') $Entries
}

# Chaque fichier remplacé doit avoir une seule ligne de provenance : nom, archive, clé et empreinte d’origine.
function Assert-LiaisonsStock([string] $Fichier, $Entries) {
    if ((Get-Item -LiteralPath $Fichier).Length -gt 32KB) { throw 'Provenance des ressources stock invalide.' }
    $lus = @{}
    foreach ($ligne in [IO.File]::ReadAllLines($Fichier)) {
        $champs = $ligne.Split("`t")
        if ($champs.Count -ne 4 -or $champs[0] -cin @('facades.txt', 'projet.txt') -or !$Entries.ContainsKey('stream/stock/' + $champs[0]) -or $lus.ContainsKey($champs[0]) -or
            $champs[1] -cnotmatch '^[0-9a-f]{16}\z' -or $champs[2] -cnotmatch '^[0-9a-f]{16}\z' -or $champs[3] -cnotmatch '^[0-9a-f]{64}\z') {
            throw "Provenance de ressource stock invalide - $($champs[0])"
        }
        $lus[$champs[0]] = $true
    }
    if ($lus.Count -ne @($Entries.Keys | Where-Object { $_ -cmatch '^stream/stock/(?!facades\.txt\z|projet\.txt\z)' }).Count) { throw 'Ressource stock sans provenance.' }
}

function Assert-ComposantStreaming([string] $Path, [string] $Hash) {
    $item = Get-Item -LiteralPath $Path
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-FileHash -LiteralPath $item.FullName).Hash -cne $Hash) {
        throw "Le composant de streaming ne correspond pas au profil vérifié - $Path"
    }
}

function Copier-SauvegardesStreaming([string] $Source, [string] $ProfilPrive, [switch] $Automatique) {
    $from = Join-Path (Resolve-Path -LiteralPath $Source).Path '7952987A/saves'
    if (!(Test-Path -LiteralPath $from -PathType Container)) {
        if ($Automatique) { return }
        throw 'Sauvegardes introuvables dans le profil fourni.'
    }
    Assert-DossierStreaming (Split-Path -Parent $from)
    Assert-DossierStreaming $from
    $from = (Get-Item -LiteralPath $from).FullName
    Assert-DossierStreaming $ProfilPrive
    $ProfilPrive = (Get-Item -LiteralPath $ProfilPrive).FullName
    $storage = Join-Path $ProfilPrive '7952987A'
    [void][IO.Directory]::CreateDirectory($storage)
    Assert-DossierStreaming $storage
    $into = Join-Path $storage 'saves'
    if (Test-Path -LiteralPath $into) {
        Assert-DossierStreaming $into
        $present = @(Get-ChildItem -LiteralPath $into -Recurse -Force)
        if ($present | Where-Object { !$_.PSIsContainer -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }) {
            if ($Automatique) { return }
            throw 'Ce profil de test contient deja des sauvegardes. Retire -ProfilSource pour le rejouer.'
        }
    }

    $items = @(Get-ChildItem -LiteralPath $from -Recurse -Force)
    if ($items | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) {
        throw 'Un lien est present dans le profil de sauvegarde source.'
    }
    $files = @($items | Where-Object { !$_.PSIsContainer })
    if ($files.Count -eq 0) {
        if ($Automatique) { return }
        throw 'Le profil fourni ne contient aucun fichier de sauvegarde.'
    }
    $seed = Join-Path $storage ('sauvegardes-preparation-' + [Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($seed)
    $prefix = $from.TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    foreach ($item in $files) {
        if (!$item.FullName.StartsWith($prefix, 'OrdinalIgnoreCase')) { throw 'Chemin de sauvegarde inattendu.' }
        $relative = $item.FullName.Substring($prefix.Length)
        $destination = [IO.Path]::GetFullPath((Join-Path $seed $relative))
        if (!$destination.StartsWith($seed + [IO.Path]::DirectorySeparatorChar, 'OrdinalIgnoreCase')) { throw 'Chemin de sauvegarde inattendu.' }
        $hash = (Get-FileHash -LiteralPath $item.FullName).Hash
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
        [IO.File]::Copy($item.FullName, $destination)
        if ((Get-FileHash -LiteralPath $destination).Hash -cne $hash -or
            (Get-FileHash -LiteralPath $item.FullName).Hash -cne $hash) { throw 'Sauvegarde modifiee pendant la copie.' }
    }
    $empty = $null
    if (Test-Path -LiteralPath $into) {
        Assert-DossierStreaming $into
        if (Get-ChildItem -LiteralPath $into -Recurse -Force -File | Select-Object -First 1) {
            throw 'Le profil de test a recu une sauvegarde pendant la preparation.'
        }
        $empty = Join-Path $storage ('sauvegardes-initiales-' + [Guid]::NewGuid().ToString('N'))
        [IO.Directory]::Move($into, $empty)
    }
    try { [IO.Directory]::Move($seed, $into) }
    catch {
        if ($empty -and !(Test-Path -LiteralPath $into)) { [IO.Directory]::Move($empty, $into) }
        throw
    }
    Write-Output "Progression initiale copiee dans le profil prive ($($files.Count) fichiers)."
}

function Obtenir-EmpreintePortStreaming([string] $Port, $Fichiers) {
    $empreinte = (Get-FileHash -LiteralPath $Port -Algorithm SHA256).Hash
    $profil = $VersionsPortStreaming[$empreinte]
    if (!$profil) {
        $versions = @($VersionsPortStreaming.Values | ForEach-Object { $_.version }) -join ', '
        throw "Ce port n’est pas qualifié pour le streaming. Versions prises en charge : $versions."
    }
    if ($profil.version -ne '0.9.1' -and (@($Fichiers.name) -clike 'stream/addon/mapper_t3_*.zdr')) {
        throw 'Ce profil de terrain expérimental requiert VODKA 0.9.1 et le chargeur correspondant.'
    }
    if (!$profil.facades -and 'stream/stock/facades.txt' -cin @($Fichiers.name)) {
        throw ('Les façades et les parcelles vidées en streaming exigent un profil qualifié pour ce type. VODKA {0} a été vérifié avec des props personnalisés.' -f $profil.version)
    }
    return $empreinte
}

function Nouveau-BacStreaming($Bundle, [string] $Jeu, [string] $Port, [string] $Dossier) {
    $original = Assert-Vodka $Port
    $Bundle = Choisir-StockStreaming $Bundle (Get-FileHash -LiteralPath $original -Algorithm SHA256).Hash
    $empreintePort = Obtenir-EmpreintePortStreaming $original $Bundle.entries.Values
    $portFolder = Split-Path -Parent $original
    $game = (Resolve-Path -LiteralPath $Jeu).Path.TrimEnd('\')
    Assert-Titre (Join-Path $game 'game_scarlett_master.exe')
    $final = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Dossier)
    $prefix = $final.TrimEnd('\') + '\'
    if ($prefix.StartsWith($game + '\', 'OrdinalIgnoreCase') -or
        $prefix.StartsWith($portFolder.TrimEnd('\') + '\', 'OrdinalIgnoreCase') -or (Test-Path -LiteralPath $final)) {
        throw 'Choisis un nouveau dossier de test en dehors du jeu et du port.'
    }
    $parent = Split-Path -Parent $final
    $existing = $parent
    while (!(Test-Path -LiteralPath $existing)) {
        $existing = Split-Path -Parent $existing
        if (!$existing) { throw 'Dossier de test inaccessible.' }
    }
    Assert-DossierStreaming $existing
    $ancestor = Get-Item -LiteralPath $existing
    while ($ancestor) {
        if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Le dossier du test doit etre en dehors des liens et jonctions.'
        }
        $ancestor = $ancestor.Parent
    }
    [void][IO.Directory]::CreateDirectory($parent)

    $bin = Join-Path $PSScriptRoot 'bin/stream'
    foreach ($key in $ModulesStreaming.Keys) {
        $module = $ModulesStreaming[$key]
        Assert-ComposantStreaming (Join-Path $bin $module[0]) $module[1]
    }
    Assert-DossierStreaming (Join-Path $portFolder 'D3D12')
    Assert-DossierStreaming (Join-Path $portFolder 'shader-replace')
    foreach ($key in $BibliothequesPortStreaming.Keys) {
        Assert-ComposantStreaming (Join-Path $portFolder $key) $BibliothequesPortStreaming[$key]
    }
    $pending = Join-Path $parent ('stream-preparation-' + [Guid]::NewGuid().ToString('N'))
    foreach ($directory in @('modules', 'plugins', 'profiles', 'D3D12', 'mods/stream/addon', 'profil')) {
        [void][IO.Directory]::CreateDirectory((Join-Path $pending $directory))
    }
    if ($Bundle.entries.ContainsKey('stream/stock/facades.txt')) {
        [void][IO.Directory]::CreateDirectory((Join-Path $pending 'mods/stream/stock'))
    }
    [IO.File]::Copy($original, (Join-Path $pending 'vodka.exe'))
    foreach ($key in $ModulesStreaming.Keys) {
        [IO.File]::Copy((Join-Path $bin $ModulesStreaming[$key][0]), (Join-Path $pending $key))
    }
    foreach ($key in $BibliothequesPortStreaming.Keys) {
        [IO.File]::Copy((Join-Path $portFolder $key), (Join-Path $pending $key))
    }
    foreach ($name in $ConfigurationStreaming.Keys) {
        $lines = Lignes-ConfigurationStreaming $name $Bundle.entries.Values
        [IO.File]::WriteAllLines((Join-Path $pending $name), [string[]]$lines, [Text.Encoding]::ASCII)
    }
    foreach ($name in $Bundle.entries.Keys) {
        $file = Join-Path $Bundle.folder $name
        Assert-FichierMapping $file $Bundle.entries[$name]
        $destination = if ($name -ceq 'mapping.rmp') { Join-Path $pending $name } else { Join-Path $pending ('mods/' + $name) }
        [IO.File]::Copy($file, $destination)
    }

    $receipt = @{
        schema = 4; release = $Bundle.manifest.release; streamProfile = $ProfilStreaming; streamFiles = @($Bundle.entries.Values)
        jeu = $game; vodka = (Join-Path $final 'vodka.exe'); portOriginal = $original; vodkaSha256 = $empreintePort
        archive = $false; albedo = $false; hashes = @{
            hook = $ModulesStreaming['modules/ViceHook.dll'][1]
            loader = $ModulesStreaming['modules/MapLoader.asi'][1]
            mapping = $Bundle.entries['mapping.rmp'].sha256
        }
    }
    if (Test-Vodka091 $empreintePort) { Sync-Vodka091 $pending $receipt -Create }
    $receipt | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $pending 'essai.json') -Encoding UTF8
    [IO.Directory]::Move($pending, $final)
    return $final
}

function Verifier-RuntimeStreaming($Config, [string] $Trial) {
    if ($Config.streamProfile -cne $ProfilStreaming -or $Config.archive -ne $false -or $Config.albedo -ne $false) {
        throw 'Parametres du bac de streaming incompatibles.'
    }
    $currentLoader = $ModulesStreaming['modules/MapLoader.asi'][1]
    $terrain4Loader = 'B9F77401D99A0B9BD7C62A9908D7BEA36A42B4E8DB91E217AAB58FF0760B4405'
    if ($Config.hashes.loader -cne $currentLoader -and
        ((Limite-FichiersTerrain $Config.streamFiles) -gt 128 -or (@($Config.streamFiles.name) -clike 'stream/addon/mapper_t3_g*.zdr'))) {
        throw 'Ce paquet étendu nécessite le chargeur de terrain 5.'
    }
    $terrain3Loader = 'A832DD38D81657BAD32A92A75E7CFBA967071E622FAB15E2D515BF91EADD76E0'
    if ($Config.hashes.loader -cnotin @($currentLoader, $terrain4Loader) -and
        ((@($Config.streamFiles.name) -clike 'stream/addon/mapper_t3_r*.zdr') -or
         (@($Config.streamFiles.name) -ccontains 'stream/addon/mapper_wind_grass_04.zdr'))) {
        throw 'Ce chargeur ne prend pas en charge les matériaux de terrain 4.'
    }
    if ($Config.hashes.loader -cnotin @($currentLoader, $terrain4Loader, $terrain3Loader) -and (@($Config.streamFiles.name) -clike 'stream/addon/mapper_t3_*.zdr')) {
        throw 'Le chargeur de ce bac ne prend pas en charge les arrivées sur terrain.'
    }
    if ($Config.hashes.loader -isnot [string] -or $Config.hashes.loader -cnotin @($currentLoader, $terrain4Loader, $terrain3Loader, 'DC0066780809D7A9D7FF432FEE344CA8F8715A076670070D1B2069DCF34F91AC', $EmpreinteChargeurStreamingPrecedent, '5F246333454134BE1C692D7051518D6BE659892A697A4C401692878E3E3E8C06')) {
        throw 'Empreinte du chargeur de streaming inconnue.'
    }
    $exe = Join-Path $Trial 'vodka.exe'
    if ($Config.vodka -ine $exe) { throw 'Le dossier du port de test ne correspond pas a son recu.' }
    $original = Assert-Vodka $Config.portOriginal
    $empreintePort = Obtenir-EmpreintePortStreaming $original $Config.streamFiles
    if ($Config.vodkaSha256 -cne $empreintePort) {
        throw 'Le profil VODKA du bac ne correspond plus au port original.'
    }
    Assert-ComposantStreaming $exe $empreintePort
    foreach ($folder in @('D3D12', 'profiles', 'modules', 'plugins', 'mods', 'mods/stream', 'mods/stream/addon')) {
        Assert-DossierStreaming (Join-Path $Trial $folder)
    }
    foreach ($key in $ModulesStreaming.Keys) {
        $empreinte = if ($key -ceq 'modules/MapLoader.asi') { $Config.hashes.loader } else { $ModulesStreaming[$key][1] }
        Assert-ComposantStreaming (Join-Path $Trial $key) $empreinte
    }
    foreach ($key in $BibliothequesPortStreaming.Keys) {
        Assert-ComposantStreaming (Join-Path $Trial $key) $BibliothequesPortStreaming[$key]
    }
    foreach ($name in $ConfigurationStreaming.Keys) {
        $file = Get-Item -LiteralPath (Join-Path $Trial $name)
        $lines = (Lignes-ConfigurationStreaming $name $Config.streamFiles) -join [Environment]::NewLine
        if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $file.Length -ne ($lines.Length + [Environment]::NewLine.Length) -or
            [IO.File]::ReadAllText($file.FullName) -cne ($lines + [Environment]::NewLine)) {
            throw "La configuration verifiee du streaming a change - $name"
        }
    }
    foreach ($folder in @('modules', 'plugins')) {
        foreach ($item in (Get-ChildItem -LiteralPath (Join-Path $Trial $folder) -Force)) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint -or
                ($item.Extension -in @('.dll', '.asi', '.exe') -and !$ModulesStreaming.Contains("$folder/$($item.Name)"))) {
                throw "Module de jeu inattendu - $($item.Name)"
            }
        }
    }
    $entries = Lire-EntreesStreaming $Config.streamFiles
    Assert-FacadesDuPaquet (Join-Path $Trial 'mods/stream') $entries
    foreach ($name in $entries.Keys) {
        $file = if ($name -ceq 'mapping.rmp') { Join-Path $Trial $name } else { Join-Path $Trial ('mods/' + $name) }
        Assert-FichierMapping $file $entries[$name]
    }
    $native = Resolve-OutilStreaming
    Invoke-Outil $native @('verify-stream-package', (Join-Path $Config.jeu 'levels.rpf'), (Join-Path $Config.jeu 'game_scarlett_master.exe'),
        (Join-Path $Trial 'mods/stream'), (Join-Path $Trial 'mapping.rmp'))
}
