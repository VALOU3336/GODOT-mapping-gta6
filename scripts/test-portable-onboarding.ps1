param([Parameter(Mandatory=$true)][string]$Binary,[Parameter(Mandatory=$true)][string]$Stage,[switch]$HeadlessOnly)
$ErrorActionPreference='Stop'
$root=(New-Item -ItemType Directory -Path $Stage).FullName
$only=Join-Path $root 'exe-seul'
New-Item -ItemType Directory -Path $only | Out-Null
$exe=Join-Path $only 'GTA 6 Mapper.exe'
Copy-Item -LiteralPath (Resolve-Path -LiteralPath $Binary).Path -Destination $exe
$env:PATH="$env:WINDIR\System32;$env:WINDIR"
$env:GTA6_MAPPER_SMOKE='1'
$env:GTA6_GAME_DIR=''
$env:GTA6_VODKA_EXE=''
function Profile([string]$name) {
    $base=Join-Path $root $name
    $env:APPDATA=Join-Path $base 'Roaming'
    $env:LOCALAPPDATA=Join-Path $base 'Local'
    $env:TEMP=Join-Path $base 'Temp'
    $env:TMP=$env:TEMP
    New-Item -Force -ItemType Directory $env:APPDATA,$env:LOCALAPPDATA,$env:TEMP | Out-Null
    Join-Path $env:APPDATA 'Godot\app_userdata\GTA6 Mapper\language.cfg'
}
function Case([string]$name,[string[]]$flags,[switch]$Headless) {
    $log=Join-Path $root ($name+'.log')
    $args=@('--log-file',('"' + $log + '"'),'--','--no-live','--verify-portable')+$flags
    if($Headless -or $HeadlessOnly){$args=@('--headless')+$args}
    $p=Start-Process -FilePath $exe -WorkingDirectory $only -ArgumentList $args -PassThru -WindowStyle Hidden
    if(-not $p.WaitForExit(55000)){Stop-Process -Id $p.Id; throw "Timeout $name"}
    Write-Output "CASE $name ($($p.ExitCode))"
    if(!(Test-Path -LiteralPath $log)){throw "No log for $name"}
    $report=Get-Content -LiteralPath $log
    $report | Select-String -Pattern 'FIRST-RUN|PORTABLE SMOKE|Vulkan|SCRIPT ERROR'
    if($p.ExitCode -ne 0){$report;throw "Failed $name"}
    if($name -eq 'chooser' -or $name -eq 'unconfirmed'){
        if(!($report -match 'FIRST-RUN CHOOSER')){throw "No actual chooser: $name"}
    } else {
        if(!($report -match 'PORTABLE SMOKE .*"ok":true')){throw "No editor verification: $name"}
    }
    if($name -like 'choose-*' -and !($report -match 'FIRST-RUN SETTINGS')){throw "No settings verification: $name"}
}
$cfg=Profile 'profile-en'
Case 'chooser' @('--expect-chooser')
if(Test-Path -LiteralPath $cfg){throw 'First screen wrote a preference'}
Case 'choose-en' @('--first-run-en','--expect-en','--fixture')
if(!(Get-Content -LiteralPath $cfg | Select-String 'language="en"')){throw 'Wrong saved EN locale'}
Case 'restart-en' @('--expect-en','--expect-cached')

$cfg=Profile 'profile-fr'
Case 'choose-fr' @('--first-run-fr')
if(!(Get-Content -LiteralPath $cfg | Select-String 'language="fr"')){throw 'Wrong saved FR locale'}
Case 'restart-fr' @()

foreach($value in @('en','fr')){
    $cfg=Profile ('old-explicit-'+$value)
    New-Item -ItemType Directory -Force (Split-Path -Parent $cfg) | Out-Null
    [IO.File]::WriteAllText($cfg,("[interface]"+[char]10+'language="'+$value+'"'+[char]10),[Text.UTF8Encoding]::new($false))
    $saved=(Get-FileHash -LiteralPath $cfg).Hash
    $flags=@()
    if($value -eq 'en'){$flags+=@('--expect-en')}
    Case ('migration-'+$value) $flags
    if((Get-FileHash -LiteralPath $cfg).Hash -ne $saved){throw 'Explicit old preference changed'}
}
$cfg=Profile 'old-unconfirmed'
New-Item -ItemType Directory -Force (Split-Path -Parent $cfg) | Out-Null
[IO.File]::WriteAllText($cfg,"[interface]"+[char]10+'language="fr"'+[char]10+'confirmed=false'+[char]10,[Text.UTF8Encoding]::new($false))
$saved=(Get-FileHash -LiteralPath $cfg).Hash
Case 'unconfirmed' @('--expect-chooser','--expect-unconfirmed')
if((Get-FileHash -LiteralPath $cfg).Hash -ne $saved){throw 'Viewing the chooser changed the unconfirmed preference'}

$cfg=Profile 'automation'
Case 'headless-fresh' @('--expect-unset') -Headless
if(Test-Path -LiteralPath $cfg){throw 'Headless startup wrote a preference'}
Case 'settings-fr-en' @('--switch-en') -Headless
Case 'settings-restart' @('--expect-en') -Headless

$contents=@(Get-ChildItem -LiteralPath $only -Force)
if($contents.Length -ne 1 -or $contents[0].Name -ne 'GTA 6 Mapper.exe'){throw 'Not a single-file install'}
$hash=(Get-FileHash -LiteralPath $exe).Hash
Write-Output "ALL ONBOARDING CHECKS PASSED $hash"
