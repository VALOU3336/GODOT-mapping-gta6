# GTA 6 Mapper 3.6.1

Éditeur Godot pour placer des objets, importer des GLB et exporter un mapping GTA VI. Interface en français et en anglais, pour Windows x64.

## [Télécharger la version 3.6.1](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/tag/v3.6.1)

| Objectif | Téléchargement |
| --- | --- |
| Ouvrir directement l’éditeur | [EXE autonome](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/download/v3.6.1/GTA.6.Mapper.exe) |
| Installer l’éditeur compilé, le PCK et tous les outils dans un dossier | [ZIP Windows](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/download/v3.6.1/GTA6-Mapper-Windows-3.6.1.zip) |
| Jouer à un mapping déjà exporté | [Kit VODKA](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/download/v3.6.1/Kit-Props-Custom-VODKA-3.6.1.zip) |
| Modifier et recompiler le Mapper | [Code source](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/download/v3.6.1/GTA6-Mapper-Source-3.6.1.zip) |

Les deux éditions incluent le kit. Vérifie les fichiers non signés avec [SHA256SUMS.txt](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/download/v3.6.1/SHA256SUMS.txt). Pour le ZIP, décompresse le dossier entier et ouvre **Lancer le Mapper.bat**. Pour l’EXE autonome, **Accueil → Ouvrir les fichiers du Mapper** ouvre le dossier de travail. [Guide portable et compilation](docs/27_PORTABLE.md).

Le [profil VODKA 0.9.1](docs/28_VODKA_091.md) prend en charge les paquets de props en streaming testés avec le jeu Xbox Series 1.0.2.1. Il reprend les réglages graphiques et sépare les sauvegardes. Le jeu et le port sont à fournir localement. Les remplacements de façades en streaming utilisent toujours la 0.5.5.

## L’interface

Le Mapper s’ouvre sur l’**accueil** : tes projets avec une image de la carte, et les deux préparations d’une installation neuve. Dans un projet, la carte occupe toute la fenêtre et quatre espaces se suivent en haut :

- **Construire** · Ouvre une famille dans la barre du bas et fais glisser une vignette sur la carte. Les actions de l’objet s’affichent à côté de lui ; l’icône de réglages ouvre sa position, sa taille et ses options.
- **Modifier la ville** · Choisis un élément du jeu, ouvre un mur, vide une parcelle ou ajoute un bloc.
- **Terrain** · Sculpte le relief et peins les sols. Cette partie est expérimentale.
- **Exporter** · Vérifie ce qui part, puis joue sur ce PC ou partage un dossier.

Les détails de la ville suivent la caméra, et les rues voisines se préparent d’avance. Une fois la carte préparée, **Préparer** dans la bibliothèque dessine les miniatures de tous les objets en une à deux minutes ; un modèle choisi s’affiche ensuite presque aussitôt. [Mesures et fonctionnement](docs/33_CHARGEMENT.md)

**Ctrl + K** trouve toutes les actions et tous les modèles. **Tab** masque l’interface. **Aide** liste les raccourcis.

## Terraforming expérimental

L’espace **Terrain** sculpte le relief, peint les sols et exporte leurs collisions. Il a été essayé en mode Histoire avec VODKA 0.9.1, qu’il demande. Sa compatibilité avec VI MP reste à vérifier.

- [Sculpter le terrain et choisir les sols](docs/30_TERRAFORMING.md)
- [Ouvrir la Grande Île et examiner ses matériaux](docs/31_GRANDE_ILE.md)
- [Reproduire l’essai de l’Île Prairie et consulter les limites observées](docs/32_ILE_PRAIRIE.md)

Les [trois projets d’exemple](docs/exemples/) sont fournis au format JSON. Les textures et les ressources du jeu restent sur la machine de l’utilisateur : reprends deux sols de la ville avant de réexporter une île.

## Remplacer un bâtiment du jeu

**Modifier la ville → Vider une parcelle** retire un bâtiment entier : ses morceaux, ses versions lointaines, ses collisions et les volumes d’occlusion invisibles qui faisaient disparaître des sols ou des murs selon la caméra. Trace un rectangle, analyse-le, garde les objets que tu veux, puis exporte. Les fichiers corrigés vont dans `stream/stock/` ; ton installation du jeu n’est jamais modifiée. Le résultat a été vérifié en jeu sur VI MP 0.4.0. En mode Histoire, une parcelle demande VODKA 0.5.5 et son rendu n’est pas encore vérifié. [Guide des parcelles et limites](docs/29_VIDER_UNE_PARCELLE.md)

## Exporter ou jouer sur un nouveau PC

