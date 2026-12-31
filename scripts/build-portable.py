"""Build the standalone Windows Mapper from this checkout and verified upstream packages.
Uses pinned runtime tools from the 3.3.0 release. No game files or VODKA binaries.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import zipfile

from release_kit import make_kit, native_tool, package_windows, stream_tool
from portable_inputs import FILES, verified, hash_path
from mapper_windows_icon import icon_images, replace as set_windows_icon, verify as verify_windows_icon

ROOT = Path(__file__).resolve().parents[1]
# Microsoft runtime files are not included. Install Microsoft's own x64
# redistributable when the Windows machine does not already have it.
PY_FILES = frozenset(("python3.dll", "python314.dll", "python.exe", "python314.zip", "python314._pth",
    "LICENSE.txt", "pyexpat.pyd", "select.pyd", "unicodedata.pyd", "_bz2.pyd", "_ctypes.pyd", "_decimal.pyd",
    "_elementtree.pyd", "_hashlib.pyd", "_lzma.pyd", "_socket.pyd", "_ssl.pyd", "_zstd.pyd", "libcrypto-3.dll",
    "libffi-8.dll", "libssl-3.dll"))
OPENRAGE_FILES = frozenset(("openrage.exe", "LICENSE", "LICENSE-AGPL-3.0", "NOTICE.md", "README.md", "THIRD_PARTY_LICENSES.md"))
VICERPF_FILES = frozenset(("vicerpf.exe", "vicerpf_mods.dll", "LICENSE", "README.md", "THIRD_PARTY_NOTICES.md"))
OPEN_ROOT = "openrage-v0.8.0-windows-x86_64/"
VICE_ROOT = "vicerpf-v0.3.0-windows-x64/"
TESTS = ("runtime_export", "custom_prop_library", "custom_prop_size", "prop_bundle_geometry", "folder_export", "plot_clearing",
    "shell_workflow", "terrain", "terrain_ui", "model_file")
EPOCH = (2000, 1, 1, 0, 0, 0)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def select(deps, archive_file, prefix, names, destination):
    with zipfile.ZipFile(deps[archive_file]) as archive:
        return {destination + name: archive.read(prefix + name) for name in sorted(names)}

def prepare_godot(deps, stage):
    for relative in ("tools/godot/templates", "scripts", "build"):
        (stage / relative).mkdir(parents=True, exist_ok=True)
    godot = stage / "tools/godot/Godot_v4.3-stable_win64_console.exe"
    release = stage / "tools/godot/templates/windows_release_x86_64.exe"
    with zipfile.ZipFile(deps["Godot_v4.3-stable_win64.exe.zip"]) as source:
        for name in (godot.name, "Godot_v4.3-stable_win64.exe"):
            with source.open(name) as a, godot.with_name(name).open("wb") as w:
                shutil.copyfileobj(a,w,1024 * 1024)
    with zipfile.ZipFile(deps["Godot_v4.3-stable_export_templates.tpz"]) as source:
        with source.open("templates/" + release.name) as a, release.open("wb") as w:
            shutil.copyfileobj(a,w,1024 * 1024)
    return godot, release

def pack(deps, stage, facade_native, mapper_stream):
    mapper = {
        file: (ROOT / file).read_bytes() for file in (
            "tools/mapper_assets.py", "scripts/launch-prop-mapping.ps1",
            "docs/27_PORTABLE.md", "docs/28_VODKA_091.md", "docs/29_VIDER_UNE_PARCELLE.md", "docs/30_TERRAFORMING.md", "docs/33_CHARGEMENT.md", "docs/portable-licenses.txt",
        )
    }
    mapper.update(select(deps, "python.zip", "", PY_FILES, "tools/python/"))
    mapper.update(select(deps, "openrage.zip", OPEN_ROOT, OPENRAGE_FILES, "tools/openrage/" + OPEN_ROOT))
    mapper.update(select(deps, "vicerpf.zip", VICE_ROOT, VICERPF_FILES, "tools/vicerpf/" + VICE_ROOT))
    mapper.update({
        "tools/openrage/OpenRAGE-0.8.0-sources.tar.gz": deps["openrage-source.tar.gz"].read_bytes(),
        "licences/Godot-LICENSE.txt": deps["godot-license.txt"].read_bytes(),
        "licences/Godot-COPYRIGHT.txt": deps["godot-copyright.txt"].read_bytes(),
        "licences/ViceMenu-source-MIT.txt": deps["vicemenu-MIT.txt"].read_bytes(),
    })
    mapper.update(make_kit(deps, stage, facade_native, mapper_stream))
    if len(mapper) > 200 or any(len(d) > 110 * 1024 * 1024 for d in mapper.values()):
        raise ValueError("Portable payload exceeds extraction limits")
    for name in mapper:
        if not re.fullmatch(r"[a-zA-Z0-9._/-]+", name) or ".." in name:
            raise RuntimeError(f"Unexpected payload path: {name}")
    target = stage / "gta6mapper/data"
    with zipfile.ZipFile(target / "portable.zip", "w", zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for path, data in sorted(mapper.items()):
            info = zipfile.ZipInfo(path, EPOCH)
            archive.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)
    (target / "portable-index.json").write_text(json.dumps({
        "schema": 1,
        "files": {p: {"size": len(d), "sha256": digest(d)} for p, d in mapper.items()},
    }, sort_keys=True), encoding="utf-8")
    print("Portable payload (" + str(len(mapper)) + " files):")
    print("\n".join(sorted(mapper)))
    return mapper

def configure_icon(stage, release, icon):
    set_windows_icon(release, icon)
    image = max(icon_images(icon), key=lambda entry: (entry[0][0] or 256) * (entry[0][1] or 256))[1]
    if not image.startswith(b"\x89PNG\r\n\x1a\n"): raise ValueError("Largest ICO image must be PNG encoded")
    logo = stage / "gta6mapper/data/portable-window-icon.png"
    logo.write_bytes(image)
    project = stage / "gta6mapper/project.godot"
    cfg = project.read_text(encoding="utf-8")
    assert cfg.count('config/icon="res://icon.svg"') == 1
    project.write_text(cfg.replace('config/icon="res://icon.svg"', 'config/icon="res://data/portable-window-icon.png"'),
                       encoding="utf-8", newline="\n")

def run(godot, stage, env, *args):
    log = subprocess.run([str(godot), "--headless", "--path", str(stage / "gta6mapper"), *args],
                         env=env, cwd=stage, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         encoding="utf-8", errors="replace", timeout=240, check=False)
    print(log.stdout, end="")
    if log.returncode or "SCRIPT ERROR:" in log.stdout or "Failed to load script" in log.stdout:
        raise RuntimeError(f"Godot failed: {args}")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--inputs", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--stage-root", required=True, type=Path)
    parser.add_argument("--facade-native", required=True, type=Path, help="facade-native.exe built from this checkout")
    parser.add_argument("--mapper-stream", required=True, type=Path, help="mapper-stream.exe built from this checkout")
    parser.add_argument("--test", action="store_true")
    parser.add_argument("--icon", type=Path, help="PNG-encoded .ico approved for the distribution in question")
    args = parser.parse_args()
    native_tool(args.facade_native)
    stream_tool(args.mapper_stream)
    output = args.output.resolve()
    if output.suffix.lower() != ".exe" or output.exists():
        raise RuntimeError(f"Output must be a new .exe: {output}")
    output.parent.mkdir(parents=True, exist_ok=True)
    deps = {name: verified(args.inputs.resolve() / name, name) for name in FILES}
    icon = args.icon.resolve() if args.icon else None
    args.stage_root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="mapper-portable-", dir=args.stage_root) as tmp:
        stage = Path(tmp)
        env = os.environ.copy()
        env.pop("GTA6_GAME_DIR", None)
        env.pop("GTA6_VODKA_EXE", None)
        for key in ("APPDATA", "LOCALAPPDATA", "TEMP", "TMP"):
            env[key] = str(stage / key)
            Path(env[key]).mkdir()
        shutil.copytree(ROOT / "gta6mapper", stage / "gta6mapper",
                        ignore=shutil.ignore_patterns(".godot", "cache", "portable.zip", "portable-index.json"))
        godot, release = prepare_godot(deps, stage)
        (godot.parent / "._sc_").touch()
        if icon: configure_icon(stage, release, icon)
        shutil.copy2(ROOT / "scripts/launch-prop-mapping.ps1", stage / "scripts/launch-prop-mapping.ps1")
        payload = pack(deps, stage, args.facade_native, args.mapper_stream)
        binary = stage / "build" / output.name
        run(godot, stage, env, "--editor", "--import")
        if args.test:
            for test in TESTS:
                run(godot, stage, env, "--script", f"res://tests/{test}.gd", "--", "--test-mode", "--no-live")
        split = stage / "build" / "GTA6Mapper.exe"
        if split == binary:
            raise ValueError("Choose a distinct name for the standalone executable")
        run(godot, stage, env, "--export-release", "GTA6 Mapping", str(split))
        if icon: verify_windows_icon(split, icon)
        package_windows(output.parent, split, payload)
        run(godot, stage, env, "--export-release", "GTA6 Mapper Portable", str(binary))
        if not binary.is_file() or binary.with_suffix(".pck").exists():
            raise RuntimeError("Single-file export did not produce an embedded pack.")
        if icon: verify_windows_icon(binary, icon)
        with output.open("xb") as writer, binary.open("rb") as reader:
            shutil.copyfileobj(reader, writer)
        print(f"{output}\n{output.stat().st_size} bytes\nSHA256 {hash_path(output)}")

if __name__ == "__main__":
    main()
