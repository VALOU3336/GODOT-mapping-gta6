param([switch]$Tester)

$ErrorActionPreference = 'Stop'

$project = Join-Path $PSScriptRoot 'gta6mapper'
$godot = Join-Path $PSScriptRoot 'tools/godot/Godot_v4.3-stable_win64_console.exe'
$template = Join-Path $PSScriptRoot 'tools/godot/templates/windows_release_x86_64.exe'
$build = Join-Path $PSScriptRoot 'build'
$exe = Join-Path $build 'GTA6Mapper.exe'
$pack = Join-Path $build 'GTA6Mapper.pck'

foreach ($file in @($godot, $template, (Join-Path $project 'project.godot'))) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "Fichier manquant : $file"
    }
}

New-Item -ItemType Directory -Path $build -Force | Out-Null

Write-Host 'Import des ressources Godot...'
& $godot --headless --path $project --editor --import
if ($LASTEXITCODE -ne 0) { throw "Echec de l'import Godot ($LASTEXITCODE)." }

if ($Tester) {
    foreach ($test in @('runtime_export', 'custom_prop_library', 'custom_prop_size', 'prop_bundle_geometry', 'folder_export', 'plot_clearing', 'shell_workflow', 'terrain', 'terrain_ui', 'model_file')) {
        Write-Host "Verification - $test"
        & $godot --headless --path $project --script "res://tests/$test.gd" -- --test-mode --no-live
        if ($LASTEXITCODE -ne 0) { throw "Echec des tests $test ($LASTEXITCODE)." }
    }
}

Write-Host 'Export Windows x64...'
& $godot --headless --path $project --export-release 'GTA6 Mapping' $exe
if ($LASTEXITCODE -ne 0) { throw "Echec de l'export Windows ($LASTEXITCODE)." }
Get-Item -LiteralPath $exe, $pack | Select-Object Name, Length
Write-Host "Compilation terminee. Fichiers dans $build"
