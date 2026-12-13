# GODOT-mapping-gta6

Sources de **GTA6 Mapper 3.2.3**, l’éditeur Godot de mappings pour GTA VI. L’éditeur permet de placer des props, de modifier des éléments existants et d’exporter les placements et les ouvertures compatibles vers un dossier.

## Compiler pour Windows 64 bits

1. Télécharge les archives **Windows x86_64 Standard** et **Export templates Standard** de Godot 4.3. [Téléchargements officiels de Godot 4.3](https://godotengine.org/download/archive/4.3-stable/)
2. Décompresse `Godot_v4.3-stable_win64.exe` et `Godot_v4.3-stable_win64_console.exe` dans `tools/godot/`. Récupère `windows_release_x86_64.exe` dans le dossier `templates` de l’archive `.tpz` et place-le dans `tools/godot/templates/`. Une archive `.tpz` s’ouvre comme un ZIP. [Documentation Godot sur les modèles d’export](https://docs.godotengine.org/en/4.3/tutorials/export/exporting_projects.html#export-templates)
3. Lance `Compiler le mappeur.bat`. Il importe les ressources, exécute le test des placements et construit `build/GTA6Mapper.exe` et `build/GTA6Mapper.pck`.
4. Lance `Lancer le mappeur compile.bat`. Garde les deux fichiers ensemble dans `build`.

Pour modifier le code, importe `gta6mapper/project.godot` dans Godot. Depuis PowerShell, tu peux aussi compiler avec la commande suivante.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Compiler.ps1 -Tester
```

## Utiliser le build avec la carte

Le build Godot et le test des placements fonctionnent sans installation du jeu. Pour charger la carte et exporter les façades, utilise le kit local avec les outils de conversion et d’export, puis configure ton installation du jeu dans **Outils → Paramètres**. Tu peux aussi copier l’EXE et le PCK dans le dossier `build` d’un espace de mapping déjà configuré pour retrouver ses outils et son cache.

**Projet → Exporter vers un dossier…** produit `mapping.rmp`, `manifest.json` et, pour les ouvertures compatibles, `mapping.rpfmod` avec le maillage et la collision. Le chargement de ces fichiers en jeu utilise l’installation VODKA et MapLoader déjà configurée. Les archives du jeu, le cache, les mappings privés et les binaires restent locaux.

## Outils natifs

`tools/facade-native` contient le code Rust de l’export des ouvertures. Sa dépendance OpenRage locale se trouve dans `tools/openrage-facade-src` dans le kit. Une fois cette dépendance en place, le compilateur de façades se reconstruit avec cette commande dans un environnement Rust MSVC.

```powershell
cargo +1.98.1 build --release --locked --manifest-path tools/facade-native/Cargo.toml
```

`tools/openrage-src/crates/mapper-stream` contient le code du fournisseur de détail de ce projet. Pour recompiler ce binaire, utilise l’espace de travail OpenRage correspondant du kit local. Le build du mappeur Godot se lance indépendamment de ces compilations Rust.
