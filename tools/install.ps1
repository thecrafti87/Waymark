# Kopiert das Addon "GoalHub" am Windows-PC ins Spiel.
# Aufruf:  powershell -File tools\install.ps1
# Anderer Zielordner:  powershell -File tools\install.ps1 -Target "D:\Spiel\Interface\AddOns\GoalHub"
param(
    [string]$Target = "S:\BlizzardGames\World of Warcraft\_forever_\Interface\AddOns\GoalHub"
)

$ErrorActionPreference = "Stop"

$source = Join-Path (Split-Path -Parent $PSScriptRoot) "GoalHub"
if (-not (Test-Path -LiteralPath (Join-Path $source "GoalHub.toc"))) {
    Write-Host "Der Quellordner wurde nicht gefunden: $source" -ForegroundColor Red
    Write-Host "Bitte das Skript aus dem Projektordner heraus starten (tools\install.ps1)."
    exit 1
}

$addons = Split-Path -Parent $Target
if (-not (Test-Path -LiteralPath $addons)) {
    Write-Host "Der AddOns-Ordner des Spiels wurde nicht gefunden: $addons" -ForegroundColor Red
    Write-Host "Ist das Laufwerk verbunden und der Pfad richtig? Einen anderen Ordner gibst du mit -Target an."
    exit 1
}

if (Test-Path -LiteralPath $Target) {
    Remove-Item -LiteralPath $Target -Recurse -Force
}
Copy-Item -LiteralPath $source -Destination $Target -Recurse -Force

Write-Host "GoalHub wurde nach $Target kopiert." -ForegroundColor Green
Write-Host "Im Spiel genuegt /reload, damit die neue Fassung geladen wird."
