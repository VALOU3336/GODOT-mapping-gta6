## Français

**GTA 6 Mapper 3.5.0** est une nouvelle application : la carte occupe toute la fenêtre et les outils apparaissent quand ils servent. Elle ajoute aussi la sculpture du terrain.

| Fichier | Utilisation |
| --- | --- |
| `GTA.6.Mapper.exe` | Éditeur Windows x64 en un seul fichier. **Ouvrir les fichiers du Mapper**, sur l’accueil, ouvre son dossier de travail. |
| `GTA6-Mapper-Windows-3.5.0.zip` | Version compilée avec EXE, PCK, outils et kit. Décompresse tout le dossier puis ouvre **Lancer le Mapper.bat**. |
| `Kit-Props-Custom-VODKA-3.5.0.zip` | Lancement d’un mapping déjà exporté, sans installer l’éditeur. |
| `GTA6-Mapper-Source-3.5.0.zip` | Projet Godot, sources des outils, tests et scripts de compilation. |

### Nouvelle interface

- **Accueil** avec tes projets en images, et les deux préparations d’une installation neuve.
- **Construire** · Douze familles d’objets en bas de l’écran. Fais glisser une vignette sur la carte ; les actions de l’objet le suivent.
- **Modifier la ville** · Choisir un élément du jeu, ouvrir un mur, vider une parcelle ou ajouter un bloc.
- **Exporter** · Un écran montre ce qui part, puis propose de jouer sur ce PC ou de partager un dossier.
- **Ctrl + K** trouve toutes les actions et tous les modèles. **Tab** masque l’interface.

### Terrain (expérimental)

- Élève, abaisse, aplanis, lisse et peins le sol avec de l’herbe, du sable, de la roche, de la terre ou une vraie texture de la ville. [Guide](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.5.0/docs/30_TERRAFORMING.md)
- L’export contient le relief, ses collisions et l’herbe. [Trois îles d’exemple](https://github.com/VALOU3336/GODOT-mapping-gta6/tree/v3.5.0/docs/exemples) sont disponibles sur GitHub.
- Sept modèles de végétation du littoral rejoignent le catalogue.

### Vérifié et à savoir

- Le terrain a été essayé en **mode Histoire avec VODKA 0.9.1** et **Xbox Series 1.0.2.1**, à pied, sur trois îles. Il demande cette version de VODKA. Il n’est **pas vérifié sur VI MP**, ni en véhicule.
- En mode Histoire, un terrain ne se lance pas avec un mur ouvert ou une parcelle vidée : ceux-ci demandent VODKA 0.5.5. Sépare-les en deux projets.
- Un projet contient au plus 252 carrés de 4 × 4 m, à partager avec les variantes de props. Le relief s’ajoute au sol existant : un banc ou un parasol sous le pinceau fait une bosse.
- Tes projets s’ouvrent comme avant. Garde une copie : une version plus ancienne du Mapper ne garde pas le terrain.

## English

**GTA 6 Mapper 3.5.0** is a new application: the map fills the window and tools appear when they are useful. It also adds terrain sculpting.

- **Home** shows your projects as pictures, with the two preparation steps of a new installation.
- **Build** has twelve object families at the bottom: drag a thumbnail onto the map. **Edit the city** changes original elements, opens walls and clears plots. **Export** lists what leaves the project, then lets you play on this PC or share a folder.
- **Ctrl + K** finds every action and model. **Tab** hides the interface.
- **Terrain (experimental)**: raise, lower, flatten, smooth and paint the ground, with generated grounds or real textures from the city. Exports contain the relief, its collisions and grass. [Three example islands](https://github.com/VALOU3336/GODOT-mapping-gta6/tree/v3.5.0/docs/exemples) are on GitHub.

Terrain was tried in **Story Mode with VODKA 0.9.1** and Xbox Series 1.0.2.1, on foot, on three islands. It needs that VODKA version and is **not verified on VI MP** or in vehicles. In Story Mode it does not launch together with an opened wall or a cleared plot, which need VODKA 0.5.5: use two projects. A project holds up to 252 squares of 4 × 4 m, shared with prop variants. Copy your project first: older Mapper versions drop its terrain.

Fichiers non signés, à comparer avec `SHA256SUMS.txt`. Aucun fichier du jeu n’est inclus. / Unsigned files, compare them with `SHA256SUMS.txt`. No game files are included.

[Licences et sources des composants / Third-party notices and source](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.5.0/docs/portable-licenses.txt) · Projet communautaire indépendant, non affilié à Rockstar Games ou Take-Two Interactive. / Independent community project, not affiliated with Rockstar Games or Take-Two Interactive.
