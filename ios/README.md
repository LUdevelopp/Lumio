# Lumio iOS — prototype VLC natif

Ce dossier est un projet source **non compilé et non signé**, distinct de la version web GitHub Pages. Il ne rend pas VLC disponible dans Safari.

L'application native charge le catalogue Lumio dans WKWebView. Lorsque l'utilisateur sélectionne un flux HTTP/HTTPS, le pont lumioPlayer ouvre un écran de lecture natif dans la même application, avec MobileVLCKit (VLC). Les adresses de flux ne sont ni journalisées ni envoyées à un service de conversion. Le pont est limité à la page Lumio et à sa frame principale. Utiliser uniquement des sources dont on possède les droits d'accès.

## Compiler sur macOS
Installer Xcode, XcodeGen et CocoaPods. Depuis ce dossier :
```sh
xcodegen generate
pod install
open Lumio.xcworkspace
```
Choisir un identifiant d'application unique et une équipe de signature dans Xcode, puis compiler et tester sur iPhone. Pour une diffusion TestFlight/App Store, un compte développeur Apple et une signature de distribution sont nécessaires.

Avant toute diffusion, vérifier la compatibilité des dépendances, les conditions de licence de MobileVLCKit et de libVLC, les règles de distribution Apple, les tests de flux et la confidentialité. Les playlists de Safari ne sont pas automatiquement transférées vers le stockage WKWebView de l'application native. Il faudra réimporter la playlist dans Lumio natif.

Ce prototype n'a pas été compilé sur macOS dans cette session. Il ne garantit pas la lecture d'un flux indisponible, protégé ou refusé par son fournisseur.
