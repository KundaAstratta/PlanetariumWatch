import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

//! Cadran « Planetarium » : couche de RENDU uniquement.
//! - Physique (positions planétaires, phase lunaire) : module Astronomy.
//! - Géométrie du cadran (temps → angle, polaire → pixels) : module DialGeometry.
//! - Réglages utilisateur : lus une fois, rechargés par onSettingsChanged().
class PlanetariumWatchView extends WatchUi.WatchFace {

    // ---------- Palette ----------
    const COLOR_NIGHT = 0x001133;
    const COLOR_GOLD = 0xFFD700;
    const COLOR_ORANGE = 0xFF8C00;
    const COLOR_RED_ORANGE = 0xFF4500;
    const COLOR_SUN = 0xFFFF00;
    const COLOR_ORBIT = 0x333333;

    // ---------- Système solaire (styles de rendu, échelle non physique) ----------
    const SUN_SIZE = 17;
    //! Planètes dessinées. La Terre, point d'observation, n'est pas représentée :
    //! ce sont les cinq planètes visibles à l'œil nu.
    const DRAWN_PLANETS = [Astronomy.MERCURY, Astronomy.VENUS, Astronomy.MARS,
                           Astronomy.JUPITER, Astronomy.SATURN];
    //! Rayon d'orbite (fraction de l'espace disponible), même ordre que DRAWN_PLANETS.
    const PLANET_ORBIT_FRACTION = [0.25, 0.40, 0.58, 0.78, 0.97];
    //! Rayon du disque en pixels, même ordre que DRAWN_PLANETS.
    const PLANET_SIZE = [7, 8, 8, 11, 10];
    //! Couleur, même ordre que DRAWN_PLANETS.
    const PLANET_COLOR = [0xC0C0C0, 0xFFFFFF, 0xFF4500, 0xFF8C00, 0xFFD700];

    // ---------- Champ d'étoiles ----------
    const STAR_COUNT = 200;
    const LCG_MULTIPLIER = 1664525;
    const LCG_INCREMENT = 1013904223;

