# App icons

A faceted comma as a gem on a dark squircle — **ruby** for CSVandMe, **emerald** for CSVandMe+
(same geometry). The icons are not covered by the Apache license (see `NOTICE`).

| File | Use |
|---|---|
| `CSVandMe.icns` | CSVandMe (copied into the bundle as `AppIcon.icns` by `make app`) |
| `CSVandMePlus.icns` | CSVandMe+ (`make app-plus`) |
| `source/build.py` | writes the SVGs: `python3 build.py rubin` or `python3 build.py smaragd` (into the folder of that name) |
| `source/<variant>/AppIcon.svg` | full icon, macOS grid: 1024 × 1024 canvas, 824 × 824 squircle, 100 px margin |
| `source/<variant>/AppIcon-small.svg` | variant for 16 and 32 px (stronger edges, lighter tail) |
| `source/<variant>/layer-*.svg` | borderless background and gem layers for a Liquid Glass icon in Icon Composer (macOS 26) |
| `source/<variant>/AppIcon-1024.png` | master image (App Store, website) |

## Colors

| Role | Ruby | Emerald |
|---|---|---|
| Core / table facet | `#CB2C30` | `#2C8722` |
| Light side | `#F0605A`, `#E5524C`, `#E44A45` | `#2C8722` (top left) |
| Mid tones | | `#277A1E`, `#25741D`, `#22691B`, `#20661A` |
| Shadow side | `#A3232A`, `#8A1A1F`, `#621015` | `#195114`, `#154512`, `#113A0F`, `#0A260A` |
| Background | gradient `#2B1D1F` → `#100A0B` | gradient `#1B1F1C` → `#0A0B0A`, sheen in `#2C8722` |

The core colors are also the apps' default highlight colors (`Theme.defaultAccent`).

## Regenerating the .icns

Render the PNG sizes from the SVGs (e.g. with `cairosvg`; 16, 32 and 16@2x from
`AppIcon-small.svg`, everything else from `AppIcon.svg`) into an `AppIcon.iconset` folder with
`iconutil` names (`icon_16x16.png`, `icon_16x16@2x.png` … `icon_512x512@2x.png`), then:

```sh
iconutil -c icns AppIcon.iconset -o ../CSVandMe.icns   # or ../CSVandMePlus.icns
```
