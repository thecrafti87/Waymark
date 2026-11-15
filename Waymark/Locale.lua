local ADDON, ns = ...

-- Locale: alle sichtbaren Texte. Deutsch ist die Quellsprache, Englisch gehört vollständig dazu.
-- Zwei Tabellen mit denselben Schlüsseln; ns.L liefert den Text der aktiven Sprache.
-- Fehlt ein Schlüssel, steht er in eckigen Klammern da, damit Lücken auffallen.
-- Platzhalter (%s, %d) stehen in beiden Sprachen in derselben Reihenfolge.

local de = {
  -- Start und Allgemeines
  greeting = "Waymark %s geladen. Mit /waymark öffnest du das Fenster.",
  partFailed = "Ein Teil von Waymark funktioniert gerade nicht. Der Rest läuft weiter. Mit /waymark diagnose findest du heraus, was fehlt.",
  dbTooNew = "Die gespeicherten Daten stammen von einer neueren Waymark-Fassung. Ich lasse sie unberührt und speichere nichts Neues.",
  restsInCombat = "Waymark ruht im Kampf.",

  -- Hilfe
  helpTitle = "Das kann Waymark:",
  helpOpen = "/waymark: öffnet das Fenster.",
  helpDiagnose = "/waymark diagnose: prüft, welche Schnittstellen das Spiel anbietet.",
  helpHelp = "/waymark hilfe: zeigt diese Übersicht.",

  -- Diagnose
  diagInCombat = "Im Kampf prüfe ich nichts. Versuch es nach dem Kampf noch einmal.",
  diagSummary = "%d offen, %d fehlen.",
  diagSecretNote = "%d Werte sind geheim.",
  diagUnknownNote = "%d konnten nicht geprüft werden.",
  diagSaved = "Details stehen nach /reload in der Datei WaymarkDB.",
  diagBankClosed = "Bank ist zu",
  diagNoBuildInfo = "Keine Versionsangabe vom Spiel",
  diagAddonNotLoaded = "nicht geladen",
  diagAddonNoGlobal = "geladen, aber die erwartete Schnittstelle fehlt",

  -- Regeln: Namen und Erklärungen
  ruleGearTitle = "Bessere Ausrüstung",
  ruleGearExplain = "Ausrüstung in deinen Taschen oder deiner Bank, die besser ist als das, was du trägst, oder die ein anderer deiner Charaktere gut gebrauchen kann.",
  ruleQuestTitle = "Quest-Starter",
  ruleQuestExplain = "Gegenstände, die eine Quest starten, die du noch nicht angenommen hast.",
  ruleRecipesTitle = "Rezepte",
  ruleRecipesExplain = "Rezepte, die du lernen kannst, oder die ein anderer deiner Charaktere brauchen kann.",
  ruleMaterialsTitle = "Material",
  ruleMaterialsExplain = "Rezepte, die noch Fertigkeit bringen und für die dein Vorrat in Taschen und Bank reicht. Mehrere Rezepte können dasselbe Material brauchen.",
  ruleValuablesTitle = "Wertvolles",
  ruleValuablesExplain = "Ungebundene Dinge, die sich zu verkaufen lohnen.",

  -- Hinweise, wenn eine Prüfung nichts liefern kann (mit nächstem Schritt)
  reasonRuleFailed = "Diese Prüfung ist gerade nicht möglich. Mehr dazu zeigt /waymark diagnose.",
  reasonNoData = "Waymark hat noch keine Daten zu diesem Charakter. Warte einen Moment oder lade mit /reload neu.",
  reasonGearUnknown = "Waymark kennt deine angelegte Ausrüstung oder deine Klasse noch nicht. Warte einen Moment oder lade mit /reload neu.",
  reasonNoTooltip = "Das Spiel liefert keine Tooltip-Zeilen, deshalb sehe ich nicht, welche Rezepte du schon kennst. Mehr dazu zeigt /waymark diagnose.",
  reasonMatNeedWindow = "Öffne einmal dein Berufsfenster, dann sehe ich, wofür dein Material reicht.",
  hintNoAuctionator = "Tipp: Mit dem Addon Auctionator käme der Auktionspreis dazu. Ohne es rechne ich mit dem Händlerpreis.",
  hintAuctionatorFailed = "Auctionator hat keinen Preis geliefert. Ich rechne mit dem Händlerpreis.",
  hintBoundUnknown = "Ich kann gerade nicht erkennen, welche Gegenstände an dich gebunden sind. Deshalb schlage ich nichts zum Verkaufen oder Verschicken vor.",

  -- Orte
  whereBackpack = "Rucksack, Platz %d",
  whereBag = "Tasche %d, Platz %d",
  whereBank = "Bank",
  whereMail = "Post",
  whereOther = "%s: %s",

  -- Ausrüstung
  slotHead = "Kopf",
  slotNeck = "Hals",
  slotShoulder = "Schultern",
  slotChest = "Brust",
  slotWaist = "Taille",
  slotLegs = "Beine",
  slotFeet = "Füße",
  slotWrist = "Handgelenke",
  slotHands = "Hände",
  slotFinger = "Finger",
  slotTrinket = "Schmuck",
  slotBack = "Rücken",
  slotMainHand = "Waffenhand",
  slotOffHand = "Nebenhand",
  slotRanged = "Fernkampf",
  gearBetter = "Besser als das, was du am Platz „%s“ trägst: etwa +%d %%.",
  gearEmpty = "Dein Platz „%s“ ist noch leer.",
  gearWorthless = "Dein angelegtes Stück am Platz „%s“ bringt dir als Jäger nichts, dieses schon.",
  gearSendWorthless = "Schick das an %s: dessen angelegtes Stück am Platz „%s“ bringt nichts, dieses schon.",
  gearSendBetter = "Schick das an %s: besser als dessen Ausrüstung am Platz „%s“ (etwa +%d %%).",
  gearSendEmpty = "Schick das an %s: dessen Platz „%s“ ist noch leer.",
  gearKindHunter = "Einfache Bewertung für Jäger.",
  gearKindIlvl = "Grobe Schätzung nach Gegenstandsstufe.",

  -- Quests, Rezepte, Material, Wertvolles
  questReason = "Startet die Quest „%s“, die du noch nicht angenommen hast.",
  questReasonGeneric = "Startet eine Quest, die du noch nicht angenommen hast.",
  recipeLearnable = "Du kannst dieses Rezept lernen (%s).",
  recipeNotYet = "Noch nicht lernbar, aufheben: es braucht %d Fertigkeit, du hast %d (%s).",
  recipeUnsure = "Du hast den Beruf %s. Ob du dieses Rezept schon kennst, sehe ich hier nicht.",
  recipeForOther = "%s hat den Beruf %s. Ob %s das Rezept schon kennt, weiß Waymark nicht.",
  matReason = "Du kannst „%s“ %d-mal herstellen, das bringt Fertigkeit.",
  matInBank = "%d davon liegen in der Bank.",
  matStale = "Deine Fertigkeit in %s ist gestiegen. Öffne das Berufsfenster einmal neu, dann stimmt die Liste wieder.",
  valReasonAuction = "Zusammen etwa %s wert (Auktionspreis, %d Stück).",
  valReasonVendor = "Zusammen etwa %s wert (Händlerpreis, %d Stück).",
  junkTitle = "Plunder verkaufen: zusammen %s",
  junkReason = "%d graue Gegenstände, die du beim Händler loswirst.",
  moneyGold = "%d G",
  moneySilver = "%d S",
  moneyCopper = "%d K",

  -- Fenster
  hubTitle = "Waymark",
  hubVersion = "Version %s",
  tabTreasures = "Schätze",
  tabStock = "Bestand",
  treasuresIntro = "Hier siehst du Dinge, die du schon besitzt, aber noch nicht nutzt: bessere Ausrüstung, Rezepte, Quest-Starter, Material und Wertvolles.",
  stockIntro = "Hier siehst du, was Waymark über deine Charaktere weiß und wie aktuell es ist. Öffne Bank, Briefkasten und Berufsfenster, damit die Daten vollständig werden.",
  btnShow = "Zeigen",
  btnHide = "Ausblenden",
  tipShow = "Öffnet deine Taschen und sucht nach diesem Gegenstand. Noch einmal drücken oder das Fenster schließen beendet die Suche.",
  tipHide = "Blendet diesen Fund dauerhaft aus. Über das Menü „…“ holst du ausgeblendete Funde zurück.",
  moreEntries = "… und %d weitere",
  listPosition = "%d von %d – mit dem Mausrad blättern",
  emptyOpen = "Öffne einmal deine Bank und deinen Briefkasten, dann kenne ich alles, was du besitzt.",
  emptyNothing = "Nichts gefunden. Dein Besitz ist gut genutzt.",
  hintLine = "%s: %s",

  -- Menü
  menuTip = "Einstellungen und Werkzeuge von Waymark.",
  menuLanguage = "Sprache: %s",
  menuLanguageTip = "Stellt die Sprache von Waymark um. Automatisch folgt der Sprache deines Spiels. Klicken wechselt zur nächsten.",
  langAuto = "Automatisch",
  langDe = "Deutsch",
  langEn = "English",
  menuMinValue = "Mindestwert für „Wertvolles“: %s",
  menuMinValueTip = "Wertvolles erscheint erst ab diesem Gesamtwert. Klicken wechselt zum nächsten Wert.",
  menuUnhide = "Ausgeblendete wieder zeigen (%d)",
  menuUnhideTip = "Holt alle ausgeblendeten Funde zurück.",
  menuDiagnose = "Diagnose ausführen",
  menuDiagnoseTip = "Prüft, welche Schnittstellen das Spiel anbietet, und fasst das im Chat zusammen.",
  menuMinimapShow = "Knopf an der Minikarte zeigen",
  menuMinimapHide = "Knopf an der Minikarte verbergen",
  menuMinimapTip = "Zeigt oder verbirgt den kleinen Waymark-Knopf an der Minikarte.",
  minimapTip = "Waymark öffnen",
  minimapTipDrag = "Ziehen verschiebt den Knopf um die Minikarte.",

  -- Bestand
  stockHead = "%s – Stufe %s %s – %s",
  stockCurrent = "(aktuell)",
  stockAges = "Ausrüstung: %s · Taschen: %s · Bank: %s · Post: %s",
  stockTipAges = "Ausrüstung: %s\nTaschen: %s\nBank: %s\nPost: %s\nBerufe: %s\nRuf: %s",
  ageNow = "gerade eben",
  ageMinute = "vor 1 Minute",
  ageMinutes = "vor %d Minuten",
  ageHour = "vor 1 Stunde",
  ageHours = "vor %d Stunden",
  ageDay = "vor 1 Tag",
  ageDays = "vor %d Tagen",
  ageNeverOpened = "noch nie geöffnet",
  ageNeverSeen = "noch nie erfasst",
  btnForget = "Diesen Charakter vergessen",
  tipForget = "Löscht alles, was Waymark über diesen Charakter gemerkt hat. Dein Charakter im Spiel bleibt unverändert.",
  confirmForget = "Alles, was Waymark über %s gemerkt hat, wirklich löschen?",
  btnForgetYes = "Ja, vergessen",
  btnCancel = "Abbrechen",
}

