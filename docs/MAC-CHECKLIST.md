# Retour sur le Mac : guide pour Claude

## A. Passage PC du 2026-11-28 au soir (finitions avant sortie) — À FAIRE EN PREMIER

> **Fait le 2026-11-28 au soir sur le Mac** (détail : `HANDOFF.md` §0.0, « Sur le Mac ») :
> A1 entier (le paquet et les trois SDK ont compilé **du premier coup**, 1 112 tests verts, Debug et Release sans avertissement nouveau, catalogue de textes complété à la main : `xcstringstool sync` depuis une compilation macOS **supprime** les textes propres à iOS / tvOS, ne garder que les ajouts) ;
> A2 entier (23 tests d'interface tvOS verts) ; A3 en partie (voir HANDOFF) ; version passée à **0.1.0 (5)** à la demande de l'auteur.
> TestFlight 0.1.0 (5) envoyé avec le feu vert de l'auteur, tag `v0.1.0` posé. Reste : A3 #4 à #10 interactifs, confiés à l'auteur sur ses appareils (`HANDOFF.md` §0.00). **Partie A terminée** : le prochain retour du PC écrira sa propre partie en tête de ce fichier.

> Écrit sur le PC (Windows, **sans Xcode : rien n'a été compilé ni lancé**). Tout est sur `main`.
> Relu par lecture seule (deux audits et une relecture du diff), mais attends-toi à quelques
> erreurs de compilation. Méthode : comme §2 plus bas (erreurs une par une, sans changer
> l'intention ; si un test échoue, soupçonner d'abord le test). Contexte : `HANDOFF.md` §0.

### A1. Compiler, tester

```sh
cd /Users/seoloon/Documents/FlickSwift && git pull --ff-only
df -h /                                                         # > 15 Gio libres
swift build --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
FLICK_MPV_TESTS=1 swift test --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh                         # 3 SDK, 0 avertissement nouveau
CONFIGURATION=Release DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh
```

Points à surveiller en premier si ça casse :

- `.ui` (`@MainActor`) ajouté dans ~30 vues (`GeometryReader` de `Hero.swift` et du curseur de `SettingsList.swift`, `NextUpCard.width` devenu `@MainActor static var`) ; `Font.legible` est `nonisolated static` dans une extension `@MainActor` (`FrameScale.swift`).
- `Shell/TitleIsland.swift` (nouveau, macOS) : `@Environment(\.appearsActive)`, `NSViewRepresentable` + observateurs `NotificationCenter` (`MainActor.assumeIsolated`).
- `FlickServerService.clear()` lève maintenant `throws(FlickError)` ; `invitation` est observé ; nouveau `revision`.
- `Components/ReadableLine.swift` (déplacé depuis `PlaybackInfoPage.swift`, devenu interne).
- `ScreenScroll` : `.scrollEdgeEffectHidden(true, for: .all)` sur tvOS ; `bottomVeil` statique calculé dans un type générique.
- Le catalogue de textes : nouvelles clés `L("…")` (Close, Minimize, Full Screen, Exit Full Screen, le message « this link points at … »). Lancer `xcstringstool sync` (HANDOFF §4).
- Nouveau test `InvitationTests.aLinkToThisMachineIsRecognised` (vérifie qu'`Invitation.parse` accepte bien `0.0.0.0:8080` et `[::1]:8080` ; sinon corriger le test, pas le parseur).

### A2. Tests d'interface tvOS

Commande du §3 plus bas. `testSettingsAreReachableFromTheirTab` est **durci** : « bas » depuis la roue crantée doit maintenant arriver **sur la section ouverte de la colonne** (« Appearance »). S'il échoue, la correction de `SettingsView.swift` (`SectionListFocus` posé aussi sur tout l'écran) ne suffit pas : essayer `.prefersDefaultFocus` sur la section ouverte dans un `focusScope`, ou revenir à l'ancienne assertion et le noter.
Ajouter un test pour Settings › Flick Server › Connection (champ du lien, Connect, Test Connection atteints à la télécommande) : c'était l'écran vide.

### A3. Vérifier à l'œil (simulateurs réservés, captures à montrer à l'auteur)

| # | Quoi | Comment | Attendu |
|---|---|---|---|
| 1 | **Settings › Flick Server › Connection** (iOS, tvOS, macOS) | `-FlickDemoSettings flickserver` | le champ « Invitation link », Connect, Test Connection ; un lien `flickserver://localhost:8080/?v=1&tls=0#k=…` refusé avec le message « points at localhost… » |
| 2 | Lien `flickserver://` ouvert alors qu'une autre section de Settings est affichée | `xcrun simctl openurl <sim> 'flickserver://…'` | Settings passe sur Flick Server › Connection, champ rempli ; sur Mac **pas de nouvelle fenêtre** |
| 3 | **tvOS, Home** | `-FlickNoIntro -FlickDemo`, puis défiler | plus aucune bande à bord dur en haut (60 pt) ni en bas ; la dernière rangée se fond dans le fond (voile de 180 pt) ; le hero va jusqu'aux bords |
| 3b | **tvOS, marges** (toutes les pages) | Home, fiche, grille, Search, Settings, Watch Together | 60 pt sur les côtés, barre à 40 pt du haut, titres de page vers 140 pt ; ≈ 8 affiches par rangée ; rien ne passe sous la barre ; aucun texte rogné en bas d'une page qui défile ; panneau de l'avatar : pastilles de serveur lisibles (noires) sur la ligne qui a le focus |
| 4 | **tvOS, fiche** : distribution | `-FlickDemoDetail` (+ une démo avec distribution) | portraits plus grands (×1,275), nets ; celui qui a le focus grossit, anneau blanc, nom en blanc |
| 5 | **tvOS, lecteur** | `-FlickDemoPlayer`, durée > 1 h si possible | les deux temps de part et d'autre de la barre sur **une ligne**, sans saut (« −2:30:00 ») |
| 6 | **tvOS, boutons** | Home (Play / Details), fiche | au repos, Play est en verre clair (plus blanc) ; seul le bouton qui a le focus est blanc |
| 7 | **tvOS, tailles** | partout | rien sous ~18 pt à l'écran (plancher `Font.legible` = 14 de base sur tvOS) ; panneaux du lecteur, dialogues, Watch Together, profils, Settings à l'échelle sans retour à la ligne bizarre |
| 8 | **tvOS, Licences et Media Info** | Settings › Advanced › Licences ; bas d'une fiche | la télécommande descend paragraphe par paragraphe / ligne par ligne |
| 9 | **macOS, îlot des feux** | `scripts/run.sh mac` | plus de feux natifs en haut à gauche ; capsule de verre en haut à droite (rouge / jaune / vert, gris quand la fenêtre est inactive, symboles au survol) ; fermer, réduire, plein écran (⌥ = zoom) marchent ; en plein écran un seul bouton « Exit Full Screen » ; caché dans Flick Frame ; dans le lecteur il disparaît avec les contrôles ; absent du mini-lecteur ; présent par-dessus « Who's watching? » (`-FlickDemoProfiles`, second îlot posé dans `RootView`) ; à 10 pt du haut de la fenêtre (pas sous la bande de 28 pt de la barre de titre) ; ne masque aucun bouton en haut à droite d'une page ; ⌘W / ⌘M marchent ; la barre latérale commence en haut (plus de marge pour les feux) |
| 10 | macOS : plein écran ↔ fenêtre, mini-lecteur aller-retour | | les feux natifs **ne réapparaissent jamais** |

### A4. Ensuite

1. Commits de correction de build (`fix(build): …`), push.
2. TestFlight **0.1.0 (5)** **avec le feu vert de l'auteur** (`MARKETING_VERSION` = 0.1.0, `CURRENT_PROJECT_VERSION` = 5 : faits), puis tag `v0.1.0` sur le commit envoyé, pour qu'il voie ce passage sur ses appareils.
3. **Chantier 6** (design tvOS dédié) puis **chantier 7** (iPhone / iPad au doigt, conventions macOS) : specs et plans dans `docs/superpowers/{specs,plans}/2026-11-28-chantier-{6-tvos,7-touch-mac}.md`. Décidés par l'auteur **avant la v1**. Exécution sur le Mac, captures à chaque tâche.
4. **Captures pour la vitrine**, après les chantiers 6 et 7 (sinon elles seraient à refaire) : `docs/superpowers/specs/2026-11-28-showcase-media-and-screenshots.md`. Montrer les captures à l'auteur avant de les donner à Claude Design.

---

## B. Guide précédent (chantiers 4 et 5, fait le 2026-11-28 sur le Mac)

> **Fait le 2026-11-28 sur le Mac** : §1 à §3, §7 (fusion sans re-signature : aucune clé GPG sur ce Mac) et §8 (TestFlight 1.0 (3), puis 1.0 (4)). §4 (captures) remplacé par les tests de l'auteur sur ses appareils ; §5 reste à faire par l'auteur. §6 tranché par l'auteur (voir `HANDOFF.md` §2). Ce guide reste comme méthode pour le prochain retour du PC.

> Écrit le 2026-11-28 sur le PC de l'auteur, à la fin des chantiers 4 et 5.
> **Rien de ces deux chantiers n'a été compilé ni exécuté** (pas de Xcode sur le PC).
> Les relectures ont seulement lu le code : attends-toi à des erreurs de compilation.
> Ton travail : compiler, corriger, tester, puis préparer la fusion. Suis ce guide dans l'ordre.
> Pour le contexte complet : `docs/HANDOFF.md` (§0 à §7).

## 1. Récupérer le travail

```sh
cd /Users/seoloon/Documents/FlickSwift
git status                      # doit être propre
git fetch origin
git checkout chantier-5-server  # contient aussi tout le chantier 4
git log --oneline main..HEAD    # ~50 commits : chantier 4 puis chantier 5
```

- `chantier-4-frame` : Flick Frame (échelle tvOS, barre d'onglets, intro, manettes, focus spatial, écran qui reste allumé pendant la lecture, Plex sur tvOS).
- `chantier-5-server` : construit **sur** `chantier-4-frame`. Watch Together, téléchargements FlickDD, hors ligne, Admin, Diagnostics, Settings › Flick Server.
- Vérifie que `.env.local` et `AppleDev/` sont toujours là (hors git).
- Le disque est petit : `df -h /` avant de compiler, un seul jeu de caches `$SCRATCH/{dd,spm,swiftpm}` (HANDOFF §4).

## 2. Compiler et corriger (le gros du travail)

```sh
swift build --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"
```

Corrige les erreurs une par une, **sans changer le comportement**. Pour chaque correction, garde la même intention que le code (les commentaires et les journaux expliquent le pourquoi). Ensuite :

```sh
swift test --package-path Packages/FlickKit --scratch-path "$SCRATCH/swiftpm"   # FLICK_MPV_TESTS=1 pour la passe complète
DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh          # iOS, tvOS, macOS, sans avertissement
CONFIGURATION=Release DERIVED_DATA="$SCRATCH/dd" SPM_DIR="$SCRATCH/spm" scripts/build-all.sh
```

Points de compilation déjà repérés par les relectures (à regarder en premier si ça casse) :

- **Typed throws** : un `do { … } catch { error.code }` sans `do throws(X)` ne compile pas (l'inférence n'est pas activée). Plusieurs ont été corrigés ; s'il en reste, ajoute `do throws(LeType)`.
- Chantier 4 : `private static let` de type `GraphicsContext.Shading` (intro ; sinon propriétés statiques calculées) ; closure `Canvas` ; `full()` dans `withTaskGroup` ; chaînage `NSApp?` ; `CommandGroup(after: .toolbar)` ; `isolated deinit` du `Token` de l'`InputRouter` ; `SettingsGroup` avec `Content.self != EmptyView.self` ; `onPreferenceChange` qui capture `self` dans `FrameTabBar` / `FrameShell` (closure `@Sendable` : sinon passer par un petit `ViewModifier`) ; tests du mini-lecteur non enveloppés dans `#if os(macOS)`.
- Chantier 5 : `next(isolation: #isolation)` sur un itérateur `inout` (FlickSyncClient) ; `@Observable` avec un type imbriqué privé ; `Mutex` en `static let` ; `any Clock<Duration>` passé à une fonction générique ; `Duration / Duration` ; motifs `guard case let (a, b)? =` et `case "1"?:` ; `#expect(throws:)` dans des suites `@MainActor` ; `Identity` ambigu (FlickStorage et FlickServer en ont chacun un : qualifier `FlickServer.Identity`).
- Si un test échoue, regarde d'abord si **le test** a une valeur fausse (ils ont été écrits sans pouvoir tourner) avant de toucher au code ; le desktop (`flick_desktop`) fait foi pour les nombres et les textes.

Commits : petits, en anglais, un par sujet (`fix(build): …`), signés.

## 3. Tests d'interface tvOS

Sur le simulateur réservé « Flick UITest TV » (jamais celui de l'auteur, R-C3-6) :

```sh
xcodebuild test -project FlickSwift.xcodeproj -scheme FlickTVUITests \
  -destination 'platform=tvOS Simulator,name=Flick UITest TV' \
  -derivedDataPath "$SCRATCH/dd" -clonedSourcePackagesDirPath "$SCRATCH/spm" CODE_SIGNING_ALLOWED=NO
```

`RemoteNavigationTests` a été réécrit pour la nouvelle barre Flick Frame et lance tout avec `-FlickNoIntro`. Corrige les identifiants si besoin.

## 4. Vérifications à l'œil (captures, simulateurs)

Prends des captures (démos `-FlickDemo*`, `-FlickSnapshot` sur macOS) et montre-les à l'auteur :

- **H2** (macOS / iPad) : fond continu derrière la barre latérale, ouverte et repliée, au repos et défilé. Si une coupure pleine hauteur reste à `contentLeft`, c'est l'effet de bord de défilement système ou le bord du verre.
- **H3** (tvOS) : texte à la bonne taille (échelle 1,275), rien de rogné en haut, barre d'onglets Flick Frame en verre.
- **Intro** : l'animation F·lick au lancement (pas de flou bizarre ; le rayon du flou est une hypothèse), une seule fois par lancement, pas à chaque nouvelle fenêtre.
- **Flick Frame sur Mac** : bouton de la barre latérale, ⇧⌘F, plein écran, « Exit Flick Frame », lecteur dans Flick Frame, mini-lecteur.
- **tvOS** : focus d'une page poussée (sinon : `takesRemoteFocusOnAppear` sur le premier contrôle de chaque page), retour du lecteur sur Lecture, Plex par code court + QR, Settings › Controls.
- **Watch Together** (`-FlickDemoWatch`), **Downloads** (`-FlickDemoDownloads`), Admin, Diagnostics, Settings › Flick Server.

## 5. Ce que seul l'auteur peut vérifier (sur ses appareils)

Liste détaillée : HANDOFF §5. En bref :

- **Bug signalé par l'auteur, corrigé (tâche 7b du chantier 4)** : l'Apple TV ne doit plus passer en économiseur d'écran pendant une lecture (ni l'iPhone, ni le Mac), y compris après un tamponnage ou un changement d'épisode ; en pause, l'économiseur revient normalement.
- Manette (Xbox / DualSense) et clavier sur Mac et iPad : déplacement du focus, A / B, gâchettes (onglets / ±10 s), View (Flick Frame). Bips des flèches sur macOS ? Double activation avec Full Keyboard Access ?
- Watch Together avec deux appareils sur un vrai Flick Server : salon, chat, hôte, coupure réseau et reconnexion, Remplacement de place (code 4001 : vérifier qu'il n'est pas lu comme 1006).
- FlickDD : téléchargement en arrière-plan sur iPhone, app tuée puis relancée (reprise sans perte), Wi-Fi seulement, Low Power Mode, mode hors ligne.

## 6. Décisions prises la nuit sans l'auteur (à lui soumettre)

Toutes sont dans les journaux (`docs/superpowers/journals/chantier-{4-frame,5-server}-progress.md`, lignes `Ruling`). Les plus visibles :

- **Téléchargements absents de tvOS** (D-C5-2 : tvOS ne garantit aucun stockage persistant).
- **Chiffrement des fichiers téléchargés (« seal ») et relais local abandonnés** (D-C5-5 : bac à sable + Protection des données à la place ; une copie sortie du conteneur macOS reste lisible).
- **Défilement au stick droit non porté** (R-C4-5) ; la note des réglages ne le promet plus.
- **Une pause venue du système dans un salon est annulée par le salon** (bouton PiP système, casque débranché, interruption audio) : le desktop n'a pas ce cas. Correctif possible : traiter une pause externe comme une pause de la personne (`userPause`). **À trancher par l'auteur.**
- **Serveurs en HTTPS auto-signé sur le réseau local** : le réglage « certificats invalides » ne s'applique pas encore aux téléchargements ni au WebSocket de Watch Together (ils échoueraient). Correctif possible : un délégué de session qui honore ce réglage.
- **Fichier changé pendant un téléchargement** : il est retéléchargé en entier avant d'être détecté (jusqu'à 3 fois). Correctif possible : comparer l'ETag de la réponse 206 au lieu d'`If-Range`.
- Les messages de l'auteur pendant la nuit : « continue jusqu'au bout », commits non signés autorisés si GPG échoue.

## 7. Commits non signés

GPG a expiré pendant la nuit : beaucoup de commits des deux branches sont **non signés** (`N`), avec l'accord de l'auteur. Pour les voir : `git log --format='%h %G? %s' main..chantier-5-server`.

Le plus simple, **au moment de fusionner et avec l'accord de l'auteur** : `chantier-5-server` contient déjà tout `chantier-4-frame`, dans l'ordre. On re-signe toute la branche d'un coup, puis `main` avance jusqu'à elle (les deux chantiers entrent dans l'ordre) :

```sh
git checkout chantier-5-server
git rebase --exec 'git commit --amend --no-edit -S' main   # re-signe chaque commit (nouveaux SHA)
git checkout main && git merge --ff-only chantier-5-server
git push origin main
```

Les branches `chantier-4-frame` / `chantier-5-server` d'`origin` gardent alors les anciens SHA non signés : les supprimer ensuite (`git push origin --delete …`, avec l'accord de l'auteur).

## 8. Fusion et TestFlight

1. Tout compile sur les trois SDK sans avertissement, tous les tests passent, l'auteur a vu les captures.
2. Avec son accord : fusionner (re-signature et avance rapide de `main`, §7).
3. Registre : `grep -c "| todo" docs/parity.md` doit donner 0 (c'est le cas sur les branches).
4. TestFlight build 3 : augmenter `CURRENT_PROJECT_VERSION`, **feu vert de l'auteur avant chaque envoi** (HANDOFF §3 « Signature App Store »). Rappel App Store : justifier `NSAllowsArbitraryLoads` ; vérifier l'avertissement ITMS-91061 (manifestes de confidentialité de MPVKit).
5. Une fois les builds validées par l'auteur : supprimer sur le Mac `.superpowers/sdd/2026-11-15-chantier-2-lecteur/` et `.superpowers/sdd/2026-11-20-chantier-3-profils/` (les dossiers des chantiers 4 et 5 sont restés sur le PC ; leurs journaux sont dans `docs/superpowers/journals/`).
