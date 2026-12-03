unit sw.weather;

// 1:1 port of NativeJS/src/weather.js
// Weather (port of src/weather.rs): the live state behind the weather panel,
// the wind the aircraft flies through (steady wind growing with height, gusts,
// turbulence, thermals, storm drafts and gust fronts), how far that wind has
// carried the clouds, the storm cells (cumulonimbus, showers, squall lines,
// supercells; sw.storm does what they do up close and their lightning), the
// rain deck (nimbostratus where rain is set), the rain where the aircraft is
// (it wets the windows, sw.rain) and the snow climatology (snow.rs level 1:
// snow line by latitude and day of year, kept within reach of the freezing
// level) the terrain lays its snow from.
// Positions are planet-frame float64 [x, y, z] (sw.geo), speeds m/s.
//
// Live weather: METAR (through sw.proxy) or Open-Meteo (loadLive) and the
// weather radar (sw.radar, applyRadar).
// omitted: see the JS header (moon age, fresh/blowing snow).
//
// Port notes: nullable vectors (deckAt, deckGoal) are empty arrays when null;
// nullable numbers (rainSet, deckGround, freezing, ...) are Variants. The live
// radar cells and the Open-Meteo answer stay JS objects. The free functions
// snowLine / snowCover / snowGlobals / freezingLevel share their names with
// TWeather methods (which hide them inside the class): the class calls the
// *Of versions.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.plane, sw.storm, sw.rain, sw.radar, sw.proxy, sw.icing, sw.orographic;

type
  TPreset = record
    name, &label: String;
    // cover, base m, thickness m, storms, mid-level cloud, haze, wind m/s, gusts
    v: TFloatArray;
    // the rain deck it sets, or null
    rain: Variant;
  end;

  CellKind = class
  public
    const Shower = 'shower'; const Thunder = 'thunder'; const Severe = 'severe'; const Supercell = 'supercell';
  end;

  TSiteFn = procedure(const cen: TVec; dist: Float; h0: Integer);
  TLatLonFn = function(lat, lon: Float): Variant;

  TWeather = class(TStormWx)
  public
    // cloud cover 0..1; cloud layer base and thickness, metres
    clouds, cloudBase, cloudDepth: Float;
    // mid-level cloud (altocumulus to altostratus) 0..1
    alto: Float;
    // aerosol haze, multiple of a clear day's
    haze: Float;
    // wind 10 m above the ground (m/s) and the compass direction it blows from (deg)
    windSpeed, windFrom: Float;
    // gustiness 0..1
    gusts: Float;
    // how far the boundary-layer wind has carried the thermals (planet frame, m)
    thermalOff: TVec;
    // sine of the sun's elevation where the aircraft is (drives the thermals)
    sun: Float;
    // sea-level pressure hPa (live weather)
    qnh: Float;
    live: Boolean;
    liveStation, liveInfo: String;
    showersOnly: Boolean;
    // rain falling where the aircraft is, 0..1
    rain: Float;
    // rain set by hand (slider) or live weather; null = none
    rainSet: Variant;
    // the rain deck now 0..1, its centre (cloud space km, [] = none), the ground under it (m)
    deck: Float;
    deckAt: TVec;
    deckGround: Variant;
    // where to put the rain area next time: [km, bearing deg] or null
    deckPlace: Variant;
    deckPrev: Variant;
    deckFade: Float;
    // live weather: where the deck should stand (cloud space km, [] = round the aircraft)
    deckGoal: TVec;
    deckTau: Float;
    // storm cells placed by hand, cloud space
    placed: TVecArray;
    // storm cells from a weather radar (setLiveCells): JS objects
    liveCells: Variant;
    // where some radar sees (made-up storm cells give way to the real ones there; nil: none), and whether it sees here
    radarCover: TCover;
    radarHere: Boolean;
    radarInfo: String;
    // live weather: where and when it was fetched (JS `liveAt` null: an empty array), the report as sent
    liveAt: TVec;
    liveTime: Float;
    liveRaw: String;
    lightning: TLightning;
    _lightningCbs: Variant;
    // freezing level (m above sea level) from the real weather; null with hand-set weather
    freezing: Variant;
    // where snow lies: 'auto', 'off', 'always'
    snowMode: String;
    doy: Float;
    lat: Float;
    snowNow: Float;
    glass: TGlass;
    time: Float;
    _dt: Float;
    // optional (latRad, lonRad) -> ground height m (JS function or null)
    groundAt: Variant;
    // the ground's shape along the wind (sw.orographic; it reads groundAt(lat, lon) -> height), and its effect now
    oro: TOrography;
    oroNow: TOro;
    // the air's relative humidity 0..1 when known (else undefined: icing guesses from the cloud)
    humidity: Variant;
    // listeners called after a change from outside the UI (JS functions)
    onChange: Variant;

    constructor Create(aclouds: Float = 0.45);
    procedure changed;
    // Call fn(distanceM, pos, info) for each lightning flash; returns a remover (JS function).
    function onLightning(fn: Variant): Variant;
    function preset(const name: String): Boolean;
    function presetName: Variant;
    function deckLayer: TVec;
    function base: Float; override;
    function depth: Float;
    function altoHeight: Float;
    class function deckAxes(const c: TVec): TVecArray; static;
    function deckArea(const pos: TVec): Float;
    function deckRadius: Float;
    function deckRain(const pos: TVec): Float;
    function deckShade(const pos: TVec): Float;
    function rainAt(const pos: TVec; agl: Float): Float; overload;
    function rainAt(const pos: TVec; agl, t: Float): Float; overload;
    function shadeAt(const pos: TVec): Float;
    procedure stepDeck(dt: Float; const pos: TVec; ground: Variant);
    procedure deckMoved(const pos: TVec);
    function deckGlobals: TFloatArray;
    function cloudCeiling: Float;
    procedure setLiveCells(cells: Variant; jump: Boolean = false);
    procedure stepLive(dt: Float);
    procedure placeStorm(const pos: TVec; distKm, bearing: Float; radKm: Float = 8; kind: String = '');
    procedure placeSquall(const pos: TVec; distKm, bearing: Float; lenKm: Float = 100);
    procedure clearPlaced;
    procedure stormField(const pos: TVec; heading: Float);
    function stormCells(const cam: TVec): TVecArray;
    function visibilityKm: Float;
    function overcast: Float;
    function steady(const pos: TVec; agl: Float): TVec; override;
    function &at(const pos: TVec; agl, t: Float): TVec;
    function wind(const pos: TVec; agl: Float): TVec; overload;
    function wind(const pos: TVec; agl, t: Float): TVec; overload;
    procedure advance(dt: Float; const cam: TVec); overload;
    procedure advance(dt: Float; const cam, sunDir: TVec); overload;
    procedure strike(akind: String = 'ground'; km: Float = 3; bearing: Float = 0; inS: Float = 0.2);
    function convection: Float;
    // How stable the air is, 0 (convective, or stirred by a strong wind) .. 1 (a calm clear night) (weather.rs stability).
    function stability: Float; override;
    function windSpeedNow: Float; override;
    function mixedTop: Float;
    function thermal(const pos: TVec; agl, t: Float): Float;
    function air(const pos: TVec; agl, t: Float; water: Boolean = false): TAir;
    function applyTo(plane: TPlane; agl, t: Float; water: Boolean = false): TAir;
    function freezingLevel: Float; overload;
    function freezingLevel(latDeg, adoy: Float): Float; overload;
    function snowLine: Variant; overload;
    function snowLine(latDeg, adoy: Float): Variant; overload;
    function snowGlobals: TFloatArray; overload;
    function snowGlobals(latDeg, adoy: Float): TFloatArray; overload;
    function snowCover(alt: Float; cosSlope: Float = 1; poleward: Float = 0): Float; overload;
    function snowCover(alt, cosSlope, poleward, latDeg, adoy: Float): Float; overload;
    function snowShareAt(alt: Float): Float; overload;
    function snowShareAt(alt, latDeg, adoy: Float): Float; overload;
    function summary: String;
    // Live weather from Open-Meteo: a Promise of this weather (as a Variant).
    function loadLive(lat, lon: Float): Variant;
    procedure applyLive(t: Variant);
    // A new radar picture (sw.radar analyse, with its time in Unix seconds), or
    // null when there is none now (livewx.rs apply_radar). jump: show it as it is.
    procedure applyRadar(r: Variant; jump: Boolean = false);
    // Hand-set weather: no radar.
    procedure clearRadar;
  end;

function PRESETS: array of TPreset;
function parseCellKind(s: Variant): String;
function STORM_TOP: Float;
function STORM_OVERSHOOT: Float;
function SUPER_TOP: Float;
function SUPER_OVERSHOOT: Float;
function SUPER_R: Float;
const MAX_STORMS = 16;
function DECK_R: Float;
function DECK_RAG: Float;
function SQUALL_R: Float;
// u32 hash (weather.rs shash).
function shash(x: Integer): Integer;
function hazeFor(visKm: Variant; foggy: Boolean): Float;
function freezingFor(freezing: Variant; elev: Float; snow: Variant): Variant;
function fromOpenMeteo(j: Variant): Variant;
// The nearest METAR station's latest report within STATION_KM is used (livewx.rs metar).
const STATION_KM = 60;
// great-circle distance (km) between two points in degrees (JS `distKm`; sw.radar has a distKm of two points)
function distKmLL(lat1, lon1, lat2, lon2: Float): Float;
// The report nearest to lat/lon within STATION_KM, or null.
function nearestMetar(list: Variant; lat, lon: Float): Variant;
// "6+", "1/2", "1 1/2" statute miles (livewx.rs sm), or null.
function statuteMiles(s: Variant): Variant;
// What falls, from a METAR's present weather ("-SHRA BR", "+TSRA", "DZ") (livewx.rs precip).
function metarPrecip(wx: Variant): Variant;
// A METAR (aviationweather.gov's JSON) as weather settings (livewx.rs from_metar).
function fromMetar(m: Variant): Variant;
function SNOW_BAND: Float;
function SNOW_ASPECT: Float;
function SNOW_HOLD_COS: Float;
function SNOW_SLIDE_COS: Float;
function season(doy: Float): Float;
function climateLine(lat, doy: Float): Float;
function freezingLevel(tempC, elevM: Float): Float;
function snowLine(const mode: String; lat, doy: Float; freezing: Variant): Variant;
function snowCover(alt, cosSlope, poleward, line: Float): Float;
function snowGlobals(const mode: String; lat, doy: Float; freezing: Variant): TFloatArray;
function snowShare(alt, freezing: Float): Float;
function freezingGuess(const mode: String; lat, doy: Float): Float;
function realClock: TVec;
function clockAt(secs: Float): TVec;
function solarHour(utcHours, lonRad: Float): Float;
function compass(deg: Float): String;

implementation

function D2R: Float; begin result := PI / 180; end;
function fract(x: Float): Float; begin result := x - MathFloor(x); end;
function clampW(x, a, b: Float): Float;
begin
  if x < a then result := a else if x > b then result := b else result := x;
end;

function pr(const name, lbl: String; c, b, t, s, al, hz, w, g: Float): TPreset; overload;
begin
  result.name := name; result.&label := lbl; result.v := [c, b, t, s, al, hz, w, g]; result.rain := JNull;
end;

