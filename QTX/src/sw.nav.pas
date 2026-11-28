unit sw.nav;

// 1:1 port of NativeJS/src/nav.js
// Radio navigation (port of src/nav.rs): VORs and NDBs from OurAirports'
// navaids (public domain; public/navaids.tsv.gz, the Rust assets file), and
// an ILS on each paved runway end of 1500 m and more at the medium and large
// airports, made from the runway itself (localizer at the far end, a 3° glide
// slope down to the aiming point, see `aimDist`). What the needles show is
// worked out the way the receivers do: the radial from a VOR against the OBS,
// the angle off a localizer and above a glide slope antenna, the bearing to an NDB.
//
// The world has no magnetic variation (see gauges), so radials and courses
// are true. Latitudes and longitudes here are in degrees, as in nav.rs.
//
// Stations stay plain JS objects (Variant): { kind, ident, name, freqKhz,
// lat, lon, elev, dme, course, thr: [lat, lon], aim }.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo;

type
  Kind = class
  public
    const Vor = 'VOR'; const Ndb = 'NDB'; const Ils = 'ILS';
  end;

  // The radios: NAV 1, the ADF, the OBS and the altimeter setting (null: the QNH).
  TRadios = class
  public
    nav: Variant;
    obs: Float;
    adf: Variant;
    baro: Variant;
    constructor Create;
    // Tunes NAV 1, setting the OBS to fly straight to a VOR (or the runway's course).
    procedure tuneNav(st: Variant; const pos: TVec);
    procedure tuneAdf(st: Variant);
    // The altimeter setting (hPa), given the QNH.
    function setting(qnh: Float): Float;
    // How far the altimeter reads above the true altitude (ft).
    function altErrorFt(qnh: Float): Float;
    // Step NAV 1 (or the ADF) to the next / previous station in range.
    function step(isAdf: Boolean; dir: Integer; const pos: TVec): Variant;
  end;

// The station's antenna position (planet frame).
function stationPos(s: Variant): TVec;
// "114.60", "377", or "ILS" for the runways'.
function freqText(s: Variant): String;
// "BUB Brussels", "EBBR 25L".
function stationLabel(s: Variant): String;
function sameStation(a, b: Variant): Boolean;
// Parse navaids.tsv: kind (V/N), ident, kHz, lat, lon, elev ft, dme, name, ...
function parseNavaids(const text: String): Variant;
// Use these stations (parsed navaids) and airports (sw.airports parseAirports, for the ILS).
procedure setNavData(st, apts: Variant);
function navDb: Variant;
// Fetch and parse the navaids: Promise of the stations.
function loadNavaids: Variant; overload;
function loadNavaids(const url: String): Variant; overload;
// Bearing (degrees true) from one point to another, as seen at the first.
function bearing(const from, &to: TVec): Float;
// How far past the threshold the glide slope comes down (traffic.rs aim_dist).
function aimDist(len: Float): Float;
// The stations of a kind within `radius` metres, nearest first: [[station, dist], ...].
function near(lat, lon, radius: Float; const akind: String): Variant;
// What a NAV receiver shows: { live, cdi, to, gs, dme, radial }.
function navReading(st: Variant; obs: Float; const pos: TVec): Variant;
// The ADF needle: bearing to an NDB relative to the nose, or null out of range.
function adfBearing(st: Variant; const pos: TVec; heading: Float): Variant;

implementation

var
  stations: Variant;
  airports: Variant;

function D2R: Float; begin result := PI / 180; end;
function wrap(a: Float): Float; begin result := RemEuclid(a + 180, 360) - 180; end;
function clampN(x, a, b: Float): Float;
begin
  if x < a then result := a else if x > b then result := b else result := x;
end;

function allStations: Variant;
begin
  if IsUndef(stations) then stations := NewArr;
  result := stations;
end;

function stationPos(s: Variant): TVec;
begin
  result := llaToPos(JNum(s.lat) * D2R, JNum(s.lon) * D2R, JNum(s.elev));
