local ADDON, ns = ...

-- Theme (0.7.0): das Aussehen von GoalHub an EINER Stelle. Farben, Schriften und Bausteine (Fenster, Knöpfe, Eingabefelder, Kästchen,
-- Balken, Karten, Symbole ...). Kein anderer Code nennt Farbwerte oder Vorlagen des Spiels, er fragt ns.Theme.
--
-- Vier Aussehen, gewählt mit settings.look ("refined", "book", "warm" oder "classic"), gültig nach /reload (die Wahl wird beim ersten Bauen gemerkt):
--   refined  "Veredelt" (Standard): dunkles Leder, Goldrahmen mit Eckbeschlägen, helles Pergament mit dunkler Tinte, rote Hauptknöpfe, Morpheus-
--            Überschriften. Baut auf dem Gerüst von "book" auf (Theme.book() gilt für beide, Theme.refined() nur für "Veredelt"). Zwei Farbsätze:
--            Leder (helle Schrift) und Pergament (dunkle Schrift ohne Schatten); welcher gilt, sagt das Feld goalhubSurface eines Teils oder seiner Eltern.
--   book     "Dunkel" ( der interne Schlüssel "book" stammt vom Zauberbuch-Aussehen bis 0.10.1 und bleibt, damit gespeicherte Einstellungen
--            gelten): wie warm gebaut (eigene Flächen, keine Vorlagen), mit einer ruhigen dunkelbraunen Fläche, heller Schrift und Goldlinien; Metallrahmen
--            und roter Schließen-Knopf des Spiels kommen über Skin.lua (Atlanten, fehlt einer, ersetzt ihn ein einfacher Baustein). Kein Hintergrund aus
--            einer Grafik des Spiels.
--   warm     Modern warm: flache, ruhige Flächen in Gold, Metall und Bronze, eigene Texturen statt Vorlagen des Spiels.
--   classic  Klassisch: wie 0.6.0, mit den Vorlagen des Spiels (UIPanelButtonTemplate, InputBoxTemplate, UICheckButtonTemplate,
--            BasicFrameTemplateWithInset); gibt es sie nicht, ein schlichtes eigenes Aussehen.
--
-- Annahme, im Spiel prüfen: die Schriften "Fonts\FRIZQT__.TTF" und "Fonts\ARIALN.TTF" liegen in Forever, ARIALN kennt ä ö ü ß „ “ –;
-- die Textur "Interface\Buttons\UI-CheckBox-Check" gibt es; Texture:SetGradient mit CreateColor (Compat.gradient hat Rückfälle).
-- Tooltips bleiben der GameTooltip des Spiels (GoalHub färbt nichts um, was auch fremde Tooltips zeigt).

local Compat = ns.Compat

local Theme = {}
ns.Theme = Theme

local WHITE = "Interface\\Buttons\\WHITE8X8"
Theme.MEDIA = "Interface\\AddOns\\GoalHub\\Media\\" -- eigene Grafiken (nur "Veredelt"), erzeugt von tools/grafik-veredelt.mjs
local FRIZ, ARIAL = "Fonts\\FRIZQT__.TTF", "Fonts\\ARIALN.TTF"
-- Überschriften der Spalten im Aussehen "Dunkel". Annahme, im Spiel prüfen: "Fonts\MORPHEUS.TTF" liegt in Forever (sonst gilt FRIZQT, siehe ensureFonts)
local MORPHEUS = "Fonts\\MORPHEUS.TTF"
local HEAD = 26 -- Höhe der Kopfzeile eines Fensters

-- Sonderzeichen für Knöpfe. Annahme, im Spiel prüfen: ARIALN.TTF (Schrift der Knöpfe) enthält × (U+00D7), ‹ (U+2039) und › (U+203A).
-- Fehlt eines, zeigt Forever ein Kästchen; dann hier gegen "x", "<" und ">" tauschen (die einzige Stelle).
Theme.CLOSE, Theme.PREV, Theme.NEXT = "×", "‹", "›" -- × ‹ ›

local function c(r, g, b, a)
  return { r, g, b, a or 1 }
end

---------------------------------------------------------------------------
-- Farben (r, g, b, a in 0 bis 1). Beide Sätze haben dieselben Namen.
---------------------------------------------------------------------------

local WARM = {
  bgTop = c(0.110, 0.086, 0.059), bgBottom = c(0.063, 0.047, 0.031), popupBg = c(0.110, 0.086, 0.059),
  border = c(0.431, 0.353, 0.212), outline = c(0, 0, 0),
  sheenTop = c(0.941, 0.812, 0.478, 0.10), sheenBottom = c(0.941, 0.812, 0.478, 0),
  title = c(0.941, 0.812, 0.478), accent = c(0.851, 0.663, 0.247),
  text = c(0.937, 0.902, 0.831), muted = c(0.639, 0.580, 0.471),
  detail = c(0.639, 0.580, 0.471), soft = c(0.639, 0.580, 0.471), plain = c(0.937, 0.902, 0.831),
  dim = c(0.639, 0.580, 0.471), body2 = c(0.937, 0.902, 0.831),
  barBg = c(0.165, 0.129, 0.090), barEdge = c(0, 0, 0),
  -- Zeilen in Tooltips des Spiels (der GameTooltip ist immer dunkel): Text, Zweitzeile, "besser"
  tipText = c(1, 1, 1), tipMuted = c(0.8, 0.8, 0.8), tipBetter = c(0.4, 1, 0.4), tipAccent = c(0.6, 0.8, 1),
  barFrom = c(0.659, 0.471, 0.122), barTo = c(0.941, 0.812, 0.478),
  doneFrom = c(0.310, 0.478, 0.165), doneTo = c(0.549, 0.757, 0.322), doneText = c(0.549, 0.757, 0.322),
  btnTop = c(0.227, 0.184, 0.125), btnBottom = c(0.141, 0.110, 0.071), btnText = c(0.914, 0.851, 0.706),
  primTop = c(0.886, 0.710, 0.322), primBottom = c(0.659, 0.471, 0.122), primText = c(0.110, 0.071, 0.024),
  card = c(0.941, 0.812, 0.478, 0.04), cardBorder = c(0.239, 0.192, 0.133), hover = c(0.941, 0.812, 0.478, 0.05),
  error = c(0.878, 0.376, 0.290), hint = c(1, 0.82, 0.30), live = c(0.937, 0.902, 0.831),
  tileName = c(0.937, 0.902, 0.831), tileNameOff = c(0.937, 0.902, 0.831), tileWhy = c(0.639, 0.580, 0.471), tileWhyOff = c(0.639, 0.580, 0.471),
  inputBg = c(0, 0, 0, 0.35), sliderBg = c(0.165, 0.129, 0.090), sliderThumb = c(0.851, 0.663, 0.247),
  flatBtn = c(0.227, 0.184, 0.125), flatBtnOn = c(0.431, 0.353, 0.212), flatInput = c(0, 0, 0, 0.35), flatBox = c(0.165, 0.129, 0.090),
  flatTick = c(0.110, 0.071, 0.024), toastGoal = c(0.110, 0.086, 0.059),
  whereText = c(0.639, 0.580, 0.471), noteText = c(0.639, 0.580, 0.471), valueText = c(0.639, 0.580, 0.471),
  markToday = c(0.851, 0.663, 0.247), markLong = c(0.639, 0.580, 0.471),
  restFrom = c(0.176, 0.435, 0.839), restTo = c(0.455, 0.706, 1.000), toneDark = c(0.20, 0.13, 0.07), selText = c(0.941, 0.812, 0.478), headText = c(0.941, 0.812, 0.478), headMuted = c(0.639, 0.580, 0.471), toastCaption = c(0.941, 0.812, 0.478), toastText = c(0.937, 0.902, 0.831),
  bandText = c(0.980, 0.941, 0.820), toneGreen = c(0.24, 0.42, 0.20), toneOchre = c(0.52, 0.36, 0.08), toneBlue = c(0.22, 0.36, 0.56), toneRed = c(0.62, 0.20, 0.16),
  glow = c(1, 0.86, 0.45), mist = c(1, 1, 1),
}

-- Klassisch: die Werte aus 0.6.0
local CLASSIC = {
  bgTop = c(0.04, 0.04, 0.07), bgBottom = c(0.04, 0.04, 0.07), popupBg = c(0.05, 0.05, 0.08),
  border = c(0.5, 0.5, 0.5), outline = c(0, 0, 0),
  sheenTop = c(1, 1, 1, 0), sheenBottom = c(1, 1, 1, 0),
  title = c(1, 0.82, 0), accent = c(1, 0.82, 0),
  text = c(1, 1, 1), muted = c(0.7, 0.7, 0.7),
  detail = c(0.6, 0.6, 0.6), soft = c(0.75, 0.75, 0.75), plain = c(0.85, 0.85, 0.85),
  dim = c(0.5, 0.5, 0.5), body2 = c(0.9, 0.9, 0.9),
  barBg = c(0.15, 0.15, 0.18, 0.9), barEdge = c(0, 0, 0, 0),
  tipText = c(1, 1, 1), tipMuted = c(0.8, 0.8, 0.8), tipBetter = c(0.4, 1, 0.4), tipAccent = c(0.6, 0.8, 1),
  barFrom = c(0.9, 0.75, 0.2), barTo = c(0.9, 0.75, 0.2),
  doneFrom = c(0.25, 0.75, 0.35), doneTo = c(0.25, 0.75, 0.35), doneText = c(0.55, 0.9, 0.6),
  btnTop = c(0.2, 0.2, 0.25, 0.9), btnBottom = c(0.2, 0.2, 0.25, 0.9), btnText = c(1, 0.82, 0),
  primTop = c(0.2, 0.2, 0.25, 0.9), primBottom = c(0.2, 0.2, 0.25, 0.9), primText = c(1, 0.82, 0),
  card = c(0, 0, 0, 0), cardBorder = c(0, 0, 0, 0), hover = c(1, 1, 1, 0.05),
  error = c(1, 0.35, 0.3), hint = c(1, 0.82, 0), live = c(0.5, 0.8, 1),
  tileName = c(1, 0.82, 0), tileNameOff = c(0.5, 0.5, 0.5), tileWhy = c(0.85, 0.85, 0.85), tileWhyOff = c(0.6, 0.5, 0.5),
  inputBg = c(0.1, 0.1, 0.14, 0.95), sliderBg = c(0.1, 0.1, 0.12, 0.7), sliderThumb = c(0.6, 0.6, 0.7, 0.9),
  flatBtn = c(0.2, 0.2, 0.25, 0.9), flatBtnOn = c(0.2, 0.4, 0.65, 1), flatInput = c(0.1, 0.1, 0.14, 0.95), flatBox = c(0.2, 0.2, 0.25, 0.9),
  flatTick = c(0.3, 0.8, 0.4, 1), toastGoal = c(0.04, 0.12, 0.06),
  whereText = c(1, 1, 1), noteText = c(1, 1, 1), valueText = c(1, 1, 1),
  markToday = c(1, 1, 1), markLong = c(1, 1, 1),
  restFrom = c(0.176, 0.435, 0.839), restTo = c(0.455, 0.706, 1.000), toneDark = c(0.20, 0.13, 0.07), selText = c(1, 0.82, 0), headText = c(1, 0.82, 0), headMuted = c(0.7, 0.7, 0.7), toastCaption = c(1, 0.82, 0), toastText = c(1, 1, 1),
  bandText = c(0.980, 0.941, 0.820), toneGreen = c(0.24, 0.42, 0.20), toneOchre = c(0.52, 0.36, 0.08), toneBlue = c(0.22, 0.36, 0.56), toneRed = c(0.62, 0.20, 0.16),
  glow = c(1, 0.86, 0.45), mist = c(1, 1, 1),
}

