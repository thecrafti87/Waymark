local ADDON, ns = ...

-- Skin (0.8.0): das Aussehen "Zauberbuch". Hier stehen die Grafiken des Spiels (Atlanten), die Prüfung, ob es sie in Forever gibt, und die
-- Bausteine, die sie benutzen: Buch (Rahmen, Kopf, zwei Seiten, Band), Porträt, Symbolrahmen, farbige Abschnittsbalken, Zierlinie, Bildlaufleiste,
-- Suchfeld, Schließen-Knopf, Reiter-Symbole, Glanz auf Balken, Aufleuchten, Meldung "Ziel erreicht".
--
-- GoalHub liefert KEINE Dateien des Spiels aus: jede Grafik wird zur Laufzeit per Name geholt (Texture:SetAtlas). Gibt es einen Atlas nicht,
-- ersetzt ihn der passende Baustein von "Modern warm" (Kür-Atlas) oder das ganze Aussehen fällt auf "Modern warm" zurück (Pflicht-Atlas, siehe
-- Skin.available und Theme.lua). /goalhub atlas nennt, was fehlt.
--
-- Annahme (alle Namen unten): aus den Oberflächen-Quellen für Retail (Recherche 2026-11-20); ob jeder Atlas in Forever vorhanden ist, ist
-- UNGEPRÜFT und im Spiel zu prüfen (/goalhub atlas). Ebenso ungeprüft: Größen und Lage der Teile (Ecken des Metallrahmens, Porträtring,
-- Band), die Textur der Porträt-Maske, die Symbole der Reiter. Alles Unsichere läuft über Compat und pcall.

local Compat = ns.Compat
local Theme = ns.Theme

local Skin = {}
ns.Skin = Skin

---------------------------------------------------------------------------
-- Atlas-Namen (Annahme aus Retail-UI-Quellen 2026-11-20, in Forever prüfen)
---------------------------------------------------------------------------

local A = {
  head = "spellbook-background-evergreen-header",
  left = "spellbook-background-evergreen-left",
  right = "spellbook-background-evergreen-right",
  ribbon = "spellbook-background-evergreen-ribbon",
  backplate = "spellbook-list-backplate",
  divider = "spellbook-divider",
  iconFrame = "spellbook-item-iconframe",
  iconFrameHover = "spellbook-item-iconframe-hover",
  iconFrameInactive = "spellbook-item-iconframe-inactive",
  rowPlate = "spellbook-item-backplate",
  portrait = "UI-Frame-Portrait",
  cornerTL = "UI-Frame-PortraitMetal-CornerTopLeft",
  cornerTR = "UI-Frame-Metal-CornerTopRight",
  cornerBL = "UI-Frame-Metal-CornerBottomLeft",
  cornerBR = "UI-Frame-Metal-CornerBottomRight",
  edgeTop = "_UI-Frame-Metal-EdgeTop",
  edgeBottom = "_UI-Frame-Metal-EdgeBottom",
  edgeLeft = "!UI-Frame-Metal-EdgeLeft",
  edgeRight = "!UI-Frame-Metal-EdgeRight",
  exit = "RedButton-Exit",
  exitPressed = "RedButton-exit-pressed",
  exitHighlight = "RedButton-Highlight",
  searchLeft = "common-search-border-left",
  searchRight = "common-search-border-right",
  searchMiddle = "common-search-border-middle",
  searchGlass = "common-search-magnifyingglass",
  scrollTrackTop = "minimal-scrollbar-track-top",
  scrollTrackMiddle = "!minimal-scrollbar-track-middle",
  scrollTrackBottom = "minimal-scrollbar-track-bottom",
  scrollThumbTop = "minimal-scrollbar-small-thumb-top",
  scrollThumbMiddle = "minimal-scrollbar-small-thumb-middle",
  scrollThumbBottom = "minimal-scrollbar-small-thumb-bottom",
  -- 0.10.1: der schlichte Metallrahmen für die kleinen Fenster (Annahme aus Retail-UI-Quellen, in Forever prüfen); fehlt er, gilt der
  -- normale Metallrahmen (mit der normalen Ecke links oben), fehlt auch der, der feine Rand von Theme
  sCornerTL = "UI-Frame-SimpleMetal-CornerTopLeft", sCornerTR = "UI-Frame-SimpleMetal-CornerTopRight",
  sCornerBL = "UI-Frame-SimpleMetal-CornerBottomLeft", sCornerBR = "UI-Frame-SimpleMetal-CornerBottomRight",
  sEdgeTop = "_UI-Frame-SimpleMetal-EdgeTop", sEdgeBottom = "_UI-Frame-SimpleMetal-EdgeBottom",
  sEdgeLeft = "!UI-Frame-SimpleMetal-EdgeLeft", sEdgeRight = "!UI-Frame-SimpleMetal-EdgeRight",
  nCornerTL = "UI-Frame-Metal-CornerTopLeft",
  toastBg = "ui-achievement-alert-background",
  toastGlow = "ui-achievement-alert-glow-glow",
  toastShine = "ui-achievement-alert-glow-shine",
  toastIconFrame = "ui-achievement-iconframe",
  questBg = "QuestLog-main-background",
  -- Seite "Dein Charakter": grüner Pfeil an einem Platz, für den GoalHub etwas Besseres kennt (Annahme aus Retail-UI-Quellen, in Forever prüfen)
  upgradeArrow = "bags-greenarrow",
  -- Namen aus der Spezifikation, die GoalHub noch nicht benutzt (Größe und Lage sind unbekannt, ohne das Spiel nicht zu prüfen):
  questFiligree = "questlog-frame-filigree",
  tabActiveLeft = "uiframe-activetab-left",
  tabActiveRight = "uiframe-activetab-right",
  tabActiveCenter = "_uiframe-activetab-center",
  tabLeft = "uiframe-tab-left",
  tabRight = "uiframe-tab-right",
  tabCenter = "_uiframe-tab-center",
}
Skin.atlas = A

-- Pflicht: fehlt eines, fällt das ganze Aussehen auf "Modern warm" zurück
Skin.REQUIRED = {
  A.head, A.left, A.right,
  A.cornerTL, A.cornerTR, A.cornerBL, A.cornerBR,
  A.edgeTop, A.edgeBottom, A.edgeLeft, A.edgeRight,
}

-- Kür: fehlt eines, ersetzt nur dieses Teil der Baustein von "Modern warm"
Skin.OPTIONAL = {
  A.ribbon, A.backplate, A.divider, A.iconFrame, A.iconFrameHover, A.iconFrameInactive, A.rowPlate, A.portrait,
  A.exit, A.exitPressed, A.exitHighlight,
  A.sCornerTL, A.sCornerTR, A.sCornerBL, A.sCornerBR, A.sEdgeTop, A.sEdgeBottom, A.sEdgeLeft, A.sEdgeRight, A.nCornerTL,
  A.searchLeft, A.searchRight, A.searchMiddle, A.searchGlass,
  A.scrollTrackTop, A.scrollTrackMiddle, A.scrollTrackBottom, A.scrollThumbTop, A.scrollThumbMiddle, A.scrollThumbBottom,
  A.toastBg, A.toastGlow, A.toastShine, A.toastIconFrame, A.questBg, A.upgradeArrow,
}

-- Symbole der Reiter. Annahme, im Spiel prüfen: diese Dateien aus Interface\Icons gibt es seit Classic.
Skin.TAB_ICONS = {
  today = "Interface\\Icons\\INV_Misc_PocketWatch_01",
  stock = "Interface\\Icons\\INV_Scroll_03",
  treasures = "Interface\\Icons\\INV_Box_02",
  farm = "Interface\\Icons\\INV_Pick_02", -- 0.9.0 Spitzhacke; Annahme, im Spiel prüfen: dieses Symbol gibt es
  gold = "Interface\\Icons\\INV_Misc_Coin_01", -- 0.10.0 Münze; Annahme, im Spiel prüfen: dieses Symbol gibt es
}

-- Maße des Buchs (Geometrie, die Hub.lua nutzt). TITLE_X: bis hierhin reichen die Reiter (der Titel "GoalHub" steht seit 0.10.1 im oberen Rahmen).
Skin.GEO = { W = 960, H = 600, HEAD = 68, FOLD = 357, LEFT_X = 24, LEFT_W = 330, RIGHT_X = 360, TITLE_X = 446 }

-- Sichere Innenflächen der beiden Seiten (0.10.1), in Punkt vom linken oberen Eck des Buchs aus (y nach unten). ALLES, was auf einer Seite
-- steht (Überschrift, Zierlinie, Texte, Balken, Karten, Bildlaufleiste, Fußzeile), liegt innerhalb dieses Rechtecks und nutzt dieselbe linke
-- und rechte Kante. Sie sparen aus: die Schnörkel oben an den Seitenecken (mindestens 20 unter der Kopfleiste), das Lesezeichen-Band links
-- vom Falz und die Wellen am Falz (links/rechts mindestens 28, am Falz mehr), die Zierecken unten (mindestens 60 von der Unterkante, die Ecke ist etwa 50 bis 64 Punkt groß).
-- Annahme, aus Bennis Bildschirmfoto (0.8.0, Spiel) geschätzt, im Spiel prüfen: die Maße kommen von dort, nicht aus den Grafiken.
local GEO = Skin.GEO
Skin.INNER = {
  left = { x1 = 30, x2 = GEO.FOLD - 41, y1 = GEO.HEAD + 20, y2 = GEO.H - 60 },
  right = { x1 = GEO.FOLD + 46, x2 = GEO.W - 40, y1 = GEO.HEAD + 20, y2 = GEO.H - 60 },
}

-- Gleiche Maße in allen Fenstern (0.10.1): Außenabstand, Abstand zwischen Elementen, Höhe einer Karte und einer kompakten Zeile,
-- Symbolgrößen. Schriftgrößen stehen in Theme.lua (drei Stufen: Überschrift 22 bis 24, Text 12 bis 13, Zweittext 11).
Skin.METRIC = { pad = 12, gap = 8, card = 44, compact = 22, iconCard = 36, iconCompact = 18, head = 28, scrollbar = 10, symbol = 22, crossGap = 10 }

