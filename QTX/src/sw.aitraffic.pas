unit sw.aitraffic;

// 1:1 port of NativeJS/src/aitraffic.js
// Game-managed air traffic (port of src/aitraffic.rs): airliners, regional
// jets and light aircraft flying between real airports around the player,
// alongside the real traffic (live.js draws and lights both). Each climbs out
// to its level, cruises and comes down toward its destination on a great
// circle; a dozen or so are kept in the sky within about 80 nm, new ones
// appearing part way along their routes. Their airlines are made up.
//
// Flights stay JS objects ({id, call, ty, dest, lat, lon, alt, trk, gs, vs}):
// main reads them for the wake model.

interface

uses
  qtx.sysutils, sw.js, sw.math;

type
  TAiTraffic = class
  public
    on: Boolean;
    flights: Variant;
    next: Integer;
    rng: Integer;
    tSpawn, tReport: Float;
    constructor Create(seed: Integer = $9e3779b9);
    function f: Float;
    // the airports within km of at (degrees): [[airport, km]]
    class function nearAirports(apts: Variant; const at: TVec; km: Float): Variant;  // JS `near`
    // a new flight on a route through the airspace round the player, part way along
    procedure spawn(const at: TVec; apts: Variant);
    // Once a step: fly each one on, drop those arrived or gone. Every second the reports for live.js (take), else null.
    function step(dt: Float; const at: TVec; apts: Variant): Variant;
  end;

// great-circle distance (nm)
function nm(const a, b: TVec): Float;
// initial course (deg) from a to b
function course(const a, b: TVec): Float;
// a point d nm along a course (deg) from (lat, lon)
function ahead(lat, lon, d, crs: Float): TVec;

implementation

const
  AI_R = 6371008.8;

// made-up airlines (callsign prefixes)
function AIRLINES: TStrArray;
begin
  result := ['FBX', 'QZA', 'VRN', 'NMB', 'OKT', 'ZLA', 'TRW', 'SKF'];
end;

// [type, size (live.js / airfield TYPES), cruise kt, cruise ft]
function TYPE_NAME(ty: Integer): String;
begin
  case ty of
    0: result := 'C172';
    1: result := 'PC12';
    2: result := 'E175';
    3: result := 'A320';
  else result := 'B77W';
  end;
end;

function TYPE_SIZE(ty: Integer): Integer; begin result := ty; end;

function TYPE_KT(ty: Integer): Float;
begin
  case ty of
    0: result := 110;
    1: result := 260;
    2: result := 430;
    3: result := 450;
  else result := 490;
  end;
end;

function TYPE_FT(ty: Integer): Float;
begin
  case ty of
    0: result := 5500;
    1: result := 21000;
    2: result := 33000;
    3: result := 36000;
  else result := 38000;
  end;
end;

function D2R: Float;
begin
  result := PI / 180;
end;

function sqJS(x: Float): Float;
begin
  asm @result = (@x) ** 2; end;
end;

function nm(const a, b: TVec): Float;
begin
  var p1 := a[0] * D2R;
  var p2 := b[0] * D2R;
  var dp := p2 - p1;
  var dl := (b[1] - a[1]) * D2R;
  var h := sqJS(Sin(dp / 2)) + Cos(p1) * Cos(p2) * sqJS(Sin(dl / 2));
  result := (2 * AI_R * ArcSin(Min(1, Sqrt(h)))) / 1852;
end;

function course(const a, b: TVec): Float;
begin
  var p1 := a[0] * D2R;
  var p2 := b[0] * D2R;
  var dl := (b[1] - a[1]) * D2R;
  var y := Sin(dl) * Cos(p2);
  var x := Cos(p1) * Sin(p2) - Sin(p1) * Cos(p2) * Cos(dl);
  result := FMod(ArcTan2(y, x) / D2R + 360, 360);
end;

function ahead(lat, lon, d, crs: Float): TVec;
begin
  var r := (d * 1852) / AI_R;
  var p1 := lat * D2R;
  var l1 := lon * D2R;
  var b := crs * D2R;
  var p2 := ArcSin(Sin(p1) * Cos(r) + Cos(p1) * Sin(r) * Cos(b));
  var l2 := l1 + ArcTan2(Sin(b) * Sin(r) * Cos(p1), Cos(r) - Sin(p1) * Sin(p2));
  result := [p2 / D2R, FMod(l2 / D2R + 540, 360) - 180];
