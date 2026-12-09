import Toybox.Lang;
import Toybox.Math;
import Toybox.Test;

//! Tests unitaires des modules purs Astronomy et DialGeometry.
//!
//! Les références physiques sont des ÉVÉNEMENTS OBSERVÉS (oppositions,
//! conjonctions inférieures, transits, éclipses) et non le modèle lui-même :
//! un modèle physiquement faux échoue à ces tests.
//!
//! Exécution : configuration « Run Tests » de VS Code, ou
//!   monkeyc -t ... puis monkeydo <prg> <device> -t
//! Tout le code (:test) est exclu des builds normaux.

//! Utilitaires de comparaison circulaire.
(:test)
module TestSupport {

    //! Distance angulaire minimale entre deux angles (degrés), dans [0, 180].
    function angleDistance(a as Float, b as Float) as Float {
        var d = Astronomy.normalizeDegrees(a - b);
        return (d > 180.0) ? 360.0 - d : d;
    }

    //! Distance minimale entre deux phases normalisées [0, 1[, dans [0, 0.5].
    function phaseDistance(a as Float, b as Float) as Float {
        return angleDistance(a * 360.0, b * 360.0) / 360.0;
    }
}

// ---------------------------------------------------------------------------
// Utilitaires angulaires
// ---------------------------------------------------------------------------

(:test)
function testNormalizeDegrees(logger as Test.Logger) as Boolean {
    Test.assertEqualMessage(Astronomy.normalizeDegrees(-90.0), 270.0, "-90° → 270°");
    Test.assertEqualMessage(Astronomy.normalizeDegrees(720.0), 0.0, "720° → 0°");
    Test.assertEqualMessage(Astronomy.normalizeDegrees(45.5), 45.5, "45,5° inchangé");
    var tiny = Astronomy.normalizeDegrees(-0.000001);
    Test.assertMessage(tiny >= 0.0 && tiny < 360.0, "-ε doit rester dans [0, 360[");
    Test.assertEqualMessage(Astronomy.normalizeSignedDegrees(270.0), -90.0, "270° → -90°");
    return true;
}

// ---------------------------------------------------------------------------
// Solveur de Kepler
// ---------------------------------------------------------------------------

(:test)
function testKeplerCircularOrbit(logger as Test.Logger) as Boolean {
    for (var m = -3.0; m <= 3.0; m += 0.5) {
        var e = Astronomy.solveKepler(m, 0.0);
        Test.assertMessage((e - m).abs() < 0.000001, "e = 0 ⇒ E = M");
    }
    return true;
}

(:test)
function testKeplerResidualMercury(logger as Test.Logger) as Boolean {
    var ecc = 0.2056;
    for (var m = -3.1; m <= 3.1; m += 0.2) {
        var e = Astronomy.solveKepler(m, ecc);
        var residual = e - ecc * Math.sin(e) - m;
        Test.assertMessage(residual.abs() < 0.00001, "résidu de Kepler > 1e-5 rad");
    }
    return true;
}

// ---------------------------------------------------------------------------
// Positions planétaires
// ---------------------------------------------------------------------------

//! Référence : même algorithme JPL évalué en double précision (Python) le
//! 2026-01-01 00:00 UTC. Vérifie la tenue numérique en Float32.
(:test)
function testHeliocentricLongitudeFloat32Accuracy(logger as Test.Logger) as Boolean {
    var t = 1767225600;
    var planets = [Astronomy.MERCURY, Astronomy.VENUS, Astronomy.EARTH,
                   Astronomy.MARS, Astronomy.JUPITER, Astronomy.SATURN];
    var expected = [242.259, 277.020, 100.209, 283.791, 108.967, 1.627];
    for (var i = 0; i < planets.size(); i++) {
        var lon = Astronomy.heliocentricLongitude(planets[i], t);
        logger.debug("planète " + i + " : " + lon + "° (attendu " + expected[i] + "°)");
        Test.assertMessage(TestSupport.angleDistance(lon, expected[i]) < 0.02,
            "écart Float32/double > 0,02° pour la planète " + i);
    }
    return true;
}