-- Annahme, im Spiel prüfen: Textur der runden Maske für das Porträt (Datei aus dem Spiel; fehlt sie, bleibt das Porträt eckig)
local PORTRAIT_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
-- Annahme, im Spiel prüfen: grüner Pfeil nach oben, wenn der Atlas "bags-greenarrow" fehlt (Datei aus dem Spiel; fehlt sie, zeigt das Spiel ein Ersatzbild)
local ARROW_TEXTURE = "Interface\\Buttons\\UI-MicroStream-Green"
-- Annahme, im Spiel prüfen: Stern für das Funkeln, wenn der Atlas fehlt
local SPARK_TEXTURE = "Interface\\Cooldown\\star4"

---------------------------------------------------------------------------
-- Prüfung
---------------------------------------------------------------------------

local cache = {}

local function has(name)
  local known = cache[name]
  if known == nil then
    known = Compat.atlasExists(name)
    cache[name] = known
  end
  return known
end

function Skin.has(name)
  return has(name)
end

-- Vergisst die gemerkten Antworten (für den Probelauf)
function Skin.forget()
  cache = {}
end

-- Liste der fehlenden Atlanten: Pflicht, Kür
function Skin.missing()
  local required, optional = {}, {}
  for _, name in ipairs(Skin.REQUIRED) do
    if not has(name) then
      required[#required + 1] = name
    end
  end
  for _, name in ipairs(Skin.OPTIONAL) do
    if not has(name) then
      optional[#optional + 1] = name
    end
  end
  return required, optional
end

-- Sind alle Pflicht-Atlanten da? Dann darf das Zauberbuch gebaut werden.
function Skin.available()
  local required = Skin.missing()
  return #required == 0
end

-- Kann das Spiel überhaupt sagen, welche Atlanten es hat?
function Skin.canAsk()
  local api = _G.C_Texture
  return type(api) == "table" and type(api.GetAtlasInfo) == "function"
end

-- /goalhub atlas: schreibt in den Chat, was das Spiel hat
function Skin.report()
  local L = ns.L
  if not Skin.canAsk() then
    ns.print(L.atlasNoApi)
    return
  end
  local required, optional = Skin.missing()
  if #required > 0 then
    ns.print(string.format(L.atlasMissingRequired, table.concat(required, ", ")))
  end
  if #optional > 0 then
    ns.print(string.format(L.atlasMissingOptional, table.concat(optional, ", ")))
  end
  if #required == 0 and #optional == 0 then
    ns.print(string.format(L.atlasAllThere, #Skin.REQUIRED + #Skin.OPTIONAL))
  end
  ns.print(string.format(L.atlasLook, L["look" .. string.upper(string.sub(Theme.look(), 1, 1)) .. string.sub(Theme.look(), 2)]))
  Skin.reportSizes()
end

-- Einstellung "Effekte" (Standard an): Glanz, Leuchten und Funkeln
function Skin.effectsOn()
  local settings = ns.db and ns.db.settings
  return not (type(settings) == "table" and settings.effects == false)
end

---------------------------------------------------------------------------
-- Kleine Hilfen
---------------------------------------------------------------------------

local function newTex(parent, layer, sub)
  return parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
end

-- Streifen aus 1-Punkt-Flächen (Symbole) sollen bei anderer UI-Skalierung nicht ausfransen: kein Einrasten am Pixelraster, kein Versatz.
-- Annahme, im Spiel prüfen: SetSnapToPixelGrid und SetTexelSnappingBias gibt es an Texturen (Retail-Schnittstelle); fehlen sie, bleibt alles wie bisher.
local function unsnap(tex)
  pcall(tex.SetSnapToPixelGrid, tex, false)
  pcall(tex.SetTexelSnappingBias, tex, 0)
  return tex
end

-- Eine Textur mit Atlas (true, wenn gesetzt)
local function atlasTex(parent, name, layer, sub, useSize)
  local tex = newTex(parent, layer, sub)
  local set = Compat.setAtlas(tex, name, useSize)
  return tex, set
end

local function newGroup(region)
  local ok, group = pcall(region.CreateAnimationGroup, region)
  if ok and type(group) == "table" then
    return group
  end
  return nil
end

local function newAnim(group, kind)
  local ok, anim = pcall(group.CreateAnimation, group, kind)
  if ok and type(anim) == "table" then
    return anim
  end
  return nil
end

-- Aufleuchten: ein Bereich (Textur) blendet in 0.15 s ein und beim Verlassen sofort aus. Liefert eine Funktion show(an/aus).
-- Ohne "Effekte" (oder ohne Animationen im Spiel) erscheint er einfach.
function Skin.fader(region, duration)
  local group
  local function ensure()
    if group == nil then
      group = false
      local made = newGroup(region)
      local anim = made and newAnim(made, "Alpha")
      if made and anim then
        pcall(anim.SetFromAlpha, anim, 0)
        pcall(anim.SetToAlpha, anim, 1)
        pcall(anim.SetDuration, anim, duration or 0.15)
        pcall(anim.SetOrder, anim, 1)
        pcall(made.SetToFinalAlpha, made, true)
        group = made
      end
    end
    return group or nil
  end
  local lit = false
  return function(on)
    if on then
      region:Show()
      local was = lit
      lit = true
      if was then
        return
      end
      if Skin.effectsOn() then
        local g = ensure()
        if g then
          pcall(g.Stop, g)
          pcall(g.Play, g)
        end
      elseif group then
        pcall(group.Stop, group)
      end
    else
      lit = false
      if group then
        pcall(group.Stop, group)
      end
      region:Hide()
    end
  end
end

---------------------------------------------------------------------------
-- Zierlinie
---------------------------------------------------------------------------

-- Zierlinie unter einer Überschrift und zwischen großen Blöcken: Atlas "spellbook-divider", sonst eine feine Linie (Kür mit Rückfall).
-- Liefert die Textur; der Aufrufer verankert sie. maxHeight (Standard 16) begrenzt die Höhe, wo wenig Platz zwischen zwei Blöcken ist.
function Skin.divider(parent, width, maxHeight)
  local tex, set = atlasTex(parent, A.divider, "ARTWORK", 1, false)
  if set then
    local _, h = Compat.atlasSize(A.divider)
    tex:SetSize(width, math.min(math.max(h or 8, 4), maxHeight or 16))
  else
    Theme.fill(tex, "border", 0.55)
    tex:SetSize(width, 1)
  end
  tex.goalhubAtlas = set
  return tex
end

-- Weiches Einblenden beim Öffnen (0,15 s) für ein ganzes Fenster; mit der Einstellung "Effekte" aus erscheint es sofort. Einmal je Fenster.
function Skin.fadeIn(frame, duration)
  if frame.goalhubFadeIn then
    return frame.goalhubFadeIn
  end
  local group
  -- Spielt die Einblendung einmal (Ereignis OnShow, bei einem frisch gebauten Fenster auch von Hand: es ist dann schon gezeigt und meldet kein OnShow)
  local function play()
    if not Skin.effectsOn() then
      if group then
        pcall(group.Stop, group)
      end
      return
    end
    if group == nil then
      group = false
      local made = newGroup(frame)
      local anim = made and newAnim(made, "Alpha")
      if made and anim then
        pcall(anim.SetFromAlpha, anim, 0)
        pcall(anim.SetToAlpha, anim, 1)
        pcall(anim.SetDuration, anim, duration or 0.15)
        pcall(anim.SetOrder, anim, 1)
        pcall(made.SetToFinalAlpha, made, true)
        group = made
      end
    end
    if group then
      pcall(group.Stop, group)
      pcall(group.Play, group)
    end
  end
  frame.goalhubFadeIn = play
  frame:HookScript("OnShow", play)
  return play
end

---------------------------------------------------------------------------
-- Buch
---------------------------------------------------------------------------

-- Metallrahmen um das Buch: vier Ecken (in Größe des Atlas) und vier Kanten, in einem Überlagerungs-Frame über dem Inhalt.
-- Annahme, im Spiel prüfen: Lage der Ecken wie bei der Vorlage "PortraitFrameTemplate" (links oben ragt die Ecke mit dem Porträtring heraus).
function Skin.metal(frame)
  local holder = CreateFrame("Frame", nil, frame)
  holder:SetAllPoints(frame)
  local level = 1
  local okLevel, current = pcall(frame.GetFrameLevel, frame)
  if okLevel and type(current) == "number" then
    level = current
  end
  pcall(holder.SetFrameLevel, holder, level + 40)
  local parts = { holder = holder }
  local function corner(name, point, x, y)
    local tex = atlasTex(holder, name, "OVERLAY", 4, true)
    tex:SetPoint(point, frame, point, x, y)
    return tex
  end
  parts.tl = corner(A.cornerTL, "TOPLEFT", -13, 16)
  parts.tr = corner(A.cornerTR, "TOPRIGHT", 4, 16)
  parts.bl = corner(A.cornerBL, "BOTTOMLEFT", -13, -3)
  parts.br = corner(A.cornerBR, "BOTTOMRIGHT", 4, -3)
  local function edge(name, horizontal)
    local tex = atlasTex(holder, name, "OVERLAY", 3, false)
    local w, h = Compat.atlasSize(name)
    if horizontal then
      tex:SetHeight(h or 16)
      pcall(tex.SetHorizTile, tex, true)
    else
      tex:SetWidth(w or 16)
      pcall(tex.SetVertTile, tex, true)
    end
    return tex
  end
  parts.top = edge(A.edgeTop, true)
  parts.top:SetPoint("TOPLEFT", parts.tl, "TOPRIGHT", 0, 0)
  parts.top:SetPoint("TOPRIGHT", parts.tr, "TOPLEFT", 0, 0)
  parts.bottom = edge(A.edgeBottom, true)
  parts.bottom:SetPoint("BOTTOMLEFT", parts.bl, "BOTTOMRIGHT", 0, 0)
  parts.bottom:SetPoint("BOTTOMRIGHT", parts.br, "BOTTOMLEFT", 0, 0)
  parts.leftEdge = edge(A.edgeLeft, false)
  parts.leftEdge:SetPoint("TOPLEFT", parts.tl, "BOTTOMLEFT", 0, 0)
  parts.leftEdge:SetPoint("BOTTOMLEFT", parts.bl, "TOPLEFT", 0, 0)
  parts.rightEdge = edge(A.edgeRight, false)
  parts.rightEdge:SetPoint("TOPRIGHT", parts.tr, "BOTTOMRIGHT", 0, 0)
  parts.rightEdge:SetPoint("BOTTOMRIGHT", parts.br, "TOPRIGHT", 0, 0)
  -- der Außenrand zählt beim Begrenzen der Lage am Bildschirmrand mit (Annahme, im Spiel prüfen: SetClampRectInsets, Kanten nach außen)
  pcall(frame.SetClampRectInsets, frame, -13, 4, 16, -3)
  return parts
end

-- Hebt ein Teil über den Metallrahmen des Buchs (Knöpfe im Kopf liegen sonst unter den Ecken)
function Skin.raise(widget, base)
  local level = 1
  local ok, current = pcall(base.GetFrameLevel, base)
  if ok and type(current) == "number" then
    level = current
  end
  pcall(widget.SetFrameLevel, widget, level + 50)
end

---------------------------------------------------------------------------
-- Baukasten der kleinen Fenster (0.10.1): Pergament, schlichter Metallrahmen, "?"-Hilfe, Symbole für Kopf-Knöpfe
---------------------------------------------------------------------------

-- Pergament-Fläche in einem Fenster: ein ruhiger Ausschnitt (die mittleren 40 Prozent) der rechten Buchseite ohne Schnörkel und Falz.
-- Ein Atlas hat eigene Koordinaten in einer größeren Datei: C_Texture.GetAtlasInfo liefert Datei und Rand, daraus wird der Ausschnitt
-- gerechnet und mit SetTexture + SetTexCoord gesetzt. Geht das nicht (alles in pcall), gilt die Pergament-Farbfläche aus Theme.
-- Annahme, im Spiel prüfen: GetAtlasInfo liefert file (oder filename) und left-/right-/top-/bottomTexCoord; die Mitte der Seite ist ruhig.
-- Liefert die Textur und true, wenn der Ausschnitt gesetzt ist.
Skin.CROP = { 0.30, 0.70, 0.30, 0.70 }

function Skin.parchment(frame, sub)
  local tex = newTex(frame, "BACKGROUND", sub or -6)
  local info = Compat.atlasInfo(A.right)
  local file = info and (info.file or info.filename)
  if info and file and type(info.leftTexCoord) == "number" and type(info.rightTexCoord) == "number"
    and type(info.topTexCoord) == "number" and type(info.bottomTexCoord) == "number" then
    local u0, u1, v0, v1 = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
    local c = Skin.CROP
    local okTex = pcall(tex.SetTexture, tex, file)
    local okCoord = okTex and pcall(tex.SetTexCoord, tex, u0 + (u1 - u0) * c[1], u0 + (u1 - u0) * c[2], v0 + (v1 - v0) * c[3], v0 + (v1 - v0) * c[4])
    if okTex and okCoord then
      tex.goalhubCrop = true
      return tex, true
    end
  end
  Theme.fill(tex, "parchment")
  return tex, false
end

local FRAME_SIMPLE = { A.sCornerTL, A.sCornerTR, A.sCornerBL, A.sCornerBR, A.sEdgeTop, A.sEdgeBottom, A.sEdgeLeft, A.sEdgeRight }
local FRAME_NORMAL = { A.nCornerTL, A.cornerTR, A.cornerBL, A.cornerBR, A.edgeTop, A.edgeBottom, A.edgeLeft, A.edgeRight }

local function allThere(list)
  for _, name in ipairs(list) do
    if not has(name) then
      return false
    end
  end
  return true
end

Skin.FRAME_PAD = 8 -- Abstand des Rahmens der kleinen Fenster zum Frame (zusätzlich zur Dicke der Kanten)

-- Feste Höchstmaße des Rahmens der kleinen Fenster (0.10.1 nach Prüfung). Die echte Größe der Atlanten kennt nur das Spiel; deshalb sitzen Ecken
-- und Kanten auf festen, zum Fenster passenden Maßen und nehmen nie die Eigengröße des Atlas: Ecke höchstens 24, Kante höchstens 8. Ist das
-- Fenster in Breite oder Höhe unter 120 (soft), schrumpfen beide im Verhältnis; unter 56 (line) bleibt nur eine feine Goldlinie statt des
-- Metallrahmens, damit ein kleiner Rahmen nie riesig wird oder sich selbst überlappt.
Skin.METAL = { corner = 24, edge = 8, soft = 120, line = 56 }

-- Maße (Ecke, Kante) für ein Fenster der Größe w mal h; nil, nil heißt: nur die feine Goldlinie. Ist die Größe noch unbekannt (0), gelten die
-- vollen Maße; der Rahmen rechnet bei OnSizeChanged und beim Zeigen neu.
function Skin.metalDims(w, h)
  local m = Skin.METAL
  local span = math.min((type(w) == "number" and w > 0) and w or m.soft, (type(h) == "number" and h > 0) and h or m.soft)
  if span < m.line then
    return nil, nil
  end
  local scale = math.min(1, span / m.soft)
  return math.max(10, math.floor(m.corner * scale + 0.5)), math.max(4, math.floor(m.edge * scale + 0.5))
end

-- Metallrahmen für ein kleines Fenster: die schlichte Fassung, sonst der normale Rahmen, sonst nil (dann bleibt der feine Rand von Theme).
-- Liefert { holder, simple, thickness, corner, outer, fitOut, line, fit, ... } oder nil. Der Rahmen sitzt AUSSEN um das Fenster (seine Kanten liegen
-- außerhalb des Frames, nur die größeren Ecken ragen etwas hinein), damit der Inhalt mit dem Außenabstand von 12 frei bleibt.
-- outer ist das Höchstmaß (Kante 8 plus Abstand 8): so weit reicht der Rahmen höchstens über den Frame hinaus (Dock-Felder rücken darum weg).
-- fitOut ist das aktuelle Maß, bis zu dem Pergament und Kopfleiste reichen; parts.onFit(fitOut) meldet jede Änderung (Theme.window verankert neu).
-- Die Ebene ist die des Fensters plus 1 (kein pauschales Anheben): der Rahmen liegt über dem Grund seines Fensters, nicht über Fremdem.
-- Annahme, im Spiel prüfen: SetClampRectInsets (Außenrand zählt beim Begrenzen an den Bildschirmrand mit); Offsets der Kanten nach außen:
-- links negativ, rechts positiv, oben positiv, unten negativ.
function Skin.smallMetal(frame)
  local names, simple = nil, false
  if allThere(FRAME_SIMPLE) then
    names, simple = FRAME_SIMPLE, true
  elseif allThere(FRAME_NORMAL) then
    names = FRAME_NORMAL
  else
    return nil
  end
  local holder = CreateFrame("Frame", nil, frame)
  holder:SetAllPoints(frame)
  local level = 1
  local okLevel, current = pcall(frame.GetFrameLevel, frame)
  if okLevel and type(current) == "number" then
    level = current
  end
  pcall(holder.SetFrameLevel, holder, level + 1)
  local pad = Skin.FRAME_PAD
  local maxOut = Skin.METAL.edge + pad
  local parts = { holder = holder, simple = simple, atlas = names, pad = pad, outer = maxOut, fitOut = maxOut }
  parts.thickness, parts.corner = Skin.METAL.edge, Skin.METAL.corner
  local function corner(name)
    return (atlasTex(holder, name, "OVERLAY", 4, false))
  end
  parts.tl = corner(names[1])
  parts.tr = corner(names[2])
  parts.bl = corner(names[3])
  parts.br = corner(names[4])
  local function edge(name, horizontal)
    local tex = atlasTex(holder, name, "OVERLAY", 3, false)
    if horizontal then
      pcall(tex.SetHorizTile, tex, true)
    else
      pcall(tex.SetVertTile, tex, true)
    end
    return tex
  end
  parts.top = edge(names[5], true)
  parts.top:SetPoint("TOPLEFT", parts.tl, "TOPRIGHT", 0, 0)
  parts.top:SetPoint("TOPRIGHT", parts.tr, "TOPLEFT", 0, 0)
  parts.bottom = edge(names[6], true)
  parts.bottom:SetPoint("BOTTOMLEFT", parts.bl, "BOTTOMRIGHT", 0, 0)
  parts.bottom:SetPoint("BOTTOMRIGHT", parts.br, "BOTTOMLEFT", 0, 0)
  parts.leftEdge = edge(names[7], false)
  parts.leftEdge:SetPoint("TOPLEFT", parts.tl, "BOTTOMLEFT", 0, 0)
  parts.leftEdge:SetPoint("BOTTOMLEFT", parts.bl, "TOPLEFT", 0, 0)
  parts.rightEdge = edge(names[8], false)
  parts.rightEdge:SetPoint("TOPRIGHT", parts.tr, "BOTTOMRIGHT", 0, 0)
  parts.rightEdge:SetPoint("BOTTOMRIGHT", parts.br, "TOPRIGHT", 0, 0)
  -- feine Goldlinie für sehr kleine Fenster (sitzt dort, wo sonst die Innenkante des Rahmens läge)
  parts.line = {}
  for _, key in ipairs({ "top", "bottom", "left", "right" }) do
    local tex = newTex(holder, "OVERLAY", 2)
    Theme.fill(tex, "goldEdge", 0.85)
    tex:Hide()
    parts.line[key] = tex
  end
  local function lineAt(offset)
    local l = parts.line
    for _, tex in pairs(l) do
      tex:ClearAllPoints()
    end
    l.top:SetPoint("TOPLEFT", frame, "TOPLEFT", -offset, offset)
    l.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", offset, offset)
    l.top:SetHeight(1)
    l.bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", -offset, -offset)
    l.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", offset, -offset)
    l.bottom:SetHeight(1)
    l.left:SetPoint("TOPLEFT", frame, "TOPLEFT", -offset, offset)
    l.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", -offset, -offset)
    l.left:SetWidth(1)
    l.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", offset, offset)
    l.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", offset, -offset)
    l.right:SetWidth(1)
  end
  -- Maße nach der Größe des Fensters setzen (beim Bauen, bei OnSizeChanged, beim Zeigen)
  function parts.fit()
    local okW, w = pcall(frame.GetWidth, frame)
    local okH, h = pcall(frame.GetHeight, frame)
    local cornerSize, edgeSize = Skin.metalDims(okW and w or nil, okH and h or nil)
    local lineOnly = cornerSize == nil
    local key = lineOnly and "line" or (cornerSize .. "x" .. edgeSize)
    if parts.fitKey == key then
      return
    end
    parts.fitKey = key
    parts.lineOnly = lineOnly
    for _, tex in ipairs({ parts.tl, parts.tr, parts.bl, parts.br, parts.top, parts.bottom, parts.leftEdge, parts.rightEdge }) do
      tex:SetShown(not lineOnly)
    end
    for _, tex in pairs(parts.line) do
      tex:SetShown(lineOnly)
    end
    if lineOnly then
      parts.thickness, parts.corner = 1, 0
      parts.fitOut = pad
      lineAt(pad)
    else
      local out = edgeSize + pad
      parts.thickness, parts.corner, parts.fitOut = edgeSize, cornerSize, out - 2
      local function place(tex, point, x, y)
        tex:ClearAllPoints()
        tex:SetSize(cornerSize, cornerSize)
        tex:SetPoint(point, frame, point, x, y)
      end
      place(parts.tl, "TOPLEFT", -out, out)
      place(parts.tr, "TOPRIGHT", out, out)
      place(parts.bl, "BOTTOMLEFT", -out, -out)
      place(parts.br, "BOTTOMRIGHT", out, -out)
      parts.top:SetHeight(edgeSize)
      parts.bottom:SetHeight(edgeSize)
      parts.leftEdge:SetWidth(edgeSize)
      parts.rightEdge:SetWidth(edgeSize)
    end
    if parts.onFit then
      parts.onFit(parts.fitOut, lineOnly)
    end
  end
  parts.fit()
  pcall(frame.HookScript, frame, "OnSizeChanged", function()
    parts.fit()
  end)
  pcall(frame.HookScript, frame, "OnShow", function()
    parts.fit()
  end)
  -- der Außenrand zählt beim Begrenzen der Lage am Bildschirmrand mit (Annahme, siehe oben)
  pcall(frame.SetClampRectInsets, frame, -maxOut, maxOut, maxOut, -maxOut)
  return parts
end

-- Diagnose (0.10.1 nach Prüfung): die Größen der benutzten Rahmen-Atlanten (Buch, schlichter Rahmen, normaler Rahmen der kleinen Fenster), damit sie
-- sich ablesen lassen: die echte Größe kennt nur das Spiel. Liefert die Zeilen (für /goalhub atlas und den Probelauf).
function Skin.sizeLines()
  local L = ns.L
  local groups = {
    { A.cornerTL, A.cornerTR, A.cornerBL, A.cornerBR, A.edgeTop, A.edgeBottom, A.edgeLeft, A.edgeRight },
    FRAME_SIMPLE,
    { A.nCornerTL },
  }
  local seen, entries = {}, {}
  for _, list in ipairs(groups) do
    for _, name in ipairs(list) do
      if not seen[name] then
        seen[name] = true
        if has(name) then
          local w, h = Compat.atlasSize(name)
          entries[#entries + 1] = string.format(L.atlasSizeOne, name, tostring(w or "?"), tostring(h or "?"))
        else
          entries[#entries + 1] = string.format(L.atlasSizeMissing, name)
        end
      end
    end
  end
  return entries
end

function Skin.reportSizes()
  ns.print(ns.L.atlasSizeHead)
  for _, line in ipairs(Skin.sizeLines()) do
    ns.print(line)
  end
end

-- Kleines "?" (16 Punkt): eine Erklärung auf Wunsch, wie der Knopf im Buch (rot-braun mit Goldrand und goldenem Fragezeichen).
-- tipFn liefert den Text (oder eine Liste von Zeilen) für den Tooltip. Der Aufrufer verankert das Teil.
function Skin.help(parent, tipFn, size)
  size = size or 16
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(size, size)
  b.goalhubIsHelp = true
  local edge = newTex(b, "BACKGROUND", -4)
  edge:SetAllPoints(b)
  Theme.fill(edge, "outline")
  local rim = newTex(b, "BACKGROUND", -3)
  rim:SetPoint("TOPLEFT", b, "TOPLEFT", 1, -1)
  rim:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -1, 1)
  Theme.fill(rim, "goldEdge", 0.9)
  local face = newTex(b, "BACKGROUND", -2)
  face:SetPoint("TOPLEFT", b, "TOPLEFT", 2, -2)
  face:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -2, 2)
  Theme.gradient(face, "VERTICAL", "btnBottom", "btnTop")
  local label = Theme.text(b, "btnSmall")
  label:SetJustifyH("CENTER")
  label:SetPoint("CENTER", b, "CENTER", 0, 0)
  label:SetText("?")
  Theme.textColor(label, "btnText")
  b.goalhubLabel, b.goalhubFace = label, face
  -- Tooltip: beim Darüberfahren wie überall; 0.10.1 nach Prüfung auch per Klick (für Spieler ohne Gewohnheit, mit der Maus zu verweilen): ein Klick
  -- heftet den Tooltip an (er bleibt offen, auch wenn die Maus das "?" verlässt), bis man woanders klickt oder das "?" noch einmal anklickt.
  -- Annahme, im Spiel prüfen: das Ereignis GLOBAL_MOUSE_DOWN (Klick irgendwo) gibt es in Forever; fehlt es, bleibt der zweite Klick auf das "?".
  local function showTip()
    local kit = ns.Hub and ns.Hub.kit
    if not (kit and kit.showTip and tipFn) then
      return
    end
    local text = tipFn()
    if type(text) == "string" then
      text = { text }
    end
    if text then
      kit.showTip(b, text)
    end
  end
  local function hideTip()
    local kit = ns.Hub and ns.Hub.kit
    if kit and kit.hideTip then
      kit.hideTip()
    end
  end
  local function paintFace()
    Theme.gradient(face, "VERTICAL", "btnBottom", "btnTop", (b.goalhubHover or b.goalhubPinned) and 1.25 or 1)
  end
  -- 0.11.1: GLOBAL_MOUSE_DOWN hört nur zu, solange der Tooltip angeheftet ist (vorher lauschte jedes "?" dauerhaft auf jeden Mausklick)
  local function listen(on)
    if on then
      pcall(b.RegisterEvent, b, "GLOBAL_MOUSE_DOWN")
    else
      pcall(b.UnregisterEvent, b, "GLOBAL_MOUSE_DOWN")
    end
  end
  local function unpin()
    if b.goalhubPinned then
      b.goalhubPinned = false
      listen(false)
      paintFace()
      if not b.goalhubHover then
        hideTip()
      end
    end
  end
  b:SetScript("OnEnter", function()
    b.goalhubHover = true
    paintFace()
    showTip()
  end)
  b:SetScript("OnLeave", function()
    b.goalhubHover = false
    paintFace()
    if not b.goalhubPinned then
      hideTip()
    end
  end)
  b:SetScript("OnClick", function()
    b.goalhubPinned = not b.goalhubPinned
    listen(b.goalhubPinned)
    paintFace()
    if b.goalhubPinned then
      showTip()
    elseif not b.goalhubHover then
      hideTip()
    end
  end)
  b:SetScript("OnHide", unpin)
  b:SetScript("OnEvent", function()
    if b.goalhubPinned then
      local okOver, over = pcall(b.IsMouseOver, b)
      if not (okOver and over) then
        unpin() -- ein Klick woanders löst den Tooltip
      end
    end
  end)
  b.goalhubUnpin = unpin
  b.goalhubTipFn = tipFn
  return b
end

-- Symbol auf einem kleinen Kopf-Knopf (Theme.button der Art "icon"): "gear" (Zahnrad aus dem Spiel, sonst drei Punkte als Text),
-- "plus" oder "minus" (aus Flächen gezeichnet). Liefert den Knopf. Annahme, im Spiel prüfen: die Datei Interface\Buttons\UI-OptionsButton
-- (Zahnrad) gibt es; fehlt sie, zeigt der Knopf "...".
local GEAR_TEXTURE = "Interface\\Buttons\\UI-OptionsButton"

function Skin.glyph(button, kind)
  button.goalhubGlyph = button.goalhubGlyph or {}
  for _, tex in pairs(button.goalhubGlyph) do
    tex:Hide()
  end
  local label = button.goalhubLabel
  if label then
    label:SetText("")
  end
  local function bar(key, w, h, x, y)
    local tex = button.goalhubGlyph[key]
    if not tex then
      tex = unsnap(newTex(button, "OVERLAY", 3))
      button.goalhubGlyph[key] = tex
    end
    tex:ClearAllPoints()
    tex:SetSize(w, h)
    tex:SetPoint("CENTER", button, "CENTER", x or 0, y or 0)
    Theme.fill(tex, "btnText")
    tex:Show()
  end
  if kind == "minus" then
    bar("h", 10, 2)
  elseif kind == "plus" then
    bar("h", 10, 2)
    bar("v", 2, 10)
  elseif kind == "gear" then
    local tex = button.goalhubGlyph.gear
    if not tex then
      tex = newTex(button, "OVERLAY", 3)
      button.goalhubGlyph.gear = tex
    end
    tex:ClearAllPoints()
    tex:SetSize(16, 16)
    tex:SetPoint("CENTER", button, "CENTER", 0, 0)
    -- 0.10.1 nach Prüfung: auch der Rückgabewert zählt (SetTexture liefert false, wenn die Datei fehlt; Annahme, im Spiel prüfen)
    local okTex, set = pcall(tex.SetTexture, tex, GEAR_TEXTURE)
    if okTex and set ~= false then
      tex:Show()
    else
      tex:Hide()
      if label then
        label:SetText("...")
      end
    end
  end
  button.goalhubGlyphKind = kind
  return button
end

---------------------------------------------------------------------------
-- Symbolknöpfe (0.10.1 Feinschliff)
---------------------------------------------------------------------------

-- Höchstens ein roter Text-Knopf je Zeile (die Hauptaktion); alles Weitere ist ein kleiner quadratischer Symbolknopf (22), im Stil der Kopf-Knöpfe:
-- dezenter dunkelbrauner Grund mit Goldrand, Symbol in Gold. Die Symbole sind selbst gezeichnete Formen aus 1-Punkt-Streifen (keine Schriftzeichen
-- und keine Dateien des Spiels, also ohne Rückfall nötig): Stern (Favorit; gefüllt, wenn gesetzt), Pfeil hoch, Pfeil runter, Kreuz (entfernen,
-- wegwerfen, ausblenden), Stift (umbenennen) und drei Punkte (mehr/ändern). Der Knopf bleibt derselbe Knopf mit demselben Text (der steht im
-- Tooltip); Skin.symbolize(button, kind) schaltet ihn um, Skin.symbolize(button, nil) zurück auf einen Textknopf.
Skin.SYMBOL_REST = 0.55 -- Deckkraft in Ruhe; voll sichtbar mit der Maus über der Zeile oder dem Knopf

local SHAPES = {
  star = {
    ".....X.....",
    ".....X.....",
    "....XXX....",
    "XXXXXXXXXXX",
    ".XXXXXXXXX.",
    "..XXXXXXX..",
    "..XXXXXXX..",
    ".XXXX.XXXX.",
    ".XXX...XXX.",
    ".XX.....XX.",
  },
  up = {
    ".....X.....",
    "....XXX....",
    "...XXXXX...",
    "..XXXXXXX..",
    ".XXXXXXXXX.",
    "....XXX....",
    "....XXX....",
    "....XXX....",
  },
  cross = {
    "XX......XX",
    "XXX....XXX",
    ".XXX..XXX.",
    "..XXXXXX..",
    "...XXXX...",
    "...XXXX...",
    "..XXXXXX..",
    ".XXX..XXX.",
    "XXX....XXX",
    "XX......XX",
  },
  edit = {
    ".......XX.",
    "......XXXX",
    ".....XXXX.",
    "....XXXX..",
    "...XXXX...",
    "..XXXX....",
    ".XXXX.....",
    "XXXX......",
    "XXX.......",
    "XX........",
  },
  -- Mond (0.11.1): "Heute nicht" (Vorschlag nur für heute ausblenden)
  moon = {
    "....XXXX..",
    "..XXXX....",
    ".XXXX.....",
    ".XXX......",
    "XXXX......",
    "XXXX......",
    ".XXX......",
    ".XXXX...XX",
    "..XXXX.XXX",
    "....XXXXX.",
  },
  more = {
    "XXX.XXX.XXX",
    "XXX.XXX.XXX",
    "XXX.XXX.XXX",
  },
}
do
  local down = {}
  for index = #SHAPES.up, 1, -1 do
    down[#down + 1] = SHAPES.up[index]
  end
  SHAPES.down = down
end
Skin.SHAPES = SHAPES

-- Nur der Rand eines Bildes: ein Punkt, der an einen leeren (oder an den Rand) grenzt
local function outlineOf(rows)
  local out = {}
  for r, line in ipairs(rows) do
    local chars = {}
    for c = 1, #line do
      local on = string.sub(line, c, c) == "X"
      if on then
        local function filled(rr, cc)
          local l = rows[rr]
          return l ~= nil and cc >= 1 and cc <= #l and string.sub(l, cc, cc) == "X"
        end
        on = not (filled(r - 1, c) and filled(r + 1, c) and filled(r, c - 1) and filled(r, c + 1))
      end
      chars[c] = on and "X" or "."
    end
    out[r] = table.concat(chars)
  end
  return out
end

-- Baut ein Bild aus waagerechten Streifen (je zusammenhängende Reihe von "X" eine Fläche), mittig im Knopf. Liefert die Flächen.
local function buildShape(button, rows)
  local list = {}
  local height, width = #rows, #rows[1]
  local x0, y0 = -math.floor(width / 2), math.floor(height / 2)
  for r, line in ipairs(rows) do
    local c = 1
    while c <= #line do
      if string.sub(line, c, c) == "X" then
        local from = c
        while c < #line and string.sub(line, c + 1, c + 1) == "X" do
          c = c + 1
        end
        local tex = unsnap(newTex(button, "OVERLAY", 3))
        tex:SetSize(c - from + 1, 1)
        tex:SetPoint("TOPLEFT", button, "CENTER", x0 + from - 1, y0 - (r - 1))
        Theme.fill(tex, "symGlyph")
        tex:Hide()
        list[#list + 1] = tex
      end
      c = c + 1
    end
  end
  return list
end

-- Zeichnet das Symbol nach dem Zustand (Theme.paintSymbolButton ruft es): nur die Flächen der gewählten Art sind zu sehen
function Skin.paintSymbol(button, enabled, selected)
  local kind = button.goalhubSymbolKind
  local sym = button.goalhubSym
  if not (kind and sym) then
    return
  end
  local shown = kind
  if kind == "star" and not selected then
    shown = "starLine"
  end
  local role = enabled and "symGlyph" or "symOffGlyph"
  -- 0.10.1 nach Prüfung: die Rolle wird je Form gemerkt und beim Zeigen immer angewendet (vorher galt eine Rolle für alle Formen: eine Form, die
  -- ausgeschaltet gebaut und später gezeigt wurde, behielt die falsche Farbe)
  sym.roles = sym.roles or {}
  for key, list in pairs(sym.shapes) do
    local visible = key == shown
    for _, tex in ipairs(list) do
      tex:SetShown(visible)
      if visible and sym.roles[key] ~= role then
        Theme.fill(tex, role)
      end
    end
    if visible then
      sym.roles[key] = role
    else
      sym.roles[key] = nil -- versteckt: beim nächsten Zeigen neu färben
    end
  end
  sym.role = role
  button.goalhubShownShape = shown
end

-- Macht aus einem Knopf (Theme.button der Art "small") einen Symbolknopf der Art kind ("star", "up", "down", "cross", "edit", "moon", "more") oder, mit
-- kind nil, wieder einen Textknopf. Liefert den Knopf.
function Skin.symbolize(button, kind)
  if not kind then
    if button.goalhubSymbolKind then
      button.goalhubSymbolKind = nil
      button.goalhubHot = nil
      button.goalhubShownShape = nil
      if button.goalhubSym then
        for _, list in pairs(button.goalhubSym.shapes) do
          for _, tex in ipairs(list) do
            tex:Hide()
          end
        end
      end
      if button.goalhubRepaint then
        button:goalhubRepaint()
      end
    end
    return button
  end
  if not SHAPES[kind] then
    return button
  end
  local sym = button.goalhubSym
  if not sym then
    sym = { shapes = {} }
    button.goalhubSym = sym
  end
  if kind == "star" then
    sym.shapes.starLine = sym.shapes.starLine or buildShape(button, outlineOf(SHAPES.star))
  end
  sym.shapes[kind] = sym.shapes[kind] or buildShape(button, SHAPES[kind])
  button.goalhubSymbolKind = kind
  button:SetSize(Skin.METRIC.symbol, Skin.METRIC.symbol)
  if button.goalhubRepaint then
    button:goalhubRepaint()
  end
  return button
end

-- Das Buch: zwei Seiten und Kopf aus den Atlanten, Falz, Lesezeichen-Band, Metallrahmen, Porträt, Titel und Schließen-Knopf.
-- Liefert { title, close, portrait, metal, head, left, right, ribbon }. Die Maße stehen in Skin.GEO.
function Skin.book(frame, geo, onClose)
  geo = geo or Skin.GEO
  frame:SetSize(geo.W, geo.H)
  local parts = {}
  local function art(name, sub)
    return atlasTex(frame, name, "BACKGROUND", sub or -8, false)
  end
  parts.right = art(A.right)
  parts.right:SetPoint("TOPLEFT", frame, "TOPLEFT", geo.FOLD, -geo.HEAD)
  parts.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
  parts.left = art(A.left)
  parts.left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -geo.HEAD)
  parts.left:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", geo.FOLD, 0)
  parts.head = art(A.head, -7)
  parts.head:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
  parts.head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
  parts.head:SetHeight(geo.HEAD)
  -- Falz: ein weicher Schatten links und rechts der Mitte
  parts.shadeLeft = newTex(frame, "BACKGROUND", -6)
  parts.shadeLeft:SetPoint("TOPRIGHT", frame, "TOPLEFT", geo.FOLD, -geo.HEAD)
  parts.shadeLeft:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", geo.FOLD, 0)
  parts.shadeLeft:SetWidth(14)
  Theme.ramp(parts.shadeLeft, "HORIZONTAL", "sheenTop", 0, 1)
  parts.shadeRight = newTex(frame, "BACKGROUND", -6)
  parts.shadeRight:SetPoint("TOPLEFT", frame, "TOPLEFT", geo.FOLD, -geo.HEAD)
  parts.shadeRight:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", geo.FOLD, 0)
  parts.shadeRight:SetWidth(14)
  Theme.ramp(parts.shadeRight, "HORIZONTAL", "sheenTop", 1, 0)
  -- Lesezeichen-Band: hängt vom Kopf in den Falz
  if has(A.ribbon) then
    parts.ribbon = atlasTex(frame, A.ribbon, "BACKGROUND", -5, true)
    parts.ribbon:SetPoint("TOP", frame, "TOPLEFT", geo.FOLD, -geo.HEAD + 6)
  end
  parts.portrait = Skin.portrait(frame)
  parts.metal = Skin.metal(frame)
  -- Titel "GoalHub" (0.10.1): klein und mittig im oberen Metallrahmen, wie "Spellbook" im Vorbild; in einem eigenen Frame über dem Rahmen,
  -- damit die Kante ihn nicht überdeckt. Annahme, im Spiel prüfen: die obere Kante des Rahmens ist etwa 16 Punkt hoch.
  parts.titleHost = CreateFrame("Frame", nil, frame)
  parts.titleHost:SetSize(160, 14)
  parts.titleHost:SetPoint("TOP", frame, "TOP", 0, -3)
  Skin.raise(parts.titleHost, frame)
  parts.title = Theme.text(parts.titleHost, "headNote")
  parts.title:SetJustifyH("CENTER")
  parts.title:SetPoint("CENTER", parts.titleHost, "CENTER", 0, 0)
  parts.close = Skin.close(frame, function()
    if onClose then
      onClose()
    else
      frame:Hide()
    end
  end, 26)
  parts.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -12)
  Skin.raise(parts.close, frame)
  Skin.fadeIn(frame)
  return parts
end

-- Schließen-Knopf im Stil des Spiels (roter Knopf mit Kreuz); fehlt der Atlas, bleibt der flache Knopf von Theme. Liefert den Knopf.
function Skin.close(parent, onClick, size)
  size = size or 26
  local button = Theme.button(parent, size, size, onClick, "icon")
  button:SetText(Theme.CLOSE)
  Skin.skinClose(button)
  return button
end

-- Gibt einem vorhandenen kleinen Knopf (Theme.button der Art "icon") das Aussehen des roten Schließen-Knopfes des Spiels (0.10.1: auch für
-- Knöpfe, die ein Fenster selbst baut). Fehlt der Atlas, bleibt der Knopf, wie er ist.
function Skin.skinClose(button)
  if has(A.exit) then
    if button.goalhubFace then
      button.goalhubFace:Hide()
    end
    if button.goalhubEdge then
      button.goalhubEdge:Hide()
    end
    for _, part in ipairs({ button.goalhubHi, button.goalhubLo }) do
      part:Hide()
    end
    for _, part in pairs(button.goalhubRim or {}) do
      part:Hide()
    end
    button.goalhubLabel:SetAlpha(0) -- das Kreuz ist in der Grafik
    local normal = atlasTex(button, A.exit, "ARTWORK", 1, false)
    normal:SetAllPoints(button)
    local pressed
    if has(A.exitPressed) then
      pressed = atlasTex(button, A.exitPressed, "ARTWORK", 2, false)
      pressed:SetAllPoints(button)
      pressed:Hide()
    end
    local light
    if has(A.exitHighlight) then
      light = atlasTex(button, A.exitHighlight, "HIGHLIGHT", 0, false)
      light:SetAllPoints(button)
      pcall(light.SetBlendMode, light, "ADD")
      light:Hide()
    end
    button:HookScript("OnMouseDown", function()
      if pressed then
        normal:Hide()
        pressed:Show()
      end
    end)
    button:HookScript("OnMouseUp", function()
      if pressed then
        pressed:Hide()
        normal:Show()
      end
    end)
    button:HookScript("OnEnter", function()
      if light then
        light:Show()
      end
    end)
    button:HookScript("OnLeave", function()
      if light then
        light:Hide()
      end
      if pressed then
        pressed:Hide()
        normal:Show()
      end
    end)
    button.goalhubSkinned = true
  end
  return button
end

-- Das Porträt des Spielers im Ring. Liefert { tex, ring, update }. update() setzt das Porträt neu (SetPortraitTexture), nie im Kampf nötig.
-- Annahme, im Spiel prüfen: SetPortraitTexture(tex, "player"), die Maske (CreateMaskTexture, AddMaskTexture) und Größe und Lage des Rings.
function Skin.portrait(frame)
  local parts = {}
  local size = 60
  parts.tex = newTex(frame, "BACKGROUND", -4)
  parts.tex:SetSize(size, size)
  parts.tex:SetPoint("TOPLEFT", frame, "TOPLEFT", -5, 7)
  local okMask, mask = pcall(frame.CreateMaskTexture, frame)
  if okMask and type(mask) == "table" then
    pcall(mask.SetTexture, mask, PORTRAIT_MASK)
    pcall(mask.SetAllPoints, mask, parts.tex)
    pcall(parts.tex.AddMaskTexture, parts.tex, mask)
    parts.mask = mask
  end
  -- Ring in einem eigenen Frame über dem Metallrahmen
  local ringFrame = CreateFrame("Frame", nil, frame)
  ringFrame:SetAllPoints(frame)
  local level = 1
  local okLevel, current = pcall(frame.GetFrameLevel, frame)
  if okLevel and type(current) == "number" then
    level = current
  end
  pcall(ringFrame.SetFrameLevel, ringFrame, level + 45)
  local ring, set = atlasTex(ringFrame, A.portrait, "OVERLAY", 6, false)
  ring:SetSize(size + 8, size + 8)
  ring:SetPoint("CENTER", parts.tex, "CENTER", 0, 0)
  if not set then
    ring:Hide()
  end
  parts.ring = ring
  parts.ringFrame = ringFrame
  parts.update = function()
    if type(_G.SetPortraitTexture) == "function" then
      pcall(_G.SetPortraitTexture, parts.tex, "player")
    end
  end
  parts.update()
  return parts
end

-- Ein Reiter-Symbol: quadratischer Rahmen mit Spielsymbol, darunter (vom Aufrufer) der Name; der aktive Reiter leuchtet.
-- button ist ein Theme.button der Art "booktab". Liefert die Teile; Theme.paintButton ruft button.goalhubTabPaint(button, active, hover).
function Skin.tab(button, iconPath)
  local box = 40
  local icon = newTex(button, "ARTWORK", 0)
  icon:SetSize(box - 6, box - 6)
  icon:SetPoint("TOP", button, "TOP", 0, -5)
  pcall(icon.SetTexCoord, icon, 0.08, 0.92, 0.08, 0.92)
  if iconPath then
    pcall(icon.SetTexture, icon, iconPath)
  end
  local frameTex, framed = atlasTex(button, A.iconFrame, "OVERLAY", 1, false)
  frameTex:SetSize(box + 6, box + 6)
  frameTex:SetPoint("CENTER", icon, "CENTER", 0, 0)
  local rim
  if not framed then
    frameTex:Hide()
    rim = Theme.ring(button, icon, "OVERLAY", 1, "border")
  end
  -- Leuchten des aktiven Reiters
  local glow, glowSet = atlasTex(button, A.iconFrameHover, "OVERLAY", 2, false)
  glow:SetSize(box + 10, box + 10)
  glow:SetPoint("CENTER", icon, "CENTER", 0, 0)
  pcall(glow.SetBlendMode, glow, "ADD")
  local accent
  if not glowSet then
    glow:Hide()
    accent = Theme.ring(button, icon, "OVERLAY", 2, "glow", 2)
  end
  local fade = Skin.fader(glow, 0.15)
  local parts = { icon = icon, frame = frameTex, glow = glow }
  button.goalhubIcon = icon
  button.goalhubTabPaint = function(self, active, hover)
    if glowSet then
      if active then
        fade(true)
      else
        fade(false)
      end
    elseif accent then
      for _, e in pairs(accent) do
        e:SetShown(active == true)
      end
    end
    if rim then
      for _, e in pairs(rim) do
        e:SetShown(true)
      end
    end
    icon:SetAlpha((active or hover) and 1 or 0.8)
    pcall(icon.SetDesaturated, icon, not (active or hover))
  end
  return parts
end

---------------------------------------------------------------------------
-- Symbolrahmen, Zeilen-Unterlage
---------------------------------------------------------------------------

-- Rahmen um ein Symbol (Atlas "spellbook-item-iconframe"). Liefert die Textur des Rahmens (OVERLAY) oder nil, wenn der Atlas fehlt;
-- icon.goalhubFrameHover ist das Aufleuchten beim Darüberfahren (Atlas "...-hover", ADD), wenn es das gibt.
function Skin.iconFrame(parent, icon, pad)
  if not has(A.iconFrame) then
    return nil
  end
  pad = pad or 3
  local frameTex = atlasTex(parent, A.iconFrame, "OVERLAY", 2, false)
  frameTex:SetPoint("TOPLEFT", icon, "TOPLEFT", -pad, pad)
  frameTex:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", pad, -pad)
  if has(A.iconFrameHover) then
    local hoverTex = atlasTex(parent, A.iconFrameHover, "OVERLAY", 3, false)
    hoverTex:SetPoint("TOPLEFT", icon, "TOPLEFT", -pad - 1, pad + 1)
    hoverTex:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", pad + 1, -pad - 1)
    pcall(hoverTex.SetBlendMode, hoverTex, "ADD")
    hoverTex:Hide()
    icon.goalhubFrameHover = hoverTex
    icon.goalhubFrameFade = Skin.fader(hoverTex, 0.15)
  end
  return frameTex
end

-- Kleiner grüner Pfeil nach oben (an einem Platz: "hier gibt es etwas Besseres"). Liefert die Textur, Größe size, noch ohne Anker.
function Skin.arrow(parent, size)
  local tex, set = atlasTex(parent, A.upgradeArrow, "OVERLAY", 6, false)
  if not set then
    pcall(tex.SetTexture, tex, ARROW_TEXTURE)
  end
  tex:SetSize(size or 14, size or 14)
  return tex
end

-- Pulsieren: eine Fläche blendet immer wieder zwischen blass und voll (Alpha-Animation, hin und zurück). Liefert eine Funktion pulse(an/aus);
-- ohne "Effekte" bleibt sie ruhig voll sichtbar.
function Skin.pulse(region)
  local group
  return function(on)
    if on and Skin.effectsOn() then
      if group == nil then
        group = false
        local made = newGroup(region)
        local anim = made and newAnim(made, "Alpha")
        if made and anim then
          pcall(anim.SetFromAlpha, anim, 1)
          pcall(anim.SetToAlpha, anim, 0.3)
          pcall(anim.SetDuration, anim, 0.9)
          pcall(anim.SetOrder, anim, 1)
          pcall(anim.SetSmoothing, anim, "IN_OUT")
          pcall(made.SetLooping, made, "BOUNCE")
          group = made
        end
      end
      if group then
        pcall(group.Play, group)
      end
    else
      if group then
        pcall(group.Stop, group)
      end
      pcall(region.SetAlpha, region, 1)
    end
  end
end

-- Unterlage hinter einer Zeile (Atlas "spellbook-item-backplate"); liefert die Textur oder nil
function Skin.rowPlate(row)
  if not has(A.rowPlate) then
    return nil
  end
  local plate = atlasTex(row, A.rowPlate, "BACKGROUND", -6, false)
  plate:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -1)
  plate:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 1)
  plate:SetAlpha(0.9)
  plate:Hide()
  return plate
end

---------------------------------------------------------------------------
-- Abschnittsbalken
---------------------------------------------------------------------------

local TONES = { green = "toneGreen", ochre = "toneOchre", blue = "toneBlue", red = "toneRed", dark = "toneDark" }
Skin.TONES = TONES

-- Farbiger Balken wie im Zauberbuch (Grün: "Jetzt möglich", Ocker: "Es fehlt etwas", Blau: "Bald/Langfristig", Rot: "Noch nicht") mit Text links
-- und einer Zahl rechts. Liefert ein Feld mit holder:Set(text, count, tone), :SetShown(an), .label, .countText. Der Aufrufer verankert ihn.
function Skin.section(parent, text, count, tone)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetHeight(20)
  local plate, plated = atlasTex(holder, A.backplate, "BACKGROUND", -5, false)
  plate:SetAllPoints(holder)
  if not plated then
    plate:Hide()
  end
  holder.body = newTex(holder, "BACKGROUND", -4)
  holder.body:SetAllPoints(holder)
  holder.shade = newTex(holder, "BACKGROUND", -3)
  holder.shade:SetPoint("TOPLEFT", holder, "TOPLEFT", 90, 0)
  holder.shade:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
  Theme.ramp(holder.shade, "HORIZONTAL", "outline", 0, 0.28)
  holder.top = newTex(holder, "BORDER", 1)
  holder.top:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
  holder.top:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, 0)
  holder.top:SetHeight(1)
  Theme.fill(holder.top, "mist", 0.30)
  holder.bottom = newTex(holder, "BORDER", 1)
  holder.bottom:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, 0)
  holder.bottom:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
  holder.bottom:SetHeight(1)
  Theme.fill(holder.bottom, "outline", 0.45)
  holder.notch = newTex(holder, "BORDER", 2)
  holder.notch:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
  holder.notch:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, 0)
  holder.notch:SetWidth(3)
  Theme.fill(holder.notch, "outline", 0.35)
  holder.label = Theme.text(holder, "band")
  holder.label:SetPoint("LEFT", holder, "LEFT", 10, 0)
  pcall(holder.label.SetWordWrap, holder.label, false)
  pcall(holder.label.SetMaxLines, holder.label, 1)
  holder.countText = Theme.text(holder, "bandCount")
  holder.countText:SetJustifyH("RIGHT")
  holder.countText:SetPoint("RIGHT", holder, "RIGHT", -8, 0)
  -- 0.11.1: die Beschriftung endet am Zähler (bzw. am "?"), nicht an einem festen Wert: ihr rechter Rand hängt am linken Rand des Zählers,
  -- der seinerseits links vom "?" steht
  holder.label:SetPoint("RIGHT", holder.countText, "LEFT", -6, 0)
  -- Zeichen für einklappbare Abschnitte (0.8.2): ein kleines Dreieck links (zu: nach rechts, offen: nach unten), aus vier Flächen selbst
  -- gezeichnet (keine Schriftzeichen, die in FRIZQT fehlen könnten, und kein Atlas). holder:SetFold(nil | "open" | "closed")
  holder.caret = {}
  for index = 1, 4 do
    local tex = newTex(holder, "OVERLAY", 2)
    Theme.fill(tex, "bandText", 0.95)
    tex:Hide()
    holder.caret[index] = tex
  end
  holder.SetFold = function(self, state)
    self.fold = state
    local shown = state == "open" or state == "closed"
    for index, tex in ipairs(self.caret) do
      tex:SetShown(shown)
      if shown then
        tex:ClearAllPoints()
        local size = 10 - (index - 1) * 3 -- 10, 7, 4, 1: eine Spitze aus vier Stufen
        if state == "open" then
          tex:SetSize(size, 2) -- Spitze nach unten: Zeilen von oben nach unten schmaler
          tex:SetPoint("TOP", self, "LEFT", 11, 4 - (index - 1) * 2)
        else
          tex:SetSize(2, size) -- Spitze nach rechts: Spalten von links nach rechts niedriger
          tex:SetPoint("LEFT", self, "LEFT", 7 + (index - 1) * 2, 0)
        end
      end
    end
    self.label:ClearAllPoints()
    self.label:SetPoint("LEFT", self, "LEFT", shown and 22 or 10, 0)
    self.label:SetPoint("RIGHT", self.countText, "LEFT", -6, 0)
  end
  -- 0.10.1: Erklärung auf Wunsch statt als Dauertext: ein kleines "?" rechts im Balken, der Text steht im Tooltip. tipFn nil: kein "?"
  holder.SetHelp = function(self, tipFn)
    self.helpFn = tipFn
    if tipFn and not self.help then
      self.help = Skin.help(self, function()
        return self.helpFn and self.helpFn() or nil
      end, 14)
      self.help:SetPoint("RIGHT", self, "RIGHT", -5, 0)
    end
    if self.help then
      self.help:SetShown(tipFn ~= nil)
    end
    self.countText:ClearAllPoints()
    self.countText:SetPoint("RIGHT", self, "RIGHT", tipFn and -26 or -8, 0)
  end
  holder.Set = function(self, newText, newCount, newTone)
    local role = TONES[newTone or "green"] or TONES.green
    Theme.gradient(self.body, "HORIZONTAL", role, role, 1, 0.95)
    self.label:SetText(newText or "")
    self.countText:SetText(newCount or "")
  end
  holder:Set(text, count, tone)
  return holder
