# Biathlon Live

App iOS gratuite de suivi du biathlon, Coupe du monde et IBU Cup (avec les championnats d'Europe ouverts) : course en direct, calendrier, résultats, classements et favoris. L'accueil, le calendrier et les classements ont un onglet par circuit ; le widget « Prochaine course » et Siri suivent la Coupe du monde, ou l'IBU Cup si on la choisit ; les alertes et les rappels portent sur les circuits choisis dans les réglages, et les Live Activities sur les courses des deux circuits.

## Lancer le projet

```sh
BIATHLON_SERVER_URL=https://<worker>.<sous-domaine>.workers.dev ci_scripts/ci_post_clone.sh
open Biathlon.xcodeproj
```

Le dépôt est public et ne nomme pas l'adresse du Worker Cloudflare : le script l'écrit dans `Configs/Server.xcconfig`, que git ignore et que `Configs/Project.xcconfig` inclut. Sans elle, les alertes push restent coupées et l'app ne lit aucune donnée de l'IBU, qu'elle ne lit que dans l'archive du serveur (en Debug, `--sample-data` la fait tourner sur des données fictives). Les tests de l'app vérifient qu'elle est lue (`BundleURLsTests`) : n'importe quelle adresse en `https` leur convient, la CI prend `https://example.invalid`.

Le projet Xcode est versionné et utilise des dossiers synchronisés : tout fichier ajouté sous `App/` fait partie de l'app, sous `Widgets/` de l'extension des widgets et des Live Activities, sous `Shared/` des deux, sous `BiathlonTests/` des tests de l'app et sous `BiathlonUITests/` de ses tests d'interface, sans modifier `Biathlon.xcodeproj/project.xcproj` (format JSON5 d'Xcode 27.2, lisible avec [xcode-project-format](https://github.com/apple/xcode-project-format)). Les réglages de compilation sont dans `Configs/Project.xcconfig` (communs), `Configs/Biathlon.xcconfig` (cible de l'app) et `Configs/BiathlonWidgets.xcconfig` (extension), `Configs/BiathlonTests.xcconfig` (tests de l'app), `Configs/BiathlonUITests.xcconfig` (tests d'interface), avec `Configs/Info.plist`, `Configs/BiathlonWidgets-Info.plist` et `Configs/Biathlon.entitlements`. Modifier ces fichiers plutôt que les réglages dans l'éditeur de projet d'Xcode.

Tests de `BiathlonKit` (sans Xcode) :

```sh
cd Packages/BiathlonKit && swift test
```

Sans Swift sur la machine, les mêmes tests tournent dans un conteneur, avec Docker seul :

```sh
scripts/swift.sh
```

Le script lance `swift` dans l'image de la CI, depuis la racine du dépôt et sous l'utilisateur de la machine. La CI passe par lui, et d'autres arguments se passent tels quels, par exemple `scripts/swift.sh format lint --strict --recursive App`.

Tests de l'app (cible `BiathlonTests`, Swift Testing, hébergée par l'app) et de `BiathlonKit` sur le simulateur : Product > Test (⌘U) dans Xcode, ou `xcodebuild test -scheme Biathlon -destination 'platform=iOS Simulator,name=<iPhone>'`. Le transport HTTP, App Attest et le centre de notifications y sont remplacés par des doublures : tout se teste sans serveur ni course.

Tests d'interface (cible `BiathlonUITests`, XCTest) dans le même schéma : ils parcourent les listes de l'app et vérifient que VoiceOver lit chaque ligne d'un seul tenant, avec l'audit d'accessibilité de Xcode (`performAccessibilityAudit`). Ils lancent l'app avec `--sample-data` : en Debug, elle lit alors une Coupe du monde et une IBU Cup fictives placées autour de la date du jour (`IBUClient.sample`, dans BiathlonKit), sans serveur ni réseau. Avec `--sample-live` en plus, l'une de ses courses est en cours et se court seconde par seconde, tir par tir (`LiveRaceSource.sample`), pour voir l'écran du direct n'importe quel jour. Avec `--sample-speed 10`, elle se court dix fois plus vite, horloge comprise : on la voit jusqu'à l'arrivée en une minute ou quelques-unes, pour une démonstration ou une vidéo. Avec `--sample-format mass-start` ou `--sample-format pursuit`, elle se court au coude à coude, en mass start ou en poursuite : des pelotons que chaque tir redistribue, un abandon et, en poursuite, un athlète doublé. Les courses finies de l'exemple, de cette saison et de la précédente, se rejouent aussi sans serveur (`StoredRaceSource.sample`), sur le relief fictif de leur site (`CourseRelief.sample`). Aucune course n'est nécessaire, et les données de l'IBU ne sont pas recopiées dans le dépôt.

