# Chantier 4 — Flick Frame : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Flick Frame, le mode TV du desktop, existe sur tvOS (seule interface), macOS et iPad :
- l'interface tvOS est à la bonne échelle et respecte l'overscan (H3) ;
- la barre d'onglets Flick Frame (verre, marque, avatar) remplace le `TabView` système provisoire ;
- l'intro animée F·lick joue au lancement et à l'entrée dans Flick Frame ;
- macOS et iPad entrent et sortent de Flick Frame (bouton de la barre latérale, onglet « Exit Flick Frame », réglage *Start in Flick Frame*) ;
- clavier et manettes pilotent l'interface sur macOS et iPad (navigation spatiale), manettes sur tvOS pour les gâchettes ;
- la couture du fond derrière la barre latérale (H2) disparaît ; Plex s'ajoute sur tvOS sans navigateur.

**Architecture:**
- Une échelle d'interface globale (`FrameScale`, `@MainActor @Observable`) vaut 1 hors Flick Frame et reproduit le `font-size` racine du desktop en Flick Frame (`clamp(15.3px, 1.0625vw, 34px)` / 16). Toutes les polices de FlickUI passent par `Font.flick(size:weight:design:)` ; `Metrics.frame` est multiplié par la même échelle.
- `FrameShell` (FlickUI/Shell) est la mise en page Flick Frame partagée : fond ambiant, `RouteStack`, `FrameTabBar` en haut. tvOS l'affiche toujours ; macOS / iPad quand `AppModel.frame` est vrai.
- L'intro est un `Canvas` piloté par `TimelineView`, dont toutes les valeurs viennent d'une fonction pure `IntroTimeline.values(at:)` (testable).
- Les entrées (clavier, manettes) deviennent des `InputAction` (port de `nav/input.ts`) distribuées par un `InputRouter` à pile de priorités ; sur macOS / iPad, un moteur de focus spatial (`SpatialFocus`, port de `nav/spatial.ts` + Norigin) déplace un focus virtuel entre les contrôles Flick. Sur tvOS, le moteur de focus du système reste seul maître des déplacements.

**Tech Stack:** Swift 6 (concurrence stricte), SwiftUI (`Canvas`, `TimelineView`, `matchedGeometryEffect`), GameController (`GCController`, `GCKeyboard`), AppKit (`NSWindow.toggleFullScreen`, `NSCursor`), CoreImage (`CIQRCodeGenerator`), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-14-flick-swift-design.md` (§4.1, §4.5, §5, §7 chantier 4). Lire aussi `docs/HANDOFF.md` (§4 règles, §6 H2 / H3) et le registre `docs/parity.md` (lignes du chantier 4).

**Source desktop** (`DESK/`) : sur ce PC `D:\DEV\FlickDesktop` (Git Bash : `/d/DEV/FlickDesktop`), sur le Mac `/Users/seoloon/Documents/GitHub/Projets perso/flick_desktop`. Fichiers du chantier :
- `ui/src/lib/{mode,intro}.ts`, `ui/src/lib/intro.test.ts`, `ui/src/features/intro/*` ;
- `ui/src/shell/{Shell,TabBar,Sidebar,navItems}.tsx|ts`, `ui/src/features/profiles/ProfileSwitcher.tsx` (`TabBarProfile`) ;
- `ui/src/nav/{input,spatial}.ts`, `ui/src/nav/Focusable.tsx`, `ui/src/index.css` (`html.frame`, `:root.frame`) ;
- `ui/src/features/settings/Settings.tsx` (sections `general`, `controls`) ;
- Norigin (algorithme de distance) : `DESK/node_modules/.pnpm/@noriginmedia+norigin-spatial-navigation-core@4.1.2/node_modules/@noriginmedia/norigin-spatial-navigation-core/` ;
- Remotion (`spring`) : `DESK/node_modules/.pnpm/remotion@*/node_modules/remotion/dist/` (`spring/`).

## Global Constraints

- **Sur le PC, rien ne compile** (pas de Xcode). Chaque tâche écrit le code et ses tests Swift Testing, se relit pour la compilation Swift 6 (isolation, `Sendable`, `#if os`), et laisse `swift test` / `scripts/build-all.sh` au retour sur le Mac (HANDOFF §0). Le journal note chaque tâche « non compilée ».
- Cibles iOS / iPadOS / tvOS / macOS **26**. Aucune signature, aucun appareil enregistré. Aucune nouvelle dépendance.
- **Le desktop prime sur tout nombre deviné** : échelle `clamp(15.3, 0.010625 × largeur, 34) / 16` ; curseur masqué après **2 500 ms** ; attente plein écran plafonnée à **1 500 ms** ; intro **60 fps, 153 images (2,55 s)**, fondu de sortie **0,3 s** courbe `(0.4, 0, 0.2, 1)` ; manette : répétition après **380 ms** puis toutes les **110 ms**, zone morte réglable **0,1–0,8** (pas 0,05, défaut 0,35) ; clavier : répétition plafonnée à une action par **70 ms** ; barre d'onglets masquée au-delà de **40 pt** de défilement.
- Libellés anglais du desktop mot pour mot via `L("…")` (« Flick Frame », « Exit Flick Frame », « Start in Flick Frame », « Open full screen in TV mode. », « Keyboard & Remote », « Game Controller », « Use game controllers », « Stick dead zone », « Swap A and B », « Nintendo-style confirm button. », la note du groupe Game Controller). Le test `noBareLiteralReachesSwiftUI` doit rester vert.
- Ressorts du desktop par `Motion.swift` (`focus`, `panel`, `pill`). Verre par `.flickGlass`. Monochrome.
- Hors Flick Frame, **rien ne change visuellement** sur macOS, iPad et iPhone : l'échelle vaut exactement 1.
- Les lancements de démo et les tests d'interface ne jouent pas l'intro (drapeau DEBUG `-FlickNoIntro`, implicite pour tout `-FlickDemo*`).
- Les closures confiées aux frameworks (GameController `valueChangedHandler`, observateurs `NSWindow`) ne sont pas isolées au MainActor (HANDOFF §4) : `@Sendable`, retour au main par `MainActor.assumeIsolated` seulement si le main est garanti, sinon `Task { @MainActor in … }`.
- Commits en anglais, `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`, sur la branche `chantier-4-frame`.