end

---------------------------------------------------------------------------
-- Bildlaufleiste, Suchfeld
---------------------------------------------------------------------------

-- Bildlaufleiste im Stil des Spiels auf einem Schieberegler (Spur oben, Mitte, unten; Griff mit Kappen). Liefert true, wenn alle Teile
-- da sind; sonst bleibt es bei der flachen Fläche von Theme.slider.
function Skin.scrollbar(slider, thumbWidth, thumbHeight)
  local names = { A.scrollTrackTop, A.scrollTrackMiddle, A.scrollTrackBottom, A.scrollThumbTop, A.scrollThumbMiddle, A.scrollThumbBottom }
  for _, name in ipairs(names) do
    if not has(name) then
      return false
    end
  end
  local top = atlasTex(slider, A.scrollTrackTop, "BACKGROUND", 0, true)
  top:SetPoint("TOP", slider, "TOP", 0, 0)
  local bottom = atlasTex(slider, A.scrollTrackBottom, "BACKGROUND", 0, true)
  bottom:SetPoint("BOTTOM", slider, "BOTTOM", 0, 0)
  local middle = atlasTex(slider, A.scrollTrackMiddle, "BACKGROUND", 0, false)
  middle:SetPoint("TOPLEFT", top, "BOTTOMLEFT", 0, 0)
  middle:SetPoint("BOTTOMRIGHT", bottom, "TOPRIGHT", 0, 0)
  pcall(middle.SetVertTile, middle, true)
  local thumb = atlasTex(slider, A.scrollThumbMiddle, "OVERLAY", 0, false)
  thumb:SetSize(thumbWidth or 8, thumbHeight or 24)
  local capTop = atlasTex(slider, A.scrollThumbTop, "OVERLAY", 1, true)
  capTop:SetPoint("BOTTOM", thumb, "TOP", 0, 0)
  local capBottom = atlasTex(slider, A.scrollThumbBottom, "OVERLAY", 1, true)
  capBottom:SetPoint("TOP", thumb, "BOTTOM", 0, 0)
  Compat.callMethod(slider, "SetThumbTexture", thumb)
  return true
