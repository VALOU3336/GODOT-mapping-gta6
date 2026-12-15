# Compiler MapLoader

Ouvre **Developer Command Prompt for VS 2022** en x64 et lance ces commandes depuis la racine du dépôt. Remplace le chemin du SDK Windows x64 de ViceHook 0.6 par le tien.

~~~bat
set "VICEHOOK_SDK=C:\Outils\ViceHook\SDK"
if not exist "build\maploader" mkdir "build\maploader"
cl /nologo /std:c++20 /EHsc /O2 /MT /LD /I"%VICEHOOK_SDK%\inc" /Fo"build\maploader\MapLoader.obj" "tools\maploader\MapLoader.cpp" /link /OUT:"build\maploader\MapLoader-v3.asi" "%VICEHOOK_SDK%\lib\ViceHook.lib"
cl /nologo /std:c++20 /EHsc /O2 /MT /Fo"build\maploader\MapRuntimeTests.obj" /Fe"build\maploader\MapRuntimeTests.exe" "tools\maploader\MapRuntimeTests.cpp"
build\maploader\MapRuntimeTests.exe
~~~

Le kit trouve `MapLoader-v3.asi` dans `build/maploader` côté développement ou dans `Kit-Props-Custom-VODKA/bin` pour une installation distribuée. MapLoader lit les versions 1 à 3. À partir du format 3, chaque prop personnalisé est placé à son pivot exact. Le kit vérifie les empreintes des fichiers du bac à chaque lancement.

Le chargeur traite jusqu’à quatre créations ou suppressions de props personnalisés par cycle. Il crée en priorité les props proches prêts à charger, puis utilise les opérations restantes pour libérer les props du secteur quitté. Un prop solide attend que la collision du secteur soit chargée. Les remplacements d’objets d’origine restent contrôlés un par un pour conserver l’objet du jeu lorsque la création échoue.

À la limite de 256 créations actives, un prop personnalisé prêt à apparaître peut reprendre la place d’un autre prop personnalisé situé au moins dix mètres plus loin du joueur. Cela permet de charger les props proches quand le joueur se déplace entre deux zones denses. Les placements restent dans le fichier de mapping et sont rechargés quand le joueur revient à leur portée. Lors d’une révision du mapping, un objet qui attend son retrait continue à compter dans la limite.
