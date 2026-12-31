# Compile mapper-stream, l’outil qui lit les modèles du jeu pour l’éditeur, depuis ce dépôt et OpenRAGE 0.8.0 (licence GPL-3.0).
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Output, [switch]$Test)
$ErrorActionPreference = 'Stop'
$revision = '9510f7dfea81d0229b706172c3ab237de78a5097'
$toolchain = '1.99.1-x86_64-pc-windows-msvc'
$tools = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\tools')).Path
$library = Join-Path $tools 'openrage-mapper-src'
$patch = Join-Path $tools 'openrage-mapper.patch'

function Invoke-Native([string]$Program, [string[]]$Arguments) {
    # Windows PowerShell turns what a program writes on its error stream into errors.
    $ErrorActionPreference = 'Continue'
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program $($Arguments -join ' ') : code $LASTEXITCODE" }
}

if (Test-Path -LiteralPath $Output) { throw "Choisis un fichier encore inexistant : $Output" }
if (-not (Test-Path -LiteralPath (Join-Path $library '.git'))) {
    Invoke-Native git @('init', '--quiet', $library)
    Invoke-Native git @('-C', $library, 'config', 'core.autocrlf', 'false')
    Invoke-Native git @('-C', $library, 'fetch', '--quiet', '--depth', '1', 'https://github.com/Two-Play/openRAGE.git', $revision)
}
# Ce dossier n’appartient qu’à ce script : il repart à chaque fois des sources publiques.
Invoke-Native git @('-C', $library, 'checkout', '--quiet', '--force', '--detach', $revision)
Invoke-Native git @('-C', $library, 'clean', '--quiet', '-fd')
# Un dépôt extrait avec des fins de ligne Windows donnerait un correctif qui ne s’applique plus.
$text = [IO.File]::ReadAllText($patch).Replace("`r`n", "`n")
$clean = Join-Path $library '.git\mapper.patch'
[IO.File]::WriteAllText($clean, $text, [Text.UTF8Encoding]::new($false))
Invoke-Native git @('-C', $library, 'apply', $clean)
Copy-Item -LiteralPath (Join-Path $tools 'openrage-src\crates\mapper-stream') -Destination (Join-Path $library 'crates') -Recurse -Force

$installed = & rustup toolchain list
if (-not ($installed -match [regex]::Escape($toolchain))) {
    Invoke-Native rustup @('toolchain', 'install', $toolchain, '--profile', 'minimal')
}
$manifest = Join-Path $library 'Cargo.toml'
if ($Test) {
    Invoke-Native cargo @("+$toolchain", 'test', '--release', '--locked', '--manifest-path', $manifest, '-p', 'mapper-stream', '-p', 'rage-formats', '-p', 'rage-rpf', '--lib', '--bins')
}
Invoke-Native cargo @("+$toolchain", 'build', '--release', '--locked', '--manifest-path', $manifest, '-p', 'mapper-stream')
$target = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $library 'target' }
$folder = Split-Path -Parent $Output
if ($folder) { [void](New-Item -ItemType Directory -Force -Path $folder) }
Copy-Item -LiteralPath (Join-Path $target 'release\mapper-stream.exe') -Destination $Output
Get-FileHash -LiteralPath $Output -Algorithm SHA256
