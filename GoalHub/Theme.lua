local ADDON, ns = ...

-- Theme (0.7.0): das Aussehen von GoalHub an EINER Stelle. Farben, Schriften und Bausteine (Fenster, Knöpfe, Eingabefelder, Kästchen,
-- Balken, Karten, Symbole ...). Kein anderer Code nennt Farbwerte oder Vorlagen des Spiels, er fragt ns.Theme.
--
-- Drei Aussehen, gewählt mit settings.look ("book", "warm" oder "classic"), gültig nach /reload (die Wahl wird beim ersten Bauen gemerkt):
--   book     Zauberbuch (0.8.0, Standard): wie warm gebaut (eigene Flächen, keine Vorlagen), aber mit Pergament-Farben für dunkle Schrift auf
--            hellem Grund; die Grafiken des Spiels kommen über Skin.lua (Atlanten). Fehlt ein Pflicht-Atlas, gilt intern "warm".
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
local FRIZ, ARIAL = "Fonts\\FRIZQT__.TTF", "Fonts\\ARIALN.TTF"
-- Überschriften der Seiten im Zauberbuch. Annahme, im Spiel prüfen: "Fonts\MORPHEUS.TTF" liegt in Forever (sonst gilt FRIZQT, siehe ensureFonts)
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
  -- Modern warm: wie barBg/barEdge (der hellere Balkengrund auf Dunkel gilt nur im Zauberbuch)
  dkBarBg = c(0.165, 0.129, 0.090), dkBarEdge = c(0, 0, 0),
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
  parchment = c(0.110, 0.086, 0.059), glow = c(1, 0.86, 0.45), mist = c(1, 1, 1),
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
  dkBarBg = c(0.15, 0.15, 0.18, 0.9), dkBarEdge = c(0, 0, 0, 0), -- klassisch bleibt wie 0.6.0 (Rolle nur der Vollständigkeit halber)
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
  parchment = c(0.04, 0.04, 0.07), glow = c(1, 0.86, 0.45), mist = c(1, 1, 1),
}

-- Zauberbuch (0.8.0, Lesbarkeit 0.8.1): zwei Textsätze. "Auf Pergament": sattes Dunkelbraun in voller Deckkraft ohne Schatten auf dem
-- mittleren, fleckigen Ocker der Seiten (Rolle "parchment" = Mittelwert #b8935a, "parchmentDark" = dunkler Fleck #9a7642; so sieht das
-- Pergament im Spiel aus, Bildschirmfotos von Benni 2026-11-20). Haupttext hält zum Mittelwert 7 : 1, Zweittext und farbige Zustände
-- mindestens 4,5 : 1; auf dem dunklen Fleck sind 7 : 1 rechnerisch unmöglich (selbst Schwarz hat dort nur 5,0 : 1), dort gelten 4,5 : 1
-- für den Haupttext und 3 : 1 für alles andere. "Auf Dunkel" (Rollen dk...): helle Schrift auf dem deckenden dunklen Grund der Leiste,
-- des Trackers, der Meldungen und ihrer Menüs; Theme.textColor und Theme.text wählen den Satz nach der Fläche (goalhubDark).
local BOOK = {
  bgTop = c(0.753, 0.612, 0.380), bgBottom = c(0.690, 0.549, 0.322), popupBg = c(0.722, 0.576, 0.353),
  border = c(0.290, 0.188, 0.075), outline = c(0, 0, 0),
  sheenTop = c(0.361, 0.259, 0.122, 0.18), sheenBottom = c(0.361, 0.259, 0.122, 0),
  title = c(0.050, 0.026, 0.008), accent = c(0.470, 0.300, 0.050),
  text = c(0.050, 0.026, 0.008), muted = c(0.190, 0.115, 0.050),
  detail = c(0.190, 0.115, 0.050), soft = c(0.190, 0.115, 0.050), plain = c(0.050, 0.026, 0.008),
  dim = c(0.190, 0.115, 0.050), body2 = c(0.050, 0.026, 0.008),
  barBg = c(0.200, 0.140, 0.075), barEdge = c(0.720, 0.560, 0.220), -- 0.10.1: dunkle Rinne mit feinem Goldrand
  dkBarBg = c(0.298, 0.231, 0.141), dkBarEdge = c(0.620, 0.500, 0.280), -- Balkengrund auf dunklem Grund (Leiste, Tracker, Meldungen), 0.8.2
  tipText = c(1, 1, 1), tipMuted = c(0.8, 0.8, 0.8), tipBetter = c(0.4, 1, 0.4), tipAccent = c(0.6, 0.8, 1),
  barFrom = c(0.690, 0.470, 0.110), barTo = c(0.949, 0.780, 0.300),
  doneFrom = c(0.250, 0.450, 0.140), doneTo = c(0.480, 0.720, 0.260), doneText = c(0.078, 0.220, 0.050),
  -- 0.10.1: Knöpfe wie im Zauberbuch des Spiels: rot-braun mit goldener Schrift und Goldrand; ausgeschaltet ein graubraunes Feld
  btnTop = c(0.620, 0.190, 0.125), btnBottom = c(0.345, 0.072, 0.052), btnText = c(1.000, 0.880, 0.530),
  btnOffTop = c(0.470, 0.405, 0.335), btnOffBottom = c(0.345, 0.290, 0.235), btnOffText = c(0.940, 0.895, 0.800),
  rowLine = c(0.290, 0.188, 0.075, 0.40),
  -- 0.10.1 Feinschliff: kleine quadratische Symbolknöpfe (dezenter dunkelbrauner Grund, Goldrand, Symbol in Gold) und die Rinne der Balken
  symTop = c(0.235, 0.140, 0.085), symBottom = c(0.125, 0.072, 0.042), symGlyph = c(1.000, 0.880, 0.530), symOffGlyph = c(0.780, 0.700, 0.560),
  barHi = c(1, 0.96, 0.82), barShade = c(0, 0, 0),
  primTop = c(0.980, 0.820, 0.400), primBottom = c(0.820, 0.620, 0.200), primText = c(0.110, 0.063, 0.016),
  card = c(0.200, 0.120, 0.030, 0.12), cardBorder = c(0.290, 0.188, 0.075, 0.70), hover = c(0.949, 0.780, 0.300, 0.26),
  error = c(0.360, 0.040, 0.030), hint = c(0.340, 0.045, 0.025), live = c(0.050, 0.150, 0.380),
  tileName = c(0.050, 0.026, 0.008), tileNameOff = c(0.190, 0.115, 0.050), tileWhy = c(0.190, 0.115, 0.050), tileWhyOff = c(0.190, 0.115, 0.050),
  inputBg = c(0.980, 0.940, 0.820, 0.70), sliderBg = c(0.200, 0.140, 0.075, 0.60), sliderThumb = c(0.470, 0.300, 0.050),
  flatBtn = c(0.400, 0.286, 0.141), flatBtnOn = c(0.620, 0.431, 0.110), flatInput = c(0.980, 0.940, 0.820, 0.70), flatBox = c(0.980, 0.940, 0.820, 0.70),
  flatTick = c(0.110, 0.063, 0.016), toastGoal = c(0.110, 0.086, 0.059),
  whereText = c(0.190, 0.115, 0.050), noteText = c(0.190, 0.115, 0.050), valueText = c(0.050, 0.026, 0.008),
  markToday = c(0.300, 0.150, 0.000), markLong = c(0.190, 0.115, 0.050),
  restFrom = c(0.176, 0.435, 0.839), restTo = c(0.455, 0.706, 1.000), toneDark = c(0.20, 0.13, 0.07), selText = c(1.000, 0.902, 0.553), headText = c(0.953, 0.878, 0.659), headMuted = c(0.753, 0.690, 0.529), toastCaption = c(0.949, 0.820, 0.450), toastText = c(0.980, 0.940, 0.820),
  bandText = c(0.980, 0.941, 0.820), toneGreen = c(0.24, 0.42, 0.20), toneOchre = c(0.52, 0.36, 0.08), toneBlue = c(0.22, 0.36, 0.56), toneRed = c(0.62, 0.20, 0.16),
  parchment = c(0.722, 0.576, 0.353), parchmentDark = c(0.604, 0.463, 0.259), glow = c(1, 0.86, 0.45), mist = c(1, 0.96, 0.82),
  -- Auf Dunkel: Grund (deckend) und helle Schrift; der Rand ist ein feines Gold
  dkBgTop = c(0.165, 0.118, 0.067), dkBgBottom = c(0.118, 0.082, 0.047), dkEdge = c(0.780, 0.620, 0.280), dkSheenTop = c(0.941, 0.812, 0.478, 0.10),
  dkText = c(0.953, 0.902, 0.784), dkTitle = c(0.980, 0.850, 0.480), dkMuted = c(0.788, 0.714, 0.557),
  dkGood = c(0.600, 0.850, 0.420), dkWarn = c(1.000, 0.620, 0.300), dkHint = c(1.000, 0.780, 0.350), dkError = c(1.000, 0.500, 0.420), dkLive = c(0.550, 0.780, 1.000),
  goldEdge = c(1.000, 0.880, 0.450), goldTop = c(1.000, 0.880, 0.480), goldBottom = c(0.900, 0.700, 0.270),
}