end

-- Suchfeld im Stil des Spiels: Rand aus Atlanten (links, Mitte, rechts) und eine Lupe. Liefert true, wenn alle Teile da sind. Der Aufrufer
-- rückt Text und Hinweis um Skin.SEARCH_INSET nach rechts, weil die Lupe links im Feld steht.
Skin.SEARCH_INSET = 20

function Skin.search(edit)
  for _, name in ipairs({ A.searchLeft, A.searchRight, A.searchMiddle, A.searchGlass }) do
    if not has(name) then
      return false
    end
  end
  if edit.goalhubEdges then
    for _, side in pairs(edit.goalhubEdges) do
      side:Hide()
    end
  end
  if edit.goalhubBg then
    edit.goalhubBg:Hide()
  end
  local left = atlasTex(edit, A.searchLeft, "BACKGROUND", 0, false)
  local lw = Compat.atlasSize(A.searchLeft)
  left:SetPoint("TOPLEFT", edit, "TOPLEFT", 0, 0)
  left:SetPoint("BOTTOMLEFT", edit, "BOTTOMLEFT", 0, 0)
  left:SetWidth(lw or 8)
  local right = atlasTex(edit, A.searchRight, "BACKGROUND", 0, false)
  local rw = Compat.atlasSize(A.searchRight)
  right:SetPoint("TOPRIGHT", edit, "TOPRIGHT", 0, 0)
  right:SetPoint("BOTTOMRIGHT", edit, "BOTTOMRIGHT", 0, 0)
  right:SetWidth(rw or 8)
  local middle = atlasTex(edit, A.searchMiddle, "BACKGROUND", 0, false)
  middle:SetPoint("TOPLEFT", left, "TOPRIGHT", 0, 0)
  middle:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT", 0, 0)
  pcall(middle.SetHorizTile, middle, true)
  local glass = atlasTex(edit, A.searchGlass, "OVERLAY", 0, false)
  glass:SetSize(12, 12)
  glass:SetPoint("LEFT", edit, "LEFT", 6, 0)
  Compat.callMethod(edit, "SetTextInsets", Skin.SEARCH_INSET, 6, 0, 0)
  edit.goalhubSkinned = true
  return true