Le schéma `Biathlon` a trois plans de test, dans `Configs/`. `Biathlon.xctestplan`, son plan par défaut, celui de ⌘U, lance les trois cibles de tests. La CI laisse de côté les tests de `BiathlonKit`, que son job Linux lance déjà : `CI-Smoke.xctestplan` lance les tests de l'app et cinq tests d'interface, un par partie de l'app, et `CI-UI.xctestplan` tous les tests d'interface. Un plan se choisit avec `-testPlan`, par exemple `xcodebuild test -scheme Biathlon -testPlan CI-Smoke -destination 'platform=iOS Simulator,name=<iPhone>'`. La CI lance les deux plans sur un iPhone 18 Pro, l'écran pour lequel les tests d'interface sont écrits. L'iPhone Duo, par exemple, montre moins de lignes à la fois et range ses boutons de retour et de fermeture et ses onglets dans une colonne à côté de l'écran, hors des barres où les tests les cherchent. Sur ce simulateur tout juste démarré, la CI arrête `dasd` : il y lancerait en plein test les tâches de fond retenues depuis le démarrage, qui occupent le runner plusieurs minutes.

Mise en forme du code Swift (`swift format`, inclus dans la toolchain Swift 6 ; règles dans `.swift-format`) :

```sh
swift format --in-place --recursive App Shared Widgets BiathlonTests BiathlonUITests Packages/BiathlonKit/Package.swift Packages/BiathlonKit/Sources Packages/BiathlonKit/Tests
```

## Xcode Cloud

Une fois le dépôt cloné, Xcode Cloud lance `ci_scripts/ci_post_clone.sh`, qui écrit l'adresse du Worker dans `Configs/Server.xcconfig` à partir de la variable `BIATHLON_SERVER_URL`, définie dans la section Environment du workflow (cochée Secret). Sans cette variable, la build échoue plutôt que de partir sans serveur. Xcode Cloud numérote lui-même les builds à partir de 1 : n'envoyer les builds TestFlight que par Xcode Cloud, sinon les numéros se chevauchent.

## Environnement Claude Code cloud

Le conteneur cloud est sous Linux : il compile et teste `BiathlonKit`, mais pas l'app SwiftUI, qui demande macOS et Xcode. L'app est compilée et testée par la CI GitHub Actions sur un runner macOS.

Pour avoir Swift dans le conteneur, coller `scripts/cloud-setup.sh` dans le « Setup script » de l'environnement cloud (il a besoin de `download.swift.org` et `keyserver.ubuntu.com` en HTTPS).

## Règles de fusion

La branche `main` est protégée par le ruleset `.github/rulesets/main.json` (à importer dans Settings > Rules > Rulesets) : pas de push direct ni de force-push, pas de suppression, et une PR ne fusionne que si :