-- Welche Rolle eine Schrift auf dunklem Grund bekommt (Zauberbuch); was hier fehlt, bleibt, wie es ist (zum Beispiel bandText)
local DARK_ROLE = {
  text = "dkText", plain = "dkText", body2 = "dkText", tileName = "dkText",
  title = "dkTitle", valueText = "dkTitle", markToday = "dkTitle", accent = "dkTitle",
  muted = "dkMuted", detail = "dkMuted", soft = "dkMuted", dim = "dkMuted", whereText = "dkMuted", noteText = "dkMuted",
  tileNameOff = "dkMuted", tileWhy = "dkMuted", tileWhyOff = "dkMuted", markLong = "dkMuted",
  doneText = "dkGood", error = "dkError", hint = "dkWarn", live = "dkLive",
}
Theme.DARK_ROLE = DARK_ROLE

-- Farm-Fenster (0.9.2): Zustände, Liste und Bildlaufleiste. Das Fenster steht in allen Aussehen auf dunklem Grund; darum gelten diese Rollen
-- überall als helle Farben (kein Eintrag in DARK_ROLE nötig).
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
  -- Zauberbuch (0.10.1): das Farm-Fenster steht wie alle Fenster auf Pergament, also dunkle, satte Töne (Feinschliff: dunkelgrün läuft,
  -- dunkles Ocker pausiert, dunkelgrau beendet; alle mindestens 4,5 : 1 gegen #b8935a, die Quellen-Zeichen ebenso)
  [BOOK] = farmRoles(c(0.020, 0.200, 0.030), c(0.270, 0.120, 0.000), c(0.170, 0.150, 0.130), c(0.200, 0.140, 0.075, 0.22), c(0.470, 0.300, 0.050), c(0.200, 0.120, 0.030, 0.07), c(0.290, 0.188, 0.075, 0.45),
    c(0.150, 0.105, 0.060), c(0.040, 0.110, 0.300), c(0.270, 0.120, 0.000)),
  [CLASSIC] = farmRoles(c(0.55, 0.9, 0.6), c(1, 0.82, 0), c(0.7, 0.7, 0.7), c(0, 0, 0, 0.5), c(0.6, 0.6, 0.7, 0.9), c(1, 1, 1, 0.05), c(0.5, 0.5, 0.5, 0.6),
    c(0.7, 0.7, 0.7), c(0.5, 0.8, 1), c(1, 0.82, 0)),
}) do
  for role, value in pairs(roles) do
    name[role] = value
  end