function pr(const name, lbl: String; c, b, t, s, al, hz, w, g, rn: Float): TPreset; overload;
begin
  result := pr(name, lbl, c, b, t, s, al, hz, w, g);
  result.rain := rn;
end;

function PRESETS: array of TPreset;
begin
  result := [
    pr('clear', 'Klar', 0.05, 1500, 4500, 0.0, 0.0, 0.6, 2.0, 0.0),
    pr('few', 'Wenige (FEW)', 0.3, 1400, 2200, 0.0, 0.1, 0.9, 3.0, 0.1),
    pr('fair', 'Heiter', 0.45, 1500, 4500, 0.2, 0.25, 1.0, 4.0, 0.15),
    pr('scattered', 'Aufgelockert (SCT)', 0.5, 1200, 2500, 0.1, 0.2, 1.1, 5.0, 0.2),
    pr('broken', 'Durchbrochen (BKN)', 0.75, 1000, 2400, 0.1, 0.45, 1.6, 6.0, 0.25),
    pr('overcast', 'Bedeckt (OVC)', 0.95, 800, 2500, 0.0, 0.7, 3.0, 7.0, 0.3),
    pr('hazy', 'Dunstig', 0.2, 1800, 3000, 0.0, 0.2, 8.0, 2.0, 0.05),
    pr('windy', 'Windig', 0.55, 1200, 4000, 0.1, 0.35, 1.5, 14.0, 0.7),
    pr('storms', 'Gewitterlage', 0.6, 1300, 5000, 0.85, 0.5, 1.4, 9.0, 0.5),
    pr('rain', 'Landregen', 0.9, 700, 2500, 0.0, 0.8, 4.0, 7.0, 0.3, 0.6)
  ];
end;

function parseCellKind(s: Variant): String;
begin
  var k: String := Variant(JStr(s)).trim().toLowerCase();
  if (k = 'shower') or (k = 'showers') or (k = 'sh') or (k = 'cu') or (k = 'tcu') then exit(CellKind.Shower);
  if (k = 'thunder') or (k = 'ts') or (k = 'ordinary') or (k = 'storm') then exit(CellKind.Thunder);
  if (k = 'severe') or (k = 'cb') then exit(CellKind.Severe);
  if (k = 'supercell') or (k = 'super') or (k = 'sc') then exit(CellKind.Supercell);
  result := '';
end;

function STORM_TOP: Float; begin result := 11500.0; end;
function STORM_OVERSHOOT: Float; begin result := 1800.0; end;
function SUPER_TOP: Float; begin result := STORM_TOP + 400.0; end;
function SUPER_OVERSHOOT: Float; begin result := 2400.0; end;
function SUPER_R: Float; begin result := 14.0; end;
function DECK_R: Float; begin result := 45.0; end;
function DECK_EDGE: Float; begin result := 10.0; end;
function DECK_GONE: Float; begin result := 26.0; end;
function DECK_RAG: Float; begin result := 320.0; end;
const STORM_GRID = 52;
const SQUALL_GRID = 400;
function SQUALL_R: Float; begin result := 9.5; end;
function SUPER_P: Float; begin result := 0.01; end;
function SUPER_CLEAR: Float; begin result := 68.0; end;
function STORM_RANGE: Float; begin result := 300.0; end;
function LIVE_FADE: Float; begin result := 35.0; end;
function LIVE_GLIDE: Float; begin result := 50.0; end;

function shash(x: Integer): Integer;
begin
  var h := ToU32(Imul(ToI32(x), 747796405) + 2891336453);
  h := ToU32(Imul(ToU32(Shr32(h, (Shr32(h, 28) + 4) and 31) xor h), 277803737));
  result := ToU32(Shr32(h, 22) xor h);
end;

function hunit(h: Integer): Float;
begin
  result := (h and $ffff) / 65535;
end;

// Smooth 0..1 value noise over a 3D lattice, for where storms cluster.
function valueNoise(const p: TVec): Float;
begin
  var cx := Floor(p[0]); var cy := Floor(p[1]); var cz := Floor(p[2]);
  var fv: TVec := [];
  var d: TVec := [p[0] - cx, p[1] - cy, p[2] - cz];
  for var q in d do fv.Add(q * q * (3 - 2 * q));
  var at := function (i, j, k: Integer): Float
    begin
      result := hunit(shash(ToU32(Imul(cx + i, 73856093) xor Imul(cy + j, 19349663) xor Imul(cz + k, 83492791))));
    end;
  var lrp := function (a, b, t: Float): Float begin result := a + (b - a) * t; end;
  var x00 := lrp(at(0, 0, 0), at(1, 0, 0), fv[0]);
  var x10 := lrp(at(0, 1, 0), at(1, 1, 0), fv[0]);
  var x01 := lrp(at(0, 0, 1), at(1, 0, 1), fv[0]);
  var x11 := lrp(at(0, 1, 1), at(1, 1, 1), fv[0]);
  result := lrp(lrp(x00, x10, fv[1]), lrp(x01, x11, fv[1]), fv[2]);
end;

// A supercell for the shaders, centre cen (cloud space km), radius km, on 0..1 grown in.
function superCell(const cen: TVec; rad, on, seed: Float): TFloatArray;
begin
  var s := smoothstep(0.5, 1, on);
  var age := Min(2 * on, 1) + s;
  result := [cen[0], cen[1], cen[2], rad, age, STORM_TOP + (SUPER_TOP - STORM_TOP) * s, STORM_OVERSHOOT * 0.6 + (SUPER_OVERSHOOT - STORM_OVERSHOOT * 0.6) * s, seed];
end;

// A shower cell's anvil height for its tower to top out at `top` at maturity `age`.
function showerAnvil(base, top, age: Float): Float;
begin
  top := Max(top, base + 2200);
  result := base + (top - base) / stormTopShare(age);
end;

// A squall line: length (km) in the 8th value's whole part, the seed its fraction.
function squallCell(const cen: TVec; rad, lenKm, age, top, seed: Float): TFloatArray;
begin
  var over := STORM_OVERSHOOT * 0.8 * smoothstep(0.6, 0.95, age);
  var len := Max(MathRound(lenKm), 1);
  result := [cen[0], cen[1], cen[2], rad, age, top, over, len + clampW(seed, 0, 0.999)];
end;

type
  TFace = record
    face: Integer;
    u, v: TVec;
  end;

function FACE_N: TVecArray;
begin
  result := [v3(1, 0, 0), v3(-1, 0, 0), v3(0, 1, 0), v3(0, -1, 0), v3(0, 0, 1), v3(0, 0, -1)];
end;

// The cube face whose direction dominates q, and its in-plane axes.
function cubeFace(const q: TVec): TFace;
begin
  var ax := Abs(q[0]); var ay := Abs(q[1]); var az := Abs(q[2]);
  if (ax >= ay) and (ax >= az) then
  begin
    if q[0] < 0 then result.face := 1 else result.face := 0;
    result.u := [0.0, 1.0, 0.0]; result.v := [0.0, 0.0, 1.0];
    exit;
  end;
  if ay >= az then
  begin
    if q[1] < 0 then result.face := 3 else result.face := 2;
    result.u := [0.0, 0.0, 1.0]; result.v := [1.0, 0.0, 0.0];
    exit;
  end;
  if q[2] < 0 then result.face := 5 else result.face := 4;
  result.u := [1.0, 0.0, 0.0]; result.v := [0.0, 1.0, 0.0];
end;

// Candidate sites on a jittered grid (km) on each cube face within range of q (cloud space).
procedure sites(const q: TVec; grid: Integer; range: Float; f: TSiteFn);
begin
  var reach := Ceil(range / grid) + 1;
  var qn := normalize(q);
  var fns := FACE_N;
  for var face := 0 to 5 do
  begin
    var n := fns[face];
    if dot(qn, n) < 0.45 then continue;
    var cf := cubeFace(n);
    var u := cf.u; var v := cf.v;
    var k := 6371 / dot(q, n) / grid;
    var gx := dot(q, u) * k; var gy := dot(q, v) * k;
    var salt := 0;
    if grid <> STORM_GRID then salt := Imul(grid, ToI32(2654435761));
    for var j := -reach to reach do
      for var i := -reach to reach do
      begin
        var cx := Floor(gx) + i; var cy := Floor(gy) + j;
        var h0 := shash(ToU32(Imul(cx, 73856093) xor Imul(cy, 19349663) xor Imul(face, 83492791) xor salt));
        var h1 := shash(h0);
        var cgx := (cx + 0.2 + 0.6 * hunit(h1)) * grid; var cgy := (cy + 0.2 + 0.6 * hunit(Shr32(h1, 16))) * grid;
        var c: TVec := [n[0] * 6371 + u[0] * cgx + v[0] * cgy, n[1] * 6371 + u[1] * cgx + v[1] * cgy, n[2] * 6371 + u[2] * cgx + v[2] * cgy];
        var cen := scale(normalize(c), 6371);
        if cubeFace(cen).face <> face then continue;
        var dist := vlength(sw.math.sub(cen, q));
        if dist <= range then f(cen, dist, h0);
      end;
  end;
end;

{ TWeather }

constructor TWeather.Create(aclouds: Float = 0.45);
begin
  clouds := aclouds;
  cloudBase := 1500;
  cloudDepth := 4500;
  storms := 0.2;
  alto := 0.25;
  haze := 1.0;
  windSpeed := 4.0;
  windFrom := 248.0;
  gusts := 0.15;
  cloudOff := [0.0, 0.0, 0.0];
  thermalOff := [0.0, 0.0, 0.0];
  sun := 0.5;
  qnh := 1013.25;
  live := false;
  liveStation := '';
  liveInfo := '';
  showersOnly := false;
  rain := 0;
  rainSet := JNull;
  deck := 0;
  deckAt := [];
  deckGround := JNull;
  deckPlace := JNull;
  deckPrev := JNull;
  deckFade := 0;
  deckGoal := [];
  deckTau := 6;
  cells := [];
  placed := [];
  liveCells := NewArr;
  radarCover := nil;
  radarHere := false;
  radarInfo := '';
  liveAt := [];
  liveTime := 0;
  liveRaw := '';
  lightning := TLightning.Create;
  _lightningCbs := NewArr;
  freezing := JNull;
  snowMode := 'auto';
  doy := realClock[1];
  lat := 50;
  snowNow := 0;
  glass := TGlass.Create(0);
  time := 0;
  _dt := 0;
  groundAt := JNull;
  oro := TOrography.Create;
  oroNow := nil;
  humidity := Undefined;
  onChange := NewArr;
end;

procedure TWeather.changed;
begin
  var me: Variant;
  asm @me = @Self; end;
  for var i := 0 to ArrLen(onChange) - 1 do CallFn(onChange[i], me);
end;

function TWeather.onLightning(fn: Variant): Variant;
begin
  _lightningCbs.push(fn);
  var me := Self;
  var rm: procedure := procedure
    begin
      me._lightningCbs := me._lightningCbs.filter(lambda (f: Variant): Boolean => not SameValue(f, fn));
    end;
  asm @result = @rm; end;
end;

// s.replace(/s$/, '')
function stripS(const s: String): String;
begin
  if Truthy(Variant(s).endsWith('s')) then result := Variant(s).slice(0, -1) else result := s;
end;