-- "Dunkel" (Standard, 0.11.1): eine einfarbige dunkelbraune Fläche (Rolle "surface" #1b120b, unten höchstens 6 % dunkler), die Kopfleiste etwas
-- dunkler ("headBg" #130d07), Karten und Zeilen etwas heller ("card" #261a10), Goldlinien. Schrift ist hell: Fließtext #e8dcc4, Zweitzeilen #b3a58a,
-- Überschriften Gold #f2c75a. Alle Schriftrollen halten zur Fläche mindestens 4,5 : 1 (der Probelauf rechnet es nach). Ein dunkler Schatten
-- (1 Punkt, schwarz) liegt unter jeder Schrift. Knöpfe sind ruhig (dunkle Fläche, Goldrand); kräftig (Gold) ist nur die Hauptaktion einer Seite.
local BOOK = {
  bgTop = c(0.106, 0.071, 0.043), bgBottom = c(0.0997, 0.0668, 0.0405), popupBg = c(0.106, 0.071, 0.043),
  surface = c(0.106, 0.071, 0.043), surfaceBottom = c(0.0997, 0.0668, 0.0405), headBg = c(0.075, 0.051, 0.027),
  border = c(0.431, 0.353, 0.212), outline = c(0, 0, 0),
  sheenTop = c(0.941, 0.812, 0.478, 0.10), sheenBottom = c(0.941, 0.812, 0.478, 0),
  title = c(0.949, 0.780, 0.353), accent = c(0.949, 0.780, 0.353),
  text = c(0.910, 0.863, 0.769), muted = c(0.702, 0.647, 0.541),
  detail = c(0.702, 0.647, 0.541), soft = c(0.702, 0.647, 0.541), plain = c(0.910, 0.863, 0.769),
  dim = c(0.702, 0.647, 0.541), body2 = c(0.910, 0.863, 0.769),
  barBg = c(0.059, 0.039, 0.020), barEdge = c(0.550, 0.440, 0.240), -- dunkle Rinne mit feinem Goldrand
  tipText = c(1, 1, 1), tipMuted = c(0.8, 0.8, 0.8), tipBetter = c(0.4, 1, 0.4), tipAccent = c(0.6, 0.8, 1),
  barFrom = c(0.690, 0.470, 0.110), barTo = c(0.949, 0.780, 0.300),
  doneFrom = c(0.250, 0.450, 0.140), doneTo = c(0.480, 0.720, 0.260), doneText = c(0.600, 0.850, 0.420),
  -- 0.10.1: Knöpfe wie im Aussehen Dunkel des Spiels: rot-braun mit goldener Schrift und Goldrand; ausgeschaltet ein graubraunes Feld
  btnTop = c(0.620, 0.190, 0.125), btnBottom = c(0.345, 0.072, 0.052), btnText = c(1.000, 0.880, 0.530),
  btnOffTop = c(0.470, 0.405, 0.335), btnOffBottom = c(0.345, 0.290, 0.235), btnOffText = c(0.980, 0.940, 0.860), -- 0.11.1: 4,8 : 1 auf der hellsten Stelle (vorher 4,3)
  -- 0.11.1: ruhige Knöpfe (Listenzeilen, Nebenaktionen): dunkle Fläche, Goldrand, helle Schrift; ausgeschaltet noch dunkler mit gedämpfter Schrift
  quietTop = c(0.208, 0.145, 0.092), quietBottom = c(0.157, 0.106, 0.063), quietText = c(0.910, 0.863, 0.769),
  -- 0.12.1: gewählter Umschalter (nicht die Hauptaktion): dunkle, etwas wärmere Fläche, voller Goldrand, helle Schrift (selText) - nicht Gold wie die Hauptaktion
  selTop = c(0.440, 0.305, 0.125), selBottom = c(0.320, 0.210, 0.085), -- Gutachten L6: Fläche klar heller als quietTop (etwa 1,9 : 1), dazu die Goldlinie unten (goalhubSelLine)
  quietOffTop = c(0.165, 0.114, 0.071), quietOffBottom = c(0.133, 0.090, 0.055), quietOffText = c(0.702, 0.647, 0.541),
  bandBg = c(0.180, 0.125, 0.078), -- Abschnittsbänder: ein einheitlicher gedämpfter Dunkelton (#2e2014), etwas heller als die Karte
  rowLine = c(0.949, 0.780, 0.300, 0.22),
  -- kleine quadratische Symbolknöpfe (dezenter dunkelbrauner Grund, Goldrand, Symbol in Gold) und die Rinne der Balken
  symTop = c(0.235, 0.140, 0.085), symBottom = c(0.125, 0.072, 0.042), symGlyph = c(1.000, 0.880, 0.530), symOffGlyph = c(0.780, 0.700, 0.560),
  barHi = c(1, 0.96, 0.82), barShade = c(0, 0, 0),
  primTop = c(0.980, 0.820, 0.400), primBottom = c(0.820, 0.620, 0.200), primText = c(0.110, 0.063, 0.016),
  card = c(0.149, 0.102, 0.063), cardBorder = c(0.949, 0.780, 0.300, 0.25), hover = c(0.200, 0.141, 0.082),
  error = c(1.000, 0.500, 0.420), hint = c(1.000, 0.780, 0.350), live = c(0.550, 0.780, 1.000),
  tileName = c(0.910, 0.863, 0.769), tileNameOff = c(0.702, 0.647, 0.541), tileWhy = c(0.702, 0.647, 0.541), tileWhyOff = c(0.702, 0.647, 0.541),
  inputBg = c(0.055, 0.035, 0.018, 0.90), sliderBg = c(0.055, 0.035, 0.018, 0.70), sliderThumb = c(0.851, 0.663, 0.247),
  flatBtn = c(0.400, 0.286, 0.141), flatBtnOn = c(0.620, 0.431, 0.110), flatInput = c(0.055, 0.035, 0.018, 0.90), flatBox = c(0.055, 0.035, 0.018, 0.90),
  flatTick = c(0.110, 0.063, 0.016), toastGoal = c(0.110, 0.086, 0.059),
  whereText = c(0.702, 0.647, 0.541), noteText = c(0.702, 0.647, 0.541), valueText = c(0.957, 0.918, 0.824),
  markToday = c(0.949, 0.780, 0.353), markLong = c(0.702, 0.647, 0.541),
  restFrom = c(0.176, 0.435, 0.839), restTo = c(0.455, 0.706, 1.000), toneDark = c(0.330, 0.250, 0.160), selText = c(1.000, 0.902, 0.553), headText = c(0.953, 0.878, 0.659), headMuted = c(0.753, 0.690, 0.529), toastCaption = c(0.949, 0.820, 0.450), toastText = c(0.980, 0.940, 0.820),
  bandText = c(0.980, 0.941, 0.820), toneGreen = c(0.24, 0.42, 0.20), toneOchre = c(0.52, 0.36, 0.08), toneBlue = c(0.22, 0.36, 0.56), toneRed = c(0.62, 0.20, 0.16),
  glow = c(1, 0.86, 0.45), mist = c(1, 0.96, 0.82),
  goldEdge = c(1.000, 0.880, 0.450), goldTop = c(1.000, 0.880, 0.480), goldBottom = c(0.900, 0.700, 0.270),
}

-- Farm-Fenster (0.9.2): Zustände, Liste und Bildlaufleiste. Das Fenster steht in allen Aussehen auf dunklem Grund; darum gelten diese Rollen
-- überall als helle Farben.
local function farmRoles(run, pause, done, track, thumb, alt, line, srcVendor, srcAuction, srcOwn)
  return {
    farmRun = run, farmPause = pause, farmEnd = done, listTrack = track, listThumb = thumb, listAlt = alt, listLine = line,
    -- Quellen-Zeichen in der Beuteliste (H = Händler, A = Auktionshaus, E = eigener Preis)
    farmSrcVendor = srcVendor, farmSrcAuction = srcAuction, farmSrcOwn = srcOwn,
  }
end
for name, roles in pairs({
  [WARM] = farmRoles(c(0.549, 0.757, 0.322), c(1, 0.82, 0.30), c(0.639, 0.580, 0.471), c(0, 0, 0, 0.35), c(0.851, 0.663, 0.247), c(0.941, 0.812, 0.478, 0.05), c(0.431, 0.353, 0.212, 0.6),
    c(0.639, 0.580, 0.471), c(0.937, 0.902, 0.831), c(0.851, 0.663, 0.247)),
  -- "Dunkel" (0.11.1): helle Töne auf der dunkelbraunen Fläche (grün läuft, gelb pausiert, gedämpft beendet; alle mindestens 4,5 : 1)
  [BOOK] = farmRoles(c(0.549, 0.757, 0.322), c(1, 0.82, 0.30), c(0.702, 0.647, 0.541), c(0, 0, 0, 0.35), c(0.851, 0.663, 0.247), c(0.941, 0.812, 0.478, 0.05), c(0.949, 0.780, 0.300, 0.25),
    c(0.702, 0.647, 0.541), c(0.55, 0.78, 1), c(0.851, 0.663, 0.247)),
  [CLASSIC] = farmRoles(c(0.55, 0.9, 0.6), c(1, 0.82, 0), c(0.7, 0.7, 0.7), c(0, 0, 0, 0.5), c(0.6, 0.6, 0.7, 0.9), c(1, 1, 1, 0.05), c(0.5, 0.5, 0.5, 0.6),
    c(0.7, 0.7, 0.7), c(0.5, 0.8, 1), c(1, 0.82, 0)),
}) do
  for role, value in pairs(roles) do
    name[role] = value
  end
end

-- "Veredelt": der Satz für Leder (Fensterfläche, Leiste, Knöpfe, linke Spalte). Alles, was hier nicht anders steht, kommt aus "Dunkel".
local function derive(base, over)
  local out = {}
  for role, value in pairs(base) do
    out[role] = value
  end
  for role, value in pairs(over) do
    out[role] = value
  end
  return out
end

local function hex(code, a)
  return c(tonumber(string.sub(code, 1, 2), 16) / 255, tonumber(string.sub(code, 3, 4), 16) / 255, tonumber(string.sub(code, 5, 6), 16) / 255, a)
end

local REFINED = derive(BOOK, {
  woodTop = hex("443022"), woodBottom = hex("241912"), pine = hex("102921"), pineLight = hex("29483d"),
  mint = hex("90d7b1"), amber = hex("ffbd69"), coin = hex("ffdc91"), tealInk = hex("0a5048"), paperInk = hex("352516"),
  bgTop = hex("244337"), bgBottom = hex("0d211d"), popupBg = hex("10241e"), surface = hex("203e34"), surfaceBottom = hex("0e201c"), headBg = hex("30231b"),
  border = hex("957248"), outline = hex("000000"),
  title = hex("ffdc96"), accent = hex("ffcf74"), text = hex("fff2d6"), plain = hex("fff2d6"), body2 = hex("fff2d6"),
  muted = hex("c3d4c9"), detail = hex("c7d6ca"), soft = hex("d5ddc9"), dim = hex("b6c8ba"),
  barBg = hex("0a1914"), barEdge = hex("957248"), barFrom = hex("508771"), barTo = hex("99d9b8"), restFrom = hex("3b78c8"), restTo = hex("6aa8ee"),
  doneText = hex("a2dc7c"), hint = hex("ffc766"), live = hex("9accff"), error = hex("ff8f7a"),
  btnTop = hex("a94023"), btnBottom = hex("642411"), btnText = hex("fff4d5"),
  quietTop = hex("385044"), quietBottom = hex("192e27"), quietText = hex("fff0c8"),
  quietOffTop = hex("2d4039"), quietOffBottom = hex("1b2b26"), quietOffText = hex("bec9bc"),
  primTop = hex("a94023"), primBottom = hex("642411"), primText = hex("fff4d5"),
  btnOffTop = hex("5a4a40"), btnOffBottom = hex("3d322a"), btnOffText = hex("f0e2bc"),
  selTop = hex("f6da9c"), selBottom = hex("c49450"), selText = hex("28180a"),
  symTop = hex("473226"), symBottom = hex("261c17"), symGlyph = hex("ffdc96"), symOffGlyph = hex("c3b08a"),
  goldEdge = hex("d6ac6c"), goldTop = hex("f2d073"), goldBottom = hex("cc9c33"),
  card = c(0.906, 0.780, 0.431, 0.06), cardBorder = c(0.906, 0.780, 0.431, 0.28), hover = c(0.906, 0.780, 0.431, 0.10), rowLine = c(0.906, 0.780, 0.431, 0.22),
  bandBg = hex("193d32"), headText = hex("ffda96"), headMuted = hex("c0d3c7"), markToday = hex("f2cd6a"), markLong = hex("c3b08a"),
  tileName = hex("f0e2bc"), tileNameOff = hex("c3b08a"), tileWhy = hex("c0d3c7"), tileWhyOff = hex("c3b08a"), valueText = hex("f0e2bc"),
  whereText = hex("c0d3c7"), noteText = hex("c0d3c7"), toastCaption = hex("ffd792"), toastText = hex("f0e2bc"), bandText = hex("ffdb91"),
  inputBg = c(0.05, 0.03, 0.02, 0.90), sliderBg = c(0.05, 0.03, 0.02, 0.70), sliderThumb = hex("b8923f"),
  flatBox = c(0.05, 0.03, 0.02, 0.90), flatInput = c(0.05, 0.03, 0.02, 0.90),
  farmRun = hex("a6e59b"), farmPause = hex("ffc268"), farmEnd = hex("c3b08a"), farmSrcVendor = hex("c3b08a"), farmSrcAuction = hex("9accff"), farmSrcOwn = hex("f2cd6a"),
  listTrack = c(0, 0, 0, 0.35), listThumb = hex("b8923f"), listAlt = c(0.906, 0.780, 0.431, 0.06), listLine = c(0.906, 0.780, 0.431, 0.25),
  -- Rahmen, Pergament und Lesezeichen (nur "Veredelt")
  frameGold = hex("bf9256"), frameInner = hex("5e4328"), corner = hex("f1cf88"),
  sheetTop = hex("fdf2d4"), sheetBottom = hex("e7cfa3"), sheetEdge = hex("896334"), sheetLight = hex("fff8de"), sheetLine = hex("c5a16b"),
  tabIdle = hex("312219"), tabIdleEdge = hex("62482d"), tabOnTop = hex("483221"), tabOnBottom = hex("583e23"), tabOnEdge = hex("f9ca71"), tabOnText = hex("ffe09c"),
  nowFill = c(0.612, 0.184, 0.122, 0.20), nowEdge = hex("9c2f1f"),
})

-- "Veredelt" auf Pergament: dunkle Tinte, keine hellen Rollen. Jede Rolle, die als Schrift dient, hält zum Pergament mindestens 4,5 : 1
-- (von Hand nachgerechnet, ohne Prüfpunkt im Probelauf). Knöpfe, Balken und "?" bringen ihre eigene (Leder-)Fläche mit und nutzen den Leder-Satz.
local ink, ink2, red = hex("2c1d0c"), hex("57431f"), hex("6a2410")
local PARCHMENT = derive(REFINED, {
  title = red, accent = hex("7a5c26"), text = ink, plain = ink, body2 = ink, muted = ink2, detail = ink2, soft = ink2, dim = ink2,
  headText = hex("4a1d0c"), headMuted = ink2, valueText = ink, whereText = ink2, noteText = ink2,
  doneText = hex("2c5410"), hint = hex("5e3900"), live = hex("17427e"), error = hex("8a160c"),
  tileName = ink, tileNameOff = ink2, tileWhy = ink2, tileWhyOff = ink2, markToday = red, markLong = ink2,
  goldEdge = hex("7a5c26"), border = hex("7a5c26"),
  card = c(0.47, 0.31, 0.08, 0.07), cardBorder = c(0.478, 0.361, 0.149, 0.45), hover = c(0.47, 0.31, 0.08, 0.14), rowLine = c(0.478, 0.361, 0.149, 0.35),
  inputBg = hex("f4ead0"), sliderBg = c(0.47, 0.31, 0.08, 0.18), sliderThumb = hex("8b6a2c"), flatBox = hex("f4ead0"), flatInput = hex("f4ead0"),
  farmRun = hex("2c5410"), farmPause = hex("6e4300"), farmEnd = ink2, farmSrcVendor = ink2, farmSrcAuction = hex("17427e"), farmSrcOwn = red,
  listTrack = c(0.47, 0.31, 0.08, 0.14), listThumb = hex("8b6a2c"), listAlt = c(0.47, 0.31, 0.08, 0.07), listLine = c(0.478, 0.361, 0.149, 0.35),
  bandText = red, nowFill = c(0.612, 0.184, 0.122, 0.13),
})

Theme.palettes = { refined = REFINED, book = BOOK, warm = WARM, classic = CLASSIC, parchment = PARCHMENT }

---------------------------------------------------------------------------
-- Welches Aussehen gilt?
---------------------------------------------------------------------------

local chosen -- "refined", "book", "warm" oder "classic", beim ersten Bauen gemerkt (ein Wechsel gilt erst nach /reload)

-- Ohne gespeicherte Wahl oder bei einem unbekannten Wert gilt "refined" (das Aussehen "Veredelt"); es braucht keine Grafik des Spiels als Pflicht.
local function lookName()
  if chosen then
    return chosen
  end
  local db = ns.db
  if db then
    local value = type(db.settings) == "table" and db.settings.look or nil
    if value == "classic" or value == "warm" or value == "book" then
      chosen = value
    else
      chosen = "refined"
    end
    return chosen
  end
  return "warm" -- noch keine gespeicherten Daten: Vorgabe, nicht merken
end

function Theme.look()
  return lookName()
end

-- "Modern gebaut": eigene flache Flächen statt Vorlagen des Spiels (warm und book)
local function isWarm()
  return lookName() ~= "classic"
end

function Theme.warm()
  return isWarm()
end

-- Das Gerüst von "Dunkel" (eigene Flächen, Karten, Hauptfenster mit zwei Spalten): gilt für "Dunkel" und "Veredelt"
function Theme.book()
  local name = lookName()
  return name == "book" or name == "refined"
end

-- Nur "Veredelt" (Standard): Leder, Goldrahmen, Pergament
function Theme.refined()
  return lookName() == "refined"
end

-- Auf welcher Fläche liegt ein Teil? "paper" (Pergament) oder "leather". Das erste Feld goalhubSurface am Teil selbst oder an seinen Eltern zählt.
local function surfaceOf(region)
  for _ = 1, 30 do
    if type(region) ~= "table" then
      break
    end
    local own = rawget(region, "goalhubSurface")
    if own then
      return own
    end
    local getter = region.GetParent
    if type(getter) ~= "function" then
      break
    end
    local ok, parent = pcall(getter, region)
    region = ok and parent or nil
  end
  return "leather"
end

function Theme.onPaper(region)
  return lookName() == "refined" and surfaceOf(region) == "paper"
end

-- Vergisst die gemerkte Wahl (nur für den Probelauf: so wirkt ein "/reload")
function Theme.forget()
  chosen = nil
  if ns.Skin then
    ns.Skin.forget()
  end
end

local function palette(region)
  local name = lookName()
  if name == "refined" then
    if region and surfaceOf(region) == "paper" then
      return PARCHMENT
    end
    return REFINED
  end
  if name == "book" then
    return BOOK
  end
  return name == "warm" and WARM or CLASSIC
end

-- region (wahlweise): das Teil, das die Farbe bekommt; in "Veredelt" entscheidet seine Fläche, welcher Satz gilt
function Theme.c(role, region)
  return palette(region)[role] or WARM.text
end

function Theme.rgba(role, alpha, region)
  local v = palette(region)[role] or WARM.text
  return v[1], v[2], v[3], alpha or v[4]
end

-- Färbt einen Text mit einer Farbe aus dem Satz
function Theme.textColor(fs, role, alpha)
  fs:SetTextColor(Theme.rgba(role, alpha, fs))
end

-- Färbt eine Textur einfarbig
local function fill(tex, role, alpha)
  Compat.solidColor(tex, Theme.rgba(role, alpha, tex))
end
Theme.fill = fill

-- Die Tinte und das Papier bilden eine Einheit, auch wenn der restliche Hub
-- ein älteres Aussehen nutzt. Keine Änderung der gewählten Oberfläche.
local coachColors = {
  forest={.048,.119,.099}, green={.108,.225,.186}, green2={.139,.272,.219},
  dark={.052,.137,.116}, line={.39,.42,.315}, gold={.94,.732,.356},
  white={.984,.95,.848}, cream={.978,.932,.795}, soft={.771,.84,.757},
  honey={1,.84,.51}, mint={.575,.919,.739}, peach={1,.695,.519},
  ink={.128,.195,.161}, dim={.275,.305,.251}, rust={.484,.229,.092},
  highlight={.924,.865,.677}, paper={.948,.896,.755}, hr={.761,.68,.495},
}
function Theme.coachText(fs, key)
  local c = coachColors[key]
  fs:SetTextColor(c[1],c[2],c[3],1)
end

function Theme.coachTint(t, key, top)
  local c = coachColors[key]
  if top then Compat.gradient(t,"VERTICAL",c,coachColors[top])
  else Compat.solidColor(t,c[1],c[2],c[3],1) end
end

local function scaled(v, factor, alpha)
  return { math.min(1, v[1] * factor), math.min(1, v[2] * factor), math.min(1, v[3] * factor), alpha or v[4] }
end

-- Verlauf aus zwei Farben des Satzes. VERTICAL: fromRole unten, toRole oben. HORIZONTAL: fromRole links, toRole rechts.
-- factor macht beide Farben heller (> 1) oder dunkler (< 1); alpha ersetzt die Deckkraft beider.
local function gradient(tex, orientation, fromRole, toRole, factor, alpha)
  local pal = palette(tex)
  local from, to = pal[fromRole] or pal.text, pal[toRole] or pal.text
  factor = factor or 1
  Compat.gradient(tex, orientation, scaled(from, factor, alpha), scaled(to, factor, alpha))
end
Theme.gradient = gradient

local function newTex(frame, layer, sub)
  return frame:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
end

-- 0.11.1: n Bildschirmpunkte (Pixel) in Einheiten des Fensters, damit eine 1-Punkt-Linie genau einen Bildschirmpunkt breit ist und nicht verwaschen
-- aussieht. Gerechnet aus der echten Bildschirmhöhe (GetPhysicalScreenSize) und dem Maßstab des Fensters (GetEffectiveScale): ein Bildschirmpunkt ist
-- 768 / Bildschirmhöhe / Maßstab Einheiten groß. Fehlt eine der beiden Angaben, gilt n unverändert. frame: Teil, dessen Maßstab gilt (Vorgabe UIParent).
-- Annahme, im Spiel prüfen: GetPhysicalScreenSize liefert Breite und Höhe in Bildschirmpunkten, GetEffectiveScale des Fensters ist der Maßstab zu 768.
function Theme.pixel(n, frame)
  n = tonumber(n) or 1
  local okSize, _, height = Compat.try("GetPhysicalScreenSize")
  if not okSize or type(height) ~= "number" or height ~= height or height <= 0 then
    return n
  end
  local okScale, scale = Compat.callMethod(frame or UIParent, "GetEffectiveScale")
  if not okScale or type(scale) ~= "number" or scale ~= scale or scale <= 0 then
    return n
  end
  local value = n * 768 / height / scale
  if value ~= value or value <= 0 or value > n * 4 then
    return n -- unplausibel: lieber die Vorgabe als eine unsichtbare oder riesige Linie
  end
  return value
end

-- Vier Linien um ein Fenster: offset 0 = innen am Rand, -1 = außen um den Rand herum
local EDGE_NAMES = { "top", "bottom", "left", "right" }

local function newEdges(frame, layer, sub, offset, thickness, role, alpha)
  local e = {}
  e.top = newTex(frame, layer, sub)
  e.top:SetPoint("TOPLEFT", frame, "TOPLEFT", offset, -offset)
  e.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -offset, -offset)
  e.top:SetHeight(thickness)
  e.bottom = newTex(frame, layer, sub)
  e.bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", offset, offset)
  e.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -offset, offset)
  e.bottom:SetHeight(thickness)
  e.left = newTex(frame, layer, sub)
  e.left:SetPoint("TOPLEFT", frame, "TOPLEFT", offset, -offset)
  e.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", offset, offset)
  e.left:SetWidth(thickness)
  e.right = newTex(frame, layer, sub)
  e.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -offset, -offset)
  e.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -offset, offset)
  e.right:SetWidth(thickness)
  for _, name in ipairs(EDGE_NAMES) do
    fill(e[name], role, alpha)
  end
  return e