end

Theme.palettes = { book = BOOK, warm = WARM, classic = CLASSIC }

---------------------------------------------------------------------------
-- Welches Aussehen gilt?
---------------------------------------------------------------------------

local chosen -- "book", "warm" oder "classic", beim ersten Bauen gemerkt (ein Wechsel gilt erst nach /reload)

-- Die gespeicherte Wahl bleibt "book", auch wenn dem Spiel ein Pflicht-Atlas fehlt; dann gilt intern "warm" (nach einem Spiel-Update klappt es von selbst).
local function lookName()
  if chosen then
    return chosen
  end
  local db = ns.db
  if db then
    local value = type(db.settings) == "table" and db.settings.look or nil
    if value == "classic" then
      chosen = "classic"
    elseif value == "warm" then
      chosen = "warm"
    else
      chosen = (ns.Skin and ns.Skin.available()) and "book" or "warm"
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

-- Zauberbuch: Pergament-Farben und die Grafiken aus Skin.lua
function Theme.book()
  return lookName() == "book"
end

-- Vergisst die gemerkte Wahl (nur für den Probelauf: so wirkt ein "/reload")
function Theme.forget()
  chosen = nil
  if ns.Skin then
    ns.Skin.forget()
  end
end

local function palette()
  local name = lookName()
  if name == "book" then
    return BOOK
  end
  return name == "warm" and WARM or CLASSIC
end

function Theme.c(role)
  return palette()[role] or WARM.text
end

function Theme.rgba(role, alpha)
  local v = palette()[role] or WARM.text
  return v[1], v[2], v[3], alpha or v[4]
end

-- Färbt einen Text mit einer Farbe aus dem Satz. Im Zauberbuch wählt die Fläche den Satz: Texte auf dunklem Grund (fs.goalhubDark, siehe
-- Theme.text) bekommen zur Rolle die helle Entsprechung (DARK_ROLE).
function Theme.textColor(fs, role, alpha)
  if fs.goalhubDark and lookName() == "book" then
    role = DARK_ROLE[role] or role
  end
  fs:SetTextColor(Theme.rgba(role, alpha))
end

-- Färbt eine Textur einfarbig
local function fill(tex, role, alpha)
  Compat.solidColor(tex, Theme.rgba(role, alpha))
end
Theme.fill = fill

local function scaled(v, factor, alpha)
  return { math.min(1, v[1] * factor), math.min(1, v[2] * factor), math.min(1, v[3] * factor), alpha or v[4] }
end

-- Verlauf aus zwei Farben des Satzes. VERTICAL: fromRole unten, toRole oben. HORIZONTAL: fromRole links, toRole rechts.
-- factor macht beide Farben heller (> 1) oder dunkler (< 1); alpha ersetzt die Deckkraft beider.
local function gradient(tex, orientation, fromRole, toRole, factor, alpha)
  local pal = palette()
  local from, to = pal[fromRole] or pal.text, pal[toRole] or pal.text
  factor = factor or 1
  Compat.gradient(tex, orientation, scaled(from, factor, alpha), scaled(to, factor, alpha))
end
Theme.gradient = gradient

local function newTex(frame, layer, sub)
  return frame:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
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
  thickness = thickness or 1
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

-- Farben der Qualität eines Gegenstands für den Rahmen eines Platzes (hell auf Pergament gut sichtbar, darum etwas dunkler als im Spiel).
-- Fehlt die Qualität (leerer Platz) oder ist sie "gewöhnlich", gilt die Rolle "border".
local QUALITY = {
  [0] = c(0.50, 0.50, 0.50), [2] = c(0.10, 0.60, 0.10), [3] = c(0.05, 0.38, 0.80), [4] = c(0.58, 0.20, 0.85),
  [5] = c(0.90, 0.45, 0.00), [6] = c(0.80, 0.62, 0.30), [7] = c(0.00, 0.62, 0.80),
}

-- Färbt die vier Linien eines Rahmens (Theme.ring) nach der Qualität
function Theme.paintQuality(rim, quality)
  local v = QUALITY[quality or -1]
  for _, name in ipairs(EDGE_NAMES) do
    if v then
      Compat.solidColor(rim[name], v[1], v[2], v[3], 1)
    else
      fill(rim[name], "border")
    end
  end
end

-- Rahmen eines Symbols in der Farbe der Qualität (Farm-Sitzung: Beute). quality nil oder gewöhnlich: der normale Rahmen. Zauberbuch: der Atlas-Rahmen
-- wird eingefärbt; Modern warm und klassisch: die Fläche hinter dem Symbol. Setzt vorher alles zurück, was ein früherer Aufruf eingestellt hat
-- (Zeilen werden wiederverwendet).
function Theme.tintIcon(icon, quality)
  local border = icon and icon.goalhubBorder
  if not border then
    return
  end
  local v = QUALITY[quality or -1]
  if border.goalhubAtlas then
    if v then
      pcall(border.SetVertexColor, border, v[1], v[2], v[3], 1)
    else
      pcall(border.SetVertexColor, border, 1, 1, 1, 1)
    end
  elseif v then
    Compat.solidColor(border, v[1], v[2], v[3], 1)
  else
    fill(border, "cardBorder")
  end
end

-- Farbe der Qualität für Text (r, g, b); ohne Qualität die Farbe "text"
function Theme.qualityRGB(quality)
  local v = QUALITY[quality or -1]
  if v then
    return v[1], v[2], v[3]
  end
  return Theme.rgba("text")
