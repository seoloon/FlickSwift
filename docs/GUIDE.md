# Le guide de Flick : tester, construire, envoyer chez Apple

> Écrit le 2026-11-29 pour que tu puisses tout faire seul, sans Claude.
> Chaque étape dit **quoi taper**, **ce que tu dois voir** et **quoi faire si ça rate**.
> Tout se passe **sur le Mac** : le PC n'a pas les outils d'Apple.

---

## 0. Les mots à connaître

| Mot | Ce que ça veut dire, en simple |
|---|---|
| **Terminal** | La fenêtre où on tape des commandes (Applications › Utilitaires › Terminal). |
| **Le dossier du projet** | `/Users/seoloon/Documents/FlickSwift`. Toutes les commandes se tapent depuis là. |
| **Simulateur** | Un faux iPhone, iPad ou Apple TV qui tourne dans une fenêtre du Mac. |
| **DeviceHub** | L'app d'Xcode 27 qui affiche les simulateurs (l'ancienne « Simulator »). |
| **Build** | L'app fabriquée à partir du code. Chaque envoi chez Apple a un **numéro de build** qui monte toujours : 5, 6, 7… |
| **Version** | Le nom affiché : **0.1.0**. On reste en 0.1.x tant que tu n'as pas décidé autre chose. **Jamais 1.0** sans ta décision. |
| **TestFlight** | L'app d'Apple qui installe les builds de test sur tes vrais appareils. |
| **Vert / rouge** | Vert : tous les tests passent. Rouge : au moins un test échoue (le message dit lequel). |

---

## 1. Avant de commencer (à chaque fois)

1. Ouvre **Terminal**.
2. Va dans le dossier du projet et récupère la dernière version du code :

   ```sh
   cd /Users/seoloon/Documents/FlickSwift
   git switch main
   git pull
   ```

   ✅ Tu dois voir `Already up to date.` ou une liste de fichiers mis à jour.
   ❌ Si Git parle de « conflict » ou de « local changes » : tape `git status` et lis ce qu'il dit ; dans le doute, ne force rien.

3. Regarde la place libre sur le disque (le Mac a un petit disque) :

   ```sh
   df -h /
   ```

   Regarde la colonne **Avail**. Il faut **au moins 10 Gi** pour construire et **8 Gi** pour envoyer. Sinon, va au §7 « Faire de la place ».

---

## 2. Lancer l'app pour la regarder

### 2.1 Sur le Mac

```sh
scripts/run.sh mac
```

✅ Après quelques minutes la première fois (moins ensuite), Flick s'ouvre.

### 2.2 Sur un simulateur (iPhone, iPad, Apple TV)

```sh
scripts/run.sh iphone
scripts/run.sh ipad
scripts/run.sh tv
```

✅ DeviceHub s'ouvre et Flick démarre dans le faux appareil.

- **Pour voir la fenêtre des simulateurs sans rien lancer** : `open /Applications/Xcode.app/Contents/Applications/DeviceHub.app`
  (ou, Xcode ouvert : menu **Xcode › Open Developer Tool › DeviceHub**).
- **Apple TV** : le clavier du Mac sert de télécommande quand la fenêtre du simulateur est au premier plan : flèches pour bouger, Entrée pour cliquer, Échap pour Menu. DeviceHub peut aussi afficher une télécommande à l'écran.
- **Relancer sans tout reconstruire** (beaucoup plus rapide) : mets `NOBUILD=1` devant, par exemple `NOBUILD=1 scripts/run.sh tv`.

### 2.3 Lancer une démo (sans serveur)

Tout ce que tu ajoutes après la plateforme est envoyé à l'app. Ces réglages de démo existent seulement dans les builds de test (Debug). Ils **n'écrivent jamais** tes vrais réglages.

```sh
scripts/run.sh tv -FlickNoIntro -FlickDemo                     # Home de démo
scripts/run.sh tv -FlickNoIntro -FlickDemo -FlickDemoDetail     # la page d'un film
scripts/run.sh tv -FlickNoIntro -FlickDemo -FlickDemoSeries     # une série, saisons et épisodes
scripts/run.sh iphone -FlickNoIntro -FlickDemoProfiles          # « Who's watching? »
scripts/run.sh ipad -FlickNoIntro -FlickDemoWatch               # Watch Together
scripts/run.sh mac -FlickNoIntro -FlickDemoSettings playback    # Settings › Playback
```

Autres réglages utiles : `-FlickDemoSearch`, `-FlickDemoSearchResults <mot>`, `-FlickDemoLibraries`, `-FlickDemoMovies`, `-FlickDemoFavorites`, `-FlickDemoDownloads` (pas sur TV), `-FlickDemoAdmin`, `-FlickDemoDiagnostics`, `-FlickDemoPerson`, `-FlickDemoFrame` (ouvre en Flick Frame, iPad / Mac).

### 2.4 La vitrine (les vrais films Blender, pour les captures ou pour montrer l'app)

Les images et le film sont **seulement sur ce Mac**, dans `.superpowers/showcase/`.
Ajoute `-FlickShowcase` suivi du chemin **complet** du dossier, puis une démo :

```sh
S=/Users/seoloon/Documents/FlickSwift/.superpowers/showcase
SIM="Flick Capture iPhone" scripts/run.sh iphone -FlickNoIntro -FlickShowcase $S -FlickDemo
SIM="Flick Capture iPad"   scripts/run.sh ipad   -FlickNoIntro -FlickShowcase $S -FlickDemo -FlickDemoFrame
SIM="Flick UITest TV"      scripts/run.sh tv     -FlickNoIntro -FlickShowcase $S -FlickDemoPlayer -FlickDemoPlayerAt 300
```

Les trois simulateurs « Flick Capture iPhone », « Flick Capture iPad » et « Flick UITest TV » sont **les tiens pour la vitrine et les tests** : on les garde. Les autres simulateurs sont tes simulateurs personnels.

Les captures de la vitrine déjà prises sont dans `.superpowers/screenshots/showcase/`. L'Apple TV est complète (3840 × 2160, prises par `FlickTVUITests/ShowcaseShots.swift`). Il n'y a qu'une partie de l'iPhone (prises avant les derniers correctifs, à vérifier), et rien encore pour l'iPad et le Mac.
Pour refaire celles de l'Apple TV en une commande (le focus est placé tout seul) :

```sh
TEST_RUNNER_FLICK_SHOWCASE=/Users/seoloon/Documents/FlickSwift/.superpowers/showcase \
TEST_RUNNER_FLICK_UITEST_SHOTS=/Users/seoloon/Documents/FlickSwift/.superpowers/screenshots/showcase/appletv-4k \
xcodebuild test -project FlickSwift.xcodeproj -scheme FlickTVUITests -only-testing:FlickTVUITests/ShowcaseShots \
  -destination 'platform=tvOS Simulator,name=Flick UITest TV' \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/FlickSwift-run CODE_SIGNING_ALLOWED=NO
```

**Prendre une capture d'écran d'un simulateur** (taille réelle, prête pour l'App Store) :

```sh
xcrun simctl io "Flick Capture iPhone" screenshot ~/Desktop/capture.png
```

Pour une barre d'état propre sur iPhone / iPad (9:41, batterie pleine), avant les captures :
`xcrun simctl status_bar "Flick Capture iPhone" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3`
puis, après, `xcrun simctl status_bar "Flick Capture iPhone" clear`.

---

## 3. Tester (vérifier que rien n'est cassé)

Fais-le **avant chaque envoi chez Apple**. Les trois parties sont indépendantes.

### 3.1 Les tests automatiques du code (le plus important)

```sh
scripts/test.sh
```

⏱ Une à trois minutes.
✅ Plusieurs lignes `✔ Test run with … tests … passed`, et aucune ligne qui commence par `✘`.
❌ Une ligne `✘ Test <nom> … failed` : c'est ce test qui casse. Relance une fois (certains tests sont sensibles au temps quand le Mac est très occupé). S'il échoue encore, ne l'envoie pas chez Apple et note son nom pour Claude.

Pour lancer aussi les tests du lecteur vidéo (plus longs) : `FLICK_MPV_TESTS=1 scripts/test.sh`.

### 3.2 Compiler les trois plateformes

```sh
scripts/build-all.sh
```

⏱ 10 à 20 minutes la première fois.
✅ Trois fois `** BUILD SUCCEEDED **` (iOS, tvOS, macOS).
❌ `** BUILD FAILED **` : les lignes avec `error:` juste au-dessus disent quel fichier et quelle ligne posent problème.

### 3.3 Les tests de la télécommande Apple TV (facultatif, long)

Ils pilotent l'app sur le simulateur « Flick UITest TV » comme une vraie télécommande.

```sh
xcodebuild test -project FlickSwift.xcodeproj -scheme FlickTVUITests \
  -destination 'platform=tvOS Simulator,name=Flick UITest TV' \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/FlickSwift-run \
  CODE_SIGNING_ALLOWED=NO 2>&1 | grep -E "Test Case .*(passed|failed)|TEST (SUCCEEDED|FAILED)"
```

⏱ 15 à 25 minutes. Pendant ce temps, **ne touche pas au simulateur**.
✅ Une ligne `passed` par test (29 aujourd'hui), puis `** TEST SUCCEEDED **`.
❌ Un test `failed` : relance-le une fois. Le simulateur est parfois lent au premier test. S'il échoue encore, note son nom.

### 3.4 Tester sur tes vrais appareils

1. Installe **TestFlight** depuis l'App Store sur l'iPhone, l'iPad et l'Apple TV ; sur le Mac aussi.
2. Ouvre TestFlight, choisis **Flick** et touche **Installer** (ou **Mettre à jour**).
3. Vérifie ce qu'un simulateur ne sait pas faire. La liste détaillée est dans `docs/MAC-CHECKLIST.md`, parties A3 et B2 ; en voici l'essentiel :
   - **Apple TV, Siri Remote** : pendant une lecture, glisser le doigt sur le pavé fait avancer ou reculer dans le temps (une bulle d'heure apparaît) ; un clic sur le bord gauche ou droit fait ±10 s ; un clic au centre fait pause ; « bas » sur la barre ouvre le panneau Info / Audio / Subtitles / Playback.
   - **iPhone** :
     - double-toucher à droite ou à gauche de la vidéo fait +10 s ou −10 s, et ça s'additionne si tu recommences vite ;
     - pincer la vidéo la fait remplir l'écran ;
     - glisser depuis le bord gauche revient à la page d'avant ;
     - tirer une page vers le bas la recharge ;
     - les boîtes de dialogue arrivent par le bas et se ferment en les glissant ;
     - tu sens de petites vibrations quand tu changes un réglage.
   - **Mac** : les menus Go, View et Playback, et les raccourcis : ⌘1 Home, ⌘F Search, ⌘[ retour, ⌘← / ⌘→ ±10 s, ⌘↑ / ⌘↓ volume.
4. Si quelque chose cloche : note **l'appareil**, **l'écran**, **ce que tu as fait** et **ce qui s'est passé**. Une capture ou une petite vidéo aide beaucoup.

---

## 4. Envoyer une nouvelle version chez Apple (TestFlight)

Une seule commande fait tout. Choisis le **numéro de build suivant** : le dernier envoyé est le **6**, donc le prochain est le **7**.

### 4.1 Avant

- Tu es sur `main`, avec tout commité (`git status` doit dire `nothing to commit, working tree clean`).
- Les tests du §3.1 sont verts, et le §3.2 aussi si le code a beaucoup changé.
- Il y a au moins 8 Gi libres (`df -h /`).

### 4.2 La commande

```sh
scripts/release.sh 7
```

Pour changer aussi la version affichée (par exemple 0.1.1) :

```sh
scripts/release.sh 7 0.1.1
```

### 4.3 Ce qui se passe, dans l'ordre

1. **Les vérifications** : bonne branche, rien en attente, assez de place, numéro plus grand que le dernier, pas de 1.0. Si l'une rate, le script s'arrête avec `STOP:` et dit pourquoi. Rien n'est cassé.
2. **Le numéro est changé et commité** (`build: 0.1.0 (7)`).
3. **Les archives** iOS, tvOS et macOS (5 à 15 minutes chacune la première fois).
4. **Les exports** signés pour l'App Store.
5. **La question** : `Send Flick 0.1.0 (7) to TestFlight now? [y/N]`. Tape **`y`** puis Entrée pour envoyer. Si tu tapes autre chose, rien ne part, et `git reset --hard HEAD~1` annule le commit du numéro.
6. **Les envois** chez Apple, un par plateforme.
7. **Le tag** `v0.1.0-b7` est posé, puis tout est poussé sur GitHub.

✅ La dernière ligne dit `done: 0.1.0 (7) sent, tag v0.1.0-b7 pushed.`
Apple t'envoie un e-mail quand chaque build est prête (10 à 30 minutes). Elle apparaît alors dans TestFlight.

### 4.4 Si ça rate

| Message | Ce que ça veut dire | Quoi faire |
|---|---|---|
| `STOP: uncommitted changes` | Des fichiers modifiés ne sont pas commités. | `git status`, puis commite (`git add -A && git commit -m "…"`) ou range-les (`git stash`). |
| `STOP: the build number must be greater than …` | Ce numéro a déjà servi. | Prends le numéro suivant. |
| `STOP: only N GB free` | Il manque de la place. | §7. |
| `archive … failed` | Le code ne compile pas en Release. | Lis les lignes `error:` affichées, ou le fichier `.log` indiqué. |
| `export … failed`, avec « No profiles » ou « certificate » | Le certificat ou un profil de l'ami a expiré ou manque. | **Ne crée rien toi-même sur le compte de l'ami** : demande-lui de renouveler le profil « Flick … App Store » ou le certificat « Apple Distribution », puis installe-le (double-clic sur le fichier). |
| `upload … failed`, avec « bundle version must be higher » | Apple a déjà reçu ce numéro. | `git reset --hard HEAD~1`, puis relance avec un numéro plus grand. |
| `upload … failed`, avec « authentication » ou « API key » | La clé d'envoi ne marche plus. | Vérifie que `AppleDev/upload.env` et le fichier `.p8` existent ; sinon, il faut une nouvelle clé App Store Connect. |

Les archives et les journaux sont rangés dans `~/Library/Developer/Xcode/Archives/Flick-<version>-<build>/`.

### 4.5 Après l'envoi

1. Attends l'e-mail d'Apple (« … has completed processing »).
2. Dans **App Store Connect › Flick › TestFlight**, la build apparaît. Si Apple pose la question du chiffrement (« Export Compliance »), réponds comme pour les builds précédentes.
3. Mets à jour Flick dans TestFlight sur tes appareils, puis teste (§3.4).
4. Note dans `docs/HANDOFF.md`, en haut, la build envoyée et ce que tu as vu.

---

## 5. Les fichiers secrets (ne jamais les mettre sur GitHub)

- `AppleDev/` : la clé d'envoi (`.p8`), les certificats, les profils et `upload.env`. Ce dossier est **ignoré par Git** : il reste sur le Mac.
- `.env.local` : l'adresse et les identifiants du serveur Jellyfin de test.
- `.superpowers/showcase/` : les images et le film de la vitrine (trop gros pour Git, licences à part).

Si un jour `git status` montre un de ces fichiers, **ne le commite pas**.

---

## 6. Le compte Apple de ton ami

L'équipe Apple (G7UL7XV2ZF) est celle de ton ami. **Ne crée, ne révoque et ne modifie rien** sur ce compte (certificats, identifiants, appareils), sauf avec lui. Le script n'utilise que ce qui existe déjà.

La cible **Top Shelf** (les titres de Flick en haut de l'écran d'accueil de l'Apple TV) attend ton accord et une démarche sur ce compte (`docs/MAC-CHECKLIST.md` A4).

---

## 7. Faire de la place sur le disque

Tout ce qui suit **se refabrique tout seul** : le supprimer ne casse rien, la prochaine compilation sera juste plus longue.

```sh
rm -rf ~/Library/Developer/Xcode/DerivedData/*        # les caches de compilation (plusieurs Go)
rm -rf ~/Library/Caches/org.swift.swiftpm             # le cache des paquets Swift
xcrun simctl delete unavailable                        # les simulateurs d'anciennes versions
```

Et à la main, de temps en temps :

- les **vieilles archives** dans `~/Library/Developer/Xcode/Archives/` : garde seulement les deux dernières ;
- **Xcode ouvert** refait son propre cache après chaque changement de branche. Ferme-le quand tu n'en as pas besoin.

Les démos ne laissent plus de traces : chaque lancement d'une démo efface les dossiers `Flick-Demo-…` laissés par les lancements d'avant (avant ce correctif, ils avaient fait grossir le simulateur TV de 10 Go).

Ne supprime **jamais** : `AppleDev/`, `.superpowers/showcase/`, le dossier du projet, et les trois simulateurs Flick (`Flick Capture iPhone`, `Flick Capture iPad`, `Flick UITest TV`).

---

## 8. L'aide-mémoire

```sh
cd /Users/seoloon/Documents/FlickSwift && git pull     # toujours en premier
df -h /                                                # la place libre
scripts/run.sh tv -FlickNoIntro -FlickDemo             # regarder l'app (mac / iphone / ipad / tv)
scripts/test.sh                                        # tests du code (doit être vert)
scripts/build-all.sh                                   # compile iOS + tvOS + macOS
scripts/release.sh 7                                   # envoie la build 7 chez Apple (répondre y)
```

Où en est le projet, ce qui a été décidé, ce qui reste : `docs/HANDOFF.md` (commence par le haut).
