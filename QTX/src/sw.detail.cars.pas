unit sw.detail.cars;

// 1:1 port of NativeJS/src/detail/cars.js
// Traffic (port of src/cars.rs): procedurally modelled vehicles and a light
// simulation that drives them along each detail tile's lane graph
// (sw.detail.roads), handing them on to the neighbouring tile at its border.
//
// Cars, the lane graph and its node map stay JS objects (TCar types one); the
// vehicle specs are a JS literal typed by TCarSpec.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.detail.buildings, sw.detail.roads;

const
  N_MODELS = 8;
  // floats per car vertex: pos3, nrm3, col4 (alpha = material: 0 paint, 0.25 headlight, 0.5 glass, 0.75 tail light, 1 trim)
  CV = 10;

type
  TCar = class external 'Object'
  public
    path: Integer;
    s: Float;
    fwd: Boolean;
    lane: Integer;
    v, vmul: Float;
    model: Integer;
    col: TVec;
    rank: Float;
    shift: TVec;
    gap: Float;
  end;

  TCarSpec = class external 'Object'
  public
    len, w, h, clear, belt, hood, deck, hood_end, roof0, roof1, deck0, wheel_r: Float;
    axles: TFloatArray;
    inset, glass_to: Float;
    bed, flat_front, cargo: Boolean;
  end;

function CAR_LEN: TFloatArray;
function SPECS: array of TCarSpec;
// All car meshes in one buffer: {verts: Float32Array (CV per vertex), idx: Uint32Array, meshes: [{first, count, base}] (16)}
function buildCarModels: Variant;
// Node map of a lane graph: key -> [{path, at, end (0 start, 1 end, 2 along)}]. Sets net.nodes, net.weight.
function linkNet(net: Variant): Variant;
// The cars of a tile (net from linkNet): a JS array of cars.
function spawn(net: Variant; tileSeed: Integer; max: Integer = 520): Variant;
// Where a car sits and which way it points, relative to the tile centre: [pos, dir]. (JS pose: it clashed with sw.pose)
function carPose(net: Variant; c: TCar; const up: TVec): Variant;
// Put a car arriving from a neighbouring tile onto this tile's roads; the car or null.
function enter(net: Variant; car: TCar; key: Float; const up, was: TVec): Variant;
procedure respawn(net: Variant; car: TCar; seed: Integer);
// Advance every car of one tile by dt (s); the cars that leave: [{car, edge, key, was}].
function step(net, cars: Variant; dt: Float; const up: TVec; tick: Integer): Variant;
// How busy the roads are through the day (0..1) by local hour.
function activity(hour: Float): Float;

implementation

function CAR_LEN: TFloatArray; begin result := [4.7, 4.0, 4.7, 5.4, 5.2, 4.4, 11.5, 7.6]; end;

