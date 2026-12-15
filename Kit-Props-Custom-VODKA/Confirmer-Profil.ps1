param(
    [Parameter(Mandatory)][int] $PortId,
    [Parameter(Mandatory)][string] $Port,
    [Parameter(Mandatory)][string] $Ffmpeg,
    [Parameter(Mandatory)][string] $Journal,
    [Parameter(Mandatory)][string] $JournalMapping,
    [Parameter(Mandatory)][long] $PositionJournalMapping,
    [ValidateRange(15, 900)][int] $DelaiSecondes = 600
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics.Imaging, ContentType = WindowsRuntime]
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and $_.GetParameters().Length -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1
$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
if (!$engine) { throw 'Installe une langue de reconnaissance de texte Windows pour le démarrage automatique.' }

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class MapperStartupKeyboard {
    [StructLayout(LayoutKind.Sequential)] struct Keyboard {
        public ushort Key, Scan;
        public uint Flags, Time;
        public UIntPtr Extra;
    }
    [StructLayout(LayoutKind.Sequential)] struct Mouse {
        public int X, Y;
        public uint Data, Flags, Time;
        public UIntPtr Extra;
    }
    [StructLayout(LayoutKind.Explicit)] struct Payload {
        [FieldOffset(0)] public Keyboard Key;
        [FieldOffset(0)] public Mouse Mouse;
    }
    [StructLayout(LayoutKind.Sequential)] struct Input {
        public uint Type;
        public Payload Data;
    }
    [StructLayout(LayoutKind.Sequential)] struct Message {
        public IntPtr Window;
        public uint Id;
        public UIntPtr WParam;
        public IntPtr LParam;
        public uint Time;
        public int X, Y;
        public uint Private;
    }
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr window);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint first, uint second, bool attach);
    [DllImport("user32.dll")] static extern bool PeekMessageW(out Message message, IntPtr window, uint minimum, uint maximum, uint remove);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, Input[] events, int size);

    static bool SendKey(ushort scan, uint flags) {
        var command = new Input { Type = 1, Data = new Payload { Key = new Keyboard { Scan = scan, Flags = flags } } };
        return SendInput(1, new[] { command }, Marshal.SizeOf(typeof(Input))) == 1;
    }

    public static bool Focus(IntPtr window, uint process, out bool recovered) {
        recovered = false;
        if (!Owns(window, process)) return false;
        if (GetForegroundWindow() == window) return true;
        if (SetForegroundWindow(window) && WaitForFocus(window, process)) return true;

        var foreground = GetForegroundWindow();
        if (foreground == window) return true;
        if (ConfirmKeyDown()) return false;
        uint owner;
        var foregroundThread = GetWindowThreadProcessId(foreground, out owner);
        var callerThread = GetCurrentThreadId();
        if (foregroundThread == 0 || foregroundThread == callerThread) return false;

        // Create the caller's message queue before briefly sharing the active input queue.
        Message message;
        PeekMessageW(out message, IntPtr.Zero, 0, 0, 0);
        if (!AttachThreadInput(callerThread, foregroundThread, true)) return false;
        try {
            if (!Owns(window, process) || GetForegroundWindow() != foreground) return false;
            BringWindowToTop(window);
        } finally { AttachThreadInput(callerThread, foregroundThread, false); }
        recovered = WaitForFocus(window, process);
        return recovered;
    }

    static bool WaitForFocus(IntPtr window, uint process) {
        for (int attempt = 0; attempt < 5 && GetForegroundWindow() != window; ++attempt) Thread.Sleep(100);
        return Owns(window, process) && GetForegroundWindow() == window;
    }

    public static bool Owns(IntPtr window, uint process) {
        uint owner;
        return window != IntPtr.Zero && GetWindowThreadProcessId(window, out owner) != 0 && owner == process;
    }

    public static bool Confirm(IntPtr window, uint process, bool shiftKey) {
        if (!Owns(window, process) || GetForegroundWindow() != window) return false;
        if (ConfirmKeyDown()) return false;
        ushort scan = shiftKey ? (ushort)0x2a : (ushort)0x1c;
        if (GetForegroundWindow() != window || !SendKey(scan, 0x0008)) return false;
        try { Thread.Sleep(125); }
        finally { if (!SendKey(scan, 0x000a)) throw new InvalidOperationException("Startup key release failed."); }
        return true;
    }

    static bool ConfirmKeyDown() {
        foreach (var key in new[] { 0x10, 0x11, 0x12, 0x5b, 0x5c, 0x0d }) {
            if ((GetAsyncKeyState(key) & 0x8000) != 0) return true;
        }
        return false;
    }
}
'@

