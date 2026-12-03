unit sw.turbines;

// 1:1 port of NativeJS/src/turbines.js
// Wind turbines (port of src/turbines.rs): every one OpenStreetMap knows
// (power=generator, generator:source=wind; data © OpenStreetMap
// contributors, ODbL), packed by assets/mkturbines.py into
// public/wind_turbines.bin.gz with its hub height and rotor diameter (from
// its tags, or estimated from its rated power).
//
// One model (public/wind_turbine.bin.gz from assets/blender/wind_turbine.py:
// a generic 3 MW machine, hub at 100 m, rotor 120 m across) is scaled to each
// turbine: the tower to the hub's height, the nacelle and rotor to the
// rotor's size. The nacelle turns into the day's wind, and the rotor turns at
// the speed that wind gives (from cut-in at 3 m/s up to the rated tip speed,
// feathered and still in a gale), each out of step with the others. At sea a
// yellow transition piece stands under the tower. At night the nacelles' red
// obstruction lights flash, a whole region's together. Flying into a tower
// or through a rotor is a crash. Drawn as instances by render/airfield.js
// (setTurbines), in its props' layout.
//
// The pack, the sites ({i, lat, lon, hub, rotor}) and the near list
// ({site, seed (BigInt), foot: [pos, sea] | null}) stay JS objects.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.aircraft.fa18_model;

type
  // the ground under lat, lon (radians): {h, water} or null
  TTurbGround = function(lat, lon: Float): Variant;

  // How a turbine stands (turbines.rs frame).
  TTurbFrame = class
  public
    foot, base, up, fwd, right: TVec;
    sv, sx, sr: Float;
    sea: Boolean;
  end;

  TTurbines = class
  public
    pack: Variant;
    // [{site, seed, foot: [pos, sea] | null}]
    nearList: Variant;  // JS `near` (the unit function of that name)
    at: Variant;        // null or the camera position of the last gather
    since: Float;
    enabled: Boolean;
    models: Variant;
    FLoading: Variant;
    constructor Create;
    // Fetch the pack and the model (browser); models → render/airfield.js.
    function load(base: String = ''): Variant;
    // Gather the turbines round the camera (again when it has moved a good way) and stand them on the ground.
    procedure step(dt: Float; const cam: TVec; ground: TTurbGround);
    // How a turbine stands: wind = {dir (where it blows to, planet frame), speed at 100 m}.
    class function frame(n, wind: Variant): TTurbFrame;
    // The instances in view (props layout, relative to the camera: out.byMesh
    // mesh → floats, mesh ids offset by `base`) and their lights at night.
    function draw(const cam: TVec; time: Float; wind: Variant; night: Boolean; base: Integer; outp: Variant): Variant;
    // An aircraft moving from a to b (radius r) into a tower or through a rotor's disc: where it hit, or null.
    function hit(const a, b: TVec; r: Float; wind: Variant): Variant;
  end;

// the pieces, in wind_turbine.py's export order
function PIECES: TStrArray;
// How far turbines are drawn (m).
const REACH = 16000;

// The pack (turbines.rs Data): "FFWT", version 1, cells (lat, lon, count), then 6-byte records.
function parsePack(raw: Variant): Variant;
// The turbines within km of (lat, lon) degrees: [{i, lat, lon, hub, rotor}].
function turbinesNear(pack: Variant; lat, lon, km: Float): Variant;  // JS `near`
// Rotor speed (rad/s) of a rotor `rotor` m across in a wind of v m/s at hub height.
function omega(rotor, v: Float): Float;
// The model's pieces in models.js's packing format ({pos, nrm, col, idx}; colour alpha 0 paint, 1 plain).
function turbineModels(objs: Variant): Variant;
// splitmix-style hash of a site index (BigInt) and a byte pair of it as 0..1 (for tests)
function turbHash(i: Float): Variant;
function turbUnit(h: Variant; k: Integer): Float;

implementation

const
  TOWER = 0; NACELLE = 1; ROTOR = 2; ROTOR_BANDS = 3; TRANSITION = 4; TOWER_FAR = 5; NACELLE_FAR = 6; ROTOR_FAR = 7;
  // the model's own dimensions
  REF_D = 120;
  // the transition piece's top, where an offshore tower stands (m above the sea)
  SEA_DECK = 17;
  // up to here the full models, beyond the light ones (m)
  NEAR_M = 2500;