function TWeather.preset(const name: String): Boolean;
begin
  var lname: String := Variant(name).toLowerCase();
  var n := stripS(lname);
  var ps := PRESETS;
  var found := -1;
  for var i := 0 to ps.Length - 1 do
  begin
    var q := ps[i];
    var qn := stripS(q.name);
    if (q.name = lname) or (qn = n) or (Variant(q.&label).toLowerCase() = lname) then
    begin
      found := i;
      break;
    end;
  end;
  if found < 0 then exit(false);
  var p := ps[found];
  clouds := p.v[0]; cloudBase := p.v[1]; cloudDepth := p.v[2]; storms := p.v[3];
  alto := p.v[4]; haze := p.v[5]; windSpeed := p.v[6]; gusts := p.v[7];
  rainSet := p.rain;
  live := false;
  clearRadar;
  showersOnly := false;
  freezing := JNull;
  changed;
  result := true;
end;

function TWeather.presetName: Variant;
begin
  for var p in PRESETS do
    if (Abs(p.v[0] - clouds) < 1e-3) and (p.v[1] = cloudBase) and (p.v[2] = cloudDepth) and (Abs(p.v[5] - haze) < 1e-3)
      and (Abs(p.v[6] - windSpeed) < 1e-3) and SameValue(p.rain, rainSet) then exit(p.name);
  result := JNull;
end;

// ------------------------------------------------------------ rain deck

function TWeather.deckLayer: TVec;
begin
  if (deck <= 0) or (deckAt.Length = 0) then begin result := []; exit; end; // (exit([]) returns null)
  var r := deck;
  var b := JNum(Coalesce(deckGround, 0)) + 1100 + (450 - 1100) * r;
  result := [b, b + 1800 + 1600 * r];
end;

function TWeather.base: Float;
begin
  var d := deckLayer;
  if d.Length > 0 then result := Min(cloudBase, d[0] - DECK_RAG) else result := cloudBase;
end;

function TWeather.depth: Float;
begin
  var top := cloudBase + cloudDepth;
  var d := deckLayer;
  if d.Length > 0 then result := Max(top, d[1] + 100) - base else result := top - base;
end;

function TWeather.altoHeight: Float;
begin
  result := Max(4800, base + 0.4 * depth + 800);
end;

class function TWeather.deckAxes(const c: TVec): TVecArray;
begin
  var cn := normalize(c);
  var a: TVec;
  if Abs(cn[2]) > 0.9 then a := [1.0, 0.0, 0.0] else a := [0.0, 0.0, 1.0];
  var ax := normalize([cn[1] * a[2] - cn[2] * a[1], cn[2] * a[0] - cn[0] * a[2], cn[0] * a[1] - cn[1] * a[0]]);
  result := [ax, v3(cn[1] * ax[2] - cn[2] * ax[1], cn[2] * ax[0] - cn[0] * ax[2], cn[0] * ax[1] - cn[1] * ax[0])];
end;

function TWeather.deckArea(const pos: TVec): Float;
begin
  var c := deckAt;
  if (c.Length = 0) or (deck <= 0) then exit(0);
  var un := normalize(pos);
  var d: TVec := [un[0] * 6371 + cloudOff[0] / 1000 - c[0], un[1] * 6371 + cloudOff[1] / 1000 - c[1], un[2] * 6371 + cloudOff[2] / 1000 - c[2]];
  var axs := deckAxes(c);
  var x := dot(d, axs[0]); var y := dot(d, axs[1]);
  var wob := 9 * Sin(0.083 * x + 1.7 * Sin(0.051 * y)) + 6 * Sin(0.13 * y + 0.9 + 0.8 * Sin(0.07 * x));
  var r := deckRadius;
  result := smoothstep(r, r - DECK_EDGE, Hypot2(x, y) + wob);
end;

function TWeather.deckRadius: Float;
begin
  result := -DECK_GONE + (DECK_R + DECK_GONE) * deckFade;
end;

function TWeather.deckRain(const pos: TVec): Float;
begin
  var l := deckLayer;
  if l.Length = 0 then exit(0);
  var a := deckArea(pos);
  if a <= 0 then exit(0);
  var b := l[0]; var top := l[1];
  var d := top - b;
  var alt := vlength(pos) - R;
  var v := (1 - 0.5 * smoothstep(b, top, alt)) * (1 - smoothstep(top - 0.25 * d, top - 0.12 * d, alt));
  result := deck * smoothstep(0.3, 0.8, a) * v;
end;

function TWeather.deckShade(const pos: TVec): Float;
begin
  var l := deckLayer;
  if l.Length = 0 then exit(0);
  var alt := vlength(pos) - R;
  var b := l[0]; var top := l[1];
  result := (0.6 + 0.4 * deck) * deckArea(pos) * (1 - smoothstep(b, top - 0.15 * (top - b), alt));
end;

function TWeather.rainAt(const pos: TVec; agl: Float): Float;
begin
  result := rainAt(pos, agl, time);
end;

function TWeather.rainAt(const pos: TVec; agl, t: Float): Float;
begin
  result := Min(Max(deckRain(pos), local(Self, pos, agl, t).rain), 1);
end;

function TWeather.shadeAt(const pos: TVec): Float;
begin
  result := Max(deckShade(pos), shade(Self, pos));
end;

procedure TWeather.stepDeck(dt: Float; const pos: TVec; ground: Variant);
begin
  var target := JNum(Coalesce(rainSet, 0));
  var fadeTime := 2.5 * deckTau;
  if (deckGoal.Length > 0) and (deckAt.Length > 0) then
  begin
    var g := deckGoal; var at := deckAt;
    if vlength(sw.math.sub(g, at)) > 35 then target := 0
    else deckAt := add(at, scale(sw.math.sub(g, at), Min(dt / LIVE_GLIDE, 1)));
  end;
  if (not IsNullish(ground)) and IsFiniteJS(ground) then
  begin
    if IsNullish(deckGround) then deckGround := ground
    else deckGround := JNum(deckGround) + (JNum(ground) - JNum(deckGround)) * Min(dt / 90, 1);
  end;
  var moved := not SameValue(deckPrev, rainSet);
  deckPrev := rainSet;
  if (target > 0) and ((deckAt.Length = 0) or (moved and (deckGoal.Length = 0) and (deckArea(pos) < 0.5))) then
  begin
    if deckGoal.Length > 0 then
    begin
      deckAt := deckGoal;
      if (deck <= 0) and (dt <= 0) then
      begin
        deck := target;
        deckFade := 1;
      end;
      deck := deck + (target - deck) * Min(dt / deckTau, 1);
      deckFade := Min(deckFade + dt / fadeTime, 1);
      exit;
    end;
    var p: TVec;
    if Truthy(deckPlace) then
    begin
      var km := JNum(deckPlace[0]); var bearing := JNum(deckPlace[1]);
      deckPlace := JNull;
      var en := enu(pos);
      var e := en[0]; var n := en[1]; var up := en[2];
      var b := bearing * D2R; var a := km / 6371;
      p := add(scale(up, Cos(a)), scale(add(scale(e, Sin(b)), scale(n, Cos(b))), Sin(a)));
    end else p := normalize(pos);
    deckAt := add(scale(p, 6371), scale(cloudOff, 1 / 1000));
    if deck <= 0 then deck := target;
    if dt <= 0 then deckFade := 1;
  end;
  if deckAt.Length = 0 then exit;
  if target > 0 then
  begin
    deck := deck + (target - deck) * Min(dt / deckTau, 1);
    deckFade := Min(deckFade + dt / fadeTime, 1);
  end else
  begin
    deckFade := deckFade - dt / fadeTime;
    if deckFade <= 0 then
    begin
      deck := 0;
      deckAt := [];
      deckFade := 0;
    end;
  end;
end;

procedure TWeather.deckMoved(const pos: TVec);
begin
  if (deckAt.Length > 0) and (deckArea(pos) < 0.5) then
  begin
    deckAt := [];
    deckGround := JNull;
  end;
end;

function TWeather.deckGlobals: TFloatArray;
begin
  var l := deckLayer;
  result := [];
  if (deckAt.Length = 0) or (l.Length = 0) then
  begin
    for var i := 0 to 15 do result.Add(0);
    exit;
  end;
  var c := deckAt;
  var axs := deckAxes(c);
  var ax := axs[0]; var ay := axs[1];
  result := [c[0], c[1], c[2], deck, ax[0], ax[1], ax[2], l[0], ay[0], ay[1], ay[2], l[1], 0.6 + 0.4 * deck, Max(cloudBase - base, 0), DECK_RAG, deckRadius];
end;

function TWeather.cloudCeiling: Float;
begin
  var top := base + depth;
  if (storms > 0) or (placed.Length > 0) or (ArrLen(liveCells) > 0) then exit(Max(Max(top, STORM_TOP + 700 + STORM_OVERSHOOT + 300), top + 1500));
  result := top;
end;

// ------------------------------------------------------------ storm cells

procedure TWeather.setLiveCells(cells: Variant; jump: Boolean = false);
begin
  if jump then liveCells := NewArr;
  var nl := ArrLen(liveCells);
  var used: array of Boolean := [];
  for var i := 0 to nl - 1 do used.Add(false);
  var order := NewArr;
  for var i := 0 to ArrLen(cells) - 1 do order.push(i);
  order.sort(lambda (a, b: Variant): Float => JNum(cells[b][1]) - JNum(cells[a][1]));
  var fresh := NewArr;
  for var oi := 0 to ArrLen(order) - 1 do
  begin
    var cv := cells[order[oi]];
    var p := TVec(cv[0]); var rad := JNum(cv[1]); var age := JNum(cv[2]);
    var len := JNum(Coalesce(cv[3], 0));
    var best := -1; var bd := Inf;
    for var i := 0 to nl - 1 do
    begin
      var c := liveCells[i];
      if used[i] or (not Truthy(c.alive)) or ((JNum(c.lenGoal) > 0) <> (len > 0)) then continue;
      var d := vlength(sw.math.sub(TVec(c.goal), p));
      if (d < Max(1.3 * (rad + JNum(c.radGoal)) + 0.3 * len, 10)) and (d < bd) then
      begin
        best := i;
        bd := d;
      end;
    end;
    if best >= 0 then
    begin
      used[best] := true;
      var c := liveCells[best];
      c.goal := p; c.radGoal := rad; c.ageGoal := age; c.lenGoal := len;
    end else
    begin
      var hx: Integer;
      asm @hx = ((@p)[0] * 37 | 0) ^ Math.imul((@p)[1] * 41 | 0, 19349663) ^ Math.imul((@p)[2] * 43 | 0, 83492791); end;
      var h := shash(hx);
      var c := NewObj;
      c.at := p; c.goal := p; c.rad := rad; c.radGoal := rad; c.age := age; c.ageGoal := age;
      if jump then c.on := 1 else c.on := 0;
      c.alive := true;
      c.seed := hunit(h) * 0.999;
      c.top := STORM_TOP + 700 * (hunit(Shr32(h, 16)) * 2 - 1);
      c.len := len; c.lenGoal := len;
      fresh.push(c);
    end;
  end;
  for var i := 0 to nl - 1 do
    liveCells[i].alive := Truthy(liveCells[i].alive) and used[i];
  for var i := 0 to ArrLen(fresh) - 1 do liveCells.push(fresh[i]);
end;