## Review Focus

1. **Un texte de champ de saisie qui perd ses touches** : avec le moteur spatial actif (macOS / iPad), taper dans Search ou un champ de serveur ne doit jamais déplacer le focus ni activer un bouton (flèches gauche / droite, Espace, Retour restent au champ). Test : tâche 7, `typingInATextFieldKeepsKeys`.
2. **Un dialogue ouvert au-dessus d'une page** : le focus virtuel ne doit jamais atteindre les contrôles de la page sous un `FlickDialog` ou sous le sélecteur de profils. Test : tâche 7, `onlyTheTopLayerIsReachable`.
3. **La sortie de Flick Frame pendant une lecture** (macOS) : fermer le lecteur ne doit pas faire sortir la fenêtre du plein écran si Flick Frame est actif, ni l'y laisser s'il ne l'est plus. Test : tâche 5, `closingThePlayerKeepsFrameFullscreen`.
4. **Une fenêtre qui n'atteint jamais la taille de l'écran** (plein écran refusé, Stage Manager) : l'intro ne reste jamais bloquée en couverture ; elle part au plus tard 1 500 ms après. Test : tâche 5, `fullscreenSizedGivesUpAfterTheCap` (port de `intro.test.ts`).
5. **Une manette branchée au milieu d'une saisie ou d'une lecture** : le bouton B dans le lecteur le ferme comme Échap ; les gâchettes y sautent de 10 s et ne changent pas d'onglet. Test : tâche 6, `bumpersSeekInThePlayerAndSwitchTabsElsewhere`.

---

### Task 1: H2 — couture du fond derrière la barre latérale (macOS / iPad)

Symptôme signalé par l'auteur sur TestFlight build 1 : une coupure visible entre le fond coloré du corps de page et celui derrière la barre latérale (macOS / iPad, mise en page `DesktopShell`).

**Files:**
- Investigate: `Packages/FlickKit/Sources/FlickUI/Shell/{Shell,Sidebar,AmbientBackdrop}.swift`, `Components/{Page,Hero}.swift`, `Design/Glass.swift`
- Modify: ce que l'enquête désigne
- Test: `Packages/FlickKit/Tests/FlickUITests/` (test pur si la cause est un calcul ; sinon aucune assertion vide)

- [ ] **Step 1:** Suivre `superpowers:systematic-debugging`. Lister chaque couche peinte sous la barre latérale et sous le contenu (fond ambiant, voiles de `Page` / `Hero`, `padding(.leading, contentLeft)` de `RouteStack`, `FlipShift`, verre de la barre). Comparer au desktop : un seul `AmbientBackdrop` fixe sous tout (`Shell.tsx`), le contenu commence à `--content-left` mais ses fonds (héros) débordent sous la barre. Écrire l'hypothèse dans le rapport.
- [ ] **Step 2:** Corriger la cause unique (ex. : une couche de fond ou un voile qui commence à `contentLeft` au lieu du bord de la fenêtre, ou un `ignoresSafeArea` manquant sur une seule couche). Le fond doit être continu d'un bord à l'autre de la fenêtre ; seuls les panneaux de verre se distinguent.
- [ ] **Step 3:** Si la cause est un calcul (décalage, rectangle), un test le fixe ; sinon le rapport décrit ce que l'auteur doit regarder sur Mac (capture `-FlickDemo -FlickSnapshot`).
- [ ] **Step 4:** Commit `fix(shell): one continuous backdrop behind the sidebar and the page (H2)`.

### Task 2: Échelle Flick Frame et marges de sécurité tvOS (H3)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Design/FrameScale.swift`
- Modify: `Design/Metrics.swift`, toutes les occurrences `.system(size:` de `Packages/FlickKit/Sources/FlickUI/**` (148), `Shell/Shell.swift` (`TVShell` : `.environment(\.metrics, …)`), `Components/Page.swift` (marge haute)
- Test: `Packages/FlickKit/Tests/FlickUITests/FrameScaleTests.swift`

