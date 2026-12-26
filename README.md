# Motorradtouren

Öffentliche Seite zum Ansehen und Abfahren von Motorradtouren: Karte (OpenStreetMap) und
Navigation mit Google Maps Etappe für Etappe ab dem eigenen Standort.

- `index.html`: die Seite
- `tours.json`: die Touren (Strecke als Google-Encoded-Polyline, Wegpunkte, Zwischenstopps)
- `tools/touren.ps1`: Touren pflegen (Windows PowerShell)

Neue Zwischenstopps landen zuerst im Feld `offen` („Noch nicht zugeordnet“) und werden im Bearbeitungsmodus
per Ziehen in eine Etappe gesetzt. Die Seite schickt die Reihenfolge als Auftrag „Anordnen“.
Eine Etappe hat höchstens 10 Punkte, mehr nimmt ein Google-Maps-Link nicht an.

```powershell
.\tools\touren.ps1 -Tour 'https://calimoto.com/de/calimotour/...-tt-XXXX' -Name 'Alpenrunde'
.\tools\touren.ps1 -Stopp 'https://maps.app.goo.gl/...' -TourId XXXX -Name 'Tanken'
.\tools\touren.ps1 -Anordnen XXXX -Plan '{"stopps":[{"key":"...","nach":3}],"offen":[],"weg":[]}'
.\tools\touren.ps1 -Umbenennen XXXX -Name 'Alpenrunde'
.\tools\touren.ps1 -Gruppieren -Plan '{"gruppen":[{"name":"Berlin","touren":["XXXX"]},{"name":"","touren":["YYYY"]}]}'
.\tools\touren.ps1 -Loeschen XXXX
.\tools\touren.ps1 -Liste
```

Danach committen und pushen; GitHub Pages veröffentlicht die Änderung nach ein bis zwei Minuten.
