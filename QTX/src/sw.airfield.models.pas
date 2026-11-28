unit sw.airfield.models;

// 1:1 port of NativeJS/src/airfield/models.js (port of src/airmodels.rs):
// five sizes of aircraft (a light single up to a wide-body twin), ground
// equipment, jet bridges, windsocks, PAPI units, floodlight masts and signs.
// All are instanced solids: forward is -Z, up +Y, the origin on the ground.
// The vertex colour's alpha picks the material: 0 paint (takes the instance
// tint), 0.5 glass, 1 as coloured.

interface

uses
  qtx.sysutils, sw.js, sw.math;

const
  N_TYPES = 5;
  // Per aircraft type: body, livery (fin and winglets, tinted separately), gear.
  M_BODY = 0;
  M_PAPI = 3 * N_TYPES;
  M_SOCK_POLE = M_PAPI + 1;
  M_SOCK = M_PAPI + 2;
  M_BRIDGE = M_PAPI + 3;
  M_BRIDGE_HEAD = M_PAPI + 4;
  M_MAST = M_PAPI + 5;
  M_TUG = M_PAPI + 6;
  M_CART = M_PAPI + 7;
  M_FUEL = M_PAPI + 8;
  M_LOADER = M_PAPI + 9;
  M_PUSHBACK = M_PAPI + 10;
  M_STAIRS = M_PAPI + 11;
  M_CONE = M_PAPI + 12;
  M_SIGN = M_PAPI + 13;
  COUNT = 3 * N_TYPES + 14;

// What the traffic needs to know about each type (array of plain objects:
// name, len, span, rf, nose, door, cy, sill, vApp, vRot, accel, tip, tail, lamp).
function TYPES: Variant;

// Every airport model, in the order of the M_* constants: [{pos, nrm, col, idx}]
function buildModels: Variant;
// All models in one buffer: { verts: Float32Array (pos3 nrm3 col4), idx: Uint32Array, draws: [{first, count, base}] }
function packModels: Variant; overload;
function packModels(models: Variant): Variant; overload;

implementation

const
  PAINT = 0.0;
  GLASS = 0.5;
  TRIM = 1.0;

var
  FTypes: Variant;

function WHITE: TVec; begin result := [0.82, 0.82, 0.82]; end;
function DARK: TVec;  begin result := [0.03, 0.03, 0.035]; end;
function METAL: TVec; begin result := [0.42, 0.44, 0.46]; end;

function vnorm(const a: TVec): TVec;
begin
  var l := Hypot3(a[0], a[1], a[2]);
  if l > 1e-12 then result := [a[0] / l, a[1] / l, a[2] / l]
  else result := [0.0, 0.0, 0.0];
end;

function TYPES: Variant;
begin
  if IsUndef(FTypes) then
    asm
      @FTypes = [
        { name: 'light single', len: 8.3, span: 11.0, rf: 0.62, nose: 2.3, door: 0.4, cy: 1.45, sill: 0.9, vApp: 33, vRot: 29, accel: 1.9, tip: [5.5, 2.25, 0.3], tail: [0, 2.7, 5.7], lamp: [2.6, 2.2, -0.2] },
        { name: 'business jet', len: 15.2, span: 15.9, rf: 0.86, nose: 6.6, door: 4.2, cy: 1.75, sill: 1.1, vApp: 58, vRot: 56, accel: 2.6, tip: [7.95, 1.9, 1.9], tail: [0, 4.5, 8.0], lamp: [1.2, 1.2, -1.0] },
        { name: 'regional jet', len: 32.5, span: 23.2, rf: 1.35, nose: 15.0, door: 12.2, cy: 2.5, sill: 1.6, vApp: 68, vRot: 68, accel: 2.3, tip: [11.6, 2.6, 4.2], tail: [0, 7.5, 16.6], lamp: [1.9, 1.8, -2.0] },
        { name: 'narrow-body', len: 37.6, span: 35.8, rf: 1.98, nose: 16.4, door: 12.6, cy: 3.5, sill: 3.4, vApp: 72, vRot: 75, accel: 2.2, tip: [17.9, 4.6, 5.6], tail: [0, 11.8, 20.4], lamp: [3.2, 2.9, -2.5] },
        { name: 'wide-body', len: 63.7, span: 60.9, rf: 3.1, nose: 27.5, door: 21.5, cy: 5.3, sill: 4.9, vApp: 76, vRot: 82, accel: 1.9, tip: [30.4, 7.4, 11.0], tail: [0, 18.5, 35.0], lamp: [5.0, 4.4, -4.0] },
      ];
    end;
  result := FTypes;
end;

//#############################################################################
// MB - mesh builder
//#############################################################################