end

-- Farbe der Qualität für Text auf dunklem Grund (r, g, b): die Farben der Gegenstandsnamen im Spiel, das Blau etwas heller, damit es lesbar bleibt
local QUALITY_TEXT = {
  [0] = c(0.62, 0.62, 0.62), [1] = c(1, 1, 1), [2] = c(0.12, 1, 0), [3] = c(0.30, 0.62, 1), [4] = c(0.78, 0.45, 1),
  [5] = c(1, 0.50, 0), [6] = c(0.90, 0.80, 0.50), [7] = c(0.30, 0.80, 1),
}

function Theme.qualityTextRGB(quality)
  if lookName() == "book" then
    -- 0.10.1: auf Pergament steht der Name dunkel; die Qualität zeigt der Rahmen des Symbols (Theme.tintIcon), nicht die Schriftfarbe
    local r, g, b = Theme.rgba("text")
    return r, g, b
  end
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
  local parts = { edges = newEdges(frame, layer or "OVERLAY", sub or 1, 0, 1, "border") }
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
  local v = palette()[role] or WARM.text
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
  clock = { ARIAL, 17, "text", "GameFontNormalLarge" }, -- 0.10.1: die Uhr der Farm-Sitzung (im Zauberbuch die größte Zahl des Fensters)
  btn = { ARIAL, 12, "btnText", "GameFontNormal", nil, "dark" },
  btnSmall = { ARIAL, 11, "btnText", "GameFontNormal", nil, "dark" },
  input = { ARIAL, 12, "text", "ChatFontNormal" },
  status = { ARIAL, 12, "error", "GameFontNormal" },
  -- Zauberbuch (0.8.0): Überschriften der Seiten und Name des Charakters in MORPHEUS (Rückfall FRIZQT), Zahlen in ARIALN
  -- Zauberbuch: Schrift auf farbigem oder dunklem Grund (Balken, Kopf des Buchs, Meldung) mit dunklem Schatten; sonst hat die Schrift auf
  -- Pergament keinen Schatten (0.8.1: der helle Schatten wirkte im Spiel wie ein Lichthof). 6. Eintrag "dark" = dunkler Schatten.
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

-- Zauberbuch (0.8.1): größere Schriften auf Pergament (Art -> { Datei, Größe, Rolle }); was hier fehlt, gilt wie in KINDS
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
  -- Schrift auf farbigem oder dunklem Grund (Abschnittsbalken, Kopf des Buchs): hell, mit schwarzem Schatten (6. Eintrag "dark")
  band = { FRIZ, 11, "bandText", "GameFontNormal", nil, "dark" },
  bandCount = { ARIAL, 11, "bandText", "GameFontHighlightSmall", nil, "dark" },
  bookHead = { FRIZ, 14, "headText", "GameFontNormal", nil, "dark" },
  headNote = { ARIAL, 11, "headMuted", "GameFontHighlightSmall", nil, "dark" },
}

local fontNames -- Art -> Name der eigenen Schrift (nur "warm"; fehlt ein Eintrag, gilt die Schrift des Spiels); Art .. "Dk" = auf dunklem Grund

-- Legt eine Schrift an (oder stellt eine vorhandene neu ein). dark: helle Rolle und schwarzer Schatten.
local function makeFont(name, spec, role, shadow)
  local font = rawget(_G, name)
  if type(font) ~= "table" and type(CreateFont) == "function" then
    local ok, made = pcall(CreateFont, name)
    font = ok and made or nil
  end
  if type(font) ~= "table" then
    return false
  end
  local okSet, result = pcall(font.SetFont, font, spec[1], spec[2], "")
  if not (okSet and result ~= false) and spec[5] then
    okSet, result = pcall(font.SetFont, font, spec[5], spec[2], "") -- Rückfall, wenn die Schrift fehlt
  end
  if not (okSet and result ~= false) then
    return false
  end
  local r, g, b, a = Theme.rgba(role)
  pcall(font.SetTextColor, font, r, g, b, a)
  if shadow == "none" then
    pcall(font.SetShadowColor, font, 0, 0, 0, 0) -- dunkle Schrift auf Pergament: kein Schatten, kein Umriss
    pcall(font.SetShadowOffset, font, 0, 0)
  else
    pcall(font.SetShadowColor, font, 0, 0, 0, 1) -- Schatten 1 Punkt schwarz, keine Kontur
    pcall(font.SetShadowOffset, font, 1, -1)
  end
  return true
end

local fontLook -- für welches Aussehen die Schriften eingestellt sind (nil: nur vorläufig, die gespeicherte Wahl war noch nicht da)

local function ensureFonts()
  -- Die Wahl des Aussehens steht erst mit den gespeicherten Daten fest (lookName gibt davor "warm" zurück, ohne es zu merken). Wer vorher
  -- eine Schrift braucht, bekommt die vorläufige; sie wird neu eingestellt, sobald die Daten da sind (die Schriften sind benannte Objekte,
  -- alle Texte folgen von selbst). Reine Absicherung: Im Spiel entstehen die Fenster erst nach dem Laden der Daten. Die blasse Schrift in
  -- 0.8.0 kam vom dunkleren echten Pergament, der zu hellen Zweitfarbe und dem hellen Schatten, nicht von dieser Reihenfolge.
  local look = lookName()
  if fontNames and fontLook == look and ns.db then
    return
  end
  fontNames = {}
  fontLook = ns.db and look or nil
  local book = Theme.book()
  for kind, spec in pairs(KINDS) do
    local base = string.upper(string.sub(kind, 1, 1)) .. string.sub(kind, 2)
    local role = spec[3]
    local shadow = "black"
    if book then
      local bookSpec = BOOK_KINDS[kind]
      if bookSpec then
        spec, role = bookSpec, bookSpec[3]
      end
      if spec[6] ~= "dark" and kind ~= "band" then
        shadow = "none"
      end
    end
    if makeFont("GoalHubFont" .. base, spec, role, shadow) then
      fontNames[kind] = "GoalHubFont" .. base
    end
    -- Zauberbuch: dieselbe Art noch einmal für dunklen Grund (helle Rolle, schwarzer Schatten)
    if book and spec[6] ~= "dark" then
      local darkRole = DARK_ROLE[role] or role
      if makeFont("GoalHubFont" .. base .. "Dk", spec, darkRole, "black") then
        fontNames[kind .. "Dk"] = "GoalHubFont" .. base .. "Dk"
      end
    end
  end
