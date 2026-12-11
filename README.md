# AmiCopy – Amiga-Disk-Copier Screen Saver für macOS


![AmiCopy](screenshot.png)
Ein Bildschirmschoner im Layout des Amiga-Kopierers X-Copy (schwarze englische Version):
Metall-Logo mit Nieten-Kästen (Uhr, Datum, Uptime), Steuerleiste GO/STOP mit
MODE / DEF / LIST / START / END / NAME / SIDE / SYNC (DOSCOPY+, 4489),
SOURCE DRIVE / TARGET DRIVES mit vier Laufwerken und Lampen, Spur-Raster
UPPER SIDE / LOWER SIDE (grüne 0 = ok, rote Zahl = Fehler), Lesen / Schreiben /
Verify in Puffer-Blöcken, gelegentliche Lesefehler mit Retry, Meldungsfeld mit
der gerade „kopierten“ Datei und Lauftext.

Dazu kommen echte Geräusche eines Amiga-600-Laufwerks: ein Kopfschritt-Klicken pro Zylinder,
Seek-Geräusche beim Zurückfahren des Kopfes und bei Lesefehlern, das „Klack-Klack“ eines leeren
Laufwerks, Einlegen und Auswerfen der Diskette. Die Aufnahmen stammen von asie
([Amiga 600 floppy drive sounds](https://opengameart.org/content/amiga-600-floppy-drive-sounds),
CC0) und wurden mit `Tools/prepare_sounds.py` zugeschnitten (`Resources/Sounds`).
Ton an/aus und Lautstärke stellst du unter **Optionen…** in den Bildschirmschoner-Einstellungen
ein. Bei mehreren Bildschirmen spielt nur einer den Ton.

Darunter läuft ein echter Systemmonitor im selben Stil:

| Wert | Quelle |
|---|---|
| CPU-Last gesamt, pro Kern, Verlauf | `host_processor_info` |
| RAM belegt (wie Aktivitätsanzeige) | `host_statistics64` |
| CPU / GPU / SSD-Temperatur, Lüfter | SMC (`Tp*/Te*/TC*`, `Tg*/TG*`, `TH*`, `F?Ac`), Fallback IOHID-Sensoren |
| Freier Plattenplatz je Volume | `FileManager` |
| Netzwerk ein/aus | `getifaddrs` |
| Load Average, Prozesse, Uptime, Uhr | `getloadavg`, `proc_listallpids` |

## Bauen

```bash
./build.sh
```

Erzeugt `build/AmiCopy.saver` (Universal: Apple Silicon + Intel, ad-hoc signiert)
und das Testprogramm `build/Preview`.

## Testen ohne Installation

```bash
./build/Preview build/AmiCopy.saver
```

Nur die Laufwerksgeräusche als WAV-Datei erzeugen:

```bash
./build/Preview build/AmiCopy.saver --wav floppy.wav 45
```

## Installieren

```bash
cp -R build/AmiCopy.saver ~/Library/Screen\ Savers/
```

Danach in **Systemeinstellungen → Bildschirmschoner** „AmiCopy“ wählen.

Wenn AmiCopy zwar in der Liste steht, die Auswahl aber nicht greift (die Vorschau
zeigt weiter den alten Bildschirmschoner), hat macOS noch einen veralteten Pfad
gespeichert, etwa nach einem Wechsel zwischen `/Library/Screen Savers` und
`~/Library/Screen Savers`. Dann Systemeinstellungen beenden und die
Hintergrunddienste neu starten:

```bash
killall Wallpaper WallpaperAgent legacyScreenSaver
```

Nach einem Update immer `legacyScreenSaver` beenden, sonst läuft die alte Version weiter.

## Dateien

- `Sources/CopySimulator.swift` – die Kopier-Simulation
- `Sources/SystemMonitor.swift` – Messwerte
- `Sources/FloppySound.swift` – Laufwerksgeräusche (Sample-Player, AVAudioEngine)
- `Sources/AmiCopyView.swift` – ScreenSaverView (480 Zeilen, Pixel-Skalierung, Scanlines)
- `Sources/Renderer.swift` – das Layout
- `Sources/SMC.c`, `Sources/SensorBridge.c` – Temperatur-/Lüfterzugriff (SMC, IOHID)
