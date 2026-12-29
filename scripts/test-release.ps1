# Windows distribution smoke test, no game installation required.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Artifacts, [Parameter(Mandatory)][string]$Stage)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $Stage) { throw "Use a fresh test directory: $Stage" }
$Artifacts = (Resolve-Path -LiteralPath $Artifacts).Path
$Stage = [IO.Directory]::CreateDirectory($Stage).FullName
$app = Join-Path $Stage 'Windows'
$kit = Join-Path $Stage 'Kit'
[IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $Artifacts 'GTA6-Mapper-Windows-3.4.0.zip'),$app)
[IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $Artifacts 'Kit-Props-Custom-VODKA-3.4.0.zip'),$kit)

foreach ($base in @($app,$kit)) {
    $package = Join-Path $base 'Kit-Props-Custom-VODKA'
    . (Join-Path $package 'Commun.ps1')
    foreach ($line in (Get-Content -LiteralPath "$package/SHA256SUMS.txt")) {
        if ($line -cnotmatch '^([0-9A-F]{64})  (bin/[\w./-]+)$' -or $line.Contains('..')) { throw $line }
        Assert-ComposantStreaming (Join-Path $package $Matches[2]) $Matches[1]
    }
    foreach ($mod in $ModulesStreaming.Values) {
        Assert-ComposantStreaming (Join-Path "$package/bin/stream" $mod[0]) $mod[1]
    }
    Assert-ComposantStreaming "$package/composants-091.json" 'A080D0C15AC8CD435D7F5CDDA7AD7A9FFD9496BE85169C6FF37FD89CC40FD2F7'
    $h = ($VersionsPortStreaming.Keys | Where-Object { $VersionsPortStreaming[$_].version -eq '0.9.1' })
    if (!(Test-Vodka091 $h) -or $VersionsPortStreaming[$h].facades) { throw 'Incorrect port profile' }
    foreach ($f in (Get-ChildItem -LiteralPath $base -Filter '*.ps1' -Recurse)) {
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($f.FullName,[ref]$null,[ref]$errors)
        if ($errors.Count) { throw $errors[0] }
    }
    if (Get-ChildItem -LiteralPath $base -File -Recurse | Where-Object {
        $_.Extension -in '.rpf','.rpfmod','.rmp','.zdr','.zdd','.zbn','.zmap','.ztyp' -or
        $_.Name -in 'vodka.exe','vodka-launcher.exe','launcher-config.json','settings.ini','settings.xml','bindings.ini'
    }) { throw 'Unexpected local game data in ZIP.' }
}

$env:GTA6_MAPPER_SMOKE='1'
$env:GTA6_GAME_DIR=''
$env:GTA6_VODKA_EXE=''
$env:USERPROFILE=$env:HOME="$Stage\User"
$env:APPDATA="$Stage\User\AppData\Roaming"
$env:LOCALAPPDATA="$Stage\User\AppData\Local"
$env:TEMP=$env:TMP=$env:TMPDIR="$Stage\Temp"
foreach ($folder in @($env:APPDATA,$env:LOCALAPPDATA,$env:TEMP)) {
    [void][IO.Directory]::CreateDirectory($folder)
}
$log = Join-Path $Stage 'split.log'
$exe = Join-Path $app 'build/GTA6Mapper.exe'
if (!(Test-Path -LiteralPath "$app/build/GTA6Mapper.pck")) { throw 'Missing external pack' }
$flags = @('--headless','--log-file',('"' + $log + '"'),'--','--no-live','--verify-portable','--first-run-en','--expect-en','--fixture')
$p = Start-Process -FilePath $exe -WorkingDirectory $app -WindowStyle Hidden -ArgumentList $flags -PassThru
if (!$p.WaitForExit(90000)) { $p.Kill(); throw 'Editor timed out' }
$text = Get-Content -LiteralPath $log -Raw
if ($p.ExitCode -ne 0 -or $text -notmatch 'PORTABLE SMOKE .*"ok":true' -or $text -match 'SCRIPT ERROR') { throw $text }
Write-Output 'Split EXE/PCK, kit hashes, port profile, synthetic sector and placement export passed.'