end

local function edgeColor(e, role, alpha)
  for _, name in ipairs(EDGE_NAMES) do
    fill(e[name], role, alpha)
  end
end

local function edgeShown(e, shown)
  for _, name in ipairs(EDGE_NAMES) do
    e[name]:SetShown(shown and true or false)
  end
end

-- Vier Linien um eine beliebige Region (zum Beispiel ein Symbol), thickness Punkte dick, außen um die Region herum. Liefert die vier Texturen.
function Theme.ring(parent, around, layer, sub, role, thickness, alpha)
  thickness = Theme.pixel(thickness or 1, parent) -- 0.11.1: auf das Pixelraster gerechnet
  local e = {}
  e.top = newTex(parent, layer, sub)
  e.top:SetPoint("BOTTOMLEFT", around, "TOPLEFT", -thickness, 0)
  e.top:SetPoint("BOTTOMRIGHT", around, "TOPRIGHT", thickness, 0)
  e.top:SetHeight(thickness)
  e.bottom = newTex(parent, layer, sub)
  e.bottom:SetPoint("TOPLEFT", around, "BOTTOMLEFT", -thickness, 0)
  e.bottom:SetPoint("TOPRIGHT", around, "BOTTOMRIGHT", thickness, 0)
  e.bottom:SetHeight(thickness)
  e.left = newTex(parent, layer, sub)
  e.left:SetPoint("TOPRIGHT", around, "TOPLEFT", 0, 0)
  e.left:SetPoint("BOTTOMRIGHT", around, "BOTTOMLEFT", 0, 0)
  e.left:SetWidth(thickness)
  e.right = newTex(parent, layer, sub)
  e.right:SetPoint("TOPLEFT", around, "TOPRIGHT", 0, 0)
  e.right:SetPoint("BOTTOMLEFT", around, "BOTTOMRIGHT", 0, 0)
  e.right:SetWidth(thickness)
  for _, name in ipairs(EDGE_NAMES) do
    fill(e[name], role, alpha)
  end
  return e
end

-- Farben der Qualität eines Gegenstands für Rahmen in "warm" und "classic" (etwas dunkler als im Spiel)
local QUALITY = {
  [0] = c(0.50, 0.50, 0.50), [2] = c(0.10, 0.60, 0.10), [3] = c(0.05, 0.38, 0.80), [4] = c(0.58, 0.20, 0.85),
  [5] = c(0.90, 0.45, 0.00), [6] = c(0.80, 0.62, 0.30), [7] = c(0.00, 0.62, 0.80),
}

-- "Dunkel" (0.11.1): die echten Farben der Qualität, wie die Ränder in den Taschen des Spiels (grau, grün, blau, episch, legendär, Erbstück, Marke).
-- Fehlt die Qualität (leerer Platz, kein Gegenstand) oder ist sie "gewöhnlich", gilt gedämpftes Gold (BOOK_RIM_NONE).
local QUALITY_BOOK = {
  [0] = c(0.616, 0.616, 0.616), [2] = c(0.118, 1.000, 0.000), [3] = c(0.000, 0.439, 0.867), [4] = c(0.639, 0.208, 0.933),
  [5] = c(1.000, 0.502, 0.000), [6] = c(0.902, 0.800, 0.502), [7] = c(0.000, 0.800, 1.000),
}
Theme.QUALITY_BOOK = QUALITY_BOOK
local BOOK_RIM_NONE = 0.35 -- Deckkraft des Goldrands ohne Qualität
local BOOK_RIM_HOVER = 0.8 -- ... unter der Maus
local BOOK_RIM_OFF = 0.18 -- ... inaktiv
local BOOK_RIM_PAPER = 0.85 -- "Veredelt" auf Pergament: der Rand ohne Qualität ist kräftig braun

-- Färbt die vier Linien eines Rahmens (Theme.ring) nach der Qualität ("Dunkel": echte Qualitätsfarben, sonst gedämpftes Gold; bei hover voll)
function Theme.paintQuality(rim, quality, hover)
  local v = QUALITY_BOOK[quality or -1]
  for _, name in ipairs(EDGE_NAMES) do
    if v then
      Compat.solidColor(rim[name], v[1], v[2], v[3], 1)
    else
      fill(rim[name], "goldEdge", hover and BOOK_RIM_HOVER or (Theme.onPaper(rim[name]) and BOOK_RIM_PAPER or BOOK_RIM_NONE))
    end
  end
end

-- Der Rand eines Symbols (Theme.icon) nach seinem Zustand: Qualitätsfarbe (voll sichtbar, inaktiv gedämpft) oder gedämpftes Gold; unter der Maus heller
local function paintIconRim(icon)
  local border = icon.goalhubBorder
  if not border then
    return
  end
  local v = QUALITY_BOOK[icon.goalhubQuality or -1]
  if v then
    Compat.solidColor(border, v[1], v[2], v[3], icon.goalhubInactive and 0.5 or 1)
  else
    local r, g, b = Theme.rgba("goldEdge", nil, border)
    local alpha = icon.goalhubInactive and BOOK_RIM_OFF or (icon.goalhubHover and BOOK_RIM_HOVER or (Theme.onPaper(border) and BOOK_RIM_PAPER or BOOK_RIM_NONE))
    Compat.solidColor(border, r, g, b, alpha)
  end
end

-- Rand eines Symbols in der Farbe der Qualität (Farm-Sitzung: Beute, Auktionshaus). quality nil oder gewöhnlich: gedämpftes Gold. "Dunkel": ein
-- dünner Rand in der echten Qualitätsfarbe wie in den Taschen des Spiels; Modern warm und klassisch: die Fläche hinter dem Symbol. Setzt vorher alles
-- zurück, was ein früherer Aufruf eingestellt hat (Zeilen werden wiederverwendet).
function Theme.tintIcon(icon, quality)
  local border = icon and icon.goalhubBorder
  if not border then
    return
  end
  if icon.goalhubBookRim then
    icon.goalhubQuality = quality
    paintIconRim(icon)
    return
  end
  local v = QUALITY[quality or -1]
  if v then
    Compat.solidColor(border, v[1], v[2], v[3], 1)
  else
    fill(border, "cardBorder")
  end
end

-- Symbol "inaktiv" zeigen (entsättigt, Rand gedämpft) oder wieder normal. Nur im Aussehen "Dunkel" mit Wirkung auf den Rand.
function Theme.setIconInactive(icon, inactive)
  if not icon then
    return
  end
  icon.goalhubInactive = inactive and true or false
  pcall(icon.SetDesaturated, icon, inactive and true or false)
  if icon.goalhubBookRim then
    paintIconRim(icon)
  end
end

-- Symbol unter der Maus: der Rand wird heller (nur "Dunkel")
function Theme.setIconHover(icon, on)
  if icon and icon.goalhubBookRim then
    icon.goalhubHover = on and true or false
    paintIconRim(icon)
  end
end

-- Farbe der Qualität für Text auf dunklem Grund (r, g, b): die Farben der Gegenstandsnamen im Spiel, das Blau etwas heller, damit es lesbar bleibt.
-- Plunder (grau) hält mindestens #9d9d9d.
local QUALITY_TEXT = {
  [0] = c(0.62, 0.62, 0.62), [1] = c(1, 1, 1), [2] = c(0.12, 1, 0), [3] = c(0.30, 0.62, 1), [4] = c(0.78, 0.45, 1),
  [5] = c(1, 0.50, 0), [6] = c(0.90, 0.80, 0.50), [7] = c(0.30, 0.80, 1),
}

function Theme.qualityTextRGB(quality)
  local v = QUALITY_TEXT[quality or 1] or QUALITY_TEXT[1]
  return v[1], v[2], v[3]
end

-- Klassenfarbe aus RAID_CLASS_COLORS (r, g, b); fehlt sie, die Farbe "headText". Annahme, im Spiel prüfen: RAID_CLASS_COLORS[token] mit r, g, b.
function Theme.classColor(token)
  local all = rawget(_G, "RAID_CLASS_COLORS")
  local entry = type(all) == "table" and token and all[token] or nil
  if type(entry) == "table" and type(entry.r) == "number" and type(entry.g) == "number" and type(entry.b) == "number" then
    return entry.r, entry.g, entry.b
  end
  return Theme.rgba("headText")
end

