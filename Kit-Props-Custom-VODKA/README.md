# Kit props personnalisés pour VODKA

Ce kit prépare la **caisse Kenney** seule ou avec le **seau** et le **panneau directionnel** en mode Histoire. Il fonctionne avec le `vodka.exe` publié par le projet VODKA en **v0.7.0** et avec les fichiers Xbox Series **1.0.2.1** déjà installés. Il génère la géométrie, les trois niveaux de détail, la texture et la collision à partir des fichiers présents sur le PC. Le port installé et les fichiers d’origine sont ouverts en lecture. [VODKA v0.7.0](https://github.com/skuza-oss/vodka/releases/tag/v0.7.0) · [Kenney Survival Kit, CC0](https://kenney.nl/assets/survival-kit).

## Prérequis

- Windows x64 et Node.js accessible avec `node --version`. [Télécharger Node.js](https://nodejs.org/download/).
- Un VODKA 0.7.0 qui a déjà lancé le jeu sur ce PC. Garde son installation complète. Le kit vérifie le SHA-256 de son exécutable.
- Environ **75 Gio libres** dans un dossier de préparation séparé du jeu et de VODKA. Windows doit autoriser la création de liens symboliques. En cas de refus, utilise le mode développeur de Windows ou un terminal autorisé, puis relance avec un nouveau dossier de sortie. [Liens symboliques sous Windows](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-createsymboliclinkw).
- L’archive à transmettre inclut les outils dans `bin/`. Pour la version source de GitHub, récupère ce dossier depuis le kit partagé par le mainteneur. Il doit contenir `facade-native.exe`, `openrage-cli-facade.exe`, `MapLoader.asi` et `ViceHook.dll`. [ViceHook 0.6.0](https://github.com/0x000NULL/vicehook/releases/tag/v0.6.0).

## Préparer puis lancer

Ouvre PowerShell dans le dossier du kit. Remplace les trois chemins par ceux de ton PC. Choisis pour `$essai` un dossier encore inexistant dont le dossier parent existe.

```powershell
$jeu = 'E:\Jeux\GTA6.Xbox.v1.0.2.1'
$vodka = 'D:\VODKA\vodka.exe'
$essai = 'E:\Jeux\Essai-Kenney'

powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Preparer.ps1 `
  -DossierJeu $jeu -Vodka $vodka -DossierEssai $essai -Taille 200

powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Lancer.ps1 -DossierEssai $essai
```

À 200 %, la caisse de 25 cm mesure 50 cm. Le premier lancement utilise un nouveau profil d’essai. Pour copier une sauvegarde existante, ajoute une seule fois `-ProfilSource 'C:\chemin\vers\le\profil\VODKA'` à `Lancer.ps1`. Le script copie le sous-dossier `7952987A/saves` dans le profil d’essai.

Pour voir les trois modèles côte à côte, utilise un nouveau `$essai` et remplace `-Taille 200` par `-Galerie`. Les modèles gardent les dimensions du pack Kenney dans ce mode.

Charge le **mode Histoire**. La caisse est placée sur un trottoir à `X −1127,40 / Y −1730,56 / Z 3,129`. Si tu es ailleurs, garde la partie ouverte et exécute la commande suivante. Elle déplace le personnage près de la caisse dans la session d’essai.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Aller-au-prop.ps1 -DossierEssai $essai
```

Vérifie le ruban et les faces du carton, éloigne-toi pour vérifier la silhouette, puis avance contre la caisse pour vérifier la collision. **F7** désactive ou réactive le placement. Le journal de placement est dans `modules/CustomMap/MapLoader.log` sous `$essai`. [Chargement des dossiers de mods dans VODKA](https://github.com/skuza-oss/vodka/blob/v0.7.0/apps/larp/src/mods.rs).

## Utiliser le réglage de GTA6 Mapper

Tu peux ouvrir `kenney-200-mapper.json` dans le Mapper, choisir une autre taille ou déplacer la caisse et enregistrer le projet. Fournis ensuite ce projet à `Preparer.ps1` avec `-Projet 'C:\chemin\projet.json'` à la place de `-Taille 200`. Pour cet essai, le projet doit avoir une seule caisse Kenney active. Avec `Preparer.ps1`, `-VerificationSeule` génère le paquet et contrôle le placement sans préparer la copie de 71 Gio de `levels.rpf`. Avec `Lancer.ps1`, cette option contrôle un bac déjà préparé sans démarrer VODKA. Si tu possèdes déjà une copie préparée pour le même paquet, `-ArchivePreparee 'E:\essai\resources\levels.rpf'` la vérifie et la réutilise en lecture.

Le kit charge un seul modèle de jeu déjà enregistré. La galerie réunit les trois accessoires dans cette ressource. La collision de la caisse correspond à une boîte, le seau utilise un cylindre pour son corps et le panneau utilise des boîtes pour le poteau et les flèches.

Pour revenir à ta partie habituelle, ferme cette session puis ouvre le lanceur VODKA normal. Le dossier d’essai contient la copie de l’archive, le magasin de textures généré, les modules et le profil d’essai. Garde-le pour rejouer ou supprime-le une fois la partie fermée après avoir récupéré les sauvegardes d’essai qui t’intéressent.

## Lancer un mapping exporté

Depuis un dossier exporté, utilise **Jouer avec ce mapping.bat**. Si tu as déplacé le dossier ou si VODKA est installé ailleurs, ouvre PowerShell dans le dossier du mapping et indique les trois chemins de ton PC.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '.\Lancer le mapping.ps1' `
  -DossierMapper 'D:\GTA6Mapper' -DossierJeu 'E:\Jeux\GTA6.Xbox.v1.0.2.1' `
  -Vodka 'D:\VODKA\vodka.exe'
```

Le dossier GTA6 Mapper doit contenir le kit VODKA. Le lanceur vérifie les empreintes des ressources et prépare une copie locale pour le mode Histoire. Les placements du jeu et les props personnalisés sont activés ensemble. Node.js est utilisé pour les essais Kenney préparés à partir des sources, tandis que le mapping exporté contient déjà ses ressources.
