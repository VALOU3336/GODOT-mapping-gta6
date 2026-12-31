# GTA6 Mapper — Windows x64, un seul EXE / single EXE

## Français

Ouvre directement `GTA 6 Mapper.exe`. Aucun fichier PCK, dossier compagnon, Python installé ou lanceur .bat n’est nécessaire pour ouvrir l’éditeur. Si le runtime Microsoft Visual C++ x64 n’est pas installé, récupère-le [chez Microsoft](https://learn.microsoft.com/fr-fr/cpp/windows/latest-supported-vc-redist?view=msvc-170). Les composants nécessaires (Python, OpenRAGE, ViceRPF) sont vérifiés et extraits dans le dossier utilisateur de Godot. Sur l’accueil, **Ouvrir les fichiers du Mapper** ouvre le dossier de travail. Certaines données sont ensuite générées localement.

Au premier lancement, **Choose your language** s’affiche en anglais. Choisis **English** ou **Français** : l’écran suivant s’affiche directement dans cette langue. Le Mapper mémorise ce choix et ne le redemande pas. Pour changer la langue plus tard : bouton **FR / EN** en bas de l’accueil, sélectionne **Français** ou **English**, enregistre, puis relance le Mapper. Ce réglage n’altère ni tes projets, ni les noms de modèles, ni les fichiers d’export.

Pour afficher la carte réelle, choisis sur l’accueil, dans **Avant de commencer**, le dossier de ta propre installation compatible **GTA VI Xbox Series 1.0.2.1** qui contient `levels.rpf`, puis clique sur **Préparer** à côté de **Carte de Vice City**. Prévois plusieurs Gio libres. Le jeu reste en lecture seule. La carte et ses ressources ne sont pas incluses. Sans le jeu, tu peux essayer l’éditeur, le modèle d’exemple et travailler sur tes données dans une scène vide.

**Exporter → Partager un dossier** génère un dossier de mapping distinct ; partage ce dossier complet. La version 3.6.1 inclut le kit d’export des props. Pour le jeu, utilise ta propre installation et consulte le [guide VODKA 0.9.1](28_VODKA_091.md). SixNG est optionnel et fourni séparément.

Cet EXE de test est non signé. Compare son SHA-256 avec celui livré. Si un outil de sécurité le bloque, ne désactive pas la protection.

## English

Open `GTA 6 Mapper.exe` directly. No PCK, companion folder, installed Python or batch launcher is required to open the editor. If the Microsoft Visual C++ x64 runtime is missing, install it [from Microsoft](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist?view=msvc-170). Its bundled tools (Python, OpenRAGE, ViceRPF) are verified and extracted to the Godot user data folder. **Open Mapper files**, on the home screen, opens the workspace. Some data is then generated locally.

On first launch, **Choose your language** appears in English. Choose **English** or **Français** to open setup in that language straight away. Mapper remembers the choice and does not ask again. To switch later, use **FR / EN** at the bottom of the home screen, choose **English** or **Français**, save, and reopen Mapper. The choice does not change projects, model identifiers or export files.

To show the real map, use **Before you start** on the home screen and select your own compatible **GTA VI Xbox Series 1.0.2.1** installation containing `levels.rpf`. Then click **Prepare** beside **Vice City map**. Allow several GiB of free space. The game folder stays read-only. No game map or resources are included. Without the game, you can still explore the editor, use its example prop and edit your data in an empty scene.

**Export → Share a folder** produces a separate mapping folder; share that folder in full. Version 3.6.1 includes the custom prop kit. Playing requires your own game and VODKA installation. See the [0.9.1 guide](28_VODKA_091.md). SixNG is optional and separate.

This test EXE is unsigned. Compare the SHA-256 supplied with the file. If security software blocks it, do not disable your protection.

## Build from the project

On Windows x64 with Visual Studio 2022 C++ tools and Python 3.12+, run `python scripts/portable_inputs.py --out <dependencies-folder>`, then
`powershell -NoProfile -ExecutionPolicy Bypass -File scripts/build-facade-native.ps1 -Output <native-tool>`,
`powershell -NoProfile -ExecutionPolicy Bypass -File scripts/build-mapper-stream.ps1 -Output <detail-tool>` and
`python scripts/build-portable.py --inputs <dependencies-folder> --output "GTA 6 Mapper.exe" --stage-root <staging-folder> --facade-native <native-tool> --mapper-stream <detail-tool> --test`. Both tools are compiled from this checkout and pinned public revisions, not taken from the 3.3.0 package. Rust and Git are required.
An authorised PNG-encoded ICO can be passed explicitly as `--icon <path>`.
The packager produces a single EXE, the full Windows ZIP and the kit ZIP. It verifies official packages and does not read any game path or local cache.
See `portable-licenses.txt` for attributions and corresponding source.