-- Zierrahmen um eine Fläche (zum Beispiel das 3D-Modell): feine dunkle Linie und vier Zierecken in accent. Liefert die Texturen.
function Theme.ornate(frame, layer, sub)
  local parts = { edges = newEdges(frame, layer or "OVERLAY", sub or 1, 0, Theme.pixel(1, frame), "border") }
  parts.corners = {}
  local length, thick = 12, 2
  for _, spec in ipairs({ { "TOPLEFT", 1, -1 }, { "TOPRIGHT", -1, -1 }, { "BOTTOMLEFT", 1, 1 }, { "BOTTOMRIGHT", -1, 1 } }) do
    local point, dx, dy = spec[1], spec[2], spec[3]
    local h = newTex(frame, layer or "OVERLAY", (sub or 1) + 1)
    h:SetSize(length, thick)
    h:SetPoint(point, frame, point, dx * 2, dy * 2)
    fill(h, "accent")
    local v = newTex(frame, layer or "OVERLAY", (sub or 1) + 1)
    v:SetSize(thick, length)
    v:SetPoint(point, frame, point, dx * 2, dy * 2)
    fill(v, "accent")
    parts.corners[#parts.corners + 1] = h
    parts.corners[#parts.corners + 1] = v
  end
  return parts
end

-- Verlauf in der Farbe einer Rolle, dessen Deckkraft von fromAlpha auf toAlpha läuft (zum Beispiel ein weicher Schatten)
function Theme.ramp(tex, orientation, role, fromAlpha, toAlpha)
  local v = palette(tex)[role] or WARM.text
  Compat.gradient(tex, orientation, { v[1], v[2], v[3], fromAlpha }, { v[1], v[2], v[3], toAlpha })
end

---------------------------------------------------------------------------
-- Schriften
---------------------------------------------------------------------------

-- Art -> { Datei, Größe, Farbname (warm), Schrift des Spiels (klassisch) }
local KINDS = {
  window = { FRIZ, 13, "title", "GameFontNormal" }, -- Fenstertitel
  section = { FRIZ, 10, "title", "GameFontNormal" }, -- Abschnittsüberschrift
  body = { ARIAL, 12, "text", "GameFontHighlightSmall" }, -- normaler Text
  bodyStrong = { ARIAL, 12, "text", "GameFontHighlight" }, -- Beschriftungen von Kästchen, Kontrollsatz
  line = { ARIAL, 11, "text", "GameFontHighlightSmall" }, -- Zeilen der Leiste
  note = { ARIAL, 10, "muted", "GameFontHighlightSmall" }, -- graue Zeile, Fußzeile
  intro = { ARIAL, 11, "muted", "GameFontHighlightSmall" }, -- Satz "wofür ist das" unter einer Überschrift
  label = { ARIAL, 11, "muted", "GameFontNormal" }, -- Feldbeschriftung
  rowTitle = { ARIAL, 12, "title", "GameFontNormal" }, -- Titel einer Zeile im Hauptfenster
  heading = { ARIAL, 14, "text", "GameFontNormal" }, -- Frage eines Schrittes
  big = { ARIAL, 15, "text", "GameFontNormal" }, -- Name im Toast
  hero = { ARIAL, 17, "text", "GameFontNormalLarge" }, -- die wichtigste Zahl einer Seite (Zusammenfassung im Reiter Farmen)
  clock = { ARIAL, 17, "text", "GameFontNormalLarge" }, -- 0.10.1: die Uhr der Farm-Sitzung (im Aussehen Dunkel die größte Zahl des Fensters)
  btn = { ARIAL, 12, "btnText", "GameFontNormal", nil, "dark" },
  btnSmall = { ARIAL, 11, "btnText", "GameFontNormal", nil, "dark" },
  input = { ARIAL, 12, "text", "ChatFontNormal" },
  status = { ARIAL, 12, "error", "GameFontNormal" },
  -- "Dunkel": Überschriften der Spalten und Name des Charakters in MORPHEUS (Rückfall FRIZQT), Zahlen in ARIALN. Jede Schrift hat einen dunklen
  -- Schatten (1 Punkt schwarz), weil sie auf dunklem Grund steht.
  band = { FRIZ, 10, "bandText", "GameFontNormal", nil, "dark" },
  bandCount = { ARIAL, 10, "bandText", "GameFontHighlightSmall", nil, "dark" },
  bookHead = { FRIZ, 13, "headText", "GameFontNormal", nil, "dark" },
  headNote = { ARIAL, 10, "headMuted", "GameFontHighlightSmall", nil, "dark" },
  toastCaption = { FRIZ, 10, "toastCaption", "GameFontNormal", nil, "dark" },
  toastBig = { ARIAL, 15, "toastText", "GameFontNormal", nil, "dark" },
  display = { MORPHEUS, 22, "title", "GameFontNormalLarge", FRIZ },
  displaySmall = { MORPHEUS, 16, "title", "GameFontNormal", FRIZ },
  number = { ARIAL, 12, "text", "GameFontHighlightSmall" },
}
-- Alte Namen der Schriften des Spiels (Aufrufer aus 0.6.0) -> Art
local LEGACY_KIND = { GameFontNormal = "label", GameFontHighlight = "bodyStrong", GameFontHighlightSmall = "body" }

-- "Dunkel" (0.8.1): größere Schriften (Art -> { Datei, Größe, Rolle }); was hier fehlt, gilt wie in KINDS
local BOOK_KINDS = {
  window = { FRIZ, 14, "title" },
  section = { FRIZ, 11, "title" },
  body = { ARIAL, 13, "text" },
  bodyStrong = { ARIAL, 13, "text" },
  line = { ARIAL, 12, "text" },
  note = { ARIAL, 11, "muted" },
  intro = { ARIAL, 12, "muted" },
  label = { ARIAL, 12, "muted" },
  rowTitle = { ARIAL, 13, "title" },
  heading = { ARIAL, 15, "text" },
  big = { ARIAL, 16, "text" },
  hero = { ARIAL, 18, "text" },
  clock = { ARIAL, 20, "text" }, -- 0.10.1 Feinschliff: größer als die Kennzahlen (heading 15), damit die Uhr die größte Zahl im Fenster ist
  input = { ARIAL, 13, "text" },
  status = { ARIAL, 12, "error" },
  display = { MORPHEUS, 24, "title", nil, FRIZ },
  displaySmall = { MORPHEUS, 20, "title", nil, FRIZ },
  number = { ARIAL, 12, "text" },
  -- Schrift auf farbigem Grund (Abschnittsbalken) und in der Kopfleiste: hell
  band = { FRIZ, 11, "bandText", "GameFontNormal", nil, "dark" },
  bandCount = { ARIAL, 11, "bandText", "GameFontHighlightSmall", nil, "dark" },
  bookHead = { FRIZ, 14, "headText", "GameFontNormal", nil, "dark" },
  headNote = { ARIAL, 11, "headMuted", "GameFontHighlightSmall", nil, "dark" },
}

-- "Veredelt": Fensterüberschriften in Morpheus, Zeilentitel und Knöpfe in Friz Quadrata, nichts kleiner als 11,5; was hier fehlt, gilt wie in "Dunkel"
local REFINED_KINDS = {
  window = { FRIZ, 16, "title", nil, FRIZ },
  section = { FRIZ, 12, "title" },
  note = { ARIAL, 11.5, "muted" },
  intro = { ARIAL, 12, "muted" },
  rowTitle = { FRIZ, 13, "text" },
  band = { FRIZ, 12, "bandText", "GameFontNormal", nil, "dark" },
  bandCount = { ARIAL, 11.5, "bandText", "GameFontHighlightSmall", nil, "dark" },
  bookHead = { FRIZ, 13, "headText", "GameFontNormal", nil, "dark" },
  headNote = { FRIZ, 16, "title", "GameFontNormal", FRIZ },
  display = { FRIZ, 22, "title", nil, FRIZ },
  displaySmall = { FRIZ, 17, "title", nil, FRIZ },
  btn = { FRIZ, 11.5, "quietText" },
  btnSmall = { ARIAL, 11.5, "quietText" }, -- schmale Knöpfe (Leiste, "?"): Arial Narrow, damit nichts abgeschnitten wird
}

local fontNames -- Art -> Name der eigenen Schrift (nur "warm"; fehlt ein Eintrag, gilt die Schrift des Spiels); Art .. "Dk" = auf dunklem Grund
local paperNames -- "Veredelt": Art -> Name der Schrift auf Pergament (dunkle Tinte, ohne Schatten)

-- 0.17.1 Russisch: FRIZQT, ARIALN und MORPHEUS sind fest gesetzt; die Lateinschriften (FRIZQT, MORPHEUS) kennen keine kyrillischen Zeichen.
-- Ist Russisch die Sprache von GoalHub, gilt im russischen Client die Standardschrift des Spiels (STANDARD_TEXT_FONT). In einem anderen Client
-- zuerst die kyrillische Fassung (FRIZQT___CYR, MORPHEUS_CYR), dann ARIALN. Annahme, im Spiel prüfen: diese Dateien gibt es und ARIALN enthält
-- kyrillische Zeichen. Keine eigene Schriftdatei im Paket. Liefert die Liste der Dateien in der Reihenfolge, in der sie versucht werden.
local CYRILLIC = { ["Fonts\\FRIZQT__.TTF"] = "Fonts\\FRIZQT___CYR.TTF", ["Fonts\\MORPHEUS.TTF"] = "Fonts\\MORPHEUS_CYR.TTF" }
local function fontCandidates(path)
  if ns.lang ~= "ru" then
    return { path }
  end
  local standard = rawget(_G, "STANDARD_TEXT_FONT")
  if Compat.locale() == "ruRU" and type(standard) == "string" and standard ~= "" then
    return { standard }
  end
  if CYRILLIC[path] then
    return { CYRILLIC[path], ARIAL }
  end
  return { ARIAL }
end
Theme.fontCandidates = fontCandidates
function Theme.fontFile(path)
  return fontCandidates(path)[1]
end

-- Legt eine Schrift an (oder stellt eine vorhandene neu ein): Datei, Größe, Farbe der Rolle, schwarzer Schatten (1 Punkt, keine Kontur).
local function makeFont(name, spec, role, onPaper)
  local font = rawget(_G, name)
  if type(font) ~= "table" and type(CreateFont) == "function" then
    local ok, made = pcall(CreateFont, name)
    font = ok and made or nil
  end
  if type(font) ~= "table" then
    return false
  end
  local okSet, result = false, nil
  local list = fontCandidates(spec[1])
  for index, file in ipairs(list) do
    okSet, result = pcall(font.SetFont, font, file, spec[2], "")
    if okSet and result ~= false and (index == #list or result) then
      break -- bei mehreren Möglichkeiten (Russisch) zählt nur ein sicherer Erfolg, sonst folgt die nächste Datei
    end
    okSet = false
  end
  if not okSet and spec[5] then
    okSet, result = pcall(font.SetFont, font, fontCandidates(spec[5])[1], spec[2], "") -- Rückfall, wenn die Schrift fehlt
  end
  if not (okSet and result ~= false) then
    return false
  end
  local r, g, b, a = Theme.rgba(role, nil, onPaper and { goalhubSurface = "paper" } or nil)
  pcall(font.SetTextColor, font, r, g, b, a)
  pcall(font.SetShadowColor, font, 0, 0, 0, onPaper and 0 or 1)
  pcall(font.SetShadowOffset, font, onPaper and 0 or 1, onPaper and 0 or -1)
  return true
end

local fontLook -- für welches Aussehen die Schriften eingestellt sind (nil: nur vorläufig, die gespeicherte Wahl war noch nicht da)

local function ensureFonts()
  -- Die Wahl des Aussehens steht erst mit den gespeicherten Daten fest (lookName gibt davor "warm" zurück, ohne es zu merken). Wer vorher
  -- eine Schrift braucht, bekommt die vorläufige; sie wird neu eingestellt, sobald die Daten da sind (die Schriften sind benannte Objekte,
  -- alle Texte folgen von selbst). Reine Absicherung: Im Spiel entstehen die Fenster erst nach dem Laden der Daten. Die blasse Schrift in
  -- 0.8.0 kam nicht von dieser Reihenfolge.
  local look = lookName()
  if fontNames and fontLook == look .. "/" .. ns.lang and ns.db then
    return
  end
  fontNames, paperNames = {}, {}
  fontLook = ns.db and (look .. "/" .. ns.lang) or nil
  local book = Theme.book()
  local refined = Theme.refined()
  for kind, spec in pairs(KINDS) do
    local base = string.upper(string.sub(kind, 1, 1)) .. string.sub(kind, 2)
    if book then
      spec = (refined and REFINED_KINDS[kind]) or BOOK_KINDS[kind] or spec
    end
    local role = spec[3]
    -- "Veredelt" hat eigene Namen, damit ein Wechsel (Probelauf) keine Schrift von "Dunkel" umfärbt
    local name = (refined and "GoalHubFontR" or "GoalHubFont") .. base
    if makeFont(name, spec, role) then
      fontNames[kind] = name
    end
    if refined and makeFont(name .. "Paper", spec, role, true) then
      paperNames[kind] = name .. "Paper"
    end
  end
end

-- Sprachwechsel (Core.languageChanged): stellt die benannten Schriften neu ein, die Fenster folgen von selbst
function Theme.languageChanged()
  if fontNames and isWarm() then
    ensureFonts()
  end
end

-- Name der Schrift zu einer Art (für CreateFontString und SetFontObject)
function Theme.font(kind, region)
  local spec = KINDS[kind] or KINDS.body
  if not isWarm() then
    return spec[4]
  end
  ensureFonts()
  if paperNames and paperNames[kind] and region and Theme.onPaper(region) then
    return paperNames[kind]
  end
  return fontNames[kind] or spec[4]
end

-- Ein Text. kind: eine Art aus KINDS (oder ein alter Name einer Schrift des Spiels). Ohne Schrift fällt es auf einen Text ohne Vorlage zurück.
function Theme.text(parent, kind)
  if kind and not KINDS[kind] then
    kind = LEGACY_KIND[kind] or "body"
  end
  local ok, fs = pcall(parent.CreateFontString, parent, nil, "OVERLAY", Theme.font(kind or "body", parent))
  if not ok or type(fs) ~= "table" then
    fs = parent:CreateFontString(nil, "OVERLAY")
  end
  fs:SetJustifyH("LEFT")
  return fs
end

-- Breite einer Beschriftung ohne Umbruch: im Spiel kann GetStringWidth bei zu schmalem Feld die umbrochene Breite nennen
function Theme.textWidth(fs, fallback)
  local width
  if fs.GetUnboundedStringWidth then
    width = fs:GetUnboundedStringWidth()
  end
  if type(width) ~= "number" or width ~= width or width <= 0 then
    width = fs:GetStringWidth()
  end
  if type(width) ~= "number" or width ~= width or width <= 0 then
    return fallback
  end
  return math.ceil(width)
end

-- Setzt die Schrift einer Art auf einen Text (SetFontObject setzt die Farbe zurück: danach Theme.textColor)
function Theme.setFont(fs, kind)
  Compat.callMethod(fs, "SetFontObject", Theme.font(kind, fs))
end

---------------------------------------------------------------------------
-- Fenster
---------------------------------------------------------------------------

-- Deckkraft der Fensterfläche nachstellen (zum Beispiel aus den Einstellungen der Leiste)
function Theme.setWindowAlpha(parts, alpha)
  if not parts or not parts.bg then
    return
  end
  if parts.paper then
    -- "Dunkel" (0.10.1): die Einstellung "Deckkraft" gilt für die Fensterfläche, aber nie unter 0,85 (sonst schimmert das Spiel durch und die
    -- Schrift verliert Kontrast); Menüs und Rückfragen sind ganz deckend. Die Fläche ist einfarbig, unten höchstens 6 % dunkler.
    alpha = math.max(alpha or 0.95, 0.85)
    parts.alpha = alpha
    gradient(parts.bg, "VERTICAL", "surfaceBottom", "surface", 1, alpha)
    parts.bg.goalhubAlpha = alpha
    return
  end
  parts.alpha = alpha
  if parts.bare then
    -- Fenster ohne Flächen-Baukasten ("Dunkel", zum Beispiel die Meldung "Ziel erreicht" mit ihrer Erfolgsgrafik): dunkler Grund darunter
    fill(parts.bg, parts.bgRole or "toastGoal", alpha)
  elseif isWarm() then
    gradient(parts.bg, "VERTICAL", "bgBottom", "bgTop", 1, alpha)
  else
    fill(parts.bg, parts.bgRole or (parts.popup and "popupBg" or "bgTop"), alpha)
  end
  parts.bg.goalhubAlpha = alpha
end

-- Kleine Eckzierden: an jeder Ecke ein Winkel aus zwei Strichen, innen an der feinen zweiten Linie. Eigene Formen aus Flächen,
-- keine Atlanten. Liefert die acht Flächen.
local function newCorners(frame, layer, sub, inset, length, thickness, role, alpha)
  local out = {}
  local function piece(point, w, h)
    local tex = newTex(frame, layer, sub)
    tex:SetSize(w, h)
    local dx = (point == "TOPLEFT" or point == "BOTTOMLEFT") and inset or -inset
    local dy = (point == "TOPLEFT" or point == "TOPRIGHT") and -inset or inset
    tex:SetPoint(point, frame, point, dx, dy)
    fill(tex, role, alpha)
    out[#out + 1] = tex
  end
  for _, point in ipairs({ "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }) do
    piece(point, length, thickness)
    piece(point, thickness, length)
  end
  return out
end

-- Gibt einem Frame das Aussehen eines Fensters. opts: alpha, popup (Menü, Rückfrage), head (Kopfzeile mit Glanz), title (Titeltext),
-- close (Schließen-Knopf), onClose, template (das Fenster bringt sein Aussehen schon mit: nichts zeichnen), titleX, titleY,
-- noOrnament ("Dunkel": ohne die feine Zierlinie innen), noFade ("Dunkel": kein weiches Einblenden, weil das Fenster ein eigenes hat),
-- bare ("Dunkel": keine Fläche und kein Metallrahmen, weil das Fenster seine eigene Grafik mitbringt: ein dunkler Grund mit der Rolle bgRole).
-- Liefert parts: frame, bg, head, title, close, setAlpha.
function Theme.window(frame, opts)
  opts = opts or {}
  local refined = Theme.refined() and ns.Skin ~= nil
  local sheet = refined and opts.sheet and not opts.template
  if refined then
    -- die Fläche eines Fensters ist Leder; Fenster mit Pergament (opts.sheet) gelten als Pergament, ihre Kopfzeile bleibt Leder
    frame.goalhubSurface = sheet and "paper" or "leather"
  end
  local parts = { frame = frame, alpha = opts.alpha or 0.95, popup = opts.popup, bgRole = opts.bgRole, bare = (opts.bare and Theme.book()) or nil }
  pcall(frame.SetClampedToScreen, frame, true) -- 0.11.1: kein Fenster des Baukastens lässt sich aus dem Bildschirm schieben
  local book = Theme.book() and ns.Skin ~= nil
  if opts.popup and book then
    parts.alpha = 1 -- "Dunkel": Menüs und Rückfragen sind ganz deckend, sonst schimmert die Seite dahinter durch
  end
  local warm = isWarm()
  local paper = book and not opts.template and not parts.bare
  if not opts.template then
    parts.bg = newTex(frame, "BACKGROUND", -4)
    parts.bg.goalhubSurface = refined and "leather" or nil
    if warm then
      parts.bg:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
      parts.bg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
    else
      parts.bg:SetAllPoints(frame)
    end
    if paper then
      -- "Dunkel" (0.11.1): alle Fenster haben dieselben Bausteine: die einfarbige dunkelbraune Fläche (parts.bg), der schlichte Metallrahmen des
      -- Spiels, eine etwas dunklere Kopfleiste mit goldener Linie darunter und der rote Schließen-Knopf des Spiels. Schrift darauf ist hell.
      parts.paper = true
      if refined then
        parts.metal = ns.Skin.refinedFrame(frame)
      else
        parts.metal = ns.Skin.smallMetal(frame)
      end
      -- Mitte der sichtbaren Kopfleiste (0.10.1 Feinschliff): sie reicht von der Innenkante des oberen Rahmens (pad über dem Fenster; ohne
      -- Rahmen 4 darunter) bis zur Goldlinie (HEAD + 1 darunter). Titel und Kopf-Knöpfe sitzen auf dieser Mitte, auf einer Linie.
      local top = parts.metal and parts.metal.pad or -4
      parts.headCenter = -math.floor((HEAD + 1 - top) / 2 + 0.5)
      -- Fläche und Kopfleiste reichen bis unter die Kanten des Rahmens (der sitzt außen). 0.10.1 nach Prüfung: das Maß folgt der Größe des Fensters
      -- (Skin.smallMetal: kleine Fenster bekommen schmalere Kanten oder nur eine Goldlinie) und wird bei jeder Änderung neu verankert.
      parts.layoutPaper = function()
        local out = parts.metal and parts.metal.fitOut or -3
        parts.bg:ClearAllPoints()
        parts.bg:SetPoint("TOPLEFT", frame, "TOPLEFT", -out, out)
        parts.bg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", out, -out)
        parts.fringe = out
        if parts.head then
          local headIn = parts.metal and -out or 4
          parts.head:ClearAllPoints()
          parts.head:SetPoint("TOPLEFT", frame, "TOPLEFT", headIn, -headIn)
          parts.head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -headIn, -headIn)
          parts.head:SetHeight(HEAD - headIn + 1)
          parts.sep:ClearAllPoints()
          parts.sep:SetPoint("TOPLEFT", frame, "TOPLEFT", headIn, -HEAD - 1)
          parts.sep:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -headIn, -HEAD - 1)
        end
      end
      parts.layoutPaper()
      if parts.metal then
        parts.metal.onFit = function()
          parts.layoutPaper()
        end
      end
    end
    Theme.setWindowAlpha(parts, parts.alpha)
    if warm then
      if not paper or not parts.metal then
        -- ohne Grafiken des Spiels: der feine Rand von "Modern warm"
        parts.outline = newEdges(frame, "BORDER", 0, -Theme.pixel(1, frame), Theme.pixel(1, frame), "outline")
        parts.edges = newEdges(frame, "BORDER", 1, 0, Theme.pixel(1, frame), "border")
      end
      if opts.head then
        -- mit dem Rahmen außen reicht die dunkle Kopfleiste bis unter die Kanten des Rahmens (parts.layoutPaper verankert sie)
        local headIn = (paper and parts.metal) and -(parts.metal.fitOut) or (paper and 4 or 1)
        parts.head = newTex(frame, "BACKGROUND", paper and -1 or -2)
        parts.head.goalhubSurface = refined and "leather" or nil
        parts.head:SetPoint("TOPLEFT", frame, "TOPLEFT", headIn, -headIn)
        parts.head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -headIn, -headIn)
        parts.head:SetHeight(paper and (HEAD - headIn + 1) or (HEAD - 1))
        if paper then
          if refined then
        gradient(parts.head, "VERTICAL", "woodBottom", "woodTop")
      else
        fill(parts.head, "headBg", 1)
      end
        else
          gradient(parts.head, "VERTICAL", "sheenBottom", "sheenTop")
        end
        parts.sep = newTex(frame, "BORDER", 2)
        parts.sep.goalhubSurface = refined and "leather" or nil
        parts.sep:SetPoint("TOPLEFT", frame, "TOPLEFT", headIn, -HEAD - (paper and 1 or 0))
        parts.sep:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -headIn, -HEAD - (paper and 1 or 0))
        parts.sep:SetHeight(Theme.pixel(1, frame)) -- 0.11.1: genau ein Bildschirmpunkt
        fill(parts.sep, paper and "goldEdge" or "border", paper and 0.5 or nil)
      end
    end
  end
  local function close()
    if opts.onClose then
      opts.onClose()
    else
      frame:Hide()
    end
  end
  if opts.title then
    parts.title = Theme.text(frame, "window") -- "Dunkel": auf der dunklen Kopfleiste goldene Schrift
    if sheet then
      parts.title.goalhubSurface = "leather"
      Theme.setFont(parts.title, "window")
    end
    if paper then
      parts.title:SetPoint("LEFT", frame, "TOPLEFT", opts.titleX or 11, opts.head and parts.headCenter or -(HEAD / 2))
    elseif warm then
      parts.title:SetPoint("LEFT", frame, "TOPLEFT", opts.titleX or 11, -HEAD / 2)
    else
      parts.title:SetPoint("TOPLEFT", frame, "TOPLEFT", opts.titleX or 16, opts.titleY or -8)
    end
  end
  if opts.close and not opts.template then
    if paper then
      parts.close = ns.Skin.close(frame, close, 22)
      -- "Veredelt": weiter innen, damit der Knopf nicht auf Eckbeschlag und Innenlinie sitzt
      parts.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", refined and -8 or -3, (opts.head and parts.headCenter or -13) + 11)
      ns.Skin.raise(parts.close, frame)
    elseif warm then
      parts.close = Theme.button(frame, 18, 18, close, "icon")
      parts.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -5, -4)
      parts.close:SetText(Theme.CLOSE)
    else
      parts.close = Theme.button(frame, 22, 22, close, "normal")
      parts.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4, -4)
      parts.close:SetText("X")
    end
  end
  if sheet then
    -- Pergament unter der Kopfzeile, ringsum bleibt ein Rand aus Leder sichtbar
    parts.sheet = ns.Skin.sheet(frame, frame, 6, -(HEAD + 4), -6, 6)
  end
  parts.setAlpha = function(alpha)
    Theme.setWindowAlpha(parts, alpha)
  end
  if paper and ns.Skin and ns.Skin.fadeIn and not opts.noFade then
    ns.Skin.fadeIn(frame) -- 0.10.1 Feinschliff: weiches Einblenden (0,15 s) beim Öffnen, über die Einstellung "Effekte" abschaltbar
  end
  if paper and opts.head and parts.metal then
    -- 0.10.1 nach Prüfung: die ganze sichtbare Kopfleiste zieht das Fenster, auch der Teil über dem Frame bis zur Innenkante des Rahmens und die
    -- Seiten davon; Klicks dort gehen nicht ins Spiel. Die Griff-Fläche liegt unter allen Knöpfen der Kopfleiste und reicht das Ziehen an die
    -- Behandlung des Fensters weiter (Position speichern, Sperre usw. bleiben bei seinem Besitzer).
    local pad = parts.metal.pad
    parts.grab = CreateFrame("Frame", nil, frame)
    parts.grab:SetPoint("TOPLEFT", frame, "TOPLEFT", -pad, pad)
    parts.grab:SetPoint("TOPRIGHT", frame, "TOPRIGHT", pad, pad)
    parts.grab:SetHeight(HEAD + 1 + pad)
    parts.grab:EnableMouse(true)
    parts.grab:RegisterForDrag("LeftButton")
    parts.grab:SetScript("OnDragStart", function()
      local handler = frame:GetScript("OnDragStart")
      if handler then
        handler(frame)
      end
    end)
    parts.grab:SetScript("OnDragStop", function()
      local handler = frame:GetScript("OnDragStop")
      if handler then
        handler(frame)
      end
    end)
  end
  frame.goalhubWin = parts -- der Probelauf prüft damit Rahmen und Grund aller Fenster
  return parts