end

-- Name der Schrift zu einer Art (für CreateFontString und SetFontObject). dark: Schrift für dunklen Grund (nur im Zauberbuch)
function Theme.font(kind, dark)
  local spec = KINDS[kind] or KINDS.body
  if not isWarm() then
    return spec[4]
  end
  ensureFonts()
  if dark and fontNames[kind .. "Dk"] then
    return fontNames[kind .. "Dk"]
  end
  return fontNames[kind] or spec[4]
end

-- Steht ein Teil auf dunklem Grund (Zauberbuch)? Ein Fenster mit opts.dark merkt es sich in goalhubDark; alle Kinder erben es.
local function onDark(parent)
  if lookName() ~= "book" then
    return false
  end
  local node = parent
  for _ = 1, 12 do
    if type(node) ~= "table" then
      return false
    end
    if node.goalhubDark then
      return true
    end
    local ok, up = pcall(node.GetParent, node)
    if not ok then
      return false
    end
    node = up
  end
  return false
end

-- Ein Text. kind: eine Art aus KINDS (oder ein alter Name einer Schrift des Spiels). Ohne Schrift fällt es auf einen Text ohne Vorlage zurück.
-- Steht der Text auf dunklem Grund (Zauberbuch), bekommt er die helle Schrift und fs.goalhubDark; Theme.textColor wählt dann die helle Rolle.
function Theme.text(parent, kind, forceDark)
  if kind and not KINDS[kind] then
    kind = LEGACY_KIND[kind] or "body"
  end
  local dark = onDark(parent) or (forceDark == true and lookName() == "book")
  local ok, fs = pcall(parent.CreateFontString, parent, nil, "OVERLAY", Theme.font(kind or "body", dark))
  if not ok or type(fs) ~= "table" then
    fs = parent:CreateFontString(nil, "OVERLAY")
  end
  fs.goalhubDark = dark or nil
  fs:SetJustifyH("LEFT")
  return fs
end

-- Setzt die Schrift einer Art auf einen Text und beachtet dabei seinen Grund (SetFontObject setzt die Farbe zurück: danach Theme.textColor)
function Theme.setFont(fs, kind)
  Compat.callMethod(fs, "SetFontObject", Theme.font(kind, fs.goalhubDark))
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
    -- Zauberbuch (0.10.1): die Einstellung "Deckkraft" gilt für das Pergament, aber nie unter 0,85 (sonst schimmert das Spiel durch und die
    -- Schrift verliert Kontrast); Menüs und Rückfragen sind ganz deckend
    alpha = math.max(alpha or 0.95, 0.85)
    parts.alpha = alpha
    fill(parts.bg, "parchment", alpha)
    parts.bg.goalhubAlpha = alpha
    if parts.art then
      parts.art:SetAlpha(alpha)
    end
    return
  end
  parts.alpha = alpha
  if parts.bare then
    -- Fenster ohne Pergament-Baukasten (Zauberbuch, zum Beispiel die Meldung "Ziel erreicht" mit ihrer Erfolgsgrafik): dunkler Grund darunter
    fill(parts.bg, parts.bgRole or "toastGoal", alpha)
  elseif isWarm() then
    gradient(parts.bg, "VERTICAL", "bgBottom", "bgTop", 1, alpha)
  else
    fill(parts.bg, parts.bgRole or (parts.popup and "popupBg" or "bgTop"), alpha)
  end
  parts.bg.goalhubAlpha = alpha
  if parts.art then
    parts.art:SetAlpha(alpha)
  end
end

-- Kleine Eckzierden (Zauberbuch): an jeder Ecke ein Winkel aus zwei Strichen, innen an der feinen zweiten Linie. Eigene Formen aus Flächen,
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

-- Nimmt einer Schrift den Schatten (dunkle Überschrift auf Pergament: kein Schatten, kein Umriss, volle Deckkraft)
function Theme.noShadow(fs)
  pcall(fs.SetShadowColor, fs, 0, 0, 0, 0)
  pcall(fs.SetShadowOffset, fs, 0, 0)
  return fs
end

-- Schrift auf dunklem Grund (Zauberbuch): Kopfleiste eines Fensters, Titel, Balken. Ohne Zauberbuch bleibt die Schrift, wie sie ist.
function Theme.darkText(fs, kind)
  if lookName() ~= "book" then
    return fs
  end
  fs.goalhubDark = true
  Theme.setFont(fs, kind or "window")
  return fs
end

local function Skin_parchment(frame)
  return ns.Skin.parchment(frame, -3)
end

