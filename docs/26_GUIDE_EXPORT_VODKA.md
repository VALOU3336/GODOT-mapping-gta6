# Exporter et jouer avec un mapping

**GTA6 Mapper · VODKA d’origine · Mode Histoire**

Pour créer un mapping, télécharge **GTA6 Mapper pour Windows**. Si tu as seulement reçu un mapping, télécharge le **Kit Props Custom pour VODKA**. Le ZIP du kit contient le guide, les scripts et les outils à utiliser avec ta propre installation de VODKA. [Téléchargements 3.6.0](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/tag/v3.6.0)

## Sur le PC qui crée le mapping

1. Ouvre et enregistre ton projet dans le Mapper. Au besoin, vérifie le chemin du jeu dans **Paramètres → Installation du jeu**.
2. Ouvre l’espace **Exporter**, puis **Partager un dossier → Choisir le dossier…**, et choisis un dossier hors du jeu, par exemple `D:\Mappings`. Clique sur **Exporter**.
3. Clique sur **Ouvrir le dossier**. Le Mapper vient de créer `Mon mapping - Export`. Pour jouer sur ton PC, tu peux cliquer sur **Lancer avec VODKA** dans le Mapper. Pour l’envoyer à un ami, partage le dossier d’export entier.

![L’écran Exporter, avec les choix Jouer sur ce PC et Partager un dossier](images/guide-export-vodka/menu-export.png)
![Fenêtre de confirmation de l’export](images/guide-export-vodka/confirmation-export.png)

### Régler un prop personnalisé

1. Dans le catalogue, clique sur **Importer un modèle**, puis place le prop dans la scène.
2. Sélectionne ce placement et ouvre ses réglages. La fiche affiche son échelle et ses dimensions. **Collision en jeu** est cochée par défaut. Décoche-la pour laisser traverser un élément décoratif.
3. Coche **Destructible en jeu** pour demander au chargeur d’autoriser les dégâts. Enregistre le projet pour conserver ces deux réglages par placement.

### Export de props en streaming

Si ton mapping contient des props personnalisés et aucune modification de façade, le Mapper crée un dossier `stream/`. Une ressource de modèle contient sa texture diffuse et ses volumes de collision. Les exemplaires qui utilisent le même GLB à la même taille partagent la ressource. Tu peux conserver des réglages de collision et de dégâts différents pour chacun.

Utilise des GLB opaques. Quand un GLB fournit plusieurs textures diffuses, le Mapper les assemble dans une image de 4 096 × 4 096 pixels au maximum, sans réduire leur résolution. Pour cet assemblage, les coordonnées UV doivent rester entre 0 et 1. Le Mapper essaie les profils de matériau compatibles avec les trois niveaux de détail. À chaque niveau, le compilateur compare les positions, les normales, les UV et les triangles aux données transmises au convertisseur. Il relit aussi le maillage après l’ajout de la texture et peut générer jusqu’à 16 volumes simples par ressource. Ce profil refuse les matériaux transparents. Il garde la couleur des surfaces émissives et omet leur éclairage.

Le profil Xbox Series 1.0.2.1 accepte au maximum 125 variantes de modèle ou de taille et 8 192 opérations par export. Un ajout, un masquage ou un remplacement compte comme une opération. Les ressources et les placements sont limités à 512 Mio. Le Mapper refuse le dossier si le paquet dépasse ces limites. Le chargeur peut maintenir 256 placements actifs à proximité et demande une distance d’affichage de 145 m. Le décor et le chargement du secteur influencent la visibilité réelle.

Le Mapper calcule les volumes de collision à partir des faces rendues. Pour les parties courbes ou coudées, il compare trois axes de découpe et retient les boîtes qui réduisent le volume de collision. En mode Histoire sur VODKA d’origine, un export de 8 192 placements sur 64 secteurs a chargé 128 objets et 125 variantes par visite sur deux secteurs. Les 75 contrôles de collision ont réussi sur le parcours A–D–A. Lors d’un autre essai, un cône configuré comme destructible est resté absent après le retour dans son secteur. Les captures dégagées du cône et des panneaux à environ 5, 30 et 70 m montrent une silhouette conservée pour ces modèles.

Après avoir déplacé des props, réexporte dans le même dossier parent. Le Mapper peut réutiliser les ressources du dernier export si leurs empreintes, les fichiers de jeu et les outils de conversion correspondent. Il réécrit les placements et vérifie le nouveau paquet avant publication.

Les volumes générés sont des boîtes. Un GLB qui contient toute l’enveloppe d’une maison peut donc avoir une porte ou une fenêtre bouchée. Décoche **Collision en jeu** sur cette enveloppe et ajoute des murs simples, un par pan, avec le passage libre.

Depuis la version 3.5.1, la caméra s’arrête sur les volumes pleins : murs, sols, plafonds et colonnes. Avant, ils gardaient le matériau de collision d’un cadre de portail, que la caméra traverse. Elle passe encore à travers les garde-corps bas, d’au plus 25 cm d’épaisseur et de 30 cm à 1,35 m de haut. Réexporte tes anciens mappings pour en profiter.

Depuis la version 3.4.0, un prop personnalisé n’affiche plus que ta texture. Avant, il gardait aussi la salissure et le relief d’un modèle du jeu, visibles sous forme de traits noirs. Réexporte tes anciens mappings pour en profiter.

### Streamer une modification de façade

Quand le mapping contient une ouverture, le dialogue d’export propose **Streamer les façades (expérimental)**. Cette option utilise le profil VODKA Xbox Series 1.0.2.1 et les archives déjà installées. L’export peut contenir uniquement les ressources de façade, ou les combiner avec des props personnalisés. La préparation RPF reste le choix proposé par défaut.

