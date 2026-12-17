# GTA6 Mapper — Windows x64, un seul EXE / single EXE

## Français

Ouvre directement `GTA 6 Mapper.exe`. Aucun fichier PCK, dossier compagnon, Python installé ou lanceur .bat n’est nécessaire pour ouvrir l’éditeur. Si le runtime Microsoft Visual C++ x64 n’est pas installé, récupère-le [chez Microsoft](https://learn.microsoft.com/fr-fr/cpp/windows/latest-supported-vc-redist?view=msvc-170). Les composants nécessaires (Python, OpenRAGE, ViceRPF) sont vérifiés et extraits dans le dossier utilisateur de Godot. Le bouton ↗ ouvre le dossier de travail. Certaines données sont ensuite générées localement.

Au premier lancement, **Choose your language** s’affiche en anglais. Choisis **English** ou **Français** : l’écran suivant s’affiche directement dans cette langue. Le Mapper mémorise ce choix et ne le redemande pas. Pour changer la langue plus tard : bouton **FR / EN** dans la barre du haut, sélectionne **Français** ou **English**, enregistre, puis relance le Mapper. Ce réglage n’altère ni tes projets, ni les noms de modèles, ni les fichiers d’export.

Pour afficher la carte réelle, choisis dans **Outils → Paramètres** le dossier de ta propre installation compatible **GTA VI Xbox Series 1.0.2.1** qui contient `levels.rpf`, puis **Outils → Préparer la carte**. Prévois plusieurs Gio libres. Le jeu reste en lecture seule. La carte et ses ressources ne sont pas incluses. Sans le jeu, tu peux essayer l’éditeur, le modèle d’exemple et travailler sur tes données dans une scène vide.

Le menu **Projet → Exporter vers un dossier…** génère un dossier de mapping distinct ; partage ce dossier complet. Jouer au mapping dans le jeu nécessite ton propre VODKA et le kit compatible. Les exports de props personnalisés/façades et certaines fonctions avancées nécessitent les outils correspondants dans le dossier de travail (se référer au guide du projet pour les chemins). Le détail automatique, les binaires du kit et SixNG ne sont pas inclus dans cet EXE ; n'installe que les composants que tu as le droit d'utiliser. Ne remplace pas le port ou les fichiers du jeu.

Cet EXE de test est non signé. Compare son SHA-256 avec celui livré. Si un outil de sécurité le bloque, ne désactive pas la protection.

## English

Open `GTA 6 Mapper.exe` directly. No PCK, companion folder, installed Python or batch launcher is required to open the editor. If the Microsoft Visual C++ x64 runtime is missing, install it [from Microsoft](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist?view=msvc-170). Its bundled tools (Python, OpenRAGE, ViceRPF) are verified and extracted to the Godot user data folder. Click ↗ to open the workspace. Some data is then generated locally.

On first launch, **Choose your language** appears in English. Choose **English** or **Français** to open setup in that language straight away. Mapper remembers the choice and does not ask again. To switch later, use **FR / EN** in the top bar, choose **English** or **Français**, save, and reopen Mapper. The choice does not change projects, model identifiers or export files.

To show the real map, go to **Tools → Settings** and select your own compatible **GTA VI Xbox Series 1.0.2.1** installation containing `levels.rpf`. Then use **Tools → Prepare map**. Allow several GiB of free space. The game folder stays read-only. No game map or resources are included. Without the game, you can still explore the editor, use its example prop and edit your data in an empty scene.

**Project → Export to folder…** produces a separate mapping folder; share that folder in full. Playing in-game requires your own VODKA and its compatible kit. Custom-prop/facade exports and some advanced functions need the matching tools in the workspace; see the project guide for their expected paths. The automatic detail provider, kit binaries and SixNG are not bundled. Only install components you are authorised to use. Do not replace the game files or its port.

This test EXE is unsigned. Compare the SHA-256 supplied with the file. If security software blocks it, do not disable your protection.

## Build from the project

On Windows x64, run `python scripts/portable_inputs.py --out <dependencies-folder>`, then
`python scripts/build-portable.py --inputs <dependencies-folder> --output "GTA 6 Mapper.exe" --stage-root <staging-folder> --test`.
An authorised PNG-encoded ICO can be passed explicitly as `--icon <path>`.
The packager verifies official packages and does not read any game path or local cache.
See `portable-licenses.txt` for attributions and corresponding source.