    const MONTH_NAMES = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN",
                         "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"];
    const LOW_BATTERY_PERCENT = 20.0;

    // ---------- Géométrie (calculée dans onLayout) ----------
    private var _centerX as Number = 0;
    private var _centerY as Number = 0;
    private var _radius as Number = 0;          // rayon de la zone planétaire
    private var _radiusMarkers as Number = 0;   // rayon du bord du cadran

    // ---------- État ----------
    private var _isInSleepMode as Boolean = false;
    private var _invertDisplay as Boolean = false;
    private var _southernHemisphere as Boolean = false;

    // Champ d'étoiles déterministe, précalculé une seule fois.
    private var _starX as Array<Number> = [] as Array<Number>;
    private var _starY as Array<Number> = [] as Array<Number>;
    private var _starSize as Array<Number> = [] as Array<Number>;

    // Cache astronomique, recalculé au plus une fois par minute.
    private var _astroMinute as Number = -1;
    private var _planetLongitudes as Array<Float> = [] as Array<Float>;
    private var _moonPhase as Float = 0.0;

    function initialize() {
        WatchFace.initialize();
        loadSettings();
    }

    //! (Re)lit les réglages utilisateur. Appelé à l'initialisation et par
    //! PlanetariumWatchApp.onSettingsChanged().
    function loadSettings() as Void {
        _invertDisplay = readBooleanProperty("invertDisplay", false);
        _southernHemisphere = readBooleanProperty("southernHemisphere", false);
    }

    //! Lecture défensive d'une propriété booléenne : clé absente
    //! (InvalidKeyException) ou valeur d'un autre type → valeur par défaut.
    private function readBooleanProperty(key as String, defaultValue as Boolean) as Boolean {
        try {
            var value = Application.Properties.getValue(key);
            if (value instanceof Lang.Boolean) {
                return value;
            }
        } catch (ex) {
            // Propriété absente : on garde la valeur par défaut.
        }
        return defaultValue;
    }

    function onLayout(dc as Dc) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        _centerX = width / 2;
        _centerY = height / 2;
        var halfSize = (_centerX < _centerY) ? _centerX : _centerY;
        _radiusMarkers = halfSize;
        _radius = halfSize - 20;
        if (_radius < 30) {
            _radius = 30; // garde : jamais de rayon négatif sur un écran atypique
        }
        precomputeStarField(width, height);
    }

    //! Champ d'étoiles pseudo-aléatoire à graine constante (même ciel à chaque
    //! démarrage), généré par un LCG 32 bits.
    private function precomputeStarField(width as Number, height as Number) as Void {
        _starX = new Array<Number>[STAR_COUNT];
        _starY = new Array<Number>[STAR_COUNT];
        _starSize = new Array<Number>[STAR_COUNT];
        var seed = 1;
        for (var i = 0; i < STAR_COUNT; i++) {
            seed = (seed * LCG_MULTIPLIER + LCG_INCREMENT) & 0x7FFFFFFF;
            _starX[i] = seed % width;
            seed = (seed * LCG_MULTIPLIER + LCG_INCREMENT) & 0x7FFFFFFF;
            _starY[i] = seed % height;
            seed = (seed * LCG_MULTIPLIER + LCG_INCREMENT) & 0x7FFFFFFF;
            _starSize[i] = (seed % 10 > 7) ? 2 : 1; // 20 % d'étoiles plus grandes
        }
    }

    function onUpdate(dc as Dc) as Void {
        var clockTime = System.getClockTime();
        if (_isInSleepMode) {
            drawSleepMode(dc, clockTime);
            return;
        }

        // Un seul instant de référence pour toute la trame.
        var now = Time.now();
        updateAstronomy(now.value());
        var date = Gregorian.info(now, Time.FORMAT_SHORT);

        dc.setColor(COLOR_NIGHT, COLOR_NIGHT);
        dc.clear();
        drawConcentricBackground(dc);
        drawStarField(dc, 0, 0);
        drawHourMarkers(dc);
        drawCurvedMonth(dc, date.month as Number);
        drawPlanets(dc);
        drawHourIndicator(dc, clockTime);
        drawMoonPhase(dc);
        drawSystemInfo(dc, date.day as Number);
        drawShootingStar(dc, clockTime);
    }

    //! Recalcule positions planétaires et phase lunaire si la minute a changé.
    private function updateAstronomy(nowUnix as Number) as Void {
        var minute = nowUnix / 60;
        if (minute == _astroMinute) {
            return;
        }
        _astroMinute = minute;
        var longitudes = new Array<Float>[DRAWN_PLANETS.size()];
        for (var i = 0; i < DRAWN_PLANETS.size(); i++) {
            longitudes[i] = Astronomy.heliocentricLongitude(DRAWN_PLANETS[i], nowUnix);
        }
        _planetLongitudes = longitudes;
        _moonPhase = Astronomy.lunarPhase(nowUnix);
    }

    // ===================== Fond =====================

    private function drawConcentricBackground(dc as Dc) as Void {
        // Dégradé du centre (très sombre) vers l'extérieur (bleu nuit plus clair)
        var colors = [
            0x000510, 0x000A18, 0x001020, 0x001528, 0x001A30,
            0x002038, 0x002540, 0x003048, 0x003550, 0x004060
        ];
        var maxRadius = _radius + 20;
        var ringCount = colors.size();
        // Du plus grand au plus petit cercle
        for (var i = ringCount - 1; i >= 0; i--) {
            dc.setColor(colors[i], Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(_centerX, _centerY, maxRadius * (i + 1) / ringCount);
        }
    }

    //! Dessine le champ d'étoiles précalculé, décalé de (dx, dy) pixels.
    private function drawStarField(dc as Dc, dx as Number, dy as Number) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < _starX.size(); i++) {
            dc.fillCircle(_starX[i] + dx, _starY[i] + dy, _starSize[i]);
        }
    }

    // ===================== Cadran 24 h =====================

    private function drawHourMarkers(dc as Dc) as Void {
        dc.setColor(COLOR_GOLD, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);

        var outerRadius = _radiusMarkers - 5;
        var innerRadius = _radiusMarkers - 20;
        var dotRadius = _radiusMarkers - 8;
        var hourStep = DialGeometry.TWO_PI / 24.0;

        for (var i = 0; i < 24; i++) {
            // Trait horaire
            var angle = i * hourStep - DialGeometry.HALF_PI;
            var cos = Math.cos(angle);
            var sin = Math.sin(angle);
            dc.drawLine(_centerX + outerRadius * cos, _centerY + outerRadius * sin,
                        _centerX + innerRadius * cos, _centerY + innerRadius * sin);

            // 3 points de quart d'heure jusqu'au trait suivant
            for (var j = 1; j <= 3; j++) {
                var dotAngle = angle + hourStep * j / 4.0;
                dc.fillCircle(_centerX + dotRadius * Math.cos(dotAngle),
                              _centerY + dotRadius * Math.sin(dotAngle), 1);
            }
        }

        // Libellés principaux, tournés de 180° si « 12 h en haut »
        var topLabel = _invertDisplay ? "12" : "0";
        var bottomLabel = _invertDisplay ? "0" : "12";
        var leftLabel = _invertDisplay ? "6" : "18";
        var rightLabel = _invertDisplay ? "18" : "6";

        var font = Graphics.FONT_XTINY;
        dc.drawText(_centerX, _centerY - _radiusMarkers * 0.92, font, topLabel, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(_centerX, _centerY + _radiusMarkers * 0.78, font, bottomLabel, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(_centerX - _radiusMarkers * 0.82, _centerY - _radiusMarkers * 0.08, font, leftLabel, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(_centerX + _radiusMarkers * 0.82, _centerY - _radiusMarkers * 0.08, font, rightLabel, Graphics.TEXT_JUSTIFY_CENTER);
    }

    //! Mois en anglais (indépendant de la langue de la montre), écrit en arc
    //! autour de la position « 2 h » du cadran.
    private function drawCurvedMonth(dc as Dc, month as Number) as Void {
        if (month < 1 || month > 12) {
            return; // valeur impossible : on n'affiche rien plutôt que de planter
        }
        var monthString = MONTH_NAMES[month - 1];
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);

        var textRadius = _radiusMarkers - 28;
        var anglePerChar = 0.12;
        var centerAngle = (2.0 / 24.0) * DialGeometry.TWO_PI - DialGeometry.HALF_PI;
        var startAngle = centerAngle - monthString.length() * anglePerChar / 2.0;

        for (var i = 0; i < monthString.length(); i++) {
            var charAngle = startAngle + i * anglePerChar;
            dc.drawText(_centerX + textRadius * Math.cos(charAngle),
                        _centerY + textRadius * Math.sin(charAngle),
                        Graphics.FONT_XTINY, monthString.substring(i, i + 1),
                        Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    //! Jour du mois en arc autour de « 3 h 30 », et étoile rouge si la
    //! batterie est faible.
    private function drawSystemInfo(dc as Dc, day as Number) as Void {
        var dayString = day.format("%02d");
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);

        var textRadius = _radiusMarkers - 28;
        var baseSpacing = 0.12;
        var digitSpacing = baseSpacing + 0.02; // écart angulaire entre les deux chiffres
        var centerAngle = (3.5 / 24.0) * DialGeometry.TWO_PI - DialGeometry.HALF_PI;
        var tensAngle = centerAngle - digitSpacing / 2.0;
        var unitsAngle = centerAngle + digitSpacing / 2.0;
        var justification = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

        dc.drawText(_centerX + textRadius * Math.cos(tensAngle), _centerY + textRadius * Math.sin(tensAngle),
                    Graphics.FONT_XTINY, dayString.substring(0, 1), justification);
        dc.drawText(_centerX + textRadius * Math.cos(unitsAngle), _centerY + textRadius * Math.sin(unitsAngle),
                    Graphics.FONT_XTINY, dayString.substring(1, 2), justification);

        if (System.getSystemStats().battery < LOW_BATTERY_PERCENT) {
            var starAngle = unitsAngle + baseSpacing * 1.5;
            drawStar(dc, _centerX + textRadius * Math.cos(starAngle),
                     _centerY + textRadius * Math.sin(starAngle), 12, Graphics.COLOR_RED);
        }
    }

    //! Point rouge sur les graduations, à l'heure exacte (minute près).
    private function drawHourIndicator(dc as Dc, clockTime as System.ClockTime) as Void {
        var angle = DialGeometry.angle24h(clockTime.hour, clockTime.min, 0, _invertDisplay);
        var position = DialGeometry.polarToScreen(_centerX, _centerY, (_radiusMarkers - 12).toFloat(), angle);

        dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(position[0], position[1], 4);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        dc.drawCircle(position[0], position[1], 4);
    }

    //! Étoile filante indiquant l'heure sur 24 h (secondes incluses), avec
    //! sa traînée en arc de cercle.
    private function drawShootingStar(dc as Dc, clockTime as System.ClockTime) as Void {
        var angle = DialGeometry.angle24h(clockTime.hour, clockTime.min, clockTime.sec, _invertDisplay);
        var starRadius = _radius * 0.88;
        var starX = _centerX + starRadius * Math.cos(angle);
        var starY = _centerY + starRadius * Math.sin(angle);

        drawStar(dc, starX, starY, 15, Graphics.COLOR_DK_RED);

        // Traînée principale (≈ 8,6°) puis prolongement plus clair (≈ 14,3°)
        var trailEnd = angle - 0.15;
        dc.setPenWidth(4);
        dc.setColor(COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
        drawArc(dc, starRadius, trailEnd, angle);
        dc.setPenWidth(2);
        dc.setColor(0xFFB347, Graphics.COLOR_TRANSPARENT);
        drawArc(dc, starRadius, angle - 0.25, trailEnd);

        // Halo
        dc.setColor(COLOR_RED_ORANGE, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(starX, starY, 17);
    }

    //! Arc de cercle centré sur le cadran, approché par 8 segments.
    private function drawArc(dc as Dc, radius as Float, startAngle as Float, endAngle as Float) as Void {
        var segmentCount = 8;
        var angleStep = (endAngle - startAngle) / segmentCount;
        var prevX = _centerX + radius * Math.cos(startAngle);
        var prevY = _centerY + radius * Math.sin(startAngle);
        for (var i = 1; i <= segmentCount; i++) {
            var currentAngle = startAngle + i * angleStep;
            var currentX = _centerX + radius * Math.cos(currentAngle);
            var currentY = _centerY + radius * Math.sin(currentAngle);
            dc.drawLine(prevX, prevY, currentX, currentY);
            prevX = currentX;
            prevY = currentY;
        }
    }

    //! Étoile pleine à 5 branches (rayon intérieur = size / 2, division entière).
    private function drawStar(dc as Dc, centerX as Numeric, centerY as Numeric,
                              size as Number, color as ColorType) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var points = new Array<[Numeric, Numeric]>[10];
        for (var i = 0; i < 10; i++) {
            var angle = i * Math.PI / 5 - DialGeometry.HALF_PI;
            var radius = (i % 2 == 0) ? size : size / 2;
            points[i] = [Math.round(centerX + radius * Math.cos(angle)),
                         Math.round(centerY + radius * Math.sin(angle))];
        }
        dc.fillPolygon(points);
    }

    // ===================== Système solaire =====================

    //! Vue héliocentrique depuis le pôle nord de l'écliptique : point vernal à
    //! droite, révolutions dans le sens antihoraire. Directions exactes
    //! (longitudes vraies), distances non à l'échelle.
    private function drawPlanets(dc as Dc) as Void {
        var maxRadius = _radius * 0.8;

        // Soleil
        dc.setColor(COLOR_SUN, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_centerX, _centerY, SUN_SIZE);
        dc.setColor(COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawCircle(_centerX, _centerY, SUN_SIZE);

        // Orbites
        dc.setColor(COLOR_ORBIT, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        for (var i = 0; i < DRAWN_PLANETS.size(); i++) {
            dc.drawCircle(_centerX, _centerY, maxRadius * PLANET_ORBIT_FRACTION[i]);
        }

        // Planètes
        var count = (_planetLongitudes.size() < DRAWN_PLANETS.size())
                    ? _planetLongitudes.size() : DRAWN_PLANETS.size();
        for (var i = 0; i < count; i++) {
            var position = DialGeometry.eclipticToScreen(_centerX, _centerY,
                maxRadius * PLANET_ORBIT_FRACTION[i], _planetLongitudes[i]);
            var size = PLANET_SIZE[i];

            dc.setColor(PLANET_COLOR[i], Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(position[0], position[1], size);

            var planet = DRAWN_PLANETS[i];
            if (planet == Astronomy.SATURN) {
                drawSaturnRings(dc, position[0], position[1], size);
            } else if (planet == Astronomy.JUPITER) {
                drawJupiterDetails(dc, position[0], position[1], size);
            }
        }
    }

    //! Anneaux de Saturne stylisés : deux traits inclinés de 30°.
    private function drawSaturnRings(dc as Dc, planetX as Number, planetY as Number, planetSize as Number) as Void {
        var ringAngle = Math.PI / 6;
        var cos = Math.cos(ringAngle);
        var sin = Math.sin(ringAngle);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);

        var innerHalf = planetSize * 1.6;  // anneau principal (longueur 3,2 × rayon)
        dc.setPenWidth(2);
        dc.drawLine(planetX - innerHalf * cos, planetY - innerHalf * sin,
                    planetX + innerHalf * cos, planetY + innerHalf * sin);

        var outerHalf = planetSize * 1.5;  // anneau fin (longueur 3 × rayon)
        dc.setPenWidth(1);
        dc.drawLine(planetX - outerHalf * cos, planetY - outerHalf * sin,
                    planetX + outerHalf * cos, planetY + outerHalf * sin);
    }

    //! Bandes nuageuses et Grande Tache Rouge de Jupiter.
    private function drawJupiterDetails(dc as Dc, planetX as Number, planetY as Number, planetSize as Number) as Void {
        dc.setColor(0xDDDDDD, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        var bandOffset = planetSize * 0.3;
        var bandHalfWidth = planetSize * 0.8;
        dc.drawLine(planetX - bandHalfWidth, planetY - bandOffset, planetX + bandHalfWidth, planetY - bandOffset);
        dc.drawLine(planetX - bandHalfWidth, planetY + bandOffset, planetX + bandHalfWidth, planetY + bandOffset);

        // API Garmin : fillEllipse(x, y, a, b) attend le CENTRE et les
        // DEMI-AXES. Les demi-axes reprennent la taille validée visuellement
        // (5 × 2 px pour Jupiter), le centre est désormais celui voulu.
        dc.setColor(COLOR_RED_ORANGE, Graphics.COLOR_TRANSPARENT);
        dc.fillEllipse(planetX, planetY + (planetSize * 0.6).toNumber(), planetSize / 2, planetSize / 5);
    }

    // ===================== Lune =====================

    //! Phase de la Lune (affichée uniquement s'il y a des notifications),
    //! près du repère 19 h 30. Côté éclairé selon l'hémisphère choisi dans
    //! les réglages (nord par défaut : croissant à droite en lune croissante).
    private function drawMoonPhase(dc as Dc) as Void {
        if (System.getDeviceSettings().notificationCount <= 0) {
            return;
        }
        var moonRadius = 15;
        var anchorAngle = (19.5 / 24.0) * DialGeometry.TWO_PI - DialGeometry.HALF_PI;
        var center = DialGeometry.polarToScreen(_centerX, _centerY,
            (_radiusMarkers - moonRadius - 15).toFloat(), anchorAngle.toFloat());
        var moonX = center[0];
        var moonY = center[1];

        // Disque sombre (partie non éclairée)
        dc.setColor(COLOR_NIGHT, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(moonX, moonY, moonRadius);

        // Partie éclairée, ligne par ligne. Le terminateur est une demi-ellipse
        // de demi-axe horizontal R·cos(2π·phase) : fraction éclairée
        // k = (1 − cos(2π·phase)) / 2.
        var terminator = Math.cos(_moonPhase * DialGeometry.TWO_PI);
        var litOnRight = DialGeometry.moonLitOnRight(_moonPhase, _southernHemisphere);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        for (var y = -moonRadius; y <= moonRadius; y++) {
            var halfChord = Math.sqrt(moonRadius * moonRadius - y * y);
            var limb = Math.round(halfChord).toNumber();
            var edge = Math.round(halfChord * terminator).toNumber();
            if (litOnRight) {
                dc.drawLine(moonX + edge, moonY + y, moonX + limb, moonY + y);
            } else {
                dc.drawLine(moonX - limb, moonY + y, moonX - edge, moonY + y);
            }
        }

        dc.setColor(COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawCircle(moonX, moonY, moonRadius);
    }

    // ===================== Mode veille (Always-On AMOLED) =====================

    //! Rendu basse consommation : fond noir, étoiles et heure en chiffres.
    //! Tout le contenu est décalé de ≤ 4 px à chaque minute (protection
    //! anti-marquage AMOLED recommandée par Garmin).
    private function drawSleepMode(dc as Dc, clockTime as System.ClockTime) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        var offset = DialGeometry.burnInOffset(clockTime.hour * 60 + clockTime.min);
        var dx = offset[0];
        var dy = offset[1];
        drawStarField(dc, dx, dy);

        var width = dc.getWidth();
        var height = dc.getHeight();
        // Heures dans le quart haut, minutes décalées vers le bas et la droite
        drawSleepText(dc, clockTime.hour.format("%02d"), _centerX + dx, _centerY - height * 0.25 + dy);
        drawSleepText(dc, clockTime.min.format("%02d"),
                      _centerX + width * 0.1 + dx, _centerY - height * 0.05 + dy);
    }

    private function drawSleepText(dc as Dc, text as String, x as Numeric, y as Numeric) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, Graphics.FONT_SYSTEM_LARGE, text,
                    Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    //! Geste de l'utilisateur : passage en haute consommation.
    function onExitSleep() as Void {
        _isInSleepMode = false;
        WatchUi.requestUpdate();
    }

    //! Passage en basse consommation : sur AMOLED, onUpdate() est ensuite
    //! appelé une fois par minute ; onPartialUpdate() n'y est pas disponible.
    function onEnterSleep() as Void {
        _isInSleepMode = true;
        WatchUi.requestUpdate();
    }
}