type
  // a wing section: leading edge, chord along +Z, thickness
  TSect = record
    le: TVec;
    ch, t: Float;
  end;

  TMB = class
  public
    pos, nrm, col: array of Float;
    idx: array of Integer;
    function n: Integer;
    function vert(const p, nn, c: TVec; m: Float): Integer;
    procedure poly(const p: TVecArray; const c: TVec; m: Float);
    procedure cuboid(const lo, hi, c: TVec; m: Float);
    procedure beam(const a, b: TVec; w, h: Float; const c: TVec; m: Float);
    procedure loft(const rings: TVecArray; sides: Integer; const c: TVec; m: Float; caps: Boolean);
    procedure tube(const a, b: TVec; r: Float; sides: Integer; const c: TVec; m: Float);
    procedure panel(const root, tip: TSect; const up, c: TVec; m: Float);
    procedure wheel(const c: TVec; r, w: Float);
    function done: Variant;
  end;

function sect(const le: TVec; ch, t: Float): TSect;
begin
  result.le := le;
  result.ch := ch;
  result.t := t;
end;

function TMB.n: Integer;
begin
  result := pos.Length div 3;
end;

function TMB.vert(const p, nn, c: TVec; m: Float): Integer;
begin
  var k := vnorm(nn);
  pos.Add(p[0]); pos.Add(p[1]); pos.Add(p[2]);
  nrm.Add(k[0]); nrm.Add(k[1]); nrm.Add(k[2]);
  col.Add(c[0]); col.Add(c[1]); col.Add(c[2]); col.Add(m);
  result := n - 1;
end;

// flat polygon (fan), normal from its winding
procedure TMB.poly(const p: TVecArray; const c: TVec; m: Float);
begin
  var nn: TVec := [0.0, 0.0, 0.0];
  for var k := 1 to p.Length - 2 do
    nn := add(nn, cross(sub(p[k], p[0]), sub(p[k + 1], p[0])));
  var b := n;
  for var q in p do vert(q, nn, c, m);
  for var k := 1 to p.Length - 2 do
  begin
    idx.Add(b); idx.Add(b + k); idx.Add(b + k + 1);
  end;
end;

procedure TMB.cuboid(const lo, hi, c: TVec; m: Float);

  function p(x, y, z: Integer): TVec;
  begin
    result := [lo[0], lo[1], lo[2]];
    if x <> 0 then result[0] := hi[0];
    if y <> 0 then result[1] := hi[1];
    if z <> 0 then result[2] := hi[2];
  end;

begin
  poly([p(0, 0, 1), p(1, 0, 1), p(1, 1, 1), p(0, 1, 1)], c, m);
  poly([p(1, 0, 0), p(0, 0, 0), p(0, 1, 0), p(1, 1, 0)], c, m);
  poly([p(1, 0, 1), p(1, 0, 0), p(1, 1, 0), p(1, 1, 1)], c, m);
  poly([p(0, 0, 0), p(0, 0, 1), p(0, 1, 1), p(0, 1, 0)], c, m);
  poly([p(0, 1, 1), p(1, 1, 1), p(1, 1, 0), p(0, 1, 0)], c, m);
  poly([p(0, 0, 0), p(1, 0, 0), p(1, 0, 1), p(0, 0, 1)], c, m);
end;

// a box between two points with a given cross-section
procedure TMB.beam(const a, b: TVec; w, h: Float; const c: TVec; m: Float);
var
  side, up: TVec;

  function q(const p: TVec; s, u: Float): TVec;
  begin
    result := add(add(p, scale(side, s * w * 0.5)), scale(up, u * h * 0.5));
  end;

begin
  var d := vnorm(sub(b, a));
  if Abs(d[1]) > 0.95 then side := [1.0, 0.0, 0.0]
  else side := vnorm(cross(d, [0.0, 1.0, 0.0]));
  up := cross(side, d);
  var r: array of TVec := [V2(-1.0, -1.0), V2(1.0, -1.0), V2(1.0, 1.0), V2(-1.0, 1.0)];
  for var k := 0 to 3 do
  begin
    var r0 := r[k]; var r1 := r[(k + 1) mod 4];
    poly([q(a, r0[0], r0[1]), q(a, r1[0], r1[1]), q(b, r1[0], r1[1]), q(b, r0[0], r0[1])], c, m);
  end;
  poly([q(a, -1, 1), q(a, 1, 1), q(a, 1, -1), q(a, -1, -1)], c, m);
  poly([q(b, -1, -1), q(b, 1, -1), q(b, 1, 1), q(b, -1, 1)], c, m);
end;