procedure TWeather.stepLive(dt: Float);
begin
  var kf: Float := 1; var kg: Float := 1;
  if dt > 0 then
  begin
    kf := 1 - Exp(-dt / LIVE_FADE);
    kg := 1 - Exp(-dt / LIVE_GLIDE);
  end;
  for var i := 0 to ArrLen(liveCells) - 1 do
  begin
    var c := liveCells[i];
    var tgt: Float := 0;
    if Truthy(c.alive) then tgt := 1;
    c.on := clampW(JNum(c.on) + (tgt - JNum(c.on)) * kf + (tgt * 2 - 1) * 0.002 * Max(dt, 0), 0, 1);
    c.at := add(TVec(c.at), scale(sw.math.sub(TVec(c.goal), TVec(c.at)), kg));
    c.rad := JNum(c.rad) + (JNum(c.radGoal) - JNum(c.rad)) * kg;
    c.age := JNum(c.age) + (JNum(c.ageGoal) - JNum(c.age)) * kg;
    c.len := JNum(c.len) + (JNum(c.lenGoal) - JNum(c.len)) * kg;
  end;
  liveCells := liveCells.filter(lambda (c: Variant): Boolean => Truthy(c.alive) or (JNum(c.on) > 0));
end;

procedure TWeather.placeStorm(const pos: TVec; distKm, bearing: Float; radKm: Float = 8; kind: String = '');
begin
  var en := enu(pos);
  var e := en[0]; var n := en[1]; var up := en[2];
  var b := bearing * D2R;
  var dir := add(scale(e, Sin(b)), scale(n, Cos(b)));
  var a := distKm / 6371;
  var p := add(scale(up, Cos(a)), scale(dir, Sin(a)));
  var cen := scale(normalize(add(scale(p, 6371), scale(cloudOff, 1 / 1000))), 6371);
  var size := smoothstep(4, 12, radKm);
  var seed := fract(0.37 + distKm * 0.1373 + bearing * 0.0619 + radKm * 0.271);
  if kind = CellKind.Supercell then
  begin
    placed.Add(superCell(cen, radKm, 1, seed));
    exit;
  end;
  var age, top, over: Float;
  if kind = CellKind.Shower then
  begin
    age := 0.3; top := showerAnvil(base, 6000, 0.3); over := 0;
  end else if kind = CellKind.Thunder then
  begin
    age := 0.75; top := STORM_TOP; over := 0.4 * STORM_OVERSHOOT * size;
  end else
  begin
    age := 1; top := STORM_TOP + 500; over := 600 + (STORM_OVERSHOOT - 600) * size;
  end;
  var cell: TFloatArray := [cen[0], cen[1], cen[2], radKm, age, top, over, seed];
  placed.Add(cell);
end;

procedure TWeather.placeSquall(const pos: TVec; distKm, bearing: Float; lenKm: Float = 100);
begin
  var en := enu(pos);
  var e := en[0]; var n := en[1]; var up := en[2];
  var b := bearing * D2R;
  var dir := add(scale(e, Sin(b)), scale(n, Cos(b)));
  var a := (distKm + SHELF_F * SQUALL_R) / 6371;
  var p := add(scale(up, Cos(a)), scale(dir, Sin(a)));
  var cen := scale(normalize(add(scale(p, 6371), scale(cloudOff, 1 / 1000))), 6371);
  var seed := fract(0.37 + distKm * 0.1373 + bearing * 0.0619 + lenKm * 0.271) * 0.999;
  placed.Add(squallCell(cen, SQUALL_R, lenKm, 1, STORM_TOP + 300, seed));
end;

procedure TWeather.clearPlaced;
begin
  placed := [];
end;

procedure TWeather.stormField(const pos: TVec; heading: Float);
begin
  preset('storms');
  placeStorm(pos, 26, heading, 10.5);
  placeStorm(pos, 46, heading + 48, 9);
  placeStorm(pos, 58, heading - 40, 12.5);
  placeStorm(pos, 72, heading + 140, 8.5);
  placeStorm(pos, 90, heading - 115, 10.5);
end;

function distCell(d: Float; const c: TFloatArray): Variant;
begin
  result := Arr([d, c]);
end;

function TWeather.stormCells(const cam: TVec): TVecArray;
begin
  var outv := NewArr;
  var q := add(scale(normalize(cam), 6371), scale(cloudOff, 1 / 1000));
  var bs := base;
  for var li := 0 to ArrLen(liveCells) - 1 do
  begin
    var c := liveCells[li];
    var cat := TVec(c.at);
    var dist := vlength(sw.math.sub(cat, q));
    var con := JNum(c.on);
    if (con <= 0) or (dist > STORM_RANGE) then continue;
    var rad := JNum(c.rad) * (0.6 + 0.4 * con);
    var age := JNum(c.age) * con;
    var clen := JNum(c.len);
    if clen > 0 then
    begin
      outv.push(distCell(Max(dist - 0.5 * clen, 0), squallCell(cat, rad, clen * (0.6 + 0.4 * con), Max(age, 0.9 * con), JNum(c.top), JNum(c.seed))));
      continue;
    end;
    if JNum(c.age) > 1 then
    begin
      outv.push(distCell(dist, superCell(cat, rad, 0.5 * age, JNum(c.seed))));
      continue;
    end;
    var shower := (JNum(c.age) < 0.4) or (live and showersOnly and (JNum(c.age) < 0.8));
    var top := JNum(c.top);
    if shower then
    begin
      age := Min(age, 0.35);
      top := showerAnvil(bs, 4500 + 2500 * JNum(c.seed), age);
    end;
    var over := STORM_OVERSHOOT * (0.25 + 0.75 * smoothstep(4.5, 13, rad)) * smoothstep(0.6, 0.95, age);
    var cell: TFloatArray := [cat[0], cat[1], cat[2], rad, age, top, over, JNum(c.seed)];
    outv.push(distCell(dist, cell));
  end;
  var st := storms;
  var probAmount := (0.19 + 0.39 * st) * Min(st * 8, 1) * smoothstep(0.12, 0.45, clouds);
  var pShower: Float;
  if live and showersOnly then pShower := 1 else pShower := clampW(0.95 - 0.85 * st * Sqrt(st), 0.1, 0.95);
  var me := Self;
  var finish := function: TVecArray
    begin
      outv.sort(lambda (a, b: Variant): Float => JNum(a[0]) - JNum(b[0]));
      result := [];
      for var pc in me.placed do result.Add(pc);
      for var i := 0 to ArrLen(outv) - 1 do result.Add(TFloatArray(outv[i][1]));
      if result.Length > MAX_STORMS then result := result.Copy(0, MAX_STORMS);
    end;
  if probAmount <= 0 then exit(finish());
  // where a weather radar sees, its cells stand instead of made-up ones (fading across the edge of its coverage)
  var seen := function (const cen: TVec): Float
    begin
      if not Assigned(me.radarCover) then exit(0);
      var ll := posToLla(sw.math.sub(cen, scale(me.cloudOff, 1 / 1000)));
      result := me.radarCover.&at(ll[0] / D2R, ll[1] / D2R);
    end;
  var lines := NewArr;
  var noThunder: Float := 1;
  if live and showersOnly then noThunder := 0;
  var pLine := 0.4 * smoothstep(0.55, 0.95, st) * smoothstep(0.3, 0.5, clouds) * noThunder;
  if pLine > 0 then
    sites(q, SQUALL_GRID, STORM_RANGE + 75, procedure (const cen: TVec; dist: Float; h0: Integer)
      begin
        var on := smoothstep(hunit(h0) - 0.04, hunit(h0) + 0.04, pLine) * (1 - seen(cen));
        if on <= 0 then exit;
        var h1 := shash(ToU32(h0 xor $27d4eb2d));
        var len := (70 + 80 * hunit(h1)) * (0.6 + 0.4 * on);
        var rad := (SQUALL_R - 1.2 + 2.4 * hunit(Shr32(h1, 16))) * (0.6 + 0.4 * on);
        var h2 := shash(h1);
        var top := STORM_TOP + 700 * (hunit(h2) * 2 - 1);
        lines.push(Arr([cen, 0.5 * len]));
        outv.push(distCell(Max(dist - 0.5 * len, 0), squallCell(cen, rad, len, on, top, hunit(Shr32(h2, 16)))));
      end);
  var lineClear := function (const cen: TVec): Float
    begin
      result := 1;
      for var i := 0 to ArrLen(lines) - 1 do
      begin
        var l2 := JNum(lines[i][1]);
        result := Min(result, smoothstep(l2 + 30, l2 + 65, vlength(sw.math.sub(TVec(lines[i][0]), cen))));
      end;
    end;
  var supers: TVecArray := [];
  var pSuper := SUPER_P * smoothstep(0.7, 1, st) * smoothstep(0.3, 0.5, clouds) * noThunder;
  if pSuper > 0 then
    sites(q, STORM_GRID, STORM_RANGE + SUPER_CLEAR, procedure (const cen: TVec; dist: Float; h0: Integer)
      begin
        var hs := shash(ToU32(h0 xor $68e31da4));
        var on := smoothstep(hunit(hs) - 0.25 * SUPER_P, hunit(hs) + 0.25 * SUPER_P, pSuper) * (1 - seen(cen)) * lineClear(cen);
        if on <= 0 then exit;
        supers.Add(cen);
        if dist <= STORM_RANGE then
        begin
          var rad := (SUPER_R - 1.5 + 3 * hunit(Shr32(hs, 16))) * (0.6 + 0.4 * on);
          outv.push(distCell(dist, superCell(cen, rad, on, hunit(shash(hs)) * 0.999)));
        end;
      end);
  sites(q, STORM_GRID, STORM_RANGE, procedure (const cen: TVec; dist: Float; h0: Integer)
    begin
      var lone: Float := 1;
      for var s in supers do lone := Min(lone, smoothstep(0.6 * SUPER_CLEAR, SUPER_CLEAR, vlength(sw.math.sub(s, cen))));
      if lone <= 0 then exit;
      var h2 := shash(shash(h0));
      var region := valueNoise([cen[0] / 320 + 0.41, cen[1] / 320 + 0.07, cen[2] / 320 + 0.66]);
      var prob := probAmount * smoothstep(0.2, 0.6, region + st * 0.25);
      var r0 := hunit(h0);
      var on := smoothstep(r0 - 0.04, r0 + 0.04, prob) * (1 - seen(cen)) * lineClear(cen) * lone;
      if on <= 0 then exit;
      var us := hunit(h2); var u := hunit(Shr32(h2, 16));
      var h3 := shash(ToU32(h2 xor $9e3779b9));
      var seed := hunit(Shr32(h3, 16));
      if hunit(shash(ToU32(h3 xor $5bd1e995))) < pShower then
      begin
        var rad := (2.4 + 2.4 * us) * (0.6 + 0.4 * on);
        var age := (0.14 + 0.24 * u) * on;
        var top := 4200 + 2400 * RT(hunit(h3) * (0.6 + 0.4 * st));
        var cell: TFloatArray := [cen[0], cen[1], cen[2], rad, age, showerAnvil(bs, top, age), 0, seed];
        outv.push(distCell(dist, cell));
        exit;
      end;
      var giant := smoothstep(0.76, 1, us) * (0.5 + 0.5 * st);
      var rad := (5.2 + 4.6 * us + 5.5 * giant * giant) * (0.6 + 0.4 * on);
      var age := Min(Max(0.5 + 0.5 * (u + (1 - (1 - u) * (1 - u) - u) * st), giant * 1.6), 1) * on;
      var top := STORM_TOP + 700 * (hunit(h3) * 2 - 1);
      var over := STORM_OVERSHOOT * (0.25 + 0.75 * smoothstep(4.5, 13, rad)) * smoothstep(0.6, 0.95, age);
      var cell: TFloatArray := [cen[0], cen[1], cen[2], rad, age, top, over, seed];
      outv.push(distCell(dist, cell));
    end);
  result := finish();