end

-- Baut ein Fenster neu. opts.blizzard (klassisch): zuerst die Vorlage BasicFrameTemplateWithInset, dann BackdropTemplate probieren.
-- Liefert frame, template (Name der Vorlage oder nil), parts.
function Theme.newWindow(name, parent, opts)
  opts = opts or {}
  local frame, template
  if not isWarm() and opts.blizzard then
    for _, candidate in ipairs({ "BasicFrameTemplateWithInset", "BackdropTemplate" }) do
      local ok, made = pcall(CreateFrame, "Frame", name, parent, candidate)
      if ok and type(made) == "table" then
        frame, template = made, candidate
        break
      end
    end
  end
  if not frame then
    frame = CreateFrame("Frame", name, parent)
  end
  local windowOpts = {}
  for key, value in pairs(opts) do
    windowOpts[key] = value
  end
  windowOpts.template = template == "BasicFrameTemplateWithInset"
  windowOpts.close = opts.close ~= false and not windowOpts.template
  local parts = Theme.window(frame, windowOpts)
  return frame, template, parts
end

---------------------------------------------------------------------------
-- Knöpfe
---------------------------------------------------------------------------

-- "Dunkel" (0.10.1): ein Knopf mit Tiefe wie im Vorbild: rot-braune Fläche mit Verlauf, heller Oberkante, dunkler Unterkante und
-- Goldrand, Schrift in Gold. Gewählt: goldene Fläche, dunkle Schrift und ein Leuchten außen herum. Ausgeschaltet: graubraunes Feld
-- mit blasser Schrift (kein Fleck). Hover heller, gedrückt dunkler.
-- Symbolknopf (0.10.1 Feinschliff, Skin.symbolize): quadratisch, dezenter dunkelbrauner Grund mit Goldrand, Symbol in Gold. In Ruhe zurückhaltend
-- (Deckkraft Skin.SYMBOL_REST), voll sichtbar, wenn die Maus über der Zeile oder dem Knopf ist (button.goalhubHot); ein gesetzter Favoriten-Stern
-- ist immer voll sichtbar. Hover heller, gedrückt dunkler, ausgeschaltet blass.
-- "Veredelt": Lesezeichen (Reiter des Hauptfensters und der Einstellungen). Die helle Linie und die Raute markieren den aktiven Reiter.
local function paintMarkTab(button, active, hover)
  local mark = button.goalhubMark
  mark.face:SetShown(active or hover)
  mark.rule:SetShown(active)
  mark.diamond:SetShown(active)
  gradient(mark.face, "VERTICAL", active and "tabOnBottom" or "tabIdle", active and "tabOnTop" or "tabIdle", (hover and not active) and 1.4 or 1)
  Theme.textColor(button.goalhubLabel, active and "tabOnText" or (hover and "text" or "muted"))
  Compat.callMethod(button.goalhubLabel, "SetShadowColor", 0, 0, 0, active and 0 or 1)
  if button.goalhubTabIcon then
    button.goalhubTabIcon:SetAlpha((active or hover) and 1 or 0.7)
    pcall(button.goalhubTabIcon.SetDesaturated, button.goalhubTabIcon, false)
  end
  if button.goalhubTabHeights then
    button:SetHeight(button.goalhubTabHeights[active and 2 or 1])
  end
  button:SetAlpha(1)
end

local function paintSymbolButton(button, enabled, hover, down, selected)
  local factor = down and 0.8 or ((hover and enabled) and 1.25 or 1)
  fill(button.goalhubEdge, "outline")
  edgeColor(button.goalhubRim, "goldEdge", (hover and enabled) and 1 or 0.75)
  gradient(button.goalhubFace, "VERTICAL", "symBottom", "symTop", factor)
  fill(button.goalhubHi, "mist", enabled and 0.16 or 0.06)
  fill(button.goalhubLo, "outline", 0.35)
  edgeShown(button.goalhubGlow, false)
  button.goalhubLabel:SetAlpha(0) -- der Knopftext steht im Tooltip; das Symbol zeichnet Skin.symbolize
  if ns.Skin and ns.Skin.paintSymbol then
    ns.Skin.paintSymbol(button, enabled, selected)
  end
  local rest = ns.Skin and ns.Skin.SYMBOL_REST or 0.55
  local full = button.goalhubHot or hover or down or (button.goalhubSymbolKind == "star" and selected)
  button:SetAlpha((full or not enabled) and (enabled and 1 or 0.45) or rest)