// body of revolution about an axis parallel to Z: rings of (z, cx, cy, rx, ry), smooth-shaded
procedure TMB.loft(const rings: TVecArray; sides: Integer; const c: TVec; m: Float; caps: Boolean);
begin
  var b := n;
  for var k := 0 to rings.Length - 1 do
  begin
    var r := rings[k];
    var p := rings[Max(k - 1, 0)]; var q := rings[Min(k + 1, rings.Length - 1)];
    var dz := Max(q[0] - p[0], 1e-4);
    var sx := (q[3] - p[3]) / dz; var sy := (q[4] - p[4]) / dz;
    for var s := 0 to sides do
    begin
      var a := (s / sides) * TAU;
      var sn := Sin(a); var cs := Cos(a);
      var nn: TVec := [cs * Max(r[4], 1e-3), sn * Max(r[3], 1e-3), -(sx * cs * cs + sy * sn * sn) * Max(r[3], Max(r[4], 1e-3))];
      vert([r[1] + cs * r[3], r[2] + sn * r[4], r[0]], nn, c, m);
    end;
  end;
  var w := sides + 1;
  for var k := 0 to rings.Length - 2 do
    for var s := 0 to sides - 1 do
    begin
      var p00 := b + k * w + s; var p01 := p00 + 1; var p10 := b + (k + 1) * w + s; var p11 := p10 + 1;
      idx.Add(p00); idx.Add(p10); idx.Add(p01); idx.Add(p01); idx.Add(p10); idx.Add(p11);
    end;
  if caps then
    for var e := 0 to 1 do
    begin
      var r: TVec; var flip: Boolean;
      if e = 0 then begin r := rings[0]; flip := true; end
      else begin r := rings[rings.Length - 1]; flip := false; end;
      var ring: TVecArray := [];
      for var s := 0 to sides - 1 do
      begin
        var a := (s / sides) * TAU;
        ring.Add([r[1] + Cos(a) * r[3], r[2] + Sin(a) * r[4], r[0]]);
      end;
      if not flip then ring.Reverse;
      poly(ring, c, m);
    end;
end;

// a cylinder along any axis
procedure TMB.tube(const a, b: TVec; r: Float; sides: Integer; const c: TVec; m: Float);
begin
  var d := vnorm(sub(b, a));
  var s: TVec;
  if Abs(d[1]) > 0.95 then s := [1.0, 0.0, 0.0] else s := vnorm(cross(d, [0.0, 1.0, 0.0]));
  var u := cross(s, d);
  var base := n;
  var ends: TVecArray := [a, b];
  for var k := 0 to 1 do
  begin
    var p := ends[k];
    for var j := 0 to sides do
    begin
      var ang := (j / sides) * TAU;
      var nn := add(scale(s, Cos(ang)), scale(u, Sin(ang)));
      vert(add(p, scale(nn, r)), nn, c, m);
    end;
    var ring: TVecArray := [];
    var dir: Float := 1;
    if k <> 0 then dir := -1;
    for var j := 0 to sides - 1 do
    begin
      var ang := (j / sides) * TAU * dir;
      ring.Add(add(p, scale(add(scale(s, Cos(ang)), scale(u, Sin(ang))), r)));
    end;
    poly(ring, c, m);
  end;
  // (the cap polygons sit between the two rings in the vertex list)
  var w := sides + 1;
  var second := base + w + sides;
  for var j := 0 to sides - 1 do
  begin
    idx.Add(base + j); idx.Add(second + j); idx.Add(base + j + 1);
    idx.Add(base + j + 1); idx.Add(second + j); idx.Add(second + j + 1);
  end;
end;

// a wing-like panel from a root section to a tip section
procedure TMB.panel(const root, tip: TSect; const up, c: TVec; m: Float);

  function mk(const sc: TSect): TVecArray;

    function z(f: Float): TVec;
    begin
      result := add(sc.le, scale([0.0, 0.0, 1.0], sc.ch * f));
    end;

  begin
    var t := sc.t;
    result := [z(0), add(z(0.12), scale(up, t * 0.38)), add(z(0.38), scale(up, t * 0.5)), z(1),
               sub(z(0.38), scale(up, t * 0.5)), sub(z(0.12), scale(up, t * 0.38))];
  end;

begin
  var a := mk(root); var b := mk(tip);
  var span := vnorm(sub(tip.le, root.le));
  var flip := dot(cross(span, [0.0, 0.0, 1.0]), up) < 0;
  var base := n;
  var rs: array of TVecArray := [a, b];
  for var ring in rs do
    for var j := 0 to 5 do
    begin
      var p := ring[(j + 5) mod 6]; var q := ring[(j + 1) mod 6];
      var along := vnorm(sub(q, p));
      var nn := cross(along, span);
      if dot(nn, sub(ring[j], scale(add(ring[0], ring[3]), 0.5))) < 0 then nn := scale(nn, -1);
      vert(ring[j], nn, c, m);
    end;
  for var j := 0 to 5 do
  begin
    var p00 := base + j; var p01 := base + ((j + 1) mod 6); var p10 := base + 6 + j; var p11 := base + 6 + ((j + 1) mod 6);
    if flip then
    begin
      idx.Add(p00); idx.Add(p01); idx.Add(p10); idx.Add(p01); idx.Add(p11); idx.Add(p10);
    end else
    begin
      idx.Add(p00); idx.Add(p10); idx.Add(p01); idx.Add(p01); idx.Add(p10); idx.Add(p11);
    end;
  end;
  var cap := b.Copy(0, b.Length);
  if flip then cap.Reverse;
  poly(cap, c, m);
end;

procedure TMB.wheel(const c: TVec; r, w: Float);
begin
  var X: TVec := [1.0, 0.0, 0.0];
  tube(sub(c, scale(X, w * 0.5)), add(c, scale(X, w * 0.5)), r, 12, DARK, TRIM);
  tube(sub(c, scale(X, w * 0.5 + 0.01)), add(c, scale(X, w * 0.5 + 0.01)), r * 0.45, 8, METAL, TRIM);
end;

function TMB.done: Variant;
begin
  result := NewObj;
  result.pos := pos;
  result.nrm := nrm;
  result.col := col;
  result.idx := idx;