end

---------------------------------------------------------------------------
-- Glanz auf Balken
---------------------------------------------------------------------------

-- Glanz, der alle paar Sekunden einmal über die Füllung eines Balkens läuft, und ein zartes goldenes Leuchten, wenn der Balken voll ist.
-- Wird von Theme.bar nach jedem SetProgress gerufen. Nur im Zauberbuch und nur mit "Effekte". Alles über Animationsgruppen, nie über OnUpdate.
-- 0.8.1: Der Glanz ist ein schmaler Rahmen mit zwei weichen Verläufen (hell in der Mitte, zu beiden Seiten durchsichtig), höchstens 25 %
-- sichtbar, und er ist nur zu sehen, solange seine Animation läuft: Ruhezustand = versteckt und Deckkraft 0; OnPlay zeigt ihn, OnStop und
-- OnFinished verstecken ihn wieder. Während des Wischens hält eine Alpha-Animation die Deckkraft auf dem Höchstwert, danach folgt eine
-- Pause ohne sichtbaren Glanz. Funktionieren Animationen nicht, bleibt er unsichtbar: lieber kein Glanz als ein Block.
-- Annahme, im Spiel prüfen: CreateAnimation("Translation") mit SetOffset und Frame:SetScript("OnPlay"/"OnStop"/"OnFinished") auf Animationsgruppen.
local SHINE_W, SHINE_ALPHA = 20, 0.22