function Await-Windows($Operation, [type] $ResultType) {
    $task = $asTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    return $task.GetAwaiter().GetResult()
}

function Get-TexteAccueil([string] $Image) {
    $item = Await-Windows ([Windows.Storage.StorageFile]::GetFileFromPathAsync($Image)) ([Windows.Storage.StorageFile])
    $stream = Await-Windows ($item.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
    try {
        $decoder = Await-Windows ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
        $bitmap = Await-Windows ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
        try {
            $result = Await-Windows ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
            return $result.Text
        } finally { $bitmap.Dispose() }
    } finally { $stream.Dispose() }
}

function Test-NouveauMapping {
    if (!(Test-Path -LiteralPath $JournalMapping -PathType Leaf)) { return $false }
    $stream = [IO.File]::Open($JournalMapping, 'Open', 'Read', [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
    try {
        if ($stream.Length -lt $PositionJournalMapping) { $script:PositionJournalMapping = 0 }
        [void]$stream.Seek([Math]::Max($PositionJournalMapping, $stream.Length - 32768), 'Begin')
        $reader = [IO.StreamReader]::new($stream)
        try { return $reader.ReadToEnd() -match 'MapLoader v\d+: export loaded: \d+ additions' }
        finally { $reader.Dispose() }
    } finally { $stream.Dispose() }
}

function Ecrire-Attente([string] $Message) {
    $ligne = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $Message
    Add-Content -LiteralPath $Journal -Value $ligne -Encoding UTF8
    Write-Output $ligne
}

$process = Get-Process -Id $PortId
if ($process.Path -ne $Port) { throw 'Le PID ne correspond pas au VODKA vérifié.' }
$clock = [Diagnostics.Stopwatch]::StartNew()
$capture = [IO.Path]::ChangeExtension($Journal, '.capture.png')
$evidence = [IO.Path]::ChangeExtension($Journal, '.profil.png')
$previousWindow = [IntPtr]::Zero
$confirmations = 0
$nextInput = 0.0
$envoyes = 0
$disparitions = 0
$indication = ''
$defilements = 0
$ecranPrecedent = ''
Ecrire-Attente 'Attente du sélecteur de profil VODKA.'
try {
    while ($clock.Elapsed.TotalSeconds -lt $DelaiSecondes) {
        $process.Refresh()
        if ($process.HasExited) { throw 'VODKA a quitté le jeu pendant le démarrage.' }
        if (Test-NouveauMapping) {
            Ecrire-Attente "Le jeu a chargé le mapping. Confirmations de profil : $envoyes. Confirmations de réglage initial : $defilements."
            return
        }
        $window = $process.MainWindowHandle
        if (![MapperStartupKeyboard]::Owns($window, $PortId)) {
            Start-Sleep -Seconds 2
            continue
        }
        if ($window -ne $previousWindow) { $confirmations = 0; $disparitions = 0; $previousWindow = $window }
        [IO.File]::Delete($capture)
        $source = "gfxcapture=hwnd=${window}:capture_cursor=0:max_framerate=10,hwdownload,format=bgra"
        $argv = @('-y', '-nostdin', '-loglevel', 'quiet', '-f', 'lavfi', '-i', $source, '-vf', 'scale=1600:-1', '-frames:v', '1', ('"' + $capture + '"'))
        $grab = Start-Process -FilePath $Ffmpeg -ArgumentList $argv -PassThru -WindowStyle Hidden
        try {
            if (!$grab.WaitForExit(6500)) {
                try { $grab.Kill() } catch [InvalidOperationException] { if (!$grab.HasExited) { throw } }
                [void]$grab.WaitForExit(1000)
                $confirmations = 0
                continue
            }
            if ($grab.ExitCode -ne 0 -or !(Test-Path -LiteralPath $capture -PathType Leaf)) { $confirmations = 0; Start-Sleep -Seconds 2; continue }
        } finally { $grab.Dispose() }

        $texte = Get-TexteAccueil $capture
        $profil = $texte -match '(?:s[ée]lecteur de profil|profile selector|select profile)' -and $texte -match '\bplayer\b'
        $continuer = $texte -match '\b(?:continuer|continue)\b'
        $navigation = $continuer -and $texte -match '(?:exp[ée]rience de navigation|navigation experience)' -and
            $texte -match '(?:boussole|compass|mini[ -]?carte|minimap)'
        $interface = $continuer -and $texte -match "(?:taille de l['’]?interface|hud size|interface size)" -and
            $texte -match '(?:par d[ée]faut|default)'
        $ecran = if ($profil) { 'profil' } elseif ($navigation) { 'navigation' } elseif ($interface) { 'interface' } else { '' }
        $reglage = $navigation -or $interface
        if ($ecran -ne $ecranPrecedent) {
            $confirmations = 0
            $ecranPrecedent = $ecran
        }
        if (!$ecran) {
            $confirmations = 0
            if ($envoyes -and ++$disparitions -eq 2) { Ecrire-Attente 'Attente du chargement du mapping.' }
        } else {
            $disparitions = 0
            $confirmations++
            if ($confirmations -eq 2 -and $indication -ne $ecran) {
                $indication = $ecran
                if ($reglage) {
                    $image = [IO.Path]::ChangeExtension($Journal, ".$ecran.png")
                    Ecrire-Attente "Réglage initial reconnu dans VODKA ($ecran)."
                } else {
                    $image = $evidence
                    Ecrire-Attente 'Sélecteur de profil reconnu dans la fenêtre du jeu.'
                }
                [IO.File]::Copy($capture, $image, $true)
            }
            if ($confirmations -ge 2 -and $clock.Elapsed.TotalSeconds -ge $nextInput) {
                $nextInput = $clock.Elapsed.TotalSeconds + 10
                $premierPlanRetabli = $false
                if (![MapperStartupKeyboard]::Focus($window, $PortId, [ref]$premierPlanRetabli)) {
                    $shell = New-Object -ComObject WScript.Shell
                    try { [void]$shell.AppActivate($PortId) } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) }
                    Start-Sleep -Milliseconds 250
                }
                if ([MapperStartupKeyboard]::Confirm($window, $PortId, $reglage)) {
                    $confirmations = 0
                    if ($premierPlanRetabli) { Ecrire-Attente 'Windows a rétabli le premier plan pour VODKA.' }
                    if ($reglage) {
                        $defilements++
                        Ecrire-Attente "Réglage par défaut confirmé avec Maj dans VODKA ($ecran)."
                    } else {
                        $envoyes++
                        Ecrire-Attente 'Entrée envoyée uniquement à la fenêtre VODKA.'
                    }
                } else { Ecrire-Attente 'Fenêtre VODKA indisponible pour la confirmation.' }
            }
        }
        Start-Sleep -Seconds 2
    }
    throw "Le démarrage automatique n’a pas confirmé le chargement du mapping. Journal $Journal"
} finally {
    [IO.File]::Delete($capture)
    $process.Dispose()
}