end;

//#############################################################################
// models
//#############################################################################

procedure nacelle(m: TMB; const c: TVec; r, l: Float);

  function z(f: Float): Float;
  begin
    result := c[2] + l * f;
  end;

  procedure disc(zz, rr: Float; const col: TVec; back: Boolean);
  begin
    var ring: TVecArray := [];
    for var k := 0 to 13 do
    begin
      var a := (k / 14) * TAU;
      ring.Add([c[0] + Cos(a) * rr, c[1] + Sin(a) * rr, zz]);
    end;
    if back then ring.Reverse;
    m.poly(ring, col, TRIM);
  end;

begin
  m.loft([V5(z(0), c[0], c[1], r * 0.9, r * 0.9), V5(z(0.12), c[0], c[1], r, r), V5(z(0.55), c[0], c[1], r, r),
          V5(z(0.86), c[0], c[1], r * 0.72, r * 0.72), V5(z(1), c[0], c[1], r * 0.5, r * 0.5)], 14, WHITE, PAINT, false);
  disc(z(0.04), r * 0.86, DARK, true);
  disc(z(0.03), r * 0.3, METAL, true);
  disc(z(0.995), r * 0.48, DARK, false);
  m.loft([V5(z(0), c[0], c[1], r * 0.9, r * 0.9), V5(z(0.02), c[0], c[1], r * 0.93, r * 0.93)], 14, METAL, TRIM, false);
end;

function aircraft(s: Variant): Variant;
var
  gear: TMB;
  gr: Float;
  twin: Boolean;

  procedure leg(g: TMB; x, z: Float; const top: TVec; bogie: Boolean);
  begin
    g.tube([x, gr, z], top, gr * 0.22, 8, METAL, TRIM);
    var w := gr * 0.55;
    var dzs: array of Float;
    if bogie then dzs := [-gr * 1.15, gr * 1.15] else dzs := [0.0];
    for var dz in dzs do
    begin
      if twin then
      begin
        g.wheel([x - w * 0.75, gr, z + dz], gr, w);
        g.wheel([x + w * 0.75, gr, z + dz], gr, w);
      end else
        g.wheel([x, gr, z + dz], gr, w);
    end;
  end;

