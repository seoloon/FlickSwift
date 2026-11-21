# Flick Swift — Passation de session

> Rédigé le 2026-11-15 à la fin du chantier 1, mis à jour le 2026-11-20 à la fin du chantier 2.
> À lire en entier avant de toucher au dépôt. Ce document dit où on en est,
> ce qui a été décidé, les règles à respecter et quoi faire ensuite.

## 1. Le projet en une minute

Réécriture **native Swift / SwiftUI** de Flick desktop, un client Jellyfin / Plex
multiserveur. Cibles : iOS, iPadOS, tvOS, macOS 26. Publication **App Store**.
L'auteur exige la **parité totale** avec le desktop : aucune fonctionnalité
perdue, y compris Flick Server (Watch Together / FlickSync, téléchargements
FlickDD), et un rendu cloné au millimètre.

| Quoi | Où |
|---|---|
| Dépôt Swift | `/Users/seoloon/Documents/FlickSwift` |
| Desktop = **spécification fonctionnelle** (lecture seule) | `/Users/seoloon/Documents/GitHub/Projets perso/flick_desktop` |
| Conception (autorité) | `docs/superpowers/specs/2026-11-14-flick-swift-design.md` |
| Plan du chantier 1 (fait) | `docs/superpowers/plans/2026-11-14-chantier-1-socle.md` |
| Plan du chantier 2 (relu par le contrôleur, en cours) | `docs/superpowers/plans/2026-11-15-chantier-2-lecteur.md` |
| Registre de parité | `docs/parity.md` (une ligne par élément du desktop, colonne Chantier 1-5, statut `todo` / `ported` / `adapted (raison)` / `dropped (raison)`) |
| Journal d'exécution du chantier 2 (décisions, avancement : **fait foi**) | `.superpowers/sdd/2026-11-15-chantier-2-lecteur/progress.md` (ignoré par git) |
| Captures finales du chantier 1 (4 plateformes × 5 écrans) | `.superpowers/screenshots/chantier-1/` (ignoré par git) |

L'auteur parle français. Les réponses se font en français, le code et les commits en anglais.

## 2. Décisions prises avec l'auteur (ne pas rediscuter)

- **Licence** MPL-2.0. Aucune dépendance GPL.
- **Lecteur** : MPVKit, variante **LGPL** uniquement (produit `MPVKit`, jamais `MPVKit-GPL`, pas de Samba) + AVPlayer. Le moteur de décision **choisit l'engin automatiquement** et l'explique. Réglage *Always mpv*. VLCKit écarté.
- **AirPlay natif** : passage à AVPlayer, avec un HLS demandé au serveur si le fichier n'est pas lisible tel quel. C'est le seul cas où le client fait transcoder le serveur.
- **Chromecast** abandonné. **Mise à jour intégrée** abandonnée (App Store).
- **Interface** :
  - macOS et iPad : clone du desktop (barre latérale en verre + Flick Frame) ;
  - iPhone : même design, barre d'onglets en bas ;
  - **tvOS : Flick Frame uniquement** (en attendant le chantier 4 : un `TabView` système provisoire).
- **Verre natif SwiftUI** (`glassEffect`), monochrome, la couleur vient des œuvres.
- Adaptation de fréquence et de HDR sur tvOS (`video.matchDisplay`) : réglage **optionnel, désactivé par défaut**.
- **Compte Apple Developer prêté** par un ami (équipe `G7UL7XV2ZF`, « maxime CHEMIN »). Bundle `com.seoloon.flick`.
  - Ne rien toucher dessus : ni certificat, ni identifiant, ni appareil. **Ne jamais signer ni enregistrer d'appareil** : toutes les compilations se font avec `CODE_SIGNING_ALLOWED=NO`.
  - L'auteur a le rôle Developer. Les certificats et la distribution passent par l'ami.
- **TestFlight** : à la fin du **chantier 2** (lecteur), pas avant.
  - Il faudra alors l'icône de l'app et un numéro de version.
  - L'ami devra créer la fiche App Store Connect et donner l'accès « Cloud Managed Distribution Certificate », ou faire l'envoi lui-même.
- L'auteur a autorisé le **mode autonome** pour enchaîner tous les chantiers (1 → 2 → 3 → 4 → 5) sans attendre sa validation à chaque tâche.

