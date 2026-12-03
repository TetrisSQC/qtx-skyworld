unit sw.career;

// 1:1 port of NativeJS/src/career.js
// The pilot's career: a logbook of flights, totals, licences and badges.
//
// Pure logic (no DOM): a TFlightRecorder follows one flight from samples the
// flight loop hands it (cheap: a few sums per frame, the airport lookup only
// at take-off and touchdown), and a TCareer keeps the totals, the logbook and
// the badges earned, in a store (localStorage, wrapped, or a Map in tests).
// Nothing here locks anything: every aircraft stays flyable, licences and
// badges are progress only.
//
// Totals, logbook entries, events and the stored data are JS objects (they
// go to JSON); the licences and badges with their tests are Pascal classes.

interface

uses
  qtx.sysutils, sw.js, sw.math;

const
  // airborne this long (s) before a take-off counts, and before a touchdown is a landing (not a bounce)
  AIR_MIN_S = 5;

type
  TCritFmt = function(v: Float): String;

  // a criterion: label, current value, goal (and how to show the value)
  TCrit = class
  public
    &label: String;
    cur, goal: Float;
    fmt: TCritFmt;
  end;
  TCrits = array of TCrit;

  TReqFn = function(t, c: Variant): TCrits;
  TBadgeTest = function(t, c: Variant): Boolean;
  TBadgeProg = function(t, c: Variant): TFloatArray;

  // A licence. Each one needs the one before it. req(totals, career) lists its
  // criteria; it is reached when every criterion is met.
  TLicence = class
  public
    id, short, title, desc: String;
    req: TReqFn;
  end;

  // A badge: test(totals, career) is earned; prog gives [cur, goal] for a bar.
  TBadge = class
  public
    id, title, desc: String;
    test: TBadgeTest;
    prog: TBadgeProg;
  end;

  // the licence reached (JS `{ i, lic, next, crit, frac }`)
  TLicenceState = class
  public
    i: Integer;
    lic, next: TLicence;
    crit: TCrits;
    frac: Float;
  end;

  // Follows one flight. `o`: { aircraft, aircraftName, jet, from (ICAO where
  // it starts, or ''), onGround (starts on the ground), mission (title),
  // nearest (lat, lon) -> ICAO or '' , date }.
  //
  // update(dt, s) with s = { lat, lon, altFt, onGround, vs (m/s, up +), gs
  // (kt), mach, crash (cause or null) } and env() -> { night, imc,
  // crosswindKt, storm } (asked only at a touchdown). Returns the events of
  // this step: [{type: 'takeoff'|'landing'|'stopped'|'crash', ...}].
  TFlightRecorder = class
  public
    o: Variant;
    nearest: Variant;
    date: String;
    from, &to: String;
    blockS, airS, distNm, maxAltFt, maxMach: Float;
    landings: Variant;
    visited: Variant;
    tookOff: Boolean;
    wasGround: Boolean;
    airRun, lastVs, stopT: Float;
    liftAt: Variant;
    crash: Variant;
    done: Boolean;
    constructor Create; overload;
    constructor Create(ao: Variant); overload;
    function update(dt: Float; s: Variant): Variant; overload;
    function update(dt: Float; s: Variant; env: Variant): Variant; overload;
    procedure visit(const id: String);
    // whether there is anything worth a logbook line
    function worthLogging: Boolean;
    // the logbook entry so far (the flight goes on)
    function entry(res: Variant): Variant; overload;
    function entry: Variant; overload;
    // end it: the entry (or null if nothing happened worth keeping)
    function finish(res: Variant): Variant; overload;
    function finish: Variant; overload;
  end;

  TCareer = class
  public
    store: Variant;
    now: Variant;
    d: Variant;
    constructor Create; overload;
    constructor Create(astore: Variant); overload;
    constructor Create(astore, anow: Variant); overload;
    function totals: Variant;
    function flights: Variant;
    procedure save;
    // the licence reached
    function licence: TLicenceState; overload;
    function licence(t: Variant): TLicenceState; overload;
    // Look for badges and licences newly earned, with the totals so far plus
    // a flight still under way (its entry, not saved). Earned ones are kept.
    // Returns [{ kind: 'badge'|'licence', id, title }].
    function check(pending: Variant): Variant; overload;
    function check: Variant; overload;
    // a finished flight into the logbook and the totals; returns what was newly earned
    function commit(e: Variant): Variant;
    // a mission result (TMissionRunner.outcome)
    function mission(const id, title: String; res: Variant): Variant;
    // the logbook, newest first
    function logbook: Variant;
    function exportJson(pilot: String = ''): String;
    // replace everything by an exported file's content; returns the pilot's name in it
    function importJson(const text: String): String;
    procedure reset;
  end;

