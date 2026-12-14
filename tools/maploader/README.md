# Compiler MapLoader 7

Ouvre **Developer Command Prompt for VS 2022** en x64 et lance ces commandes depuis la racine du dépôt. Remplace le chemin du SDK Windows x64 de ViceHook 0.6 par le tien.

~~~bat
set "VICEHOOK_SDK=C:\Outils\ViceHook\SDK"
if not exist "build\maploader" mkdir "build\maploader"
cl /nologo /std:c++20 /EHsc /O2 /MT /LD /I"%VICEHOOK_SDK%\inc" /Fo"build\maploader\MapLoader.obj" "tools\maploader\MapLoader.cpp" /link /OUT:"build\maploader\MapLoader.asi" "%VICEHOOK_SDK%\lib\ViceHook.lib"
cl /nologo /std:c++20 /EHsc /O2 /MT /Fo"build\maploader\MapRuntimeTests.obj" /Fe"build\maploader\MapRuntimeTests.exe" "tools\maploader\MapRuntimeTests.cpp"
build\maploader\MapRuntimeTests.exe
~~~

Place le fichier ASI compilé dans **Kit-Props-Custom-VODKA/bin**. Si tu utilises aussi le lancement local historique, mets le même fichier dans **mods**. MapLoader lit les anciens paquets et le format version 2. Le kit vérifie les empreintes des fichiers du bac à chaque lancement.