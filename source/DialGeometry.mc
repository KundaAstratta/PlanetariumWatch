import Toybox.Lang;
import Toybox.Math;

//! Géométrie pure du cadran : conversions temps → angle écran et
//! coordonnées polaires → pixels. Aucune dépendance graphique : testable.
//!
//! Repère écran Garmin : origine en haut à gauche, x vers la droite,
//! y vers le BAS. Un angle écran θ croissant tourne donc dans le sens HORAIRE.
module DialGeometry {

    const TWO_PI = 6.283185307179586;
    const HALF_PI = 1.5707963267948966;
    const MINUTES_PER_DAY = 1440.0;

    //! Cycle de décalages anti-marquage AMOLED : 9 positions espacées de 4 px,
    //! conformément à la recommandation Garmin (« moving elements up to four
    //! pixels in any direction every minute while in always-on mode »).
    const BURN_IN_OFFSETS = [
        [0, 0], [4, 0], [4, 4], [0, 4], [-4, 4],
        [-4, 0], [-4, -4], [0, -4], [4, -4]
    ];

    //! Angle écran (radians) d'un instant sur le cadran 24 h : 0 h en haut,
    //! 6 h à droite, sens horaire. Si `inverted`, le cadran est tourné de 180°
    //! (12 h en haut), comme les libellés 0/6/12/18.
    function angle24h(hour as Number, minute as Number, second as Number,
                      inverted as Boolean) as Float {
        var dialHour = inverted ? (hour + 12) % 24 : hour;
        var minutes = dialHour * 60 + minute + second / 60.0;
        return (minutes / MINUTES_PER_DAY * TWO_PI - HALF_PI).toFloat();
    }

    //! Point écran à la distance `radius` du centre, dans la direction de
    //! l'angle écran `angle` (radians, sens horaire, 0 = droite).
    //! Coordonnées arrondies au pixel le plus proche (et non tronquées).
    function polarToScreen(centerX as Number, centerY as Number,
                           radius as Float, angle as Float) as [Number, Number] {
        return [
            Math.round(centerX + radius * Math.cos(angle)).toNumber(),
            Math.round(centerY + radius * Math.sin(angle)).toNumber()
        ];
    }

    //! Projette une longitude écliptique héliocentrique (degrés) sur l'écran,
    //! vue depuis le pôle nord de l'écliptique : 0° (point vernal) à droite,
    //! 90° en haut, révolution des planètes dans le sens ANTIHORAIRE.
    function eclipticToScreen(centerX as Number, centerY as Number,
                              radius as Float, longitudeDeg as Float) as [Number, Number] {
        return polarToScreen(centerX, centerY, radius, -longitudeDeg * Astronomy.DEG_TO_RAD);
    }

    //! Côté éclairé de la Lune tel que le voit l'observateur.
    //! Hémisphère nord : à droite pendant la lune croissante (phase ≤ 0,5),
    //! à gauche pendant la décroissante. Hémisphère sud : la Lune apparaît
    //! tournée de 180°, donc le côté éclairé est inversé (le terminateur étant
    //! symétrique haut/bas, un miroir horizontal suffit).
    function moonLitOnRight(phase as Float, southernHemisphere as Boolean) as Boolean {
        var waxing = phase <= 0.5;
        return waxing != southernHemisphere;
    }

    //! Décalage [dx, dy] (|dx|, |dy| ≤ 4 px) à appliquer en mode veille pour
    //! qu'aucun pixel ne reste allumé au même endroit d'une minute à l'autre.
    function burnInOffset(minuteOfDay as Number) as [Number, Number] {
        var index = minuteOfDay % BURN_IN_OFFSETS.size();
        if (index < 0) {
            index += BURN_IN_OFFSETS.size();
        }
        return BURN_IN_OFFSETS[index] as [Number, Number];
    }
}
