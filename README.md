# SkyWorld Flight Simulator

A flight sim written by Claude Opus 5.5 in Quartex Pascal.

Runs in the browser and renders with **WebGPU**. No plugins, no installation: the whole world is streamed from public map services.

![SkyWorld](screenshot.png)

## Features

- **Aircraft:** Cessna 172, Robin DR400, Boeing 747 and F/A-18, each with a clickable 3D cockpit
  (switches, radios, levers, moving controls) and baked ambient occlusion
- **Flight model:** aerodynamics, piston and jet engines, propeller, gear, brakes, flaps, trim,
  fuel, electrics, gauge lag and errors, stalls, flutter, over-G, damage, crashes and ditching
- **Autopilot:** HDG, VS, ALT, autothrottle, NAV, ILS (localizer and glideslope)
- **Navigation:** VOR, NDB, ADF, ILS on real runways, radios and OBS, world map and minimap
- **World:** satellite imagery and elevation streamed as tiles, OSM buildings with roof forms
  and facades, trees, roads with traffic and street lights, airports with pavement, markings,
  lights, PAPI and windsocks, night lights, lakes, rivers and an FFT ocean with surf
- **Weather:** live weather and METAR, rain radar, storm cells with lightning and thunder,
  raymarched clouds with shadows, rain and snow, rain on the windows, seasonal snow cover
- **Live traffic:** real aircraft from ADS-B around you
- **ATC**, missions with a mission editor, career with log book, licences and badges, tutorial
- **Audio:** procedural engine, wind, tyre, warning and weather sounds (AudioWorklet)
- **FlightGear import:** loads aircraft from the FlightGear mirrors (JSBSim/YASim FDMs, AC3D models)
- Destructible buildings and trees, birds and murmurations
- Keyboard, mouse, gamepad, joystick (with bindings editor) and touch controls
- Installable as an app (PWA)

## Requirements

A browser with WebGPU: Chrome/Edge 113+, Safari 26+ or Firefox 141+. The app also uses
AudioWorklet, DecompressionStream, OffscreenCanvas and module workers.

## Project layout

```
QTX/
  app.entrypoint.pas   program entry
  app.config.ini       Quartex Pascal project settings
  src/                 the simulator, one unit per module (sw.*.pas)
  index.html, app.css  the app page
  aircraft/, wx/, icons/, *.gz, night_lights.bin   static data
  manifest.webmanifest, sw.js                      PWA manifest and service worker
proxy/
  proxy.php            same-origin proxy for METAR, ADS-B and the IMS snow map
  fgproxy.php          same-origin proxy for the FlightGear aircraft mirrors
```

Some units of note:

| Unit | Contents |
|---|---|
| `sw.main` | application, game loop, UI wiring |
| `sw.plane`, `sw.gauges`, `sw.damage`, `sw.autopilot` | flight model and systems |
| `sw.render.*`, `sw.webgpu` | WebGPU renderer (WGSL shaders as string constants) |
| `sw.terrain.*`, `sw.detail.*`, `sw.airfield.*`, `sw.water.*` | world: terrain, buildings, trees, roads, airports, water |
| `sw.weather`, `sw.storm`, `sw.rain`, `sw.radar`, `sw.snowmap` | weather |
| `sw.aircraft.*` | aircraft specs and 3D models |
| `sw.audio.*` | sound synthesis |
| `sw.fg.*` | FlightGear aircraft import |
| `sw.workers` | worker bootstrap: one `index.js` runs as page, worker or audio worklet |
| `sw.js` | bridge to the JavaScript runtime |

## Building

Open `QTX/` in the Quartex Pascal IDE, compile and run. The output is a single `index.js` next to
`index.html`; the same file is started as the page script, the Web Workers (terrain, detail,
radar, snow, AO bake) and the audio worklet.

Without PHP the app still runs, only METAR, live traffic, the snow map and the FlightGear import
are unavailable. The service worker caches the app (stale while revalidate): after a new build,
reload twice or turn on "Bypass for network" in the DevTools.

## Deployment

Copy the contents of `QTX/` (without `src/`, `forms/` and the `.pas`/`.ini` files) together with
`index.js` and the two PHP files from `proxy/` into one folder on a web server (HTTPS: WebGPU
needs a secure context).
The proxies need PHP 7.4+ with curl. They only build URLs for a fixed list of services and
cache the answers in the temp folder, so they cannot be abused as open proxies.

## Data sources

- Imagery: Esri World Imagery
- Elevation: Terrarium tiles (AWS Open Data)
- Vector data (buildings, roads, land use): OpenStreetMap via OpenFreeMap
- Airports: OurAirports
- Weather: Open-Meteo, aviationweather.gov (METAR), RainViewer (radar), NSIDC IMS snow map
- Live traffic: adsb.lol
- Places: Nominatim
- Aircraft import: FlightGear aircraft collection

Each service has its own terms of use.