end

local function paintBookButton(button, kind, enabled, hover, down, selected)
  if button.goalhubSymbolKind then
    paintSymbolButton(button, enabled, hover, down, selected)
    return
  end
  -- 0.11.1: kräftig (Gold) ist nur die Hauptaktion ("primary"); alle anderen Knöpfe (Listenzeilen, Nebenaktionen, "normal", "small", "quiet")
  -- sind ruhig: dunkle Fläche, 1-Punkt-Goldrand, helle Schrift, unter der Maus etwas heller
  local primary = kind == "primary"
  local topRole, bottomRole, textRole = "quietTop", "quietBottom", "quietText"
  local rimRole, rimAlpha = "goldEdge", 0.5
  local factor = 1
  if primary then
    topRole, bottomRole, textRole, rimAlpha = "primTop", "primBottom", "primText", 0.75
  end
  if selected and not primary then
    -- 0.12.1: gewählt ist gedämpft (dunkle Fläche, voller Goldrand, helle Schrift), Gold bleibt der Hauptaktion vorbehalten
    topRole, bottomRole, textRole, rimAlpha = "selTop", "selBottom", "selText", 1
  elseif not enabled then
    if primary then
      topRole, bottomRole, textRole, rimRole, rimAlpha = "btnOffTop", "btnOffBottom", "btnOffText", "border", 0.6
    else
      topRole, bottomRole, textRole, rimRole, rimAlpha = "quietOffTop", "quietOffBottom", "quietOffText", "border", 0.45
    end
  elseif hover then
    factor, rimAlpha = (primary and 1.18 or 1.25), 1
  end
  if down then
    factor = 0.8
  end
  fill(button.goalhubEdge, "outline")
  edgeColor(button.goalhubRim, rimRole, rimAlpha)
  gradient(button.goalhubFace, "VERTICAL", bottomRole, topRole, factor)
  fill(button.goalhubHi, "mist", (enabled and primary) and 0.30 or (enabled and 0.10 or 0.06))
  fill(button.goalhubLo, "outline", 0.35)
  edgeShown(button.goalhubGlow, primary and selected and enabled)
  if button.goalhubSelLine then
    button.goalhubSelLine:SetShown(selected and not primary)
  end
  local label = button.goalhubLabel
  Theme.textColor(label, textRole)
  if Theme.refined() then
    Compat.callMethod(label, "SetShadowColor", 0, 0, 0, (selected and not primary) and 0 or 0.65)
  end
  label:ClearAllPoints()
  label:SetPoint("LEFT", button, "LEFT", 4, down and -1 or 0)
  label:SetPoint("RIGHT", button, "RIGHT", -4, down and -1 or 0)
  if not button.goalhubSkinned then
    label:SetAlpha(1) -- (der rote Schließen-Knopf zeigt sein Kreuz in der Grafik, sein Text bleibt unsichtbar)
  end
  button:SetAlpha(1)
end

-- Zeichnet einen Knopf des Aussehens "warm" nach seinem Zustand (Maus darüber, gedrückt, ausgewählt, aus)
local function paintButton(button)
  local kind = button.goalhubKind
  local enabled = button.goalhubEnabled ~= false
  local hover = button.goalhubHover and enabled
  local down = button.goalhubDown and enabled
  local selected = button.goalhubSelected == true
  if kind == "marktab" then
    paintMarkTab(button, (not enabled) or selected, hover)
    return
  end
  if kind == "booktab" then
    -- "Dunkel": quadratisches Symbol (Skin.tab), der aktive Reiter leuchtet; Name darunter
    local active = (not enabled) or selected
    if button.goalhubTabPaint then
      button.goalhubTabPaint(button, active, hover)
    end
    Theme.textColor(button.goalhubLabel, (active or hover) and "headText" or "headMuted")
    button:SetAlpha(1)
    return
  end
  if kind == "tab" then
    local active = (not enabled) or selected
    button.goalhubEdge:Hide()
    button.goalhubFace:Hide()
    button.goalhubLine:SetShown(active)
    Theme.textColor(button.goalhubLabel, active and "title" or (hover and "text" or "muted"))
    button:SetAlpha(1)
    return
  end
  if kind == "card" then
    local border = (hover or selected) and "accent" or "cardBorder"
    if Theme.book() then
      -- "Dunkel" (0.11.1): Karte etwas heller als das Fenster, Rand in gedämpftem Gold (Deckkraft 0,25), unter der Maus 0,6, gewählt voll
      edgeColor(button.goalhubEdges, selected and "goldEdge" or (hover and "goldEdge" or "cardBorder"), (selected and 1) or (hover and 0.6) or nil)
      fill(button.goalhubFace, (hover or selected) and "hover" or "card")
    else
      edgeColor(button.goalhubEdges, border)
      fill(button.goalhubFace, "card", (hover and 0.08) or nil)
    end
    Theme.textColor(button.goalhubLabel, selected and "title" or "text")
    button:SetAlpha(enabled and 1 or 0.35)
    return
  end
  if button.goalhubRim then
    paintBookButton(button, kind, enabled, hover, down, selected)
    return
  end
  local topRole, bottomRole, edgeRole, textRole = "btnTop", "btnBottom", "border", "btnText"
  if kind == "primary" then
    topRole, bottomRole, edgeRole, textRole = "primTop", "primBottom", "title", "primText"
  end
  if hover or selected then
    edgeRole = "accent"
  end
  local bookSelected = selected and kind ~= "primary" and Theme.book()
  if bookSelected then
    -- "Dunkel": die gewählte Schaltfläche ist deutlich gewählt (voller Goldrand, dunkle warme Fläche, helle Schrift), aber nicht Gold wie die Hauptaktion
    topRole, bottomRole, edgeRole, textRole = "selTop", "selBottom", "goldEdge", "selText"
  end
  local factor = 1
  if hover then
    factor = 1.15 -- Fläche um 15 % heller
  elseif selected and not bookSelected then
    factor = 1.1
  end
  if down then
    factor = 0.8
  end
  fill(button.goalhubEdge, edgeRole)
  gradient(button.goalhubFace, "VERTICAL", bottomRole, topRole, factor)
  local label = button.goalhubLabel
  Theme.textColor(label, selected and kind ~= "primary" and not bookSelected and "selText" or textRole)
  label:ClearAllPoints()
  label:SetPoint("LEFT", button, "LEFT", 4, down and -1 or 0)
  label:SetPoint("RIGHT", button, "RIGHT", -4, down and -1 or 0)
  button:SetAlpha(enabled and 1 or 0.4)
end

local function buildWarmButton(button, width, height, kind)
  button.goalhubKind = kind
  button.goalhubRepaint = function(self)
    paintButton(self or button)
  end
  button.goalhubEnabled = true
  if kind == "booktab" then
    -- keine Fläche: Symbol, Rahmen und Leuchten kommen aus Skin.tab
  elseif kind == "marktab" then
    local px = Theme.pixel(1, button)
    local face = newTex(button, "BACKGROUND", -3)
    face:SetPoint("TOPLEFT", button, "TOPLEFT", px, -px)
    face:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -px, 0)
    local rule = newTex(button, "BORDER", 1)
    rule:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
    rule:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 0)
    rule:SetHeight(3)
    fill(rule, "tabOnEdge")
    local diamond = newTex(button, "OVERLAY", 2)
    diamond:SetSize(14, 14)
    diamond:SetPoint("CENTER", button, "BOTTOM", 0, 1)
    diamond:SetTexture(Theme.MEDIA .. "raute-an")
    button.goalhubMark = { face = face, rule = rule, diamond = diamond }
  elseif kind == "card" then
    button.goalhubFace = newTex(button, "BACKGROUND", -4)
    button.goalhubFace:SetAllPoints(button)
    button.goalhubEdges = newEdges(button, "BORDER", 0, 0, Theme.pixel(1, button), "cardBorder")
  else
    button.goalhubEdge = newTex(button, "BACKGROUND", -4)
    button.goalhubEdge:SetAllPoints(button)
    button.goalhubFace = newTex(button, "BACKGROUND", -3)
    button.goalhubFace:SetPoint("TOPLEFT", button, "TOPLEFT", 1, -1)
    button.goalhubFace:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
  end
  if Theme.book() and kind ~= "booktab" and kind ~= "marktab" and kind ~= "card" and kind ~= "tab" then
    -- Tiefe (0.10.1): Goldrand innen, helle Oberkante, dunkle Unterkante, Leuchten außen (nur gewählt)
    button.goalhubRim = newEdges(button, "BACKGROUND", -2, Theme.pixel(1, button), Theme.pixel(1, button), "goldEdge", 0.75)
    button.goalhubHi = newTex(button, "BACKGROUND", -1)
    button.goalhubHi:SetPoint("TOPLEFT", button, "TOPLEFT", 2, -2)
    button.goalhubHi:SetPoint("TOPRIGHT", button, "TOPRIGHT", -2, -2)
    button.goalhubHi:SetHeight(Theme.pixel(1, button))
    button.goalhubLo = newTex(button, "BACKGROUND", -1)
    button.goalhubLo:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 2, 2)
    button.goalhubLo:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2)
    button.goalhubLo:SetHeight(Theme.pixel(1, button))
    button.goalhubGlow = newEdges(button, "BACKGROUND", -5, -2, 2, "glow", 0.5)
    edgeShown(button.goalhubGlow, false)
    -- Gutachten L6: ein gewählter Umschalter (nicht die Hauptaktion) trägt zusätzlich eine schmale Goldlinie unten; das macht "gewählt" klar erkennbar, ohne Gold
    -- über die ganze Fläche zu legen
    button.goalhubSelLine = newTex(button, "BACKGROUND", 1)
    button.goalhubSelLine:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", Theme.pixel(1, button), Theme.pixel(1, button))
    button.goalhubSelLine:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -Theme.pixel(1, button), Theme.pixel(1, button))
    button.goalhubSelLine:SetHeight(Theme.pixel(2, button))
    fill(button.goalhubSelLine, "goldEdge")
    button.goalhubSelLine:Hide()
  end
  if kind == "tab" then
    button.goalhubLine = newTex(button, "ARTWORK", 1)
    button.goalhubLine:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
    button.goalhubLine:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 0)
    button.goalhubLine:SetHeight(2)
    fill(button.goalhubLine, "accent")
    button.goalhubLine:Hide()
  end
  do
    local label
    if kind == "marktab" then
      label = Theme.text(button, "rowTitle")
      label:SetJustifyH("CENTER")
      label:SetPoint("LEFT", button, "LEFT", 6, 0)
      label:SetPoint("RIGHT", button, "RIGHT", -6, 0)
    elseif kind == "booktab" then
      label = Theme.text(button, "btnSmall")
      label:SetJustifyH("CENTER")
      label:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
      label:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 0)
    elseif kind == "card" then
      -- Karte: Beschriftung oben links (Zeitraum-Karten im Ablauf); Kacheln legen ihre eigenen Texte hinein
      label = Theme.text(button, "bodyStrong")
      label:SetPoint("TOPLEFT", button, "TOPLEFT", 10, -8)
      label:SetPoint("TOPRIGHT", button, "TOPRIGHT", -10, -8)
    else
      label = Theme.text(button, (kind == "small" or kind == "quiet" or kind == "icon" or kind == "tab") and "btnSmall" or "btn")
      label:SetJustifyH("CENTER")
      label:SetPoint("LEFT", button, "LEFT", 4, 0)
      label:SetPoint("RIGHT", button, "RIGHT", -4, 0)
    end
    pcall(label.SetWordWrap, label, false)
    pcall(label.SetMaxLines, label, 1)
    button.goalhubLabel = label
    button.SetText = function(_, text)
      label:SetText(text or "")
    end
    button.GetText = function()
      return label:GetText()
    end
    button.GetFontString = function()
      return label
    end
  end
  -- Aus und an: Enable, Disable und SetEnabled des Spiels laufen weiter, danach wird neu gezeichnet
  local origSetEnabled, origEnable, origDisable = button.SetEnabled, button.Enable, button.Disable
  button.SetEnabled = function(self, on)
    if type(origSetEnabled) == "function" then
      pcall(origSetEnabled, self, on)
    elseif on and type(origEnable) == "function" then
      pcall(origEnable, self)
    elseif type(origDisable) == "function" then
      pcall(origDisable, self)
    end
    self.goalhubEnabled = on and true or false
    paintButton(self)
  end
  button.Enable = function(self)
    button.SetEnabled(self, true)
  end
  button.Disable = function(self)
    button.SetEnabled(self, false)
  end
  button:HookScript("OnEnter", function(self)
    self.goalhubHover = true
    paintButton(self)
  end)
  button:HookScript("OnLeave", function(self)
    self.goalhubHover = false
    self.goalhubDown = false
    paintButton(self)
  end)
  button:HookScript("OnMouseDown", function(self)
    self.goalhubDown = true
    paintButton(self)
  end)
  button:HookScript("OnMouseUp", function(self)
    self.goalhubDown = false
    paintButton(self)
  end)
  paintButton(button)
end

-- Klassisch: wie 0.6.0 (Vorlage des Spiels, sonst ein schlichter eigener Knopf)
local function buildClassicButton(parent, width, height)
  local ok, button = pcall(CreateFrame, "Button", nil, parent, "UIPanelButtonTemplate")
  if not ok or type(button) ~= "table" then
    button = CreateFrame("Button", nil, parent)
    button:SetSize(width, height)
    button.goalhubBg = newTex(button, "BACKGROUND", 0)
    button.goalhubBg:SetAllPoints(button)
    fill(button.goalhubBg, "flatBtn")
    local label = Theme.text(button, "btn")
    label:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.goalhubLabel = label
    button.SetText = function(_, text)
      label:SetText(text or "")
    end
    button.GetText = function()
      return label:GetText()
    end
    button.GetFontString = function()
      return label
    end
  end
  return button
end

