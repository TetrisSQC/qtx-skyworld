unit sw.mission;

// 1:1 port of NativeJS/src/mission.js
// Missions: a JSON description (start, weather, time, waypoints, goal,
// limits), the checks while flying it and the score. Pure logic, no DOM:
// main feeds a sample each frame, mission_ui lists and edits them.
//
// {
//   id, title, desc, difficulty: 1..3, aircraft: 'c172',
//   start: { type: 'runway' | 'approach', airport: 'KLAS', runway: '01L', cold?: bool }
//        | { type: 'air', lat, lon, alt_ft (over the ground), heading (deg) },
//   tod: 0..24 (local solar hour), weather: preset id | 'live',
//   waypoints: [{ lat, lon, name?, radius_m? }],
//   goal: { type: 'land', airport: 'KXTA' } | { type: 'reach', lat, lon, radius_m?, name? },
//   limits: { time_min?: number (0 = none), max_vs_fpm?: number, min_air_s?: number }
// }
// Missions, samples and results are JS objects (Variant).

interface

uses
  qtx.sysutils, sw.js, sw.math;

type
  // Flies along with a mission. update() takes a sample each frame:
  // { lat, lon (deg), agl (m), onGround, vs (m/s, up +), gs (kt), crash: null | cause }
  // and moves `phase` from 'run' to 'success' or 'fail'.
  TMissionRunner = class
  public
    m: Variant;
    goalApt: Variant;
    phase: String;
    t: Float;
    air: Float;      // seconds airborne
    idx: Integer;    // next waypoint
    wasGround: Variant;
    lastVs: Float;
    touch: Variant;
    msg: String;
    msgT: Float;
    // JS `result` (renamed: it clashes with a function's result)
    outcome: Variant;
    constructor Create(am, findAirport: Variant);
    // what to fly to now: {name, lat, lon, kind, r?}
    function target: Variant;
    // one line saying what to do
    function objective: String;
    procedure say(const text: String);
    procedure fail(const why: String);
    procedure update(dt: Float; s: Variant);
    procedure landing(s: Variant);
    procedure finish(tch: Variant);
  end;

function WEATHER_IDS: TStrArray;
function DIFFICULTY: TStrArray;
// great-circle distance in metres between two lat/lon in degrees
function distM(lat1, lon1, lat2, lon2: Float): Float;
// initial true bearing in degrees from 1 to 2
function bearing(lat1, lon1, lat2, lon2: Float): Float;
// a point's place against a runway: {along (m from end 0), across (m, signed), len}
function runwayFrame(rwy: Variant; lat, lon: Float): Variant;
// runway idents compared without leading zeros or case ('01L' = '1l')
function sameRunway(a, b: Variant): Boolean;
// A mission made safe to use (JS `normalize`, renamed: sw.math has one):
// fields checked, numbers clamped, unknown keys dropped. Throws an Error with
// a German message if it cannot be used.
function normalizeMission(m: Variant): Variant;
// the points of a mission's route for a map: [{lat, lon, kind: 'start'|'wp'|'goal', name}]
function routePoints(m, findAirport: Variant): Variant;
// total route length in metres
function routeLength(pts: Variant): Float;
// mm:ss
function clock(t: Float): String;
// the built-in missions (Cessna 172)
function BUILTIN: Variant;
// the player's own missions (this browser)
function customMissions: Variant;
function saveMission(m: Variant): Variant;
procedure deleteMission(const id: String);
function bestOf(const id: String): Variant;
// keeps the best score (then the shorter time); true if this is a new best
function recordBest(const id: String; res: Variant): Boolean;

implementation

const
  FT = 0.3048;
  RE = 6371008.8;

function rad(d: Float): Float; begin result := (d * PI) / 180; end;
function deg(r: Float): Float; begin result := (r * 180) / PI; end;
function clamp(v, a, b: Float): Float; begin result := Min(Max(v, a), b); end;

function WEATHER_IDS: TStrArray;
begin
  result := ['clear', 'few', 'fair', 'scattered', 'broken', 'overcast', 'hazy', 'windy', 'storms', 'rain', 'live'];