- toutes les conversations sont résolues ;
- la CI est verte (`BiathlonKit (Linux)`, `App (iOS Simulator)`, `Server (Cloudflare Worker)`, `Swift format`). Sur une PR, elle ne lance un job que si la PR touche un fichier qu'il lit (`scripts/ci-jobs.sh`) : un job écarté est rapporté « skipped », ce que le ruleset accepte comme un succès. Sur `main`, la même règle compare chaque fusion au commit précédent de `main` : un job écarté a déjà tourné sur les mêmes fichiers au commit précédent ;
- le statut `Codex approval` est vert. Il est publié par `.github/workflows/codex-gate.yml` quand le dernier verdict de Codex sur le dernier commit est sans remarque (👍 sur la description de la PR, ou commentaire « Didn't find any major issues » qui cite ce commit), et que chaque fil ouvert par Codex a reçu au moins une réponse.

`App (iOS Simulator)` ne lance que cinq tests d'interface, en un quart d'heure environ. La suite d'interface entière tourne ensuite sur la build de `App (iOS Simulator)`, en trois jobs côte à côte, chacun sur son simulateur : `App UI tests (live race)` lance les tests de l'écran du direct et du rejeu, `App UI tests (live athletes)` ceux de la feuille, du suivi et des temps forts des athlètes du direct, `App UI tests (other screens)` tous les autres, dont ceux de la feuille d'un athlète pendant un rejeu. Leurs résultats arrivent moins d'une heure après le push, et aucune règle ne les attend. Ils tournent quand `App (iOS Simulator)` tourne, sur une PR comme sur `main`, et aussi chaque nuit sur `main` et à la demande, depuis Actions > CI > Run workflow.

## Structure

- `Packages/BiathlonKit` : modèles, client des données de l'IBU lues dans l'archive du serveur (`IBUClient`, mêmes chemins que l'API biathlonresults.com) et client du serveur (`ServerClient`). Ce client suit le direct d'une course par WebSocket (`LiveRaceSource`), lit le relief des boucles (`CourseSource`) et la course que le serveur a gardée (`StoredRaceSource`). Le paquet tient aussi la logique de l'écran du direct : l'ordre de course (`LiveRaceOrder`), le classement au point tenu (`HeldPointStandings`), l'estimation de la piste (`TrackEstimator`) et le rejeu (`RaceReplay`). Tout est testé avec Swift Testing.
- `BiathlonTests` : les tests de l'app (App Attest, Live Activities des favoris, préférences, rappels, écran du direct, piste et rejeu).
- `BiathlonUITests` : les tests d'interface (lecture des listes par VoiceOver, audit d'accessibilité).
- `App` : l'app SwiftUI (iOS 27, Swift 6, isolation `MainActor` par défaut, Observation, SwiftData pour les favoris).
- `Widgets` : l'extension WidgetKit : le widget « Prochaine course » (écran d'accueil et écran verrouillé, son circuit au choix dans ses réglages) et la Live Activity d'une course sur l'écran verrouillé et dans la Dynamic Island.
- `Shared` : le code et le String Catalog communs à l'app et à l'extension.
- `server` : Cloudflare Worker qui envoie les alertes d'annulation et de départ décalé. Il suit chaque course en cours dans le flux direct de l'IBU, l'envoie à l'app par WebSocket et la conserve après l'arrivée, pour que l'app la rejoue. Il sert le relief des boucles de chaque site et met à jour les Live Activities des courses par des canaux de diffusion APNs. Il garde enfin toutes les données de l'IBU dans une archive que l'app lit à la place de l'IBU : seul le serveur interroge l'IBU, à son rythme (voir `server/README.md`).

## Données

Données issues de l'IBU Datacenter (biathlonresults.com). L'API n'est pas documentée officiellement ; voir `docs/etape1-faisabilite.md`. Le flux direct de live.biathlonresults.com ne l'est pas non plus : le serveur le lit comme les scripts de ce site (`server/src/ibuFeed.ts`).

Recherche d'athlète : l'app télécharge l'index des athlètes que l'archive du serveur garde (`GET /v1/athletes`), le conserve sur l'iPhone pour le lancement suivant et le cherche sur place à chaque lettre tapée (`AthleteIndex`, dans BiathlonKit), avec les réglages par défaut de [Typesense](https://typesense.org/docs/29.0/api/search.html) : dernier mot en préfixe, jusqu'à deux fautes de frappe quand rien ne correspond sans, accents ignorés, mots dans n'importe quel ordre. La recherche ne passe jamais par l'IBU.

Presse : chaque appareil interroge la recherche de Google News (`news.google.com/rss/search`, sans clé) dans l'édition de la langue du lecteur, le français ou l'allemand, sinon l'anglais (`NewsClient`, dans BiathlonKit). Le globe des pages de presse choisit une autre langue, ou les trois à la fois, pour toutes les pages de presse et l'accueil, sans changer la langue de l'app. L'accueil montre les derniers titres sur le biathlon et mène à la page Presse ; l'écran d'un athlète cherche son nom, celui d'une équipe le pays et ses athlètes classés, celui d'une étape le lieu autour de ses dates. L'app n'affiche que le titre, le média et la date, et ouvre l'article par le lien de Google News, qui mène au site du média. L'icône du média vient du service d'icônes de Google (`www.google.com/s2/favicons`), à partir du site que le flux donne pour chaque média. Un navigateur qui n'a jamais répondu au bandeau de cookies de Google l'affiche une fois avant le premier article.

## Course en direct

L'écran d'une course en direct lit la course que le serveur envoie par WebSocket (`LiveRaceSource`). Dès qu'elle en dit plus que les résultats, il montre la piste, puis le classement. Le classement prend la forme que donne le format de la course, tiré du calendrier (`RaceFormat`). Un relais, ou une course dont le format ne se déduit pas, garde le classement à un point choisi dans un menu, sans piste.

Départ par intervalles : un sprint ou une individuelle montre le classement au point que le lecteur tient (`HeldPointStandings`). La course ne change jamais ce point, seul le lecteur le change. Une barre en verre sous la liste porte le menu des points. Dès qu'un point plus loin a des temps, elle porte aussi un bouton qui le propose, « Tir 2 · 12 temps ». Sinon, elle affiche « À jour ».

Tête-à-tête : une poursuite ou une mass start se lit dans l'ordre de course (`LiveRaceOrder`). Le plus avancé passe d'abord, puis le rang au dernier point passé, comme l'IBU classe une course arrêtée en route. Les rangs se suivent sans trou.