-- Gibt einem Frame das Aussehen eines Fensters. opts: alpha, popup (Menü, Rückfrage), head (Kopfzeile mit Glanz), title (Titeltext),
-- close (Schließen-Knopf), onClose, template (das Fenster bringt sein Aussehen schon mit: nichts zeichnen), titleX, titleY,
-- noOrnament (Zauberbuch: ohne die feine Zierlinie innen), noFade (Zauberbuch: kein weiches Einblenden, weil das Fenster ein eigenes hat),
-- bare (Zauberbuch: kein Pergament und kein Metallrahmen, weil das Fenster seine eigene Grafik mitbringt: ein dunkler Grund mit der Rolle bgRole).
-- Liefert parts: frame, bg, head, title, close, setAlpha.
function Theme.window(frame, opts)
  opts = opts or {}
  local parts = { frame = frame, alpha = opts.alpha or 0.95, popup = opts.popup, bgRole = opts.bgRole, bare = (opts.bare and Theme.book()) or nil }
  pcall(frame.SetClampedToScreen, frame, true) -- 0.11.1: kein Fenster des Baukastens lässt sich aus dem Bildschirm schieben
  local book = Theme.book() and ns.Skin ~= nil
  if opts.popup and book then
    parts.alpha = 1 -- Zauberbuch: Menüs und Rückfragen sind ganz deckend, sonst schimmert die Seite dahinter durch
  end
  local warm = isWarm()
  local paper = book and not opts.template and not parts.bare
  if not opts.template then
    parts.bg = newTex(frame, "BACKGROUND", -4)
    if warm then
      parts.bg:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
      parts.bg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
    else
      parts.bg:SetAllPoints(frame)
    end
    if paper then
      -- Zauberbuch (0.10.1): alle Fenster haben dieselben Bausteine: Pergament (ein ruhiger Ausschnitt der Seitengrafik), der schlichte
      -- Metallrahmen des Spiels, eine dunkle Kopfleiste mit goldenem Titel und der rote Schließen-Knopf des Spiels. Schrift darauf ist dunkel.
      parts.paper = true
      parts.art, parts.artCropped = Skin_parchment(frame)
      parts.metal = ns.Skin.smallMetal(frame)
      -- Mitte der sichtbaren Kopfleiste (0.10.1 Feinschliff): sie reicht von der Innenkante des oberen Rahmens (pad über dem Fenster; ohne
      -- Rahmen 4 darunter) bis zur Goldlinie (HEAD + 1 darunter). Titel und Kopf-Knöpfe sitzen auf dieser Mitte, auf einer Linie.
      local top = parts.metal and parts.metal.pad or -4
      parts.headCenter = -math.floor((HEAD + 1 - top) / 2 + 0.5)
      -- Pergament und Kopfleiste reichen bis unter die Kanten des Rahmens (der sitzt außen). 0.10.1 nach Prüfung: das Maß folgt der Größe des Fensters
      -- (Skin.smallMetal: kleine Fenster bekommen schmalere Kanten oder nur eine Goldlinie) und wird bei jeder Änderung neu verankert.
      parts.layoutPaper = function()
        local out = parts.metal and parts.metal.fitOut or -3
        parts.art:ClearAllPoints()
        parts.art:SetPoint("TOPLEFT", frame, "TOPLEFT", -out, out)
        parts.art:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", out, -out)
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
        parts.outline = newEdges(frame, "BORDER", 0, -1, 1, "outline")
        parts.edges = newEdges(frame, "BORDER", 1, 0, 1, "border")
      end
      if opts.head then
        -- mit dem Rahmen außen reicht die dunkle Kopfleiste bis unter die Kanten des Rahmens (parts.layoutPaper verankert sie)
        local headIn = (paper and parts.metal) and -(parts.metal.fitOut) or (paper and 4 or 1)
        parts.head = newTex(frame, "BACKGROUND", paper and -1 or -2)
        parts.head:SetPoint("TOPLEFT", frame, "TOPLEFT", headIn, -headIn)
        parts.head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -headIn, -headIn)
        parts.head:SetHeight(paper and (HEAD - headIn + 1) or (HEAD - 1))
        if paper then
          gradient(parts.head, "VERTICAL", "dkBgBottom", "dkBgTop", 1, 1)
        else
          gradient(parts.head, "VERTICAL", "sheenBottom", "sheenTop")
        end
        parts.sep = newTex(frame, "BORDER", 2)
        parts.sep:SetPoint("TOPLEFT", frame, "TOPLEFT", headIn, -HEAD - (paper and 1 or 0))
        parts.sep:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -headIn, -HEAD - (paper and 1 or 0))
        parts.sep:SetHeight(1)
        fill(parts.sep, paper and "goldEdge" or "border", paper and 0.8 or nil)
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
    parts.title = Theme.text(frame, "window", paper) -- Zauberbuch: auf der dunklen Kopfleiste goldene Schrift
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
      parts.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, (opts.head and parts.headCenter or -13) + 11)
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

