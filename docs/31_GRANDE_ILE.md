# Grande Île · Mapper Terrain 4

## Ouvrir et jouer

Dans le Mapper, ouvre [Grande-Ile.json](exemples/Grande-Ile.json). Les paramètres du pinceau et du projet sont décrits dans [le guide du terrain](30_TERRAFORMING.md). Garde le cache local de l’atlas pour réexporter les textures choisies. Sur une autre installation, recharge le même atlas ou prélève les sols sur la carte locale avant de réexporter.

Dans la préversion locale, quitte les autres sessions de VODKA, puis lance **Grande-Ile-export → Grande-Ile - Export → Jouer avec ce mapping.bat**. Le jeu démarre au point de sauvegarde. Rejoins X = 2460, Y = 224, Z = 3,60 m. Pour masquer l’île, appuie sur F7 une fois revenu sur la terre ferme. Quitte la session privée pour revenir au port habituel.

| Repère | X | Y | Z conseillé à pied |
| --- | ---: | ---: | ---: |
| Prairie centrale | 2460 | 224 | 3,60 |
| Plage sud | 2460 | 215 | 2,50 |
| Crête | 2450 | 230 | 6,60 |

La nouvelle île compte 122 tuiles de 4 m de côté. Environ 1 000 m² dépassent le niveau d’eau de référence à 0,30 m, contre 420 m² pour l’île précédente. L’estimation repose sur les points de la grille au mètre. Les pentes sous-marines participent au budget. Avec les touffes, le projet utilise 123 maillages et trois registres sur 128 fichiers autorisés. Il reste deux variantes disponibles pour des maillages supplémentaires. Les 16 palmiers sont des placements du jeu. Avant de viser une île beaucoup plus grande, il faudra regrouper plusieurs tuiles dans une ressource ou répartir le chargement par secteurs. La limite du profil reste fixée à 128 fichiers.

## Matériaux et relief

Pour la roche et la plage, l’export lit le premier matériau du modèle de référence dans les archives Xbox Series 1.0.2.1 installées. Il vérifie le nom, l’identifiant de l’effet et la disposition des textures. Il associe la couleur de l’atlas choisi dans le projet aux quatre entrées de couleur puis relit la ressource avant activation. Les deux quadrants de l’atlas proviennent du jeu. Leur désignation exacte reste inconnue.

| Surface | Référence | Effet | Application |
| --- | --- | --- | --- |
| Hautes herbes | `veg_bush_elephant_grass_med_01`, `veg_bush_reeds_med_02` | Matériaux des plantes complètes chargées par le jeu | 4 graminées et 16 groupes de roseaux sans collision |
| Herbes basses | `mapper_wind_grass_04` | Matériau de prop | 52 touffes animées sur maillage partagé, sans collision |
| Rocher | `sb_40_ground_rocks` | `0x360e396b` | Quatre tuiles de crête à au moins 90 % de roche sur les 25 sommets |
| Plage | `n01_e05_004_hd` | `0x61fad45c` | 75 tuiles à au moins 95 % de sable sur les 25 sommets |

Les 43 autres tuiles gardent le mélange de couleurs du Mapper. La variation des poids utilise les coordonnées du monde pour rester cohérente au passage d’une tuile à l’autre. Les touffes suivent le vent mesuré dans le jeu. Les brins courts restent intégrés au maillage. Dans Godot, l’aperçu montre les surfaces et les brins courts. La densité finale et les shaders du jeu se vérifient en mode Histoire.

Les herbes hautes restent des placements du jeu. Lors du premier essai, le shader de prairie `veg_grass_sml_01` appliqué seul au maillage du Mapper ne produisait aucun brin visible. Le projet utilise donc les plantes complètes avec leurs matériaux. La couche de sol de la prairie reste un mélange du Mapper.

## Contrôle en jeu sur la grande île

Le paquet contient 210 placements. La lecture des données des 122 tuiles donne 62 464 triangles de collision, dont 48 876 de sable et 13 588 avec le matériau par défaut. La hauteur du maillage n’a pas changé lors de la dernière correction de teinte du sable.

