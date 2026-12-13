[CmdletBinding()]
param([Parameter(Mandatory)] [string] $DossierEssai)

. (Join-Path $PSScriptRoot 'Commun.ps1')
$trial = (Resolve-Path -LiteralPath $DossierEssai).Path
$config = Get-Content -Raw -LiteralPath (Join-Path $trial 'essai.json') | ConvertFrom-Json
if ($config.schema -ne 1) { throw 'Bac incompatible.' }
$port = Assert-Vodka $config.vodka
$session = @(Get-CimInstance Win32_Process -Filter "Name='vodka.exe'" | Where-Object {
    $_.ExecutablePath -eq $port -and $_.CommandLine.Contains((Join-Path $trial 'resources/game_scarlett_master.exe').Replace('/', '\'))
})
if ($session.Count -ne 1) { throw 'Lance ce bac avec Lancer.ps1 et charge le mode Histoire.' }
$row = Get-Content -LiteralPath (Join-Path $trial 'mapping.rmp') | Select-Object -Skip 1 -First 1
if ($row -notmatch '^A kenney_kit 7093332492623251408 (-?\d+\.\d+) (-?\d+\.\d+) (-?\d+\.\d+) \d+\.\d+ 0 prop_barrier_windsock_01a$') {
    throw 'Placement de test non reconnu.'
}
$invariant = [Globalization.CultureInfo]::InvariantCulture
$x = ([double]::Parse($Matches[1], $invariant) + 2.0).ToString('0.000', $invariant)
$y = $Matches[2]
$z = ([double]::Parse($Matches[3], $invariant) + 0.6).ToString('0.000', $invariant)
$console = Join-Path $trial 'modules/ViceConsole.run'
$stage = Join-Path $trial ('console-' + (Get-Date -Format 'yyyyMMddHHmmssfff') + '.run')
[IO.File]::WriteAllLines($stage, @('# Aller pres de la caisse Kenney', "SET_ENTITY_COORDS me $x $y $z false false false false -1.0"), [Text.Encoding]::ASCII)
[IO.File]::Move($stage, $console)
Start-Sleep -Seconds 4
if (Test-Path -LiteralPath $console) { [IO.File]::Move($console, $stage) }