-- Ein Knopf. kind: "normal" | "primary" | "small" | "quiet" | "icon" | "tab" | "card". "quiet" (0.11.1) ist die ruhige Ausführung für Listenzeilen und
-- Nebenaktionen; im Aussehen "Dunkel" sind auch "normal" und "small" ruhig, nur "primary" (die Hauptaktion einer Seite) ist kräftig. Kann wie ein Knopf des Spiels:
-- SetText, GetText, Enable, Disable, IsEnabled, SetEnabled, GetFontString, SetScript OnClick, SetWidth ...
function Theme.button(parent, width, height, onClick, kind)
  local button
  kind = kind or "normal"
  if kind == "quiet" and not Theme.book() then
    kind = "small" -- die ruhige Variante gibt es nur im Aussehen "Dunkel"; sonst ist es der kleine Knopf
  end
  if isWarm() then
    button = CreateFrame("Button", nil, parent)
    button:SetSize(width, height)
    if Theme.refined() and kind ~= "card" and kind ~= "marktab" and kind ~= "booktab" then
      button.goalhubSurface = "leather" -- ein Knopf bringt seine eigene dunkle Fläche mit, auch auf Pergament
    end
    buildWarmButton(button, width, height, kind)
  else
    button = buildClassicButton(parent, width, height)
    button:SetSize(width, height)
    button.goalhubKind = kind
  end
  -- 0.10.1 nach Prüfung: auch ein ausgeschalteter Knopf zeigt seinen Tooltip (er sagt, warum er aus ist). Annahme, im Spiel prüfen:
  -- SetMotionScriptsWhileDisabled gibt es für Knöpfe und lässt OnEnter/OnLeave trotz Disable laufen; fehlt es, bleibt alles wie bisher.
  pcall(button.SetMotionScriptsWhileDisabled, button, true)
  if onClick then
    button:SetScript("OnClick", onClick)
  end
  -- 0.11.1: passt die Beschriftung nicht in den Knopf, steht der volle Text im Tooltip (hat der Knopf einen eigenen Tooltip, hängt
  -- Hub.attachTip ihn dort an; goalhubTipOwned verhindert dann den zweiten)
  button:HookScript("OnEnter", function(self)
    if self.goalhubTipOwned or not GameTooltip then
      return
    end
    local full = Theme.truncatedText(self)
    if full then
      self.goalhubTruncShown = true
      Compat.callMethod(GameTooltip, "SetOwner", self, "ANCHOR_RIGHT")
      Compat.callMethod(GameTooltip, "ClearLines")
      local r, g, b = Theme.rgba("tipText")
      Compat.callMethod(GameTooltip, "AddLine", full, r, g, b, true)
      Compat.callMethod(GameTooltip, "Show")
    end
  end)
  button:HookScript("OnLeave", function(self)
    if self.goalhubTruncShown then
      self.goalhubTruncShown = nil
      if GameTooltip then
        pcall(GameTooltip.Hide, GameTooltip)
      end
    end
  end)
  return button
end

-- Der volle Text eines Knopfes, wenn die Beschriftung nicht in den Knopf passt (sonst nil). Symbolknöpfe haben keine Beschriftung.
function Theme.truncatedText(button)
  if not button or button.goalhubSymbolKind then
    return nil
  end
  local label = button.goalhubLabel
  if not label and type(button.GetObjectType) == "function" and button:GetObjectType() == "Button" and type(button.GetFontString) == "function" then
    local okFs, fs = pcall(button.GetFontString, button)
    label = okFs and fs or nil
  end
  if not (label and label.GetText and label.GetStringWidth) then
    return nil
  end
  local text = label:GetText()
  local width, room = label:GetStringWidth(), button:GetWidth()
  if type(text) ~= "string" or text == "" or type(width) ~= "number" or type(room) ~= "number" or width ~= width or room ~= room then
    return nil
  end
  if width > room - 8 + 0.5 then
    return text
  end
  return nil
end

-- Stellt die Breiten einer Reihe von Knöpfen nach der Beschriftung ein (Breite des Textes + 20, mindestens minWidth) und setzt sie mit 4 Abstand
-- von links nach rechts hintereinander. Passt die Reihe nicht in total, werden die breitesten Knöpfe zuerst schmaler (0.11.1: nicht mehr alle auf
-- dieselbe Breite gekappt, sonst wäre ein langer Name wie "Dunkel (Standard)" abgeschnitten, während kurze Knöpfe Platz übrig lassen).
-- Der erste Knopf behält seinen Platz.
function Theme.fitRow(buttons, minWidth, total)
  local count = #buttons
  if count == 0 then
    return
  end
  local widths = {}
  for index, button in ipairs(buttons) do
    local label = button.goalhubLabel
    local text = label and label:GetStringWidth()
    local width = minWidth
    if type(text) == "number" and text == text then
      width = math.max(minWidth, math.ceil(text) + 20)
    end
    widths[index] = width
  end
  local room = total - 4 * (count - 1)
  local sum = 0
  for _, width in ipairs(widths) do
    sum = sum + width
  end
  while sum > room do
    local widest = 1
    for index = 2, count do
      if widths[index] > widths[widest] then
        widest = index
      end
    end
    if widths[widest] <= 8 then
      break
    end
    widths[widest] = widths[widest] - 1
    sum = sum - 1
  end
  for index, button in ipairs(buttons) do
    button:SetWidth(widths[index])
    if index > 1 then
      button:ClearAllPoints()
      button:SetPoint("LEFT", buttons[index - 1], "RIGHT", 4, 0)
    end
  end
end

-- Eine Auswahl-Schaltfläche (Sprache, Mindestwert, Zeitraum): die gewählte ist deutlich hervorgehoben. Kein Zeichen im Text.
function Theme.markSelected(button, selected)
  button.goalhubSelected = selected and true or false
  if selected then
    Compat.callMethod(button, "LockHighlight")
  else
    Compat.callMethod(button, "UnlockHighlight")
  end
  if isWarm() then
    if button.goalhubKind == "card" then
      Theme.select(button, selected)
    end
    if button.goalhubFace or button.goalhubMark then
      paintButton(button)
    end
  elseif button.goalhubBg then
    fill(button.goalhubBg, selected and "flatBtnOn" or "flatBtn")
  end
end

-- Karte als ausgewählt zeigen: Rand in accent und eine zweite Linie innen (nur "warm")
function Theme.select(frame, on)
  if not isWarm() then
    return
  end
  if not frame.goalhubSel then
    local role = Theme.book() and "goldEdge" or "accent" -- "Dunkel": feiner Goldrand bei Auswahl
    frame.goalhubSel = {
      outer = newEdges(frame, "BORDER", 3, 0, Theme.pixel(1, frame), role),
      inner = newEdges(frame, "BORDER", 3, Theme.pixel(1, frame), Theme.pixel(1, frame), role),
    }
    edgeShown(frame.goalhubSel.outer, false)
    edgeShown(frame.goalhubSel.inner, false)
  end
  edgeShown(frame.goalhubSel.outer, on)
  edgeShown(frame.goalhubSel.inner, on)
end

---------------------------------------------------------------------------
-- Eingabefeld und Kästchen
---------------------------------------------------------------------------

-- Ein Eingabefeld (22 hoch). Der Aufrufer setzt Zeichengrenze, Ereignisse usw.
function Theme.edit(parent, width)
  local box
  if isWarm() then
    box = CreateFrame("EditBox", nil, parent)
    box:SetSize(width, 22)
    -- Rand als vier 1-px-Linien, Fläche nur inputBg (halb durchsichtig, bleibt dunkel; kein bronzefarbener Block)
    box.goalhubEdges = newEdges(box, "BORDER", 0, 0, Theme.pixel(1, box), "border")
    box.goalhubBg = newTex(box, "BACKGROUND", -3)
    box.goalhubBg:SetPoint("TOPLEFT", box, "TOPLEFT", Theme.pixel(1, box), -Theme.pixel(1, box))
    box.goalhubBg:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -Theme.pixel(1, box), Theme.pixel(1, box))
    fill(box.goalhubBg, "inputBg")
    box:HookScript("OnEditFocusGained", function(self)
      edgeColor(self.goalhubEdges, "accent")
    end)
    box:HookScript("OnEditFocusLost", function(self)
      edgeColor(self.goalhubEdges, "border")
    end)
    Compat.callMethod(box, "SetFontObject", Theme.font("input", box))
  else
    local ok, made = pcall(CreateFrame, "EditBox", nil, parent, "InputBoxTemplate")
    if ok and type(made) == "table" then
      box = made
    else
      box = CreateFrame("EditBox", nil, parent)
      box.goalhubBg = newTex(box, "BACKGROUND", 0)
      box.goalhubBg:SetAllPoints(box)
      fill(box.goalhubBg, "flatInput")
    end
    box:SetSize(width, 22)
    -- Ohne Schriftvorlage zeigt ein Eingabefeld im Spiel nichts an (Annahme, im Spiel prüfen: "ChatFontNormal" gibt es)
    Compat.callMethod(box, "SetFontObject", Theme.font("input"))
  end
  Compat.callMethod(box, "SetTextInsets", 6, 6, 0, 0)
  return box
end

-- Zeichnet ein Kästchen des Aussehens "warm" nach seinem Zustand
local function paintCheck(box)
  local on = box.goalhubTick:IsShown() == true
  local hover = box.goalhubHover
  if box.goalhubDiamond then
    -- "Veredelt": die Raute; unter der Maus etwas heller
    box.goalhubDiamond:SetAlpha(hover and 0.8 or 1)
    box.goalhubTick:SetAlpha(hover and 0.85 or 1)
    return
  end
  edgeColor(box.goalhubEdges, hover and "accent" or "muted")
  if on then
    gradient(box.goalhubFace, "VERTICAL", "doneFrom", "doneTo")
  else
    fill(box.goalhubFace, "inputBg") -- dunkle Fläche, nur der 1-px-Rand ist hell
  end
end

-- Ein Kästchen zum Anhaken. Mit "warm": Button mit eigenen Texturen (goalhubTick zeigt den Haken), 14 mal 14.
-- Klassisch: CheckButton mit der Vorlage des Spiels, sonst Kästchen- und Häkchen-Textur.
function Theme.check(parent)
  local button
  if Theme.refined() then
    -- "Veredelt": eine Raute (eigene Grafik aus tools/grafik-veredelt.mjs): leer, angehakt rot mit goldenem Ring
    button = CreateFrame("Button", nil, parent)
    button:SetSize(14, 14)
    button.goalhubDiamond = newTex(button, "ARTWORK", 0)
    button.goalhubDiamond:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.goalhubDiamond:SetSize(18, 18)
    pcall(button.goalhubDiamond.SetTexture, button.goalhubDiamond, Theme.MEDIA .. "raute-aus")
    button.goalhubTick = newTex(button, "OVERLAY", 1)
    button.goalhubTick:SetAllPoints(button.goalhubDiamond)
    pcall(button.goalhubTick.SetTexture, button.goalhubTick, Theme.MEDIA .. "raute-an")
    button.goalhubTick:Hide()
    button.SetChecked = function(self, on)
      self.goalhubTick:SetShown(on and true or false)
      paintCheck(self)
    end
    button.GetChecked = function(self)
      return self.goalhubTick:IsShown() == true
    end
    button:HookScript("OnEnter", function(self)
      self.goalhubHover = true
      paintCheck(self)
    end)
    button:HookScript("OnLeave", function(self)
      self.goalhubHover = false
      paintCheck(self)
    end)
    Compat.callMethod(button, "SetHitRectInsets", -4, -4, -4, -4)
  elseif isWarm() then
    button = CreateFrame("Button", nil, parent)
    button:SetSize(14, 14)
    button.goalhubEdges = newEdges(button, "BORDER", 0, 0, Theme.pixel(1, button), "muted")
    button.goalhubFace = newTex(button, "BACKGROUND", -3)
    button.goalhubFace:SetPoint("TOPLEFT", button, "TOPLEFT", Theme.pixel(1, button), -Theme.pixel(1, button))
    button.goalhubFace:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -Theme.pixel(1, button), Theme.pixel(1, button))
    button.goalhubTick = newTex(button, "OVERLAY", 1)
    button.goalhubTick:SetAllPoints(button)
    if pcall(button.goalhubTick.SetTexture, button.goalhubTick, "Interface\\Buttons\\UI-CheckBox-Check") then
      pcall(button.goalhubTick.SetVertexColor, button.goalhubTick, Theme.rgba("flatTick")) -- dunkel eingefärbt
    else
      fill(button.goalhubTick, "flatTick")
    end
    button.goalhubTick:Hide()
    button.SetChecked = function(self, on)
      self.goalhubTick:SetShown(on and true or false)
      paintCheck(self)
    end
    button.GetChecked = function(self)
      return self.goalhubTick:IsShown() == true
    end
    button:HookScript("OnEnter", function(self)
      self.goalhubHover = true
      paintCheck(self)
    end)
    button:HookScript("OnLeave", function(self)
      self.goalhubHover = false
      paintCheck(self)
    end)
    Compat.callMethod(button, "SetHitRectInsets", -4, -4, -4, -4)
    paintCheck(button)
  else
    local ok, made = pcall(CreateFrame, "CheckButton", nil, parent, "UICheckButtonTemplate")
    if ok and type(made) == "table" then
      button = made
    else
      button = CreateFrame("Button", nil, parent)
      button.goalhubBox = newTex(button, "ARTWORK", 0)
      button.goalhubBox:SetAllPoints(button)
      -- Annahme, im Spiel prüfen: diese Texturen gibt es im Spiel
      if not pcall(button.goalhubBox.SetTexture, button.goalhubBox, "Interface\\Buttons\\UI-CheckBox-Up") then
        fill(button.goalhubBox, "flatBox")
      end
      button.goalhubTick = newTex(button, "OVERLAY", 0)
      button.goalhubTick:SetAllPoints(button)
      if not pcall(button.goalhubTick.SetTexture, button.goalhubTick, "Interface\\Buttons\\UI-CheckBox-Check") then
        fill(button.goalhubTick, "flatTick")
      end
      button.goalhubTick:Hide()
    end
    button:SetSize(24, 24)
  end
  return button
end

-- Setzt den Haken (für beide Bauarten)
function Theme.setChecked(button, on)
  if button.goalhubTick then
    button.goalhubTick:SetShown(on and true or false)
    if isWarm() and (button.goalhubFace or button.goalhubDiamond) then
      paintCheck(button)
    end
  else
    Compat.callMethod(button, "SetChecked", on and true or false)
  end
end

---------------------------------------------------------------------------
-- Balken, Karten, Symbole, Schrittanzeige, Überschrift, Zeile unter der Maus
---------------------------------------------------------------------------

