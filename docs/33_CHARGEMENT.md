# Chargement des détails et de la bibliothèque · Mapper 3.6.0

[English summary](#english)

## Ce qui a changé

| Mesure, même PC et mêmes lieux | 3.5.1 | 3.6.0 |
| --- | ---: | ---: |
| Quartier jamais visité, 239 modèles | 21,3 s | 1,2 à 1,6 s |
| Quartier jamais visité, 166 modèles | 14,6 s | 0,4 à 0,6 s |
| Objets proches affichés pendant une balade à 20 m/s, zone jamais visitée | 50 à 57 % | 97 à 98 % |
| Image la plus lente sur cent pendant cette balade | 52 à 54 ms | 18 à 24 ms |
| Ouvrir un objet jamais utilisé | environ 2,5 s | 0,03 à 0,25 s |
| Préparer toute la bibliothèque, 13 831 modèles | plus de 2 h, estimé sur 96 modèles | environ 1 min 30 |

PC de mesure : Ryzen 7 7700X, RTX 5060 Ti, jeu sur SSD NVMe. Un disque dur ou un processeur plus modeste donnera des temps plus longs.

## Comment ça marche

`mapper-stream` lit les archives du jeu, toujours en lecture seule, et écrit des modèles que l’éditeur affiche tels quels.

- **Textures** · Le jeu les stocke dans des formats que la carte graphique lit directement. Elles sont copiées sans être décodées ni recompressées.
- **Archives** · L’index OpenRAGE créé avec la carte contient déjà les noms des fichiers. L’outil les retrouve par leur empreinte au lieu de les rechercher à chaque lancement.
- **Rues voisines** · Une fois la vue complète, l’outil prépare les alentours dans le sens du déplacement.
- **Collisions** · Elles sont construites quand un clic ou un objet posé en a besoin, ou quand la caméra ne bouge plus.
- **Bibliothèque** · **Préparer** dessine une miniature par objet et ne garde que l’image. Le modèle est relu dans le jeu au moment où tu le choisis. Les véhicules et les personnages passent toujours par ViceRPF, qui connaît leurs couleurs et leurs pièces.

## Où sont les fichiers

`cache/mapper/live/models-v4/` contient les modèles et leurs textures. Ce dossier est limité à 3 Gio : ce qui a été affiché il y a le plus longtemps part en premier. Tu peux le supprimer quand le Mapper est fermé, il se reconstruit.

Les dossiers `models/`, `models-v2/` et les fichiers `.glb` et `.res` de `models-v3/` viennent des versions précédentes et ne servent plus. **Garde `models-v3/textures/`** : les projets avec un terrain peint y retrouvent leurs sols.

## Limites

- La bibliothèque a besoin de l’index de la carte. Prépare d’abord la carte depuis l’accueil.
- Au tout premier lancement, les petits objets répétés (végétation, mobilier) arrivent après l’indexation des placements, environ 45 s ici. Le reste s’affiche sans attendre.
- La mémoire vidéo utilisée pendant la balade de mesure passe d’environ 470 à 820 Mio : plus de modèles restent prêts autour de la caméra.
- Les textures que le jeu compresse avec BCPack en BC7 ne sont pas lues à leur taille maximale, comme avant.

## Format des fichiers

`.model` : `GM6M`, version, longueur du JSON, 0 (quatre entiers de 32 bits), puis le JSON et les tampons, alignés sur 16 octets. Les surfaces suivent la disposition interne de Godot 4.3. `.tex` : `GM6T`, version, largeur, hauteur, format `Image.Format` de Godot, taille, puis tous les niveaux. Les tests `model_file.gd` et ceux de l’outil fixent ces formats.

## English

| Same PC, same places | 3.5.1 | 3.6.0 |
| --- | ---: | ---: |
| Area never visited, 239 models | 21.3 s | 1.2 to 1.6 s |
| Area never visited, 166 models | 14.6 s | 0.4 to 0.6 s |
| Nearby objects shown while moving at 20 m/s through an area never visited | 50 to 57% | 97 to 98% |
| Slowest frame in a hundred during that move | 52 to 54 ms | 18 to 24 ms |
| Opening an object never used before | about 2.5 s | 0.03 to 0.25 s |
| Preparing the whole library, 13,831 models | over 2 h, estimated from 96 models | about 1 min 30 |

Measured on a Ryzen 7 7700X and RTX 5060 Ti with the game on an NVMe SSD. A hard disk or a slower processor will take longer.

- **How it works** · `mapper-stream` reads the game archives, always read-only, and writes models the editor shows as they are. The game’s textures are copied without being decoded or compressed again, and the next streets are prepared in the direction you move.
- **Library** · Prepare the map from the home screen first. **Prepare** then draws one picture per object; the model itself is read from the game when you choose it.
- **First launch** · Small repeated objects (plants, street furniture) appear once their placements are indexed, about 45 s here.
- **Video memory** · About 820 MiB during the measured move, up from 470 MiB.
- **Files** · `cache/mapper/live/models-v4/` holds the models and their textures and is limited to 3 GiB. You can delete it while Mapper is closed. Older `models/` and `models-v2/` folders, and the `.glb` and `.res` files in `models-v3/`, are no longer used. **Keep `models-v3/textures/`**: projects with painted ground need it.
