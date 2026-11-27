local ADDON, ns = ...

-- Regel "Wertvolles": ungebundene Gegenstände, die sich zu verkaufen lohnen.
-- Preis (0.11.1-f, ns.Prices.value, die eine Bewertung mit Abzug des Auktionshauses): dein eigener Preis, der eigene Scan des Auktionshauses, Auctionator (wenn geladen), sonst der Händlerpreis. Mehrere Stapel desselben Gegenstands werden zusammengefasst.
-- Graue Gegenstände werden zu einem einzigen Fund "Plunder verkaufen" gebündelt.
-- Angelegte Gegenstände (stehen nicht in Taschen) und Gegenstände, die "Bessere Ausrüstung" meldet, fehlen hier.
-- 0.11.1: Zutaten, die die Regel "Material" zum Behalten meldet (ctx.shared.keep), werden nicht zugleich zum Verkauf angeboten.
-- 0.16.1: Gegenstände und Zutaten, die ein Raid-Vorrat noch braucht (Supply.reserveMap), werden nur als Überschuss angeboten.
-- Die Plunder-Summe zählt nur, was in den Taschen liegt: Bank und Post kann man nicht an einem Händler verkaufen.

local Compat = ns.Compat
local L = ns.L
local Treasures = ns.Treasures

local RULE = "valuables"
local QUEST_CLASS = Compat.num(Compat.resolve("Enum.ItemClass.Questitem")) or 12

local function run(ctx)
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  local minValue = ctx.settings.minValue or 10000
  local groups, order = {}, {}
  local junk = { total = 0, count = 0 }
  local auctionFailed = false
  ctx.eachItem(me, function(item, where)
    -- Annahme, im Spiel prüfen: Post-Anhänge sind handelbar, also nicht seelengebunden (bound ist dort unbekannt)
    -- Nur sicher Ungebundenes (bound == false); bei Post-Anhängen ist bound unbekannt (nil), sie sind aber handelbar
    local unbound = item.bound == false or (where.container == "mail" and item.bound ~= true)
    if not unbound or item.startsQuest or item.isQuestItem or ctx.shared.upgrades[item.id] or ctx.shared.keep[item.id] then
      return
    end
    local details = Compat.itemDetails(item.id)
    if not details or details.classID == QUEST_CLASS then
      return
    end
    local count = item.count or 1
    if details.quality == 0 then
      if where.container ~= "bags" then
        return
      end
      local value = (details.sellPrice or 0) * count
      if value > 0 then
        junk.total = junk.total + value
        junk.count = junk.count + count
        junk.first = junk.first or { item = item, where = where }
      end
      return
    end
    local group = groups[item.id]
    if not group then
      group = { details = details, count = 0, items = 0, first = { item = item, where = where } }
      groups[item.id] = group
      order[#order + 1] = item.id
    end
    group.count = group.count + count
    group.items = group.items + 1
  end)

  local finds = {}
  for _, id in ipairs(order) do
    local group = groups[id]
    -- 0.16.1: was ein Raid-Vorrat noch braucht, wird nicht angeboten; nur der Überschuss darüber
    group.count = group.count - (ctx.shared.reserveFor and ctx.shared.reserveFor(id) or 0)
    if group.count <= 0 then
      group.count = 0
    end
    -- 0.11.1-f: die eine Bewertung (Prices.value, mit Abzug des Auktionshauses), nicht mehr die ältere Preisfolge ohne Gebühr
    local price, source = ns.Prices.value(id)
    price = price or 0 -- Daten noch nicht da: diesmal kein Fund
    local auction = source == "scan" or source == "auctionator"
    if not auction and source ~= "own" then
      local _, why = Compat.auctionPrice(id) -- warum kein Marktpreis? ("error": Auctionator liefert einen Fehler)
      if why == "error" then
        auctionFailed = true
      end
    end
    local total = price * group.count
    if group.count > 0 and total >= minValue and total > 0 then
      local key = auction and "valReasonAuction" or (source == "own" and "valReasonOwn" or "valReasonVendor")
      local score = 30 + math.min(30, math.floor(total / minValue * 5))
      finds[#finds + 1] = Treasures.newFind(RULE, id, group.first.item.link, group.first.where, {
        title = group.details.name,
        tooltipLink = group.first.item.link, -- derselbe Gegenstand, auch bei mehreren Stapeln
        value = total,
        action = "sell",
        score = score,
        reason = string.format(L[key], ns.formatMoney(total), group.count),
      })
    end
  end
  if junk.total > 0 then
    local item, where = junk.first.item, junk.first.where
    finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
      key = "junk",
      value = junk.total,
      action = "sell",
      title = string.format(L.junkTitle, ns.formatMoney(junk.total)),
      reason = string.format(L.junkReason, junk.count),
      score = 25,
      canShow = false, -- der Titel ist kein Gegenstandsname, also gibt es keine Suche
    })
  end
  local note
  if not Compat.isAddOnLoaded("Auctionator") and not ns.Prices.hasFreshScan() then
    note = "hintNoAuctionator"
  elseif auctionFailed then
    note = "hintAuctionatorFailed"
  end
  return finds, { note = note }
end

Treasures.register({
  id = RULE,
  order = 50,
  titleKey = "ruleValuablesTitle",
  explainKey = "ruleValuablesExplain",
  run = run,
})