end;

function DIFFICULTY: TStrArray;
begin
  result := ['', 'Leicht', 'Mittel', 'Schwer'];
end;

function distM(lat1, lon1, lat2, lon2: Float): Float;
begin
  var p1 := rad(lat1); var p2 := rad(lat2);
  var a := Pow(Sin((p2 - p1) / 2), 2) + Cos(p1) * Cos(p2) * Pow(Sin(rad(lon2 - lon1) / 2), 2);
  result := 2 * RE * ArcSin(Min(1, Sqrt(a)));
end;

function bearing(lat1, lon1, lat2, lon2: Float): Float;
begin
  var p1 := rad(lat1); var p2 := rad(lat2); var dl := rad(lon2 - lon1);
  var y := Sin(dl) * Cos(p2);
  var x := Cos(p1) * Sin(p2) - Sin(p1) * Cos(p2) * Cos(dl);
  result := FMod(deg(ArcTan2(y, x)) + 360, 360);
end;

function runwayFrame(rwy: Variant; lat, lon: Float): Variant;
begin
  var a := rwy.pos[0]; var b := rwy.pos[1];
  var a0 := JNum(a[0]); var a1 := JNum(a[1]);
  var k := Cos(rad(a0));
  var ex := rad(JNum(b[1]) - a1) * k * RE; var ny := rad(JNum(b[0]) - a0) * RE;
  var px := rad(lon - a1) * k * RE; var py := rad(lat - a0) * RE;
  var len := Hypot2(ex, ny);
  if not Truthy(len) then len := 1;
  var ux := ex / len; var uy := ny / len;
  result := NewObj;
  result.along := px * ux + py * uy;
  result.across := px * -uy + py * ux;
  result.len := len;
end;

function noLeadZeros(v: Variant): String;
begin
  asm @result = String(@v).toUpperCase().replace(/^0+/, ''); end;
end;

function sameRunway(a, b: Variant): Boolean;
begin
  result := noLeadZeros(a) = noLeadZeros(b);
end;

// ---------------------------------------------------------------- normalize

function str(v: Variant; max: Integer = 200): String;
begin
  if JTypeOf(v) = 'string' then asm @result = (@v).trim().slice(0, @max); end
  else result := '';
end;

function num(v: Variant; lo, hi, def: Float): Float;
begin
  var n: Float;
  asm @n = Number(@v); end;
  if IsFiniteJS(n) and not SameValue(v, '') and not SameValue(v, JNull) then result := clamp(n, lo, hi)
  else result := def;
end;

function ident(v: Variant): String;
begin
  var s := str(v, 8);
  asm @result = (@s).toUpperCase().replace(/[^A-Z0-9-]/g, ''); end;
end;

function numOf(v: Variant): Float;
begin
  asm @result = Number(@v); end;
end;

// {lat, lon} of p, or an Error naming `what`
function ll(p: Variant; const what: String): Variant;
begin
  var lat := NaN; var lon := NaN;
  if not IsNullish(p) then
  begin
    lat := numOf(p.lat);
    lon := numOf(p.lon);
  end;
  if (not IsFiniteJS(lat)) or (not IsFiniteJS(lon)) or (Abs(lat) > 85) or (Abs(lon) > 180) then
    raise Exception.Create(what + ': Koordinaten fehlen oder sind ungültig.');
  result := NewObj;
  result.lat := lat;
  result.lon := lon;
end;

function base36(x: Float): String;
begin
  asm @result = (@x).toString(36); end;
end;

function newId: String;
begin
  result := 'm-' + base36(DateNow);
end;