function GRADES: Variant;
// the grade of a touchdown by its sink rate (ft/min, positive down)
function gradeTouchdown(fpm: Float): Variant;
// great-circle distance (m)
function careerDistM(lat1, lon1, lat2, lon2: Float): Float;
// the nearest airport within maxM of a point (degrees), or null
function nearestAirport(airports: Variant; lat, lon: Float; maxM: Float = 6000): Variant;
function emptyTotals: Variant;
// the totals with one more flight (pure)
function addFlight(t, e: Variant): Variant;
function LICENCES: array of TLicence;
function BADGES: array of TBadge;
// how far the criteria are met, 0..1 (1 for none)
function fraction(const cs: TCrits): Float;
// the highest licence reached (an index into LICENCES): each needs the one before
function licenceLevel(t: Variant): Integer; overload;
function licenceLevel(t, c: Variant): Integer; overload;
// localStorage under a prefix, every access guarded: {get, set, del}
function localStore(prefix: String = 'sw-career'): Variant;
// a store in memory (tests): {get, set, del, map}
function memoryStore: Variant;
// seconds as h:mm
function hhmmDur(s: Variant): String;
function RESULT_TEXT: Variant;
function GRADE_TEXT: Variant;

implementation

const
  NM = 1852;
  // after a landing, standing (ground speed under STOP_KT) this long (s) ends the flight
  STOP_KT = 3;
  STOP_S = 4;
  LOG_MAX = 500;
  H = 3600;

function FPM: Float; begin result := 196.850394; end; // m/s -> ft/min

// ---------------------------------------------------------------- touchdowns

var
  gGrades: Variant;

function GRADES: Variant;
begin
  if not Truthy(gGrades) then
    asm
      @gGrades = [
        { id: 'butter', max: 120, label: 'butterweich' },
        { id: 'good', max: 300, label: 'gut' },
        { id: 'firm', max: 600, label: 'fest' },
        { id: 'hard', max: Infinity, label: 'hart' },
      ];
    end;
  result := gGrades;
end;

function gradeTouchdown(fpm: Float): Variant;
begin
  var v := Abs(fpm);
  var g := GRADES;
  for var i := 0 to ArrLen(g) - 1 do if v < JNum(g[i].max) then exit(g[i]);
  result := g[ArrLen(g) - 1];
end;

// ---------------------------------------------------------------- airports

function careerDistM(lat1, lon1, lat2, lon2: Float): Float;
begin
  var r := PI / 180;
  var a := Pow(Sin(((lat2 - lat1) * r) / 2), 2) + Cos(lat1 * r) * Cos(lat2 * r) * Pow(Sin(((lon2 - lon1) * r) / 2), 2);
  result := 2 * 6371000 * ArcSin(Min(1, Sqrt(a)));
end;

function nearestAirport(airports: Variant; lat, lon: Float; maxM: Float = 6000): Variant;
begin
  if not Truthy(airports) then exit(JNull);
  var dLat := maxM / 111000 + 0.01;
  var best: Variant := JNull;
  var bd := maxM;
  for var i := 0 to ArrLen(airports) - 1 do
  begin
    var a := airports[i];
    if (Abs(JNum(a.lat) - lat) > dLat) or (JNum(a.kind) < 0) then continue;
    var d := careerDistM(lat, lon, JNum(a.lat), JNum(a.lon));
    if d < bd then
    begin
      bd := d;
      best := a;
    end;
  end;
  result := best;
end;

// ---------------------------------------------------------------- one flight

function emptyNearest(lat, lon: Variant): Variant;
begin
  result := '';
end;

function isoNow: String;
begin
  asm @result = new Date().toISOString(); end;
end;

constructor TFlightRecorder.Create;
begin
  Create(NewObj);
end;

constructor TFlightRecorder.Create(ao: Variant);
begin
  o := ao;
  if Truthy(o.nearest) then nearest := o.nearest
  else asm @nearest = @emptyNearest; end;
  if Truthy(o.date) then date := JStr(o.date) else date := isoNow;
  if Truthy(o.from) then from := JStr(o.from) else from := '';
  &to := '';
  blockS := 0; airS := 0; distNm := 0; maxAltFt := 0; maxMach := 0;
  landings := NewArr;
  visited := NewArr;
  tookOff := false;
  wasGround := not SameValue(o.onGround, false);
  airRun := 0; lastVs := 0; stopT := 0;
  liftAt := Undefined;
  crash := JNull;
  done := false;
end;

function TFlightRecorder.update(dt: Float; s: Variant): Variant;
begin
  result := update(dt, s, Undefined);
