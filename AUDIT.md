# Audit PlanetariumWatch : Monkey C et astronomie

*Audit du 2026-12-09. Il porte sur la version 1.3.2 (`03fca3c`) et vérifie l'audit partiel de Mistral, resté non commité dans le checkout principal.*

Méthode : chaque constante et chaque formule ont été recalculées. Les résultats ont été comparés à des **événements astronomiques observés** : transits de Mercure, conjonctions inférieures de Vénus, oppositions de Mars, Jupiter et Saturne, éclipses solaires et lunaires. La compilation utilise le SDK Connect IQ 8.4.0 en typage strict (`-l 3`). Les tests ont été exécutés dans le simulateur (fr965).

---

## 1. Verdict global et synthèse

| Critère | v1.3.2 (origine) | Après le passage Mistral | Après cette correction |
|---|---|---|---|
| Validité scientifique | **Invalide** | **Erreurs majeures** | **Valide** |
| Fiabilité numérique | Fragile aux limites | Fragile aux limites | **Robuste** |
| Qualité d'architecture | Critique | À refactoriser | **Production-ready** |
| Typage strict (`-l 3`) | 55 erreurs | 19 erreurs | **0 erreur, 0 avertissement de code** |
| Tests unitaires | aucun | 8/9 (1 en erreur) | **12/12** |

**Résumé exécutif**

- **v1.3.2 :** les planètes n'avaient aucune position réelle. On prenait une fraction de la période sidérale depuis 1970, avec des décalages arbitraires de 0 à 200 jours, et elles tournaient dans le mauvais sens. La phase lunaire pouvait être fausse de plus d'un jour.
- **Mistral :** il a bien identifié le problème et a eu le bon réflexe d'architecture (un modèle pur avec le temps injecté). Mais il s'est arrêté à la *longitude moyenne*, ce qui laisse jusqu'à **24° d'erreur pour Mercure** et **11° pour Mars**. Ses promesses de précision étaient fausses, l'un de ses tests échouait et son `onPartialUpdate` reposait sur une affirmation inexacte.
- **Cette correction :** les planètes utilisent maintenant un **solveur de Kepler** sur les éléments JPL, à moins de 0,15° des événements observés. La phase lunaire suit **Meeus 48.4**, à moins de 0,5 h des éclipses. Le code est séparé en couches pures (physique, géométrie, rendu), typé strictement, protégé contre le marquage AMOLED et couvert par 12 tests ancrés sur des observations.

---

## 2. Anomalies et risques

Les anomalies sont classées par criticité. L'origine est indiquée entre parenthèses : **[H]** pour v1.3.2, **[M]** pour le passage Mistral.

### [CRITIQUE]

**C1. Positions planétaires sans fondement physique [H]**
- *Localisation :* `PlanetaryCalculations.calculatePlanetAngle()` et `getPlanetData()` (`:offset` de 0, 50, 100, 150 et 200 jours).
- *Diagnostic :* angle = `frac((t_unix/86400 + offset) / période) · 2π`. L'origine des temps (1970-01-01) n'est pas une époque orbitale, et les décalages sont arbitraires. Le sens est horaire à l'écran (y vers le bas), alors que les planètes tournent dans le sens direct (antihoraire vu du pôle nord de l'écliptique).
- *Impact :* positions aléatoires, de 0 à 180° d'erreur. Le « planétarium » ne montre pas le ciel.
- *Correction :* longitude héliocentrique vraie à partir des éléments képlériens JPL. Le calcul passe par l'équation de Kepler, l'anomalie vraie et la projection sur l'écliptique. Projection antihoraire à l'écran.

