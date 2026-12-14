# Exporter et jouer avec un mapping

**GTA6 Mapper 3.2.4 · VODKA d’origine · Mode Histoire**

## Sur le PC qui crée le mapping

1. Ouvre et enregistre ton projet dans le Mapper. Au besoin, vérifie le chemin du jeu dans **Outils → Paramètres… → Installation du jeu**.
2. Dans **Projet**, sélectionne **Exporter vers un dossier…** et choisis un dossier hors du jeu, par exemple `D:\Mappings`. Clique sur **Exporter**.
3. Clique sur **Ouvrir le dossier**. Le Mapper vient de créer `Mon mapping - Export`. Pour jouer sur ton PC, tu peux cliquer sur **Lancer avec VODKA** dans le Mapper. Pour l’envoyer à un ami, partage le dossier d’export entier.

![Dans le menu Projet, sélectionne Exporter vers un dossier…](images/guide-export-vodka/menu-export.png)
![Fenêtre de confirmation de l’export](images/guide-export-vodka/confirmation-export.png)

### Régler un prop personnalisé

1. Dans le catalogue, clique sur **Importer GLB…**, puis place le prop dans la scène.
2. Sélectionne ce placement. L’inspecteur affiche son échelle et ses dimensions. **Collision en jeu** est cochée par défaut. Décoche-la pour laisser traverser un élément décoratif.
3. Coche **Destructible en jeu** pour autoriser les dégâts. Quand la santé du prop tombe à zéro, le chargeur le retire avec sa collision jusqu’au redémarrage de la session. Enregistre le projet pour conserver les réglages.

L’export réutilise le même modèle pour tous les placements à la même taille. Cette version prend en charge trois variantes de modèle ou de taille avec une texture diffuse commune. Le chargeur recrée les placements et leurs réglages au retour dans le secteur. La distance d’affichage demandée est de 145 m. La visibilité réelle dépend du décor et de la distance.

### Le dossier à transmettre

- **Jouer avec ce mapping.bat** lance la carte. Garde tous les autres fichiers à côté, dont `Lancer le mapping.ps1`.
- `mapping.rmp` et `manifest.json` décrivent les placements et les fichiers à vérifier. Les `.rpfmod` et `props-albedo.png` accompagnent les façades ou les props GLB lorsqu’ils sont présents.

> **À envoyer** · Compresse `Mon mapping - Export` en ZIP. Si ton ami découvre le Mapper, envoie-lui aussi le dossier `Kit-Props-Custom-VODKA` complet, `bin/` compris. Garde ton projet `.json` pour les prochaines modifications.

<!-- pagebreak -->

## Sur un nouveau PC

### 1. Prépare les trois dossiers

- **VODKA** · Garde ton installation d’origine à son emplacement habituel. Utilise une version acceptée par le kit, par exemple la version officielle **0.7.0**. Teste le mode Histoire une fois, puis ferme le jeu. Repère le fichier `vodka.exe`.
- **Jeu** · Repère le dossier de ton jeu **Xbox Series 1.0.2.1** qui contient `game_scarlett_master.exe` et `levels.rpf`.
- **Kit** · Place le dossier `Kit-Props-Custom-VODKA` complet dans un dossier de ton choix, par exemple `D:\GTA6Mapper`. Vérifie que le kit contient son dossier `bin`. Si tu as téléchargé uniquement les sources du dépôt, demande le dossier `bin` du kit à la personne qui t’a donné le mapping. Le kit suffit pour jouer à un mapping déjà exporté. Pour les props configurables de la version 3.2.4, utilise le kit avec **MapLoader 7** dans le dossier **bin**.

### 2. Lance le mapping reçu

1. Décompresse `Mon mapping - Export` où tu veux, en dehors du dossier du jeu. Ouvre-le dans l’Explorateur, clique dans la barre d’adresse, tape `powershell` puis appuie sur **Entrée**.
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

> **Premier lancement** · Si le mapping comporte des props GLB ou des façades, prévois environ **75 Gio libres** sur le disque du kit. Le lanceur prépare une copie locale et vérifie les ressources. Pour des placements seuls, il utilise directement les archives du jeu.

Une fois VODKA ouvert, charge le **mode Histoire** et rejoins la zone du mapping. Pour revenir au jeu habituel, ferme cette session puis lance VODKA comme d’habitude.
