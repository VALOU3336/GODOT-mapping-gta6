## Français

**GTA 6 Mapper 3.6.1** corrige deux défauts de la 3.6.0 : des gels quand le disque est presque plein ou occupé, et des détails absents pendant la première minute.

| Fichier | Utilisation |
| --- | --- |
| `GTA.6.Mapper.exe` | Éditeur Windows x64 en un seul fichier. **Ouvrir les fichiers du Mapper**, sur l’accueil, ouvre son dossier de travail. |
| `GTA6-Mapper-Windows-3.6.1.zip` | Version compilée avec EXE, PCK, outils et kit. Décompresse tout le dossier puis ouvre **Lancer le Mapper.bat**. |
| `Kit-Props-Custom-VODKA-3.6.1.zip` | Lancement d’un mapping déjà exporté, sans installer l’éditeur. |
| `GTA6-Mapper-Source-3.6.1.zip` | Projet Godot, sources des outils, tests et scripts de compilation. |

### Corrigé

- **Plus rien n’est écrit sur le disque en se déplaçant** · La 3.6.0 y écrivait tout ce qu’elle préparait autour de la caméra, jusqu’à 2,3 Go en 22 secondes de balade. Sur un disque presque plein, ou partagé avec un jeu en cours, l’éditeur pouvait se figer plusieurs secondes. Les modèles passent maintenant par la mémoire.
- **Le cache des détails passe de 3 Gio à 512 Mio** et se réduit encore quand il reste moins de 4 Gio sur le disque. La 3.6.1 efface d’elle-même ce que la 3.6.0 avait laissé en trop.
- **Se déplacer pendant la première minute** · Après la préparation de la carte, le Mapper indexe une fois les placements de la ville. Avec la 3.6.0, un déplacement pendant cette étape restait environ 40 s sans nouveaux détails. Chaque quartier s’affiche maintenant en une seconde environ.

### Depuis la 3.6.0

- **Les détails suivent la caméra.** Un quartier jamais visité de 239 modèles s’affiche en une seconde au plus, au lieu de 21 s avec la 3.5.1.
- **Préparer toute la bibliothèque** prend 1 min 22 au lieu de plus de deux heures. Un objet jamais ouvert s’affiche en 0,03 à 0,25 s.

Mesures faites avec un Ryzen 7 7700X et un SSD NVMe. [Détail des mesures et du fonctionnement](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.6.1/docs/33_CHARGEMENT.md)

### À savoir

- La bibliothèque a besoin de la carte : prépare-la d’abord depuis l’accueil.
- L’outil de détail utilise environ 700 Mo de mémoire vive pendant une balade, et 300 Mo quand la caméra s’arrête.
- Les détails et les modèles gardés par la 3.5.1 et les versions précédentes ne servent plus. [Ce que tu peux supprimer](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.6.1/docs/33_CHARGEMENT.md#où-sont-les-fichiers)
- Tes projets s’ouvrent comme avant, et les exports ne changent pas.

## English

**GTA 6 Mapper 3.6.1** fixes two problems of 3.6.0: freezes when the disk is nearly full or busy, and missing details during the first minute.

- **Moving around no longer writes to the disk** · 3.6.0 wrote everything it prepared around the camera, up to 2.3 GB in a 22-second move. On a disk that was nearly full, or shared with a running game, the editor could freeze for several seconds. Models now go through memory.
- **The detail cache goes from 3 GiB to 512 MiB** and shrinks further when less than 4 GiB is free on the disk. 3.6.1 removes what 3.6.0 left beyond that.
- **Moving during the first minute** · Once the map is prepared, Mapper indexes the city’s placements one time. In 3.6.0, moving during that step showed no new details for about 40 s. Each area now appears in about a second.
- **Since 3.6.0** · An area never visited before, with 239 models, appears in a second at most, instead of 21 s in 3.5.1. Preparing the whole library takes 1 min 22 instead of more than two hours.
- **Good to know** · The library needs the map: prepare it from the home screen first. The detail tool takes about 700 MB of memory while you move, 300 MB once the camera rests. Details and models kept by 3.5.1 and earlier are no longer used. [What you can delete](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.6.1/docs/33_CHARGEMENT.md#english) Projects open as before and exports do not change.

Measured on a Ryzen 7 7700X with an NVMe SSD.

Fichiers non signés, à comparer avec `SHA256SUMS.txt`. Aucun fichier du jeu n’est inclus. / Unsigned files, compare them with `SHA256SUMS.txt`. No game files are included.

[Licences et sources des composants / Third-party notices and source](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.6.1/docs/portable-licenses.txt) · Projet communautaire indépendant, non affilié à Rockstar Games ou Take-Two Interactive. / Independent community project, not affiliated with Rockstar Games or Take-Two Interactive.
