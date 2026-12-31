"""Build the streaming module from source. Reuse unchanged, pinned runtime dependencies."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]
KIT = "Kit-Props-Custom-VODKA/"
DEV_LOADER = "CC5F27A0374375ED8FC7B449483FFFD449BC267B4F23A9E9A430274620DBB43E"
VERSION = "3.6.0"

def sha(blob):
    return hashlib.sha256(blob).hexdigest().upper()

def build_loader(sdk, work):
    work.mkdir(parents=True, exist_ok=False)
    with zipfile.ZipFile(sdk) as z:
        for name in ("SDK/inc/main.h", "SDK/inc/nativecaller.h", "SDK/inc/natives.h",
                     "SDK/inc/types.h", "SDK/lib/ViceHook.lib"):
            z.extract(name, work)
    for name in ("MapLoader.cpp", "MapRuntime.h", "MapRuntimePackage.h", "WorldProbeNatives.h",
                 "NacreLights.h", "MapRuntimeTests.cpp"):
        shutil.copyfile(ROOT / "tools/maploader" / name, work / name)
    # Locate MSVC on a developer PC or the GitHub-hosted Windows image.
    locate = Path(os.environ["ProgramFiles(x86)"]) / "Microsoft Visual Studio/Installer/vswhere.exe"
    inst = subprocess.check_output([locate, "-latest", "-products", "*", "-requires",
        "Microsoft.VisualStudio.Component.VC.Tools.x86.x64", "-property", "installationPath",
        "-utf8"], encoding="utf-8").strip()
    vc = Path(inst) / "VC/Auxiliary/Build/vcvars64.bat"
    if not inst or not vc.is_file():
        raise RuntimeError("Visual Studio with the x64 C++ build tools is required")
    common = "cl.exe /nologo /std:c++20 /EHsc /O2 /MT /utf-8 /DNOMINMAX"
    lines = ['call "%MAPPER_VCVARS%" >nul',
             common + r" /ISDK\inc /LD MapLoader.cpp SDK\lib\ViceHook.lib /link /OUT:MapLoader.asi /Brepro",
             common + " MapRuntimeTests.cpp /Fe:MapRuntimeTests.exe", r".\MapRuntimeTests.exe"]
    (work / "compile.cmd").write_text("\nif errorlevel 1 exit /b 1\n".join(lines) + "\n",
                                      encoding="ascii", newline="\r\n")
    subprocess.run(["cmd.exe", "/d", "/c", r".\compile.cmd"], cwd=work, check=True,
                   env={**os.environ, "MAPPER_VCVARS": str(vc)})
    return (work / "MapLoader.asi").read_bytes()

def native_tool(path):
    """The tool of the 3.3.0 package knows neither plots nor .zmap and .zdd files: it is never shipped again."""
    blob = Path(path).read_bytes() if path else b""
    if blob[:2] != b"MZ" or b"clear-plot" not in blob or b"inspect-plot" not in blob:
        raise RuntimeError("Build tools/facade-native from this checkout and pass it with --facade-native")
    return blob

def stream_tool(path):
    """The tool that reads the game's models for the editor. The one of the 3.3.0 package writes a format it no longer reads."""
    blob = Path(path).read_bytes() if path else b""
    if blob[:2] != b"MZ" or b"--library" not in blob or b"library-models.json" not in blob:
        raise RuntimeError("Build mapper-stream from this checkout and pass it with --mapper-stream")
    return blob

def make_kit(deps, stage, facade_native, mapper_stream):
    native = native_tool(facade_native)
    stream = stream_tool(mapper_stream)
    loader = build_loader(deps["vicehook-sdk.zip"], stage / "native")
    files = {}
    with zipfile.ZipFile(deps["mapper-runtime.zip"]) as z:
        # Keep the native dependencies and licence notices, never the older editor or scripts.
        for path in z.namelist():
            if path.startswith((KIT + "bin/", KIT + "licences/")) or path in (
                KIT + "kenney-box.glb", "gta6mapper/data/kenney-box.glb"):
                if not path.endswith("/"):
                    files[path] = z.read(path)
    for script in ("prepare-kenney-lods.mjs", "prepare-kenney-bench.mjs"):
        files[KIT + script] = (ROOT / "scripts" / script).read_bytes()
    for name in ("Aller-au-prop.ps1", "Commun.ps1", "Confirmer-Profil.ps1", "Lancer.ps1",
                 "Preparer.ps1", "Streaming.ps1", "Vodka091.ps1", "composants-091.json",
                 "README.md", "bucket.glb", "kenney-200-mapper.json", "signpost.glb"):
        files[KIT + name] = (ROOT / KIT / name).read_bytes()
    path = KIT + "Streaming.ps1"
    if files[path].count(DEV_LOADER.encode()) != 1:
        raise RuntimeError("Cannot pin the newly compiled MapLoader")
    files[path] = files[path].replace(DEV_LOADER.encode(), sha(loader).encode())
    files[KIT + "bin/stream/MapLoader.asi"] = loader
    for name in ("bin/facade-native.exe", "bin/stream/facade-native.exe"):
        if KIT + name not in files:
            raise RuntimeError(f"Missing from the runtime package: {name}")
        files[KIT + name] = native
    print("facade-native SHA-256", sha(native))
    files["tools/mapper-stream-7.exe"] = stream
    print("mapper-stream SHA-256", sha(stream))
    files[KIT + "SHA256SUMS.txt"] = "".join(
        f"{sha(data)}  {name[len(KIT):]}\n" for name, data in sorted(files.items())
        if name.startswith(KIT + "bin/")).encode("ascii")
    print("MapLoader SHA-256", sha(loader))
    return files

def write_zip(path, files):
    with zipfile.ZipFile(path, "x", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for key, data in sorted(files.items()):
            if ".." in key or "\\" in key or ":" in key or key.startswith("/"):
                raise RuntimeError(key)
            entry = zipfile.ZipInfo(key, (2000,1,1,0,0,0))
            z.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)

def package_windows(folder, binary, payload):
    docs = {name: (ROOT / name).read_bytes() for name in (
        "docs/26_GUIDE_EXPORT_VODKA.md", "docs/28_VODKA_091.md", "docs/29_VIDER_UNE_PARCELLE.md",
        "docs/30_TERRAFORMING.md",
        "docs/images/guide-export-vodka/confirmation-export.png", "docs/images/guide-export-vodka/menu-export.png",
        "scripts/launch-prop-mapping.ps1")}
    kit = {k:v for k,v in payload.items() if k.startswith(KIT)}
    write_zip(folder / f"Kit-Props-Custom-VODKA-{VERSION}.zip", {**kit, **docs,
              "LISEZ-MOI.md": docs["docs/28_VODKA_091.md"]})
    app = {**payload, **docs, "LISEZ-MOI.md": (ROOT / "README.md").read_bytes(),
           "build/GTA6Mapper.exe": binary.read_bytes(), "build/GTA6Mapper.pck": binary.with_suffix(".pck").read_bytes(),
           "Lancer le Mapper.bat": (ROOT / "Lancer le mappeur compile.bat").read_bytes(),
           "Jouer avec le mapping.bat": (ROOT / "Jouer avec le mapping.bat").read_bytes()}
    write_zip(folder / f"GTA6-Mapper-Windows-{VERSION}.zip", app)
