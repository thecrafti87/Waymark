local ADDON, ns = ...

-- Auf der Karte zeigen (0.17.0): setzt den Kartenpunkt des Spiels auf den Ort eines Schritts oder eines Farmplatzes.
-- Wofür das ist: "Wo muss ich für den nächsten Schritt hin?" beantwortet GoalHub dort, wo der Schritt steht, mit einem Knopf.
--
-- Regeln:
--   * Nur eigene oder vom Spiel gelieferte Orte: Quest-Schritte fragen das Spiel (Compat.questWaypoint), Farmplätze nutzen die Position, die GoalHub
--     selbst beim Farmen mitgeschrieben hat. Keine fremden Koordinatenlisten, keine fremde Bibliothek, kein TomTom-Code.
--   * Das Spiel kennt nur EINEN eigenen Kartenpunkt. GoalHub merkt sich, welchen es gesetzt hat (Waypoint.own), und entfernt nur diesen: stammt der
--     Punkt auf der Karte nicht (mehr) von GoalHub, bleibt er.
--   * Im Kampf wird nichts gelesen und nichts gesetzt.
-- Annahme, im Spiel prüfen: alle Funktionen stehen in Compat (setUserWaypoint, getUserWaypoint, clearUserWaypoint, playerMapPosition, questWaypoint).
-- Fehlt die Schnittstelle, ist der Knopf ausgegraut und sagt es in einem Satz.

local Compat = ns.Compat
local L = ns.L

local Waypoint = {}
ns.Waypoint = Waypoint

local EPS = 0.004 -- so nah müssen Karte und Ort des Spiels beieinander liegen, damit der Punkt als der eigene gilt (das Spiel rundet)

-- Der Punkt, den GoalHub gesetzt hat: { map, x, y, ref = { kind, id } }. Im Speicher und (wenn die Daten beschreibbar sind) in den gespeicherten Daten,
-- damit er auch nach einem Neuladen noch "der eigene" ist. Es sind nur Zahlen und ein Schlüssel, keine Namen.
local mem
local forgotten = false -- nach dem Entfernen gilt der Punkt in den gespeicherten Daten nicht mehr (auch wenn sie schreibgeschützt sind und ihn nicht löschen lassen)

local function ownPoint()
  if mem then
    return mem
  end
  if forgotten then
    return nil
  end
  local saved = ns.db and ns.db.waypoint
  if type(saved) == "table" and type(saved.map) == "number" and type(saved.x) == "number" and type(saved.y) == "number" then
    mem = saved
  end
  return mem
end

local function remember(point)
  mem = point
  forgotten = point == nil
  if ns.db and not ns.dbReadOnly then
    ns.db.waypoint = point
  end
end

function Waypoint.available()
  return Compat.waypointSupported()
end

-- Kann GoalHub prüfen, ob der Punkt auf der Karte noch der eigene ist? (Ohne diese Prüfung entfernt es nie etwas.)
local function canVerify()
  return Compat.has("C_Map.GetUserWaypoint") and Compat.has("C_Map.ClearUserWaypoint")
end

-- Der eigene Punkt, solange das Spiel ihn noch an dieser Stelle zeigt; sonst nil
function Waypoint.current()
  local o = ownPoint()
  if not o or not canVerify() then
    return nil
  end
  local map, x, y = Compat.getUserWaypoint()
  if map == o.map and x and y and math.abs(x - o.x) < EPS and math.abs(y - o.y) < EPS then
    return o
  end
  return nil
end

-- Ist der eigene Punkt gerade der zu diesem Ziel? ref = { kind = "quest" | "spot", id = ... }
function Waypoint.isOwn(ref)
  local o = Waypoint.current()
  return o ~= nil and type(ref) == "table" and o.ref ~= nil and o.ref.kind == ref.kind and o.ref.id == ref.id
end

-- Muss vor dem Setzen gefragt werden? Liegt ein Punkt auf der Karte, den GoalHub nicht gesetzt hat (der Spieler selbst), oder lässt sich das
-- nicht prüfen (keine Lese-Funktion), ersetzt GoalHub ihn nicht still.
function Waypoint.needsConfirm()
  return Waypoint.available() and (not canVerify() or (Compat.getUserWaypoint() ~= nil and not Waypoint.current()))
end

-- Setzt den Punkt. Liefert true, sonst false und den Schlüssel des Grundes in Locale.lua.
function Waypoint.set(map, x, y, label, ref, confirmed)
  if ns.inCombat() then
    return false, "wpCombat"
  end
  -- erst fragen (siehe needsConfirm)
  if not confirmed and ns.Hub and ns.Hub.askWaypoint and Waypoint.needsConfirm() then
    ns.Hub.askWaypoint(function()
      local ok, key = Waypoint.set(map, x, y, label, ref, true)
      if not ok and key and key ~= "ask" then
        ns.print(L[key]) -- ein Fehlschlag nach "Ersetzen" (Karte, Spiel, Kampf) wird gemeldet
      end
      if ns.Hub.refresh then
        ns.Hub.refresh()
      end
    end)
    return false, "ask"
  end
  local ok, why = Compat.setUserWaypoint(map, x, y)
  if not ok then
    return false, (why == "map") and "wpMap" or ((why == "args") and "wpFailed" or "wpNoApi")
  end
  remember({ map = map, x = x, y = y, ref = type(ref) == "table" and { kind = ref.kind, id = ref.id } or nil })
  if label and label ~= "" then
    ns.print(string.format(L.wpSet, label))
  end
  return true