## 3. État du dépôt

- **Chantier 1 fusionné dans `main`** le 2026-11-15 (avance rapide jusqu'à `7d2d92a`, après relecture finale et une vague de corrections relue). La branche `chantier-1-socle` est supprimée.
- **Chantier 2 terminé** sur la branche `chantier-2-lecteur` (partie de `main` à `7d2d92a`, tête `d6a8944`) : 21 tâches du plan + la tâche 21a (touches multimédia, écran verrouillé, Centre de contrôle) ajoutée par le contrôleur, chacune relue ; relecture finale de toute la branche + une vague de corrections relue. **Pas encore fusionné dans `main`** : la fusion attend l'accord de l'auteur.
- **Aucun push** n'a été fait (le dépôt n'a pas de remote).
- `FlickSwift.xcodeproj/xcuserdata/.../xcschememanagement.plist` est modifié localement par l'auteur. On le laisse hors de tout commit.
- `.env.local`, ignoré par git, contient l'adresse, l'utilisateur et le mot de passe du **serveur Jellyfin de test** (Seoflix, Jellyfin 12.1). Ces valeurs ne doivent jamais être affichées ni commitées.

### Ce que le chantier 1 contient (19 tâches, toutes relues)

`Packages/FlickKit`, un module par crate desktop :

| Module | Contenu |
|---|---|
| `FlickCore` | Modèle complet, 138 codes d'erreur (dont FLK-NET-009, refus ATS, propre à Apple), `Settings` avec les défauts du desktop, protocole `MediaProvider`, `TextRules` |
| `FlickNet` | `HTTPClient` (politique réseau, `throws(FlickError)`), `Redact`, `URL.joining` |
| `FlickStorage` | `Store` JSON atomique (fichier corrompu mis de côté ; `UserDefaults` sur tvOS), caches dans Caches, `Secrets` sur le Trousseau avec repli trousseau historique sur macOS non signé, `MetadataCache` (GRDB), `ImageCache` (LRU) |
| `FlickProviders` | Jellyfin (Quick Connect compris) ; Plex (PIN, Plex Home, Watchlist, jeton seulement vers les serveurs possédés) |
| `FlickCatalog` | `Catalog` (fusion multiserveur, échéance par serveur, `Aggregated` + `issues`) et `ServerRegistry` |
| `FlickUI` | Design system, cadres desktop / iPhone / tvOS provisoire, fond ambiant, images et palette, Servers, Home, Libraries et grille, fiche, Search et genres, Settings (sections du socle) et licences |
| `FlickTestSupport` | `StubURLProtocol` routé par client, `FakeProvider` |

Tests : 338, tous verts (après la vague de corrections de la relecture finale). Les trois SDK compilent sans avertissement.

### Ce que le chantier 2 ajoute