begin
  var t: Integer := s.t;
  var ty := TYPES[t];
  var r: Float := ty.rf; var cy: Float := ty.cy; var L: Float := ty.len;
  var nose: Float := ty.nose;
  var z0 := -nose; var z1 := L - nose;
  var body := TMB.Create; var liv := TMB.Create;
  gear := TMB.Create;
  // fuselage: an ogive nose (drooped a little), a constant barrel, and a tail cone whose underside sweeps up
  var noseL := r * 3.4;
  var tailL: Float;
  if t = 0 then tailL := L * 0.55 else tailL := L * 0.3;
  var rings: TVecArray;
  for var k := 0 to 7 do
  begin
    var f := k / 7;
    var rr := r * Pow(Max(1 - Pow(1 - f, 2.1), 0), 0.62);
    rings.Add([z0 + noseL * f, 0, cy - r * 0.22 * Sqr(1 - f), Max(rr, 0.02), Max(rr, 0.02)]);
  end;
  var zt := z1 - tailL;
  rings.Add([(z0 + noseL + zt) * 0.5, 0, cy, r, r]);
  rings.Add([zt, 0, cy, r, r]);
  for var k := 1 to 6 do
  begin
    var f := k / 6;
    var rr := r * (1 - f * f * 0.86);
    rings.Add([zt + tailL * f, 0, cy + (r - rr) * 0.75, rr * (1 - 0.25 * f), rr]);
  end;
  body.loft(rings, 20, WHITE, PAINT, true);
  if t > 0 then
  begin
    // flight deck glass, and the cabin windows down each side
    var zc := z0 + noseL * 0.42;
    var rr := r * 0.8;
    var h := r * 0.34;
    for var sx in [-1.0, 1.0] do
      for var wi := 0 to 1 do
      begin
        var a0, a1, dz: Float;
        if wi = 0 then begin a0 := 0.05; a1 := 0.42; dz := 0; end
        else begin a0 := 0.46; a1 := 0.8; dz := r * 0.25; end;
        var p := lambda (a, z, up: Float): TVec => [sx * Sin(a * 1.25) * rr * 1.04, cy + r * 0.02 + up + Cos(a * 1.25) * rr * 0.36, z];
        var q: TVecArray := [p(a0, zc + dz, 0), p(a1, zc + dz + r * 0.2, 0), p(a1, zc + dz + r * 0.42, h), p(a0, zc + dz * 0.6 + r * 0.26, h)];
        if sx < 0 then q.Reverse;
        body.poly(q, DARK, GLASS);
      end;
    var w0 := z0 + noseL * 1.25; var w1 := zt + tailL * 0.1;
    var step: Float;
    if t >= 3 then step := 0.9 else step := 1.1;
    var wh := r * 0.17; var ww := Min(0.26, r * 0.2);
    var n := Floor((w1 - w0) / step);
    var door: Float := ty.door;
    for var k := 0 to n - 1 do
    begin
      var z := w0 + k * step;
      if Abs(z - (z0 + nose - door)) < 1.2 then continue;
      for var sx in [-1.0, 1.0] do
      begin
        var a := 0.22;
        var x := sx * r * Cos(a) * 1.012;
        var y := cy + r * Sin(a);
        var q: TVecArray := [v3(x, y - wh, z - ww), v3(x, y - wh, z + ww), v3(x * 0.992, y + wh, z + ww), v3(x * 0.992, y + wh, z - ww)];
        if sx > 0 then q.Reverse;
        body.poly(q, DARK, GLASS);
      end;
    end;
  end else
  begin
    // a light single's cabin: windscreen and side windows, propeller and spinner
    var zc := z0 + 1.55; var top := cy + r * 0.95;
    body.poly([v3(-r * 0.78, cy + r * 0.25, zc), v3(r * 0.78, cy + r * 0.25, zc), v3(r * 0.7, top, zc + 0.75), v3(-r * 0.7, top, zc + 0.75)], DARK, GLASS);
    for var sx in [-1.0, 1.0] do
    begin
      var q: TVecArray := [v3(sx * r * 0.99, cy + r * 0.2, zc + 0.3), v3(sx * r * 0.99, cy + r * 0.2, zc + 2.4), v3(sx * r * 0.86, top - 0.05, zc + 2.2), v3(sx * r * 0.86, top - 0.05, zc + 0.85)];
      if sx < 0 then q.Reverse;
      body.poly(q, DARK, GLASS);
    end;
    body.loft([V5(z0 - 0.32, 0, cy - 0.12, 0.02, 0.02), V5(z0 - 0.1, 0, cy - 0.12, 0.16, 0.16), V5(z0 + 0.06, 0, cy - 0.12, 0.2, 0.2)], 10, METAL, TRIM, false);
    body.beam([-0.95, cy - 0.12, z0 - 0.08], [0.95, cy - 0.12, z0 - 0.08], 0.03, 0.14, DARK, TRIM);
  end;
  // wings, tail plane, fin
  var wing := TVec(s.wing);
  var wz := wing[0]; var cr := wing[1]; var ct := wing[2]; var sweep := wing[3]; var dihedral := wing[4]; var wy := wing[5];
  var half: Float := Float(ty.span) * 0.5;
  var tk: Float;
  if t = 0 then tk := 0.16 else tk := 0.125;
  var grey: TVec := [0.7, 0.71, 0.72];
  var Y: TVec := [0.0, 1.0, 0.0];
  var X: TVec := [1.0, 0.0, 0.0];
  var fin := TVec(s.fin);
  var tTail := Truthy(s.tTail);
  var winglet: Float := s.winglet;
  for var sx in [-1.0, 1.0] do
  begin
    var root := sect([sx * r * 0.55, cy + wy, z0 + wz], cr, cr * tk);
    var tip := sect([sx * half, cy + wy + dihedral, z0 + wz + sweep], ct, ct * tk * 0.8);
    body.panel(root, tip, Y, grey, PAINT);
    if winglet > 0 then
    begin
      var wl0 := sect(tip.le, ct, ct * tk * 0.7);
      var wl1 := sect(add(tip.le, [sx * winglet * 0.25, winglet, ct * 0.55]), ct * 0.35, ct * 0.04);
      liv.panel(wl0, wl1, scale(X, sx), WHITE, PAINT);
    end;
    if Truthy(s.highWing) then
      body.beam([sx * r * 0.9, cy - r * 0.7, z0 + wz + cr * 0.45], [sx * half * 0.5, cy + wy - 0.05, z0 + wz + cr * 0.4], 0.05, 0.12, grey, PAINT);
    var stab := TVec(s.stab);
    var sh := stab[0]; var scr := stab[1]; var sct := stab[2]; var ssw := stab[3];
    var sy, sz: Float;
    if tTail then
    begin
      sy := cy + r * 0.3 + fin[0];
      sz := z1 - fin[1] * 0.2 + fin[3] * 0.9 - scr * 0.4;
    end else
    begin
      sy := cy + r * 0.35;
      sz := z1 - scr * 1.25;
    end;
    var rx: Float; var ry: Float;
    if tTail then begin rx := 0.05; ry := 0; end else begin rx := r * 0.3; ry := sh * 0.1; end;
    body.panel(sect([sx * rx, sy, sz], scr, scr * 0.1), sect([sx * sh, sy + ry, sz + ssw], sct, sct * 0.08), Y, grey, PAINT);
    if Truthy(s.under) then
    begin
      // nacelle slung ahead of and below the wing on its pylon
      var un := TVec(s.under);
      var ex := un[0]; var er := un[1]; var el := un[2];
      var f := (ex - r * 0.55) / (half - r * 0.55);
      var le: TVec := [sx * ex, cy + wy + dihedral * f, z0 + wz + sweep * f];
      var c: TVec := [sx * ex, le[1] - er * 1.15, le[2] - el * 0.45];
      nacelle(body, c, er, el);
      body.beam(add(le, [0, -0.05, cr * 0.1]), add(c, [0, er * 0.8, el * 0.5]), er * 0.18, er * 0.7, WHITE, PAINT);
    end;
    if Truthy(s.rear) then
    begin
      var re := TVec(s.rear);
      var er := re[0]; var el := re[1];
      var c: TVec := [sx * (r + er * 1.25), cy + r * 0.45, z1 - tailL * 0.95];
      nacelle(body, c, er, el);
      body.beam([sx * r * 0.8, c[1], c[2] + el * 0.5], add(c, [0, 0, el * 0.5]), er * 0.5, er * 0.3, WHITE, PAINT);
    end;
  end;
  var fh := fin[0]; var fcr := fin[1]; var fct := fin[2]; var fsw := fin[3];
  var fz := z1 - fcr * 1.12;
  liv.panel(sect([0, cy + r * 0.55, fz], fcr, fcr * 0.11), sect([0, cy + r * 0.55 + fh, fz + fsw], fct, fct * 0.09), X, WHITE, PAINT);
  // undercarriage
  var g := TVec(s.gear);
  var gn := g[0]; var gt := g[1];
  gr := g[2];
  var belly := cy - r;
  twin := t >= 2;
  leg(gear, 0, -gn, [0, belly + 0.1, -gn], false);
  for var sx in [-1.0, 1.0] do
  begin
    var top: TVec;
    if Truthy(s.highWing) then top := [sx * r * 0.7, belly + 0.2, 0] else top := [sx * gt, cy + wy, 0];
    leg(gear, sx * gt, 0, top, t = 4);
  end;
  result := [body.done(), liv.done(), gear.done()];