function normalizeMission(m: Variant): Variant;
begin
  if (not Truthy(m)) or (JTypeOf(m) <> 'object') then raise Exception.Create('Keine Missionsbeschreibung (JSON-Objekt erwartet).');
  var &out := NewObj;
  var id := str(m.id, 64);
  if id = '' then id := newId;
  &out.id := id;
  var title := str(m.title, 80);
  if title = '' then title := 'Ohne Titel';
  &out.title := title;
  &out.desc := str(m.desc, 600);
  &out.difficulty := MathRound(num(m.difficulty, 1, 3, 1));
  &out.aircraft := 'c172';
  var s := OrElse(m.start, NewObj);
  var stype := s.&type;
  if SameValue(stype, 'air') then
  begin
    var p := ll(s, 'Start');
    var st := NewObj;
    st.&type := 'air'; st.lat := p.lat; st.lon := p.lon;
    st.alt_ft := MathRound(num(s.alt_ft, 300, 30000, 3000));
    st.heading := MathRound(num(s.heading, 0, 359, 0));
    &out.start := st;
  end else if SameValue(stype, 'runway') or SameValue(stype, 'approach') then
  begin
    if ident(s.airport) = '' then raise Exception.Create('Start: Flughafen fehlt.');
    var st := NewObj;
    st.&type := stype;
    st.airport := ident(s.airport);
    st.runway := str(s.runway, 4).ToUpper;
    st.cold := SameValue(stype, 'runway') and Truthy(s.cold);
    &out.start := st;
  end else raise Exception.Create('Start: Art fehlt (runway, approach oder air).');
  &out.tod := num(m.tod, 0, 24, 11);
  var wx: Variant := 'fair';
  for var w in WEATHER_IDS do if SameValue(m.weather, w) then wx := m.weather;
  &out.weather := wx;
  var wps := NewArr;
  if IsArrayJS(m.waypoints) then
  begin
    var src := m.waypoints.slice(0, 30);
    for var i := 0 to ArrLen(src) - 1 do
    begin
      var w := src[i];
      var p := ll(w, 'Wegpunkt ' + IntToStr(i + 1));
      var wp := NewObj;
      wp.lat := p.lat; wp.lon := p.lon;
      var nm := str(w.name, 24);
      if nm = '' then nm := 'WP' + IntToStr(i + 1);
      wp.name := nm;
      wp.radius_m := MathRound(num(w.radius_m, 100, 10000, 1000));
      wps.push(wp);
    end;
  end;
  &out.waypoints := wps;
  var g := OrElse(m.goal, NewObj);
  if SameValue(g.&type, 'land') then
  begin
    if ident(g.airport) = '' then raise Exception.Create('Ziel: Flughafen fehlt.');
    var go := NewObj;
    go.&type := 'land';
    go.airport := ident(g.airport);
    &out.goal := go;
  end else if SameValue(g.&type, 'reach') then
  begin
    var p := ll(g, 'Ziel');
    var go := NewObj;
    go.&type := 'reach'; go.lat := p.lat; go.lon := p.lon;
    go.radius_m := MathRound(num(g.radius_m, 100, 20000, 1000));
    var nm := str(g.name, 24);
    if nm = '' then nm := 'Ziel';
    go.name := nm;
    &out.goal := go;
  end else raise Exception.Create('Ziel: Art fehlt (land oder reach).');
  var l := OrElse(m.limits, NewObj);
  var lim := NewObj;
  lim.time_min := MathRound(num(l.time_min, 0, 600, 0));
  lim.max_vs_fpm := MathRound(num(l.max_vs_fpm, 200, 2000, 700));
  lim.min_air_s := MathRound(num(l.min_air_s, 0, 3600, 20));
  &out.limits := lim;
  result := &out;
end;

function routePoint(lat, lon: Variant; const kind: String; name: Variant): Variant;
begin
  result := NewObj;
  result.lat := lat; result.lon := lon; result.kind := kind; result.name := name;
end;

function routePoints(m, findAirport: Variant): Variant;
begin
  var pts := NewArr;
  var s := m.start;
  if SameValue(s.&type, 'air') then
  begin
    var p := routePoint(s.lat, s.lon, 'start', 'Start');
    p.heading := s.heading;
    pts.push(p);
  end else
  begin
    var a := CallFn(findAirport, s.airport);
    if Truthy(a) then pts.push(routePoint(a.lat, a.lon, 'start', a.ident));
  end;
  for var i := 0 to ArrLen(m.waypoints) - 1 do
  begin
    var w := m.waypoints[i];
    var p := routePoint(w.lat, w.lon, 'wp', w.name);
    p.r := w.radius_m;
    pts.push(p);
  end;
  if SameValue(m.goal.&type, 'land') then
  begin
    var a := CallFn(findAirport, m.goal.airport);
    if Truthy(a) then pts.push(routePoint(a.lat, a.lon, 'goal', a.ident));
  end else
  begin
    var p := routePoint(m.goal.lat, m.goal.lon, 'goal', m.goal.name);
    p.r := m.goal.radius_m;
    pts.push(p);
  end;
  result := pts;