end;

function TWeather.visibilityKm: Float;
begin
  result := 3.912 / (13.558e-6 + (RT(3.996e-6) + 4.4e-6) * haze) / 1000;
end;

function TWeather.overcast: Float;
begin
  result := smoothstep(0.55, 0.97, clouds);
end;

function TWeather.steady(const pos: TVec; agl: Float): TVec;
begin
  var en := enu(pos);
  var e := en[0]; var n := en[1];
  var &to := (windFrom + 180) * D2R;
  var k := windSpeed * Min(Pow(Max(agl, 2) / 10, RT(1) / 7), 2);
  result := add(scale(e, Sin(&to) * k), scale(n, Cos(&to) * k));
end;

function TWeather.&at(const pos: TVec; agl, t: Float): TVec;
begin
  var bw := steady(pos, agl);
  if gusts <= 0 then exit(bw);
  var swell := function (k: Float): Float
    begin
      result := (Sin(0.53 * t + k) * 0.6 + Sin(1.37 * t + 2.1 * k) * 0.45 + Sin(3.1 * t + 3.7 * k) * 0.3 + Sin(7.9 * t + 5.3 * k) * 0.15) / 0.85;
    end;
  var sigma := gusts * (1 + 0.35 * windSpeed);
  var en := enu(pos);
  var e := en[0]; var n := en[1]; var u := en[2];
  var near := Min(Max(agl / 30, 0.2), 1);
  var s := sigma * near;
  result := [
    bw[0] + (e[0] * swell(0) + n[0] * swell(1.9) + u[0] * swell(4.3) * 0.5) * s,
    bw[1] + (e[1] * swell(0) + n[1] * swell(1.9) + u[1] * swell(4.3) * 0.5) * s,
    bw[2] + (e[2] * swell(0) + n[2] * swell(1.9) + u[2] * swell(4.3) * 0.5) * s];
end;

function TWeather.wind(const pos: TVec; agl: Float): TVec;
begin
  result := steady(pos, agl);
end;

function TWeather.wind(const pos: TVec; agl, t: Float): TVec;
begin
  result := &at(pos, agl, t);
end;

procedure TWeather.advance(dt: Float; const cam: TVec);
begin
  advance(dt, cam, []);
end;

procedure TWeather.advance(dt: Float; const cam, sunDir: TVec);
begin
  if sunDir.Length > 0 then sun := dot(sunDir, normalize(cam));
  var w := steady(cam, 2000);
  var wt := steady(cam, 300);
  for var i := 0 to 2 do
  begin
    cloudOff[i] := cloudOff[i] - w[i] * dt * 1.6;
    thermalOff[i] := thermalOff[i] - wt[i] * dt;
  end;
  if vlength(thermalOff) > 2e5 then thermalOff := [0.0, 0.0, 0.0];
  _dt := dt;
  time := time + Max(dt, 0);
  var lla := posToLla(cam);
  lat := lla[0] / D2R;
  var gh: Variant := JNull;
  if Truthy(groundAt) then gh := CallFn(groundAt, lla[0], lla[1]);
  stepDeck(dt, cam, Coalesce(gh, JNull));
  stepLive(dt);
  cells := stormCells(cam);
  var ga := groundAt;
  var ground: TStormGround := function (const p: TVec): Float
    begin
      if not Truthy(ga) then exit(0);
      var pl := posToLla(p);
      result := JNum(Coalesce(CallFn(ga, pl[0], pl[1]), 0));
    end;
  lightning.step(dt, time, Self, cam, cam, ground);
  for var ti := 0 to ArrLen(lightning.thunder) - 1 do
  begin
    var th := lightning.thunder[ti];
    for var ci := 0 to ArrLen(_lightningCbs) - 1 do
    begin
      try
        var fn := _lightningCbs[ci];
        asm (@fn)((@th).near, (@th).pos, @th); end;
      except
        on e: Exception do ConsoleError(e.Message);
      end;
    end;
  end;
  lightning.thunder.length := 0;
end;

procedure TWeather.strike(akind: String = 'ground'; km: Float = 3; bearing: Float = 0; inS: Float = 0.2);
begin
  var fs := NewObj;
  fs.at := time + inS;
  if akind = 'cloud' then fs.kind := Kind.Cloud else fs.kind := Kind.Ground;
  fs.km := km;
  fs.bearing := bearing;
  lightning.forced.push(fs);
end;

function TWeather.convection: Float;
begin
  result := smoothstep(0.1, 0.65, sun) * (1 - 0.85 * smoothstep(0.6, 0.97, clouds));
end;

function TWeather.windSpeedNow: Float;
begin
  result := windSpeed;
end;

function TWeather.stability: Float;
begin
  result := (1 - convection) * (1 - 0.7 * smoothstep(6, 15, windSpeed));
end;

function TWeather.mixedTop: Float;
begin
  var clear := 700 + 1400 * convection;
  if clouds > 0.1 then result := Min(cloudBase, Max(clear, 600) + 800) else result := clear;
end;

function TWeather.thermal(const pos: TVec; agl, t: Float): Float;
begin
  var conv := convection;
  var top := mixedTop;
  if (conv <= 0.01) or (agl > top * 1.1) then exit(0);
  var CELL := 1400;
  var pp := add(pos, thermalOff);
  var pl := vlength(pp);
  var p: TVec := [(pp[0] / pl) * 6.371e6, (pp[1] / pl) * 6.371e6, (pp[2] / pl) * 6.371e6];
  var cx := Floor(p[0] / CELL); var cy := Floor(p[1] / CELL); var cz := Floor(p[2] / CELL);
  var w: Float := 0;
  for var k := -1 to 1 do
    for var j := -1 to 1 do
      for var i := -1 to 1 do
      begin
        var x := cx + i; var y := cy + j; var z := cz + k;
        var h0 := shash(ToU32(Imul(x, 73856093) xor Imul(y, 19349663) xor Imul(z, 83492791) xor $5bd1e995));
        var h1 := shash(h0); var h2 := shash(ToU32(h0 xor $68e31da4));
        var life := (t / (600 + 900 * hunit(h2)) + hunit(Shr32(h1, 16))) * 2 * PI;
        var on := Sin(life) * 1.4 - 0.35;
        if on <= 0 then continue;
        var c: TVec := [(x + hunit(h0)) * CELL, (y + hunit(Shr32(h0, 16))) * CELL, (z + hunit(h1)) * CELL];
        var cl := vlength(c);
        c := [(c[0] / cl) * 6.371e6, (c[1] / cl) * 6.371e6, (c[2] / cl) * 6.371e6];
        var dx := c[0] - p[0]; var dy := c[1] - p[1]; var dz := c[2] - p[2];
        var r2 := dx * dx + dy * dy + dz * dz;
        var rad := 110 + 200 * hunit(Shr32(h2, 16));
        if r2 > Pow(rad * 3, 2) then continue;
        var s := r2 / (rad * rad);
        w := w + (1.6 + 2.6 * hunit(h1)) * Min(on, 1) * Exp(-s) * (1 - 0.75 * s);
      end;
  var zz := Max(agl / top, 0);
  var shape := Pow(Min(zz * 8, 1), 0.5) * (1 - smoothstep(0.75, 1.1, zz));
  result := (w * shape - 0.35 * (1 - smoothstep(0.9, 1.1, zz))) * conv;
end;

function TWeather.air(const pos: TVec; agl, t: Float; water: Boolean = false): TAir;
begin
  agl := Max(agl, 1);
  var ft := agl * 3.28084;
  var w20 := windSpeed * 0.93;
  var mech := (0.1 + 0.2 * gusts) * w20 * (1 - 0.65 * smoothstep(250, 900, agl));
  var sunlit := 1 - 0.9 * deckShade(pos);
  var wk: Float := 1;
  if water then wk := 0.25;
  var conv := convection * sunlit * wk;
  var top := mixedTop;
  var convt := 1.1 * conv * (1 - smoothstep(0.85 * top, 1.15 * top, agl)) * Max(smoothstep(0, 60, agl), 0.3);
  var alt := vlength(pos) - R;
  var bs := base; var ctop := base + depth;
  var inside := smoothstep(bs - 150, bs + 100, alt) * (1 - smoothstep(ctop - 100, ctop + 200, alt));
  var cloud := inside * clouds * (0.7 + 0.8 * convection + 0.6 * storms);
  var dk := Min(deckArea(pos), 1) * deck * 0.25 + 0.6 * deckRain(pos);
  var background := 0.12 + 0.03 * windSpeed;
  var st := local(Self, pos, agl, t);
  var rest := convt * convt + cloud * cloud + dk * dk + st.sigma * st.sigma + background * background;
  var sigmaW := Min(Sqrt(mech * mech + rest), 13);
  var k := 0.177 + 0.000823 * Min(ft, 1000);
  var lenW := Min(Max(agl, 12), 530);
  var lenH := Min(Max(agl / Pow(k, 1.2), 40), 530);
  var kk := Min(Max(Pow(k, 0.8), 0.25), 1);
  var sigmaH := Min(Sqrt((mech * mech) / kk + rest), 13);
  var tk: Float := 1;
  if water then tk := 0.2;
  var draft := thermal(pos, agl, t) * sunlit * tk + st.draft;
  result := TAir.Create;
  result.sigmaW := sigmaW;
  result.sigmaH := sigmaH;
  result.lenW := lenW;
  result.lenH := lenH;
  result.draft := draft;
  result.gust := st.gust;
  result.rain := st.rain;
  result.hail := st.hail;
end;

function TWeather.applyTo(plane: TPlane; agl, t: Float; water: Boolean = false): TAir;
begin
  var a := air(plane.pos, agl, t, water);
  // the ground's shape: ridge lift, lee waves, and the rotor under them
  // (sw.orographic; groundAt(lat, lon) -> height, set by the caller)
  if Truthy(groundAt) then
  begin
    var ga := groundAt;
    oro.update(Self, plane.pos, t, function(lat, lon: Float): Variant
      begin
        result := CallFn(ga, lat, lon);
      end);
    oroNow := oro.at(Self, plane.pos, agl);
    applyOro(a, oroNow);
  end;
  plane.air := a;
  var up := normalize(plane.pos);
  plane.wind := add(add(&at(plane.pos, agl, t), scale(up, a.draft)), a.gust);
  rain := Min(Max(deckRain(plane.pos), a.rain), 1);
  var h := vlength(plane.pos) - R;
  var fz := freezingLevel;
  snowNow := snowShare(h, fz);
  // the air as icing goes (sw.icing): in the cloud layer, in rain, and how cold
  plane.iceEnv := iceEnv(h, fz, base, base + depth, clouds, rain, Coalesce(humidity, JNull));
  var kt := plane.ias * 1.94384;
  glass.step(_dt, rain * (1 - snowNow), kt);
  result := a;
end;

// ------------------------------------------------------------ snow (implementations below)

