"""Fetch only the official, hash-pinned tools used to build the Windows Mapper."""
from concurrent.futures import ThreadPoolExecutor
import argparse
import hashlib
from pathlib import Path
import shutil
import tempfile
import urllib.request

GODOT = "https://github.com/godotengine/godot-builds/releases/download/4.3-stable/"
FILES = {
    "mapper-runtime.zip": ("https://github.com/VALOU3336/GODOT-mapping-gta6/releases/download/v3.3.0/GTA6-Mapper-Windows-3.3.0.zip",
        "sha256", "81deae91e92171dcb1f9eb87a8fb8ba47bc6e7362df7cb2256b70f01e0d9c70c"),
    "vicehook-sdk.zip": ("https://github.com/0x000NULL/vicehook/releases/download/v0.6.0/ViceHook-0.6.0-windows-x64.zip",
        "sha256", "717fa1bf4f202a6151f2bfa63db7b0345f272ff5436de17c91b3b4b40eaae1f8"),
    "Godot_v4.3-stable_win64.exe.zip": (GODOT + "Godot_v4.3-stable_win64.exe.zip",
        "sha512", "ad09b7e19949327700dfbe64e35880a2a08091c0751277f5cc21b915e5df9b4fe93fb43c50d6bdfb9d16b46168592491aa698e0d2dbe9f92132e163dd77b97e1"),
    "Godot_v4.3-stable_export_templates.tpz": (GODOT + "Godot_v4.3-stable_export_templates.tpz",
        "sha512", "476366caf0fd45a8f24136cf9cf1dc0bc2b96f7c82d53e5f82200b55aefd07b286d283fd6f1ce29e0de70648c5a51d3b12f96c6d4fafd4e8c4878ecda6406d6a"),
    "openrage.zip": ("https://github.com/Two-Play/openRAGE/releases/download/v0.8.0/openrage-v0.8.0-windows-x86_64.zip",
        "sha256", "e02b2d1cba56f36d3cbfbba10378d50c37757dcdf926380ad58faf1cf62a0d92"),
    "openrage-source.tar.gz": ("https://codeload.github.com/Two-Play/openRAGE/tar.gz/refs/tags/v0.8.0",
        "sha256", "1f34190eb8f1b47351f6877fda09ab802c98397c2d02b249728ee0d516bea603"),
    "vicerpf.zip": ("https://github.com/0x000NULL/vicerpf/releases/download/v0.3.0/vicerpf-v0.3.0-windows-x64.zip",
        "sha256", "eaa82d0a23856efae8de40e7335cbbc4cf0713a1d24ab3e43df5c5fd0a247ce4"),
    "python.zip": ("https://www.python.org/ftp/python/3.14.11/python-3.14.11-embed-amd64.zip",
        "sha256", "52b9775fe08eb7344068fb2ea161482cd78fdccbbe921603271cd60aaaec5964"),
    "vicemenu-MIT.txt": ("https://raw.githubusercontent.com/0x000NULL/vicehook/a58b85ddd9b140f86db4effda3e0e1e4b6abf280/LICENSE",
        "sha256", "60427ca4ff6796cbc6cb620ceeca02187f6f4e9db3e92bda7119c59fe9a84201"),
    # Godot's source license and its third-party copyright notices are copied byte for byte.
    "godot-license.txt": ("https://raw.githubusercontent.com/godotengine/godot/4.3-stable/LICENSE.txt",
        "sha256", "b0435e3b3e4e55238f05f4b306f30524a1b2e20147810d436eaa554fa6855c80"),
    "godot-copyright.txt": ("https://raw.githubusercontent.com/godotengine/godot/4.3-stable/COPYRIGHT.txt",
        "sha256", "7d27f1b25c53ccf2304e3dd05ed8e6fc957d3e9be079512fac784b1b6441aecd"),
}

def hash_path(path, algorithm="sha256"):
    with Path(path).open("rb") as f:
        return hashlib.file_digest(f, algorithm).hexdigest()

def verified(path, name):
    _, algorithm, checksum = FILES[name]
    if not path.is_file() or hash_path(path, algorithm) != checksum:
        raise RuntimeError(f"Missing or unverified upstream input: {name}")
    return path

def obtain(directory, name):
    path = directory / name
    if path.is_file(): return verified(path, name)
    url, _, _ = FILES[name]
    with tempfile.NamedTemporaryFile(dir=directory, delete=False) as f:
        stage = Path(f.name)
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "GTA6-Mapper dependency resolution"})
        with urllib.request.urlopen(req, timeout=180) as src, stage.open("wb") as target:
            shutil.copyfileobj(src, target, 1024 * 1024)
        verified(stage, name)
        stage.replace(path)
        return path
    finally:
        stage.unlink(missing_ok=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=4) as threads:
        for path in threads.map(lambda name: obtain(args.out, name), FILES):
            print("Verified", path.name)

if __name__ == "__main__":
    main()
