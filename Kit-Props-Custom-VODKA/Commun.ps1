$ErrorActionPreference = 'Stop'
$VodkaSHA256 = 'F2B06D8BCC588EC130666E1B19244B726EBD2D172A4820AAA7F4288450E1C41D'

function Assert-Vodka([string] $File) {
    $item = Get-Item -LiteralPath $File
    if ($item.Name -ne 'vodka.exe' -or (Get-FileHash -LiteralPath $item.FullName).Hash -ne $VodkaSHA256) {
        throw 'Ce kit a ete valide avec le vodka.exe publie dans VODKA v0.7.0. Son SHA-256 est different ici.'
    }
    return $item.FullName
}

function Assert-Titre([string] $File) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($File))
    try {
        $reader.BaseStream.Position = 0x3c
        $offset = $reader.ReadUInt32()
        if ($offset -gt $reader.BaseStream.Length - 12) { throw 'En-tete PE invalide.' }
        $reader.BaseStream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550) { throw 'Exécutable Xbox invalide.' }
        [void] $reader.ReadUInt32()
        if ($reader.ReadUInt32() -ne 1794606036) { throw 'Version Xbox attendue : 1.0.2.1 (PE 1794606036).' }
    } finally { $reader.Dispose() }
}

function Invoke-Outil([string] $Program, [string[]] $ToolArgs) {
    & $Program @ToolArgs
    if ($LASTEXITCODE -ne 0) { throw "Echec de $([IO.Path]::GetFileName($Program)) ($LASTEXITCODE)." }
}

function Resolve-Premier([string[]] $Fichiers) {
    foreach ($file in $Fichiers) {
        if ($file -and (Test-Path -LiteralPath $file -PathType Leaf)) { return (Resolve-Path -LiteralPath $file).Path }
    }
    throw "Fichier manquant - $($Fichiers[0])"
}
