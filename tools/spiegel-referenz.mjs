// Referenz-Szenen für den Vergleich Spiegel <-> echtes Spiel (npm run spiegel:vergleich).
// Die Beispieldaten bilden den INHALT der Screenshots nach (Fassung 0.17.2, Aussehen Dunkel, Deutsch, UI-Skalierung 1,2),
// damit man nebeneinander vergleichen kann. Es werden nur die Datenquellen des Addons ersetzt, gezeichnet wird mit dem echten Addon-Code.
// Die Screenshots selbst liegen nur lokal (design/spiegel-lokal/referenz/) und kommen nie ins Repo.

// Lua: Daten aller drei Fenster
const SETUP = `
  local rec = ns.db.chars[ns.charKey()]
  rec.name, rec.level, rec.class = "Ordi", 51, "HUNTER"
  LOCALIZED_CLASS_NAMES_MALE = { HUNTER = "Jäger" }
  local P = Mock.world.player
  P.level, P.xp, P.xpMax, P.rested = 51, 109202, 153900, 10773
  local quality = { [1] = 2, [2] = 2, [3] = 2, [15] = 3, [5] = 2, [9] = 2, [10] = 2, [6] = 2, [7] = 2, [8] = 2, [11] = 2, [12] = 2, [13] = 3, [14] = 2, [16] = 3, [18] = 2 }
  local id = 7000
  for slot, q in pairs(quality) do
    id = id + 1
    Mock.defineItem(id, { name = "Ausrüstung " .. slot, quality = q })
    Mock.world.equipped[slot] = id
  end
  ns.XpBuffs.rows = function()
    return {
      { id = "food", name = "Essen", text = "Essen fehlt – Kochessen mit EXP-Bonus essen", role = "hint", icon = "Interface\\\\Icons\\\\INV_Misc_QuestionMark" },
      { id = "bag", name = "Schlafsack", text = "Schlafsack +3 %  · noch 34 min", role = "doneText", active = true, icon = "Interface\\\\Icons\\\\INV_Misc_Bag_08" },
      { id = "rested", name = "Erholung", text = "Ausgeruht: 7 % einer Stufe", role = "doneText", active = true, icon = "Interface\\\\Icons\\\\Spell_Nature_Sleep" },
    }, 2
  end
  ns.Goals.carryEntries = function()
    return { { uid = "c1", goal = { id = "goldfarm", uid = "c1" }, title = "50 G farmen", progress = 0.07,
      summary = "3 G 16 S 28 K von 50 G heute gefarmt (mit Beutewert)" } }
  end
  ns.Reminders.list = function() return {} end
  local function goal(n, def, title, progress, valueText, detail)
    return { index = n, uid = "l" .. n, span = "long", char = ns.charKey(), goal = { id = def, uid = "l" .. n, char = ns.charKey() }, def = ns.Goals.defs[def],
      result = { title = title, progress = progress, done = false, valueText = valueText, detail = detail, steps = {} } }
  end
  local long = {
    goal(1, "raidready", "Raidbereit", 0.23, nil, "Schritt 1 von 35: Stufe 60 erreichen (jetzt Stufe 41)"),
    goal(2, "profession", "Kürschnerei auf 300", 0.43, "129 / 300", "Als Nächstes: Kürschnerei auf 300 bringen (jetzt 129)"),
    goal(3, "profession", "Lederverarbeitung auf 300", 0.17, "50 / 300", "Als Nächstes: Lederverarbeitung auf 300 bringen (jetzt 50)"),
    goal(4, "gold", "Gold sparen: 1.000 G", 0.05, "48 G 63 S 98 K / 1.000 G", nil),
  }
  ns.Goals.list = function() return long end
  ns.Eta = nil
`;

const TODAY = `
  local function suggestion(icon, title, where, reason, button)
    return { kind = "gold", icon = icon, today = true, which = "spot", subLines = 3, title = title, where = where, reason = reason, cardSub = where .. " " .. reason,
      action = function() end, actionText = button, tip = { title } }
  end
  ns.FarmToday.suggestions = function()
    return {
      suggestion("Interface\\\\Icons\\\\INV_Misc_Map_01", "Für Gold: Feralas", "Feralas ist dein bester Platz (3 G 98 S 5 K pro Std.).",
        "Dort: wenig Konkurrenz. Gemessen in 21 Min. Farm-Zeit.", "Zum Reiter Farmen"),
      suggestion("Interface\\\\Icons\\\\INV_Misc_Coin_02", "Für Gold: Wollstoff", "Preis gestiegen: jetzt 1 S 34 K, vorher im Mittel 1 S 21 K über 3 Scan-Tage.",
        "Stoff: kein Beruf nötig.", "Im Reiter Gold"),
    }
  end
  local function cand(n, title, minutes, reason)
    return { key = "ref" .. n, title = title, minutes = minutes, reason = reason, kind = "reminder" }
  end
  local items = {}
  for n = 1, 4 do items[n] = cand(n + 1, "Schritt " .. n, 10, "Beispiel") end
  ns.Planner.plan = function()
    return { budget = 120, used = 71, quick = { cand(1, "Dir fehlt der EXP-Bonus durch Essen: Kochessen mit EXP-Bonus essen (+5 % Erfahrung)", 1, "Eine Erinnerung von GoalHub.") },
      items = items, rest = {} }
  end
  ns.Planner.budget = function() return 120 end
  ns.Hub.introSeen = function() return true end
`;

// ref: Screenshot-Datei (in design/spiegel-lokal/referenz/), frame: gezeigtes Fenster, anchor: Bildpunkt im Screenshot, an dem die linke
// obere Ecke des Fensters liegt, scale: Bildpunkte je UI-Punkt
export const REFERENCES = [
  {
    id: "hub",
    title: "Hauptfenster, Reiter „Heute“",
    ref: "spiel-0.17.2-hub-heute.png",
    frame: "GoalHubHubFrame",
    anchor: [18, 28],
    scale: 1.2,
    build(env) {
      env.exec(SETUP + TODAY + "ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.Hub.show() ns.Hub.setTab('today')");
      env.advance(1);
    },
  },
  {
    id: "leiste",
    title: "Leiste „Meine Ziele“",
    ref: "spiel-0.17.2-leiste-meine-ziele.png",
    frame: "GoalHubGoalBar",
    anchor: [27, 23],
    scale: 1.2,
    build(env) {
      env.exec(SETUP + "ns.db.settings.goals.barPoint = { point = 'TOPRIGHT', rel = 'TOPRIGHT', x = -12, y = -30 } ns.GoalBar.place() ns.GoalBar.applySettings() ns.GoalBar.refresh()");
      env.advance(2);
      env.exec("ns.GoalBar.refresh()");
    },
  },
  {
    id: "einstellungen",
    title: "Einstellungen",
    ref: "spiel-0.17.2-einstellungen.png",
    frame: "RefMenu",
    anchor: [20, 21],
    scale: 1.2,
    build(env) {
      // im Spiel sind Pawn, Questie und AtlasLoot installiert: der Haken und der Satz unter "Dropchancen" wie im Screenshot
      env.exec("ns.db.settings.usePawn = true ns.L.setDropsWhyNone = ns.L.setDropsWhy");
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.Hub.show() ns.Hub.ui.menu:Show() ns.Hub.refreshMenu() ns.Hub.ui.menu._name = 'RefMenu'");
      env.advance(1);
    },
  },
];