local en = {
  -- Start and general
  greeting = "Waymark %s loaded. Type /waymark to open the window.",
  partFailed = "A part of Waymark is not working right now. The rest keeps running. Use /waymark diagnose to find out what is missing.",
  dbTooNew = "The saved data comes from a newer Waymark version. I leave it untouched and will not save anything new.",
  restsInCombat = "Waymark rests during combat.",

  -- Help
  helpTitle = "What Waymark can do:",
  helpOpen = "/waymark: opens the window.",
  helpDiagnose = "/waymark diagnose: checks which interfaces the game offers.",
  helpHelp = "/waymark help: shows this overview.",

  -- Diagnosis
  diagInCombat = "I do not check anything during combat. Try again after the fight.",
  diagSummary = "%d open, %d missing.",
  diagSecretNote = "%d values are secret.",
  diagUnknownNote = "%d could not be checked.",
  diagSaved = "Details are in the WaymarkDB file after /reload.",
  diagBankClosed = "Bank is closed",
  diagNoBuildInfo = "No version information from the game",
  diagAddonNotLoaded = "not loaded",
  diagAddonNoGlobal = "loaded, but the expected interface is missing",

  -- Rules: names and explanations
  ruleGearTitle = "Better gear",
  ruleGearExplain = "Gear in your bags or bank that is better than what you wear, or that another one of your characters could put to good use.",
  ruleQuestTitle = "Quest starters",
  ruleQuestExplain = "Items that start a quest you have not accepted yet.",
  ruleRecipesTitle = "Recipes",
  ruleRecipesExplain = "Recipes you can learn, or that another one of your characters could use.",
  ruleMaterialsTitle = "Materials",
  ruleMaterialsExplain = "Recipes that still raise your skill and for which your supplies in bags and bank are enough. Several recipes can need the same materials.",
  ruleValuablesTitle = "Valuables",
  ruleValuablesExplain = "Unbound things that are worth selling.",

  -- Hints when a check cannot deliver anything (with the next step)
  reasonRuleFailed = "This check is not possible right now. /waymark diagnose shows more.",
  reasonNoData = "Waymark has no data about this character yet. Wait a moment or reload with /reload.",
  reasonGearUnknown = "Waymark does not know your equipped gear or your class yet. Wait a moment or reload with /reload.",
  reasonNoTooltip = "The game provides no tooltip lines, so I cannot see which recipes you already know. /waymark diagnose shows more.",
  reasonMatNeedWindow = "Open your profession window once, then I can see what your materials are good for.",
  hintNoAuctionator = "Tip: with the Auctionator addon the auction price would be added. Without it I use the vendor price.",
  hintAuctionatorFailed = "Auctionator did not deliver a price. I use the vendor price.",
  hintBoundUnknown = "I cannot tell right now which items are bound to you. That is why I do not suggest anything to sell or send.",

  -- Places
  whereBackpack = "Backpack, slot %d",
  whereBag = "Bag %d, slot %d",
  whereBank = "Bank",
  whereMail = "Mail",
  whereOther = "%s: %s",

  -- Gear
  slotHead = "Head",
  slotNeck = "Neck",
  slotShoulder = "Shoulders",
  slotChest = "Chest",
  slotWaist = "Waist",
  slotLegs = "Legs",
  slotFeet = "Feet",
  slotWrist = "Wrists",
  slotHands = "Hands",
  slotFinger = "Finger",
  slotTrinket = "Trinket",
  slotBack = "Back",
  slotMainHand = "Main hand",
  slotOffHand = "Off hand",
  slotRanged = "Ranged",
  gearBetter = "Better than what you wear in the \"%s\" slot: about +%d %%.",
  gearEmpty = "Your \"%s\" slot is still empty.",
  gearWorthless = "What you wear in the \"%s\" slot does nothing for you as a hunter, this does.",
  gearSendWorthless = "Send this to %s: what they wear in the \"%s\" slot does nothing, this does.",
  gearSendBetter = "Send this to %s: better than their gear in the \"%s\" slot (about +%d %%).",
  gearSendEmpty = "Send this to %s: their \"%s\" slot is still empty.",
  gearKindHunter = "Simple rating for hunters.",
  gearKindIlvl = "Rough estimate based on item level.",

  -- Quests, recipes, materials, valuables
  questReason = "Starts the quest \"%s\" that you have not accepted yet.",
  questReasonGeneric = "Starts a quest that you have not accepted yet.",
  recipeLearnable = "You can learn this recipe (%s).",
  recipeNotYet = "Not learnable yet, keep it: it needs %d skill, you have %d (%s).",
  recipeUnsure = "You have the profession %s. I cannot see here whether you already know this recipe.",
  recipeForOther = "%s has the profession %s. Waymark does not know whether %s already knows the recipe.",
  matReason = "You can make \"%s\" %d times, which raises your skill.",
  matInBank = "%d of them are in the bank.",
  matStale = "Your skill in %s has gone up. Open the profession window once more and the list is right again.",
  valReasonAuction = "Worth about %s together (auction price, %d pieces).",
  valReasonVendor = "Worth about %s together (vendor price, %d pieces).",
  junkTitle = "Sell junk: %s together",
  junkReason = "%d gray items you can get rid of at a vendor.",
  moneyGold = "%dg",
  moneySilver = "%ds",
  moneyCopper = "%dc",

  -- Window
  hubTitle = "Waymark",
  hubVersion = "Version %s",
  tabTreasures = "Treasures",
  tabStock = "Inventory",
  treasuresIntro = "Here you see things you already own but are not using yet: better gear, recipes, quest starters, materials and valuables.",
  stockIntro = "Here you see what Waymark knows about your characters and how up to date it is. Open your bank, mailbox and profession window to make the data complete.",
  btnShow = "Show",
  btnHide = "Hide",
  tipShow = "Opens your bags and searches for this item. Press again or close the window to end the search.",
  tipHide = "Hides this find for good. The \"...\" menu brings hidden finds back.",
  moreEntries = "... and %d more",
  listPosition = "%d of %d - scroll with the mouse wheel",
  emptyOpen = "Open your bank and your mailbox once, then I know everything you own.",
  emptyNothing = "Nothing found. You make good use of what you own.",
  hintLine = "%s: %s",

  -- Menu
  menuTip = "Settings and tools of Waymark.",
  menuLanguage = "Language: %s",
  menuLanguageTip = "Changes the language of Waymark. Automatic follows the language of your game. Clicking switches to the next one.",
  langAuto = "Automatic",
  langDe = "Deutsch",
  langEn = "English",
  menuMinValue = "Minimum value for \"Valuables\": %s",
  menuMinValueTip = "Valuables only show up from this total value on. Clicking switches to the next value.",
  menuUnhide = "Show hidden finds again (%d)",
  menuUnhideTip = "Brings back all hidden finds.",
  menuDiagnose = "Run diagnosis",
  menuDiagnoseTip = "Checks which interfaces the game offers and summarizes it in the chat.",
  menuMinimapShow = "Show button at the minimap",
  menuMinimapHide = "Hide button at the minimap",
  menuMinimapTip = "Shows or hides the small Waymark button at the minimap.",
  minimapTip = "Open Waymark",
  minimapTipDrag = "Dragging moves the button around the minimap.",

  -- Inventory
  stockHead = "%s - level %s %s - %s",
  stockCurrent = "(current)",
  stockAges = "Equipment: %s · Bags: %s · Bank: %s · Mail: %s",
  stockTipAges = "Equipment: %s\nBags: %s\nBank: %s\nMail: %s\nProfessions: %s\nReputation: %s",
  ageNow = "just now",
  ageMinute = "1 minute ago",
  ageMinutes = "%d minutes ago",
  ageHour = "1 hour ago",
  ageHours = "%d hours ago",
  ageDay = "1 day ago",
  ageDays = "%d days ago",
  ageNeverOpened = "never opened",
  ageNeverSeen = "never recorded",
  btnForget = "Forget this character",
  tipForget = "Deletes everything Waymark has remembered about this character. Your character in the game stays unchanged.",
  confirmForget = "Really delete everything Waymark has remembered about %s?",
  btnForgetYes = "Yes, forget",
  btnCancel = "Cancel",
}

ns.texts = { de = de, en = en }
ns.lang = "en"

-- Ist "auto" eingestellt, entscheidet der Spiel-Client: deDE heißt Deutsch, alles andere Englisch.
local function clientLanguage()
  if type(GetLocale) == "function" then
    local ok, locale = pcall(GetLocale)
    if ok and locale == "deDE" then
      return "de"
    end
  end
  return "en"
end

-- Stellt die Sprache um: "auto", "de" oder "en"
function ns.setLanguage(mode)
  if mode == "de" or mode == "en" then
    ns.lang = mode
  else
    ns.lang = clientLanguage()
  end
  -- Core meldet den Wechsel weiter (Zwischenspeicher der Funde verwerfen, Fenster neu beschriften)
  if ns.languageChanged then
    ns.languageChanged()
  end
end

ns.L = setmetatable({}, {
  __index = function(_, key)
    local text = ns.texts[ns.lang][key]
    if text == nil then
      return "[" .. tostring(key) .. "]"
    end
    return text
  end,
})

ns.setLanguage("auto")