//! À une opposition (planète externe) ou une conjonction inférieure
//! (planète interne), Terre et planète ont la même longitude héliocentrique.
//! Un modèle à longitude MOYENNE échoue ici (écarts de 2° à 13°).
(:test)
function testPlanetsAlignWithEarthAtObservedEvents(logger as Test.Logger) as Boolean {
    var events = [
        [Astronomy.MERCURY, 1573485600], // transit de Mercure, 2019-11-11 15:20 UTC
        [Astronomy.MERCURY, 1462805820], // transit de Mercure, 2016-05-09 14:57 UTC
        [Astronomy.VENUS,   1742691600], // conjonction inférieure, 2025-03-23 01:00 UTC
        [Astronomy.VENUS,   1691924400], // conjonction inférieure, 2023-08-13 11:00 UTC
        [Astronomy.MARS,    1736995080], // opposition, 2025-01-16 02:38 UTC
        [Astronomy.MARS,    1670478120], // opposition, 2022-12-08 05:42 UTC
        [Astronomy.JUPITER, 1733605200], // opposition, 2024-12-07 21:00 UTC
        [Astronomy.JUPITER, 1698987600], // opposition, 2023-11-03 05:00 UTC
        [Astronomy.SATURN,  1758427200], // opposition, 2025-09-21 04:00 UTC
        [Astronomy.SATURN,  1725768000]  // opposition, 2024-09-08 04:00 UTC
    ];
    for (var i = 0; i < events.size(); i++) {
        var planet = events[i][0] as Astronomy.PlanetId;
        var t = events[i][1] as Number;
        var gap = TestSupport.angleDistance(Astronomy.heliocentricLongitude(planet, t),
                                            Astronomy.heliocentricLongitude(Astronomy.EARTH, t));
        logger.debug("événement " + i + " : écart " + gap + "°");
        Test.assertMessage(gap < 0.5, "planète non alignée avec la Terre (événement " + i + ")");
    }
    return true;
}

(:test)
function testHeliocentricLongitudeRange(logger as Test.Logger) as Boolean {
    for (var p = Astronomy.MERCURY; p <= Astronomy.SATURN; p++) {
        // De 1990 à 2050 par pas de 97 jours
        for (var t = 631152000; t < 2147483647 - 8380800; t += 8380800) {
            var lon = Astronomy.heliocentricLongitude(p as Astronomy.PlanetId, t);
            Test.assertMessage(lon >= 0.0 && lon < 360.0, "longitude hors de [0, 360[");
        }
    }
    return true;
}

// ---------------------------------------------------------------------------
// Phase lunaire
// ---------------------------------------------------------------------------

//! Tolérance : 0,0015 cycle ≈ 1,06 h. Un modèle à mois synodique moyen échoue
//! ici (jusqu'à 17 h d'erreur sur ces dates).
(:test)
function testLunarPhaseAtObservedEclipses(logger as Test.Logger) as Boolean {
    var newMoons = [
        1503340200, // éclipse totale de Soleil, 2017-08-21 18:30 UTC
        1712600460, // éclipse totale de Soleil, 2024-04-08 18:21 UTC
        1786556220  // éclipse totale de Soleil, 2026-08-12 17:37 UTC
    ];
    var fullMoons = [
        1667905320, // éclipse totale de Lune, 2022-11-08 11:02 UTC
        1741935300, // éclipse totale de Lune, 2025-03-14 06:55 UTC
        1772537880  // éclipse totale de Lune, 2026-03-03 11:38 UTC
    ];
    for (var i = 0; i < newMoons.size(); i++) {
        var phase = Astronomy.lunarPhase(newMoons[i]);
        logger.debug("nouvelle lune " + i + " : phase " + phase);
        Test.assertMessage(TestSupport.phaseDistance(phase, 0.0) < 0.0015, "nouvelle lune mal datée");
    }
    for (var i = 0; i < fullMoons.size(); i++) {
        var phase = Astronomy.lunarPhase(fullMoons[i]);
        logger.debug("pleine lune " + i + " : phase " + phase);
        Test.assertMessage(TestSupport.phaseDistance(phase, 0.5) < 0.0015, "pleine lune mal datée");
    }
    return true;
}