local function shineHide(fx)
  pcall(fx.shine.SetAlpha, fx.shine, 0)
  fx.shine:Hide()
end

function Skin.barEffects(bar, progress, done, fillWidth)
  local on = Skin.effectsOn()
  local fx = bar.goalhubFx
  if not on then
    if fx then
      fx.clip:Hide()
      fx.glow:Hide()
      if fx.group then
        pcall(fx.group.Stop, fx.group)
      end
      shineHide(fx)
      fx.playing = false -- damit der Glanz nach erneutem Einschalten wieder startet
    end
    return
  end
  if not fx then
    fx = {}
    bar.goalhubFx = fx
    fx.clip = CreateFrame("Frame", nil, bar)
    pcall(fx.clip.SetClipsChildren, fx.clip, true)
    fx.clip:SetAllPoints(bar.fill) -- volle Breite der Füllung, sonst schneidet SetClipsChildren den Glanz ganz weg
    -- Der Glanz: ein Rahmen (damit eine Animationsgruppe beide Hälften zugleich bewegt) mit zwei Verläufen, mittig am hellsten
    fx.shine = CreateFrame("Frame", nil, fx.clip)
    fx.shine:SetSize(SHINE_W, 20)
    fx.shine:SetPoint("LEFT", fx.clip, "LEFT", -SHINE_W, 0)
    local left = newTex(fx.shine, "OVERLAY", 2)
    left:SetPoint("TOPLEFT", fx.shine, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMRIGHT", fx.shine, "BOTTOM", 0, 0)
    Theme.ramp(left, "HORIZONTAL", "mist", 0, 1)
    pcall(left.SetBlendMode, left, "ADD")
    local right = newTex(fx.shine, "OVERLAY", 2)
    right:SetPoint("TOPLEFT", fx.shine, "TOP", 0, 0)
    right:SetPoint("BOTTOMRIGHT", fx.shine, "BOTTOMRIGHT", 0, 0)
    Theme.ramp(right, "HORIZONTAL", "mist", 1, 0)
    pcall(right.SetBlendMode, right, "ADD")
    shineHide(fx)
    fx.glow = newTex(bar, "OVERLAY", 1)
    fx.glow:SetAllPoints(bar.fill)
    Theme.fill(fx.glow, "glow", 0.18)
    pcall(fx.glow.SetBlendMode, fx.glow, "ADD")
    fx.glow:Hide()
    local group = newGroup(fx.shine)
    local sweep = group and newAnim(group, "Translation")
    local hold = group and newAnim(group, "Alpha")
    local pause = group and newAnim(group, "Alpha")
    if group and sweep and hold and pause then
      pcall(sweep.SetOffset, sweep, 100, 0)
      pcall(sweep.SetDuration, sweep, 0.9)
      pcall(sweep.SetOrder, sweep, 1)
      pcall(hold.SetFromAlpha, hold, SHINE_ALPHA)
      pcall(hold.SetToAlpha, hold, SHINE_ALPHA)
      pcall(hold.SetDuration, hold, 0.9)
      pcall(hold.SetOrder, hold, 1)
      pcall(pause.SetFromAlpha, pause, 0)
      pcall(pause.SetToAlpha, pause, 0)
      pcall(pause.SetDuration, pause, 3.6)
      pcall(pause.SetOrder, pause, 2)
      pcall(group.SetLooping, group, "REPEAT")
      pcall(group.SetScript, group, "OnPlay", function()
        fx.shine:Show()
      end)
      -- 0.8.2: stoppt die Gruppe ohne barEffects (zum Beispiel beim Verstecken des Fensters), gilt der Glanz als nicht laufend; der nächste
      -- Aufruf startet ihn dann wieder (sonst blieb er nach einem Stopp von außen für immer aus)
      -- Annahme, im Spiel prüfen: OnStop feuert auch beim Verstecken des Fensters
      pcall(group.SetScript, group, "OnStop", function()
        fx.playing = false
        shineHide(fx)
      end)
      pcall(group.SetScript, group, "OnFinished", function()
        fx.playing = false
        shineHide(fx)
      end)
      fx.group, fx.sweep = group, sweep
    end
  end
  local shown = progress > 0.04 and fillWidth > 24
  fx.clip:SetShown(shown)
  fx.glow:SetShown(done == true)
  if fx.group then
    if shown then
      -- der Glanz läuft über die ganze Füllung: Weg = Breite der Füllung plus Breite des Glanzes
      pcall(fx.sweep.SetOffset, fx.sweep, fillWidth + SHINE_W, 0)
      if not fx.playing then
        fx.playing = true
        pcall(fx.group.Play, fx.group)
      end
    else
      fx.playing = false
      pcall(fx.group.Stop, fx.group)
      shineHide(fx)
    end
  else
    shineHide(fx) -- ohne Animation kein Glanz
  end
end

---------------------------------------------------------------------------
-- Leiste und Meldung
---------------------------------------------------------------------------

-- Pergament-Grund der Leiste "Meine Ziele" (Atlas "QuestLog-main-background"); liefert die Textur oder nil. Theme.setWindowAlpha stellt ihre Deckkraft nach.
function Skin.panelArt(frame, alpha)
  if not has(A.questBg) then
    return nil
  end
  local art = atlasTex(frame, A.questBg, "BACKGROUND", -2, false)
  art:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
  art:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
  art:SetAlpha(alpha or 0.9)
  return art
end

-- Meldung "Ziel erreicht": Erfolgs-Hintergrund, Rahmen für das Symbol, Glanz-Wischer und kurzes Funkeln (2 bis 3 Sterne).
-- Liefert { play = Funktion, hasBackground = bool } oder nil, wenn der Hintergrund fehlt (dann bleibt es beim Fenster von Theme).
-- Alles über Animationsgruppen; ohne "Effekte" bleiben nur der Hintergrund und der Rahmen.
function Skin.toast(frame, badge)
  if not has(A.toastBg) then
    return nil
  end
  local art = { sparks = {} }
  art.bg = atlasTex(frame, A.toastBg, "BACKGROUND", -2, false)
  art.bg:SetAllPoints(frame)
  if badge and has(A.toastIconFrame) then
    art.iconFrame = atlasTex(frame, A.toastIconFrame, "OVERLAY", 3, false)
    art.iconFrame:SetPoint("TOPLEFT", badge, "TOPLEFT", -4, 4)
    art.iconFrame:SetPoint("BOTTOMRIGHT", badge, "BOTTOMRIGHT", 4, -4)
  end
  art.clip = CreateFrame("Frame", nil, frame)
  art.clip:SetAllPoints(frame)
  pcall(art.clip.SetClipsChildren, art.clip, true)
  local shineName = has(A.toastShine) and A.toastShine or nil
  art.shine = newTex(art.clip, "OVERLAY", 4)
  art.shine:SetSize(60, 90)
  art.shine:SetPoint("LEFT", art.clip, "LEFT", -60, 0)
  if shineName then
    Compat.setAtlas(art.shine, shineName, false)
  else
    Theme.ramp(art.shine, "HORIZONTAL", "mist", 0, 0.45)
  end
  pcall(art.shine.SetBlendMode, art.shine, "ADD")
  art.glow = newTex(frame, "OVERLAY", 2)
  art.glow:SetPoint("TOPLEFT", frame, "TOPLEFT", -10, 10)
  art.glow:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 10, -10)
  if not Compat.setAtlas(art.glow, A.toastGlow, false) then
    art.glow:Hide()
  else
    pcall(art.glow.SetBlendMode, art.glow, "ADD")
    art.glow:SetAlpha(0.7)
  end
  -- Funkeln: kleine Sterne an festen Stellen, jeder blendet kurz auf und aus (zeitversetzt)
  local places = { { 40, -14 }, { 150, -40 }, { 300, -16 } }
  for index, place in ipairs(places) do
    local spark = newTex(frame, "OVERLAY", 5)
    spark:SetSize(14, 14)
    spark:SetPoint("CENTER", frame, "TOPLEFT", place[1], place[2])
    if not (shineName and Compat.setAtlas(spark, shineName, false)) then
      pcall(spark.SetTexture, spark, SPARK_TEXTURE)
    end
    pcall(spark.SetBlendMode, spark, "ADD")
    spark:SetAlpha(0)
    local group = newGroup(spark)
    local up = group and newAnim(group, "Alpha")
    local down = group and newAnim(group, "Alpha")
    if group and up and down then
      pcall(up.SetFromAlpha, up, 0)
      pcall(up.SetToAlpha, up, 1)
      pcall(up.SetDuration, up, 0.25)
      pcall(up.SetOrder, up, 1)
      pcall(up.SetStartDelay, up, 0.15 * index)
      pcall(down.SetFromAlpha, down, 1)
      pcall(down.SetToAlpha, down, 0)
      pcall(down.SetDuration, down, 0.45)
      pcall(down.SetOrder, down, 2)
    else
      group = nil
    end
    art.sparks[index] = { tex = spark, group = group }
  end
  local sweepGroup = newGroup(art.shine)
  local sweep = sweepGroup and newAnim(sweepGroup, "Translation")
  if sweepGroup and sweep then
    pcall(sweep.SetOffset, sweep, 460, 0)
    pcall(sweep.SetDuration, sweep, 0.8)
    pcall(sweep.SetOrder, sweep, 1)
    pcall(sweep.SetStartDelay, sweep, 0.2)
  else
    sweepGroup = nil
  end
  art.play = function()
    local on = Skin.effectsOn()
    art.shine:SetShown(on)
    art.glow:SetShown(on and Compat.atlasExists(A.toastGlow))
    for _, spark in ipairs(art.sparks) do
      pcall(spark.tex.SetAlpha, spark.tex, 0)
      if spark.group then
        pcall(spark.group.Stop, spark.group)
        if on then
          pcall(spark.group.Play, spark.group)
        end
      end
    end
    if sweepGroup then
      pcall(sweepGroup.Stop, sweepGroup)
      if on then
        pcall(sweepGroup.Play, sweepGroup)
      end
    end
  end
  art.hasBackground = true
  return art
end