function TOWER_TOP: Float; begin result := 97.6; end;
// the hub's centre from the yaw bearing (x right, y up, z back)
function ROTOR_AT: TVec; begin result := [0.0, 2.4, -5.2]; end;
function TILT: Float; begin result := (5 * PI) / 180; end;

function PIECES: TStrArray;
begin
  result := ['tower', 'nacelle', 'rotor', 'rotor bands', 'transition', 'tower far', 'nacelle far', 'rotor far'];
end;

// ---------------------------------------------------------------- data
function parsePack(raw: Variant): Variant;
begin
  var u8: Variant;
  asm @u8 = (@raw) instanceof Uint8Array ? @raw : new Uint8Array(@raw); end;
  var dv := NewDataView(u8.buffer);
  asm @dv = new DataView((@u8).buffer, (@u8).byteOffset, (@u8).byteLength); end;
  var magic: String;
  asm @magic = String.fromCharCode((@u8)[0], (@u8)[1], (@u8)[2], (@u8)[3]); end;
  if magic <> 'FFWT' then JSThrow('wind turbines: not a pack');
  if Integer(dv.getUint32(4, true)) <> 1 then JSThrow('wind turbines: unknown version');
  var n: Integer := dv.getUint32(8, true);
  var cells := NewMap;
  var start := 0;
  for var k := 0 to n - 1 do
  begin
    var p := 12 + k * 8;
    var la: Integer := dv.getInt16(p, true);
    var lo: Integer := dv.getInt16(p + 2, true);
    var c: Integer := dv.getUint32(p + 4, true);
    cells.set(la * 1000 + lo, Arr([la, lo, start, c]));
    start := start + c;
  end;
  var body := 12 + n * 8;
  if Integer(u8.length) - body < start * 6 then JSThrow('wind turbines: pack cut short');
  var recs := u8.subarray(body, body + start * 6);
  var dv2: Variant;
  asm @dv2 = new DataView((@u8).buffer, (@u8).byteOffset + @body, @start * 6); end;
  result := O(['cells', cells, 'recs', recs, 'dv', dv2, 'count', start]);
end;

function turbinesNear(pack: Variant; lat, lon, km: Float): Variant;
begin
  var dlat := km / 111;
  var coslat := Max(Cos((lat * PI) / 180), 0.05);
  var dlon := km / (111 * coslat);
  var outp := NewArr;
  var dv := pack.dv;
  var recs := pack.recs;
  for var la := Floor(lat - dlat) to Floor(lat + dlat) do
    for var lo := Floor(lon - dlon) to Floor(lon + dlon) do
    begin
      var lon2 := RemEuclid(lo + 180, 360) - 180;
      var c := pack.cells.get(la * 1000 + lon2);
      if not Truthy(c) then continue;
      var c2: Integer := c[2];
      var c3: Integer := c[3];
      for var i := c2 to c2 + c3 - 1 do
      begin
        var off := i * 6;
        var tl: Float := Float(c[0]) + Float(dv.getUint16(off, true)) / 65536;
        var tn: Float := Float(c[1]) + Float(dv.getUint16(off + 2, true)) / 65536;
        var t := O(['i', i, 'lat', tl, 'lon', tn, 'hub', recs[off + 4], 'rotor', recs[off + 5]]);
        var dy := (tl - lat) * 111;
        var dx := tn - lon;
        dx := dx - 360 * MathRound(dx / 360);
        dx := dx * RT(111 * coslat);
        if dx * dx + dy * dy < km * km then outp.push(t);
      end;
    end;
  result := outp;
end;

function turbHash(i: Float): Variant;
begin
  asm
    {
      const M = BigInt.asUintN;
      let h = M(64, BigInt(@i) * BigInt('0x9e3779b97f4a7c15'));
      h ^= h >> BigInt(31);
      h = M(64, h * BigInt('0xbf58476d1ce4e5b9'));
      @result = h ^ (h >> BigInt(29));
    }
  end;
end;

function turbUnit(h: Variant; k: Integer): Float;
begin
  asm @result = Number(((@h) >> BigInt(@k * 8)) & BigInt(65535)) / 65535; end;
end;

function omega(rotor, v: Float): Float;
begin
  var r := rotor * 0.5;
  if not ((v >= 3) and (v < 25)) then
  begin
    if v < 3 then result := 0.02 * v else result := 0;
    exit;
  end;
  // tip-speed ratio about 8 up to the rated tip speed (~80 m/s)
  result := Min((8 * v) / r, 80 / r);
end;