end;

function TFlightRecorder.update(dt: Float; s: Variant; env: Variant): Variant;
begin
  var ev := NewArr;
  if done then exit(ev);
  blockS := blockS + dt;
  if Truthy(s.crash) then
  begin
    crash := s.crash;
    var c := NewObj;
    c.&type := 'crash'; c.cause := s.crash;
    ev.push(c);
    exit(ev);
  end;
  if JNum(s.altFt) > maxAltFt then maxAltFt := JNum(s.altFt);
  if JNum(OrElse(s.mach, 0)) > maxMach then maxMach := JNum(s.mach);
  var gs := JNum(OrElse(s.gs, 0));
  if not Truthy(s.onGround) then
  begin
    airRun := airRun + dt;
    airS := airS + dt;
    distNm := distNm + (gs * dt) / 3600;
    lastVs := JNum(OrElse(s.vs, 0));
    stopT := 0;
    if (not tookOff) and (airRun >= AIR_MIN_S) then
    begin
      tookOff := true;
      // a take-off from the ground: where from (an air start keeps the airport it was given)
      if (not SameValue(o.onGround, false)) and Truthy(liftAt) then
      begin
        var id := CallFn(nearest, liftAt[0], liftAt[1]);
        if Truthy(id) then
        begin
          from := JStr(id);
          visit(from);
        end;
      end;
      var t := NewObj;
      t.&type := 'takeoff'; t.from := from;
      ev.push(t);
    end;
    if wasGround then liftAt := Arr([s.lat, s.lon]);
    wasGround := false;
    exit(ev);
  end;
  // on the ground
  if (not wasGround) and (airRun >= AIR_MIN_S) then
  begin
    var fpm := Max(-lastVs, 0) * FPM;
    var e: Variant := NewObj;
    if not IsUndef(env) then e := OrElse(CallFn(env), NewObj);
    var id := JStr(OrElse(CallFn(nearest, s.lat, s.lon), ''));
    var l := NewObj;
    l.fpm := MathRound(fpm);
    l.grade := gradeTouchdown(fpm).id;
    l.at := id;
    l.night := Truthy(e.night);
    l.imc := Truthy(e.imc);
    l.crosswindKt := MathRound(JNum(OrElse(e.crosswindKt, 0)));
    l.storm := Truthy(e.storm);
    landings.push(l);
    if id <> '' then
    begin
      &to := id;
      visit(id);
    end else &to := '';
    var le := NewObj;
    le.&type := 'landing';
    ObjAssign(le, l);
    ev.push(le);
  end;
  if not wasGround then airRun := 0;
  wasGround := true;
  // standing after a landing: the flight is over
  if (ArrLen(landings) > 0) and (gs < STOP_KT) then
  begin
    stopT := stopT + dt;
    if stopT >= STOP_S then
    begin
      var st := NewObj;
      st.&type := 'stopped';
      ev.push(st);
    end;
  end else stopT := 0;
  result := ev;
end;

procedure TFlightRecorder.visit(const id: String);
begin
  if (id <> '') and not Truthy(visited.includes(id)) then visited.push(id);
end;

function TFlightRecorder.worthLogging: Boolean;
begin
  result := Truthy(crash) or (ArrLen(landings) > 0) or (airS >= 10);
end;

function TFlightRecorder.entry: Variant;
begin
  result := entry(JNull);
end;

function TFlightRecorder.entry(res: Variant): Variant;
begin
  var n := ArrLen(landings);
  var best: Variant := JNull;
  if n > 0 then
  begin
    var m := Inf;
    for var i := 0 to n - 1 do m := Min(m, JNum(landings[i].fpm));
    best := m;
  end;
  var rs: Variant := res;
  if not Truthy(rs) then
  begin
    if Truthy(crash) then rs := 'crashed'
    else if (n > 0) and wasGround then rs := 'landed'
    else rs := 'aborted';
  end;
  var e := NewObj;
  e.date := date;
  e.aircraft := OrElse(o.aircraft, 'c172');
  e.aircraftName := OrElse(OrElse(o.aircraftName, o.aircraft), 'Cessna 172');
  e.jet := Truthy(o.jet);
  e.from := from;
  if SameValue(rs, 'landed') then e.&to := &to else e.&to := '';
  e.airS := MathRound(airS);
  e.blockS := MathRound(blockS);
  e.landings := n;
  e.bestFpm := best;
  if IsNullish(best) then e.grade := JNull else e.grade := gradeTouchdown(JNum(best)).id;
  var tds := NewArr;
  for var i := 0 to n - 1 do tds.push(ObjAssign(NewObj, landings[i]));
  e.touchdowns := tds;
  e.maxAltFt := MathRound(maxAltFt);
  e.maxMach := MathRound(maxMach * 100) / 100;
  e.distNm := MathRound(distNm * 10) / 10;
  e.visited := visited.slice();
  e.mission := OrElse(o.mission, '');
  e.result := rs;
  e.cause := OrElse(crash, '');
  result := e;