function freezingLevelOf(tempC, elevM: Float): Float; forward;
function snowLineOf(const mode: String; lat, doy: Float; freezing: Variant): Variant; forward;
function snowCoverOf(alt, cosSlope, poleward, line: Float): Float; forward;
function snowGlobalsOf(const mode: String; lat, doy: Float; freezing: Variant): TFloatArray; forward;
function freezingGuessOf(const mode: String; lat, doy: Float): Float; forward;

function TWeather.freezingLevel: Float;
begin
  result := freezingLevel(lat, doy);
end;

function TWeather.freezingLevel(latDeg, adoy: Float): Float;
begin
  if snowMode = 'always' then exit(freezingGuessOf('always', latDeg, adoy));
  if IsNullish(freezing) then result := freezingGuessOf(snowMode, latDeg, adoy) else result := JNum(freezing);
end;

function TWeather.snowLine: Variant;
begin
  result := snowLine(lat, doy);
end;

function TWeather.snowLine(latDeg, adoy: Float): Variant;
begin
  result := snowLineOf(snowMode, latDeg, adoy, freezing);
end;

function TWeather.snowGlobals: TFloatArray;
begin
  result := snowGlobals(lat, doy);
end;

function TWeather.snowGlobals(latDeg, adoy: Float): TFloatArray;
begin
  result := snowGlobalsOf(snowMode, latDeg, adoy, freezing);
end;

function TWeather.snowCover(alt: Float; cosSlope: Float = 1; poleward: Float = 0): Float;
begin
  result := snowCover(alt, cosSlope, poleward, lat, doy);
end;

function TWeather.snowCover(alt, cosSlope, poleward, latDeg, adoy: Float): Float;
begin
  var l := snowLine(latDeg, adoy);
  if IsNullish(l) then result := 0 else result := snowCoverOf(alt, cosSlope, poleward, JNum(l));
end;

function TWeather.snowShareAt(alt: Float): Float;
begin
  result := snowShareAt(alt, lat, doy);
end;

function TWeather.snowShareAt(alt, latDeg, adoy: Float): Float;
begin
  result := snowShare(alt, freezingLevel(latDeg, adoy));
end;

function TWeather.summary: String;
begin
  var p := presetName;
  var name := 'Eigene';
  if not IsNullish(p) then
    for var q in PRESETS do if q.name = JStr(p) then begin name := q.&label; break; end;
  var kt := MathRound(windSpeed * 1.94384);
  var extra: TStrArray := [];
  var nCb := 0;
  for var c in cells do if c[4] >= 0.5 then nCb := nCb + 1;
  if nCb > 0 then extra.Add(IntToStr(nCb) + ' Gewitterzellen');
  if Truthy(rainSet) then extra.Add('Regen ' + JStr(MathRound(JNum(rainSet) * 100)) + ' %');
  var head: String;
  if live then head := 'Live (' + liveStation + ')' else head := name;
  result := head + ' · ' + JStr(MathRound(clouds * 100)) + ' % ab ' + JStr(MathRound(cloudBase)) + ' m · Wind '
    + PadStart(JStr(MathRound(windFrom)), 3, '0') + '°/' + JStr(kt) + ' kt · Sicht ~' + JStr(MathRound(visibilityKm)) + ' km';
  if extra.Length > 0 then result := result + ' · ' + extra.Join(' · ');
end;

// ------------------------------------------------------------ live weather

// Open-Meteo's model at a point (livewx.rs open_meteo): a promise of the weather settings.
function openMeteo(lat, lon: Float): Variant;
begin
  var url := 'https://api.open-meteo.com/v1/forecast?latitude=' + Fixed(lat, 3) + '&longitude=' + Fixed(lon, 3)
    + '&current=temperature_2m,dew_point_2m,cloud_cover_low,cloud_cover_mid,wind_speed_10m,wind_direction_10m,wind_gusts_10m,visibility,weather_code,rain,showers,snowfall,pressure_msl&wind_speed_unit=ms';
  result := JFetch(url).then(function (r: Variant): Variant
    begin
      if not Truthy(r.ok) then JSThrow('Open-Meteo: HTTP ' + JStr(r.status));
      result := r.json();
    end).then(function (j: Variant): Variant
    begin
      var t := fromOpenMeteo(j);
      if not Truthy(t) then JSThrow('Open-Meteo: unlesbare Antwort');
      result := t;
    end);
end;

function metarNear(lat, lon: Float): Variant; forward;

function TWeather.loadLive(lat, lon: Float): Variant;
begin
  var me := Self;
  var mv: Variant;
  asm @mv = @Self; end;
  result := metarNear(lat, lon).catch(function (e: Variant): Variant
    begin
      JConsole.info('live weather: ' + JStr(e.message) + '; using Open-Meteo');
      result := JNull;
    end).then(function (t: Variant): Variant
    begin
      if Truthy(t) then result := t else result := openMeteo(lat, lon);
    end).then(function (t: Variant): Variant
    begin
      me.liveAt := [lat, lon];
      me.liveTime := DateNow;
      me.applyLive(t);
      result := mv;
    end);
end;

procedure TWeather.applyRadar(r: Variant; jump: Boolean = false);
begin
  if not Truthy(r) then
  begin
    // lost it: the radar's cells die away, the report takes over
    setLiveCells(NewArr, false);
    radarCover := nil;
    radarHere := false;
    deckGoal := [];
    exit;
  end;
  // the cloud field drifts with the wind: where the radar saw a cell is where it stood when the picture was taken
  var age := clampW(DateNow / 1000 - JNum(r.time), 0, 2700);
  var me := Self;
  var cloud := function (lat, lon: Float): TVec
    begin
      var p := llaToPos(lat * D2R, lon * D2R, 0);
      var drift := scale(me.steady(p, 2000), 1.6 * age);
      result := scale(normalize(add(scale(normalize(p), 6371), scale(add(me.cloudOff, drift), 1 / 1000))), 6371);
    end;
  // a squall line stands as one (drawn across the wind aloft) where it lies within 40 degrees of that; otherwise as its cells
  var across := FMod(windFrom + 90, 180);
  var cells := NewArr;
  var rc := r.cells;
  for var i := 0 to ArrLen(rc) - 1 do
  begin
    var c := rc[i];
    var off := FMod(FMod(JNum(c.axis) - across, 180) + 180 + 90, 180) - 90;
    var len := JNum(c.len);
    if (len > 0) and (Abs(off) < 40) then cells.push(Arr([cloud(JNum(c.lat), JNum(c.lon)), c.rad, c.age, len * Cos(off * D2R)]))
    else if len > 0 then
    begin
      for var k := 0 to ArrLen(c.parts) - 1 do
      begin
        var q := c.parts[k];
        cells.push(Arr([cloud(JNum(q.lat), JNum(q.lon)), q.rad, q.age, 0]));
      end;
    end
    else cells.push(Arr([cloud(JNum(c.lat), JNum(c.lon)), c.rad, c.age, 0]));
  end;
  setLiveCells(cells, jump);
  radarCover := TCover.Create(r.cover);
  radarHere := Truthy(r.here);
  if radarHere and Truthy(r.deck) then deckGoal := cloud(JNum(r.deck.lat), JNum(r.deck.lon)) else deckGoal := [];
  if radarHere then
  begin
    // where there is radar, the rain deck stands over its rain
    if Truthy(r.deck) then rainSet := r.deck.amount else rainSet := JNull;
    deckTau := 25;
  end;
  var n := ArrLen(rc);
  var info := 'Radar: ' + IntToStr(n) + ' Zelle';
  if n <> 1 then info := info + 'n';
  if not radarHere then info := info + ' (hier kein Radar)';
  if Truthy(r.deck) then info := info + ', Regen ' + JStr(MathRound(JNum(r.deck.amount) * 100)) + ' %';
  radarInfo := info;
end;

procedure TWeather.clearRadar;
begin
  liveCells := NewArr;
  radarCover := nil;
  radarHere := false;
  deckGoal := [];
  deckTau := 6;
  radarInfo := '';
end;

procedure TWeather.applyLive(t: Variant);
begin
  clouds := JNum(t.clouds);
  if not IsNullish(t.base) then cloudBase := JNum(t.base);
  cloudDepth := JNum(t.depth);
  alto := JNum(t.alto);
  storms := JNum(t.storms);
  showersOnly := Truthy(t.showersOnly);
  haze := JNum(t.haze);
  windSpeed := JNum(t.wind);
  if not IsNullish(t.windFrom) then windFrom := JNum(t.windFrom);
  gusts := JNum(t.gusts);
  if not IsNullish(t.qnh) then qnh := JNum(t.qnh);
  // (where a radar sees, the rain deck stands over its rain: applyRadar)
  if not radarHere then
  begin
    if JNum(t.rain) > 0 then rainSet := t.rain else rainSet := JNull;
    deckGoal := [];
    deckTau := 6;
  end;
  freezing := Coalesce(t.freezing, JNull);
  live := true;
  liveStation := JStr(t.station);
  liveInfo := JStr(t.info);
  liveRaw := JStr(OrElse(t.raw, ''));
  changed;
end;

// Cloud layer thickness: towering with storms, a deck when overcast (livewx.rs depth).
function liveDepth(clouds, storms: Float): Float;
begin
  if storms > 0.3 then result := 6000 else if clouds >= 0.75 then result := 2500 else result := 1800;
end;

function hazeFor(visKm: Variant; foggy: Boolean): Float;
begin
  if IsNullish(visKm) then exit(1);
  var vk := JNum(visKm);
  if (vk >= 9.5) and not foggy then exit(1 + Min(Max(2.5 * (1 - (vk - 9.5) / 15), 0), 2.5));
  var h := (3.912 / (Max(vk, 0.1) * 1000) - 13.558e-6) / 8.396e-6;
  result := Min(Max(h, 6), 40);
end;

// Rain deck amount for each intensity (light, moderate, heavy), drizzle lighter (livewx.rs).
function RAIN_A: TFloatArray; begin result := [0.3, 0.55, 0.85]; end;
function DRIZZLE: TFloatArray; begin result := [0.12, 0.18, 0.25]; end;
function CONVECTIVE_DECK: Float; begin result := 0.5; end;

function freezingFor(freezing: Variant; elev: Float; snow: Variant): Variant;
begin
  if IsNullish(snow) then exit(freezing);
  var sn := JNum(snow);
  var at := elev + 50 + (1 - sn) * 400;
  if (not IsNullish(freezing)) and (sn >= 0.99) then exit(Min(JNum(freezing), at));
  if (not IsNullish(freezing)) and (sn <= 0.01) then exit(Max(JNum(freezing), at));
  result := at;
end;

function byCodeOf(code: Integer): Float;
begin
  var rn := RAIN_A; var dz := DRIZZLE; var cd := CONVECTIVE_DECK;
  case code of
    71: result := rn[0];
    73: result := rn[1];
    75: result := rn[2];
    77: result := dz[1];
    85: result := rn[0] * cd;
    86: result := rn[2] * cd;
    51, 56: result := dz[0];
    53: result := dz[1];
    55, 57: result := dz[2];
    61, 66: result := rn[0];
    63: result := rn[1];
    65, 67: result := rn[2];
    80, 95: result := rn[0] * cd;
    81, 96: result := rn[1] * cd;
    82, 99: result := rn[2] * cd;
  else
    result := 0;
  end;
end;