function vsub(const a, b: TVec): TVec; begin result := [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; end;
function vadd(const a, b: TVec): TVec; begin result := [a[0] + b[0], a[1] + b[1], a[2] + b[2]]; end;
function sc(const a: TVec; k: Float): TVec; begin result := [a[0] * k, a[1] * k, a[2] * k]; end;
function vdot(const a, b: TVec): Float; begin result := a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; end;
function vcross(const a, b: TVec): TVec; begin result := [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; end;
function vlen(const a: TVec): Float; begin result := Hypot3(a[0], a[1], a[2]); end;
function vnorm(const a: TVec): TVec;
begin
  var l := vlen(a);
  if l > 1e-12 then result := sc(a, 1 / l) else result := [0.0, 0.0, 0.0];
end;

// The closest points between segments a-b and c-d.
function closest(const a, b, c, d: TVec): TVecArray;
begin
  var u := vsub(b, a);
  var v := vsub(d, c);
  var w := vsub(a, c);
  var aa := vdot(u, u);
  var bb := vdot(u, v);
  var cc := vdot(v, v);
  var dd := vdot(u, w);
  var ee := vdot(v, w);
  var den := aa * cc - bb * bb;
  var s: Float := 0;
  if den > 1e-9 then s := Min(Max((bb * ee - cc * dd) / den, 0), 1);
  var t: Float := 0;
  if cc > 1e-9 then t := Min(Max((bb * s + ee) / cc, 0), 1);
  if aa > 1e-9 then s := Min(Max((bb * t - dd) / aa, 0), 1);
  result := [vadd(a, sc(u, s)), vadd(c, sc(v, t))];
end;

// Red bands on the blade tips: the marking for tall turbines in Germany, Denmark and the Netherlands; a few elsewhere.
function banded(s, seed: Variant): Boolean;
begin
  var lat: Float := s.lat;
  var lon: Float := s.lon;
  var tall := Float(s.hub) + Float(s.rotor) * 0.5 > 100;
  var region := (lat >= 47.2) and (lat < 55.2) and (lon >= 3.3) and (lon < 15.2) and not ((lon < 6) and (lat < 50.6));
  var lim: Float := 0.06;
  if region then lim := 0.85;
  result := tall and (turbUnit(seed, 5) < lim);
end;

constructor TTurbines.Create;
begin
  pack := JNull;
  nearList := NewArr;
  at := JNull;
  since := 0;
  enabled := true;
  models := Undefined;
  FLoading := JNull;
end;

function TTurbines.load(base: String = ''): Variant;
begin
  if not Truthy(FLoading) then
  begin
    var get := function(const u: String): Variant
      begin
        result := JFetch(base + u).then(function(r: Variant): Variant
          begin
            if not Truthy(r.ok) then JSThrow(u + ': ' + JStr(r.status));
            result := r.arrayBuffer();
          end).then(function(ab: Variant): Variant
          begin
            result := gunzip(U8(ab));
          end);
      end;
    var self_ := Self;
    FLoading := PromiseAll(Arr([get('wind_turbines.bin.gz'), get('wind_turbine.bin.gz')])).then(function(a: Variant): Variant
      begin
        self_.pack := parsePack(a[0]);
        self_.models := turbineModels(parseModel(a[1], 'wind turbine'));
        result := self_.models;
      end);
  end;
  result := FLoading;
end;

procedure TTurbines.step(dt: Float; const cam: TVec; ground: TTurbGround);
begin
  if (not Truthy(pack)) or not enabled then
  begin
    nearList := NewArr;
    exit;
  end;
  if IsNullish(at) or (vlen(vsub(TVec(at), cam)) > 0.2 * REACH) then
  begin
    var lla := posToLla(cam);
    var old := NewMap;
    for var k := 0 to ArrLen(nearList) - 1 do old.set(nearList[k].site.i, nearList[k].foot);
    var sites := turbinesNear(pack, (lla[0] * 180) / PI, (lla[1] * 180) / PI, (REACH * 1.25) / 1000);
    var nl := NewArr;
    for var k := 0 to ArrLen(sites) - 1 do
    begin
      var site := sites[k];
      nl.push(O(['site', site, 'seed', turbHash(Float(site.i) + 1), 'foot', Coalesce(old.get(site.i), JNull)]));
    end;
    nearList := nl;
    at := Arr([cam[0], cam[1], cam[2]]);
    since := 1e9;
  end;
  since := since + dt;
  if since > 1.5 then
  begin
    // (again every so often: the terrain sharpens as its tiles come in)
    since := 0;
    for var k := 0 to ArrLen(nearList) - 1 do
    begin
      var n := nearList[k];
      var la := (Float(n.site.lat) * PI) / 180;
      var lo := (Float(n.site.lon) * PI) / 180;
      var g := ground(la, lo);
      if Truthy(g) then
      begin
        var h: Float := g.h;
        if Truthy(g.water) then h := Max(h, 0);
        var ft := llaToPos(la, lo, h);
        n.foot := Arr([ft, Truthy(g.water)]);
      end;
    end;
  end;
end;

class function TTurbines.frame(n, wind: Variant): TTurbFrame;
begin
  if not Truthy(n.foot) then
  begin
    result := nil;
    exit;
  end;
  var foot := TVec(n.foot[0]);
  var sea := Boolean(n.foot[1]);
  var up := vnorm(foot);
  var wdir := TVec(wind.dir);
  var w := vsub(wdir, sc(up, vdot(wdir, up)));
  var nn := enu(foot)[1];
  var into: TVec;
  if vlen(w) > 1e-6 then into := sc(vnorm(w), -1) else into := nn;
  var err := (turbUnit(n.seed, 0) - 0.5) * 0.14;
  if Float(wind.speed) < 2 then err := err + (turbUnit(n.seed, 4) - 0.5) * 3 else err := err + 0;
  var right0 := vnorm(vcross(into, up));
  var fwd := vnorm(vadd(sc(into, Cos(err)), sc(right0, Sin(err))));
  var right := vnorm(vcross(fwd, up));
  var sr := Float(n.site.rotor) / REF_D;
  var base: TVec;
  if sea then base := vadd(foot, sc(up, SEA_DECK)) else base := foot;
  var deck: Float := 0;
  if sea then deck := SEA_DECK;
  var hubFromBase := Float(n.site.hub) - deck;
  var sv := Max((hubFromBase - ROTOR_AT[1] * sr) / TOWER_TOP, 0.1);
  var sx := Max(sr, 0.5);
  result := TTurbFrame.Create;
  result.foot := foot;
  result.base := base;
  result.up := up;
  result.fwd := fwd;
  result.right := right;
  result.sv := sv;
  result.sx := sx;
  result.sr := sr;
  result.sea := sea;
end;

procedure pushInst(outp: Variant; mesh: Integer; const org, x, y, z, t: TVec);
begin
  var l := outp.byMesh.get(mesh);
  if not Truthy(l) then
  begin
    l := NewArr;
    outp.byMesh.set(mesh, l);
  end;
  l.push(org[0], org[1], org[2], mesh, x[0], x[1], x[2], t[0], y[0], y[1], y[2], t[1], z[0], z[1], z[2], t[2]);
end;

function TTurbines.draw(const cam: TVec; time: Float; wind: Variant; night: Boolean; base: Integer; outp: Variant): Variant;
begin
  asm for (const l of (@outp).byMesh.values()) l.length = 0; (@outp).lights.length = 0; end;
  for var k := 0 to ArrLen(nearList) - 1 do
  begin
    var n := nearList[k];
    var f := TTurbines.frame(n, wind);
    if f = nil then continue;
    var rel := vsub(f.foot, cam);
    var d := vlen(rel);
    var top := vadd(f.base, sc(f.up, TOWER_TOP * f.sv));
    if night and (d < REACH * 1.6) and (Integer(outp.lights.length) < 256 * 16) then
    begin
      // red obstruction lights on the nacelle (ICAO medium intensity), flashing a second on, a second off, the region together
      var lat := vsub(vadd(vadd(top, sc(f.up, 5.2 * f.sr)), sc(f.fwd, -4.8 * f.sr)), cam);
      outp.lights.push(lat[0], lat[1], lat[2], 60, 0, 0, 0, 0, 1, RT(28) / 255, RT(20) / 255, 0, 20, 0, 128, 0);
    end;
    if d > REACH then continue;
    var far := d > NEAR_M;
    var g := 0.6 + 0.05 * turbUnit(n.seed, 2);
    var tint: TVec := [g, g * 1.01, g * 0.995];
    var back := sc(f.fwd, -1);
    // the tower, on the ground (or on the transition piece at sea)
    var mt := TOWER;
    if far then mt := TOWER_FAR;
    pushInst(outp, base + mt, vsub(f.base, cam), sc(f.right, f.sx), sc(f.up, f.sv), sc(back, f.sx), tint);
    if f.sea then
    begin
      var kk := Max(f.sx, 0.8);
      pushInst(outp, base + TRANSITION, rel, sc(f.right, kk), f.up, sc(back, kk), [1.0, 1.0, 1.0]);
    end;
    var nx := sc(f.right, f.sr);
    var ny := sc(f.up, f.sr);
    var nz := sc(back, f.sr);
    var mn := NACELLE;
    if far then mn := NACELLE_FAR;
    pushInst(outp, base + mn, vsub(top, cam), nx, ny, nz, tint);
    // the rotor: at the hub, tilted, turning about its axis
    var v := Float(wind.speed) * Pow(Float(n.site.hub) / 100, 0.14);
    var stopped := turbUnit(n.seed, 3) < 0.04;
    var w: Float := 0;
    if not stopped then w := omega(n.site.rotor, v);
    var spin := turbUnit(n.seed, 1) * 2 * PI + w * time;
    // nacelle frame * translate(ROTOR_AT) * rotX(TILT) * rotZ(spin)
    var ct := Cos(TILT);
    var st := Sin(TILT);
    var cs := Cos(spin);
    var ss := Sin(spin);
    // rotX(t): y' = y cos - z sin, z' = y sin + z cos; then rotZ(s) on (x, y)
    var ax := vadd(vadd(sc(nx, cs), sc(ny, ss * ct)), sc(nz, ss * st));
    var ay := vadd(vadd(sc(nx, -ss), sc(ny, cs * ct)), sc(nz, cs * st));
    var az := vadd(vadd(sc(nx, 0), sc(ny, -st)), sc(nz, ct));
    var ra := ROTOR_AT;
    var org := vadd(vsub(top, cam), vadd(vadd(sc(nx, ra[0]), sc(ny, ra[1])), sc(nz, ra[2])));
    var mr := ROTOR;
    if far then mr := ROTOR_FAR
    else if banded(n.site, n.seed) then mr := ROTOR_BANDS;
    pushInst(outp, base + mr, org, ax, ay, az, tint);
  end;
  result := outp;
end;

function TTurbines.hit(const a, b: TVec; r: Float; wind: Variant): Variant;
begin
  for var k := 0 to ArrLen(nearList) - 1 do
  begin
    var n := nearList[k];
    var f := TTurbines.frame(n, wind);
    var hub_: Float := n.site.hub;
    var rotor: Float := n.site.rotor;
    if (f = nil) or (vlen(vsub(f.foot, b)) > hub_ + rotor) then continue;
    // the tower: a cylinder up to the nacelle
    var top := vadd(f.base, sc(f.up, TOWER_TOP * f.sv + 4 * f.sr));
    var pq := closest(a, b, f.base, top);
    if vlen(vsub(pq[0], pq[1])) < r + 2.2 * f.sx then
    begin
      result := pq[0];
      exit;
    end;
    // the rotor: its disc (a little thick), out to the tips
    var hub := vadd(f.foot, sc(f.up, hub_));
    var axis := f.fwd;
    var da := vdot(vsub(a, hub), axis);
    var db := vdot(vsub(b, hub), axis);
    var slab := r + 2;
    if (Abs(da) < slab) or (Abs(db) < slab) or (MathSign(da) <> MathSign(db)) then
    begin
      var t: Float := 0;
      if Abs(da - db) > 1e-9 then t := Min(Max(da / (da - db), 0), 1);
      var p2 := vadd(a, sc(vsub(b, a), t));
      var rel := vsub(p2, hub);
      var off := vsub(rel, sc(axis, vdot(rel, axis)));
      if vlen(off) < rotor * 0.5 + r * 0.5 then
      begin
        result := p2;
        exit;
      end;
    end;
  end;
  result := JNull;
end;

function turbineModels(objs: Variant): Variant;
begin
  result := NewArr;
  for var name in PIECES do
  begin
    var ov := objs.get(name);
    if not Truthy(ov) then JSThrow('wind turbine model: no piece "' + name + '"');
    var ob: TFaObj;
    asm @ob = @ov; end;
    var m := ob.mesh;
    var nv := m.pos.Length div 3;
    var col := F32(nv * 4);
    for var i := 0 to nv - 1 do
    begin
      col[i * 4] := m.col[i * 4];
      col[i * 4 + 1] := m.col[i * 4 + 1];
      col[i * 4 + 2] := m.col[i * 4 + 2];
      if m.mat[i * 4] < 0.5 then col[i * 4 + 3] := 0 else col[i * 4 + 3] := 1;
    end;
    result.push(O(['pos', m.pos, 'nrm', m.nrm, 'col', col, 'idx', m.idx]));
  end;
end;

end.