end;

function TFlightRecorder.finish: Variant;
begin
  result := finish(JNull);
end;

function TFlightRecorder.finish(res: Variant): Variant;
begin
  if done then exit(JNull);
  done := true;
  if worthLogging then result := entry(res) else result := JNull;
end;

// ---------------------------------------------------------------- totals

function emptyTotals: Variant;
begin
  asm
    @result = {
      flights: 0, airS: 0, blockS: 0, landings: 0, distNm: 0,
      airports: [], byAircraft: {},
      bestFpm: null, butter: 0, night: 0, imc: 0, crosswind: 0, storm: 0,
      maxAltFt: 0, maxMach: 0, longestS: 0, crossCountry: 0, crashes: 0,
    };
  end;
end;

function structClone(v: Variant): Variant;
begin
  asm @result = structuredClone(@v); end;
end;

function num0(v: Variant): Float;
begin
  result := JNum(OrElse(v, 0));
end;

function addFlight(t, e: Variant): Variant;
begin
  var n := structClone(t);
  n.flights := JNum(n.flights) + 1;
  n.airS := JNum(n.airS) + num0(e.airS);
  n.blockS := JNum(n.blockS) + num0(e.blockS);
  n.landings := JNum(n.landings) + num0(e.landings);
  n.distNm := MathRound((JNum(n.distNm) + num0(e.distNm)) * 10) / 10;
  var vis := OrElse(e.visited, NewArr);
  for var i := 0 to ArrLen(vis) - 1 do if not Truthy(n.airports.includes(vis[i])) then n.airports.push(vis[i]);
  var a := n.byAircraft[e.aircraft];
  if not Truthy(a) then
  begin
    a := NewObj;
    a.name := OrElse(e.aircraftName, e.aircraft);
    a.airS := 0; a.landings := 0; a.flights := 0; a.jet := Truthy(e.jet);
    n.byAircraft[e.aircraft] := a;
  end;
  a.airS := JNum(a.airS) + num0(e.airS);
  a.landings := JNum(a.landings) + num0(e.landings);
  a.flights := JNum(a.flights) + 1;
  var tds := OrElse(e.touchdowns, NewArr);
  for var i := 0 to ArrLen(tds) - 1 do
  begin
    var l := tds[i];
    if IsNullish(n.bestFpm) or (JNum(l.fpm) < JNum(n.bestFpm)) then n.bestFpm := l.fpm;
    if SameValue(l.grade, 'butter') then n.butter := JNum(n.butter) + 1;
    if Truthy(l.night) then n.night := JNum(n.night) + 1;
    if Truthy(l.imc) then n.imc := JNum(n.imc) + 1;
    if JNum(l.crosswindKt) >= 10 then n.crosswind := JNum(n.crosswind) + 1;
    if Truthy(l.storm) then n.storm := JNum(n.storm) + 1;
  end;
  n.maxAltFt := Max(JNum(n.maxAltFt), num0(e.maxAltFt));
  n.maxMach := Max(JNum(n.maxMach), num0(e.maxMach));
  n.longestS := Max(JNum(n.longestS), num0(e.airS));
  if SameValue(e.result, 'landed') and Truthy(e.from) and Truthy(e.&to) and not SameValue(e.from, e.&to) then n.crossCountry := JNum(n.crossCountry) + 1;
  if SameValue(e.result, 'crashed') then n.crashes := JNum(n.crashes) + 1;
  result := n;
end;

// ---------------------------------------------------------------- licences and badges

function objValues(v: Variant): Variant;
begin
  asm @result = Object.values(@v); end;
end;

function jetS(t: Variant): Float;
begin
  var vs := objValues(t.byAircraft);
  result := 0;
  for var i := 0 to ArrLen(vs) - 1 do
    if Truthy(vs[i].jet) then result := result + JNum(vs[i].airS) else result := result + 0;
end;

function jetLandings(t: Variant): Float;
begin
  var vs := objValues(t.byAircraft);
  result := 0;
  for var i := 0 to ArrLen(vs) - 1 do
    if Truthy(vs[i].jet) then result := result + JNum(vs[i].landings) else result := result + 0;
end;

function missionsDone(c: Variant): Integer;
begin
  result := ObjKeys(OrElse(c.missions, NewObj)).Length;
end;