**C2. Le modèle à longitude moyenne reste faux de 6 à 24° [M]**
- *Localisation :* Mistral, `SolarSystemModel.mc` (`Planet.meanLongitudeDeg`), commentaire l. 54-55 « *Précision attendue : quelques degrés* ».
- *Diagnostic :* ignorer l'excentricité revient à omettre l'équation du centre, dont l'amplitude vaut ≈ 2e rad. Écart maximal mesuré sur 2020-2035 face au modèle de Kepler : **Mercure 23,9°, Mars 10,9°, Saturne 5,9°, Jupiter 5,6°**, Vénus 0,8°. Écarts à la Terre aux événements observés : transit de Mercure 2016 **−12,9°**, opposition de Mars 2022 **−10,8°**, opposition de Saturne 2025 **+6,1°**. Le modèle de Kepler donne moins de 0,15° partout.
- *Impact :* jusqu'à ~18 px de décalage sur l'écran. Les configurations (oppositions, conjonctions) sont fausses à l'écran.
- *Correction :* `Astronomy.heliocentricLongitude()`. Son coût est négligeable : 5 planètes, 3 itérations de Newton, une fois par minute grâce au cache.

### [MAJEUR]

**M1. Phase lunaire fausse jusqu'à ~28 h [H]**
- *Localisation :* `drawMoonPhase()`, calcul du jour julien (l. 479-497).
- *Diagnostic :* trois biais s'additionnent.
  1. Le jour julien est calculé à **0 h de la date civile locale**, sans l'heure ni le fuseau : jusqu'à 24 h d'erreur.
  2. En Float32, un nombre d'ordre 2,4·10⁶ a un pas (ulp) de **0,25 jour**. Le littéral `2451550.1` devient donc `2451550.0`, soit 2000-01-06 12:00 UT, alors que la nouvelle lune de référence est le 2000-01-06 à 18:14 UT (≈ 6 h d'écart).
  3. Le modèle à mois synodique moyen ajoute ±17 h (voir M2).
- *Impact :* mesuré aux éclipses : **−28 h** (2017-08-21), −25,5 h (2026-08-12). Un croissant peut apparaître ou disparaître un jour trop tôt.
- *Correction :* temps UNIX UTC injecté et élongation vraie (voir M2).

**M2. Le mois synodique moyen garde ±17 h d'erreur, et la promesse « < 2 min » est fausse [M]**
- *Localisation :* Mistral, `SolarSystemModel.lunarPhase()` et son commentaire l. 125-127.
- *Diagnostic :* la soustraction d'entiers rend la précision **numérique** excellente. Mais le modèle **physique** (phase = temps / mois moyen) ignore les équations du centre de la Lune (6,29°) et du Soleil (2,10°), l'évection (1,27°) et la variation (0,66°). Écart mesuré aux éclipses : −15,8 h, −16,6 h, +8,7 h. Écart maximal sur 2020-2030 : 23,5 h.
- *Impact :* jusqu'à ~10 % du disque mal éclairé près des quartiers.
- *Correction :* élongation vraie = D + 6,289 sin M′ − 2,100 sin M + 1,274 sin(2D−M′) + 0,658 sin 2D + 0,214 sin 2M′ + 0,110 sin D (Meeus, éq. 48.4, arguments du ch. 47). Erreur mesurée de 0,0 à 0,4 h. Les tests dans le simulateur donnent au plus 0,00051 cycle, soit environ 22 min.

**M3. `screenPosition()` renvoie des Float sous un type `Array<Number>` [M]**
- *Localisation :* Mistral, `SolarSystemModel.screenPosition()`.
- *Diagnostic :* `Math.round()` renvoie un `Numeric` du **même type** que son argument, donc un Float. Le compilateur strict le refuse.
- *Impact :* `testScreenPositionReturnsIntegers` échoue dans le simulateur (**ERROR, 8/9**). Le contrat de type est mensonger.
- *Correction :* `Math.round(x).toNumber()` dans `DialGeometry.polarToScreen()`.