-- Zauberbuch (0.10.1): ein Knopf mit Tiefe wie im Vorbild: rot-braune Fläche mit Verlauf, heller Oberkante, dunkler Unterkante und
-- Goldrand, Schrift in Gold. Gewählt: goldene Fläche, dunkle Schrift und ein Leuchten außen herum. Ausgeschaltet: graubraunes Feld
-- mit blasser Schrift (kein Fleck). Hover heller, gedrückt dunkler.
-- Symbolknopf (0.10.1 Feinschliff, Skin.symbolize): quadratisch, dezenter dunkelbrauner Grund mit Goldrand, Symbol in Gold. In Ruhe zurückhaltend
-- (Deckkraft Skin.SYMBOL_REST), voll sichtbar, wenn die Maus über der Zeile oder dem Knopf ist (button.goalhubHot); ein gesetzter Favoriten-Stern
-- ist immer voll sichtbar. Hover heller, gedrückt dunkler, ausgeschaltet blass.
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
  local topRole, bottomRole, textRole = "btnTop", "btnBottom", "btnText"
  local rimRole, rimAlpha = "goldEdge", 0.75
  local factor = 1
  if kind == "primary" then
    topRole, bottomRole, textRole = "primTop", "primBottom", "primText"
  end
  if selected and kind ~= "primary" then
    topRole, bottomRole, textRole, rimAlpha = "goldTop", "goldBottom", "primText", 1
  elseif not enabled then
    topRole, bottomRole, textRole, rimRole, rimAlpha = "btnOffTop", "btnOffBottom", "btnOffText", "border", 0.6
  elseif hover then
    factor, rimAlpha = 1.18, 1
  end
  if down then
    factor = 0.8
  end
  fill(button.goalhubEdge, "outline")
  edgeColor(button.goalhubRim, rimRole, rimAlpha)
  gradient(button.goalhubFace, "VERTICAL", bottomRole, topRole, factor)
  fill(button.goalhubHi, "mist", enabled and 0.30 or 0.12)
  fill(button.goalhubLo, "outline", 0.35)
  edgeShown(button.goalhubGlow, selected and enabled)
  local label = button.goalhubLabel
  Theme.textColor(label, textRole)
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
  if kind == "booktab" then
    -- Zauberbuch: quadratisches Symbol (Skin.tab), der aktive Reiter leuchtet; Name darunter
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
      -- Zauberbuch (0.10.1 nach Prüfung): Karte wie im Buch, feiner Goldrand bei Auswahl, weiches Leuchten unter der Maus
      edgeColor(button.goalhubEdges, selected and "goldEdge" or (hover and "goldEdge" or "cardBorder"), (selected and 1) or (hover and 0.6) or nil)
      fill(button.goalhubFace, (hover or selected) and "hover" or "card", (selected and not hover) and 0.18 or nil)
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
    -- Zauberbuch: die gewählte Schaltfläche ist deutlich gewählt (Goldrand, helle goldene Fläche, dunkle Schrift), nicht blass
    topRole, bottomRole, edgeRole, textRole = "goldTop", "goldBottom", "goldEdge", "primText"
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
  elseif kind == "card" then
    button.goalhubFace = newTex(button, "BACKGROUND", -4)
    button.goalhubFace:SetAllPoints(button)
    button.goalhubEdges = newEdges(button, "BORDER", 0, 0, 1, "cardBorder")
  else
    button.goalhubEdge = newTex(button, "BACKGROUND", -4)
    button.goalhubEdge:SetAllPoints(button)
    button.goalhubFace = newTex(button, "BACKGROUND", -3)
    button.goalhubFace:SetPoint("TOPLEFT", button, "TOPLEFT", 1, -1)
    button.goalhubFace:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
  end
  if Theme.book() and kind ~= "booktab" and kind ~= "card" and kind ~= "tab" then
    -- Tiefe (0.10.1): Goldrand innen, helle Oberkante, dunkle Unterkante, Leuchten außen (nur gewählt)
    button.goalhubRim = newEdges(button, "BACKGROUND", -2, 1, 1, "goldEdge", 0.75)
    button.goalhubHi = newTex(button, "BACKGROUND", -1)
    button.goalhubHi:SetPoint("TOPLEFT", button, "TOPLEFT", 2, -2)
    button.goalhubHi:SetPoint("TOPRIGHT", button, "TOPRIGHT", -2, -2)
    button.goalhubHi:SetHeight(1)
    button.goalhubLo = newTex(button, "BACKGROUND", -1)
    button.goalhubLo:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 2, 2)
    button.goalhubLo:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2)
    button.goalhubLo:SetHeight(1)
    button.goalhubGlow = newEdges(button, "BACKGROUND", -5, -2, 2, "glow", 0.5)
    edgeShown(button.goalhubGlow, false)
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
    if kind == "booktab" then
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
      label = Theme.text(button, (kind == "small" or kind == "icon" or kind == "tab") and "btnSmall" or "btn")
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

-- Ein Knopf. kind: "normal" | "primary" | "small" | "icon" | "tab" | "card". Kann wie ein Knopf des Spiels:
-- SetText, GetText, Enable, Disable, IsEnabled, SetEnabled, GetFontString, SetScript OnClick, SetWidth ...
function Theme.button(parent, width, height, onClick, kind)
  local button
  kind = kind or "normal"
  if isWarm() then
    button = CreateFrame("Button", nil, parent)
    button:SetSize(width, height)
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

