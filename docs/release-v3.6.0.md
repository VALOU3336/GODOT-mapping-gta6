## Français

**GTA 6 Mapper 3.6.0** affiche les détails de la ville et les props presque sans attente.

| Fichier | Utilisation |
| --- | --- |
| `GTA.6.Mapper.exe` | Éditeur Windows x64 en un seul fichier. **Ouvrir les fichiers du Mapper**, sur l’accueil, ouvre son dossier de travail. |
| `GTA6-Mapper-Windows-3.6.0.zip` | Version compilée avec EXE, PCK, outils et kit. Décompresse tout le dossier puis ouvre **Lancer le Mapper.bat**. |
| `Kit-Props-Custom-VODKA-3.6.0.zip` | Lancement d’un mapping déjà exporté, sans installer l’éditeur. |
| `GTA6-Mapper-Source-3.6.0.zip` | Projet Godot, sources des outils, tests et scripts de compilation. |

### Plus rapide

- **Les détails suivent la caméra.** Un quartier jamais visité de 239 modèles s’affiche en 1,2 à 1,6 s au lieu de 21 s, et les rues voisines se préparent d’avance.
- **Les à-coups disparaissent** pendant la balade : les collisions ne sont plus construites au moment de l’affichage.
- **Préparer toute la bibliothèque** prend environ 1 min 30 au lieu de plus de deux heures. Un objet jamais ouvert s’affiche en 0,03 à 0,25 s.
- **Le cache des détails est limité à 3 Gio.**

Mesures faites avec un Ryzen 7 7700X et un SSD NVMe. [Détail des mesures et du fonctionnement](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.6.0/docs/33_CHARGEMENT.md)

### À savoir

- La bibliothèque a maintenant besoin de la carte : prépare-la d’abord depuis l’accueil.
- La carte graphique garde plus de modèles prêts : environ 820 Mio utilisés pendant la balade de mesure, contre 470.
- Les détails et les modèles gardés par les versions précédentes ne servent plus. [Ce que tu peux supprimer](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.6.0/docs/33_CHARGEMENT.md#où-sont-les-fichiers)
- Tes projets s’ouvrent comme avant, et les exports ne changent pas.

## English

**GTA 6 Mapper 3.6.0** shows the city’s details and props almost without waiting.

- **Details keep up with the camera.** An area never visited before, with 239 models, appears in 1.2 to 1.6 s instead of 21 s, and the next streets are prepared in advance.
- **No more stutter** while moving: collisions are no longer built when a model appears.
- **Preparing the whole library** takes about a minute and a half instead of more than two hours. A prop never opened before appears in 0.03 to 0.25 s.
- **The detail cache is limited to 3 GiB.**
- The library now needs the map: prepare it from the home screen first. Projects open as before and exports do not change.
- The graphics card keeps more models ready: about 820 MiB during the measured move, up from 470.
- Details and models kept by earlier versions are no longer used. [What you can delete](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.6.0/docs/33_CHARGEMENT.md#english)

Measured on a Ryzen 7 7700X with an NVMe SSD.

Fichiers non signés, à comparer avec `SHA256SUMS.txt`. Aucun fichier du jeu n’est inclus. / Unsigned files, compare them with `SHA256SUMS.txt`. No game files are included.

[Licences et sources des composants / Third-party notices and source](https://github.com/VALOU3336/GODOT-mapping-gta6/blob/v3.6.0/docs/portable-licenses.txt) · Projet communautaire indépendant, non affilié à Rockstar Games ou Take-Two Interactive. / Independent community project, not affiliated with Rockstar Games or Take-Two Interactive.