**M4. `onPartialUpdate()` justifié par une affirmation fausse [M]**
- *Localisation :* Mistral, `PlanetariumWatchView.onPartialUpdate()`.
- *Diagnostic :* Mistral affirme que sans ce code « l'heure resterait figée en veille ». C'est faux. La documentation du SDK 8.4 dit qu'en Always-On AMOLED, *« the watch face will only update every minute »* via `onUpdate()`, et que `onPartialUpdate` *« is no longer allowed »* sur AMOLED. Les 18 cibles du manifeste sont toutes AMOLED. Sur un appareil MIP, un redessin complet à chaque seconde dépasserait le budget de 20 ms.
- *Impact :* code mort sur les cibles actuelles, et risque de dépassement du budget si une cible MIP est ajoutée.
- *Correction :* méthode supprimée.

**M5. Aucune protection contre le marquage AMOLED en veille [H, non vu par M]**
- *Localisation :* `drawNebulaSleepMode()`.
- *Diagnostic :* les 200 étoiles et les chiffres restent aux mêmes pixels toute la nuit. Garmin recommande de déplacer les éléments statiques « *up to four pixels in any direction every minute* ». La règle des 3 minutes s'appliquait au Venu d'origine.
- *Impact :* usure de la dalle. Le cadran pourrait aussi échouer à une revue sur le Connect IQ Store.
- *Correction :* `DialGeometry.burnInOffset()`, un cycle de 9 positions espacées de 4 px qui change à chaque minute (testé sur 1 440 minutes).

**M6. `fillEllipse()` mal appelé (Grande Tache Rouge) [H] ; la correction de Mistral réduit le dessin [M]**
- *Diagnostic :* l'API attend `fillEllipse(xCentre, yCentre, demiAxeX, demiAxeY)`. Le code d'origine passait le coin supérieur gauche et les dimensions complètes. Le diagnostic de Mistral est juste, mais sa correction divise les demi-axes par deux : la tache passe de 5×2 px (taille validée visuellement en 1.0.3) à 3×1 px.
- *Correction :* centre correct, demi-axes conservés (`size/2`, `size/5`).

### [MINEUR]

