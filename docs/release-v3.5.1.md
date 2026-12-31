## Français

**GTA 6 Mapper 3.5.1** corrige la caméra : elle ne reste plus derrière les murs de tes mappings.

| Fichier | Utilisation |
| --- | --- |
| `GTA.6.Mapper.exe` | Éditeur Windows x64 en un seul fichier. **Ouvrir les fichiers du Mapper**, sur l’accueil, ouvre son dossier de travail. |
| `GTA6-Mapper-Windows-3.5.1.zip` | Version compilée avec EXE, PCK, outils et kit. Décompresse tout le dossier puis ouvre **Lancer le Mapper.bat**. |
| `Kit-Props-Custom-VODKA-3.5.1.zip` | Lancement d’un mapping déjà exporté, sans installer l’éditeur. |
| `GTA6-Mapper-Source-3.5.1.zip` | Projet Godot, sources des outils, tests et scripts de compilation. |

### Corrigé

- **La caméra s’arrête sur les volumes pleins** des props personnalisés exportés avec `stream/` : murs, sols, plafonds et colonnes. Avant, elle passait au travers et pouvait rester derrière un mur.
- Elle passe encore à travers les garde-corps bas, d’au plus 25 cm d’épaisseur et de 30 cm à 1,35 m de haut, pour ne pas sauter à chaque rambarde.

**Réexporte tes mappings pour en profiter** : un ancien export garde le défaut. Si tu réunis les registres de plusieurs cartes, refais-les ensuite.

### Vérifié et à savoir

- Essayé en jeu sur **VI MP 0.4.0** avec Xbox Series 1.0.2.1, à pied, dans trois bâtiments. Le **mode Histoire** n’a pas été vérifié pour cette correction.
- Tes projets s’ouvrent comme avant. Rien d’autre ne change depuis la [3.5.0](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/tag/v3.5.0), qui a apporté la nouvelle interface et le terrain.

## English

**GTA 6 Mapper 3.5.1** fixes the camera: it no longer stays behind the walls of your mappings.

- **The camera stops at the solid volumes** of custom props exported with `stream/`: walls, floors, ceilings and columns. It still passes low railings, at most 25 cm thick and 30 cm to 1.35 m high.
- **Export your mappings again**: an older export keeps the problem. If you merge the registries of several maps, build them again afterwards.
- Tried in game on **VI MP 0.4.0** with Xbox Series 1.0.2.1, on foot, in three buildings. **Story Mode** was not checked for this fix. Projects open as before, and nothing else changes since [3.5.0](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/tag/v3.5.0).

Fichiers non signés, à comparer avec `SHA256SUMS.txt`. Aucun fichier du jeu n’est inclus. / Unsigned files, compare them with `SHA256SUMS.txt`. No game files are included.

[Licences et sources des composants / Third-party notices and source](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.5.1/docs/portable-licenses.txt) · Projet communautaire indépendant, non affilié à Rockstar Games ou Take-Two Interactive. / Independent community project, not affiliated with Rockstar Games or Take-Two Interactive.
