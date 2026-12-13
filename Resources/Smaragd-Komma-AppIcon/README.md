# Smaragd-Komma – macOS App-Icon

Übergabepaket für die Einbindung des App-Icons. Motiv: facettiertes Komma als Smaragd, Kernfarbe `#2C8722` (hellster Hauptton, alle übrigen Flächen dunkler), auf dunklem Squircle. Grüne Variante des Rubin-Komma-Icons mit identischer Geometrie.

## Inhalt

| Pfad | Zweck |
|---|---|
| `AppIcon.appiconset/` | Fertiges Icon-Set für einen Xcode-Asset-Katalog (alle macOS-Größen 16–512 pt, @1x/@2x, inkl. `Contents.json`) |
| `AppIcon.icns` | Dieselben Größen als `.icns` für Builds ohne Asset-Katalog |
| `AppIcon-1024.png` | Master-Bild 1024 × 1024 (z. B. für App Store, Website) |
| `IconComposer-Ebenen/` | Randlose Ebenen für ein Liquid-Glass-Icon unter macOS 26 (Tahoe): `background` + `gem` als SVG und PNG |
| `Quelle/` | SVG-Quellen und `build.py` zum Neuerzeugen |

Das fertige Icon folgt dem macOS-Raster: 1024 × 1024 Leinwand, Squircle 824 × 824 mit 100 px Rand, Schatten innerhalb der Leinwand. Die Größen 16 und 32 px (inkl. 16@2x) nutzen eine eigene Kleinvariante mit kräftigeren Kanten und etwas hellerem Schweif, damit das Komma lesbar bleibt.

## Einbindung – bitte passenden Fall wählen

### A) Xcode-Projekt mit Asset-Katalog

1. Bestehendes `AppIcon.appiconset` in `Assets.xcassets` löschen und den Ordner `AppIcon.appiconset` aus diesem Paket dort einfügen.
2. Prüfen, dass im Target unter *Build Settings* `ASSETCATALOG_COMPILER_APPICON_NAME` = `AppIcon` gesetzt ist (Standard).
3. Clean Build (⇧⌘K) und neu bauen.

### B) Kein Asset-Katalog (SwiftPM-Bundle, Electron, Tauri, eigenes Bundle-Skript)

- `AppIcon.icns` nach `<App>.app/Contents/Resources/` kopieren und in der `Info.plist` setzen:
  ```xml
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  ```
- electron-builder: `mac.icon` auf den Pfad zu `AppIcon.icns` setzen.
- Tauri: `AppIcon.icns` in die Liste `bundle.icon` der `tauri.conf.json` aufnehmen.

### C) Optional: Liquid-Glass-Icon für macOS 26 (Tahoe)

Die `.icon`-Datei entsteht in Apples **Icon Composer** (grafisches Werkzeug, nur auf dem Mac) und lässt sich nicht sinnvoll per Skript erzeugen. Dieser Schritt ist daher manuell:

1. Icon Composer öffnen, neues Icon anlegen.
2. `IconComposer-Ebenen/background.svg` als Hintergrund, `IconComposer-Ebenen/gem.svg` als Vordergrund-Ebene einfügen. Die Ebenen sind randlos 1024 × 1024; Maske, Glas und Schatten ergänzt das System.
3. Als `AppIcon.icon` speichern und in den **Projekt-Navigator** von Xcode ziehen (nicht in den Asset-Katalog).

Hinweis: Das Zusammenspiel von `.icon`-Datei und altem `AppIcon.appiconset` ist in Xcode 26 je nach Version uneinheitlich (siehe Apple Developer Forums). Wer nur ein einheitliches Icon braucht, bleibt bei A oder B.

## Neu erzeugen

```bash
cd Quelle
pip install cairosvg icnsutil
python3 build.py smaragd   # schreibt die SVGs nach ./smaragd/ (Argument rubin = rote Variante)
```

Auf dem Mac geht `.icns` auch ohne Zusatzpaket: Ordner `AppIcon.appiconset` kopieren, in `AppIcon.iconset` umbenennen, `Contents.json` entfernen, dann

```bash
iconutil -c icns AppIcon.iconset
```

(Die Dateinamen entsprechen bereits der `iconutil`-Konvention.)

## Farben

| Rolle | Wert |
|---|---|
| Kernfarbe / Tafel / Lichtseite oben links | `#2C8722` |
| Mitteltöne | `#277A1E`, `#25741D`, `#22691B`, `#20661A` |
| Schattenseite | `#195114`, `#154512`, `#113A0F`, `#0A260A` |
| Hintergrund | Verlauf `#1B1F1C` → `#0A0B0A`, Schimmer in `#2C8722` |