- `FlickPlayback` (moteur de décision porté du desktop, choix d'engin D4, AirPlay D7), `FlickCapabilities`, lecture Jellyfin et Plex.
- `FlickPlayer` : engin mpv sur MPVKit (LGPL, rendu MoltenVK dans un `CAMetalLayer`, suit les changements de taille), engin AVPlayer, `PlayerSession` (réconciliation, rapports, bascules PiP / AirPlay / repli, propriétaire par jeton de lecture), TLS vérifié pour mpv (GnuTLS : magasin système sur macOS, `cacert.pem` Mozilla embarqué sur iOS / tvOS).
- `FlickUI` : écran du lecteur, menu et Playback Info, épisodes, Up Next, Skip, plein écran, PiP système et mini-lecteur macOS, AirPlay, Now Playing, réglages Playback / Audio / Video & HDR / Subtitles, polices et licences, Play / Resume branchés partout.
- Tests : 637 verts (`FLICK_MPV_TESTS=1`, tests live à part ; tests live Jellyfin verts le 2026-11-20, un seul tour en écriture). Les trois SDK compilent sans avertissement ; aucun fichier GPL ; aucun entitlement JIT.
- Audio sur Apple TV (tâche 21b) : aucune app tierce ne peut envoyer Dolby / DTS tels quels sur iOS / tvOS ; tout sort en PCM multicanal (sans perte pour TrueHD / DTS-HD MA, sans objets Atmos / DTS:X). Le PCM garde le nombre de canaux de la source, plafonné par la route (`DecisionEngine.pcmOutputChannels`) ; le macOS garde la règle du desktop. Réglages : groupe passthrough masqué sur iOS, note « Home cinema receiver » en lecture seule sur tvOS.
- Lancer l'app sans certificat : `scripts/run.sh [mac|iphone|ipad|tv]` (compile sans signature et lance ; Xcode Run exige un certificat de signature).
- Journal complet (toutes les décisions prises en autonomie, avec leur coût si elles sont fausses, et les points mineurs reportés) : `.superpowers/sdd/2026-11-15-chantier-2-lecteur/progress.md`, gardé jusqu'à la fusion. Liste de vérifications de l'auteur : `task-21-report.md` du même dossier, reprise au §5.

## 4. Règles apprises en cours de route (à suivre)

- **Le desktop prime sur tout nombre deviné**, y compris ceux des plans. Exemples déjà appliqués :
  - grille paginée par 120 ;
  - interrogation Quick Connect toutes les 3 s, PIN Plex toutes les 2,5 s ;
  - recherche : attente de 280 ms après la frappe, 2 lettres minimum ;
  - carrousel `pickFeatured` identique au desktop.
- **Écarts volontaires déjà tranchés** :
  - `Text` du plan renommé `TextRules` (collision avec SwiftUI) ;
  - un `Router` par fenêtre (`@State` dans `RootView`) ;
  - les pages de genre appartiennent à la section Search ;
  - Plex n'envoie plus le jeton du compte aux serveurs partagés (`adapted`) ;
  - `FlickDialog` : `transformPreference`, le premier dialogue présenté l'emporte ;
  - la section General est masquée jusqu'au chantier 4.
- **Réglages réseau appliqués à chaud**, 300 ms après le dernier changement (un curseur reconstruit les connexions une fois, pas à chaque cran ; l'enregistrement, lui, reste immédiat). Un réglage refusé revient à la politique réellement appliquée (*fail closed*).
- **Textes de l'interface : String Catalog de FlickUI, convention `L("…")`.**
  - Tout texte lisible écrit en dur dans `FlickUI` passe par `L("…")` (`Components/L10n.swift` = `String(localized:bundle: .module)`) : `Text(L("Try again"))`, `FlickButton(L("Add a server"))`, `app.show(L("…"))`, `.accessibilityLabel(L("…"))`. Un littéral passé tel quel à SwiftUI se résout contre le bundle de l'app, jamais contre le catalogue du paquet.
  - Les composants prennent des `String` ; les données des serveurs (titres, noms) s'affichent telles quelles, sans `L`. Les littéraux qui ne sont pas de la langue (`"·"`, `"★ 7.5"`) passent par `Text(verbatim:)`.
  - Une interpolation devient un argument de format (`L("Remove \(name)?")` = clé `Remove %@?`).
  - Le test `noBareLiteralReachesSwiftUI` échoue sur tout `Text("…")`, `Button("…")`, `Label("…")`, `.accessibilityLabel("…")`… hors aperçus et démos.
  - Le catalogue (`Sources/FlickUI/Resources/Localizable.xcstrings`) se met à jour en compilant dans Xcode ; en ligne de commande, après un `swift build` : `xcrun xcstringstool sync Packages/FlickKit/Sources/FlickUI/Resources/Localizable.xcstrings --stringsdata "$SCRATCH"/swiftpm/out/Intermediates.noindex/FlickKit.build/Debug/FlickUI-t.build/Objects-normal/arm64/*.stringsdata`. Anglais seulement pour l'instant.
  - Pas encore traduits : les messages de `FlickError` (levés hors de FlickUI) et les libellés de FlickCore (`LibraryKind`, `ProviderKind`).
  - Vérification Release (optimisation whole-module, que Debug ne voit pas) : `CONFIGURATION=Release scripts/build-all.sh`.
- **Stockage selon la plateforme** (`Paths.standard()`) :
  - macOS / iOS : documents (`settings.json`, `servers.json`, `identity.json`) dans Application Support ; **tvOS : dans `UserDefaults`**, derrière la même API `Store` (tvOS ne garantit aucun fichier persistant ; environ 500 Ko). Tout nouveau document (profils du chantier 3…) passe par `Store`, jamais par un fichier à côté.
  - Caches (`cache.sqlite`, artwork) : dossier Caches partout. Jamais de repli silencieux vers un dossier temporaire pour les documents.
  - L'identité d'installation est exclue des sauvegardes (macOS / iOS).
- **Drapeaux d'un titre** (`AppModel.overrides`) : un correctif partiel (`FlagOverride` : `played`, `positionMs` seulement quand `played` change, `favorite`) fusionné champ par champ sur les données fraîches, comme `lib/itemMenu.ts`. Après tout changement fait depuis l'app (bascule ; au chantier 2, rapport de lecture), `AppModel.commit` incrémente `homeGeneration`, qui fait partie de l'identifiant de tâche de Home (`homeKey`) : tout écran qui affiche ces drapeaux et reste vivant sous la fiche (Favoris au chantier 3) l'ajoute à son `.task(id:)`.
- **Démarrage** : Home, Libraries et Search ne chargent qu'une fois `AppModel.ready` (le premier `restore()` du registre fait), qui fait partie de leur identifiant de tâche.
- **Réseau** : ATS désactivé (`NSAllowsArbitraryLoads` seul, sans `NSAllowsLocalNetworking`, qui le neutraliserait). Les en-têtes et paramètres de jeton (`Authorization`, `X-Emby-*`, `X-Plex-Token`) ne suivent jamais une redirection vers une autre origine ; les images passent par `HTTPClient.data(for:limit:)` (32 Mio) et sont refusées au-delà de 50 Mpx.
- **Les lancements de démo n'écrivent jamais les vrais réglages.** En DEBUG, tout `-FlickDemo*` tourne sur un dossier temporaire avec des secrets en mémoire.
- **Drapeaux DEBUG** pour les captures sans serveur :
  - `-FlickDemo` (Home), `-FlickDemoDetail`, `-FlickDemoSeries`, `-FlickDemoLibraries`, `-FlickDemoMovies`, `-FlickDemoGrid`, `-FlickDemoScrolled`, `-FlickDemoServers`, `-FlickDemoComponents`, `-FlickDemoNoBlur`, `-FlickDemoSettings <section>`, ainsi que ceux de Search (voir `RootView.swift` et `AppModel.launch`) ;
  - sur macOS, `-FlickSnapshot <png>` (`screencapture` n'a pas l'autorisation ici). Lancer les captures une à la fois et attendre environ 25 s que la démo charge.
- **Compte Jellyfin de test : au plus UNE tentative de connexion réelle**, puis on s'arrête en cas d'échec. Débloqué par l'auteur ; `JellyfinLiveTests` 3/3 verts le 2026-11-15.
- **Disque limité** (environ 20 Gio libres le 2026-11-15).
  - Compiler uniquement avec `-derivedDataPath "<scratchpad>/dd"` (et `-clonedSourcePackagesDirPath "<scratchpad>/spm"` pour MPVKit), et `swift test --scratch-path "<scratchpad>/swiftpm"`.
  - Éteindre les simulateurs (`xcrun simctl shutdown all`) et vider ces dossiers en fin de travail.
  - Ne rien supprimer hors du scratchpad sans l'accord de l'auteur. Les caches de compilation du projet sont régénérables.
- Méthode : **superpowers:subagent-driven-development**. Une tâche = un implémenteur + un relecteur + des tours de correction. Le journal `progress.md` fait foi après une compaction. Les revues de sécurité automatiques ont trouvé de vrais problèmes (jetons, décompression d'images, TLS) : les traiter comme des constats Importants.

## 5. Ce que l'auteur doit faire (à lui rappeler)

Réglé le 2026-11-15 : place disque, compte Jellyfin débloqué, D11 et D12 acceptés tels que proposés par le plan, signature ad hoc locale autorisée pour la seule tâche 1 Step 6 (D19).

1. À la soumission App Store : justifier `NSAllowsArbitraryLoads` (serveurs multimédias fournis par l'utilisateur, souvent en HTTP sur le réseau local). Avant la soumission aussi : identifiant SPDX de uavs3d et textes de licence face aux versions exactes de MPVKit.
2. **Décider** (fin du chantier 2) :
   - fusionner `chantier-2-lecteur` dans `main` ;
   - autoriser ou non la signature ad hoc locale pour refaire la lecture sous bac à sable (R-T21-1) ;
   - autoriser ou non une lecture réelle sur Seoflix depuis l'app (R-T21-2 : saisie des identifiants dans l'app, points de reprise déplacés) ;
   - PiP automatique en quittant l'app : seulement si AVPlayer lit déjà (R-T17-1), ou AVPlayer par défaut sur iPhone pour les fichiers éligibles ;
   - une compilation FFmpeg sur mesure plus tard pour le nivellement du volume, le limiteur et le réencodage AC3 (R-T1-1) ;
   - ~~masquer ou non les réglages passthrough inertes sur iOS / tvOS~~ : réglé (tâche 21b, voir le chantier 2 ci-dessus).
3. Sur ses appareils (liste détaillée dans `task-21-report.md`) :
   - Apple TV : HDR10 / HLG / Dolby Vision, *Match frame rate and dynamic range*, focus et télécommande (un seul Play / Pause par appui), PiP tvOS ; sur un ampli, le récepteur affiche « Multi-channel PCM 7.1 » pour un MKV TrueHD 7.1 et du PCM 2.0 pour un fichier stéréo ;
   - iPhone / iPad : HDR / EDR, PiP système, AirPlay réel et HomePod, rotation, écran verrouillé et Centre de contrôle ;
   - Mac : HDR10 sur écran XDR, redimensionnement en direct, plein écran, mini-lecteur, AirPlay pendant une lecture mpv, touches multimédia, **HTTPS mpv dans l'app signée et sandboxée** (bloquant avant publication) ;
   - ampli : passthrough AC3 / E-AC3 / DTS / TrueHD, Atmos par AVPlayer, repli PCM ;
   - Seoflix dans l'app : MKV avec PGS / ASS, épisode avec Up Next et Skip Intro, changement de qualité, point de reprise mis à jour.
4. Peut supprimer `~/Library/Developer/Xcode/DerivedData/FlickKit-alugggzgjlttnlauejufttcjhvcv` (2 Go, créé par erreur pendant la vague finale).

## 6. Prochaines étapes, dans l'ordre

1. **Clôture du chantier 2** : fusion dans `main` après accord de l'auteur (§5.2), puis TestFlight (icône de l'app, numéro de version ; l'ami crée la fiche App Store Connect ou fait l'envoi, voir §2). Ensuite seulement, supprimer `.superpowers/sdd/2026-11-15-chantier-2-lecteur/`.
   - Reporté au chantier 3 : une copie lue entre le Start et la réponse au Stop compte comme fraîche (règle `lastPlayed >= since`) ; noter aussi ses limites au registre.
2. **Chantiers 3 à 5** : pas encore de plan. Pour chacun : relire la spec §7 et les lignes du registre de ce chantier, écrire le plan (`superpowers:writing-plans`), puis l'exécuter de la même façon.
   - 3 : profils et PIN, favoris et Watchlist, pages personnes TMDB, réglages TMDB.
   - 4 : Flick Frame, intro, focus, manettes, vraie interface tvOS.
   - 5 : Flick Server (FlickSync, FlickDD, hors ligne), Admin, Debug, préparation App Store.

## 7. Commandes utiles

```sh
cd /Users/seoloon/Documents/FlickSwift
swift test --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"   # sans .env.local : tests live ignorés
scripts/test.sh --filter JellyfinLiveTests                                      # live (charge .env.local) — UNE fois, compte débloqué
xcodebuild -project FlickSwift.xcodeproj -scheme FlickSwift \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath "$SCRATCH/dd" CODE_SIGNING_ALLOWED=NO build                  # idem tvOS ('Apple TV …'), macOS ('platform=macOS')
grep -E "\| 1 \|.*\| todo" docs/parity.md                                       # doit être vide (chantier 1)
```

Simulateurs installés (runtimes iOS 27 et tvOS 27) : « iPhone 17 », « iPad Pro 13-inch (M5) », et une Apple TV tvOS 27.