function fromOpenMeteo(j: Variant): Variant;
begin
  if not Truthy(j) then exit(JNull);
  var c := j.current;
  if not Truthy(c) then exit(JNull);
  var f := function (k: String): Variant
    begin
      if JTypeOf(c[k]) = 'number' then result := c[k] else result := JNull;
    end;
  var elev: Float := 0;
  if JTypeOf(j.elevation) = 'number' then elev := JNum(j.elevation);
  var code := Round(JNum(Coalesce(f('weather_code'), 0)));
  var lowC := JNum(Coalesce(f('cloud_cover_low'), 0)) / 100;
  var mid := JNum(Coalesce(f('cloud_cover_mid'), 0)) / 100;
  var t2 := f('temperature_2m'); var td := f('dew_point_2m');
  // cumulus base from the spread: about 125 m per degree
  var base: Variant := JNull;
  if (not IsNullish(t2)) and (not IsNullish(td)) then base := Min(Max(Max(JNum(t2) - JNum(td), 0) * 125 + elev, 300), 4000);
  var storms: Float := 0;
  if (code >= 95) and (code <= 99) then storms := 0.75
  else if (code = 80) or (code = 85) then storms := 0.25
  else if code = 81 then storms := 0.35
  else if (code = 82) or (code = 86) then storms := 0.5;
  // WMO codes: drizzle 51-57, rain 61-67, snow 71-77, showers 80-82, snow showers 85-86, storms 95-99
  var byCode := byCodeOf(code);
  var rn := RAIN_A;
  var mm := JNum(Coalesce(f('rain'), 0)) + JNum(Coalesce(f('showers'), 0));
  var byAmount: Float;
  if mm < 0.1 then byAmount := 0 else if mm < 2.5 then byAmount := rn[0] else if mm < 7.6 then byAmount := rn[1] else byAmount := rn[2];
  var cm := JNum(Coalesce(f('snowfall'), 0));
  var bySnow: Float;
  if cm < 0.05 then bySnow := 0 else if cm < 0.5 then bySnow := rn[0] else if cm < 2 then bySnow := rn[1] else bySnow := rn[2];
  var rain: Float;
  if (byCode > 0) or ((code >= 50) and (code <= 99)) then rain := byCode else rain := Max(byAmount, bySnow);
  var snow: Variant := JNull;
  if ((code >= 71) and (code <= 77)) or (code = 85) or (code = 86) then snow := 1
  else if ((code >= 51) and (code <= 67)) or ((code >= 80) and (code <= 82)) or ((code >= 95) and (code <= 99)) then
  begin
    if (cm > 0.05) and (mm > 0.1) then snow := 0.5 else if cm > 0.05 then snow := 1 else snow := 0;
  end else if rain > 0 then
  begin
    if mm < 0.1 then snow := 1 else if bySnow > 0 then snow := 0.5 else snow := 0;
  end;
  var cloudsV: Float;
  if lowC > 0.05 then cloudsV := lowC else cloudsV := mid * 0.6;
  cloudsV := Max(cloudsV, 0.03);
  var showers := (code = 80) or (code = 81) or (code = 82) or (code = 85) or (code = 86);
  if showers then cloudsV := Max(cloudsV, 0.45);
  var wind := f('wind_speed_10m');
  if IsNullish(wind) then exit(JNull);
  var vis := f('visibility');
  var g := f('wind_gusts_10m');
  var qnh := f('pressure_msl');
  var fz: Variant := JNull;
  if (not IsNullish(t2)) and (JNum(t2) > -80) and (JNum(t2) < 60) then fz := freezingLevelOf(JNum(t2), elev);
  result := NewObj;
  result.clouds := cloudsV;
  result.base := base;
  result.depth := liveDepth(cloudsV, storms);
  result.alto := mid;
  result.storms := storms;
  result.showersOnly := showers;
  result.rain := rain;
  var visKm: Variant := JNull;
  if not IsNullish(vis) then visKm := JNum(vis) / 1000;
  result.haze := hazeFor(visKm, (code = 45) or (code = 48));
  result.wind := wind;
  result.windFrom := f('wind_direction_10m');
  if not IsNullish(g) then result.gusts := Min(Max((JNum(g) - JNum(wind)) / 8, 0), 1) else result.gusts := 0.1;
  if (not IsNullish(qnh)) and (JNum(qnh) >= 850) and (JNum(qnh) < 1100) then result.qnh := qnh else result.qnh := JNull;
  result.freezing := freezingFor(fz, elev, snow);
  result.station := 'Open-Meteo';
  var info := 'WMO ' + IntToStr(code) + ', ' + JStr(Coalesce(t2, '?')) + ' °C / ' + JStr(Coalesce(td, '?')) + ' °C, tief '
    + JStr(MathRound(lowC * 100)) + ' %, mittel ' + JStr(MathRound(mid * 100)) + ' %';
  if rain > 0 then
  begin
    var what := 'Regen';
    if JNum(snow) >= 0.99 then what := 'Schnee' else if JNum(snow) > 0 then what := 'Schneeregen';
    info := info + ', ' + what + ' ' + JStr(MathRound(rain * 100)) + ' %';
  end;
  result.info := info;
end;

// ------------------------------------------------------------------ snow (snow.rs level 1)

function SNOW_BAND: Float; begin result := 400.0; end;
function SNOW_ASPECT: Float; begin result := 500.0; end;
function SNOW_HOLD_COS: Float; begin result := 0.866; end;
function SNOW_SLIDE_COS: Float; begin result := 0.5; end;
function ALWAYS_LINE: Float; begin result := -1000.0; end;
function LAPSE: Float; begin result := 0.0065; end;
function MELT_REACH: Float; begin result := 1200.0; end;
function FALL_REACH: Float; begin result := 500.0; end;
function MELT: Float; begin result := 450.0; end;
function DEEPEST: Float; begin result := 50.0; end;
function LEAST: Float; begin result := 245.0; end;

// Latitude (deg), snow line in deepest winter and at the end of summer (m).
function CLIMATE_T: TVecArray; // (JS CLIMATE; clashes with climate())
begin
  result := [v3(0, 4700, 4900), v3(15, 4700, 5000), v3(25, 3800, 5100), v3(32, 2200, 4800), v3(40, 1200, 3900), v3(46, 700, 3100),
    v3(50, 400, 2700), v3(55, 150, 2000), v3(62, -200, 1400), v3(70, -400, 800), v3(80, -500, 300), v3(90, -500, 0)];
end;

function climate(absLat: Float): TVec;
begin
  var a := clampW(absLat, 0, 90);
  var cl := CLIMATE_T;
  for var i := 0 to cl.Length - 2 do
  begin
    var l0 := cl[i][0]; var w0 := cl[i][1]; var s0 := cl[i][2];
    var l1 := cl[i + 1][0]; var w1 := cl[i + 1][1]; var s1 := cl[i + 1][2];
    if a <= l1 then
    begin
      var t := (a - l0) / (l1 - l0);
      exit([w0 + (w1 - w0) * t, s0 + (s1 - s0) * t]);
    end;
  end;
  result := [cl[11][1], cl[11][2]];
end;

function season(doy: Float): Float;
begin
  var d := FMod(FMod(doy, 365) + 365, 365);
  var melt := LEAST - DEEPEST;
  if (d >= DEEPEST) and (d <= LEAST) then exit(0.5 - 0.5 * Cos((PI * (d - DEEPEST)) / melt));
  var since := FMod(FMod(d - LEAST, 365) + 365, 365);
  result := 0.5 + 0.5 * Cos((PI * since) / (365 - melt));
end;

function climateLine(lat, doy: Float): Float;
begin
  var ws := climate(Abs(lat));
  var s: Float;
  if lat < 0 then s := season(doy + 182.5) else s := season(doy);
  result := ws[0] + (ws[1] - ws[0]) * s;
end;

function freezingLevelOf(tempC, elevM: Float): Float;
begin
  result := elevM + tempC / LAPSE;
end;

function freezingLevel(tempC, elevM: Float): Float;
begin
  result := freezingLevelOf(tempC, elevM);
end;

function snowLineOf(const mode: String; lat, doy: Float; freezing: Variant): Variant;
begin
  if mode = 'off' then exit(JNull);
  if mode = 'always' then exit(ALWAYS_LINE);
  var c := climateLine(lat, doy);
  if not IsNullish(freezing) then result := clampW(c, JNum(freezing) - MELT_REACH, JNum(freezing) + FALL_REACH)
  else result := c;
end;

function snowLine(const mode: String; lat, doy: Float; freezing: Variant): Variant;
begin
  result := snowLineOf(mode, lat, doy, freezing);
end;

function snowCoverOf(alt, cosSlope, poleward, line: Float): Float;
begin
  var z := alt - line + SNOW_ASPECT * poleward;
  result := smoothstep(-0.5 * SNOW_BAND, 0.5 * SNOW_BAND, z) * smoothstep(SNOW_SLIDE_COS, SNOW_HOLD_COS, cosSlope);
end;

function snowCover(alt, cosSlope, poleward, line: Float): Float;
begin
  result := snowCoverOf(alt, cosSlope, poleward, line);
end;

function snowGlobalsOf(const mode: String; lat, doy: Float; freezing: Variant): TFloatArray;
begin
  var line := snowLineOf(mode, lat, doy, freezing);
  if IsNullish(line) then exit([0.0, 0.0, 0.0, 0.0]);
  var d := 0.1;
  var grad: Float := 0;
  if mode = 'auto' then
  begin
    var n := JNum(Coalesce(snowLineOf(mode, Min(lat + d, 90), doy, freezing), line));
    var s := JNum(Coalesce(snowLineOf(mode, Max(lat - d, -90), doy, freezing), line));
    grad := (n - s) / (2 * d * 111195);
  end;
  var pole: Float := 1;
  if lat < 0 then pole := -1;
  result := [JNum(line), grad, pole, 1];
end;

function snowGlobals(const mode: String; lat, doy: Float; freezing: Variant): TFloatArray;
begin
  result := snowGlobalsOf(mode, lat, doy, freezing);
end;

function snowShare(alt, freezing: Float): Float;
begin
  result := smoothstep(freezing - MELT, freezing - 50, alt);
end;

function freezingGuessOf(const mode: String; lat, doy: Float): Float;
begin
  if mode = 'always' then result := ALWAYS_LINE else result := climateLine(lat, doy) + 150;
end;

function freezingGuess(const mode: String; lat, doy: Float): Float;
begin
  result := freezingGuessOf(mode, lat, doy);
end;

// ------------------------------------------------------------------ clock

function realClock: TVec;
begin
  result := clockAt(DateNow / 1000);
end;