end;

function latlon(v: Variant): TVec;
begin
  result := [Float(v.lat), Float(v.lon)];
end;

constructor TAiTraffic.Create(seed: Integer = $9e3779b9);
begin
  on := true;
  flights := NewArr;
  next := 1;
  var r: Integer;
  asm @r = (@seed >>> 0) || 1; end;
  rng := r;
  tSpawn := 0;
  tReport := 0;
end;

function TAiTraffic.f: Float;
begin
  var x := rng;
  asm
    let v = @x;
    v ^= v << 13; v >>>= 0;
    v ^= v >>> 17;
    v ^= v << 5; v >>>= 0;
    @x = v;
  end;
  rng := x;
  result := x / 4294967296;
end;

class function TAiTraffic.nearAirports(apts: Variant; const at: TVec; km: Float): Variant;
begin
  var outp := NewArr;
  var dl := km / 111;
  var dlo := km / (111 * Max(Cos(at[0] * D2R), 0.05));
  for var i := 0 to ArrLen(apts) - 1 do
  begin
    var a := apts[i];
    var alat: Float := a.lat;
    var alon: Float := a.lon;
    if (Abs(alat - at[0]) > dl) or (Abs(FMod(alon - at[1] + 540, 360) - 180) > dlo) then continue;
    var d := nm(at, [alat, alon]) * 1.852;
    if d < km then outp.push(Arr([a, d]));
  end;
  result := outp;
end;

function fitsApt(a: Variant; big: Boolean): Boolean;
begin
  var kind: Integer := a.kind;
  if big then
  begin
    if kind = 2 then exit(true);
    if kind <> 1 then exit(false);
    for var i := 0 to ArrLen(a.rwys) - 1 do
    begin
      var r := a.rwys[i];
      if Truthy(r.paved) and (Float(r.len) > 1800) then exit(true);
    end;
    result := false;
  end
  else result := (kind <= 1) and (ArrLen(a.rwys) > 0);
end;

procedure TAiTraffic.spawn(const at: TVec; apts: Variant);
begin
  var nearL := TAiTraffic.nearAirports(apts, at, 160 * 1.852);
  if ArrLen(nearL) = 0 then exit;
  var x := f;
  var ty: Integer;
  if x < 0.22 then ty := 0
  else if x < 0.32 then ty := 1
  else if x < 0.55 then ty := 2
  else if x < 0.9 then ty := 3
  else ty := 4;
  var big := ty >= 2;
  // (airliners from the large airports and medium ones with a long paved runway, light aircraft from the small and medium)
  var deps := NewArr;
  for var i := 0 to ArrLen(nearL) - 1 do
    if fitsApt(nearL[i][0], big) then deps.push(nearL[i][0]);
  var nd := ArrLen(deps);
  if nd = 0 then exit;
  for var k := 0 to 11 do
  begin
    var a := deps[Floor(f * nd) mod nd];
    var r0: Float := 20;
    var r1: Float := 140;
    if big then
    begin
      r0 := 150;
      r1 := 900;
    end;
    var crs0 := f * 360;
    var len := r0 + f * (r1 - r0);
    var t := ahead(a.lat, a.lon, len, crs0);
    var b: Variant := JNull;
    var bd := Inf;
    var cands := TAiTraffic.nearAirports(apts, t, 120 * 1.852);
    for var ci := 0 to ArrLen(cands) - 1 do
    begin
      var c := cands[ci][0];
      var d: Float := cands[ci][1];
      if (not SameValue(c, a)) and fitsApt(c, big) and (d < bd) then
      begin
        b := c;
        bd := d;
      end;
    end;
    if not Truthy(b) then continue;
    var total := nm(latlon(a), latlon(b));
    var crs := course(latlon(a), latlon(b));
    var kk := 0.1 + f * 0.8;
    var ll := ahead(a.lat, a.lon, total * kk, crs);
    var dp := nm(ll, at);
    if (dp > 80) or (dp < 6) then continue;
    var kt := TYPE_KT(ty);
    var cruiseFt := TYPE_FT(ty);
    var along := total * kk;
    var aelev: Float := a.elev;
    var belev: Float := b.elev;
    var altFt := Max(Min(Min(aelev * 3.28084 + along * 320, cruiseFt), belev * 3.28084 + (total - along) * 330), 3000);
    var call: String;
    if ty = 0 then
    begin
      var n1 := 100 + Floor(f * 899);
      var li := Floor(f * 7) mod 7;
      call := 'N' + IntToStr(n1) + Copy('ABCDFKS', li + 1, 1);
    end
    else
    begin
      var al := AIRLINES;
      var ai := Floor(f * al.Length) mod al.Length;
      var n2 := 10 + Floor(f * 980);
      call := al[ai] + IntToStr(n2);
    end;
    var id := next;
    next := next + 1;
    flights.push(O(['id', id, 'call', call, 'ty', ty, 'dest', Arr([b.lat, b.lon, b.elev]), 'lat', ll[0], 'lon', ll[1],
      'alt', altFt / 3.28084, 'trk', crs, 'gs', kt * 0.51444, 'vs', 0]));
    exit;
  end;
