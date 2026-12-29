# Vider une parcelle

[English summary](#english)

Pour remplacer un bâtiment du jeu par ton mapping, ne supprime pas ses morceaux un par un : vide toute sa parcelle. Un bâtiment est fait de plusieurs éléments séparés, avec des versions lointaines, des collisions et des volumes d’occlusion invisibles. Ceux qui restent font disparaître des murs ou des sols sous certains angles de caméra.

## Tracer la parcelle

1. Attends que le détail de la zone soit affiché, puis ouvre **Monde → Vider la parcelle…**. La vue de dessus est la plus pratique.
2. Clique un premier coin **au niveau du sol**, puis le coin opposé. Échap annule.
3. Ajuste le centre, la taille, le cap, la hauteur du sol et la hauteur à vider. La boîte colorée suit tes réglages. Ce qui se trouve au niveau du sol ou dessous reste en place. Le terrain reste aussi quand il monte plus haut que ton premier coin.

Les objets d’origine qui sont en grande partie dans la boîte disparaissent de la vue détaillée. Un arbre, un lampadaire ou un autre objet part quand son pied est dans la boîte. Ils reviennent si tu désactives la parcelle ou avec **Monde → Comparer avec l’original**. Rouvre le menu pour modifier, dupliquer, désactiver, supprimer ou cadrer une parcelle. Ctrl+Z annule chaque changement.

## Analyser et garder un objet

**Analyser** lit les fichiers du jeu sans les modifier. Le résultat indique ce qui sera retiré, découpé et laissé en place. Coche un objet pour le garder, par exemple un arbre ou un lampadaire du trottoir.

## Exporter

**Projet → Exporter vers un dossier…** ajoute les fichiers corrigés dans `stream/stock/`. L’installation du jeu n’est jamais modifiée. Si la parcelle ne peut pas être vidée, l’export est refusé et la raison est affichée.

L’occlusion est corrigée sans réglage, même sans parcelle, autour des objets que tu ajoutes, supprimes, masques, déplaces ou remplaces. Les véhicules et les objets de moins d’un mètre sont ignorés. Si cette correction échoue, le mapping est exporté comme avant et une note le signale. **Exporter jeu** ne l’inclut pas quand le mapping contient seulement des placements.

## Utiliser le mapping dans VI MP

Copie `mapping.rmp` dans `maps/` et tout le dossier `stream/` dans ta ressource, avec `stream/stock/projet.txt`. Ce petit fichier permet au Mapper de reconnaître ton export précédent, même si tu renommes le projet. Quand tu réexportes le même mapping, remplace l’ancien dossier `stream/` au complet.

Si la ressource vient d’un export sans `projet.txt`, retire-la du dossier du serveur avant de réexporter. Sinon, le Mapper la prend pour un autre mapping et repart de ses modifications : un objet que tu veux faire revenir resterait retiré.

Pour partir d’un mapping existant et en faire un autre, crée un nouveau projet. **Enregistrer sous…** garde le même identifiant, et le Mapper prend alors le premier mapping pour une ancienne version du second.

Deux ressources ne peuvent pas fournir le même fichier : la première démarrée gagne. Si tu as plusieurs mappings dans un quartier, indique le dossier `resources` du serveur dans **Outils → Paramètres…**. L’export repart alors des fichiers déjà modifiés par tes autres ressources et nomme celles qui sont concernées. Démarre le nouveau mapping avant elles, ou retire de l’ancienne ressource les fichiers cités. Au-delà de quatre fichiers, la liste complète est dans `fichiers-communs.txt`, dans le dossier exporté. Le dossier du serveur est seulement lu. S’il est introuvable, l’export le signale et part des fichiers du jeu.

### Plusieurs mappings avec des props personnalisés

Chaque export avec des props personnalisés fournit jusqu’à trois registres : `am_electronics.ztyp`, puis `am_chairs.ztyp` et `am_tables.ztyp`. Si deux ressources les fournissent, seule la première démarrée compte et les modèles de l’autre restent invisibles. Le plus simple est de réunir les deux mappings dans un seul projet du Mapper.

Sinon, copie tous les fichiers `stream/addon/` des mappings dans un même dossier vide `commun/stream/addon/`, puis génère des registres communs. Place les `.ztyp` obtenus dans le `stream/` de la ressource qui démarre en premier. Recommence après chaque nouvel export.

```powershell
& '.\Kit-Props-Custom-VODKA\bin\stream\facade-native.exe' pack-stream-registries 'E:\Jeux\GTA6\levels.rpf' 'E:\Jeux\GTA6\game_scarlett_master.exe' '.\commun\stream'
```

## Réussir le nouveau bâtiment

- **Sol** · Pose un sol avec **Collision en jeu**, y compris sous le perron et le seuil.
- **Murs et portes** · Les collisions d’un GLB sont au plus 16 boîtes. Une maison entière dans un seul GLB peut avoir sa porte bouchée. Décoche la collision de l’enveloppe et ajoute des murs simples, un par pan, en laissant le passage libre.
- **Ancienne terrasse** · Sans terrain dessous, un plancher à moins de 1,5 m du sol indiqué est gardé comme sol. S’il clignote sous le tien, baisse **Hauteur du sol** à plus de 1,5 m sous cette terrasse. Le terrain reste en place. Relance **Analyser** pour contrôler.
- **Arrivée des joueurs** · Fais apparaître les joueurs dehors. À la connexion, le sol de ton bâtiment se charge un instant après le joueur.

## Vérification en jeu

Une maison des Keys a été vidée avec le Mapper puis remplacée par une maison importée, sur VI MP 0.4.0 et la version Xbox Series 1.0.2.1. Le bâtiment d’origine a disparu, les pièces se visitent et les textures sont correctes. Après avoir vidé une parcelle, contrôle la tienne de près, de loin, sous plusieurs angles et en marchant partout.

## Partager un export

`stream/stock/` contient des copies modifiées de fichiers du jeu et, si un dossier de serveur est réglé, les changements de tes autres ressources. Garde ces exports pour ton serveur. `fichiers-communs.txt` cite le nom de tes ressources : supprime-le avant de partager le dossier.

## Mode Histoire

Le kit contrôle les fichiers `.zmap` et `.zdd` comme les `.zdr` et `.zbn`. Une parcelle demande un port accepté pour les façades en streaming, soit VODKA 0.5.5. Un mapping sans parcelle se lance sans ses corrections d’occlusion avec un autre port, ou quand il contient seulement des placements : avec VODKA 0.5.5, elles demandent au moins un prop personnalisé ou une façade en streaming. Le rendu d’une parcelle vidée n’a pas encore été vérifié en mode Histoire.

## Limites

- Un prop personnalisé n’est plus affiché au-delà d’environ 145 m. Ton bâtiment n’a donc pas de version lointaine et la parcelle paraît vide de loin.
- 64 parcelles par projet, 500 m de côté et 96 fichiers du jeu modifiés par export.
- Un maillage au bord de la parcelle et utilisé ailleurs reste entier.
- Un fichier du jeu dont le nom est inconnu ne peut pas être remplacé. L’analyse le signale.
- Un objet partagé en haut d’une tour reste visible quand les fichiers du jeu ne permettent pas de le descendre sous la rue. L’analyse et la note d’export le nomment.
- Le jeu n’a pas toujours de sol sous un bâtiment. Pose un sol dans ton mapping, sinon les joueurs tombent à cet endroit.
- Un câble qui passe dans la boîte est coupé à son bord. Baisse la hauteur à vider pour le garder.

## English

**World → Clear a plot…** removes a whole original building with its far versions, its collisions and the invisible occlusion volumes that made floors or walls vanish at some camera angles. Click a first corner at ground level, then the opposite corner. Use **Analyse** to list what goes and tick what you want to keep, then use **Project → Export to folder…**. The repaired files go to `stream/stock/`. Your game installation is only read.

- **VI MP** · Copy `mapping.rmp` to `maps/` and the whole `stream/` folder to your resource. When two resources provide the same file, the first one started wins. Set your server's `resources` folder in **Tools → Settings…** so that an export starts from files your other resources already changed.
- **Several mappings with custom props** · Each export provides up to three shared `.ztyp` files. Put the mappings in one project, or build shared registries with the command above.
- **Your building** · Add a solid floor, since the game often has none under a building. Collisions are at most 16 boxes per GLB, so model walls separately to keep doorways open. A custom prop is drawn up to about 145 m.
- **Sharing** · `stream/stock/` holds modified copies of game files, and `fichiers-communs.txt` names your server resources. Keep such exports for your own server.
- **Checked in game** · A house in the Keys was cleared and replaced on VI MP 0.4.0 with Xbox Series 1.0.2.1. Story Mode has not been checked for cleared plots, which need a port accepted for streamed facades (VODKA 0.5.5).