end;

function papi: Variant;
begin
  var m := TMB.Create;
  for var x in [-0.25, 0.25] do m.tube([x, 0, 0], [x, 0.45, 0], 0.03, 6, METAL, TRIM);
  m.cuboid([-0.4, 0.45, -0.45], [0.4, 0.75, 0.45], [0.75, 0.3, 0.05], TRIM);
  m.cuboid([-0.34, 0.5, -0.47], [0.34, 0.7, -0.45], DARK, GLASS);
  result := m.done();
end;

// the pole of a windsock (6 m), and the sock: a cone along -Z, striped orange and white
function sock: Variant;
begin
  var p := TMB.Create;
  p.tube([0.0, 0.0, 0.0], [0.0, 6.0, 0.0], 0.06, 8, [0.8, 0.8, 0.8], TRIM);
  p.tube([0.0, 5.55, 0.0], [0.0, 6.45, 0.0], 0.02, 6, METAL, TRIM);
  var s := TMB.Create;
  var n := 6;
  for var k := 0 to n - 1 do
  begin
    var f0 := k / n; var f1 := (k + 1) / n;
    var col: TVec;
    if k mod 2 = 0 then col := [0.95, 0.32, 0.04] else col := [0.9, 0.9, 0.88];
    s.loft([V5(-3.6 * f0, 0, 0, 0.45 - 0.22 * f0, 0.45 - 0.22 * f0), V5(-3.6 * f1, 0, 0, 0.45 - 0.22 * f1, 0.45 - 0.22 * f1)], 10, col, TRIM, false);
  end;
  result := [p.done(), s.done()];
end;

// a jet bridge: the tunnel (1 m long along -Z, stretched as needed) and the head that meets the door
function bridge: Variant;
begin
  var wall: TVec := [0.72, 0.74, 0.76];
  var t := TMB.Create;
  t.cuboid([-1.5, -0.25, -1.0], [1.5, 2.55, 0.0], wall, TRIM);
  for var x in [-1.52, 1.5] do t.cuboid([x, 0.9, -0.96], [x + 0.02, 1.9, -0.04], DARK, GLASS);
  var h := TMB.Create;
  h.tube([0.0, -0.3, 0.0], [0.0, 2.7, 0.0], 2.2, 12, wall, TRIM);
  h.cuboid([-2.3, -0.25, -2.6], [1.6, 2.5, -1.4], wall, TRIM);
  h.cuboid([-2.32, 0.9, -2.5], [-2.3, 1.9, -1.5], DARK, GLASS);
  h.cuboid([-0.35, -6.0, 0.6], [0.35, -0.3, 1.3], [0.5, 0.52, 0.55], TRIM);
  h.cuboid([-1.6, -6.0, 0.55], [1.6, -5.2, 1.35], [0.85, 0.65, 0.05], TRIM);
  result := [t.done(), h.done()];
end;

// a floodlight mast, 22 m
function mast: Variant;
begin
  var m := TMB.Create;
  m.tube([0.0, 0.0, 0.0], [0.0, 22.0, 0.0], 0.22, 8, [0.6, 0.62, 0.64], TRIM);
  m.cuboid([-1.6, 21.6, -0.25], [1.6, 22.5, 0.25], [0.3, 0.3, 0.32], TRIM);
  result := m.done();
end;

function vehicles: Variant;

  procedure tyre(m: TMB; x, z, r: Float);
  begin
    m.wheel([x, r, z], r, 0.22);
  end;

  procedure tyres(m: TMB; const xz: array of TVec; r: Float);
  begin
    for var p in xz do tyre(m, p[0], p[1], r);
  end;

