# Adaptateur pour le profil Xbox 1.0.2.1 / VODKA 0.9.1.
# Le lanceur officiel traduit les réglages. Aucune option graphique en ligne de commande.
function Test-Vodka091([string] $Digest) {
    return $Digest -ceq 'B9DF5FB8354F0C940C2549E86C330996F026F0B571927F3E58C8B7A2148AA346'
}

function Assert-VodkaDirectory([string] $Folder) {
    $item = Get-Item -LiteralPath $Folder
    while ($item) {
        if (!($item -is [IO.DirectoryInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Dossier inattendu $Folder"
        }
        $item = $item.Parent
    }
}

function Install-VodkaFile([string] $From, [string] $To, [string] $Digest, [switch] $Create) {
    Assert-ComposantStreaming $From $Digest
    if ($Create) {
        $dir = Split-Path -Parent $To
        [void][IO.Directory]::CreateDirectory($dir)
        Assert-VodkaDirectory $dir
        [IO.File]::Copy($From, $To)
    }
    Assert-ComposantStreaming $To $Digest
    if ((Get-Item -LiteralPath $To).Length -ne (Get-Item -LiteralPath $From).Length) { throw $To }
}

function Sync-Vodka091([string] $Folder, $Receipt, [switch] $Create) {
    Assert-VodkaDirectory $Folder
    $source = Split-Path -Parent $Receipt.portOriginal
    Assert-VodkaDirectory $source
    Install-VodkaFile (Join-Path $source 'sdl3-license.txt') (Join-Path $Folder 'sdl3-license.txt') '1C040B8271B37E5076359F8FD54240E371114112924D2DF81EF87C7D6A1DFDFD' -Create:$Create
    $list = Join-Path $PSScriptRoot 'composants-091.json'
    Assert-ComposantStreaming $list 'A080D0C15AC8CD435D7F5CDDA7AD7A9FFD9496BE85169C6FF37FD89CC40FD2F7'
    $allowed = @{}
    foreach ($row in (Get-Content -LiteralPath $list -Raw -Encoding UTF8 | ConvertFrom-Json)) {
        $name = $row.file
        if ($name -notmatch '^(vodka-launcher\.exe|(dlss|streamline)\\[\w.-]+\.dll|shader-replace\\[\w.\\-]+)$' -or
            $name.Contains('..') -or $allowed.ContainsKey($name)) { throw "Chemin inattendu $name" }
        $allowed[$name] = $true
        $from = Join-Path $source $name
        $to = Join-Path $Folder $name
        Assert-VodkaDirectory (Split-Path -Parent $from)
        if ((Get-Item -LiteralPath $from).Length -ne $row.length) { throw "Taille invalide $name" }
        Install-VodkaFile $from $to $row.sha256 -Create:$Create
    }
    # VODKA 0.9.1 découvre les modules à côté de l'exécutable dans mods/.
    foreach ($key in $ModulesStreaming.Keys) {
        if ($key -like 'modules/*') {
            $name = 'mods\' + $ModulesStreaming[$key][0]
            Install-VodkaFile (Join-Path $Folder $key) (Join-Path $Folder $name) $ModulesStreaming[$key][1] -Create:$Create
            $allowed[$name] = $true
        }
    }
    foreach ($name in @('SDL3.dll','D3D12\D3D12Core.dll','vise_core.dll','vodka.exe')) { $allowed[$name] = $true }
    foreach ($sub in @('','D3D12','dlss','streamline','mods','shader-replace')) {
        $dir = Join-Path $Folder $sub
        Assert-VodkaDirectory $dir
        foreach ($file in (Get-ChildItem -LiteralPath $dir -Force)) {
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw $file.FullName }
            $rel = if ($sub) { $sub + '\' + $file.Name } else { $file.Name }
            if ($file.Extension -in '.dll','.asi','.exe' -and !$allowed[$rel]) { throw "Module inattendu $rel" }
        }
    }
    $map = Join-Path $Folder 'mods/CustomMap'
    if (!$Create) { Assert-VodkaDirectory $map }
    Install-VodkaFile (Join-Path $Folder 'mapping.rmp') (Join-Path $map 'mapping.rmp') ($Receipt.hashes.mapping.ToUpperInvariant()) -Create:$Create
    Assert-VodkaDirectory $map
    $levels = Join-Path $map 'Nacre.txt'
    if ($Create) { [IO.File]::WriteAllText($levels, '325 495 385 480 350') }
    $lightFile = Get-Item -LiteralPath $levels
    if ($lightFile.Length -gt 96 -or ($lightFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Réglages de lumière incorrects' }
    $values = @([IO.File]::ReadAllText($levels).Trim() -split '\s+')
    if ($values.Count -ne 5) { throw 'Cinq niveaux de lumière attendus.' }
    foreach ($value in $values) {
        if ($value -notmatch '^\d{1,3}(\.\d+)?$' -or [double]$value -gt 500) { throw 'Niveau de lumière invalide' }
    }
    if (Test-Path -LiteralPath (Join-Path $Folder 'mods/ViceConsole.run')) { throw 'Des commandes en attente sont présentes dans le dossier du jeu de test.' }
}

function Start-Vodka091([string] $Folder, $Receipt, [switch] $CheckOnly, [string] $SaveSource) {
    $homeDir = Join-Path $Folder 'session'
    $cacheBase = if ($env:GTA6_MAPPER_CACHE) { $env:GTA6_MAPPER_CACHE } else { Join-Path (Split-Path -Parent $PSScriptRoot) 'cache' }
    $cache = Join-Path $cacheBase 'vodka/0.9.1'
    $personal = Join-Path $env:APPDATA 'app.skuza.vodka/launcher-config.json'
    if ($env:VODKA_LAUNCHER_CONFIG) { $personal = $env:VODKA_LAUNCHER_CONFIG }
    $configItem = Get-Item -LiteralPath $personal
    if ($configItem.PSIsContainer -or $configItem.Length -gt 4MB -or ($configItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Fichier du profil VODKA invalide.'
    }
    $userConfig = Get-Content -LiteralPath $personal -Encoding UTF8 -Raw | ConvertFrom-Json
    if ($userConfig.paths.gameDir -ine $Receipt.jeu -or $userConfig.paths.larpExe -ine $Receipt.portOriginal) {
        throw 'Le profil actif utilise un autre jeu ou un autre port.'
    }
    if ($userConfig.launch.disableNativeMods) { throw 'Le profil actif désactive les modules natifs du jeu.' }
    if ($userConfig.paths.modsDir -or $userConfig.paths.shaderReplace -or $userConfig.paths.bindings) {
        throw 'Ce profil utilise un dossier de modules, de shaders ou de commandes personnalisé. Seuls les chemins standard sont vérifiés en 0.9.1.'
    }
    $data = $userConfig.paths.dataDir
    $portDir = Split-Path -Parent $Receipt.portOriginal
    $profile = Join-Path $Folder 'profil'
    $rootUser = Join-Path $homeDir 'User'
    $local = Join-Path $rootUser 'AppData/Local'
    $roaming = Join-Path $rootUser 'AppData/Roaming'
    $private = Join-Path $roaming 'app.skuza.vodka/launcher-config.json'
    if ([IO.Path]::GetFullPath($private) -ieq $configItem.FullName -or [IO.Path]::GetFullPath($data).TrimEnd('\') -ieq $profile) {
        throw 'Le profil personnel doit rester séparé.'
    }
    $extra = @{
        'profil/7952987A/settings.ini' = (Join-Path $data '7952987A/settings.ini')
        'profil/7952987A/storage/settings/settings.xml' = (Join-Path $data '7952987A/storage/settings/settings.xml')
        'bindings.ini' = (Join-Path $portDir 'bindings.ini')
    }
    $vars = @{
        USERPROFILE=$rootUser; HOME=$rootUser; APPDATA=$roaming; LOCALAPPDATA=$local
        TEMP="$homeDir\temp"; TMP="$homeDir\temp"; TMPDIR="$homeDir\temp"
        XDG_CACHE_HOME="$cache\gpu"; __GL_SHADER_DISK_CACHE_PATH="$cache\gpu"; CUDA_CACHE_PATH="$cache\cuda"
        WEBVIEW2_USER_DATA_FOLDER="$homeDir\webview"
        LARP_DATA_DIR=$profile; LARP_GAME_DIR=$Receipt.jeu; LARP_CACHE_DIR=$cache
        MAPPER_PLACEMENTS="$Folder\mapping.rmp"; LARP_SHADER_REPLACE="$Folder\shader-replace"
        LARP_LEVELS_RPF_OVERRIDE=$null; LARP_LEVELS_RPF_PATCH=$null; LARP_MODS_DIR=$null
    }
    foreach ($dir in @($cache,$profile,$local,$roaming,(Split-Path -Parent $private),$vars.TEMP,$vars.WEBVIEW2_USER_DATA_FOLDER,$vars.CUDA_CACHE_PATH,$vars.XDG_CACHE_HOME)) {
        $ancestor = $dir
        while (!(Test-Path -LiteralPath $ancestor)) {
            $ancestor = Split-Path -Parent $ancestor
            if (!$ancestor) { throw $dir }
        }
        Assert-VodkaDirectory $ancestor
        if (!$CheckOnly) {
            [void][IO.Directory]::CreateDirectory($dir)
            Assert-VodkaDirectory $dir
        }
    }
    foreach ($rel in @($extra.Keys)) {
        if (!(Test-Path -LiteralPath $extra[$rel])) { $extra.Remove($rel) }
    }
    foreach ($file in $extra.Values) {
        $source = Get-Item -LiteralPath $file
        if ($source.PSIsContainer -or $source.Length -gt 2097152 -or ($source.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw $file }
    }
    $userConfig.paths.larpExe = $Receipt.vodka
    $userConfig.paths.dataDir = $profile
    $userConfig.paths.cacheDir = $cache
    $userConfig.paths.modsDir = ''
    $serialized = $userConfig | ConvertTo-Json -Depth 40
    $roundTrip = $serialized | ConvertFrom-Json
    foreach ($key in @('launch','activeProfile','profiles')) {
        if (($roundTrip.$key | ConvertTo-Json -Depth 40) -cne ($userConfig.$key | ConvertTo-Json -Depth 40)) {
            throw "Impossible de conserver le réglage $key."
        }
    }
    if ($CheckOnly) { Write-Output 'VODKA 0.9.1, profil, modules et ressources vérifiés.'; return }
    if (Get-Process -Name 'vodka','vodka-launcher' -ErrorAction SilentlyContinue) { throw 'Ferme le jeu et le lanceur VODKA avant de changer de session.' }
    if ($SaveSource) { Copier-SauvegardesStreaming $SaveSource $profile }
    else { Copier-SauvegardesStreaming $data $profile -Automatique }
    foreach ($rel in $extra.Keys) {
        $target = Join-Path $Folder $rel
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
        Assert-VodkaDirectory (Split-Path -Parent $target)
        if (Test-Path -LiteralPath $target) {
            if ((Get-Item -LiteralPath $target).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw $target }
        }
        [IO.File]::Copy($extra[$rel],$target,$true)
        Assert-ComposantStreaming $target (Get-FileHash -LiteralPath $extra[$rel]).Hash
    }
    if ((Test-Path -LiteralPath $private) -and ((Get-Item -LiteralPath $private).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw $private }
    [IO.File]::WriteAllText($private, $serialized)
    $before = @{}
    try {
        foreach ($key in $vars.Keys) {
            $before[$key] = [Environment]::GetEnvironmentVariable($key,'Process')
            [Environment]::SetEnvironmentVariable($key,$vars[$key],'Process')
        }
        Start-Process -FilePath (Join-Path $Folder 'vodka-launcher.exe') -WorkingDirectory $Folder -PassThru
    } finally {
        foreach ($key in $before.Keys) { [Environment]::SetEnvironmentVariable($key,$before[$key],'Process') }
    }
}