- **Arrivée** — Après téléportation depuis le point de sauvegarde, le chargeur a attendu 1,453 s pour les quatre tuiles d’arrivée. La position du personnage s’est stabilisée à Z = 3,69 m. Le dernier des 210 placements est apparu environ 32 s après le début de l’arrivée. Pour parcourir toute l’île, attends la fin de ce chargement.
- **Collisions** — 96 impacts sur 96 essais, répartis en quatre groupes de 24 sur le profil transversal, les raccords, la plage et la crête. Écart absolu moyen de 0,019 mm et maximum de 0,114 mm. Le fichier `Collisions.csv` compare le triangle du maillage et l’impact d’un rayon vertical de 16 cm centré sur l’altitude prévue. Le masque vaut 511. Les écarts ne concernent que les points sondés.
- **Rendu et textures** — La plage, la crête et les deux plantes du jeu sont visibles de près. Compare `Plage-avant.png` et `Grande-Plage.png` dans **Essai Histoire**. Sur les deux captures ramenées à 700 × 394 pixels, la différence de luminance moyenne entre deux bandes de 440 × 18 pixels (X = 130, Y = 305 et 351) passe de 15,1 à 0,5 niveau. La lumière évolue entre les prises. Certains raccords restent visibles en vue oblique.
- **Niveaux de détail** — Les palmiers et le relief restent visibles depuis le large. Les herbes basses deviennent moins denses avec la distance. Les dimensions des 16 palmiers étaient encore indisponibles lors de l’export. Le Mapper n’a donc pas ajouté de correction d’occlusion pour ces objets. Les seuils de changement de détail de chaque modèle restent à vérifier séparément.

Les essais automatisés comptent 60 contrôles Godot avec OpenGL, 67 tests Rust et 55 contrôles du chargeur C++. Le dernier export OpenGL s’est terminé sans erreur de maillage. Le profil de test et le cache restent sur D:.

## Essai physique en mode Histoire

VODKA 0.9.1 en mode Series S, ray tracing coupé, profil privé. Les deux couloirs du banc d’essai mesurent 40 m de long. Leur hauteur constante est de 3,025 m sur 10 465 points, avec le microrelief neutralisé dans une copie de travail. Cette piste est séparée de la grande île. Le matériau de collision vaut `0x1084` sur la trajectoire sableuse et 0 sur la trajectoire témoin.

Même Banshee, mêmes coordonnées de départ en Y, mêmes réglages et quatre roues au sol. Le frein à main est appliqué immédiatement après le réglage de la vitesse à 8 m/s (28,8 km/h). Les positions de départ et d’arrêt sont relevées au centimètre. Chaque série comprend cinq passages.

| Matériau | Distance moyenne | Minimum | Maximum |
| --- | ---: | ---: | ---: |
| Sable | 7,10 m | 7,08 m | 7,12 m |
| Témoin | 9,16 m | 9,10 m | 9,38 m |

La Banshee parcourt environ 22 % de distance en moins avant de s’arrêter sur le sable. Cette mesure combine la résistance au roulement et le comportement des pneus au frein à main. Elle ne donne pas un coefficient d’adhérence en virage. La première série exploratoire avec 50 ms de roue libre a été exclue de ces moyennes pour conserver la même vitesse initiale.

Dans le dossier **Essai Histoire**, `Freinage-8ms.csv` donne les dix essais. La colonne `distance_m` mesure la progression dans l’axe Y. La décélération indiquée correspond à la valeur constante équivalente calculée à partir de cette distance et de la vitesse initiale.

Le personnage a parcouru la voie de sable dans les deux sens. La caméra fixe ne montre pas de nouvelles empreintes persistantes après le passage. La vidéo `pas-piste.mp4` et les deux vues `piste-avant.png` et `piste-apres.png` permettent de revoir le passage.

La prise en charge des autres ports et de VI MP reste à qualifier séparément.