function threeStars(c: Variant): Integer;
begin
  var vs := objValues(OrElse(c.missions, NewObj));
  result := 0;
  for var i := 0 to ArrLen(vs) - 1 do if JNum(vs[i].stars) >= 3 then result := result + 1;
end;

function fmtFloor(v: Float): String;
begin
  result := JStr(MathFloor(v));
end;

function hours(v: Float): String;
begin
  var f := Fixed(v / H, 1);
  asm @result = (@f).replace('.', ','); end;
end;

function crit(const lab: String; cur, goal: Float; fmt: TCritFmt = nil): TCrit;
begin
  result := TCrit.Create;
  result.&label := lab;
  result.cur := cur;
  result.goal := goal;
  if Assigned(fmt) then result.fmt := fmt else result.fmt := fmtFloor;
end;

function lic(const id, short, title, desc: String; req: TReqFn): TLicence;
begin
  result := TLicence.Create;
  result.id := id; result.short := short; result.title := title; result.desc := desc;
  result.req := req;
end;

var
  gLicences: array of TLicence;
  gBadges: array of TBadge;

function LICENCES: array of TLicence;
begin
  if gLicences.Length = 0 then
  begin
    gLicences.Add(lic('student', 'SPL', 'Flugschüler', 'Der Anfang jeder Laufbahn.',
      function (t, c: Variant): TCrits begin result := []; end));
    gLicences.Add(lic('ppl', 'PPL', 'Privatpilot (PPL)', '5 Stunden Flugzeit und 10 Landungen.',
      function (t, c: Variant): TCrits begin result := [crit('Flugzeit (h)', JNum(t.airS), 5 * H, hours), crit('Landungen', JNum(t.landings), 10)]; end));
    gLicences.Add(lic('night', 'NFQ', 'Nachtflug (NFQ)', '5 Landungen bei Nacht.',
      function (t, c: Variant): TCrits begin result := [crit('Nachtlandungen', JNum(t.night), 5)]; end));
    gLicences.Add(lic('ifr', 'IFR', 'Instrumentenflug (IFR)', '15 Stunden und 3 Landungen bei schlechter Sicht (unter 5 km oder tiefe geschlossene Wolken).',
      function (t, c: Variant): TCrits begin result := [crit('Flugzeit (h)', JNum(t.airS), 15 * H, hours), crit('Landungen bei schlechter Sicht', JNum(t.imc), 3)]; end));
    gLicences.Add(lic('cpl', 'CPL', 'Berufspilot (CPL)', '30 Stunden, 50 Landungen, 10 Flughäfen und 5 Überlandflüge.',
      function (t, c: Variant): TCrits begin result := [crit('Flugzeit (h)', JNum(t.airS), 30 * H, hours), crit('Landungen', JNum(t.landings), 50), crit('Flughäfen', ArrLen(t.airports), 10), crit('Überlandflüge', JNum(t.crossCountry), 5)]; end));
    gLicences.Add(lic('jet', 'TR', 'Jet-Typenberechtigung', '3 Stunden und 5 Landungen in einem Jet (Boeing 747 oder F/A-18).',
      function (t, c: Variant): TCrits begin result := [crit('Jet-Flugzeit (h)', jetS(t), 3 * H, hours), crit('Jet-Landungen', jetLandings(t), 5)]; end));
    gLicences.Add(lic('atpl', 'ATPL', 'Verkehrspilot (ATPL)', '100 Stunden, 150 Landungen, 25 Flughäfen.',
      function (t, c: Variant): TCrits begin result := [crit('Flugzeit (h)', JNum(t.airS), 100 * H, hours), crit('Landungen', JNum(t.landings), 150), crit('Flughäfen', ArrLen(t.airports), 25)]; end));
  end;
  result := gLicences;
end;

function badge(const id, title, desc: String; test: TBadgeTest; prog: TBadgeProg): TBadge;
begin
  result := TBadge.Create;
  result.id := id; result.title := title; result.desc := desc;
  result.test := test; result.prog := prog;
end;

function b747Landings(t: Variant): Float;
begin
  var b := t.byAircraft.b747;
  if Truthy(b) then result := JNum(OrElse(b.landings, 0)) else result := 0;
end;