- **Tu crées le mapping** · Dans le Mapper, utilise **Exporter → Partager un dossier** et partage le dossier `Mon mapping - Export` entier. [Guide d’export](docs/26_GUIDE_EXPORT_VODKA.md#sur-le-pc-qui-crée-le-mapping)
- **Tu as reçu un mapping** · Utilise ton VODKA d’origine, les fichiers de ton jeu et le kit complet. Le guide indique comment choisir leurs chemins sur ton PC et lancer la carte avec le `.bat` de l’export. [Premier lancement sur un nouveau PC](docs/26_GUIDE_EXPORT_VODKA.md#sur-un-nouveau-pc)

[Guide PDF à partager pour la version 3.2.4](docs/guide-export-vodka.pdf).

## Où trouver les fichiers

| Emplacement | Contenu |
| --- | --- |
| [`docs/`](docs/) | Les guides : export et premier lancement, parcelles, terrain, vitesse de chargement. Les notes de chaque version. |
| [`Kit-Props-Custom-VODKA/`](Kit-Props-Custom-VODKA/) | Les scripts de préparation et de lancement. Le dossier `bin/` est inclus dans le ZIP du kit sur GitHub Releases. |
| [`gta6mapper/`](gta6mapper/) | Le projet Godot. Ouvre `project.godot` pour modifier l’éditeur. |
| [`scripts/`](scripts/) et [`tools/facade-native/`](tools/facade-native/) | Le lanceur que le Mapper ajoute à l’export et les sources de l’outil qui prépare les ressources. |
| [`tools/openrage-src/crates/mapper-stream/`](tools/openrage-src/crates/mapper-stream/) | Les sources de l’outil qui lit les modèles du jeu pour les détails de la ville et la bibliothèque. |
| `cache/mapper/` | La carte et les miniatures créées depuis ton jeu, et les objets ouverts dans la bibliothèque. [Ce que tu peux supprimer](docs/33_CHARGEMENT.md#où-sont-les-fichiers) |
| `build/` | L’exécutable du Mapper et son fichier `.pck` après compilation. `build/Prop-Mapping-Runtime/` reçoit les ressources préparées pour le jeu. |
| `projects/` et le dossier d’export que tu choisis | `projects/` conserve les projets modifiables et leurs props. Le dossier `Mon mapping - Export` est le paquet à partager. |

## Props personnalisés

Dans le catalogue, **Importer un modèle** ajoute un fichier GLB à la catégorie **Props personnalisés** et le sélectionne en laissant les précédents visibles. Les textures PNG ou JPEG liées au GLB peuvent rester à côté du fichier ou dans un de ses sous-dossiers, par exemple `Textures/colormap.png`. Le Mapper les intègre dans la copie enregistrée dans `projects/assets/props/`. Les modèles animés sans squelette sont importés dans leur pose d’origine. Garde la bibliothèque avec tes projets si tu changes d’installation.

Place le modèle, sélectionne-le et ouvre ses réglages. Dans **Taille du prop**, règle l’échelle uniforme de 25 à 400 %. La fiche affiche les dimensions en mètres. Utilise **Collision en jeu** et **Destructible en jeu** pour régler chaque placement. Le projet enregistre ces choix.

La **Caisse Kenney** incluse permet d’essayer le réglage sans importer de modèle. **Tester en jeu** dans sa fiche utilise le bac de développement local lorsqu’il est disponible. Le kit permet aussi de préparer une galerie avec la caisse, le seau et le panneau directionnel. [Guide du kit VODKA](Kit-Props-Custom-VODKA/README.md) · [Kenney Survival Kit, CC0](https://kenney.nl/assets/survival-kit).


**Exporter vers un dossier…** produit les placements, les données de rendu et de collision et les textures diffuses. Un mapping de props utilise le dossier `stream/`. Tous les exemplaires d’un même GLB à la même taille partagent leur ressource, y compris d’un secteur à l’autre. En mode Histoire, un paquet de 8 192 placements et 125 variantes issues de 13 GLB a affiché 128 objets à chaque visite sur le parcours A–D–A. Les 75 contrôles de collision ont réussi. [Guide des props et de l’export](docs/26_GUIDE_EXPORT_VODKA.md)

Sources de [MapLoader et instructions de compilation](tools/maploader/).

Clique sur **Lancer avec VODKA** après l’export et indique le chemin de ton `vodka.exe` d’origine. Le lanceur vérifie son empreinte et la build Xbox Series 1.0.2.1. Les placements seuls et les paquets `stream/` utilisent les archives installées en lecture seule. Les paquets `.rpfmod` préparent une copie vérifiée de `levels.rpf` et peuvent demander environ 80 Gio. [Lancer un dossier exporté sur un autre PC](Kit-Props-Custom-VODKA/README.md#lancer-un-mapping-exporté)

## 1. Compiler le mappeur sous Windows x64

1. Télécharge les archives **Windows x86_64 Standard** et **Export templates Standard** de Godot 4.3. [Téléchargements officiels de Godot 4.3](https://godotengine.org/download/archive/4.3-stable/)
2. Crée les dossiers ci-dessous à la racine du dépôt. Les deux exécutables Godot viennent de l’archive Windows. Le modèle d’export vient du dossier `templates` de l’archive `.tpz`, que tu peux ouvrir comme un ZIP. [Documentation Godot sur les modèles d’export](https://docs.godotengine.org/en/4.3/tutorials/export/exporting_projects.html#export-templates)
3. Lance `Compiler le mappeur.bat`. Il importe les ressources, teste l’export des placements, la bibliothèque de props et le redimensionnement, puis génère `build/GTA6Mapper.exe` et `build/GTA6Mapper.pck`. Garde les deux fichiers ensemble dans `build`.

```text
tools/godot/Godot_v4.3-stable_win64.exe
tools/godot/Godot_v4.3-stable_win64_console.exe
tools/godot/templates/windows_release_x86_64.exe
```

Ces trois fichiers et les sources du dépôt suffisent pour la compilation. Pour modifier le logiciel, importe `gta6mapper/project.godot` dans Godot. Depuis PowerShell, tu peux aussi compiler avec la commande suivante.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Compiler.ps1 -Tester
```

## 2. Préparer la vue 3D de l’éditeur

Cette section sert à afficher la carte dans GTA6 Mapper pour éditer un projet. Pour jouer à un paquet déjà reçu, suis le [guide du nouveau PC](docs/26_GUIDE_EXPORT_VODKA.md#sur-un-nouveau-pc).

Une installation fraîche affiche **Carte non préparée** et quelques aperçus locaux tant que le fond et les modèles n’ont pas été générés. Les journaux de jeu concernent les tests en mode Histoire.

Avec le ZIP Windows 3.6.1, décompresse l’archive dans un dossier où tu peux écrire et ouvre **Lancer le Mapper.bat**. Sur l’accueil, dans **Avant de commencer**, choisis le dossier de ton jeu Xbox Series 1.0.2.1, celui qui contient `levels.rpf`, puis clique sur **Préparer** à côté de **Carte de Vice City**. Le ZIP contient OpenRAGE et Python, utilisés pour générer le fond et ses secteurs en local. Au premier lancement, prévois quelques Gio libres ainsi que le temps de construire l’index. Attends **Préparation de la carte terminée** avant de fermer le Mapper.

Les prérequis et commandes ci-dessous servent à préparer le fond depuis une copie des sources.

| Prérequis | Où le mettre |
| --- | --- |
| Installation GTA VI Xbox Series **1.0.2.1** | Dans son dossier habituel, en lecture seule. Le dossier contient `game_scarlett_master.exe`, `levels.rpf` et les autres archives du jeu. |
| OpenRAGE **0.8.0** Windows x64 | Décompresse `openrage-v0.8.0-windows-x86_64.zip` de manière à obtenir `tools/openrage/openrage-v0.8.0-windows-x86_64/openrage.exe`. [OpenRAGE 0.8.0](https://github.com/Two-Play/openrage/releases/tag/v0.8.0) |
| Python 3 pour Windows | Installe-le sur le PC. Vérifie `python --version` dans PowerShell ou utilise le chemin complet de `python.exe`. Le script utilise la bibliothèque standard. [Python pour Windows](https://www.python.org/downloads/windows/) |

Depuis la racine du dépôt, remplace le chemin de `$jeu` par celui de ton installation. Exécute les commandes dans l’ordre et attends la fin de chaque étape. Prévois plusieurs Gio libres pour l’index, le GLB et le cache. L’indexation initiale et la génération du fond peuvent prendre plusieurs minutes.

```powershell
$jeu = 'E:\Jeux\GTA6.Xbox.v1.0.2.1'
$openrage = '.\tools\openrage\openrage-v0.8.0-windows-x86_64\openrage.exe'

New-Item -ItemType Directory -Force '.\mapping_app\previews' | Out-Null
& $openrage index --game $jeu
& $openrage map --game $jeu -o '.\mapping_app\previews\farmap.glb'
python '.\tools\mapper_assets.py' world $jeu
```

OpenRAGE indexe ton installation et exporte le fond de carte `mapping_app/previews/farmap.glb`. Il conserve son index et le cache spatial `gta6-world-*.bin` dans `%LOCALAPPDATA%\openrage`. Le script Python découpe ce fond en secteurs et prépare leurs collisions sous `cache/mapper/world/native/`.

Quand `cache/mapper/world/native/manifest.json` existe, ouvre `Lancer le mappeur compile.bat`. Dans les **Paramètres**, renseigne le dossier exact du jeu et `python` ou le chemin complet de `python.exe`. Le compteur en bas à gauche indique les secteurs chargés. Pour préparer un quartier plus précis, cadre-le et choisis **Points de vue → Charger ce quartier en détail**.

Le cache spatial est choisi d’après le dossier exact du jeu. Si tu déplaces le dossier du Mapper, prépare ses secteurs depuis le nouveau chemin.

En cas d’erreur Vulkan au démarrage, lance `& '.\Lancer le mappeur compile.bat' --compatibilite` depuis PowerShell pour utiliser OpenGL.

## 3. Ajouter les outils pour les fonctions avancées

| Fonction | Dépendance et chemin dans le dépôt |
| --- | --- |
| Détail automatique autour de la caméra, modèles et miniatures de la bibliothèque | Compile `tools/mapper-stream-8.exe` avec le script ci-dessous, ou copie-le depuis une installation 3.6.1. Active ensuite **Charger automatiquement les détails autour de la caméra** dans **Paramètres → Carte et mémoire**. |
| Prévisualiser les véhicules et les personnages | Décompresse l’archive Windows x64 de ViceRPF **0.3.0** dans `tools/vicerpf/vicerpf-v0.3.0-windows-x64/`. Garde `vicerpf.exe` et `vicerpf_mods.dll` dans ce dossier. [ViceRPF 0.3.0](https://github.com/0x000NULL/vicerpf/releases/tag/v0.3.0) |
| Préparer les calques de référence SixNG | Place `sixng.exe` de l’archive Windows x64 **0.49.0** dans `tools/sixng/`. Ouvre **SixNG : préparer une zone…** avec Ctrl + K. [SixNG 0.49.0](https://github.com/holdmysocks/SixNG/releases/tag/v0.49.0) |
| Exporter les ouvertures de façade | Place `facade-native.exe` du kit dans `tools/facade-native/target/release/` ou recompile-le avec les étapes ci-dessous. |
| Exporter les props personnalisés | Place `facade-native.exe` dans `Kit-Props-Custom-VODKA/bin/stream/` et `openrage-cli-facade.exe` dans `Kit-Props-Custom-VODKA/bin/`. Le premier doit prendre en charge `pack-stream-prop`, `pack-stream-registries` et `verify-stream-package`, ainsi que `clear-plot` et `inspect-plot` pour les parcelles et l’occlusion. Copie aussi `vocabulary.txt` dans `Kit-Props-Custom-VODKA/bin/stream/names/`. Garde Godot 4.3 console dans `tools/godot/` pour exporter depuis le projet Godot. Le Mapper Windows utilise son propre exécutable pour cette étape. |

Pour améliorer la recherche de props par nom sur une installation neuve, construis une fois l’index ViceRPF avec le même chemin `$jeu`. Ses données sont enregistrées dans `%LOCALAPPDATA%\vicerpf`.

```powershell
& '.\tools\vicerpf\vicerpf-v0.3.0-windows-x64\vicerpf.exe' names build $jeu
```

**Exporter → Partager un dossier** produit `mapping.rmp`, `manifest.json` et les ressources du profil choisi. Le dialogue propose le streaming des façades compatibles en option expérimentale. Le profil a été testé en mode Histoire sur l’ouverture DS24, avec une collision de plancher ajoutée au mapping. [Guide des façades](docs/26_GUIDE_EXPORT_VODKA.md#streamer-une-modification-de-façade)

## Recompiler les outils Rust à partir du kit

Installe Git pour Windows, Rust avec Rustup, les outils C++ pour le bureau de Visual Studio avec MSVC x64 et un SDK Windows. Cargo peut télécharger ses dépendances au premier build. [Rustup](https://rustup.rs/) · [Prérequis MSVC](https://rust-lang.github.io/rustup/installation/windows-msvc.html)

Le script ci-dessous récupère la révision publique d’[OpenRage](https://github.com/ragetools/openrage) utilisée par l’outil des façades et des parcelles, lui applique `tools/openrage-facade.patch`, lance les tests, puis compile. C’est aussi ce que fait GitHub pour chaque version publiée.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-facade-native.ps1 -Output .\build\facade-native.exe -Test
```

L’outil du détail automatique et de la bibliothèque se compile de la même façon, depuis la version publique [OpenRAGE 0.8.0](https://github.com/Two-Play/openrage/releases/tag/v0.8.0), à laquelle le script applique `tools/openrage-mapper.patch`.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-mapper-stream.ps1 -Output .\tools\mapper-stream-8.exe -Test
```

Copie `facade-native.exe` dans `Kit-Props-Custom-VODKA/bin/` et `Kit-Props-Custom-VODKA/bin/stream/`. Si tu as déjà une installation du mappeur configurée, tu peux y copier le nouvel EXE et le PCK dans son dossier `build` pour retrouver ses outils et son cache.
