# Chargement des détails et de la bibliothèque · Mapper 3.6.1

[English summary](#english)

## Ce qui a changé

| Mesure, même PC et mêmes lieux | 3.5.1 | 3.6.1 |
| --- | ---: | ---: |
| Quartier jamais visité, 239 modèles | 21,3 s | 0,7 à 1 s |
| Quartier jamais visité, 166 modèles | 14,6 s | 0,4 s |
| Objets proches affichés pendant une balade à 20 m/s, zone jamais visitée | 50 à 57 % | 98 % |
| Image la plus lente sur cent pendant cette balade | 52 à 54 ms | 18 ms |
| Ouvrir un objet jamais utilisé | environ 2,5 s | 0,03 à 0,25 s |
| Préparer toute la bibliothèque, 13 839 modèles | plus de 2 h, estimé sur 96 modèles | 1 min 22 |

PC de mesure : Ryzen 7 7700X, RTX 5060 Ti, jeu sur SSD NVMe. Un disque dur ou un processeur plus modeste donnera des temps plus longs.

## Comment ça marche

`mapper-stream` lit les archives du jeu, toujours en lecture seule, et prépare des modèles que l’éditeur affiche tels quels.

- **Textures** · Le jeu les stocke dans des formats que la carte graphique lit directement. Elles sont copiées sans être décodées ni recompressées.
- **Archives** · L’index OpenRAGE créé avec la carte contient déjà les noms des fichiers. L’outil les retrouve par leur empreinte au lieu de les rechercher à chaque lancement.
- **Mémoire** · L’outil donne les modèles à l’éditeur directement en mémoire, par une liaison interne à l’ordinateur et protégée par une clé. Une balade n’écrit rien sur le disque. La 3.6.0 y écrivait jusqu’à 2,3 Go en 22 secondes, ce qui pouvait figer l’éditeur plusieurs secondes sur un disque presque plein ou occupé par un jeu. Si un logiciel de sécurité interdit cette liaison, le Mapper repasse de lui-même par des fichiers.
- **Rues voisines** · Quand la caméra avance, l’outil prépare d’avance les modèles qui arrivent devant elle.
- **Collisions** · Elles sont construites quand un clic ou un objet posé en a besoin, ou quand la caméra ne bouge plus.
- **Bibliothèque** · **Préparer** dessine une miniature par objet et ne garde que l’image. Le modèle est relu dans le jeu au moment où tu le choisis. Les véhicules et les personnages passent toujours par ViceRPF, qui connaît leurs couleurs et leurs pièces.

## Où sont les fichiers

`cache/mapper/live/models-v4/` ne contient plus que les objets ouverts depuis la bibliothèque, avec leurs textures. Ce dossier est limité à 512 Mio, et moins encore quand il reste moins de 4 Gio sur le disque : ce qui a servi il y a le plus longtemps part en premier. La 3.6.1 y efface d’elle-même ce que la 3.6.0 avait laissé en trop. Tu peux le supprimer quand le Mapper est fermé, il se reconstruit.

Les dossiers `models/`, `models-v2/` et les fichiers `.glb` et `.res` de `models-v3/` viennent des versions précédentes et ne servent plus. **Garde `models-v3/textures/`** : les projets avec un terrain peint y retrouvent leurs sols. Une image de sol n’y est écrite que lorsque tu prends ce sol, ou lorsqu’un projet l’a perdue et que tu affiches la zone d’où il vient.

## Limites

- La bibliothèque a besoin de l’index de la carte. Prépare d’abord la carte depuis l’accueil.
- Au tout premier lancement, les petits objets répétés (végétation, mobilier) arrivent après l’indexation des placements, environ 50 s ici. Le reste continue de s’afficher, y compris quand tu te déplaces, en une seconde environ par quartier. Avec la 3.6.0, un déplacement attendait la fin de l’indexation.
- L’outil utilise environ 700 Mo de mémoire vive pendant une balade, et 300 Mo quand la caméra s’arrête.
- La mémoire vidéo utilisée pendant la balade de mesure passe d’environ 470 à 840 Mio : plus de modèles restent prêts autour de la caméra.
- Les textures que le jeu compresse avec BCPack en BC7 ne sont pas lues à leur taille maximale, comme avant.

## Format des fichiers

`.model` : `GM6M`, version, longueur du JSON, 0 (quatre entiers de 32 bits), puis le JSON et les tampons, alignés sur 16 octets. Les surfaces suivent la disposition interne de Godot 4.3. `.tex` : `GM6T`, version, largeur, hauteur, format `Image.Format` de Godot, taille, puis tous les niveaux. Les tests `model_file.gd` et ceux de l’outil fixent ces formats.

Liaison : `provider.json`, dans le dossier de la session, donne le port et la clé. L’éditeur envoie la clé, puis pour chaque fichier la longueur du nom sur un octet et le nom ; l’outil répond par une longueur sur 32 bits et les octets. Le port n’écoute que sur l’ordinateur lui-même.

## English

| Same PC, same places | 3.5.1 | 3.6.1 |
| --- | ---: | ---: |
| Area never visited, 239 models | 21.3 s | 0.7 to 1 s |
| Area never visited, 166 models | 14.6 s | 0.4 s |
| Nearby objects shown while moving at 20 m/s through an area never visited | 50 to 57% | 98% |
| Slowest frame in a hundred during that move | 52 to 54 ms | 18 ms |
| Opening an object never used before | about 2.5 s | 0.03 to 0.25 s |
| Preparing the whole library, 13,839 models | over 2 h, estimated from 96 models | 1 min 22 |

Measured on a Ryzen 7 7700X and RTX 5060 Ti with the game on an NVMe SSD. A hard disk or a slower processor will take longer.

- **How it works** · `mapper-stream` reads the game archives, always read-only, and prepares models the editor shows as they are. The game’s textures are copied without being decoded or compressed again, and models are prepared ahead of a moving camera.
- **Memory** · The tool hands models to the editor straight from memory, over a connection that stays inside the computer and needs a key. Moving around writes nothing to the disk. 3.6.0 wrote up to 2.3 GB in 22 seconds, which could freeze the editor for several seconds on a disk that was nearly full or busy with a game. If security software forbids that connection, Mapper goes back to files by itself. The tool takes about 700 MB of memory while you move, 300 MB once the camera rests.
- **Library** · Prepare the map from the home screen first. **Prepare** then draws one picture per object; the model itself is read from the game when you choose it.
- **First launch** · Small repeated objects (plants, street furniture) appear once their placements are indexed, about 50 s here. Everything else keeps appearing, also while you move, in about a second per area. In 3.6.0, moving waited for the indexing to end.
- **Video memory** · About 840 MiB during the measured move, up from 470 MiB.
- **Files** · `cache/mapper/live/models-v4/` now only holds the objects opened from the library. It is limited to 512 MiB, less when under 4 GiB is free on the disk; 3.6.1 removes what 3.6.0 left there beyond that. You can delete it while Mapper is closed. Older `models/` and `models-v2/` folders, and the `.glb` and `.res` files in `models-v3/`, are no longer used. **Keep `models-v3/textures/`**: projects with painted ground need it. A picture is only written there when you take a ground, or when a project has lost one and you show the area it comes from.