end;

function routeLength(pts: Variant): Float;
begin
  var d: Float := 0;
  for var i := 1 to ArrLen(pts) - 1 do
    d := d + distM(JNum(pts[i - 1].lat), JNum(pts[i - 1].lon), JNum(pts[i].lat), JNum(pts[i].lon));
  result := d;
end;

// ---------------------------------------------------------------- the runner

constructor TMissionRunner.Create(am, findAirport: Variant);
begin
  m := am;
  if SameValue(m.goal.&type, 'land') then goalApt := CallFn(findAirport, m.goal.airport) else goalApt := JNull;
  if SameValue(m.goal.&type, 'land') and not Truthy(goalApt) then
    raise Exception.Create('Zielflughafen ' + JStr(m.goal.airport) + ' nicht gefunden.');
  phase := 'run';
  t := 0;
  air := 0;
  idx := 0;
  wasGround := JNull;
  lastVs := 0;
  touch := JNull;
  msg := '';
  msgT := 0;
  outcome := JNull;
end;

function TMissionRunner.target: Variant;
begin
  var w := m.waypoints[idx];
  if Truthy(w) then
  begin
    result := NewObj;
    result.name := w.name; result.lat := w.lat; result.lon := w.lon; result.kind := 'wp'; result.r := w.radius_m;
    exit;
  end;
  result := NewObj;
  if Truthy(goalApt) then
  begin
    result.name := goalApt.ident; result.lat := goalApt.lat; result.lon := goalApt.lon; result.kind := 'land';
    exit;
  end;
  var g := m.goal;
  result.name := g.name; result.lat := g.lat; result.lon := g.lon; result.kind := 'reach'; result.r := g.radius_m;
end;

function TMissionRunner.objective: String;
begin
  if phase <> 'run' then
  begin
    if Truthy(outcome) and Truthy(outcome.title) then exit(JStr(outcome.title));
    exit('');
  end;
  var tg := target;
  var kind := JStr(tg.kind);
  if kind = 'wp' then exit('Wegpunkt ' + IntToStr(idx + 1) + '/' + IntToStr(ArrLen(m.waypoints)) + ': ' + JStr(tg.name));
  if kind = 'land' then
  begin
    if Truthy(touch) then exit('Ausrollen in ' + JStr(tg.name));
    exit('Landen in ' + JStr(tg.name));
  end;
  result := 'Erreiche ' + JStr(tg.name);
end;

procedure TMissionRunner.say(const text: String);
begin
  msg := text;
  msgT := 4;
end;

procedure TMissionRunner.fail(const why: String);
begin
  phase := 'fail';
  outcome := NewObj;
  outcome.ok := false;
  outcome.title := 'Mission gescheitert';
  outcome.why := why;
  outcome.time := t;
end;

procedure TMissionRunner.update(dt: Float; s: Variant);
begin
  if phase <> 'run' then exit;
  t := t + dt;
  if msgT > 0 then msgT := msgT - dt;
  if Truthy(s.crash) then
  begin
    fail('Absturz (' + JStr(s.crash) + ')');
    exit;
  end;
  var lim := m.limits;
  if Truthy(lim.time_min) and (t > JNum(lim.time_min) * 60) then
  begin
    fail('Zeitlimit von ' + JStr(lim.time_min) + ' min überschritten');
    exit;
  end;
  if not Truthy(s.onGround) then
  begin
    air := air + dt;
    lastVs := JNum(s.vs);
  end;
  // waypoints in order
  var w := m.waypoints[idx];
  if Truthy(w) and (distM(JNum(s.lat), JNum(s.lon), JNum(w.lat), JNum(w.lon)) < JNum(w.radius_m)) then
  begin
    idx := idx + 1;
    say(JStr(w.name) + ' erreicht');
  end;
  var g := m.goal;
  if SameValue(g.&type, 'reach') then
  begin
    if (idx >= ArrLen(m.waypoints)) and (distM(JNum(s.lat), JNum(s.lon), JNum(g.lat), JNum(g.lon)) < JNum(g.radius_m)) then finish(JNull);
  end else landing(s);
  wasGround := s.onGround;
