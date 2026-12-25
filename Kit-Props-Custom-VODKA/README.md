# Kit props personnalisés pour VODKA

Tu as reçu un dossier `Mon mapping - Export` ? Suis le [guide du nouveau PC](../docs/26_GUIDE_EXPORT_VODKA.md#sur-un-nouveau-pc). Les commandes Kenney ci-dessous servent à essayer les modèles d’exemple.

Ce kit prépare la **caisse Kenney** seule ou avec le **seau** et le **panneau directionnel** en mode Histoire. Il accepte les copies d’origine de VODKA identifiées par leur empreinte dans `Commun.ps1` et les fichiers Xbox Series **1.0.2.1** déjà installés. Il génère la géométrie, les trois niveaux de détail, la texture et la collision à partir des fichiers présents sur le PC. Le port installé et les fichiers d’origine sont ouverts en lecture. [Kenney Survival Kit, CC0](https://kenney.nl/assets/survival-kit).

## VODKA 0.9.1

Pour les props en streaming sur Xbox 1.0.2.1, suis le [guide 0.9.1](../docs/28_VODKA_091.md). Les commandes historiques ci-dessous concernent les anciens profils.

## Prérequis

- Windows x64 et Node.js accessible avec `node --version`. [Télécharger Node.js](https://nodejs.org/download/).
- Un VODKA d’origine qui a déjà lancé le mode Histoire sur ce PC. Le kit vérifie l’empreinte de l’exécutable et le profil de ressources exporté. Les props en streaming sont qualifiés avec [VODKA 0.5.5](https://github.com/skuza-oss/vodka/releases/tag/v0.5.5) et [VODKA 0.7.6](https://github.com/skuza-oss/vodka/releases/tag/v0.7.6). Les façades en streaming utilisent la 0.5.5. Les anciens exports RPF utilisent la 0.5.5 ou la [0.7.0](https://github.com/skuza-oss/vodka/releases/tag/v0.7.0).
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

Pour un export à plusieurs textures, utilise le kit complet avec `MapLoader-v3.asi` et `facade-native.exe` compatibles avec le format 3. Le réglage de collision et la destructibilité suivent chaque placement lors du rechargement du secteur. Les anciens exports configurables restent jouables avec `MapLoader.asi`.

Le raccourci **Jouer avec ce mapping.bat** se trouve dans le dossier exporté. Il appelle les scripts du kit et demande le chemin de ton `vodka.exe` si tu ne l’as pas donné. Garde l’ensemble des fichiers du mapping dans le même dossier. [Commande et exemples de chemins](../docs/26_GUIDE_EXPORT_VODKA.md#sur-un-nouveau-pc)

## Paquets de ressources streamées

Un export de props personnalisés sans modification de façade produit un `mapping.rmp`, un `manifest.json` et un dossier `stream/`. La texture est incluse dans le `.zdr` du modèle. Plusieurs exemplaires de même modèle et de même taille partagent ce fichier. Les `.ztyp` associent ces modèles aux registres vérifiés du jeu.

Garde le dossier `stream/` avec le manifeste et les placements. Ouvre **Jouer avec ce mapping.bat** depuis le dossier exporté. Ce mode utilise le kit de streaming fourni séparément et la version de VODKA vérifiée pour Xbox Series 1.0.2.1. Le lanceur réutilise le répertoire du port sélectionné pour ses fichiers d'origine et ouvre le jeu depuis un bac identifié par la révision du mapping. Une copie de l'exécutable, vérifiée par empreinte, permet d'isoler le chargement du mapping. Pour revenir à un jeu sans ce mapping, ferme le bac et démarre ton VODKA installé.

Les modules vérifiés du kit sont `vise_core.dll`, `vise-vfs.asi`, `mapper-vise-bootstrap.dll`, `ViceHook.dll` et `MapLoader.asi`. Le kit fournit aussi les deux profils VISE et le validateur `facade-native.exe` dans `Kit-Props-Custom-VODKA/bin/stream/`. Le contenu du dossier de mapping se limite aux données et à son script de lancement. Les configurations du bac gardent la redirection des archives RPF désactivée. VISE est épinglé à la version 0.6.0, commit `e3be05ee3bf494edc08623b4a35f9392225013b2`. [Licence VISE](licences/VISE-MIT.txt)

L’option `-VerificationSeule` contrôle le paquet, la build et l’exécutable sans démarrer VODKA. Lors du premier lancement en streaming, le kit peut copier la progression du profil configuré pour le même jeu vers le bac. Si le bac contient déjà une progression, le lanceur utilise celle du bac. Le kit vérifie les empreintes des fichiers copiés. Un bac existant garde le chargeur vérifié lors de sa création. Le kit fournit le chargeur actuel lors de la préparation d’un nouveau bac.