function clockAt(secs: Float): TVec;
begin
  var days := MathFloor(secs / 86400);
  var hours := (secs - days * 86400) / 3600;
  var m, dd: Integer;
  asm
    const d = new Date(@days * 86400000);
    @m = d.getUTCMonth();
    @dd = d.getUTCDate();
  end;
  var BEFORE: TIntArray := [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
  var cap := 31;
  if m = 1 then cap := 28;
  var doyV := Min(BEFORE[m] + Min(dd, cap) - 1, 364);
  result := [hours, doyV];
end;

function solarHour(utcHours, lonRad: Float): Float;
begin
  result := FMod(FMod(utcHours + (lonRad / PI) * 12, 24) + 24, 24);
end;

function compass(deg: Float): String;
begin
  var names: TStrArray := ['N', 'NNO', 'NO', 'ONO', 'O', 'OSO', 'SO', 'SSO', 'S', 'SSW', 'SW', 'WSW', 'W', 'WNW', 'NW', 'NNW'];
  result := names[Round(FMod(MathRound(FMod(FMod(deg, 360) + 360, 360) / 22.5), 16))];
end;

function numOfS(v: Variant): Float;
begin
  asm @result = Number(@v); end;
end;

// ---------------------------------------------------------------- METAR

function distKmLL(lat1, lon1, lat2, lon2: Float): Float;
begin
  var r := PI / 180;
  var a := Pow(Sin(((lat2 - lat1) * r) / 2), 2) + Cos(lat1 * r) * Cos(lat2 * r) * Pow(Sin(((lon2 - lon1) * r) / 2), 2);
  result := 2 * 6371 * ArcSin(Min(1, Sqrt(a)));
end;

function nearestMetar(list: Variant; lat, lon: Float): Variant;
begin
  var best: Variant := JNull;
  var bd: Float := STATION_KM;
  for var i := 0 to ArrLen(list) - 1 do
  begin
    var m := list[i];
    if IsNullish(m) or (JTypeOf(m.lat) <> 'number') or (JTypeOf(m.lon) <> 'number') then continue;
    var d := distKmLL(lat, lon, JNum(m.lat), JNum(m.lon));
    if d < bd then
    begin
      bd := d;
      best := m;
    end;
  end;
  result := best;
end;

function words(s: Variant): Variant;
begin
  asm @result = String(@s || '').split(/\s+/).filter(Boolean); end;
end;

function statuteMiles(s: Variant): Variant;
begin
  var pat := '\+' + Chr(36);
  var parts: Variant;
  asm @parts = String(@s).trim().replace(new RegExp(@pat), '').split(/\s+/).filter(Boolean); end;
  if ArrLen(parts) = 0 then exit(JNull);
  var sum: Float := 0;
  for var i := 0 to ArrLen(parts) - 1 do
  begin
    var ab := parts[i].split('/');
    var v: Float;
    if not IsUndef(ab[1]) then v := numOfS(ab[0]) / numOfS(ab[1]) else v := numOfS(ab[0]);
    if not IsFiniteJS(v) then exit(JNull);
    sum := sum + v;
  end;
  result := sum;
end;

function metarPrecip(wx: Variant): Variant;
begin
  var p := NewObj;
  p.rain := 0; p.showers := 0; p.thunder := false; p.snow := JNull; p.blowing := 0;
  var wet: Float := 0; var white: Float := 0;
  var toks := words(wx);
  for var ti := 0 to ArrLen(toks) - 1 do
  begin
    var tok := JStr(toks[ti]);
    var c0: Variant := toks[ti][0];
    var level := 1;
    if SameValue(c0, '-') then level := 0 else if SameValue(c0, '+') then level := 2;
    var rest: Variant := toks[ti];
    if SameValue(c0, '-') or SameValue(c0, '+') then rest := rest.slice(1);
    // in the vicinity (VC) or recent (RE): not falling here
    var near := not (Truthy(rest.startsWith('VC')) or Truthy(rest.startsWith('RE')));
    var codes := NewArr;
    var i := 0;
    while i + 1 < ArrLen(rest) do
    begin
      codes.push(rest.slice(i, i + 2));
      i := i + 2;
    end;
    var has := lambda (const c: String): Boolean => Truthy(codes.includes(c));
    var ts := has('TS'); var sh := has('SH');
    p.thunder := Truthy(p.thunder) or ts;
    // blowing (BL) or drifting (DR) snow is lifted off the ground, not falling
    if has('BL') or has('DR') then
    begin
      if has('SN') and near then
      begin
        var bl: Float := 0.5;
        if has('BL') then bl := 1;
        p.blowing := Max(JNum(p.blowing), bl);
      end;
      continue;
    end;
    var r: Float := 0;
    if has('RA') then r := RAIN_A[level] else if has('DZ') then r := DRIZZLE[level];
    var w: Float := 0;
    if has('SN') or has('PL') then w := RAIN_A[level] else if has('SG') or has('GS') then w := DRIZZLE[level];
    if near then
    begin
      if has('FZ') then wet := Max(wet, Max(r, w)) else wet := Max(wet, r);
      if not has('FZ') then white := Max(white, w);
    end;
    r := Max(r, w);
    if sh and not ts then
    begin
      var sv: TFloatArray := [0.25, 0.35, 0.5];
      if near then p.showers := Max(JNum(p.showers), sv[level]) else p.showers := Max(JNum(p.showers), 0.2);
    end;
    if near and (r > 0) then
    begin
      if ts or sh then p.rain := Max(JNum(p.rain), r * CONVECTIVE_DECK) else p.rain := Max(JNum(p.rain), r);
    end;
  end;
  if wet + white > 0 then p.snow := white / (wet + white);
  result := p;
end;

function coverOf(c: Variant): Variant;
begin
  asm @result = ({ FEW: 0.2, SCT: 0.45, BKN: 0.75, OVC: 1, OVX: 1, VV: 1 })[@c]; end;
end;

function fromMetar(m: Variant): Variant;
begin
  if IsNullish(m) or (JTypeOf(m.icaoId) <> 'string') then exit(JNull);
  var raw := '';
  if JTypeOf(m.rawOb) = 'string' then raw := JStr(m.rawOb);
  var elev: Float := 0;
  if JTypeOf(m.elev) = 'number' then elev := JNum(m.elev);
  var wind: Float := 0;
  if JTypeOf(m.wspd) = 'number' then wind := JNum(m.wspd);
  wind := wind / 1.94384;
  var gust: Variant := JNull;
  if JTypeOf(m.wgst) = 'number' then gust := JNum(m.wgst) / 1.94384;
  var windFrom: Variant := JNull; // ("VRB": variable)
  if JTypeOf(m.wdir) = 'number' then windFrom := m.wdir;
  // visibility in statute miles: 6, "6+", "1/2", "1 1/2" ("6+": as clear as the sky model goes)
  var visKm: Variant := JNull;
  if JTypeOf(m.visib) = 'number' then visKm := JNum(m.visib) * 1.609
  else if (JTypeOf(m.visib) = 'string') and not Truthy(m.visib.trim().endsWith('+')) then
  begin
    var v := statuteMiles(m.visib);
    if IsNullish(v) then visKm := JNull else visKm := JNum(v) * 1.609;
  end;
  var tokens: Variant;
  asm @tokens = (@raw).split(/\s+/); end;
  var wx := '';
  if JTypeOf(m.wxString) = 'string' then wx := JStr(m.wxString);
  var cavok := Truthy(tokens.includes('CAVOK'));
  // the cloud layers: [cover 0..1, base m above sea level], lowest first
  var layers := NewArr;
  if IsArrayJS(m.clouds) then
    for var i := 0 to ArrLen(m.clouds) - 1 do
    begin
      var c := m.clouds[i];
      if IsNullish(c) then continue;
      var cv := coverOf(c.cover);
      if IsNullish(cv) or (JTypeOf(c.base) <> 'number') then continue;
      layers.push(Arr([cv, JNum(c.base) / 3.28084 + elev]));
    end;
  layers.sort(lambda (a, b: Variant): Float => JNum(a[1]) - JNum(b[1]));
  var cb := false; var tcu := false;
  for var i := 0 to ArrLen(tokens) - 1 do
  begin
    if Truthy(tokens[i].endsWith('CB')) then cb := true;
    if Truthy(tokens[i].endsWith('TCU')) then tcu := true;
  end;
  var p := metarPrecip(wx);
  var st0: Float := 0;
  if Truthy(p.thunder) then st0 := 0.75 else if cb then st0 := 0.45 else if (JNum(p.showers) > 0) or tcu then st0 := 0.2;
  var storms := Max(st0, JNum(p.showers));
  var clouds: Float := 0.03; var base: Variant := JNull; var alto: Float := 0;
  var nl := ArrLen(layers);
  if nl > 0 then
  begin
    var b0 := JNum(layers[0][1]);
    clouds := 0;
    for var i := 0 to nl - 1 do if JNum(layers[i][1]) < b0 + 1000 then clouds := Max(clouds, JNum(layers[i][0]));
    for var i := 0 to nl - 1 do if JNum(layers[i][1]) >= b0 + 1000 then alto := Max(alto, JNum(layers[i][0]));
    base := clampW(b0, 300, 4000);
  end;
  // showers fall from cumulus: enough of it for the storm cells to grow
  if JNum(p.showers) > 0 then clouds := Max(clouds, 0.45);
  var foggy := false;
  for var f in ['FG', 'BR', 'HZ', 'FU', 'DU', 'SA'] do if Pos(f, wx) > 0 then foggy := true;
  var temp: Variant := JNull;
  if (JTypeOf(m.temp) = 'number') and (JNum(m.temp) > -80) and (JNum(m.temp) < 60) then temp := m.temp;
  var qnh: Variant := JNull;
  if (JTypeOf(m.altim) = 'number') and (JNum(m.altim) >= 850) and (JNum(m.altim) < 1100) then qnh := m.altim;
  var t := NewObj;
  t.clouds := clouds;
  t.base := base;
  t.depth := liveDepth(clouds, storms);
  t.alto := alto;
  t.storms := storms;
  t.showersOnly := (storms > 0) and (not Truthy(p.thunder)) and not cb;
  t.rain := p.rain;
  if cavok then t.haze := hazeFor(JNull, foggy) else t.haze := hazeFor(visKm, foggy);
  t.wind := wind;
  t.windFrom := windFrom;
  if IsNullish(gust) then t.gusts := 0.1 else t.gusts := clampW((JNum(gust) - wind) / 8, 0, 1);
  t.qnh := qnh;
  var fz: Variant := JNull;
  if not IsNullish(temp) then fz := freezingLevel(JNum(temp), elev);
  t.freezing := freezingFor(fz, elev, p.snow);
  t.blowing := p.blowing;
  t.station := m.icaoId;
  t.raw := raw;
  var info := 'METAR ' + JStr(m.icaoId);
  if not IsNullish(temp) then info := info + ', ' + JStr(temp) + ' °C';
  if not IsNullish(qnh) then info := info + ', Q' + JStr(MathRound(JNum(qnh)));
  if nl > 0 then info := info + ', Basis ' + JStr(MathRound(JNum(layers[0][1]) * 3.28084)) + ' ft'
  else if cavok then info := info + ', CAVOK';
  t.info := info;
  result := t;
end;

// The nearest METAR station's latest report within STATION_KM, as weather settings (a promise).
function metarNear(lat, lon: Float): Variant;
begin
  var dlat := STATION_KM / 111;
  var dlon := dlat / Max(Cos((lat * PI) / 180), 0.2);
  var q := NewObj;
  q.bbox := Fixed(lat - dlat, 3) + ',' + Fixed(lon - dlon, 3) + ',' + Fixed(lat + dlat, 3) + ',' + Fixed(lon + dlon, 3);
  result := proxyFetch('metar', q).then(lambda (r: Variant): Variant => r.json()).then(function (all: Variant): Variant
    begin
      var list: Variant := NewArr;
      if IsArrayJS(all) then list := all;
      var m := nearestMetar(list, lat, lon);
      if not Truthy(m) then JSThrow('keine METAR-Station in der Nähe');
      var t := fromMetar(m);
      if not Truthy(t) then JSThrow('METAR unlesbar');
      result := t;
    end);
end;

end.