function BADGES: array of TBadge;
begin
  if gBadges.Length = 0 then
  begin
    gBadges.Add(badge('first-landing', 'Erste Landung', 'Die erste Landung nach einem Start.',
      lambda (t, c: Variant): Boolean => JNum(t.landings) >= 1, function (t, c: Variant): TFloatArray begin result := [JNum(t.landings), 1]; end));
    gBadges.Add(badge('butter', 'Butterweich', 'Aufsetzen mit weniger als 120 ft/min.',
      lambda (t, c: Variant): Boolean => JNum(t.butter) >= 1, function (t, c: Variant): TFloatArray begin result := [JNum(t.butter), 1]; end));
    gBadges.Add(badge('butter10', 'Samtpfote', '10 butterweiche Landungen.',
      lambda (t, c: Variant): Boolean => JNum(t.butter) >= 10, function (t, c: Variant): TFloatArray begin result := [JNum(t.butter), 10]; end));
    gBadges.Add(badge('night', 'Nachteule', 'Eine Landung bei Nacht.',
      lambda (t, c: Variant): Boolean => JNum(t.night) >= 1, function (t, c: Variant): TFloatArray begin result := [JNum(t.night), 1]; end));
    gBadges.Add(badge('crosswind', 'Seitenwind-Profi', 'Landung mit mindestens 10 kt Seitenwind.',
      lambda (t, c: Variant): Boolean => JNum(t.crosswind) >= 1, function (t, c: Variant): TFloatArray begin result := [JNum(t.crosswind), 1]; end));
    gBadges.Add(badge('storm', 'Sturmreiter', 'Landung bei Gewitter oder Sturm (ab 25 kt Wind).',
      lambda (t, c: Variant): Boolean => JNum(t.storm) >= 1, function (t, c: Variant): TFloatArray begin result := [JNum(t.storm), 1]; end));
    gBadges.Add(badge('cross-country', 'Überlandflug', 'Auf einem anderen Flughafen landen als dem, wo du gestartet bist.',
      lambda (t, c: Variant): Boolean => JNum(t.crossCountry) >= 1, function (t, c: Variant): TFloatArray begin result := [JNum(t.crossCountry), 1]; end));
    gBadges.Add(badge('airports10', 'Weltenbummler', '10 verschiedene Flughäfen besucht.',
      lambda (t, c: Variant): Boolean => ArrLen(t.airports) >= 10, function (t, c: Variant): TFloatArray begin result := [ArrLen(t.airports), 10]; end));
    gBadges.Add(badge('nm1000', 'Langstrecke', '1000 NM insgesamt geflogen.',
      lambda (t, c: Variant): Boolean => JNum(t.distNm) >= 1000, function (t, c: Variant): TFloatArray begin result := [JNum(t.distNm), 1000]; end));
    gBadges.Add(badge('endurance', 'Sitzfleisch', 'Ein Flug mit mehr als 2 Stunden in der Luft.',
      lambda (t, c: Variant): Boolean => JNum(t.longestS) >= 2 * H, function (t, c: Variant): TFloatArray begin result := [JNum(t.longestS) / 60, 120]; end));
    gBadges.Add(badge('fl300', 'Höhenflug', 'Über 30 000 ft Höhe.',
      lambda (t, c: Variant): Boolean => JNum(t.maxAltFt) >= 30000, function (t, c: Variant): TFloatArray begin result := [JNum(t.maxAltFt), 30000]; end));
    gBadges.Add(badge('mach1', 'Überschall', 'Mach 1 überschreiten (F/A-18 Hornet).',
      lambda (t, c: Variant): Boolean => JNum(t.maxMach) >= 1, function (t, c: Variant): TFloatArray begin result := [JNum(t.maxMach) * 100, 100]; end));
    gBadges.Add(badge('jumbo', 'Jumbo-Kapitän', 'Eine Boeing 747 landen.',
      lambda (t, c: Variant): Boolean => b747Landings(t) >= 1, function (t, c: Variant): TFloatArray begin result := [b747Landings(t), 1]; end));
    gBadges.Add(badge('mission', 'Auftrag erfüllt', 'Eine Mission geschafft.',
      lambda (t, c: Variant): Boolean => missionsDone(c) >= 1, function (t, c: Variant): TFloatArray begin result := [missionsDone(c), 1]; end));
    gBadges.Add(badge('stars', 'Drei Sterne', 'Drei Missionen mit drei Sternen.',
      lambda (t, c: Variant): Boolean => threeStars(c) >= 3, function (t, c: Variant): TFloatArray begin result := [threeStars(c), 3]; end));
    gBadges.Add(badge('crash', 'Bruchpilot', 'Der erste Absturz. Passiert den Besten.',
      lambda (t, c: Variant): Boolean => JNum(t.crashes) >= 1, function (t, c: Variant): TFloatArray begin result := [JNum(t.crashes), 1]; end));
  end;
  result := gBadges;
end;

function fraction(const cs: TCrits): Float;
begin
  if cs.Length = 0 then exit(1);
  var s: Float := 0;
  for var c in cs do s := s + Min(c.cur / c.goal, 1);
  result := s / cs.Length;