-- Ein Balken (Leiste 5 hoch, Hauptfenster 6). bar:SetProgress(anteil, erreicht). bar.fill ist die Füllung, bar.track der Hintergrund.
-- opts.classicDone: klassisch immer in der Farbe "erreicht" (so war der Balken im Hauptfenster in 0.6.0)
function Theme.bar(parent, width, height, opts)
  opts = opts or {}
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetSize(width, height)
  if Theme.refined() then
    bar.goalhubSurface = "leather" -- dunkle Rinne mit Goldrand, auch auf Pergament
  end
  local warm = isWarm()
  if warm then
    bar.edge = newTex(bar, "BACKGROUND", -4)
    bar.edge:SetAllPoints(bar)
    fill(bar.edge, "barEdge")
    bar.track = newTex(bar, "BACKGROUND", -3)
    bar.track:SetPoint("TOPLEFT", bar, "TOPLEFT", 1, -1)
    bar.track:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -1, 1)
  else
    bar.track = newTex(bar, "BACKGROUND", -3)
    bar.track:SetAllPoints(bar)
  end
  fill(bar.track, "barBg")
  bar.fill = newTex(bar, "ARTWORK", 1)
  local inset = warm and 1 or 0
  bar.inner = width - 2 * inset
  bar.fill:SetPoint("TOPLEFT", bar, "TOPLEFT", inset, -inset)
  bar.fill:SetHeight(height - 2 * inset)
  bar.fill:SetWidth(1)
  if Theme.book() then
    -- "Dunkel" (0.10.1 Feinschliff): eine dunkle Rinne mit feinem Goldrand (der Rand ist bar.edge), die Füllung mit Verlauf und heller
    -- Oberkante; die Rinne wirft einen schmalen Schatten an ihre Oberkante, sichtbar im noch leeren Teil
    bar.shade = newTex(bar, "BACKGROUND", -2)
    bar.shade:SetPoint("TOPLEFT", bar, "TOPLEFT", 1, -1)
    bar.shade:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -1, -1)
    bar.shade:SetHeight(math.min(2, math.max(1, math.floor(height / 4))))
    fill(bar.shade, "barShade", 0.5)
    bar.hi = newTex(bar, "ARTWORK", 2)
    bar.hi:SetPoint("TOPLEFT", bar.fill, "TOPLEFT", 0, 0)
    bar.hi:SetPoint("TOPRIGHT", bar.fill, "TOPRIGHT", 0, 0)
    bar.hi:SetHeight(1)
    fill(bar.hi, "barHi", 0.5)
  end
  bar.SetProgress = function(self, progress, done)
    if type(progress) ~= "number" or progress ~= progress then
      progress = 0
    end
    progress = math.max(0, math.min(1, progress))
    self.fill:SetWidth(math.max(1, math.floor(self.inner * progress)))
    local finished = done and true or false
    if opts.classicDone and not isWarm() then
      finished = true
    end
    if isWarm() then
      gradient(self.fill, "HORIZONTAL", finished and "doneFrom" or "barFrom", finished and "doneTo" or "barTo")
    else
      fill(self.fill, finished and "doneFrom" or "barFrom")
    end
    self.goalhubProgress, self.goalhubDone = progress, finished
    if Theme.book() and ns.Skin then
      ns.Skin.barEffects(self, progress, finished, math.max(1, math.floor(self.inner * progress)))
    end
  end
  bar:SetProgress(0, false)
  return bar
end

-- Karte: flache Fläche mit dünnem Rand (Karten im Reiter Stand, Kacheln, Live-Stand). Klassisch zeichnet sie nichts.
function Theme.card(frame)
  local parts = {}
  if isWarm() then
    parts.fill = newTex(frame, "BACKGROUND", -5)
    parts.fill:SetAllPoints(frame)
    fill(parts.fill, "card")
    parts.edges = newEdges(frame, "BORDER", 0, 0, Theme.pixel(1, frame), "cardBorder")
  end
  parts.setShown = function(on)
    if parts.fill then
      parts.fill:SetShown(on and true or false)
      edgeShown(parts.edges, on)
    end
  end
  return parts
end

-- Abschnittsüberschrift: Text in Friz 10, rechts daneben (vom Aufrufer verankert) die Anzahl in grau. Liefert Text und Anzahl.
function Theme.heading(parent, text, count)
  local fs = Theme.text(parent, "section")
  fs:SetText(text or "")
  local number = Theme.text(parent, "note")
  number:SetJustifyH("RIGHT")
  number:SetText(count or "")
  return fs, number
end

-- Zeile unter der Maus: 2 Punkte breite Kante links in accent und leichte Fläche (nur "warm" und "book"). Im Aussehen "Dunkel" blendet sie weich
-- ein (0.15 s, Skin.fader) und der Rand des Symbols der Zeile wird heller.
function Theme.rowHover(row)
  if not isWarm() or row.goalhubHoverFill then
    return
  end
  row.goalhubHoverFill = newTex(row, "BACKGROUND", -2)
  row.goalhubHoverFill:SetAllPoints(row)
  fill(row.goalhubHoverFill, "hover")
  row.goalhubHoverEdge = newTex(row, "BORDER", 1)
  row.goalhubHoverEdge:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  row.goalhubHoverEdge:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
  row.goalhubHoverEdge:SetWidth(2)
  fill(row.goalhubHoverEdge, "accent")
  row.goalhubHoverFill:Hide()
  row.goalhubHoverEdge:Hide()
  local book = Theme.book() and ns.Skin
  local fadeFill = book and ns.Skin.fader(row.goalhubHoverFill, 0.15)
  local function iconLight(on)
    local icon = row.icon
    if book and icon and icon.goalhubBookRim and icon.goalhubHasTexture and icon.goalhubHasTexture() then
      Theme.setIconHover(icon, on)
    end
  end
  row.goalhubHoverOff = function()
    row.goalhubHoverFill:Hide()
    row.goalhubHoverEdge:Hide()
    if fadeFill then
      fadeFill(false)
    end
    iconLight(false)
  end
  row:HookScript("OnEnter", function()
    if row.goalhubNoHover then
      return -- Überschriften und Hinweise sind nicht anklickbar
    end
    if fadeFill then
      fadeFill(true)
    else
      row.goalhubHoverFill:Show()
    end
    row.goalhubHoverEdge:Show()
    iconLight(true)
  end)
  row:HookScript("OnLeave", row.goalhubHoverOff)
end

-- Ein Spielsymbol: beschnitten (SetTexCoord) und mit Rand. Liefert die Textur des Symbols; Show, Hide, SetShown und SetTexture ziehen den Rand mit.
-- "Dunkel" (0.11.1): ein schlichter dünner Rand (1 Punkt, ab 36 Punkt Symbolgröße 2) in der Farbe der Qualität, wie in den Taschen des Spiels; ohne
-- Qualität gedämpftes Gold (Theme.tintIcon, Theme.setIconHover, Theme.setIconInactive). Das Symbol ist leicht beschnitten (0,07 bis 0,93), damit der
-- eingebaute Rand der Spiel-Symbole verschwindet. Klassisch eine schlichte Textur wie in 0.6.0.
function Theme.icon(parent, size, texture)
  local icon = newTex(parent, "ARTWORK", 0)
  icon:SetSize(size, size)
  if isWarm() then
    local book = Theme.book()
    local thickness = Theme.pixel((book and size >= 36) and 2 or 1, parent) -- 0.11.1: auf das Pixelraster gerechnet
    local border = newTex(parent, "BACKGROUND", 3)
    border:SetPoint("TOPLEFT", icon, "TOPLEFT", -thickness, thickness)
    border:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", thickness, -thickness)
    fill(border, "cardBorder")
    icon.goalhubBorder = border
    if book then
      icon.goalhubBookRim = true
      icon.goalhubRimThickness = thickness
      paintIconRim(icon)
    end
    pcall(icon.SetTexCoord, icon, book and 0.07 or 0.08, book and 0.93 or 0.92, book and 0.07 or 0.08, book and 0.93 or 0.92)
    local shown, hasTexture = true, false
    local origShow, origHide, origSetTexture = icon.Show, icon.Hide, icon.SetTexture
    local function sync()
      border:SetShown(shown and hasTexture)
    end
    icon.goalhubHasTexture = function()
      return shown and hasTexture
    end
    icon.Show = function(self)
      shown = true
      origShow(self)
      sync()
    end
    icon.Hide = function(self)
      shown = false
      origHide(self)
      sync()
    end
    icon.SetShown = function(self, on)
      if on then
        icon.Show(self)
      else
        icon.Hide(self)
      end
    end
    icon.SetTexture = function(self, tex, ...)
      hasTexture = tex ~= nil
      local result = origSetTexture(self, tex, ...)
      sync()
      return result
    end
    border:Hide()
  end
  if texture then
    icon:SetTexture(texture)
  end
  return icon
end

-- Schrittanzeige im Ablauf: n Striche (3 hoch); die ersten k sind erledigt (Verlauf), die übrigen leer. Liefert ein Feld mit :SetSteps(k)
-- und :SetStepWidth(breite). Klassisch bleibt sie unsichtbar (dort steht nur der Text "Schritt 1 von 3").
function Theme.steps(parent, n, width)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetSize(width or 100, 3)
  holder.segments = {}
  local gap = 4
  local function layout(w)
    local each = math.max(1, math.floor((w - gap * (n - 1)) / n))
    for index, seg in ipairs(holder.segments) do
      seg:SetWidth(each)
      seg:ClearAllPoints()
      seg:SetPoint("TOPLEFT", holder, "TOPLEFT", (index - 1) * (each + gap), 0)
    end
  end
  for index = 1, n do
    local seg = newTex(holder, "ARTWORK", 0)
    seg:SetHeight(3)
    holder.segments[index] = seg
  end
  holder.SetStepWidth = function(self, w)
    self:SetWidth(w)
    layout(w)
  end
  holder.SetSteps = function(self, count)
    self.goalhubStep = count
    for index, seg in ipairs(self.segments) do
      if isWarm() and index <= count then
        gradient(seg, "HORIZONTAL", "barFrom", "barTo")
      else
        fill(seg, "barBg")
      end
    end
  end
  layout(width or 100)
  holder:SetSteps(0)
  if not isWarm() then
    holder:Hide()
  end
  return holder
end

-- Regler (Schieberegler): dunkle Fläche und ein eigener Griff
-- classicAlpha (optional): Deckkraft der Flaeche bei "classic" (0.6.0: Liste 0.7, Regler im Menue 0.8)
function Theme.slider(slider, thumbWidth, thumbHeight, classicAlpha)
  if Theme.book() and not Theme.refined() and ns.Skin and not classicAlpha and ns.Skin.scrollbar(slider, 8, thumbHeight) then
    return nil, nil -- "Dunkel": Bildlaufleiste aus den Grafiken des Spiels
  end
  local bg = newTex(slider, "BACKGROUND", 0)
  bg:SetAllPoints(slider)
  fill(bg, "sliderBg", (not isWarm()) and classicAlpha or nil)
  local thumb = newTex(slider, "OVERLAY", 0)
  thumb:SetSize(thumbWidth, thumbHeight)
  fill(thumb, "sliderThumb")
  Compat.callMethod(slider, "SetThumbTexture", thumb)
  return bg, thumb
end

-- Einblenden: die Deckkraft läuft in duration Sekunden von 0 auf 1 (AnimationGroup mit Alpha). Liefert eine Funktion, die es abspielt;
-- fehlt die Schnittstelle, bleibt sie ohne Wirkung (das Feld erscheint dann sofort). Annahme, im Spiel prüfen: CreateAnimationGroup und
-- CreateAnimation("Alpha") gibt es in Forever.
function Theme.fadeIn(frame, duration)
  local group, anim
  local ok, made = pcall(frame.CreateAnimationGroup, frame)
  if ok and type(made) == "table" then
    local okAnim, alpha = pcall(made.CreateAnimation, made, "Alpha")
    if okAnim and type(alpha) == "table" then
      group, anim = made, alpha
      pcall(anim.SetFromAlpha, anim, 0)
      pcall(anim.SetToAlpha, anim, 1)
      pcall(anim.SetDuration, anim, duration or 0.25)
      pcall(anim.SetOrder, anim, 1)
      pcall(group.SetToFinalAlpha, group, true)
    end
  end
  return function()
    -- "Dunkel": ohne "Effekte" erscheint das Feld sofort
    if group and not (Theme.book() and ns.Skin and not ns.Skin.effectsOn()) then
      pcall(group.Stop, group)
      pcall(group.Play, group)
    end
  end
end

-- Ein quadratisches Symbol mit grünem Verlauf und Haken ("Ziel erreicht" im Toast); nur für "warm"
function Theme.badge(parent, size)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetSize(size, size)
  local edge = newTex(holder, "BACKGROUND", 0)
  edge:SetAllPoints(holder)
  fill(edge, "cardBorder")
  local face = newTex(holder, "BACKGROUND", 1)
  face:SetPoint("TOPLEFT", holder, "TOPLEFT", 1, -1)
  face:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -1, 1)
  gradient(face, "HORIZONTAL", "doneFrom", "doneTo")
  local tick = newTex(holder, "OVERLAY", 0)
  tick:SetPoint("CENTER", holder, "CENTER", 0, 0)
  tick:SetSize(math.floor(size * 0.75), math.floor(size * 0.75))
  if pcall(tick.SetTexture, tick, "Interface\\Buttons\\UI-CheckBox-Check") then
    pcall(tick.SetVertexColor, tick, Theme.rgba("flatTick"))
  else
    fill(tick, "flatTick")
  end
  holder.face, holder.tick = face, tick
  return holder
end

---------------------------------------------------------------------------
-- Geld mit Münzsymbolen (0.9.2)
---------------------------------------------------------------------------

-- Annahme, im Spiel prüfen: diese drei Münz-Grafiken gibt es in Forever (sie gehören zur Geld-Anzeige des Spiels). Der Text steht mit dem
-- Einbettungszeichen |T...|t im Text und kommt hinter die Zahl. Lassen sie sich nicht benutzen, gilt die Schreibweise mit Buchstaben
-- (G/S/K bzw. g/s/c, wie ns.formatMoney); Theme.setMoneyIcons(false) schaltet sie ab.
Theme.MONEY_ICONS = {
  gold = "Interface\\MoneyFrame\\UI-GoldIcon", silver = "Interface\\MoneyFrame\\UI-SilverIcon", copper = "Interface\\MoneyFrame\\UI-CopperIcon",
}
local moneyIcons = true

function Theme.setMoneyIcons(on)
  moneyIcons = on ~= false
end

function Theme.moneyIconsOn()
  return moneyIcons
end

-- Geldbetrag (Kupfer) als Text. short: Summen und Raten, ab 1 Gold ohne Kupfer, ab 100 Gold nur Gold. Nullteile fehlen wie in ns.formatMoney.
-- size: Kantenlänge der Symbole in Punkt (Schriftgröße).
function Theme.moneyText(copper, short, size)
  copper = math.floor(tonumber(copper) or 0)
  if copper < 0 then
    return "-" .. Theme.moneyText(-copper, short, size)
  end
  local out = {}
  for _, part in ipairs(ns.moneyParts(copper, short)) do -- gemeinsame Teile mit ns.formatMoney (Nullteile fehlen, Tausendertrennung)
    if moneyIcons then
      size = size or 12
      out[#out + 1] = string.format("%s|T%s:%d:%d:2:0|t", ns.formatNumber(part[2]), Theme.MONEY_ICONS[part[1]], size, size)
    else
      out[#out + 1] = ns.moneyPartText(part)
    end
  end
  return table.concat(out, " ")
end

-- Text in der Farbe einer Rolle (Farbcode des Spiels |cffRRGGBB ... |r), zum Beispiel für Trend-Pfeile in einer Zeile (0.10.0)
function Theme.coloredText(text, role, region)
  local r, g, b = Theme.rgba(role, nil, region)
  local function byte(v)
    return math.floor(math.max(0, math.min(1, v)) * 255 + 0.5)
  end
  return string.format("|cff%02x%02x%02x%s|r", byte(r), byte(g), byte(b), tostring(text))
end

-- Ein Geld-Feld: Text mit :set(kupfer, kurz). kind: Art der Schrift (Standard "line"); die Symbole passen sich der Schriftgröße an.
function Theme.money(parent, kind, size)
  local fs = Theme.text(parent, kind or "line")
  local object = { text = fs }
  function object.set(copper, short)
    object.copper, object.short = copper, short
    fs:SetText(Theme.moneyText(copper, short, size))
  end
  return object
end