function add3(const a, b: TVec): TVec; begin result := [a[0] + b[0], a[1] + b[1], a[2] + b[2]]; end;
function sub3(const a, b: TVec): TVec; begin result := [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; end;
function dot3(const a, b: TVec): Float; begin result := a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; end;
function cross3(const a, b: TVec): TVec; begin result := [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; end;
function norm3(const a: TVec): TVec;
begin
  var l := Hypot3(a[0], a[1], a[2]);
  if l > 0 then result := [a[0] / l, a[1] / l, a[2] / l] else result := [0.0, 0.0, 0.0];
end;

// ---------------------------------------------------------------- models
type
  TModelBuilder = class
  public
    vp, vn, vc: TVecArray;
    ii: TIntArray;
    constructor Create;
    procedure poly(const p: TVecArray; const col: TVec);
    procedure cuboid(const lo, hi, col: TVec);
    // average normals across faces that meet at a shallow angle (curved panels, crisp creases)
    procedure smooth(cosLimit: Float);
  end;

constructor TModelBuilder.Create;
begin
  vp := []; vn := []; vc := [];
  ii := [];
end;

procedure TModelBuilder.poly(const p: TVecArray; const col: TVec);
begin
  var n: TVec := [0.0, 0.0, 0.0];
  for var k := 1 to p.Length - 2 do
  begin
    var a := sub3(p[k], p[0]); var b := sub3(p[k + 1], p[0]);
    n := add3(n, cross3(a, b));
  end;
  n := norm3(n);
  var b := vp.Length;
  for var q in p do
  begin
    vp.Add(q);
    vn.Add(n);
    vc.Add(col);
  end;
  for var k := 1 to p.Length - 2 do
  begin
    ii.Add(b);
    ii.Add(b + k);
    ii.Add(b + k + 1);
  end;
end;

procedure TModelBuilder.cuboid(const lo, hi, col: TVec);
  function p(x, y, z: Boolean): TVec;
  begin
    result := [0.0, 0.0, 0.0];
    if x then result[0] := hi[0] else result[0] := lo[0];
    if y then result[1] := hi[1] else result[1] := lo[1];
    if z then result[2] := hi[2] else result[2] := lo[2];
  end;
begin
  var F := false; var T := true;
  poly([p(F, F, T), p(T, F, T), p(T, T, T), p(F, T, T)], col);
  poly([p(T, F, F), p(F, F, F), p(F, T, F), p(T, T, F)], col);
  poly([p(T, F, T), p(T, F, F), p(T, T, F), p(T, T, T)], col);
  poly([p(F, F, F), p(F, F, T), p(F, T, T), p(F, T, F)], col);
  poly([p(F, T, T), p(T, T, T), p(T, T, F), p(F, T, F)], col);
  poly([p(F, F, F), p(T, F, F), p(T, F, T), p(F, F, T)], col);
end;

procedure TModelBuilder.smooth(cosLimit: Float);
begin
  var map: Variant;
  asm @map = new Map(); end;
  var groups: array of TIntArray := [];
  for var k := 0 to vp.Length - 1 do
  begin
    var v := vp[k];
    var key := JStr(MathRound(v[0] * 500)) + ',' + JStr(MathRound(v[1] * 500)) + ',' + JStr(MathRound(v[2] * 500));
    if not Truthy(map.has(key)) then
    begin
      map.set(key, groups.Length);
      groups.Add([]);
    end;
    groups[Round(JNum(map.get(key)))].Add(k);
  end;
  var orig := vn.Copy(0, vn.Length);
  for var g in groups do
    for var a in g do
    begin
      var n: TVec := [0.0, 0.0, 0.0];
      for var b in g do
        if (dot3(orig[a], orig[b]) > cosLimit) and (Abs(vc[a][3] - vc[b][3]) < 0.1) then n := add3(n, orig[b]);
      vn[a] := norm3(n);
    end;
end;

function lerpKnots(const k: TVecArray; f: Float): Float;
begin
  for var i := 0 to k.Length - 2 do
    if f <= k[i + 1][0] then
    begin
      var t := Min(Max((f - k[i][0]) / Max(k[i + 1][0] - k[i][0], 1e-5), 0), 1);
      exit(k[i][1] + (k[i + 1][1] - k[i][1]) * t);
    end;
  result := k[k.Length - 1][1];
end;

function C4(r, g, b, a: Float): TVec; begin result := [r, g, b, a]; end;
function mir(const p: TVec): TVec; begin result := [-p[0], p[1], p[2]]; end;

// One vehicle (x right, y up, z backward: the nose at -z), as cars.rs `vehicle`.
function vehicle(s: TCarSpec): TModelBuilder;
var
  m: TModelBuilder;
  top, wide: TVecArray;
  trim, glass: TVec;

  function ring(f: Float): TVecArray;
  begin
    var z := (f - 0.5) * s.len;
    var wb := lerpKnots(wide, f);
    var t := lerpKnots(top, f);
    var cabin := (f > s.hood_end + 0.001) and (f < s.deck0 - 0.001);
    var ys := Min(s.belt + 0.06 * (f - 0.5), t - 0.05);
    var lift: Float := 0;
    if (f < 0.02) or (f > 0.98) then lift := 0.1;
    var r3, r4: TVec;
    if cabin then
    begin
      r3 := [wb - s.inset, t - 0.05, z];
      r4 := [(wb - s.inset) * 0.62, t, z];
    end
    else
    begin
      r3 := [wb * 0.9, t - 0.01, z];
      r4 := [wb * 0.45, t + 0.015, z];
    end;
    result := [V3(wb * 0.84, s.clear + lift, z), V3(wb, s.clear + 0.15 + lift, z), V3(wb, ys, z), r3, r4];
  end;

  procedure q(dir, z, x0, x1, ya, yb: Float; const col: TVec);
  begin
    var p: TVecArray := [V3(x0, ya, z), V3(x1, ya, z), V3(x1, yb, z), V3(x0, yb, z)];
    if dir < 0 then m.poly([p[1], p[0], p[3], p[2]], col) else m.poly(p, col);
  end;

begin
  var PAINTC := C4(1, 1, 1, 0);
  glass := C4(0.02, 0.03, 0.04, 0.5);
  trim := C4(0.025, 0.025, 0.028, 1);
  var tyre := C4(0.012, 0.012, 0.013, 1);
  m := TModelBuilder.Create;
  top := [V2(0, s.hood - 0.14), V2(0.04, s.hood - 0.03), V2(s.hood_end, s.hood + 0.04), V2(s.roof0, s.h), V2(s.roof1, s.h - 0.02), V2(s.deck0, s.deck), V2(Max(0.97, s.deck0), s.deck - 0.03), V2(1, s.deck - 0.1)];
  wide := [V2(0, s.w * 0.8), V2(0.035, s.w * 0.94), V2(0.12, s.w), V2(0.9, s.w), V2(0.97, s.w * 0.96), V2(1, s.w * 0.84)];
  var fs0: TFloatArray := [0, 0.035, 0.12, s.hood_end, s.roof0, (s.roof0 + s.roof1) * 0.5, s.roof1, s.deck0, 0.9, 0.97, 1];
  asm (@fs0).sort((a, b) => a - b); end;
  var fs: TFloatArray := [];
  for var i := 0 to fs0.Length - 1 do
    if (i = 0) or (Abs(fs0[i] - fs0[i - 1]) >= 0.008) then fs.Add(fs0[i]);
  for var w := 0 to fs.Length - 2 do
  begin
    var a := ring(fs[w]); var b := ring(fs[w + 1]);
    var mid := (fs[w] + fs[w + 1]) * 0.5;
    var cabin := (mid > s.hood_end) and (mid < s.deck0);
    var screen := ((mid > s.hood_end) and (mid < s.roof0)) or ((mid > s.roof1) and (mid < s.deck0));
    var bed := s.bed and (mid > s.deck0);
    for var j := 0 to 3 do
    begin
      var col := PAINTC;
      if j = 0 then col := trim
      else if (j = 2) and cabin and (mid < s.glass_to) then col := glass
      else if (j = 3) and screen and (mid < Max(s.glass_to, s.roof0)) then col := glass
      else if (j = 3) and bed then col := trim;
      m.poly([a[j], b[j], b[j + 1], a[j + 1]], col);
      m.poly([mir(a[j + 1]), mir(b[j + 1]), mir(b[j]), mir(a[j])], col);
    end;
    var col := PAINTC;
    if screen and (mid < Max(s.glass_to, s.roof0)) then col := glass
    else if bed then col := trim;
    m.poly([a[4], b[4], mir(b[4]), mir(a[4])], col);
    m.poly([mir(a[0]), mir(b[0]), b[0], a[0]], trim);
  end;
  // nose and tail
  for var e := 0 to 1 do
  begin
    var f: Float := e;
    var dir: Float := 2 * e - 1;
    var r := ring(f);
    var loop: TVecArray := r.Copy(0, r.Length);
    for var i := r.Length - 1 downto 0 do loop.Add(mir(r[i]));
    if dir > 0 then loop.Reverse;
    m.poly(loop, PAINTC);
    var z := r[0][2] + dir * 0.012;
    var y0 := r[2][1] - 0.2; var y1 := r[2][1] - 0.04;
    var wx := r[1][0];
    if dir < 0 then
    begin
      q(dir, z, wx * 0.42, wx * 0.86, y0, y1, C4(0.9, 0.9, 0.82, 0.25));
      q(dir, z, -wx * 0.86, -wx * 0.42, y0, y1, C4(0.9, 0.9, 0.82, 0.25));
      q(dir, z, -wx * 0.36, wx * 0.36, s.clear + 0.22, y1 - 0.03, trim);
      if s.flat_front then q(dir, z, -wx * 0.9, wx * 0.9, s.belt + 0.08, s.h - 0.3, glass);
    end
    else
    begin
      q(dir, z, wx * 0.5, wx * 0.9, y0, y1, C4(0.45, 0.01, 0.01, 0.75));
      q(dir, z, -wx * 0.9, -wx * 0.5, y0, y1, C4(0.45, 0.01, 0.01, 0.75));
      if s.flat_front then q(dir, z, -wx * 0.8, wx * 0.8, s.belt + 0.1, s.h - 0.35, glass);
    end;
    q(dir, z, -wx * 0.96, wx * 0.96, s.clear + 0.1, s.clear + 0.3, trim);
  end;
  m.smooth(0.82);
  // wheels, with dark arches above them (8 segments: they are small)
  for var af in s.axles do
  begin
    var z := (af - 0.5) * s.len;
    var wb := lerpKnots(wide, af);
    var sds: TFloatArray := [-1.0, 1.0];
    for var sd in sds do
    begin
      var x0 := sd * (wb - 0.2); var x1 := sd * (wb + 0.025);
      var N := 10;
      var pt := function (k: Integer; x, r: Float): TVec
        begin
          var a := (k / N) * PI * 2;
          result := [x, s.wheel_r + Sin(a) * r, z + Cos(a) * r];
        end;
      for var k := 0 to N - 1 do
      begin
        var a := k; var b := (k + 1) mod N;
        var quad: TVecArray := [pt(a, x0, s.wheel_r), pt(b, x0, s.wheel_r), pt(b, x1, s.wheel_r), pt(a, x1, s.wheel_r)];
        if sd > 0 then m.poly(quad, tyre) else m.poly([quad[1], quad[0], quad[3], quad[2]], tyre);
        var hub := s.wheel_r * 0.62;
        var rg: TVecArray := [pt(a, x1, s.wheel_r), pt(b, x1, s.wheel_r), pt(b, x1, hub), pt(a, x1, hub)];
        if sd > 0 then m.poly(rg, tyre) else m.poly([rg[1], rg[0], rg[3], rg[2]], tyre);
        var disc: TVecArray := [V3(x1 - sd * 0.02, s.wheel_r, z), pt(a, x1, hub), pt(b, x1, hub)];
        if sd > 0 then m.poly(disc, C4(0.33, 0.34, 0.35, 1)) else m.poly([disc[0], disc[2], disc[1]], C4(0.33, 0.34, 0.35, 1));
      end;
      var xa := sd * (wb + 0.006); var arch := s.wheel_r * 1.24;
      for var k := 0 to N div 2 - 1 do
      begin
        var tri: TVecArray := [V3(xa, s.wheel_r, z), pt(k, xa, arch), pt(k + 1, xa, arch)];
        if sd > 0 then m.poly(tri, C4(0.008, 0.008, 0.008, 1)) else m.poly([tri[0], tri[2], tri[1]], C4(0.008, 0.008, 0.008, 1));
      end;
    end;
  end;
  if not s.flat_front then
  begin
    var z := (s.roof0 - 0.5) * s.len - 0.1;
    var sds: TFloatArray := [-1.0, 1.0];
    for var sd in sds do
    begin
      var x := sd * (s.w + 0.07);
      m.cuboid(V3(x - 0.07, s.belt + 0.02, z - 0.05), V3(x + 0.07, s.belt + 0.14, z + 0.05), trim);
    end;
  end;
  if s.cargo then
  begin
    var z0 := (s.deck0 + 0.015 - 0.5) * s.len; var z1 := 0.495 * s.len;
    m.cuboid(V3(-s.w - 0.05, s.deck - 0.05, z0), V3(s.w + 0.05, s.deck + 2.1, z1), C4(0.62, 0.62, 0.6, 1));
  end;
  result := m;
end;

// A cheap stand-in for far away: a body box, a glass cabin box and the lamp faces.
function farVehicle(s: TCarSpec): TModelBuilder;
begin
  var m := TModelBuilder.Create;
  var z0 := -s.len * 0.5; var z1 := s.len * 0.5;
  var zc0 := (s.hood_end - 0.5) * s.len; var zc1 := (s.deck0 - 0.5) * s.len;
  m.cuboid(V3(-s.w, s.clear, z0), V3(s.w, Max(s.belt, s.hood), z1), C4(1, 1, 1, 0));
  if s.cargo then m.cuboid(V3(-s.w - 0.05, s.deck - 0.05, (s.deck0 - 0.5) * s.len), V3(s.w + 0.05, s.deck + 2.1, z1), C4(0.62, 0.62, 0.6, 1));
  var cc: TVec;
  if s.glass_to < 1 then cc := C4(1, 1, 1, 0) else cc := C4(0.03, 0.04, 0.05, 0.5);
  m.cuboid(V3(-(s.w - s.inset), Max(s.belt, s.hood) - 0.01, zc0), V3(s.w - s.inset, s.h, zc1), cc);
  var y0 := s.belt - 0.25; var y1 := s.belt - 0.05;
  m.poly([V3(s.w * 0.9, y0, z0 - 0.01), V3(s.w * 0.4, y0, z0 - 0.01), V3(s.w * 0.4, y1, z0 - 0.01), V3(s.w * 0.9, y1, z0 - 0.01)], C4(0.9, 0.9, 0.82, 0.25));
  m.poly([V3(-s.w * 0.4, y0, z0 - 0.01), V3(-s.w * 0.9, y0, z0 - 0.01), V3(-s.w * 0.9, y1, z0 - 0.01), V3(-s.w * 0.4, y1, z0 - 0.01)], C4(0.9, 0.9, 0.82, 0.25));
  m.poly([V3(s.w * 0.5, y0, z1 + 0.01), V3(s.w * 0.9, y0, z1 + 0.01), V3(s.w * 0.9, y1, z1 + 0.01), V3(s.w * 0.5, y1, z1 + 0.01)], C4(0.45, 0.01, 0.01, 0.75));
  m.poly([V3(-s.w * 0.9, y0, z1 + 0.01), V3(-s.w * 0.5, y0, z1 + 0.01), V3(-s.w * 0.5, y1, z1 + 0.01), V3(-s.w * 0.9, y1, z1 + 0.01)], C4(0.45, 0.01, 0.01, 0.75));
  result := m;
end;

var SPECSC: array of TCarSpec;
function SPECS: array of TCarSpec;
begin
  if SPECSC.Length = 0 then
    asm
      const BASE = { len: 4.7, w: 0.91, h: 1.43, clear: 0.2, belt: 0.92, hood: 0.86, deck: 0.95, hood_end: 0.3, roof0: 0.41, roof1: 0.68, deck0: 0.82, wheel_r: 0.33, axles: [0.185, 0.8], inset: 0.2, glass_to: 2.0, bed: false, flat_front: false, cargo: false };
      @SPECSC = [
        { ...BASE },
        { ...BASE, len: 4.0, w: 0.88, h: 1.47, belt: 0.94, hood: 0.88, deck: 1.0, hood_end: 0.26, roof0: 0.38, roof1: 0.8, deck0: 0.96, axles: [0.2, 0.82] },
        { ...BASE, w: 0.96, h: 1.74, clear: 0.27, belt: 1.08, hood: 1.02, deck: 1.14, hood_end: 0.27, roof0: 0.37, roof1: 0.9, deck0: 0.985, wheel_r: 0.38, inset: 0.16 },
        { ...BASE, len: 5.4, w: 0.98, h: 1.8, clear: 0.3, belt: 1.12, hood: 1.08, deck: 1.16, hood_end: 0.27, roof0: 0.35, roof1: 0.55, deck0: 0.6, wheel_r: 0.4, axles: [0.17, 0.78], inset: 0.14, bed: true },
        { ...BASE, len: 5.2, w: 0.98, h: 2.0, clear: 0.24, belt: 1.12, hood: 1.05, deck: 1.96, hood_end: 0.1, roof0: 0.2, roof1: 0.98, deck0: 0.99, wheel_r: 0.36, axles: [0.17, 0.78], inset: 0.1, glass_to: 0.4 },
        { ...BASE, len: 4.4, w: 0.96, h: 1.2, clear: 0.13, belt: 0.8, hood: 0.72, deck: 0.92, hood_end: 0.36, roof0: 0.48, roof1: 0.62, deck0: 0.9, wheel_r: 0.34, axles: [0.19, 0.8], inset: 0.26 },
        { ...BASE, len: 11.5, w: 1.26, h: 3.1, clear: 0.34, belt: 1.5, hood: 1.5, deck: 3.05, hood_end: 0.006, roof0: 0.02, roof1: 0.985, deck0: 0.995, wheel_r: 0.5, axles: [0.16, 0.74, 0.8], inset: 0.06, flat_front: true },
        { ...BASE, len: 7.6, w: 1.12, h: 2.5, clear: 0.4, belt: 1.5, hood: 1.42, deck: 1.05, hood_end: 0.05, roof0: 0.1, roof1: 0.25, deck0: 0.27, wheel_r: 0.46, axles: [0.12, 0.75, 0.82], inset: 0.08, cargo: true },
      ];
    end;
  result := SPECSC;
end;

function buildCarModels: Variant;
begin
  var all: array of TModelBuilder := [];
  for var s in SPECS do all.Add(vehicle(s));
  for var s in SPECS do all.Add(farVehicle(s));
  var nv := 0; var ni := 0;
  for var m in all do
  begin
    nv := nv + m.vp.Length;
    ni := ni + m.ii.Length;
  end;
  var verts := F32(nv * CV); var idx := U32(ni);
  var meshes := NewArr;
  var vo := 0; var io := 0;
  for var m in all do
  begin
    for var k := 0 to m.vp.Length - 1 do
    begin
      var p := m.vp[k]; var n := m.vn[k]; var c := m.vc[k];
      verts.set([p[0], p[1], p[2], n[0], n[1], n[2], c[0], c[1], c[2], c[3]], (vo + k) * CV);
    end;
    var ix := m.ii;
    idx.set(ix, io);
    meshes.push(O(['first', io, 'count', m.ii.Length, 'base', vo]));
    vo := vo + m.vp.Length;
    io := io + m.ii.Length;
  end;
  result := O(['verts', verts, 'idx', idx, 'meshes', meshes]);
end;

// ---------------------------------------------------------------- traffic
function density(cls: Integer): Float;
begin
  case cls of
    0: result := RT(1) / 42;
    1: result := RT(1) / 48;
    2: result := RT(1) / 55;
    3: result := RT(1) / 75;
    4: result := RT(1) / 110;
    5: result := RT(1) / 210;
  else result := RT(1) / 800;
  end;
end;

function livery(model: Integer; h: Float): TFloatArray;
begin
  if model = 6 then
  begin
    var t: array of TFloatArray;
    asm @t = [[0.75, 0.75, 0.72], [0.5, 0.03, 0.02], [0.62, 0.42, 0.02], [0.03, 0.12, 0.35], [0.6, 0.22, 0.02]]; end;
    exit(t[Floor(h * 5) mod 5]);
  end;
  if model = 7 then
  begin
    var t: array of TFloatArray;
    asm @t = [[0.75, 0.75, 0.72], [0.4, 0.4, 0.4], [0.05, 0.1, 0.3], [0.4, 0.04, 0.03]]; end;
    exit(t[Floor(h * 4) mod 4]);
  end;
  result := paint(h);
end;

function pathOf(net: Variant; i: Integer): TRoadPath;
begin
  asm @result = (@net).paths[@i]; end;
end;

function weight(p: TRoadPath): Float;
begin
  var k: Float := 2;
  if p.oneway then k := 1;
  result := p.len * density(p.cls) * p.lanes * k;
end;

function linkNet(net: Variant): Variant;
begin
  var nodes: Variant;
  asm @nodes = new Map(); end;
  var put := procedure (k: Variant; l: Variant)
    begin
      asm
        let a = (@nodes).get(@k);
        if (!a) (@nodes).set(@k, (a = []));
        a.push(@l);
      end;
    end;
  var np := ArrLen(net.paths);
  for var i := 0 to np - 1 do
  begin
    var p := pathOf(net, i);
    put(p.nodes[0], O(['path', i, 'at', 0, 'end', 0]));
    put(p.nodes[1], O(['path', i, 'at', p.len, 'end', 1]));
  end;
  for var i := 0 to np - 1 do
  begin
    var p := pathOf(net, i);
    for var k := 0 to ArrLen(p.junctions) - 1 do
      put(p.junctions[k][1], O(['path', i, 'at', p.junctions[k][0], 'end', 2]));
  end;
  net.nodes := nodes;
  var w: Float := 0;
  for var i := 0 to np - 1 do w := w + weight(pathOf(net, i));
  net.weight := w;
  result := net;
end;

function place(net: Variant; c: TCar; seed: Integer): Boolean;
begin
  var total := JNum(net.weight);
  if not (total > 0) then exit(false);
  var pick := hash(seed, 1) * total;
  for var i := 0 to ArrLen(net.paths) - 1 do
  begin
    var p := pathOf(net, i);
    var w := weight(p);
    if pick < w then
    begin
      c.path := i;
      c.s := hash(seed, 2) * p.len;
      c.fwd := p.oneway or (hash(seed, 3) < 0.5);
      c.lane := Min(Floor(hash(seed, 4) * p.lanes), p.lanes - 1);
      c.v := p.speed * c.vmul;
      c.shift := [0.0, 0.0, 0.0];
      exit(true);
    end;
    pick := pick - w;
  end;
  result := false;
end;

function spawnSeed(tileSeed, k: Integer): Integer;
begin
  asm @result = ((@tileSeed) ^ Math.imul(@k, 2654435761)) >>> 0; end;
end;

function spawn(net: Variant; tileSeed: Integer; max: Integer = 520): Variant;
begin
  var wt: Float := 0;
  if Truthy(net.weight) then wt := JNum(net.weight);
  var n := Min(Floor(wt), max);
  result := NewArr;
  for var k := 0 to n - 1 do
  begin
    var seed := spawnSeed(tileSeed, k);
    var cv := O(['path', 0, 's', 0, 'fwd', true, 'lane', 0, 'v', 0, 'vmul', 0.82 + 0.36 * hash(seed, 5), 'model', 0, 'col', [0.5, 0.5, 0.5],
      'rank', hash(seed, 6), 'shift', [0.0, 0.0, 0.0], 'gap', 1e9]);
    var c: TCar;
    asm @c = @cv; end;
    if place(net, c, seed) then
    begin
      c.model := carModel(hash(seed, 7), pathOf(net, c.path).cls <= 2);
      c.col := livery(c.model, hash(seed, 8));
      result.push(cv);
    end;
  end;
end;

procedure poseOf(net: Variant; c: TCar; const up: TVec; var pos, d: TVec);
begin
  var p := pathOf(net, c.path);
  var a: TFloatArray := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
  var b := a.Copy(0, 6); var cc := a.Copy(0, 6);
  samplePath(p, c.s, a);
  samplePath(p, c.s - 2.4, b);
  samplePath(p, c.s + 2.4, cc);
  d := norm3([cc[0] - b[0], cc[1] - b[1], cc[2] - b[2]]);
  if not c.fwd then d := [-d[0], -d[1], -d[2]];
  var right := norm3(cross3(d, up));
  var off: Float;
  if p.oneway then off := (c.lane + 0.5 - p.lanes * 0.5) * p.laneW
  else
  begin
    var sg: Float := 1;
    if Truthy(net.left) then sg := -1;
    off := (c.lane + 0.5) * p.laneW * sg;
  end;
  pos := [a[0] + right[0] * off, a[1] + right[1] * off, a[2] + right[2] * off];
end;

function carPose(net: Variant; c: TCar; const up: TVec): Variant;
begin
  var pos, d: TVec;
  poseOf(net, c, up, pos, d);
  // (locals passed by var are boxed: hand out plain copies)
  var pa := pos.Copy(0, 3); var da := d.Copy(0, 3);
  asm @result = [@pa, @da]; end;
end;

function posOf(net: Variant; c: TCar; const up: TVec): TVec;
begin
  var d: TVec;
  poseOf(net, c, up, result, d);
end;

function endOf(l: Variant): Integer;
begin
  asm @result = (@l)['end']; end;
end;

// The way onward from a node: [path, distance along, forward, weight] or null.
function onward(net, links: Variant; from: Integer; seed: Integer): Variant;
begin
  var opts := NewArr;
  for var i := 0 to ArrLen(links) - 1 do
  begin
    var l := links[i];
    var lp := Round(JNum(l.path));
    if lp = from then continue;
    var p := pathOf(net, lp);
    var w: Float := 1;
    if p.cls >= 6 then w := 0.2;
    var e := endOf(l);
    if e = 0 then opts.push([lp, 0, true, w])
    else if e = 1 then
    begin
      if not p.oneway then opts.push([lp, p.len, false, w]);
    end
    else
    begin
      opts.push([lp, l.at, true, w]);
      if not p.oneway then opts.push([lp, l.at, false, w]);
    end;
  end;
  var total: Float := 0;
  for var i := 0 to ArrLen(opts) - 1 do total := total + JNum(opts[i][3]);
  var u: Integer;
  asm @u = (@seed) >>> 0; end;
  var pick := hash(u, 11) * total;
  for var i := 0 to ArrLen(opts) - 1 do
  begin
    if pick < JNum(opts[i][3]) then exit(opts[i]);
    pick := pick - JNum(opts[i][3]);
  end;
  result := null;
end;

function enterSeed(rank, k: Float): Integer;
begin
  asm @result = (Math.floor((@rank) * 1e6) ^ ((@k) % 4294967296)) >>> 0; end;
end;

function enter(net: Variant; car: TCar; key: Float; const up, was: TVec): Variant;
begin
  for var k in nearKeys(key) do
  begin
    var links := net.nodes.get(k);
    if not Truthy(links) then continue;
    var o := onward(net, links, -1, enterSeed(car.rank, k));
    if Truthy(o) then
    begin
      car.path := Round(JNum(o[0]));
      car.s := JNum(o[1]);
      car.fwd := Truthy(o[2]);
      car.lane := Min(car.lane, pathOf(net, car.path).lanes - 1);
      var p := posOf(net, car, up);
      car.shift := sub3(was, p);
      if Hypot3(car.shift[0], car.shift[1], car.shift[2]) > 12 then car.shift := [0.0, 0.0, 0.0];
      asm @result = @car; end;
      exit;
    end;
  end;
  result := null;
end;

procedure respawn(net: Variant; car: TCar; seed: Integer);
begin
  place(net, car, seed);
end;

function stepSeed(tick, i: Integer): Integer;
begin
  asm @result = (Math.imul(@tick, 31) + (@i) * 7919) >>> 0; end;
end;

function carAt(cars: Variant; i: Integer): TCar;
begin
  asm @result = (@cars)[@i]; end;
end;

function step(net, cars: Variant; dt: Float; const up: TVec; tick: Integer): Variant;
begin
  // following distance: sort each lane by distance along, look at the car in front
  var order: TIntArray := [];
  for var i := 0 to ArrLen(cars) - 1 do order.Add(i);
  asm
    (@order).sort((a, b) => {
      const x = (@cars)[a], y = (@cars)[b];
      return x.path - y.path || +x.fwd - +y.fwd || x.lane - y.lane || x.s - y.s || a - b;
    });
  end;
  for var i := 0 to ArrLen(cars) - 1 do carAt(cars, i).gap := 1e9;
  var lens := CAR_LEN;
  for var w := 0 to order.Length - 2 do
  begin
    var a := carAt(cars, order[w]); var b := carAt(cars, order[w + 1]);
    if (a.path = b.path) and (a.fwd = b.fwd) and (a.lane = b.lane) then
    begin
      var g := b.s - a.s - (lens[a.model] + lens[b.model]) * 0.5;
      if a.fwd then a.gap := g else b.gap := g;
    end;
  end;
  var exits := NewArr;
  var decay := Exp(-dt * 2.2);
  var i := 0;
  while i < ArrLen(cars) do
  begin
    var seed := stepSeed(tick, i);
    var c := carAt(cars, i);
    var p := pathOf(net, c.path);
    var ahead: Float;
    if c.fwd then ahead := p.len - c.s else ahead := c.s;
    var target := p.speed * c.vmul;
    if (ahead < 22) and (p.cls >= 2) then target := Min(target, 4.5 + ahead * 0.45);
    target := Min(target, Max(c.gap - 2.5, 0) * 0.9);
    c.v := c.v + Min(Max(target - c.v, -7 * dt), 2.6 * dt);
    c.v := Max(c.v, 0);
    var before := c.s;
    var sg: Float := -1;
    if c.fwd then sg := 1;
    c.s := c.s + c.v * dt * sg;
    if (c.shift[0] <> 0) or (c.shift[1] <> 0) or (c.shift[2] <> 0) then c.shift := [c.shift[0] * decay, c.shift[1] * decay, c.shift[2] * decay];
    var next: Variant := null; var gone := false;
    if (c.s >= p.len) or (c.s <= 0) then
    begin
      var e := 0;
      if c.s >= p.len then e := 1;
      var key := p.nodes[e];
      var links := net.nodes.get(key);
      if Truthy(links) then next := onward(net, links, c.path, seed);
      if not Truthy(next) then
      begin
        if p.edge[e] <> 0 then
        begin
          gone := true;
          exits.push(O(['car', Variant(c), 'edge', p.edge[e], 'key', key, 'was', add3(posOf(net, c, up), c.shift)]));
        end
        else if not p.oneway then
        begin
          c.fwd := not c.fwd; // dead end: turn round
          c.s := Min(Max(c.s, 0), p.len);
          c.v := 0;
        end
        else place(net, c, seed);
      end;
    end
    else if (ArrLen(p.junctions) > 0) and (hash(seed, 12) < 0.3) then
    begin
      // passing a side street: sometimes take it
      var lo := Min(before, c.s); var hi := Max(before, c.s);
      var j: Variant := null;
      for var k := 0 to ArrLen(p.junctions) - 1 do
        if (JNum(p.junctions[k][0]) > lo) and (JNum(p.junctions[k][0]) <= hi) then
        begin
          j := p.junctions[k];
          break;
        end;
      if Truthy(j) then
      begin
        var links := net.nodes.get(j[1]);
        if Truthy(links) then
        begin
          var fl := links.filter(lambda (x: Variant): Boolean => endOf(x) <> 2);
          next := onward(net, fl, c.path, seed);
        end;
      end;
    end;
    if Truthy(next) then
    begin
      var was := add3(posOf(net, c, up), c.shift);
      c.path := Round(JNum(next[0]));
      c.s := JNum(next[1]);
      c.fwd := Truthy(next[2]);
      c.lane := Min(c.lane, pathOf(net, Round(JNum(next[0]))).lanes - 1);
      c.v := Min(c.v, 7);
      c.shift := sub3(was, posOf(net, c, up));
    end;
    if gone then
    begin
      cars[i] := cars[ArrLen(cars) - 1];
      cars.pop();
    end
    else i := i + 1;
  end;
  result := exits;
end;

function activity(hour: Float): Float;
  function bump(c, w: Float): Float;
  begin
    var x := (hour - c) / w;
    result := Exp(-(x * x));
  end;
begin
  result := Min(0.1 + 0.9 * (bump(8.3, 2.2) + bump(17.5, 2.8) + 0.7 * bump(13, 3)), 1);
end;

end.