begin
  var yellow: TVec := [0.85, 0.62, 0.04];
  var tug := TMB.Create;
  tug.cuboid([-0.65, 0.25, -1.3], [0.65, 0.85, 1.2], WHITE, PAINT);
  tug.cuboid([-0.6, 0.85, 0.1], [0.6, 1.0, 1.1], DARK, TRIM);
  for var x in [-0.6, 0.55] do tug.cuboid([x, 0.85, -0.5], [x + 0.05, 1.75, -0.45], DARK, TRIM);
  tug.cuboid([-0.65, 1.75, -0.55], [0.65, 1.8, 0.9], WHITE, PAINT);
  tyres(tug, [V2(-0.62, -0.85), V2(0.62, -0.85), V2(-0.62, 0.8), V2(0.62, 0.8)], 0.28);
  var cart := TMB.Create;
  cart.cuboid([-0.75, 0.35, -1.4], [0.75, 0.45, 1.4], METAL, TRIM);
  cart.cuboid([-0.7, 0.45, -1.3], [0.7, 1.35, 1.3], [0.12, 0.2, 0.42], TRIM);
  cart.cuboid([-0.72, 1.35, -1.32], [0.72, 1.42, 1.32], [0.6, 0.6, 0.6], TRIM);
  cart.beam([0.0, 0.4, -1.4], [0.0, 0.4, -2.0], 0.06, 0.06, METAL, TRIM);
  tyres(cart, [V2(-0.7, -1.0), V2(0.7, -1.0), V2(-0.7, 1.0), V2(0.7, 1.0)], 0.2);
  var fuel := TMB.Create;
  fuel.cuboid([-1.2, 0.5, -4.6], [1.2, 2.6, -2.9], WHITE, PAINT);
  fuel.cuboid([-1.1, 1.6, -4.63], [1.1, 2.4, -4.6], DARK, GLASS);
  fuel.cuboid([-1.15, 0.5, -2.9], [1.15, 0.9, 4.4], [0.2, 0.2, 0.22], TRIM);
  fuel.loft([V5(-2.7, 0, 2, 0.9, 0.9), V5(-2.5, 0, 2, 1.2, 1.1), V5(4.1, 0, 2, 1.2, 1.1), V5(4.3, 0, 2, 0.9, 0.9)], 14, [0.82, 0.82, 0.8], TRIM, true);
  tyres(fuel, [V2(-1.1, -3.7), V2(1.1, -3.7), V2(-1.1, 2.4), V2(1.1, 2.4), V2(-1.1, 3.6), V2(1.1, 3.6)], 0.5);
  var loader := TMB.Create;
  loader.cuboid([-0.9, 0.3, -1.6], [0.9, 0.9, 2.4], WHITE, PAINT);
  loader.beam([0.25, 0.95, 3.0], [0.25, 3.0, -4.2], 0.9, 0.22, [0.1, 0.1, 0.1], TRIM);
  loader.cuboid([-0.85, 0.9, 1.0], [-0.2, 1.7, 1.9], DARK, TRIM);
  tyres(loader, [V2(-0.85, -1.0), V2(0.85, -1.0), V2(-0.85, 1.8), V2(0.85, 1.8)], 0.32);
  var push := TMB.Create;
  push.cuboid([-1.5, 0.35, -3.4], [1.5, 1.2, 3.4], yellow, TRIM);
  push.cuboid([-1.2, 1.2, 1.2], [1.2, 2.1, 3.0], yellow, TRIM);
  push.cuboid([-1.22, 1.45, 1.3], [1.22, 2.0, 2.9], DARK, GLASS);
  push.beam([0.0, 0.45, -3.4], [0.0, 0.45, -6.4], 0.1, 0.1, METAL, TRIM);
  tyres(push, [V2(-1.45, -2.2), V2(1.45, -2.2), V2(-1.45, 2.2), V2(1.45, 2.2)], 0.6);
  var stairs := TMB.Create;
  stairs.cuboid([-1.0, 0.4, -1.0], [1.0, 1.1, 3.2], WHITE, PAINT);
  stairs.beam([0.0, 1.1, 3.0], [0.0, 3.5, -2.6], 1.5, 0.35, [0.75, 0.75, 0.75], TRIM);
  stairs.cuboid([-0.8, 3.4, -3.6], [0.8, 3.55, -2.4], [0.75, 0.75, 0.75], TRIM);
  tyres(stairs, [V2(-0.95, -0.4), V2(0.95, -0.4), V2(-0.95, 2.6), V2(0.95, 2.6)], 0.38);
  var cone := TMB.Create;
  cone.loft([V5(0.0, 0, 0, 0.16, 0.16), V5(0.5, 0, 0, 0.03, 0.03)], 8, [0.95, 0.3, 0.03], TRIM, true);
  // (lofted along z: stand it up)
  var i := 0;
  while i < cone.pos.Length do
  begin
    var tmp := cone.pos[i + 1]; cone.pos[i + 1] := cone.pos[i + 2]; cone.pos[i + 2] := tmp;
    tmp := cone.nrm[i + 1]; cone.nrm[i + 1] := cone.nrm[i + 2]; cone.nrm[i + 2] := tmp;
    i := i + 3;
  end;
  i := 0;
  while i < cone.idx.Length do
  begin
    var tmp := cone.idx[i + 1]; cone.idx[i + 1] := cone.idx[i + 2]; cone.idx[i + 2] := tmp;
    i := i + 3;
  end;
  var sign := TMB.Create;
  sign.cuboid([-0.9, 0.25, -0.12], [0.9, 0.95, 0.12], WHITE, PAINT);
  for var x in [-0.7, 0.7] do sign.cuboid([x - 0.04, 0.0, -0.04], [x + 0.04, 0.25, 0.04], METAL, TRIM);
  result := [tug.done(), cart.done(), fuel.done(), loader.done(), push.done(), stairs.done(), cone.done(), sign.done()];