end;

function TAiTraffic.step(dt: Float; const at: TVec; apts: Variant): Variant;
begin
  if (not on) or (not Truthy(apts)) or (ArrLen(apts) = 0) then
  begin
    flights := NewArr;
    result := JNull;
    exit;
  end;
  tSpawn := tSpawn - dt;
  if (tSpawn <= 0) and (ArrLen(flights) < 14) then
  begin
    spawn(at, apts);
    if ArrLen(flights) < 6 then tSpawn := 0.5 else tSpawn := 6;
  end;
  for var i := 0 to ArrLen(flights) - 1 do
  begin
    var fl := flights[i];
    var ty: Integer := fl.ty;
    var kt := TYPE_KT(ty);
    var cruiseFt := TYPE_FT(ty);
    var flat: Float := fl.lat;
    var flon: Float := fl.lon;
    var dest := fl.dest;
    var d0: Float := dest[0];
    var d1: Float := dest[1];
    var d2: Float := dest[2];
    var alt: Float := fl.alt;
    var toGo := nm([flat, flon], [d0, d1]);
    // the descent starts 3 nm a thousand feet out
    var want: Float;
    if toGo < (((alt - d2) * 3.28084) / 1000) * 3 then want := d2 + 900 else want := cruiseFt * 0.3048;
    var vmax: Float := 11;
    if ty = 0 then vmax := 3.5;
    var vs := Min(Max((want - alt) * 0.02, -12), vmax);
    fl.vs := vs;
    alt := alt + vs * dt;
    fl.alt := alt;
    var v: Float;
    if alt < 3050 then v := Min(kt * 0.51444, 128) else v := kt * 0.51444;
    var gs: Float := fl.gs;
    gs := gs + (v - gs) * Min(dt * 0.2, 1);
    fl.gs := gs;
    var crs := course([flat, flon], [d0, d1]);
    var trk: Float := fl.trk;
    var turn := Min(Max(FMod(crs - trk + 540, 360) - 180, -3 * dt), 3 * dt);
    trk := RemEuclid(trk + turn, 360);
    fl.trk := trk;
    var ll := ahead(flat, flon, (gs * dt) / 1852, trk);
    fl.lat := ll[0];
    fl.lon := ll[1];
  end;
  var kept := NewArr;
  for var i := 0 to ArrLen(flights) - 1 do
  begin
    var fl := flights[i];
    var p: TVec := [Float(fl.lat), Float(fl.lon)];
    var dest := fl.dest;
    if (nm(p, at) <= 120) and not ((nm(p, [Float(dest[0]), Float(dest[1])]) < 8) and (Float(fl.alt) < Float(dest[2]) + 1300)) then kept.push(fl);
  end;
  flights := kept;
  tReport := tReport - dt;
  if tReport > 0 then
  begin
    result := JNull;
    exit;
  end;
  tReport := 1;
  result := NewArr;
  for var i := 0 to ArrLen(flights) - 1 do
  begin
    var fl := flights[i];
    var ty: Integer := fl.ty;
    result.push(O(['hex', '~ai' + JStr(fl.id), 'call', fl.call, 'ty', TYPE_NAME(ty), 'size', TYPE_SIZE(ty), 'lat', fl.lat, 'lon', fl.lon,
      'altM', fl.alt, 'gs', fl.gs, 'trk', fl.trk, 'vs', fl.vs, 'age', 0]));
  end;
end;

end.