end;

procedure TMissionRunner.landing(s: Variant);
begin
  var a := goalApt;
  var lat := JNum(s.lat); var lon := JNum(s.lon);
  var near := distM(lat, lon, JNum(a.lat), JNum(a.lon)) < 4000;
  var touchdown := SameValue(wasGround, false) and Truthy(s.onGround);
  if touchdown and near and (air >= JNum(m.limits.min_air_s)) then
  begin
    var nw := ArrLen(m.waypoints);
    if idx < nw then
    begin
      fail('Gelandet, bevor alle Wegpunkte abgeflogen waren (' + IntToStr(idx) + '/' + IntToStr(nw) + ')');
      exit;
    end;
    var vs := Abs(lastVs) / FT * 60;
    var maxVs := JNum(m.limits.max_vs_fpm);
    if vs > maxVs then
    begin
      fail('Zu harte Landung: ' + JStr(MathRound(vs)) + ' ft/min (erlaubt ' + JStr(m.limits.max_vs_fpm) + ')');
      exit;
    end;
    // on which runway, how far off its centreline
    var best: Variant := JNull;
    for var i := 0 to ArrLen(a.rwys) - 1 do
    begin
      var r := a.rwys[i];
      if (not Truthy(r.pos[0])) or (not Truthy(r.pos[1])) then continue;
      var f := runwayFrame(r, lat, lon);
      var along := JNum(f.along); var across := JNum(f.across);
      var on := (along >= -30) and (along <= JNum(f.len) + 30) and (Abs(across) <= JNum(r.width) / 2 + 3);
      var c := NewObj;
      c.on := on; c.across := Abs(across); c.rwy := r;
      if (not Truthy(best)) or (on and not Truthy(best.on)) or (SameValue(c.on, best.on) and (JNum(c.across) < JNum(best.across))) then best := c;
    end;
    touch := NewObj;
    touch.vs := vs;
    if Truthy(best) then
    begin
      touch.offset := best.across;
      touch.onRunway := best.on;
      touch.rwy := OrElse(best.rwy, JNull);
    end else
    begin
      touch.offset := JNull;
      touch.onRunway := true;
      touch.rwy := JNull;
    end;
    var extra := '';
    if Truthy(best) then extra := ', ' + Fixed(JNum(best.across), 1) + ' m neben der Mitte';
    say('Aufgesetzt: ' + JStr(MathRound(vs)) + ' ft/min' + extra);
  end;
  // a touch-and-go: it counts again at the next landing
  if Truthy(touch) and (not Truthy(s.onGround)) and (JNum(s.agl) > 15) then touch := JNull;
  if Truthy(touch) and Truthy(s.onGround) and (JNum(s.gs) < 5) then finish(touch);
end;

procedure TMissionRunner.finish(tch: Variant);
begin
  phase := 'success';
  var score: Float := 100;
  var notes := NewArr;
  if Truthy(tch) then
  begin
    var vs := JNum(tch.vs);
    var pv := clamp((vs - 120) / 10, 0, 40);
    score := score - pv;
    var n1 := 'Sinkrate beim Aufsetzen ' + JStr(MathRound(vs)) + ' ft/min';
    if pv > 0 then n1 := n1 + ' (−' + JStr(MathRound(pv)) + ')';
    notes.push(n1);
    if not SameValue(tch.offset, JNull) then
    begin
      var off := JNum(tch.offset);
      var pc := clamp(off * 2.5, 0, 25);
      score := score - pc;
      var n2 := Fixed(off, 1) + ' m neben der Mittellinie';
      if pc >= 1 then n2 := n2 + ' (−' + JStr(MathRound(pc)) + ')';
      notes.push(n2);
    end;
    if not Truthy(tch.onRunway) then
    begin
      score := score - 30;
      notes.push('Neben der Bahn aufgesetzt (−30)');
    end;
  end;
  if Truthy(m.limits.time_min) then
  begin
    var spare := JNum(m.limits.time_min) * 60 - t;
    notes.push(JStr(MathFloor(spare / 60)) + ' min ' + JStr(MathRound(FMod(spare, 60))) + ' s vor dem Zeitlimit');
  end;
  score := MathRound(clamp(score, 0, 100));
  outcome := NewObj;
  outcome.ok := true;
  outcome.title := 'Mission erfüllt';
  outcome.score := score;
  if score >= 85 then outcome.stars := 3 else if score >= 60 then outcome.stars := 2 else outcome.stars := 1;
  outcome.notes := notes;
  outcome.time := t;
