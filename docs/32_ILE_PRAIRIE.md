# Île Prairie · Mapper Terrain 5

## Rejouer l’essai sur VODKA

Ouvre [Île Prairie](exemples/Ile-Prairie.json) dans le Mapper pour éditer l’île. Pour utiliser le paquet de la préversion locale, quitte les autres sessions de VODKA et lance **Ile-Prairie-export → Ile-Prairie - Export → Jouer avec ce mapping.bat**. Le jeu démarre au point de sauvegarde du profil privé. Rejoins X = 2460, Y = 224, Z = 3,90 m. Attends que les arbres du rivage soient apparus avant d’explorer les bords. Pour désactiver le mapping, retourne sur la terre ferme avant d’utiliser F7. Quitte la session privée pour retrouver ton port habituel.

La grille de 248 tuiles couvre 3 968 m², fonds marins compris. Sur une grille au mètre, 2 248 points dépassent la cote de référence de 0,30 m. Cela donne une estimation de 2 248 m² émergés, contre environ 1 000 pour [Grande Île](31_GRANDE_ILE.md). Les vagues déplacent la limite réelle de la plage.

| Zone | X | Y | Vérification |
| --- | ---: | ---: | --- |
| Centre | 2460 | 224 | Arrivée et tenue au sol |
| Prairie | 2462 | 231 | Brins, ombres et couverture du sol |
| Ouest | 2434 | 218 | Troncs sur pente sableuse |
| Nord | 2466 | 237 | Pieds des palmiers dans l’herbe |
| Est | 2483 | 218 | Transition entre sable et végétation |

## Contenu du paquet

L’essai utilise VODKA 0.9.1 et les archives Xbox Series 1.0.2.1, en mode Histoire, profil Series S et ray tracing désactivé. L’extension à 256 fichiers s’applique au profil vérifié ici. La vérification des signatures reste active. L’installation d’origine reste en lecture seule.

Les 252 fichiers de streaming comprennent 248 maillages avec collision, un modèle de touffe réutilisé et trois registres. Les 352 placements comprennent le terrain, 46 touffes animées, 26 plantes du jeu et 32 palmiers (18 cocotiers et 14 petits sagoutiers). Les touffes et les plantes décoratives n’ajoutent pas de sol physique.

| Surface | Tuiles | Matériau contrôlé à l’export |
| --- | ---: | --- |
| Prairie | 10 | `n01_w07_026_hd.#dr`, effet `0x76fcff28` |
| Sable | 130 | `n01_e05_004_hd.#dr`, effet `0x61fad45c` |
| Roche | 3 | `sb_40_ground_rocks.#dr`, effet `0x360e396b` |
| Sols mélangés | 105 | Mélange calculé par le Mapper, effet `0xfb0d7769` |

Les trois effets de terrain proviennent des archives locales. Le Mapper fournit la couleur aux quatre entrées du matériau. Le projet utilise le canal d’herbe généré par le Mapper et deux quadrants d’un atlas local pour la plage et la roche. Le shader de prairie et la texture d’herbe ont donc des origines différentes. Pour réexporter, conserve l’atlas désigné par l’empreinte du projet dans le cache ou prélève les sols à nouveau avec [l’outil de terrain](30_TERRAFORMING.md).

## Protocole d’essai

1. Comparer les tailles et les SHA-256 du manifeste aux fichiers du profil privé. Vérifier les identifiants distincts dans le journal VFS, puis les identifiants créés dans MapLoader. Le montage seul ne prouve pas l’apparition des objets.
2. Depuis le point de sauvegarde, rejoindre le centre et suivre le maintien du personnage jusqu’à la disponibilité des collisions de proximité. Comparer la position après libération et après chargement de la végétation.
3. Calculer la hauteur du triangle à partir des sommets exportés au pas de 25 cm. Comparer les impacts de 120 sondes verticales sur le profil transversal, les raccords, la plage, la crête et la prairie.
4. Comparer les pivots réellement appliqués au projet et à la surface. Aux 32 pieds de palmiers, une sonde de ±8 cm peut toucher la végétation. Conserver cette première mesure et refaire une passe de ±3 mm pour isoler la surface. Compléter par les vues rapprochées.
5. Pour comparer le raccord, reprendre la vue depuis (2461, 224, 21) vers (2461, 228, 2), champ de 58°. Relever sur cinq paires de zones voisines l’écart absolu de luminosité à l’écran, pondéré par 0,2126 R + 0,7152 V + 0,0722 B. Les centres du CSV sont exprimés sur une largeur de référence de 700 pixels. La lumière, le vent et les ombres peuvent changer entre deux sessions.

## Résultats du 30 décembre 2026

Le premier essai à 408 placements s’est arrêté après la création du 400ᵉ objet. La cause exacte de l’arrêt reste inconnue. Le chargeur sert désormais le relief en priorité et attend les collisions sur la zone d’arrivée. La préversion limite le décor facultatif de cette île pour conserver 352 placements. Les deux essais suivants ont créé les 352 placements en 58,6 puis 75,3 secondes entre la première et la dernière création.

| Mesure du dernier essai | Résultat |
| --- | --- |
| Ressources distinctes conformes | 252 sur 252, 393 497 936 octets |
| Arrivée à pied | 36 tuiles attendues, libération après 8,78 s, personnage hors de l’eau |
| Terrain | 248 tuiles présentes, 120 impacts sur 120, écart maximal de 0,238 mm |
| Palmiers | 18 pivots initialement au-dessus du sol, 32 corrections conformes aux positions du projet |
| Sol aux pieds | 32 impacts de proximité, écart maximal de 0,020 mm après arrondi supérieur |
| Raccord de prairie | Écart moyen de luminosité de 29,40 à 17,09 sur 255 pour les cinq paires de cette vue |

Le pivot corrigé se situe entre 13,8 et 30 cm sous la surface selon le modèle et la pente. Cette cote désigne l’origine du modèle. La vérification visuelle porte sur les groupes photographiés sur la plage et les pentes. Aucun espace visible sous les pieds contrôlés. Les sondes larges à l’axe des plantations ont donné 20 impacts à plus d’un millimètre du maillage, jusqu’à 6,6 cm plus haut. La sonde courte teste la présence du sol sous ces contacts, sans établir l’identité de l’objet du premier impact.

Le sable rejoint l’herbe progressivement sur les pentes. Les brins et les touffes ressortent du sol. Le pourtour du shader de prairie se distingue encore de haut et certains raccords sur le sable restent droits. À distance, des éléments du relief s’estompent suivant la caméra. L’export a signalé l’absence de dimensions pour l’occlusion automatique des 32 plantations. Les niveaux de détail et l’occlusion restent à qualifier. Les essais ne couvrent ni la conduite sur sable, ni les empreintes, ni le multijoueur, ni les autres ports.

La préversion contient les captures, la vidéo et les tableaux de mesures sous **Essai Histoire**. Empreinte SHA-256 du manifeste testé `87076C41ABAEC5D4828A93B49F62AD8873B6DA70CF7F4BB3ED40B3256D2D5813`.