end;

function licenceLevel(t: Variant): Integer;
begin
  result := licenceLevel(t, NewObj);
end;

function licenceLevel(t, c: Variant): Integer;
begin
  var ls := LICENCES;
  var i := 0;
  while (i + 1 < ls.Length) and (fraction(ls[i + 1].req(t, c)) >= 1) do i := i + 1;
  result := i;
end;

// ---------------------------------------------------------------- storage

function lsOrNull: Variant;
begin
  asm try { @result = globalThis.localStorage || null; } catch (e) { @result = null; } end;
end;

function localStore(prefix: String = 'sw-career'): Variant;
begin
  var getF := function (k: Variant): Variant
    begin
      try
        var ls := lsOrNull;
        if IsNullish(ls) then result := JNull
        else result := Coalesce(ls.getItem(prefix + '-' + JStr(k)), JNull);
      except
        result := JNull;
      end;
    end;
  var setF := procedure (k, v: Variant)
    begin
      try
        var ls := lsOrNull;
        if not IsNullish(ls) then ls.setItem(prefix + '-' + JStr(k), v);
      except
      end;
    end;
  var delF := procedure (k: Variant)
    begin
      try
        var ls := lsOrNull;
        if not IsNullish(ls) then ls.removeItem(prefix + '-' + JStr(k));
      except
      end;
    end;
  result := NewObj;
  asm (@result).get = @getF; (@result).set = @setF; (@result).del = @delF; end;
end;

function memoryStore: Variant;
begin
  var m := NewMap;
  var getF := function (k: Variant): Variant
    begin
      if Truthy(m.has(k)) then result := m.get(k) else result := JNull;
    end;
  var setF := procedure (k, v: Variant) begin m.set(k, JStr(v)); end;
  var delF := procedure (k: Variant) begin m.delete(k); end;
  result := NewObj;
  asm (@result).get = @getF; (@result).set = @setF; (@result).del = @delF; end;
  result.map := m;
end;

function fresh: Variant;
begin
  result := NewObj;
  result.v := 1;
  result.totals := emptyTotals;
  result.flights := NewArr;
  result.missions := NewObj;
  result.earned := NewObj;
end;

function isObj(v: Variant): Boolean;
begin
  result := Truthy(v) and (JTypeOf(v) = 'object');
end;

function finiteNonNeg(v: Variant): Boolean;
begin
  asm @result = Number.isFinite(@v) && @v >= 0; end;
end;

function finiteNum(v: Variant): Boolean;
begin
  asm @result = Number.isFinite(@v); end;
end;

// clean up data from storage or an import (numbers, arrays, known fields)
function sanitize(d: Variant): Variant;
begin
  if (not isObj(d)) or (not Truthy(d.totals)) or (not IsArrayJS(d.flights)) then raise Exception.Create('Keine Karriere-Datei.');
  var c := fresh;
  var t := ObjAssign(emptyTotals, d.totals);
  var def0 := emptyTotals;
  for var k in ObjKeys(def0) do
  begin
    var df := def0[k];
    if (JTypeOf(df) = 'number') and not finiteNonNeg(t[k]) then t[k] := df;
  end;
  if not (SameValue(t.bestFpm, JNull) or finiteNum(t.bestFpm)) then t.bestFpm := JNull;
  var aps := NewArr;
  if IsArrayJS(t.airports) then
    for var i := 0 to ArrLen(t.airports) - 1 do
      if JTypeOf(t.airports[i]) = 'string' then aps.push(t.airports[i].slice(0, 8));
  t.airports := aps;
  if not isObj(t.byAircraft) then t.byAircraft := NewObj;
  c.totals := t;
  var fl := NewArr;
  for var i := 0 to ArrLen(d.flights) - 1 do if isObj(d.flights[i]) then fl.push(d.flights[i]);
  c.flights := fl.slice(-LOG_MAX);
  if isObj(d.missions) then c.missions := d.missions else c.missions := NewObj;
  if isObj(d.earned) then c.earned := d.earned else c.earned := NewObj;
  result := c;
end;

// ---------------------------------------------------------------- the career

function newDate: Variant;
begin
  asm @result = new Date(); end;
end;

constructor TCareer.Create;
begin
  Create(localStore);
end;

constructor TCareer.Create(astore: Variant);
var nowF: Variant;
begin
  asm @nowF = @newDate; end;
  Create(astore, nowF);
end;

constructor TCareer.Create(astore, anow: Variant);
begin
  store := astore;
  now := anow;
  d := fresh;
  try
    var raw := store.get('data');
    if Truthy(raw) then d := sanitize(JsonParse(JStr(raw)));
  except
    d := fresh;
  end;
