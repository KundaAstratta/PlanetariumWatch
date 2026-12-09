import Toybox.Lang;
import Toybox.Math;

//! Modèle astronomique pur du cadran : positions héliocentriques des planètes
//! et phase de la Lune.
//!
//! - Aucune dépendance à Toybox.Time, System, Graphics ou WatchUi : l'instant
//!   est injecté en secondes UNIX (UTC). Les fonctions sont déterministes et
//!   testables sans simulateur d'affichage.
//! - Unités : degrés en entrée/sortie, radians en interne, jours ou siècles
//!   juliens depuis J2000.0.
//! - Arithmétique Float32 : les angles sont réduits modulo 360° avant tout
//!   calcul trigonométrique ; l'erreur d'arrondi reste < 0,01° jusqu'en 2050.
module Astronomy {

    //! J2000.0 = 2000-01-01 12:00 TT. On l'assimile à 12:00 UTC : l'écart
    //! TT − UTC (64 s en 2000, 69 s en 2025) déplace Mercure de < 0,003°.
    const J2000_UNIX = 946728000;
    const SECONDS_PER_DAY = 86400.0;
    const DAYS_PER_CENTURY = 36525.0;
    const DEG_TO_RAD = 0.017453292519943295;
    const RAD_TO_DEG = 57.29577951308232;

    //! Itérations maximales du solveur de Kepler (3 suffisent pour e ≤ 0,21).
    const KEPLER_MAX_ITERATIONS = 8;
    //! Critère d'arrêt du solveur, en radians (≈ 0,0001°).
    const KEPLER_TOLERANCE = 0.000002;

    //! Identifiants des corps, indices dans ORBITAL_ELEMENTS.
    enum PlanetId {
        MERCURY,
        VENUS,
        EARTH,
        MARS,
        JUPITER,
        SATURN
    }

    //! Éléments orbitaux moyens et leurs dérivées séculaires, rapportés à
    //! l'écliptique et à l'équinoxe J2000.0.
    //! Source : E. M. Standish, « Keplerian Elements for Approximate Positions
    //! of the Major Planets », JPL/SSD, table 1 (validité 1800–2050).
    //! Format : [e, ė, I, İ, L, L̇, ϖ, ϖ̇, Ω, Ω̇] avec angles en degrés et
    //! dérivées par siècle julien. EARTH = barycentre Terre-Lune.
    //! Précision du modèle : < 0,2° sur la longitude héliocentrique (vérifiée
    //! par les tests sur des oppositions et conjonctions observées).
    const ORBITAL_ELEMENTS = [
        [0.20563593,  0.00001906, 7.00497902, -0.00594749, 252.25032350, 149472.67411175,  77.45779628,  0.16047689,  48.33076593, -0.12534081],
        [0.00677672, -0.00004107, 3.39467605, -0.00078890, 181.97909950,  58517.81538729, 131.60246718,  0.00268329,  76.67984255, -0.27769418],
        [0.01671123, -0.00004392, -0.00001531, -0.01294668, 100.46457166,  35999.37244981, 102.93768193,  0.32327364,   0.0,          0.0],
        [0.09339410,  0.00007882, 1.84969142, -0.00813131,  -4.55343205,  19140.30268499, -23.94362959,  0.44441088,  49.55953891, -0.29257343],
        [0.04838624, -0.00013253, 1.30439695, -0.00183714,  34.39644051,   3034.74612775,  14.72847983,  0.21252668, 100.47390909,  0.20469106],
        [0.05386179, -0.00050991, 2.48599187,  0.00193609,  49.95424423,   1222.49362201,  92.59887831, -0.41897216, 113.66242448, -0.28867794]
    ];

    //! Mois synodique moyen (Meeus, Astronomical Algorithms, ch. 49).
    const SYNODIC_MONTH_DAYS = 29.530588853;

    //! Jours (fractionnaires) écoulés depuis J2000.0.
    //! La soustraction d'entiers 32 bits est exacte ; seule la division est
    //! arrondie (≈ 0,001 j en 2026).
    function daysSinceJ2000(unixSeconds as Number) as Float {
        return (unixSeconds - J2000_UNIX) / SECONDS_PER_DAY;
    }

    //! Ramène un angle dans [0, 360[.
    function normalizeDegrees(degrees as Float) as Float {
        var wrapped = degrees - 360.0 * Math.floor(degrees / 360.0);
        // L'arrondi Float32 peut produire exactement 360.0 pour -ε.
        return (wrapped >= 360.0) ? 0.0 : wrapped.toFloat();
    }