-- Stellt die Breiten einer Reihe von Knöpfen nach der Beschriftung ein (Breite des Textes + 20, mindestens minWidth, höchstens so viel,
-- dass die Reihe in total passt) und setzt sie mit 4 Abstand von links nach rechts hintereinander. Der erste Knopf behält seinen Platz.
function Theme.fitRow(buttons, minWidth, total)
  local count = #buttons
  if count == 0 then
    return
  end
  local cap = math.floor((total - 4 * (count - 1)) / count)
  for index, button in ipairs(buttons) do
    local label = button.goalhubLabel
    local text = label and label:GetStringWidth()
    local width = minWidth
    if type(text) == "number" and text == text then
      width = math.max(minWidth, math.ceil(text) + 20)
    end
    button:SetWidth(math.min(width, cap))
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
    if button.goalhubFace then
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
    local role = Theme.book() and "goldEdge" or "accent" -- Zauberbuch: feiner Goldrand bei Auswahl
    frame.goalhubSel = {
      outer = newEdges(frame, "BORDER", 3, 0, 1, role),
      inner = newEdges(frame, "BORDER", 3, 1, 1, role),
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
    box.goalhubEdges = newEdges(box, "BORDER", 0, 0, 1, "border")
    box.goalhubBg = newTex(box, "BACKGROUND", -3)
    box.goalhubBg:SetPoint("TOPLEFT", box, "TOPLEFT", 1, -1)
    box.goalhubBg:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -1, 1)
    fill(box.goalhubBg, "inputBg")
    box:HookScript("OnEditFocusGained", function(self)
      edgeColor(self.goalhubEdges, "accent")
    end)
    box:HookScript("OnEditFocusLost", function(self)
      edgeColor(self.goalhubEdges, "border")
    end)
    Compat.callMethod(box, "SetFontObject", Theme.font("input"))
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
  if isWarm() then
    button = CreateFrame("Button", nil, parent)
    button:SetSize(14, 14)
    button.goalhubEdges = newEdges(button, "BORDER", 0, 0, 1, "muted")
    button.goalhubFace = newTex(button, "BACKGROUND", -3)
    button.goalhubFace:SetPoint("TOPLEFT", button, "TOPLEFT", 1, -1)
    button.goalhubFace:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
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
    if isWarm() and button.goalhubFace then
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
  local warm = isWarm()
  -- Auf dunklem Grund gilt ein hellerer Balkengrund mit feinem Rand; nur im Zauberbuch (Leiste, Tracker, Meldungen). Modern warm bleibt wie 0.7.x.
  local dark = Theme.book() and onDark(parent)
  bar.goalhubDark = dark or nil
  if warm then
    bar.edge = newTex(bar, "BACKGROUND", -4)
    bar.edge:SetAllPoints(bar)
    fill(bar.edge, dark and "dkBarEdge" or "barEdge")
    bar.track = newTex(bar, "BACKGROUND", -3)
    bar.track:SetPoint("TOPLEFT", bar, "TOPLEFT", 1, -1)
    bar.track:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -1, 1)
  else
    bar.track = newTex(bar, "BACKGROUND", -3)
    bar.track:SetAllPoints(bar)
  end
  fill(bar.track, dark and "dkBarBg" or "barBg")
  bar.fill = newTex(bar, "ARTWORK", 1)
  local inset = warm and 1 or 0
  bar.inner = width - 2 * inset
  bar.fill:SetPoint("TOPLEFT", bar, "TOPLEFT", inset, -inset)
  bar.fill:SetHeight(height - 2 * inset)
  bar.fill:SetWidth(1)
  if Theme.book() then
    -- Zauberbuch (0.10.1 Feinschliff): eine dunkle Rinne mit feinem Goldrand (der Rand ist bar.edge), die Füllung mit Verlauf und heller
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
    parts.edges = newEdges(frame, "BORDER", 0, 0, 1, "cardBorder")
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

-- Zeile unter der Maus: 2 Punkte breite Kante links in accent und leichte Fläche (nur "warm" und "book"). Im Zauberbuch blendet sie weich ein
-- (0.15 s, Skin.fader) und das Symbol der Zeile leuchtet im Rahmen auf.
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
    if book and icon and icon.goalhubFrameFade and icon.goalhubHasTexture and icon.goalhubHasTexture() then
      icon.goalhubFrameFade(on)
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

-- Ein Spielsymbol: beschnitten (SetTexCoord) und mit 1 Punkt Rand. Liefert die Textur des Symbols; Show, Hide, SetShown und SetTexture
-- ziehen den Rand mit. Klassisch eine schlichte Textur wie in 0.6.0.
function Theme.icon(parent, size, texture)
  local icon = newTex(parent, "ARTWORK", 0)
  icon:SetSize(size, size)
  if isWarm() then
    -- Zauberbuch: Rahmen aus dem Atlas (Skin.iconFrame); fehlt er, der Rand von "Modern warm"
    local border = Theme.book() and ns.Skin and ns.Skin.iconFrame(parent, icon, size >= 24 and 3 or 2) or nil
    if border then
      border.goalhubAtlas = true
    else
      border = newTex(parent, "BACKGROUND", 3)
      border:SetPoint("TOPLEFT", icon, "TOPLEFT", -1, 1)
      border:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 1, -1)
      fill(border, "cardBorder")
    end
    icon.goalhubBorder = border
    pcall(icon.SetTexCoord, icon, 0.08, 0.92, 0.08, 0.92)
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
  if Theme.book() and ns.Skin and not classicAlpha and ns.Skin.scrollbar(slider, 8, thumbHeight) then
    return nil, nil -- Zauberbuch: Bildlaufleiste aus den Grafiken des Spiels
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
    -- Zauberbuch: ohne "Effekte" erscheint das Feld sofort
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
  if short then
    if copper >= 1000000 then
      copper = math.floor(copper / 10000) * 10000
    elseif copper >= 10000 then
      copper = math.floor(copper / 100) * 100
    end
  end
  local gold, silver, rest = math.floor(copper / 10000), math.floor((copper % 10000) / 100), copper % 100
  local show = {}
  if gold > 0 then
    show[#show + 1] = { "gold", gold }
  end
  if silver > 0 then -- 0.11.1: Stellen mit null fehlen auch zwischen Gold und Kupfer ("12 G 5 K", nicht "12 G 0 S 5 K")
    show[#show + 1] = { "silver", silver }
  end
  if rest > 0 or #show == 0 then
    show[#show + 1] = { "copper", rest }
  end
  local L = ns.L
  local out = {}
  for _, part in ipairs(show) do
    if moneyIcons then
      size = size or 12
      out[#out + 1] = string.format("%s|T%s:%d:%d:2:0|t", ns.formatNumber(part[2]), Theme.MONEY_ICONS[part[1]], size, size)
    else
      out[#out + 1] = string.format(L[({ gold = "moneyGold", silver = "moneySilver", copper = "moneyCopper" })[part[1]]], part[2])
    end
  end
  return table.concat(out, " ")
end

-- Text in der Farbe einer Rolle (Farbcode des Spiels |cffRRGGBB ... |r), zum Beispiel für Trend-Pfeile in einer Zeile (0.10.0)
function Theme.coloredText(text, role)
  local r, g, b = Theme.rgba(role)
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