| # | Origine | Localisation | Diagnostic | Correction |
|---|---|---|---|---|
| m1 | H, M | `Application.getApp().getProperty()` | API dépréciée (avertissement du compilateur), relue 3 fois par trame, sans protection contre une clé absente | `Properties.getValue()` dans un `try/catch`, mis en cache, rechargé par `onSettingsChanged()` |
| m2 | H | `today.month` | Typé `Number or String` : erreur en typage strict | Cast `as Number` + garde [1, 12] |
| m3 | H | imports | `Toybox.Application` et `Toybox.Time` non importés ; `ActivityMonitor` importé mais inutile | Imports explicites |
| m4 | H | `drawArc`, `drawStar`, mode veille, dictionnaires de planètes | Paramètres non typés et valeurs `Any` (55 erreurs en `-l 3`) | Typage complet |
| m5 | H, M | `drawShootingStar` / `drawHourIndicator` | Formule d'angle 24 h dupliquée. Mistral a créé `angle24h()` mais ne l'utilise pas dans `drawShootingStar` | Source unique `DialGeometry.angle24h()` |
| m6 | M | `Planet` | Mélange la physique (L₀, n) et le rendu (orbite, taille, couleur), alors que Mistral lui-même les qualifie de « constantes de VUE » | Éléments orbitaux dans `Astronomy`, styles dans la vue |
| m7 | H, M | `planet[:name].equals("Saturn")` | Comparaison de chaînes à chaque trame | Énumération `Astronomy.PlanetId` |
| m8 | M | `ModelException` dans le constructeur de `Planet` | Valide à l'exécution des constantes ; une exception non attrapée fait planter le cadran | Validation déplacée dans les tests |
| m9 | M | Constantes Mistral | L₀ tirés d'une table plus ancienne ; mouvement moyen de Saturne faux (0,03344423 au lieu de 0,03347005 °/j, soit −0,25° en 2026) et de Mars (−0,12°) | Table 1 JPL (Standish) recopiée telle quelle |
| m10 | M | Commentaire de `REF_NEW_MOON` | « JD 2451550.1 = 2000-01-05 21:36 UT » est faux : c'est le **2000-01-06 14:24 UT** (l'écart de 3,8 h annoncé est juste) | Constante supprimée |
| m11 | M | Test `testLunarPhasePeriodic` | Écart non circulaire : `|0 − 0,99999|` échoue au moindre arrondi. Il ne passe que par chance | `TestSupport.phaseDistance()` circulaire |
| m12 | M | Tests | Aucune référence externe : un modèle physiquement faux passe tous les tests | Tests ancrés sur 10 événements planétaires et 6 éclipses |
| m13 | H | Calculs | `Time.now()` et `Gregorian.info()` appelés plusieurs fois par trame (incohérence possible à une frontière de minute) | Un seul instant par trame ; cache astronomique par minute |
| m14 | M | `strings.xml` | `AppName` renommé en « EventHorizon », hors du périmètre de l'audit | **Non repris** (à confirmer par l'auteur) |
| m15 | H | Dépôt | `bin/` (`.prg`, `.mir`, debug XML) et `.DS_Store` sont versionnés | Recommandé : `.gitignore` + `git rm -r --cached bin .DS_Store` (non appliqué) |
| m16 | H | `Time.now().value()` | `Number` 32 bits : débordement en 2038 (contrainte de l'API Garmin). Table JPL valable de 1800 à 2050 | Documenté ; aucune action possible côté application |
| m17 | H | Lune | Dessinée comme vue de l'hémisphère nord (croissant éclairé à droite) | Réglage « Southern hemisphere » ajouté après l'audit (`DialGeometry.moonLitOnRight`, testé) |

---

## 3. Code corrigé, refactorisé et tests

### Architecture

```
source/
├── Astronomy.mc          PHYSIQUE pure : éléments JPL, solveur de Kepler,
│                         longitude héliocentrique vraie, phase lunaire (Meeus)
├── DialGeometry.mc       GÉOMÉTRIE pure : temps → angle 24 h, polaire → pixels,
│                         projection écliptique, décalage anti-marquage
├── PlanetariumWatchView  RENDU seul : styles, cache par minute, réglages
├── PlanetariumWatchApp   cycle de vie + onSettingsChanged()
└── AstronomyTests.mc     12 tests (:test), exclus des builds normaux
```

Les modules `Astronomy` et `DialGeometry` n'importent que `Toybox.Lang` et `Toybox.Math`. L'instant y est injecté en secondes UNIX (UTC). Tout y est déterministe et testable sans affichage.

### Précision numérique (Float32)

- `t − J2000` est une soustraction d'entiers 32 bits, donc exacte. La division donne une erreur de l'ordre de 0,001 jour.
- La longitude moyenne de Mercure atteint ~40 000° en 2026, soit un pas (ulp) de 0,004°. Tous les angles sont réduits modulo 360° avant la trigonométrie.
- Le solveur de Kepler est borné à 8 itérations, avec arrêt à 2·10⁻⁶ rad. Il termine toujours.
- Écart mesuré entre Float32 (simulateur) et double précision (Python) : **≤ 0,0015°**.

### Résultats des tests (simulateur fr965, SDK 8.4.0)

```
testNormalizeDegrees                      PASS
testKeplerCircularOrbit                   PASS
testKeplerResidualMercury                 PASS   résidu < 1e-5 rad, e = 0,2056
testHeliocentricLongitudeFloat32Accuracy  PASS   ≤ 0,0015° vs double précision
testPlanetsAlignWithEarthAtObservedEvents PASS   10 événements, écart ≤ 0,14°
testHeliocentricLongitudeRange            PASS   1990-2050
testLunarPhaseAtObservedEclipses          PASS   6 éclipses, ≤ 0,00051 cycle (≈ 22 min)
testLunarPhaseRangeAndDailyProgress       PASS
testEclipticToScreenIsCounterClockwise    PASS
testScreenCoordinatesAreIntegers          PASS
testAngle24h                              PASS   inversion 12 h en haut comprise
testBurnInOffsetMovesEveryMinute          PASS   1 440 minutes, |d| ≤ 4 px
Ran 12 tests — PASSED (passed=12, failed=0, errors=0)
```

**Contrôle visuel** du 2026-12-09 à 17:34 UTC : les cinq planètes sont rendues au pixel près aux positions prévues par l'éphéméride de référence (Mercure 215,6°, Vénus 105,3°, Mars 118,4°, Jupiter 136,7°, Saturne 13,3°). Le passage en mode Always-On s'effectue sans exception.

### Reproduire

```bash
SDK="$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-8.4.0-2025-12-03-5122605dc"
"$SDK/bin/monkeyc" -f monkey.jungle -o /tmp/pw_test.prg -y <developer_key> -d fr965 -t -l 3
"$SDK/bin/connectiq" && "$SDK/bin/monkeydo" /tmp/pw_test.prg fr965 -t
```

On peut aussi utiliser la configuration « Run Tests » de VS Code.

### Changements visibles pour l'utilisateur

- Les planètes sont à leur **vraie** direction héliocentrique (le point vernal à droite) et tournent dans le sens antihoraire. Les distances restent hors échelle.
- La phase de la Lune est exacte à l'heure près.
- La Grande Tache Rouge est centrée là où elle était voulue.
- En veille, le contenu se décale de 4 px au plus à chaque minute.

Tout le reste (couleurs, champ d'étoiles, cadran, textes) est identique.

---

## 4. Vérification de l'audit Mistral et amendement du prompt

### Ce que Mistral a bien fait (repris)

- Un modèle pur avec le temps injecté et sans dépendance à l'interface.
- Les tests `(:test)`.
- Le champ d'étoiles précalculé dans `onLayout`, et la correction du commentaire « 30 % » en « 20 % ».
- Le bon diagnostic sur `fillEllipse`, et sur le biais Float32 du littéral de jour julien.
- Le typage de `_isInSleepMode` et la garde sur le mois.

### Ce que Mistral a mal fait ou manqué (corrigé)

- C2 : la longitude moyenne reste fausse de 6 à 24°.
- M2 : la phase lunaire moyenne, avec une précision annoncée fausse.
- M3 : le type de retour mensonger, d'où un test en échec.
- M4 : `onPartialUpdate` justifié par une affirmation fausse.
- M5 : le marquage AMOLED n'est pas traité.
- M6 : la taille de la tache de Jupiter est régressée.
- m6 à m12 : les constantes, le commentaire de date erroné, des tests fragiles et sans référence externe.
- m14 : le renommage de l'application.

### Prompt amendé (lacunes du prompt d'origine)

Le prompt annonce « 4 sections » mais n'en définit que 3. Il demande un verdict scientifique sans prévoir d'axe scientifique. Il parle de « pipeline », un reste d'un autre contexte. Ajouts recommandés :

> **## Validité physique et numérique**
> - Vérifie chaque constante contre une source primaire citée (JPL, Meeus, IERS) et recalcule-la.
> - Distingue la précision *numérique* (arrondis Float32, ulp, débordements) de la précision du *modèle physique* (termes négligés). Chiffre les deux.
> - Valide le modèle contre des **événements observés** (oppositions, conjonctions, éclipses) et non contre lui-même.
> - Vérifie les conventions : sens de rotation, repère écran, UTC ou heure locale, hémisphère.
>
> **## Plateforme Garmin**
> - Respect des règles de l'appareil : budget de `onPartialUpdate`, règles Always-On et anti-marquage AMOLED, API dépréciées, mémoire.
> - Compilation en typage strict (`monkeyc -l 3`) et exécution réelle des tests dans le simulateur. Joindre la sortie.
>
> **## Section 4 : Vérification**
> - Preuves d'exécution (compilation, tests, captures) et liste de ce qui n'a pas pu être vérifié.
>
> **Interdits :** toute affirmation de précision non mesurée, et tout changement hors périmètre (nom de l'application, design) sans le signaler.