    //! Ramène un angle dans [-180, 180[.
    function normalizeSignedDegrees(degrees as Float) as Float {
        return normalizeDegrees(degrees + 180.0) - 180.0;
    }

    //! Résout l'équation de Kepler E − e·sin E = M par la méthode de Newton.
    //! @param meanAnomaly anomalie moyenne M en radians, idéalement dans [-π, π]
    //! @param eccentricity excentricité e, précondition 0 ≤ e < 1
    //! @return anomalie excentrique E en radians
    //! Le nombre d'itérations est borné : la fonction termine toujours, même
    //! sur une entrée hors domaine.
    function solveKepler(meanAnomaly as Float, eccentricity as Float) as Float {
        var e = eccentricity;
        var ecc = meanAnomaly + e * Math.sin(meanAnomaly);
        for (var i = 0; i < KEPLER_MAX_ITERATIONS; i++) {
            var delta = (ecc - e * Math.sin(ecc) - meanAnomaly) / (1.0 - e * Math.cos(ecc));
            ecc -= delta;
            if (delta.abs() < KEPLER_TOLERANCE) {
                break;
            }
        }
        return ecc.toFloat();
    }

    //! Longitude écliptique héliocentrique VRAIE d'un corps, en degrés dans
    //! [0, 360[ (équinoxe J2000, sens direct = antihoraire vu du pôle nord de
    //! l'écliptique). Algorithme JPL : éléments à la date → Kepler → anomalie
    //! vraie → projection sur l'écliptique.
    function heliocentricLongitude(planet as PlanetId, unixSeconds as Number) as Float {
        var el = ORBITAL_ELEMENTS[planet as Number] as Array<Float>;
        var t = daysSinceJ2000(unixSeconds) / DAYS_PER_CENTURY;

        var e = el[0] + el[1] * t;
        var inclination = (el[2] + el[3] * t) * DEG_TO_RAD;
        var meanLongitude = el[4] + el[5] * t;
        var perihelionLongitude = el[6] + el[7] * t;
        var nodeLongitude = el[8] + el[9] * t;

        var meanAnomaly = normalizeSignedDegrees(meanLongitude - perihelionLongitude) * DEG_TO_RAD;
        var eccentricAnomaly = solveKepler(meanAnomaly, e);
        var trueAnomaly = Math.atan2(Math.sqrt(1.0 - e * e) * Math.sin(eccentricAnomaly),
                                     Math.cos(eccentricAnomaly) - e);

        // Argument de latitude u = ω + ν, puis projection sur l'écliptique.
        var argumentOfLatitude = normalizeDegrees(perihelionLongitude - nodeLongitude) * DEG_TO_RAD + trueAnomaly;
        var longitudeFromNode = Math.atan2(Math.sin(argumentOfLatitude) * Math.cos(inclination),
                                           Math.cos(argumentOfLatitude));
        return normalizeDegrees((nodeLongitude + longitudeFromNode * RAD_TO_DEG).toFloat());
    }

    //! Phase de la Lune normalisée dans [0, 1[ : 0 = nouvelle lune,
    //! 0,25 = premier quartier, 0,5 = pleine lune, 0,75 = dernier quartier.
    //! Élongation vraie approchée par les six termes principaux de
    //! Meeus (éq. 48.4, arguments du ch. 47) : erreur < 0,5 h sur les instants
    //! de nouvelle et pleine lune, contre ± 17 h pour un mois synodique moyen.
    //! Fraction éclairée du disque : k = (1 − cos(2π·phase)) / 2.
    function lunarPhase(unixSeconds as Number) as Float {
        var d = daysSinceJ2000(unixSeconds);
        var elongation = normalizeDegrees(297.8501921 + 12.19074912 * d);   // D
        var sunAnomaly = normalizeDegrees(357.5291092 + 0.98560028 * d);    // M
        var moonAnomaly = normalizeDegrees(134.9633964 + 13.06499295 * d);  // M'

        var dRad = elongation * DEG_TO_RAD;
        var mRad = sunAnomaly * DEG_TO_RAD;
        var mpRad = moonAnomaly * DEG_TO_RAD;

        var trueElongation = elongation
            + 6.289 * Math.sin(mpRad)
            - 2.100 * Math.sin(mRad)
            + 1.274 * Math.sin(2.0 * dRad - mpRad)
            + 0.658 * Math.sin(2.0 * dRad)
            + 0.214 * Math.sin(2.0 * mpRad)
            + 0.110 * Math.sin(dRad);
        return normalizeDegrees(trueElongation.toFloat()) / 360.0;
    }
}
