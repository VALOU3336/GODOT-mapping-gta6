## Français

**GTA 6 Mapper 3.4.0** permet de retirer un bâtiment du jeu et de le remplacer par ton mapping, sans sol ni mur qui disparaît selon la caméra.

| Fichier | Utilisation |
| --- | --- |
| `GTA.6.Mapper.exe` | Éditeur Windows x64 en un seul fichier. Le bouton ↗ ouvre son dossier de travail. |
| `GTA6-Mapper-Windows-3.4.0.zip` | Version compilée avec EXE, PCK, outils et kit. Décompresse tout le dossier puis ouvre **Lancer le Mapper.bat**. |
| `Kit-Props-Custom-VODKA-3.4.0.zip` | Lancement d’un mapping déjà exporté, sans installer l’éditeur. |
| `GTA6-Mapper-Source-3.4.0.zip` | Projet Godot, sources des outils, tests et scripts de compilation. |

### Nouveautés

- **Monde → Vider la parcelle…** Trace un rectangle autour d’un bâtiment : l’export retire ses morceaux, ses versions lointaines, ses collisions et son occlusion. **Analyser** montre le résultat avant l’export et permet de garder des objets. [Guide](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.4.0/docs/29_VIDER_UNE_PARCELLE.md)
- **Occlusion corrigée à l’export**, même sans parcelle, autour des objets ajoutés, supprimés, déplacés ou remplacés dont les dimensions sont connues.
- **Traits noirs corrigés** sur les props personnalisés. Réexporte tes anciens mappings pour en profiter.
- **Masquages plus sûrs** : l’export signale les objets identiques voisins et les limites des chargeurs.
- L’export peut repartir des fichiers déjà modifiés par les autres ressources de ton serveur VI MP.

### Vérifié et à savoir

- Une maison vidée et remplacée a été visitée en jeu sur **VI MP 0.4.0** avec **Xbox Series 1.0.2.1**. Le rendu d’une parcelle vidée n’est **pas encore vérifié en mode Histoire**, où elle demande VODKA 0.5.5.
- En mode Histoire, l’occlusion corrigée demande aussi VODKA 0.5.5 et au moins un prop personnalisé ou une façade en streaming. Avec les versions 0.7.6 et 0.9.1, le mapping se lance sans elle.
- `stream/stock/` contient des copies modifiées de fichiers du jeu : garde ces exports pour ton serveur.
- Deux exports avec des props personnalisés fournissent les mêmes registres `.ztyp` : réunis-les dans un projet ou suis le guide.
- Un prop personnalisé n’est plus affiché au-delà d’environ 145 m. Les collisions d’un GLB sont au plus 16 boîtes, qui peuvent boucher une porte.
- Fais une copie de ton projet avant de l’ouvrir : une version plus ancienne du Mapper ne garde pas les parcelles.

## English

**GTA 6 Mapper 3.4.0** can remove an original building and put your mapping in its place, without floors or walls vanishing at some camera angles.

- **World → Clear a plot…** removes a building with its far versions, collisions and occlusion. **Analyse** previews the result and lets you keep objects. [Guide](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.4.0/docs/29_VIDER_UNE_PARCELLE.md#english)
- **Occlusion is repaired on export**, even without a plot, around added, removed, moved or replaced objects of known size.
- **Dark streaks on custom props are fixed.** Export your older mappings again.
- Exports warn about identical neighbours and loader limits, and can start from files your other VI MP resources already changed.

Checked in game with one house on VI MP 0.4.0 and Xbox Series 1.0.2.1. Cleared plots have **not been checked in Story Mode**, where they need VODKA 0.5.5. Occlusion repairs also need 0.5.5 there, with at least one custom prop or streamed facade; ports 0.7.6 and 0.9.1 start the mapping without them. `stream/stock/` holds modified copies of game files: keep such exports for your own server. Two exports with custom props provide the same `.ztyp` registries: use one project or follow the guide. Custom props are drawn up to about 145 m. Copy your project first: older Mapper versions drop its plots.

Fichiers non signés, à comparer avec `SHA256SUMS.txt`. Aucun fichier du jeu n’est inclus. / Unsigned files, compare them with `SHA256SUMS.txt`. No game files are included.

[Licences et sources des composants / Third-party notices and source](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.4.0/docs/portable-licenses.txt) · Projet communautaire indépendant, non affilié à Rockstar Games ou Take-Two Interactive. / Independent community project, not affiliated with Rockstar Games or Take-Two Interactive.