Classement : ses lignes glissent d'un seul ressort jusqu'à leur nouvelle place, et chacune garde un moment un repère ▲▼ des places gagnées ou perdues (`StandingsBoard`). Avec Réduire les animations, elles passent en fondu. Un athlète hors course se replie sur place, puis rejoint dix secondes plus tard la carte « Hors course », sous le classement. Un athlète doublé garde sa place.

Pas de tir : il s'ouvre à la demande. L'en-tête du classement porte un bouton qui dit combien d'athlètes tirent, « 3 au tir » ou « Personne au tir ». Un toucher ouvre le pas de tir au-dessus du classement, un autre le referme. Fermé, il ne prend aucune place, et le classement ne bouge pas quand des athlètes arrivent au tir ou en repartent.

Favori : le mieux placé des athlètes suivis reste en vue. Quand sa ligne quitte l'écran, une petite barre en verre se pose au bord par lequel elle est sortie. Elle montre son rang, son nom, où il en est, et ses cibles pendant qu'il tire. Un toucher sur la ligne ouvre sa feuille, un toucher sur sa flèche ramène sa ligne au milieu de la liste. En départ par intervalles, cette ligne rejoint le verre de la barre du point tenu.

Feuille d'un athlète : toucher un athlète, favori ou non, ouvre sa feuille sur la course (`AthleteRaceSheet`). On le touche au classement, dans l'ordre de course, au pas de tir, dans la barre du favori ou sur la piste. À mi-hauteur, la course reste visible derrière. La feuille donne son rang, sa nation, son dossard et où il en est, « Tir 2 · Couloir 4 ». Puis viennent ses passages, chacun avec le temps, le rang, l'écart et les places gagnées ou perdues depuis le précédent. Puis ses tirs, avec les cibles, le couloir, le temps au pas de tir et les fautes. Elle lit la course de l'écran, en direct comme au rejeu, et n'ouvre aucune connexion. Son bouton « Voir la fiche » la ferme et ouvre la fiche de l'athlète. VoiceOver lit chaque ligne d'un seul tenant, et ses actions ouvrent la feuille ou la fiche.

Sous-titre : celui de la barre de navigation dit quand la course a changé pour la dernière fois, « Mis à jour à 13:42 ». Quand une mise à jour déplace plus de lignes que l'œil n'en suit, le classement passe en fondu à son nouvel ordre. Le sous-titre dit alors pendant une minute ce qui a bougé, l'athlète en premier : « MARTEL H. ▼7 · Tir 1 » au coude à coude, « STRAND O. en tête · 10 km +1 » sur un point tenu.

Piste : au-dessus du classement, elle montre où chacun est (`TrackEstimator`). Repliée, tout le parcours tient sur une ligne, et chaque pas de tir porte le nombre de ses tireurs. Son bouton « Déplier » l'étale sur une ligne par tour, avec le pas de tir, l'anneau de pénalité, l'arrivée et une légende. Un point plein est chronométré, ou tenu là où la course le dit. Un point pâle est estimé entre deux points de chronométrage. Un peloton trop serré devient une pastille numérotée. Seuls le leader, le favori le plus avancé et l'athlète touché sont nommés. Toucher un point nomme l'athlète et dit où il en est, avec la marge de l'estimation, par exemple « à 60 m près ». La marge est dite, jamais dessinée. Un bouton à côté du nom ouvre sa feuille.

Relief : l'écran charge le relief du site depuis le serveur (`CourseSource`). Seule une boucle vérifiée, de la longueur du tour, place les points. Ils suivent alors les montées et les descentes de la piste, et la marge se resserre. La piste dépliée le dit, et cite les sources du relief comme leurs licences le demandent. Sans boucle vérifiée, la piste est lue comme plate, avec une marge plus large.

Rejeu : une course finie que le serveur a gardée se rejoue (`RaceReplay`). Le bouton « Revoir la course » apparaît alors dans la barre de son écran. Le rejeu reprend l'écran du direct, piste comprise, à l'heure d'un lecteur posé sous la liste. Le lecteur a ses chapitres, « Départ », un par tir, puis « Arrivée ». Chacun est un bouton posé sur une ligne qui se remplit pendant la lecture, et qu'un doigt parcourt pour chercher. Le lecteur lit, met en pause, passe d'un chapitre à l'autre, et va à ×1, ×2, ×5 ou ×10. En départ par intervalles, le point tenu devient sa première ligne. Les résultats donnent le dernier mot sur le statut, le rang et l'écart de chacun. Une course que le serveur n'a pas gardée n'a pas de rejeu.