end

-- Entfernt den eigenen Punkt (und nur den). Liefert true, sonst false und den Grund; ohne quiet steht der Grund auch im Chat.
function Waypoint.clear(quiet)
  local function fail(key)
    if not quiet then
      ns.print(L[key])
    end
    return false, key
  end
  if ns.inCombat() then
    return fail("wpCombat")
  end
  local o = ownPoint()
  if not o then
    return fail("wpNoOwn")
  end
  if not canVerify() then
    return fail("wpNoApi")
  end
  if not Waypoint.current() then
    remember(nil) -- der Punkt auf der Karte ist ein anderer oder weg: GoalHub vergisst seinen und lässt den fremden in Ruhe
    return fail("wpNotOurs")
  end
  if not Compat.clearUserWaypoint() then
    return fail("wpFailed")
  end
  remember(nil)
  if not quiet then
    ns.print(L.wpCleared)
  end
  return true
end

local function report(ok, key)
  if not ok and key and key ~= "ask" then
    ns.print(L[key])
  end
  return ok
end

-- Der Ort, den das Spiel für den nächsten Schritt einer Quest nennt (Karte, x, y) oder nil; im Kampf wird nichts gelesen.
function Waypoint.questPlace(questID)
  if ns.inCombat() then
    return nil
  end
  return Compat.questWaypoint(questID)
end

-- Der Knopf an einem Quest-Schritt: erster Klick setzt, zweiter entfernt den eigenen Punkt
function Waypoint.toggleQuest(questID, label)
  local ref = { kind = "quest", id = questID }
  if Waypoint.isOwn(ref) then
    return (Waypoint.clear())
  end
  local map, x, y = Waypoint.questPlace(questID)
  if not map then
    return report(false, ns.inCombat() and "wpCombat" or "wpNoQuest")
  end
  return report(Waypoint.set(map, x, y, label, ref))
end

-- Der Knopf an einem Farmplatz (Reiter Gold): place = { key, map, mx, my }
function Waypoint.toggleSpot(place, label)
  local ref = { kind = "spot", id = place and place.key }
  if Waypoint.isOwn(ref) then
    return (Waypoint.clear())
  end
  if not (place and place.map and place.mx and place.my) then
    return report(false, "wpNoPlace")
  end
  return report(Waypoint.set(place.map, place.mx, place.my, label, ref))
end

-- Beschriftung und Zustand des Knopfes: { text, tip = { Zeilen }, enabled }. place: hat der Ort schon eine Position? (nil = unbekannt, noPlaceKey = Satz dazu)
function Waypoint.buttonState(ref, hasPlace, noPlaceKey)
  if not Waypoint.available() then
    return { text = L.wpShow, enabled = false, tip = { L.wpShow, L.wpNoApi } }
  end
  if Waypoint.isOwn(ref) then
    return { text = L.wpClear, enabled = true, tip = { L.wpClear, L.wpTipClear } }
  end
  if not hasPlace then
    return { text = L.wpShow, enabled = false, tip = { L.wpShow, L[noPlaceKey or "wpNoPlace"] } }
  end
  return { text = L.wpShow, enabled = true, tip = { L.wpShow, L.wpTip } }
end

-- Quest-Schritt: die Quest muss dem Spiel einen Ort nennen (sie steht im Quest-Log). Keine Schnittstelle dafür: es gibt keinen Knopf (nil).
function Waypoint.questState(questID)
  if type(questID) ~= "number" or not Compat.has("C_QuestLog.GetNextWaypoint") then
    return nil
  end
  local ref = { kind = "quest", id = questID }
  if Waypoint.isOwn(ref) then
    return Waypoint.buttonState(ref, true)
  end
  local map = Waypoint.questPlace(questID)
  return Waypoint.buttonState(ref, map ~= nil, "wpNoQuest")
end

-- Farmplatz: hat er eine gespeicherte Position?
function Waypoint.spotState(place)
  local ref = { kind = "spot", id = place and place.key }
  return Waypoint.buttonState(ref, place ~= nil and place.map ~= nil and place.mx ~= nil and place.my ~= nil, "wpNoPlace")
end

-- Ist die Quest erledigt, dann verschwindet der eigene Punkt zu ihr (nie ein fremder)
function Waypoint.check()
  local o = ownPoint()
  if not o or not o.ref or o.ref.kind ~= "quest" then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(Waypoint.check)
    return
  end
  if Compat.questDone(o.ref.id) == true then
    Waypoint.clear(true)
  end
end

local function startEvents()
  if not Compat.has("CreateFrame") then
    return
  end
  local made, frame = pcall(CreateFrame, "Frame")
  if not made or type(frame) ~= "table" then
    return
  end
  Waypoint.frame = frame
  frame:SetScript("OnEvent", function()
    if ownPoint() then
      ns.schedule("waypointCheck", 1, function()
        ns.safe("waypoint:check", Waypoint.check)
      end)
    end
  end)
  for _, event in ipairs({ "QUEST_TURNED_IN", "QUEST_REMOVED", "QUEST_LOG_UPDATE" }) do
    pcall(frame.RegisterEvent, frame, event) -- Annahme, im Spiel prüfen: nicht jedes Ereignis gibt es in Forever
  end
end

startEvents()