(:test)
function testLunarPhaseRangeAndDailyProgress(logger as Test.Logger) as Boolean {
    // Sur ~3 mois, pas de 6 h : phase dans [0, 1[ et progression journalière
    // compatible avec la vitesse d'élongation réelle (10,8 à 14,4 °/jour).
    for (var i = 0; i < 360; i++) {
        var t = 1700000000 + i * 21600;
        var phase = Astronomy.lunarPhase(t);
        Test.assertMessage(phase >= 0.0 && phase < 1.0, "phase hors de [0, 1[");
        var progress = Astronomy.normalizeDegrees((Astronomy.lunarPhase(t + 86400) - phase) * 360.0) / 360.0;
        Test.assertMessage(progress > 0.025 && progress < 0.045, "progression journalière irréaliste");
    }
    return true;
}

// ---------------------------------------------------------------------------
// Géométrie du cadran
// ---------------------------------------------------------------------------

(:test)
function testEclipticToScreenIsCounterClockwise(logger as Test.Logger) as Boolean {
    var east = DialGeometry.eclipticToScreen(100, 100, 50.0, 0.0);
    Test.assertMessage(east[0] == 150 && east[1] == 100, "0° → droite");
    var north = DialGeometry.eclipticToScreen(100, 100, 50.0, 90.0);
    Test.assertMessage(north[0] == 100 && north[1] == 50, "90° → haut (sens antihoraire)");
    var west = DialGeometry.eclipticToScreen(100, 100, 50.0, 180.0);
    Test.assertMessage(west[0] == 50 && west[1] == 100, "180° → gauche");
    var south = DialGeometry.eclipticToScreen(100, 100, 50.0, 270.0);
    Test.assertMessage(south[0] == 100 && south[1] == 150, "270° → bas");
    return true;
}

(:test)
function testScreenCoordinatesAreIntegers(logger as Test.Logger) as Boolean {
    var pos = DialGeometry.eclipticToScreen(97, 103, 41.0, 33.7);
    Test.assert(pos[0] instanceof Lang.Number);
    Test.assert(pos[1] instanceof Lang.Number);
    return true;
}

(:test)
function testAngle24h(logger as Test.Logger) as Boolean {
    var halfPi = DialGeometry.HALF_PI;
    Test.assertMessage((DialGeometry.angle24h(0, 0, 0, false) + halfPi).abs() < 0.0001, "0 h en haut");
    Test.assertMessage(DialGeometry.angle24h(6, 0, 0, false).abs() < 0.0001, "6 h à droite");
    Test.assertMessage((DialGeometry.angle24h(12, 0, 0, false) - halfPi).abs() < 0.0001, "12 h en bas");
    Test.assertMessage((DialGeometry.angle24h(12, 0, 0, true) + halfPi).abs() < 0.0001, "inversé : 12 h en haut");
    Test.assertMessage(DialGeometry.angle24h(18, 0, 0, true).abs() < 0.0001, "inversé : 18 h à droite");
    var halfMinute = DialGeometry.angle24h(0, 0, 30, false) - DialGeometry.angle24h(0, 0, 0, false);
    Test.assertMessage((halfMinute - DialGeometry.TWO_PI / 2880.0).abs() < 0.00001, "secondes prises en compte");
    return true;
}

(:test)
function testMoonLitSideDependsOnHemisphere(logger as Test.Logger) as Boolean {
    // Premier quartier (0,25) : éclairé à droite au nord, à gauche au sud.
    Test.assertMessage(DialGeometry.moonLitOnRight(0.25, false), "nord, croissante → droite");
    Test.assertMessage(!DialGeometry.moonLitOnRight(0.25, true), "sud, croissante → gauche");
    // Dernier quartier (0,75) : l'inverse.
    Test.assertMessage(!DialGeometry.moonLitOnRight(0.75, false), "nord, décroissante → gauche");
    Test.assertMessage(DialGeometry.moonLitOnRight(0.75, true), "sud, décroissante → droite");
    return true;
}

(:test)
function testBurnInOffsetMovesEveryMinute(logger as Test.Logger) as Boolean {
    var previous = DialGeometry.burnInOffset(1439);
    for (var minute = 0; minute < 1440; minute++) {
        var offset = DialGeometry.burnInOffset(minute);
        Test.assertMessage(offset[0].abs() <= 4 && offset[1].abs() <= 4, "décalage > 4 px");
        Test.assertMessage(offset[0] != previous[0] || offset[1] != previous[1],
            "le contenu doit bouger à chaque minute");
        previous = offset;
    }
    return true;
}