end;

function clock(t: Float): String;
begin
  var tt := Max(0, MathFloor(t));
  result := JStr(MathFloor(tt / 60)) + ':' + PadStart(JStr(FMod(tt, 60)), 2, '0');
end;

// ---------------------------------------------------------------- the built-in missions (Cessna 172)

var
  gBuiltin: Variant;

function BUILTIN: Variant;
begin
  if not Truthy(gBuiltin) then
  begin
    var raw: Variant;
    asm
      @raw = [
        {
          id: 'b-circuit', title: 'Platzrunde Egelsbach', difficulty: 1,
          desc: 'Start auf der 26, eine Platzrunde und Landung auf derselben Bahn. Der Klassiker für die erste Stunde.',
          start: { type: 'runway', airport: 'EDFE', runway: '26' }, tod: 10, weather: 'few',
          waypoints: [{ lat: 49.9505, lon: 8.645, name: 'Gegenanflug', radius_m: 900 }],
          goal: { type: 'land', airport: 'EDFE' }, limits: { time_min: 15, max_vs_fpm: 700, min_air_s: 60 },
        },
        {
          id: 'b-area51', title: 'Las Vegas – Area 51', difficulty: 2,
          desc: 'Von Harry Reid International über die Wüste Nevadas nach Groom Lake. Morgens, klare Luft, rund 75 NM.',
          start: { type: 'runway', airport: 'KLAS', runway: '01L' }, tod: 7.5, weather: 'clear',
          waypoints: [{ lat: 36.58, lon: -115.67, name: 'Indian Springs', radius_m: 3000 }],
          goal: { type: 'land', airport: 'KXTA' }, limits: { time_min: 70, max_vs_fpm: 700, min_air_s: 60 },
        },
        {
          id: 'b-final-night', title: 'Nachtanflug Frankfurt', difficulty: 2,
          desc: 'Im Endanflug auf die 25C, es ist dunkel. Anflugbefeuerung und PAPI zeigen den Weg.',
          start: { type: 'approach', airport: 'EDDF', runway: '25C' }, tod: 22, weather: 'clear',
          waypoints: [], goal: { type: 'land', airport: 'EDDF' }, limits: { time_min: 10, max_vs_fpm: 600, min_air_s: 10 },
        },
        {
          id: 'b-canyon', title: 'Grand Canyon Rundflug', difficulty: 2,
          desc: 'Von Grand Canyon Airport zum Rand der Schlucht, über den Colorado und zurück.',
          start: { type: 'runway', airport: 'KGCN', runway: '21' }, tod: 9, weather: 'fair',
          waypoints: [{ lat: 36.0575, lon: -112.1356, name: 'South Rim', radius_m: 1500 }, { lat: 36.1, lon: -112.09, name: 'Colorado', radius_m: 1500 }],
          goal: { type: 'land', airport: 'KGCN' }, limits: { time_min: 40, max_vs_fpm: 700, min_air_s: 60 },
        },
        {
          id: 'b-alps', title: 'Alpenüberquerung', difficulty: 3,
          desc: 'Von Innsbruck durchs Inntal ins Engadin nach Samedan, einem der höchsten Flugplätze Europas (5600 ft).',
          start: { type: 'runway', airport: 'LOWI', runway: '26' }, tod: 11, weather: 'scattered',
          waypoints: [{ lat: 47.13, lon: 10.57, name: 'Landeck', radius_m: 2500 }, { lat: 46.83, lon: 10.48, name: 'Reschenpass', radius_m: 2500 }],
          goal: { type: 'land', airport: 'LSZS' }, limits: { time_min: 75, max_vs_fpm: 700, min_air_s: 60 },
        },
        {
          id: 'b-capetown-wind', title: 'Seitenwind in Kapstadt', difficulty: 3,
          desc: 'Starker, böiger Wind am Kap. Anflug auf die 01 und sauber auf der Mittellinie aufsetzen.',
          start: { type: 'approach', airport: 'FACT', runway: '01' }, tod: 15, weather: 'windy',
          waypoints: [], goal: { type: 'land', airport: 'FACT' }, limits: { time_min: 10, max_vs_fpm: 700, min_air_s: 10 },
        },
        {
          id: 'b-goldengate', title: 'Golden Gate', difficulty: 1,
          desc: 'Luftstart über der Bucht: zur Golden Gate Bridge, an Alcatraz vorbei und in SFO landen.',
          start: { type: 'air', lat: 37.70, lon: -122.55, alt_ft: 1500, heading: 20 }, tod: 18.5, weather: 'hazy',
          waypoints: [{ lat: 37.8199, lon: -122.4783, name: 'Golden Gate', radius_m: 1200 }, { lat: 37.8267, lon: -122.423, name: 'Alcatraz', radius_m: 1200 }],
          goal: { type: 'land', airport: 'KSFO' }, limits: { time_min: 35, max_vs_fpm: 700, min_air_s: 10 },
        },
      ];
    end;
    gBuiltin := NewArr;
    for var i := 0 to ArrLen(raw) - 1 do gBuiltin.push(normalizeMission(raw[i]));
  end;
  result := gBuiltin;