**Interfaces:**
- Produces:
  - `@MainActor @Observable final class FrameScale { static let shared: FrameScale; private(set) var factor: CGFloat; func update(frame: Bool, width: CGFloat); nonisolated static func factor(frame: Bool, width: CGFloat) -> CGFloat }`
  - `extension Font { @MainActor static func flick(size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> Font }` = `.system(size: size * FrameScale.shared.factor, weight:, design:)`
  - `extension CGFloat { @MainActor var ui: CGFloat }` (= `self * FrameScale.shared.factor`) pour les tailles fixes des composants
  - `Metrics.frame(scale: CGFloat) -> Metrics` (chaque longueur de `Metrics.frame` multipliée ; `static let frame` reste la base à l'échelle 1)

- [ ] **Step 1: tests**

```swift
@Test func outsideFrameTheScaleIsOne() { #expect(FrameScale.factor(frame: false, width: 3000) == 1) }
@Test func frameScaleFollowsTheDesktopRootFontSize() {
    #expect(abs(FrameScale.factor(frame: true, width: 1920) - 1.275) < 0.0001)   // Apple TV: 20.4 / 16
    #expect(FrameScale.factor(frame: true, width: 1000) == 15.3 / 16)            // clamp low
    #expect(FrameScale.factor(frame: true, width: 4000) == 34 / 16)              // clamp high
}
@Test func frameMetricsScaleEveryLength() {
    let m = Metrics.frame(scale: 2)
    #expect(m.gutter == Metrics.frame.gutter * 2 && m.posterWidth == Metrics.frame.posterWidth * 2 && m.pageTop == Metrics.frame.pageTop * 2)
}
```

- [ ] **Step 2: `FrameScale`** : `factor(frame:width:)` = `frame ? min(34, max(15.3, 0.010625 * width)) / 16 : 1`. Sur tvOS, `shared` démarre à `factor(frame: true, width: 1920)` (l'écran tvOS fait toujours 1920 pt de large) et ne change plus ; ailleurs il démarre à 1 et `FrameShell` (tâche 4) appelle `update`.
- [ ] **Step 3: polices** : remplacer mécaniquement `.system(size:` par `.flick(size:` dans FlickUI (`Font.system(size:` aussi). Vérifier chaque site hors `body` : un `static let` ou une fonction non isolée qui construit une `Font` devient `@MainActor` ou une propriété calculée. `UIFont` / `NSFont` ne sont pas concernés. Les tailles fixes les plus visibles des composants (hauteurs de `FlickButton`, `Segmented`, `FlickSwitch`, `FlickTextField`, rangées de `SettingsList`, `PinPad`, `ProfileAvatar` dans le sélecteur) prennent `.ui`.
- [ ] **Step 4: overscan tvOS** : le contenu respecte la zone sûre du système (60 pt en haut / bas, 80 pt sur les côtés à 1920 × 1080) ; seuls les fonds (ambiance, héros, images de fond) débordent (`ignoresSafeArea` sur eux seuls). `pageTop` sur tvOS ≥ zone sûre + hauteur de la barre d'onglets (la barre arrive à la tâche 4 ; d'ici là le `TabView` provisoire garde son placement).
- [ ] **Step 5:** relire : aucune vue hors Flick Frame ne change (facteur 1). Commit `feat(ui): Flick Frame scale and tvOS safe margins (H3)`.

### Task 3: Intro F·lick (`FlickIntro`, `LaunchIntro`)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Features/Intro/{IntroGeometry,IntroTimeline,FlickIntroView,LaunchIntro,IntroController}.swift`
- Modify: `Shell/RootView.swift` (surcouche au-dessus de tout, y compris le sélecteur de profils), `Shell/AppModel.swift` (`intro: IntroController`)
- Test: `Packages/FlickKit/Tests/FlickUITests/IntroTimelineTests.swift`, `IntroControllerTests.swift`

**Interfaces:**
- Produces:
  - `enum IntroGeometry` : `markW = 488.64`, `markH = 480`, `slant = 84.64 / 480`, polygones `stem`, `top`, `mid`, `behindStem`, rampes `metal`, `wordViewBox = (0, -5, 1524.36, 491.06)`, `wordMarkScale = 0.94096`, `wordLetters` (4 chemins SVG, mot pour mot de `wordmark.ts`, analysés par `SVGPath` existant), `wordMetal`, `wordEm = 620.8` ;
  - `struct IntroTimeline { static let fps = 60.0; static let frames = 153; struct Values: Equatable { stemRest, stemV, topX, topV, midX, midV, slide, out, wordScale, glow: Double; letters: [Double]; sweep: Double }; static func values(frame: Int, height: Double) -> Values }`
  - `@MainActor @Observable final class IntroController { private(set) var run: Int; private(set) var held: Bool; func play(held: Bool = false); func release(); func covering() async }` (port de `lib/intro.ts` ; `covering()` attend deux images : `Task.yield` + un tic de `TimelineView` ou ~2 × 16 ms)
  - `struct LaunchIntro: View { var onDone: () -> Void }`

- [ ] **Step 1: tests de la chronologie** (valeurs du desktop, `T` de `FlickIntro.tsx`) :

```swift
@Test func stemRisesBetween100And800ms() {
    #expect(IntroTimeline.values(frame: 0, height: 1080).stemRest == 1)
    #expect(IntroTimeline.values(frame: 48, height: 1080).stemRest == 0)       // 0.8 s
}
@Test func barsStartHiddenBehindTheStem() {
    let v = IntroTimeline.values(frame: 0, height: 1080)
    #expect(v.topX == -290 && v.midX == -250)
}
@Test func lettersArriveOneAfterTheOther() {
    let v = IntroTimeline.values(frame: 90, height: 1080)                      // 1.5 s
    #expect(v.letters.count == 4 && v.letters[0] > v.letters[3])
}
@Test func outFadesFrom2150To2550ms() {
    #expect(IntroTimeline.values(frame: 129, height: 1080).out == 0)
    #expect(IntroTimeline.values(frame: 153, height: 1080).out == 1)
}
@Test func everyValueIsFiniteOnEveryFrame() { /* frames 0...153 : aucune valeur NaN ni infinie */ }
```

`IntroControllerTests` : `play()` incrémente `run` ; `play(held: true)` puis `release()` remet `held` à faux.

- [ ] **Step 2: `IntroTimeline`** : port ligne à ligne de `useFlick` (`ramp`, courbes de Bézier `EASE (0.76,0,0.24,1)`, `EASE_OUT (0.16,1,0.3,1)`, `EASE_IN (0.7,0,0.84,0)`, balayage `(0.45,0,0.3,1)`). Le ressort des barres est le `spring` de Remotion (`damping 17, stiffness 190, mass 0.9`, de 0 à 1, vitesse initiale 0, 0 avant son départ) : porter sa solution analytique depuis la source Remotion (voir « Source desktop »). Une courbe de Bézier cubique `(x1,y1,x2,y2)` s'évalue en résolvant x(t) (Newton + bissection), comme `Easing.bezier`.
- [ ] **Step 3: `FlickIntroView`** : `TimelineView(.animation)` lit le temps écoulé depuis le départ, image = `min(153, Int(t × 60))`, et dessine dans un `Canvas` exactement la composition de `FlickIntro.tsx` : scène (fond `oklch(0.11 0 0)` = la couleur de fond du thème, halo radial `760u × 440u`), le F (mark mise à l'échelle `wordMarkScale` sur la ligne de base, plancher, découpe `behindStem`, trois rampes métal), les quatre lettres (opacité, glissement `-(1-p) × 0.32 × wordEm`, flou), la bande de lumière inclinée (`skewX(-atan(slant))`, arrêts `LIGHT`), l'opacité `1 - out`, l'échelle `wordScale`, le décalage `shift`. Taille : `u = hauteur / 1080`, marque de 150 pt de haut à 1080. **Adapté** : les flous de mouvement directionnels (`feGaussianBlur` x ≠ y) deviennent un flou isotrope de rayon `max(x, y) × 0.5` (le `Canvas` n'a pas de flou directionnel) ; noter au registre.
- [ ] **Step 4: `LaunchIntro`** : port de `LaunchIntro.tsx`. Plein écran au-dessus de tout, avale toutes les entrées (`allowsHitTesting` pleine surface ; tvOS : prend le focus et ignore `onExitCommand` / `onPlayPauseCommand` ; l'`InputRouter` de la tâche 6 empile un gestionnaire qui avale tout). Tant que `held`, seul le fond couvre et l'horloge ne part pas. À l'image 153, fondu de 0,3 s puis `onDone`. Sauté (`onDone` immédiat) si `animationIntensity == 0`, si Réduire les animations est actif, ou en DEBUG avec `-FlickNoIntro` ou n'importe quel `-FlickDemo*`.
- [ ] **Step 5: lancement** : `RootView` montre une intro par valeur de `app.intro.run` (au lancement `run == 0` est joué, comme `shown = -1` au desktop) ; l'app démarre et charge dessous.
- [ ] **Step 6:** Commit `feat(intro): the F·lick launch animation`.

### Task 4: `FrameShell` et barre d'onglets Flick Frame (tvOS d'abord)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Shell/{FrameShell,FrameTabBar}.swift`
- Modify: `Shell/Shell.swift` (supprimer `TVShell` et `ProfileSwitcherPage` ; tvOS → `FrameShell`), `Features/Profiles/ProfileSwitcher.swift` (`TabBarProfile`), `Shell/Shell.swift` `RouteStack` (rapporte le défilement de la page du dessus), `FlickTVUITests/RemoteNavigationTests.swift`
- Test: `Packages/FlickKit/Tests/FlickUITests/FrameTabBarTests.swift`

**Interfaces:**
- Consumes: `FrameScale` (tâche 2), `NavItems.items`, `Router.section/go`, `ProfileActions`, `ProfileSwitcherPanel`, `Motion.panel/pill/focus`, `FlickMark`.
- Produces:
  - `struct FrameShell: View` (fond ambiant, `RouteStack`, `FrameTabBar` en surcouche haute ; `.environment(\.metrics, .frame(scale: FrameScale.shared.factor))` ; met à jour `FrameScale` depuis sa largeur hors tvOS) ;
  - `struct FrameTabBar: View { var items: [NavItem]; var section: String; var scrolled: Bool; var showsExit: Bool; var go: (NavItem) -> Void; var exit: () -> Void }` ;
  - `enum FrameTabs { static let iconOnly: Set<String> = ["search", "settings"]; static func hidden(scrolled: Bool, focusInside: Bool) -> Bool; static func step(items: [NavItem], section: String, delta: Int) -> NavItem? }` (logique pure de `TabBar.tsx`) ;
  - préférence `PageScrolledKey` (Bool : défilement > 40 pt) remontée par la page du dessus de `RouteStack`.

- [ ] **Step 1: tests** :

```swift
@Test func barHidesOnlyWhenScrolledWithFocusOutside() {
    #expect(FrameTabs.hidden(scrolled: true, focusInside: false))
    #expect(!FrameTabs.hidden(scrolled: true, focusInside: true))
    #expect(!FrameTabs.hidden(scrolled: false, focusInside: false))
}
@Test func bumpersStepThroughTheTabsAndWrap() {
    let items = NavItems.items(libraries: [], servers: [])   // home, libraries, search, settings
    #expect(FrameTabs.step(items: items, section: "settings", delta: 1)?.id == "home")
    #expect(FrameTabs.step(items: items, section: "home", delta: -1)?.id == "settings")
    #expect(FrameTabs.step(items: items, section: "", delta: 1)?.id == "libraries")   // max(index, 0) + delta
}
```

- [ ] **Step 2: `FrameTabBar`** : port de `TabBar.tsx`. Pilule de verre centrée en haut (`pt-6` = 24 pt × échelle), `FlickMark` 20 pt de haut, onglets 44 pt de haut (`px-5` ou carré 44 pour `iconOnly`), police 16 pt semibold ; onglet actif : fond blanc 16 % (`matchedGeometryEffect` « tab-active », `Motion.pill`) ; onglet focalisé : fond blanc, texte noir, échelle 1,08 (`Motion.focus`), pilule « tab-focus ». Masquée (glisse de -140 % avec `Motion.panel`, opacité 0) quand `FrameTabs.hidden`. Ensuite l'avatar `TabBarProfile` (port de `ProfileSwitcher.tsx` : ouvre le panneau de changement rapide sous lui, `ProfileSwitcherHost(opening: .below)`), puis « Exit Flick Frame » (icône `arrow.down.right.and.arrow.up.left`) si `showsExit` (jamais sur tvOS). tvOS : `.focusSection()`, focus d'entrée sur l'onglet actif (`prefersDefaultFocus`).
- [ ] **Step 3: retour en haut** (port de l'effet `back` de `Shell.tsx`) : sur une page de premier niveau (`Route.isTopLevel`), Retour (tvOS `onExitCommand`, Échap ailleurs) depuis le contenu ramène le focus sur la barre et la page en haut ; depuis la barre sur Home, tvOS laisse le système quitter l'app (pas d'`onExitCommand` consommé).
- [ ] **Step 4: tvOS** : `Shell` affiche `FrameShell` sur tvOS. L'ancien onglet profil disparaît (D4 : l'avatar de la barre le remplace). Les drapeaux DEBUG `-FlickDemoSwitcher` / `-FlickDemoManage` ouvrent le panneau de l'avatar. Mettre à jour `RemoteNavigationTests` : les onglets sont des boutons de la barre (`app.buttons["Settings"]`), plus des onglets système ; ajouter `testTabBarReachesTheProfileAvatar`.
- [ ] **Step 5:** Commit `feat(frame): the Flick Frame tab bar replaces the interim tvOS tabs`.

### Task 5: Flick Frame sur macOS et iPad

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Shell/FrameMode.swift`
- Modify: `Shell/AppModel.swift` (`frame`), `Shell/Shell.swift` (macOS / iPad : `FrameShell` quand `app.frame`), `Shell/Sidebar.swift` (bouton « Flick Frame » au-dessus de Settings, icône `arrow.up.left.and.arrow.down.right`), `Features/Settings/{SettingsView,SettingsSections}.swift` + `Create: Features/Settings/GeneralRows.swift`, `FlickSwift/` (commande de menu macOS)
- Test: `Packages/FlickKit/Tests/FlickUITests/FrameModeTests.swift`

**Interfaces:**
- Consumes: `IntroController` (tâche 3), `FrameShell` (tâche 4), `WindowFullscreen` (lecteur, existant).
- Produces:
  - `AppModel.frame: Bool` (lecture seule) et `func toggleFrame() async`, `func setFrame(_ on: Bool, moveWindow: Bool = true) async` (port de `lib/mode.ts`) ;
  - `enum FrameMode { static func fullscreenSized(cap: Duration = .milliseconds(1500), clock: any Clock<Duration>, changes: AsyncStream<Void>, full: @MainActor () -> Bool) async }` (port de `fullscreenSized`) ;
  - `SettingsSection.general` (premier de la liste, titre « General »), ligne « Start in Flick Frame » (hint « Open full screen in TV mode. ») sur `settings.general.startInMaxiFrame` ; masquée sur tvOS (toujours Flick Frame) et iPhone.

- [ ] **Step 1: tests** (port de `intro.test.ts` avec `ManualClock` des tests existants) : `fullscreenSizedWaitsForTheScreenSize` (résolu seulement quand `full()` devient vrai après un changement), `fullscreenSizedResolvesAtOnceWhenFull`, `fullscreenSizedGivesUpAfterTheCap` (1 499 ms : pas fini ; 1 500 ms : fini). `toggleFrameEntersBehindTheIntro` : `toggleFrame()` depuis faux appelle `intro.play(held: true)`, passe `frame` à vrai, puis `release()`. `closingThePlayerKeepsFrameFullscreen` : avec `frame` vrai, la restauration de `WindowFullscreen` à la fermeture du lecteur garde le plein écran (simuler avec `FakeFullscreenWindow` existant). `generalSectionComesFirst`.
- [ ] **Step 2: `toggleFrame`** = séquence exacte de `mode.ts` : sortie → `setFrame(false)` ; entrée → `intro.play(held: true)`, `await intro.covering()`, `await setFrame(true)`, `await fullscreenSized()`, `await intro.covering()`, `intro.release()`. `setFrame(on, moveWindow:)` : `frame = on`, curseur, puis si `moveWindow` : macOS `NSWindow.toggleFullScreen` sur la fenêtre principale seulement si son état diffère ; iPad : rien côté fenêtre, `FrameShell` masque la barre d'état (`statusBarHidden`) et les surcouches système (`persistentSystemOverlays(.hidden)`).
- [ ] **Step 3: curseur (macOS)** : en Flick Frame, après 2 500 ms sans mouvement réel de la souris, `NSCursor.setHiddenUntilMouseMoves(true)` ; tout mouvement réel relance le minuteur ; une manette le masque aussitôt (tâche 6).
- [ ] **Step 4: points d'entrée** : bouton de la barre latérale « Flick Frame » (entre Collapse Sidebar et Settings, comme `Sidebar.tsx`) ; onglet « Exit Flick Frame » de la barre (tâche 4, `showsExit: true`) ; au lancement si `startInMaxiFrame` (après le premier rendu, sans intro supplémentaire : l'intro de lancement couvre) ; commande de menu macOS « Flick Frame » ⇧⌘F. **Adapté** : la « Menu key » du desktop n'existe pas sur les claviers Apple ; ⇧⌘F et le bouton View des manettes (tâche 6) la remplacent ; iPad compact (Split View) reste en mise en page iPhone même si `frame`.
- [ ] **Step 5:** Commit `feat(frame): Flick Frame on macOS and iPad, Start in Flick Frame`.

### Task 6: `InputRouter`, manettes et section Controls

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Input/{InputAction,InputRouter,GamepadMapper,GamepadInput}.swift`, `Features/Settings/ControlsRows.swift`
- Modify: `Features/Settings/{SettingsView,SettingsSections}.swift` (section `controls`, entre Network & Cache et Notifications & Privacy ; param `keyboard` / `controller` → `controls`), `Shell/RootView.swift` (installe l'entrée), `Features/Player/PlayerScreen.swift` (le lecteur s'abonne au routeur), `FrameTabBar` (action `tab`)
- Test: `Packages/FlickKit/Tests/FlickUITests/{InputRouterTests,GamepadMapperTests}.swift`

**Interfaces:**
- Produces:
  - `enum InputAction: Equatable, Sendable { case move(Direction), activate, back, playPause, seek(seconds: Double), tab(delta: Int), menu }` avec `enum Direction { case up, down, left, right }` ;
  - `@MainActor final class InputRouter { func on(_ handler: @escaping @MainActor (InputAction) -> Bool) -> Token; func dispatch(_ a: InputAction) -> Bool }` (le plus récent d'abord ; `Token` retire à sa libération ou par `cancel()`) ;
  - `struct GamepadSnapshot: Equatable { var dpad, leftStick: (x: Double, y: Double) …; var a, b, start, lb, rb, view: Bool }` et `struct GamepadMapper { init(deadzone: Double, swapConfirm: Bool); mutating func step(_ s: GamepadSnapshot, now: Duration) -> [(InputAction, fallback: InputAction?)] }` (pur : répétition 380 / 110 ms pour les déplacements seulement, A / B échangés si `swapConfirm`, LB → `seek(-10)` repli `tab(-1)`, RB → `seek(10)` repli `tab(1)`, Start → `playPause`, View (`buttonOptions`) → `menu`) ;
  - `GamepadInput` : observe `GCController.didConnect`, lit `extendedGamepad` à chaque `valueChangedHandler`, envoie au routeur ; désactivé si `settings.controller.enabled` est faux.

- [ ] **Step 1: tests** : `latestHandlerWinsAndFallsBack`, `holdingAMoveRepeatsAfter380msThenEvery110ms`, `stickBelowTheDeadZoneIsStill` (0,34 avec zone 0,35 : rien), `swapConfirmExchangesAAndB`, `bumpersSeekInThePlayerAndSwitchTabsElsewhere` (sans gestionnaire `seek`, le repli `tab` part), `viewButtonTogglesFlickFrame` (gestionnaire global `menu` → `app.toggleFrame()`).
- [ ] **Step 2: branchements** : global (`RootView`) : `menu` → `toggleFrame` (hors tvOS), `back` → `router.back()` ; `FrameTabBar` : `tab` → `FrameTabs.step` puis `go` ; lecteur ouvert : `playPause`, `seek`, `back`, `move`, `activate` → `PlayerModel.handle(PlayerKey)` existant (`seek` → `seek(by:)`). Sur tvOS, le routeur ne reçoit que `tab`, `seek` et `menu` des manettes (le système gère déjà déplacements, A, B, Start) ; `menu` y est sans effet.
- [ ] **Step 3: section Controls** : groupe « Keyboard & Remote » (lignes d'information du desktop mot pour mot ; sur tvOS, une seule note « Siri Remote: swipe or press to move, click to open, Menu goes back, Play/Pause plays or pauses. ») ; groupe « Game Controller » avec la note du desktop mot pour mot, « Use game controllers », « Stick dead zone » (curseur 0,1–0,8, pas 0,05, pourcentage), « Swap A and B » (hint « Nintendo-style confirm button. »). Sur tvOS : seule la ligne « Use game controllers » (gâchettes et View), la zone morte et l'échange A / B étant ceux du système (**adapté**).
- [ ] **Step 4:** Commit `feat(input): game controllers and the Controls settings`.

### Task 7: Focus spatial sur macOS et iPad (`nav/spatial`, `Focusable`)

**Files:**
- Create: `Packages/FlickKit/Sources/FlickUI/Input/{SpatialNav,SpatialFocus,KeyboardInput}.swift`
- Modify: `Components/FlickInteractive.swift` (`flickFocusable(activate:)`, lecture du focus virtuel), les 24 sites de `flickFocusable()` (FlickButton, FlickSwitch, MediaCard, PinPad, Segmented, SettingsList, CastRow, LibrariesView, KnownForCard, EpisodesPanel, PlayerMenu, ProfileEditor, ProfilePicker, ProfileSwitcher, ProfileTile, GenreTile, AddPlexView, SettingsView, PhoneTabBar, Sidebar), `Components/FlickDialog.swift` et `Features/Profiles/ProfilePicker.swift` (couches), `Components/FlickTextField.swift` (signale la saisie), `Components/Shelf.swift` et `Components/Page.swift` (défilement vers la cible)
- Test: `Packages/FlickKit/Tests/FlickUITests/{SpatialNavTests,SpatialFocusTests}.swift`

**Interfaces:**
- Consumes: `InputRouter` / `InputAction` (tâche 6).
- Produces:
  - `enum SpatialNav { static func next(from: CGRect, toward: InputAction.Direction, among: [(id: AnyHashable, frame: CGRect)]) -> AnyHashable? }` : port de l'algorithme `center` de Norigin (candidats strictement du côté demandé, distance pondérée axe principal / secondaire, mêmes poids que la source) ;
  - `@MainActor @Observable final class SpatialFocus { private(set) var current: AnyHashable?; private(set) var active: Bool; func register(_ id: AnyHashable, frame: CGRect, layer: Int, activate: @escaping @MainActor () -> Void); func unregister(_ id: AnyHashable); func move(_ d: InputAction.Direction) -> Bool; func activate() -> Bool; func pointerUsed(); var typing: Bool }` ;
  - environnements `\.spatialFocused: Bool`, `\.focusLayer: Int`, `\.scrollTarget: ((AnyHashable) -> Void)?`.

- [ ] **Step 1: tests** : `movesToTheNearestCardOnTheRight`, `ignoresCandidatesBehind`, `prefersTheAlignedRowOverACloserDiagonal` (valeurs tirées des poids Norigin), `onlyTheTopLayerIsReachable` (couche 1 présente : la couche 0 est ignorée ; sans focus, le premier `move` va au premier contrôle de la couche du dessus), `activateCallsTheFocusedAction`, `pointerUseHidesTheVirtualFocus`, `typingInATextFieldKeepsKeys` (avec `typing`, `move(.left)` et `activate` rendent faux et ne changent rien).
- [ ] **Step 2: moteur** : macOS et iOS seulement (`#if !os(tvOS)` : sur tvOS `flickFocusable(activate:)` = `flickFocusable()`). La cible enregistre son cadre (`onGeometryChange` en `.global`), sa couche et son action ; `isEnabled == false` la retire. `FlickInteractive` / `FlickFocusHover` : `active = isFocused || hovering || spatialFocused`. Le focus virtuel ne s'affiche que si `active` (une touche ou une manette) ; un mouvement de pointeur ou un toucher le masque (`pointerUsed`, modalité `pointer` du desktop). `FlickDialog` et le sélecteur de profils montent `\.focusLayer` d'un cran. Une cible qui devient courante demande `scrollTarget` (fourni par les `ScrollViewReader` de `Shelf` et `Page`) pour se montrer, sans animation si Réduire les animations.
- [ ] **Step 3: clavier** (`KeyboardInput`, via `GCKeyboard.coalesced`) : flèches → `move`, Retour → `activate`, Espace → `playPause` puis repli `activate`, répétition plafonnée à 70 ms. Rien quand `typing` (un `FlickTextField` focalisé) ou quand ⌘ / ⌥ / ⌃ est enfoncé. Échap reste aux commandes existantes (`BackCommands`) ; le lecteur garde sa propre entrée clavier (`PlayerInput`) : le moteur ne route rien au clavier pendant la lecture.
- [ ] **Step 4:** Commit `feat(nav): spatial focus for keyboards and controllers on macOS and iPad`.

### Task 8: Ajout d'un serveur Plex sur tvOS

**Files:**
- Modify: `Packages/FlickKit/Sources/FlickProviders/Plex/PlexAuth.swift` (`startPin(strong: Bool = true)`), `Features/Servers/{AddPlexFlow,AddPlexView}.swift`
- Create: `Packages/FlickKit/Sources/FlickUI/Components/QRCode.swift`
- Test: `Packages/FlickKit/Tests/FlickProvidersTests/PlexAuthTests.swift` (ou le fichier existant des PIN), `FlickUITests/AddPlexFlowTests.swift`

- [ ] **Step 1: tests** : `shortPinOmitsStrong` (la requête `POST api/v2/pins` n'a pas `strong=true` quand `strong: false`) ; `tvOSFlowNeverOpensABrowser` (le modèle construit avec `opensBrowser: false` n'appelle jamais `openURL`).
- [ ] **Step 2:** sur tvOS, PIN court (`strong: false`, 4 caractères) ; l'écran d'attente dit « On another device, go to plex.tv/link and enter this code: » puis le code en grand (`CodeBadge`), avec un QR code de `https://plex.tv/link` (`CIQRCodeGenerator`, rendu net `interpolation(.none)`, 240 pt × échelle). Ailleurs rien ne change. Registre : ligne `auth.rs` tvOS → `adapted`.
- [ ] **Step 3:** Commit `feat(servers): add a Plex server from the Apple TV with a short code`.

### Task 9: tvOS — points reportés et tests d'interface

**Files:**
- Modify: `Features/Detail/DetailView.swift` (Lecture reprend le focus au retour du lecteur), `Shell/Shell.swift` `RouteStack` (une page poussée prend le focus sur son premier contrôle au lieu de la barre), `FlickTVUITests/RemoteNavigationTests.swift`

- [ ] **Step 1:** au retour du lecteur, le bouton Play / Resume de la fiche reprend le focus (`remembersRemoteFocus` sur l'action principale, déclenché par `router.player == nil`).
- [ ] **Step 2:** une page poussée (fiche, grille, personne, genre) donne le focus à son premier contrôle (`takesRemoteFocusOnAppear` sur le premier contrôle de `Page`, ou `defaultFocus` de la section contenu), pas à la barre.
- [ ] **Step 3:** tests d'interface ajoutés (lancés avec `-FlickNoIntro`) : `testIntroIsSkippedInUITests`, `testPersonPageFromCast`, `testSearchTypesAndOpensAResult`, `testFavouritesTab`, `testBackOnTopLevelReturnsToTheTabBar`.
- [ ] **Step 4:** Commit `fix(tvos): focus after the player and on pushed pages; UI tests for Flick Frame`.

### Task 10: Registre et passation

- [ ] **Step 1:** `docs/parity.md` : chaque ligne du chantier 4 passe à `ported` / `adapted (raison)` avec ses chemins Swift ; vérifier `awk -F'|' '$4 ~ /^ *4 *$/ && $5 ~ /todo/' docs/parity.md` vide. Lignes `adapted` : flou de mouvement isotrope (intro), Menu key (⇧⌘F, bouton View), réglages de manette tvOS (système), Plex tvOS (PIN court + QR), `set_fullscreen` (`NSWindow.toggleFullScreen`, iPad sans fenêtre).
- [ ] **Step 2:** `docs/HANDOFF.md` : état du chantier 4, décisions R-C4-x, liste « à compiler et vérifier sur le Mac » (tout le chantier), vérifications de l'auteur sur appareils (intro, échelle tvOS, barre, manette Xbox / DualSense sur Mac et iPad).
- [ ] **Step 3:** Commit `docs: parity ledger and handoff after chantier 4`.