end;

function freqText(s: Variant): String;
begin
  var k := JStr(s.kind);
  if k = Kind.Vor then result := Fixed(JNum(s.freqKhz) / 1000, 2)
  else if k = Kind.Ndb then result := JStr(s.freqKhz)
  else result := 'ILS';
end;

function stationLabel(s: Variant): String;
begin
  if JStr(s.kind) = Kind.Ils then result := JStr(s.name) + ' ' + JStr(s.ident)
  else result := JStr(s.ident) + ' ' + JStr(s.name);
end;

function sameStation(a, b: Variant): Boolean;
begin
  result := Truthy(a) and Truthy(b) and SameValue(a.kind, b.kind) and SameValue(a.ident, b.ident) and SameValue(a.name, b.name)
    and SameValue(a.lat, b.lat) and SameValue(a.lon, b.lon);
end;

function parseNavaids(const text: String): Variant;
begin
  var out := NewArr;
  var lines := Variant(text).split(#10);
  for var li := 0 to ArrLen(lines) - 1 do
  begin
    var f := lines[li].split(#9);
    if ArrLen(f) < 9 then continue;
    var freqKhz := JNum(f[2]); var lat := JNum(f[3]); var lon := JNum(f[4]);
    if (not Truthy(f[2])) or (not IsFiniteJS(freqKhz)) or (not IsFiniteJS(lat)) or (not IsFiniteJS(lon)) or (JStr(f[3]) = '') or (JStr(f[4]) = '') then continue;
    var elev := JNum(f[5]);
    var s := NewObj;
    if JStr(f[0]) = 'V' then s.kind := Kind.Vor else s.kind := Kind.Ndb;
    s.ident := f[1];
    s.name := f[7];
    s.freqKhz := freqKhz;
    s.lat := lat;
    s.lon := lon;
    if IsFiniteJS(elev) then s.elev := elev / 3.28084 else s.elev := 0 / 3.28084;
    s.dme := JStr(f[6]) = '1';
    s.course := 0;
    s.thr := Arr([0, 0]);
    s.aim := 0;
    out.push(s);
  end;
  result := out;
end;

procedure setNavData(st, apts: Variant);
begin
  if Truthy(st) then stations := st;
  if Truthy(apts) then airports := apts;
end;

function navDb: Variant;
begin
  result := allStations;
end;

function loadNavaids: Variant;
begin
  result := loadNavaids('navaids.tsv.gz');
end;

function loadNavaids(const url: String): Variant;
begin
  result := FetchGzText(url, 'navaids').then(function (text: Variant): Variant
    begin
      stations := parseNavaids(JStr(text));
      result := stations;
    end);
end;

function distM(alat, alon, blat, blon: Float): Float;
begin
  result := vlength(sw.math.sub(llaToPos(alat * D2R, alon * D2R, 0), llaToPos(blat * D2R, blon * D2R, 0)));
end;

function bearing(const from, &to: TVec): Float;
begin
  var en := enu(from);
  var d := sw.math.sub(&to, from);
  result := RemEuclid(ArcTan2(dot(d, en[0]), dot(d, en[1])) / D2R, 360);
end;

function aimDist(len: Float): Float;
begin
  if len >= 2400 then exit(400);
  if len >= 1200 then exit(300);
  result := Max(len * 0.22, 120);
end;

function byDist(a, b: Variant): Float;
begin
  result := JNum(a[1]) - JNum(b[1]);
end;

function ilsNear(lat, lon, radius: Float): Variant; forward;

function near(lat, lon, radius: Float; const akind: String): Variant;
begin
  var out: Variant;
  if akind = Kind.Ils then out := ilsNear(lat, lon, radius)
  else
  begin
    var dlat := radius / 111000;
    var dlon := dlat / Max(Cos(lat * D2R), 0.05);
    out := NewArr;
    var st := allStations;
    for var i := 0 to ArrLen(st) - 1 do
    begin
      var s := st[i];
      if (JStr(s.kind) <> akind) or (Abs(JNum(s.lat) - lat) >= dlat) or (Abs(wrap(JNum(s.lon) - lon)) >= dlon) then continue;
      var d := distM(lat, lon, JNum(s.lat), JNum(s.lon));
      if d < radius then out.push(Arr([s, d]));
    end;
  end;
  out.sort(function (a, b: Variant): Float begin result := byDist(a, b); end);
  result := out;
end;

// The runways' ILS near a point: one each way down every paved runway of
// 1500 m or more at the medium and large airports.
function ilsNear(lat, lon, radius: Float): Variant;
begin
  var out := NewArr;
  if not Truthy(airports) then exit(out);
  var dlat := radius / 111000 + 0.1;
  var dlon := dlat / Max(Cos(lat * D2R), 0.05);
  for var ai := 0 to ArrLen(airports) - 1 do
  begin
    var a := airports[ai];
    if (JNum(a.kind) < 1) or (Abs(JNum(a.lat) - lat) > dlat) or (Abs(wrap(JNum(a.lon) - lon)) > dlon) then continue;
    if distM(lat, lon, JNum(a.lat), JNum(a.lon)) > radius then continue;
    for var ri := 0 to ArrLen(a.rwys) - 1 do
    begin
      var r := a.rwys[ri];
      if (not Truthy(r.paved)) or (JNum(r.len) < 1500) or (not Truthy(r.pos[0])) or (not Truthy(r.pos[1])) then continue;
      for var e := 0 to 1 do
      begin
        var thr, far: Variant;
        if e = 0 then begin thr := r.pos[0]; far := r.pos[1]; end
        else begin thr := r.pos[1]; far := r.pos[0]; end;
        var elev := JNum(a.elev); // (airports already has it in metres)
        var t := llaToPos(JNum(thr[0]) * D2R, JNum(thr[1]) * D2R, elev);
        var fp := llaToPos(JNum(far[0]) * D2R, JNum(far[1]) * D2R, elev);
        var st := NewObj;
        st.kind := Kind.Ils;
        st.ident := r.ident[e];
        st.name := a.ident;
        st.freqKhz := 0;
        st.lat := far[0];
        st.lon := far[1];
        st.elev := elev;
        st.dme := true;
        st.course := bearing(t, fp);
        st.thr := Arr([thr[0], thr[1]]);
        st.aim := aimDist(JNum(r.len));
        out.push(Arr([st, distM(lat, lon, JNum(thr[0]), JNum(thr[1]))]));
      end;
    end;
  end;
  result := out.filter(lambda (s: Variant): Boolean => JNum(s[1]) < radius);
end;

function navReading(st: Variant; obs: Float; const pos: TVec): Variant;
begin
  var ant := stationPos(st);
  var altFt := Max(posToLla(pos)[2], 0) * 3.28084;
  var distNm := vlength(sw.math.sub(pos, ant)) / 1852;
  var radial := bearing(ant, pos);
  result := NewObj;
  if JStr(st.kind) = Kind.Ils then
  begin
    // Localizer: the angle off the centreline, seen from the far end of the
    // runway; ±2.5° is full scale, usable to 18 NM, 35° each side.
    var c := JNum(st.course) * D2R;
    var en := enu(ant);
    var e := en[0]; var n := en[1]; var u := en[2];
    var d := sw.math.sub(pos, ant);
    var fw := add(scale(e, Sin(c)), scale(n, Cos(c)));
    var right := sw.math.sub(scale(e, Cos(c)), scale(n, Sin(c)));
    var before := -dot(d, fw);
    var x := dot(d, right);
    var angle := ArcTan2(x, before) / D2R;
    var live := (before > 0) and (Abs(angle) < 35) and (distNm < 18);
    // Glide slope: 3° down to the aiming point; ±0.7° full scale.
    var thr := llaToPos(JNum(st.thr[0]) * D2R, JNum(st.thr[1]) * D2R, JNum(st.elev));
    var gsAnt := add(thr, scale(fw, JNum(st.aim)));
    var toGs := sw.math.sub(gsAnt, pos);
    var horiz := vlength(sw.math.sub(toGs, scale(u, dot(toGs, u))));
    var h := dot(sw.math.sub(pos, gsAnt), u);
    var elevAngle := ArcTan2(h, horiz) / D2R;
    var gsLive := live and (horiz < 10 * 1852) and (Abs(angle) < 8) and (dot(toGs, fw) > 0);
    result.live := live;
    result.cdi := clampN(-angle / 2.5, -1, 1);
    result.&to := JNull;
    if gsLive then result.gs := clampN((3 - elevAngle) / 0.7, -1, 1) else result.gs := JNull;
    result.dme := vlength(sw.math.sub(pos, thr)) / 1852;
    result.radial := radial;
    exit;
  end;
  // VOR: in line of sight (to 130 NM); the radial against the OBS, ±10° full scale.
  var los := 1.23 * (Sqrt(altFt) + Sqrt(Max(JNum(st.elev), 0) * 3.28084));
  var live := (JStr(st.kind) = Kind.Vor) and (distNm < Min(los, 130));
  var toBearing := RemEuclid(radial + 180, 360);
  var isTo := Abs(wrap(obs - toBearing)) < 90;
  var dev: Float;
  if isTo then dev := wrap(toBearing - obs) else dev := wrap(obs - radial);
  result.live := live;
  result.cdi := clampN(dev / 10, -1, 1);
  result.&to := isTo;
  result.gs := JNull;
  if live and Truthy(st.dme) then result.dme := distNm else result.dme := JNull;
  result.radial := radial;
end;

function adfBearing(st: Variant; const pos: TVec; heading: Float): Variant;
begin
  var ant := stationPos(st);
  if vlength(sw.math.sub(pos, ant)) < 60 * 1852 then result := RemEuclid(bearing(pos, ant) - heading, 360)
  else result := JNull;
end;

{ TRadios }

constructor TRadios.Create;
begin
  nav := JNull;
  obs := 0;
  adf := JNull;
  baro := JNull;
end;

procedure TRadios.tuneNav(st: Variant; const pos: TVec);
begin
  if JStr(st.kind) = Kind.Ils then obs := JNum(st.course)
  else obs := MathRound(bearing(pos, stationPos(st)));
  nav := st;
end;

procedure TRadios.tuneAdf(st: Variant);
begin
  adf := st;
end;

function TRadios.setting(qnh: Float): Float;
begin
  result := JNum(Coalesce(baro, qnh));
end;

function TRadios.altErrorFt(qnh: Float): Float;
begin
  result := (setting(qnh) - qnh) * 27.3;
end;

function TRadios.step(isAdf: Boolean; dir: Integer; const pos: TVec): Variant;
begin
  var lla := posToLla(pos);
  var lat := lla[0] / D2R; var lon := lla[1] / D2R;
  var list: Variant;
  if isAdf then list := near(lat, lon, 150000, Kind.Ndb) else list := near(lat, lon, 200000, Kind.Vor);
  if not isAdf then
  begin
    var ils := near(lat, lon, 40000, Kind.Ils);
    for var i := 0 to ArrLen(ils) - 1 do list.push(ils[i]);
  end;
  list.sort(function (a, b: Variant): Float begin result := byDist(a, b); end);
  var cur: Variant;
  if isAdf then cur := adf else cur := nav;
  var idx := -1;
  if Truthy(cur) then
    for var i := 0 to ArrLen(list) - 1 do
      if sameStation(list[i][0], cur) then begin idx := i; break; end;
  var slot := 0;
  if idx >= 0 then slot := idx + 1;
  var next := Round(RemEuclid(slot + dir, ArrLen(list) + 1));
  var st: Variant := JNull;
  if next > 0 then st := list[next - 1][0];
  if isAdf then adf := st
  else if Truthy(st) then tuneNav(st, pos)
  else nav := JNull;
  result := st;
end;

end.
