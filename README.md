<p align="center"><img src="icon/icon_B_glb.png" width="160" alt="GLB Viewer"></p>

# GLB Viewer

Mini macOS appka (SwiftUI + SceneKit + [GLTFKit2](https://github.com/warrenm/GLTFKit2)), ktorá nájde všetky `.glb`
súbory na Macu, ukáže ich náhľad, počet trojuholníkov a textúr, cestu k súboru a model skopíruje do schránky.

## Funkcie
- **Vyhľadanie modelov** cez Spotlight (celý Mac) alebo ručný sken vybraného priečinka (externé disky, NAS).
- **Obraz modelov** – ku každému modelu sa na pozadí vyrobí PNG náhľad a uloží sa index. Pri ďalšom spustení sa
  zoznam načíta okamžite a spracujú sa len nové / zmenené modely, zmazané zmiznú.
- **Štatistiky** z JSON chunku GLB (bez načítania geometrie): trojuholníky (s instancingom), vrcholy, textúry,
  materiály, meshe, animácie, glTF rozšírenia.
- **Detail** – statický náhľad + tlačidlo **Načítať 3D model** (otáčanie, zoom, wireframe, progress bar).
- **Zoznam / mriežka** s miniatúrami, vyhľadávanie, filtre, triedenie.
- **Kopírovanie modelu** do schránky (⌘C / ⇧⌘C) → ⌘V vo Finderi, Blenderi, Slacku…
- **Ikona v menu bare** – rýchle otvorenie, posledné modely (klik = kopírovať), spúšťanie pri prihlásení.

## Požiadavky
- macOS 13+
- Xcode alebo Command Line Tools (`xcode-select --install`)

## Build
```bash
bash build_app.sh            # → build/GLB Viewer.app
bash build_app.sh --install  # ukončí bežiacu verziu, nainštaluje do /Applications a spustí
```
Vývoj: `swift run --disable-keychain`

### Ikona
```bash
bash make_icon.sh icon/icon_B_glb.png   # → Resources/AppIcon.icns
```
Varianty ikony (renderované v Blenderi) sú v `icon/`.

## Ovládanie
| Akcia | Ako |
|---|---|
| Obnoviť zoznam (nové / zmazané modely) | tlačidlo **Obnoviť** alebo ⌘R |
| Skopírovať model (súbor) | ⌘C v zozname, ⇧⌘C alebo tlačidlo v detaile, pravý klik |
| Vložiť | ⌘V vo Finderi, Blenderi, Slacku… |
| 3D náhľad | **Načítať 3D model** v detaile, ✕ = späť na obrázok |
| Wireframe | tlačidlo v rohu 3D náhľadu |
| Znova vytvoriť náhľady | ⋯ → Znova vytvoriť všetky náhľady |

## Dáta
```
~/Library/Application Support/GLBViewer/
├── index.json          # cesta, veľkosť, mtime, štatistiky
└── thumbs/             # <hash>.png (512 px) + <hash>_s.png (256 px)
```

## Poznámky
- Spotlight ignoruje skryté priečinky, `~/Library` (okrem iCloud Drive), `/System`, `node_modules`, `.build`,
  `DerivedData`, kôš a balíčky appiek. Takéto miesta pridaj cez **Pridať priečinok…**.
- Modely nad 300 MB / 5 M trojuholníkov nemajú automatický náhľad, 3D sa dá načítať ručne.
- Modely s Draco/Meshopt kompresiou majú správne štatistiky, 3D náhľad môže byť prázdny.
- Projekt nepoužíva `@State` (SwiftUI makro), aby sa dal zostaviť aj len s Command Line Tools.