end;

function SPECS: Variant;
begin
  asm
    @result = [
      { t: 0, wing: [1.75, 1.6, 1.15, 0, 0.12, 0.72], stab: [1.7, 1.1, 0.7, 0.25], fin: [1.25, 1.3, 0.6, 0.8], tTail: false, under: null, rear: null, winglet: 0, gear: [1.45, 1.25, 0.2], highWing: true },
      { t: 1, wing: [5.9, 2.7, 0.9, 2.4, 0.5, -0.55], stab: [3.0, 1.6, 0.7, 1.3], fin: [2.4, 2.6, 1.3, 2.2], tTail: true, under: null, rear: [0.48, 2.4], winglet: 0.9, gear: [5.4, 1.4, 0.26], highWing: false },
      { t: 2, wing: [12.6, 4.6, 1.3, 6.2, 0.9, -0.95], stab: [4.3, 2.6, 1.0, 2.4], fin: [4.0, 4.6, 2.3, 4.2], tTail: true, under: null, rear: [0.7, 3.6], winglet: 1.3, gear: [12.6, 2.1, 0.38], highWing: false },
      { t: 3, wing: [12.6, 6.1, 1.5, 8.6, 1.9, -1.35], stab: [6.2, 3.6, 1.3, 3.6], fin: [6.3, 5.6, 1.9, 6.0], tTail: false, under: [5.75, 1.05, 4.2], rear: null, winglet: 2.2, gear: [12.6, 3.8, 0.58], highWing: false },
      { t: 4, wing: [21.0, 11.5, 2.4, 17.0, 3.6, -2.1], stab: [10.8, 6.2, 2.0, 6.5], fin: [9.6, 9.2, 3.0, 9.6], tTail: false, under: [9.6, 1.75, 7.2], rear: null, winglet: 0, gear: [25.0, 5.5, 0.7], highWing: false },
    ];
  end;
end;

function buildModels: Variant;
begin
  var out: array of Variant;
  var sp := SPECS;
  for var i := 0 to ArrLen(sp) - 1 do
  begin
    var a := aircraft(sp[i]);
    for var j := 0 to ArrLen(a) - 1 do out.Add(a[j]);
  end;
  out.Add(papi);
  var so := sock;
  out.Add(so[0]); out.Add(so[1]);
  var br := bridge;
  out.Add(br[0]); out.Add(br[1]);
  out.Add(mast);
  var ve := vehicles;
  for var j := 0 to ArrLen(ve) - 1 do out.Add(ve[j]);
  if out.Length <> COUNT then raise Exception.Create('airport model count');
  result := out;
end;

function packModels: Variant;
begin
  result := packModels(buildModels);
end;

function packModels(models: Variant): Variant;
begin
  var nv := 0; var ni := 0;
  for var k := 0 to ArrLen(models) - 1 do
  begin
    nv := nv + ArrLen(models[k].pos) div 3;
    ni := ni + ArrLen(models[k].idx);
  end;
  var verts := F32(nv * 10);
  var idx := U32(ni);
  var draws := NewArr;
  var vo := 0; var io := 0;
  for var k := 0 to ArrLen(models) - 1 do
  begin
    var m := models[k];
    var pos := m.pos; var nrm := m.nrm; var col := m.col;
    var n := ArrLen(pos) div 3;
    for var i := 0 to n - 1 do
    begin
      var o := (vo + i) * 10;
      verts[o] := pos[i * 3];
      verts[o + 1] := pos[i * 3 + 1];
      verts[o + 2] := pos[i * 3 + 2];
      verts[o + 3] := nrm[i * 3];
      verts[o + 4] := nrm[i * 3 + 1];
      verts[o + 5] := nrm[i * 3 + 2];
      verts[o + 6] := col[i * 4];
      verts[o + 7] := col[i * 4 + 1];
      verts[o + 8] := col[i * 4 + 2];
      verts[o + 9] := col[i * 4 + 3];
    end;
    idx.set(m.idx, io);
    var d := NewObj;
    d.first := io;
    d.count := ArrLen(m.idx);
    d.base := vo;
    draws.push(d);
    vo := vo + n;
    io := io + ArrLen(m.idx);
  end;
  result := NewObj;
  result.verts := verts;
  result.idx := idx;
  result.draws := draws;
end;

end.