end;

// ---------------------------------------------------------------- storage (this browser)

const
  KEY = 'sw-missions';
  BEST = 'sw-mission-best';

function load(const k: String; def: Variant): Variant;
begin
  try
    var ls := LocalStore;
    var raw := ls.getItem(k);
    if not Truthy(raw) then raw := '';
    result := Coalesce(JsonParse(JStr(raw)), def);
  except
    result := def;
  end;
end;

procedure save(const k: String; v: Variant);
begin
  try
    LocalStore.setItem(k, JsonStringify(v));
  except
  end;
end;

function customMissions: Variant;
begin
  var list := load(KEY, NewArr);
  var &out := NewArr;
  if IsArrayJS(list) then
    for var i := 0 to ArrLen(list) - 1 do
    begin
      try
        &out.push(normalizeMission(list[i]));
      except
      end;
    end;
  result := &out;
end;

function saveMission(m: Variant): Variant;
begin
  m := normalizeMission(m);
  if JStr(m.id).StartsWith('b-') then m.id := newId;
  var all := customMissions;
  var list := NewArr;
  for var i := 0 to ArrLen(all) - 1 do if not SameValue(all[i].id, m.id) then list.push(all[i]);
  list.push(m);
  save(KEY, list);
  result := m;
end;

procedure deleteMission(const id: String);
begin
  var all := customMissions;
  var list := NewArr;
  for var i := 0 to ArrLen(all) - 1 do if not SameValue(all[i].id, id) then list.push(all[i]);
  save(KEY, list);
end;

function bestOf(const id: String): Variant;
begin
  result := OrElse(load(BEST, NewObj)[id], JNull);
end;

function recordBest(const id: String; res: Variant): Boolean;
begin
  var all := load(BEST, NewObj);
  var b := all[id];
  if Truthy(b) and ((JNum(b.score) > JNum(res.score)) or ((JNum(b.score) = JNum(res.score)) and (JNum(b.time) <= JNum(res.time)))) then exit(false);
  var e := NewObj;
  e.score := res.score; e.stars := res.stars; e.time := MathRound(JNum(res.time));
  all[id] := e;
  save(BEST, all);
  result := true;
end;

end.