end;

function TCareer.totals: Variant; begin result := d.totals; end;
function TCareer.flights: Variant; begin result := d.flights; end;

procedure TCareer.save;
begin
  store.set('data', JsonStringify(d));
end;

function TCareer.licence: TLicenceState;
begin
  result := licence(d.totals);
end;

function TCareer.licence(t: Variant): TLicenceState;
begin
  var ls := LICENCES;
  var i := licenceLevel(t, d);
  result := TLicenceState.Create;
  result.i := i;
  result.lic := ls[i];
  if i + 1 < ls.Length then result.next := ls[i + 1] else result.next := nil;
  if Assigned(result.next) then
  begin
    result.crit := result.next.req(t, d);
    result.frac := fraction(result.crit);
  end else
  begin
    result.crit := [];
    result.frac := 1;
  end;
end;

function TCareer.check: Variant;
begin
  result := check(JNull);
end;

function TCareer.check(pending: Variant): Variant;
begin
  var t: Variant;
  if Truthy(pending) then t := addFlight(d.totals, pending) else t := d.totals;
  var &out := NewArr;
  var when := JStr(CallFn(now).toISOString());
  for var b in BADGES do
  begin
    if (not Truthy(d.earned[b.id])) and b.test(t, d) then
    begin
      d.earned[b.id] := when;
      var e := NewObj;
      e.kind := 'badge'; e.id := b.id; e.title := b.title;
      &out.push(e);
    end;
  end;
  var was: Integer;
  if IsNullish(d.licenceSeen) then was := licenceLevel(d.totals, d) else was := Round(JNum(d.licenceSeen));
  var nowL := licenceLevel(t, d);
  if nowL > was then
    for var i := was + 1 to nowL do
    begin
      var e := NewObj;
      e.kind := 'licence'; e.id := LICENCES[i].id; e.title := LICENCES[i].title;
      &out.push(e);
    end;
  d.licenceSeen := Max(was, nowL);
  if ArrLen(&out) > 0 then save;
  result := &out;
end;

function TCareer.commit(e: Variant): Variant;
begin
  if not Truthy(e) then exit(NewArr);
  var news := check(e);
  d.totals := addFlight(d.totals, e);
  d.flights.push(e);
  if ArrLen(d.flights) > LOG_MAX then d.flights.splice(0, ArrLen(d.flights) - LOG_MAX);
  save;
  result := news;
end;

function TCareer.mission(const id, title: String; res: Variant): Variant;
begin
  if IsNullish(res) or not Truthy(res.ok) then exit(NewArr);
  var m := d.missions[id];
  if not Truthy(m) then
  begin
    m := NewObj;
    m.title := title; m.score := 0; m.stars := 0; m.done := 0;
  end;
  m.title := title;
  m.done := JNum(m.done) + 1;
  m.score := Max(JNum(m.score), num0(res.score));
  m.stars := Max(JNum(m.stars), num0(res.stars));
  d.missions[id] := m;
  save;
  result := check;
end;

function TCareer.logbook: Variant;
begin
  result := d.flights.slice().reverse();
end;

function TCareer.exportJson(pilot: String = ''): String;
begin
  var o := NewObj;
  o.app := 'skyworld-career';
  o.v := 1;
  o.pilot := pilot;
  o.exported := CallFn(now).toISOString();
  ObjAssign(o, d);
  result := JsonStringify(o, JNull, 1);
end;

function TCareer.importJson(const text: String): String;
begin
  var dd: Variant;
  try
    dd := JsonParse(text);
  except
    raise Exception.Create('Die Datei ist kein gültiges JSON.');
  end;
  d := sanitize(dd);
  d.licenceSeen := licenceLevel(d.totals, d);
  save;
  if JTypeOf(dd.pilot) = 'string' then result := JStr(dd.pilot.slice(0, 24)) else result := '';
end;

procedure TCareer.reset;
begin
  d := fresh;
  store.del('data');
end;

// ---------------------------------------------------------------- formatting

function hhmmDur(s: Variant): String;
begin
  var m := MathRound(num0(s) / 60);
  result := JStr(MathFloor(m / 60)) + ':' + PadStart(JStr(FMod(m, 60)), 2, '0');
end;

function RESULT_TEXT: Variant;
begin
  result := NewObj;
  result.landed := 'Gelandet';
  result.crashed := 'Abgestürzt';
  result.aborted := 'Abgebrochen';
end;

function GRADE_TEXT: Variant;
begin
  result := NewObj;
  var g := GRADES;
  for var i := 0 to ArrLen(g) - 1 do result[g[i].id] := g[i].&label;
end;

end.
