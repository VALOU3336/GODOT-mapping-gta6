# Compile facade-native depuis ce dépôt et la révision publique d’OpenRage qu’il utilise (licence MIT).
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Output, [switch]$Test)
$ErrorActionPreference = 'Stop'
$revision = '5f5c0d5dd4e38c6938434a289377b9694ededafc'
$toolchain = '1.98.1-x86_64-pc-windows-msvc'
$tools = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\tools')).Path
$library = Join-Path $tools 'openrage-facade-src'
$manifest = Join-Path $tools 'facade-native\Cargo.toml'

function Invoke-Native([string]$Program, [string[]]$Arguments) {
    # Windows PowerShell turns what a program writes on its error stream into errors.
    $ErrorActionPreference = 'Continue'
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program $($Arguments -join ' ') : code $LASTEXITCODE" }
}

if (Test-Path -LiteralPath $Output) { throw "Choisis un fichier encore inexistant : $Output" }
if (-not (Test-Path -LiteralPath $library)) {
    Invoke-Native git @('init', '--quiet', $library)
    Invoke-Native git @('-C', $library, 'config', 'core.autocrlf', 'false')
    Invoke-Native git @('-C', $library, 'fetch', '--quiet', '--depth', '1', 'https://github.com/ragetools/openrage.git', $revision)
    Invoke-Native git @('-C', $library, 'checkout', '--quiet', '--detach', $revision)
    Invoke-Native git @('-C', $library, 'apply', (Join-Path $tools 'openrage-facade.patch'))
}
$found = & git -C $library rev-parse HEAD
if ($found -ne $revision) { throw "Révision inattendue dans $library : $found" }

$installed = & rustup toolchain list
if (-not ($installed -match [regex]::Escape($toolchain))) {
    Invoke-Native rustup @('toolchain', 'install', $toolchain, '--profile', 'minimal')
}
if ($Test) { Invoke-Native cargo @("+$toolchain", 'test', '--release', '--locked', '--manifest-path', $manifest) }
Invoke-Native cargo @("+$toolchain", 'build', '--release', '--locked', '--manifest-path', $manifest)
$target = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $tools 'facade-native\target' }
$folder = Split-Path -Parent $Output
if ($folder) { [void](New-Item -ItemType Directory -Force -Path $folder) }
Copy-Item -LiteralPath (Join-Path $target 'release\facade-native.exe') -Destination $Output
Get-FileHash -LiteralPath $Output -Algorithm SHA256