Le Mapper recherche le dictionnaire `vocabulary.txt` dans le dossier `Kit-Props-Custom-VODKA/bin/stream/names/` ou dans le dossier de noms OpenRage configuré pour le poste qui crée le mapping. Une ressource stock dont le nom et l’empreinte sont inconnus est refusée. Le kit vérifie les ressources déjà exportées à partir de leur lien avec le jeu installé.

Si l’ouverture donne sur une zone sans sol, importe un plancher et active **Collision en jeu** pour créer un appui. Dans le scénario DS24, les rayons ont confirmé le plancher au seuil et à l’intérieur. Le joueur a traversé l’ouverture à pied en conservant la même hauteur.

### Démarrer un test sans intervention

Ajoute `-DemarrageAutomatique` à l’appel de `scripts/launch-prop-mapping.ps1`. Installe une version de FFmpeg qui propose `gfxcapture` et garde la session Windows ouverte et déverrouillée. La reconnaissance de texte intégrée à Windows doit être disponible. Le lanceur reconnaît le sélecteur du profil **PLAYER**, ramène la fenêtre VODKA au premier plan si nécessaire, puis envoie Entrée. Il attend ensuite que MapLoader confirme le chargement du paquet. Le journal `demarrage-*.log` se trouve dans le dossier préparé.

### Le dossier à transmettre

- **Jouer avec ce mapping.bat** lance la carte. Garde tous les autres fichiers à côté, dont `Lancer le mapping.ps1`.
- `mapping.rmp` contient les placements. `manifest.json` liste les fichiers, leurs tailles et leurs empreintes. Laisse `stream/` et son contenu au même emplacement. Si ton export contient des `.rpfmod` et des images PNG, garde-les également.

Depuis la version 3.4.0, `stream/stock/` peut contenir des copies modifiées de fichiers du jeu. [Ce qu’il faut savoir avant de partager](29_VIDER_UNE_PARCELLE.md#partager-un-export).

> **À envoyer** · Compresse `Mon mapping - Export` en ZIP. Si ton ami découvre le Mapper, envoie-lui aussi le dossier `Kit-Props-Custom-VODKA` complet, `bin/` compris. Garde ton projet `.json` pour les prochaines modifications.

<!-- pagebreak -->

## Sur un nouveau PC

### 1. Prépare les trois dossiers

- **VODKA** · Repère le fichier `vodka.exe` de ton installation. Le kit accepte les versions officielles **0.5.5** et **0.7.6** pour les props en streaming. La [0.9.1](28_VODKA_091.md) dispose d’un profil dédié pour les props personnalisés. Les façades en streaming et les parcelles vidées demandent la **0.5.5**. Les anciens exports RPF utilisent la **0.5.5** ou la **0.7.0**. Teste le mode Histoire une fois, puis ferme le jeu.
- **Jeu** · Repère le dossier de ton jeu **Xbox Series 1.0.2.1** qui contient `game_scarlett_master.exe` et `levels.rpf`.
- **Kit** · Place le dossier `Kit-Props-Custom-VODKA` complet où tu veux, par exemple dans `D:\GTA6Mapper`. Le kit suffit pour jouer à un mapping déjà exporté. Pour un export avec `stream/`, utilise la version du kit qui contient `bin/stream/`. Décompresse le ZIP du kit en entier pour conserver le guide et tous les outils. [Télécharger le ZIP du kit 3.6.0](https://github.com/VALOU3336/GODOT-mapping-gta6/releases/download/v3.6.0/Kit-Props-Custom-VODKA-3.6.0.zip)

### 2. Lance le mapping reçu

1. Décompresse `Mon mapping - Export` où tu veux, en dehors du dossier du jeu. Ouvre le dossier d’export dans l’Explorateur, clique dans la barre d’adresse, tape `powershell` puis appuie sur **Entrée**.
2. Copie la commande ci-dessous dans PowerShell. Remplace les trois chemins par ceux de ton PC, en gardant les guillemets. Appuie sur **Entrée**.

```powershell
& '.\Jouer avec ce mapping.bat' `
  -DossierMapper 'D:\GTA6Mapper' `
  -DossierJeu 'E:\Jeux\GTA VI' `
  -Vodka 'C:\Outils\VODKA\vodka.exe'
```

- `-DossierMapper` indique le dossier qui **contient** `Kit-Props-Custom-VODKA`.
- `-DossierJeu` indique le dossier qui **contient** `levels.rpf`.
- `-Vodka` indique le **chemin complet du fichier** `vodka.exe` que tu utilises déjà.

Le lanceur vérifie le paquet et réutilise les archives installées pour les placements seuls et les exports avec `stream/`. Les exports avec `.rpfmod` peuvent demander environ **80 Gio libres** pour la copie préparée et les textures.

Si le lanceur VODKA possède déjà un cache graphique configuré, le kit peut le réutiliser au démarrage. Garde ce cache pour tester un mapping. Un cache vide est surtout utile pour mesurer un premier lancement à froid.

Pour vérifier l’installation et le paquet hors jeu, ajoute `-VerificationSeule` à la commande. Lors du premier lancement en streaming, le lanceur peut copier ta progression dans le profil privé du mapping s’il retrouve le dossier de données VODKA associé à ce jeu. Les sessions suivantes reprennent la progression de ce profil privé.

Une fois VODKA ouvert, charge le **mode Histoire** et rejoins la zone du mapping. Pour revenir à ton profil habituel, ferme cette session puis lance VODKA comme d’habitude.
