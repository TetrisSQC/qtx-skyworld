unit sw.aircraft.dr400_model;

// 1:1 port of NativeJS/src/aircraft/dr400_model.js
// Port of the Robin DR 400/180 Régent's model: src/aircraft/dr400/mod.rs
// (`build()` and its helpers: a lofted superellipse fuselage open under a
// forward-sliding bubble canopy, the Jodel cranked wing, an all-moving
// tailplane with its anti-servo tab, fixed tricycle gear in wheel fairings, a
// two-blade fixed-pitch propeller) and src/aircraft/dr400/cabin.rs (lining,
// panel, console, seats, extras, the moving controls with their mouse
// targets, the canopy, `sees_inside`). Numbers are copied verbatim.
//
// As in Rust the model is laid out in a design frame `DZ` ahead of the body
// frame and shifted by +DZ at the end. The exported geometry (NOSE_AXLE,
// MAIN_AXLE, PROP_HUB, EYE, PANEL_Z, wingSect, sec, ...) is in the DESIGN
// frame; add DZ to z for the body frame. `seesDr400` and `inletDr400` take
// body-frame points.
//
// The two round cooling inlets in the nose bowl are cut out of the COWL skin
// in the fragment shader (`inletDr400(p) < 0`, plane.wgsl inlet_dr400).
// Port notes: float constants are functions (see CLAUDE.md); JS `seesInside`
// is `seesDr400`.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.aircraft.c172_model;

type
  TDr400Opts = record
    noAo: Boolean;       // JS opts.ao === false
    aoFull: Boolean;     // JS opts.aoQuality === 'full'
    noCabin: Boolean;    // JS opts.cabin === false
  end;

  // Fuselage section (design frame).
  TDrSec = record
    w, top, mid, bot, nt, nb: Float;
  end;

// The design frame's z + DZ is the body frame's (the CG about 26% of the root chord).
function DZ: Float;
// The tyres touch the ground here (body y), the gear at rest.
function GROUND_Y: Float;
function SPAN: Float;
function KINK: Float;
function FLAP: TVec;
function AILERON: TVec;
function TANK: TVec;
function NOSE_R: Float;
function MAIN_R: Float;
function NOSE_AXLE: TVec;
function MAIN_AXLE: TVec;
function PROP_HUB: TVec;
function EYE: TVec;
function PANEL_Z: Float;
function FLOOR_Y: Float;

function buildDr400: TModel; overload;
function buildDr400(const opts: TDr400Opts): TModel; overload;
// The two round cooling inlets in the nose bowl (body frame): negative inside.
function inletDr400(const L: TVec): Float;
// Right wing section at span station xs (design frame).
function wingSect(xs: Float): TSect;
// Fuselage section at station z (design frame).
function sec(z: Float): TDrSec;
// Whether a look from `eye` along `d` (body frame) ends inside the cockpit.
function seesDr400(const eye, d: TVec): Boolean;

implementation

function FRAC_PI_2_: Float; begin result := PI / 2; end;
function Q_ID: TQuat; begin result := [0.0, 0.0, 0.0, 1.0]; end;
function XV: TVec; begin result := [1.0, 0.0, 0.0]; end;
function YV: TVec; begin result := [0.0, 1.0, 0.0]; end;
function ZV: TVec; begin result := [0.0, 0.0, 1.0]; end;
function NEG_Y: TVec; begin result := [0.0, -1.0, 0.0]; end;
function NEG_Z: TVec; begin result := [0.0, 0.0, -1.0]; end;
function ZERO3: TVec; begin result := [0.0, 0.0, 0.0]; end;

function sum3(const a, b, c: TVec): TVec; begin result := add(add(a, b), c); end;
// f32::signum (0 -> +1)
function sgn(v: Float): Float; begin if v >= 0 then result := 1 else result := -1; end;

function hot(const at: TVec; r: Float; click, hold, wheel: Variant): Variant;
begin
  result := NewObj;
  result.at := at;
  result.r := r;
  result.click := Coalesce(click, JNull);
  result.hold := Coalesce(hold, JNull);
  result.wheel := Coalesce(wheel, JNull);
end;

function wheelOf(const a, b: String): Variant;
begin
  result := Arr([a, b]);
end;

function DZ: Float; begin result := 0.55; end;
function GROUND_Y: Float; begin result := -1.2; end;

procedure fuselage(b: TBuilder); forward;
procedure wings(b: TBuilder); forward;
procedure tail(b: TBuilder); forward;
procedure engine(b: TBuilder); forward;
procedure gear(b: TBuilder); forward;
procedure cabinBuild(b: TBuilder); forward;

function buildDr400: TModel;
begin
  var o: TDr400Opts;
  result := buildDr400(o);
end;

function buildDr400(const opts: TDr400Opts): TModel;
begin
  var b := TBuilder.Create;
  fuselage(b);
  wings(b);
  tail(b);
  engine(b);
  gear(b);
  if not opts.noCabin then cabinBuild(b);
  // Built about the wing's leading edge; the body frame's origin is the CG.
  var t := m4Translation([0, 0, DZ]);
  for var p in b.pieces do
  begin
    p.mesh.transform(0, t);
    p.pivot := [p.pivot[0], p.pivot[1], p.pivot[2] + DZ];
  end;
  if not opts.noAo then
  begin
    var cfg: TAoCfg;
    if opts.aoFull then cfg.vox := 0.025 else cfg.vox := 0.04;
    cfg.reach := 2.4;
    if opts.aoFull then cfg.rays := 28 else cfg.rays := 12;
    cfg.open := function (const q: TVec; pattern: Float): Boolean
      begin
        result := (pattern = pat.COWL) and (inletDr400(q) < 0);
      end;
    bakeAo(b.pieces, cfg);
  end;
  result := TModel.finish(b.pieces);
end;

function inletDr400(const L: TVec): Float;
begin
  if L[2] > -1.62 then exit(1);
  result := Hypot2(Abs(L[0]) - 0.225, L[1] + 0.19) - 0.06;
end;

// ---------------------------------------------------------------- fuselage

var
  FFuse: TVecArray;

// Fuselage cross-section keys: station z, half width, top, waist height,
// bottom, squareness of the upper and the lower half. Under the canopy the
// top is the sill the glass sits on; the skin there is open.
function FUSE: TVecArray;
begin
  if FFuse.Length = 0 then
    FFuse := [
      V7(-2.4, 0.2, 0.08, -0.05, -0.2, 2.0, 2.0),
      V7(-2.36, 0.3, 0.13, -0.06, -0.31, 2.3, 2.3),
      V7(-2.28, 0.38, 0.18, -0.08, -0.42, 2.6, 2.6),
      V7(-2.1, 0.45, 0.22, -0.1, -0.52, 2.9, 3.0),
      V7(-1.8, 0.5, 0.26, -0.12, -0.58, 3.2, 3.4),
      V7(-1.5, 0.53, 0.28, -0.14, -0.63, 3.6, 3.8),
      V7(-1.25, 0.55, 0.2, -0.18, -0.7, 5.0, 4.0),
      V7(-0.8, 0.56, 0.1, -0.2, -0.74, 7.0, 4.0),
      V7(0.6, 0.56, 0.1, -0.2, -0.74, 7.0, 4.0),
      V7(1.0, 0.54, 0.24, -0.19, -0.71, 4.0, 3.8),
      V7(1.5, 0.45, 0.24, -0.15, -0.58, 3.0, 3.3),
      V7(2.2, 0.33, 0.18, -0.09, -0.42, 2.6, 2.8),
      V7(2.9, 0.22, 0.12, -0.04, -0.27, 2.4, 2.5),
      V7(3.6, 0.13, 0.08, -0.01, -0.14, 2.2, 2.2),
      V7(4.1, 0.06, 0.055, 0.01, -0.06, 2.0, 2.0),
      V7(4.3, 0.03, 0.045, 0.01, -0.03, 2.0, 2.0),
      V7(4.35, 0.015, 0.04, 0.01, -0.01, 2.0, 2.0)
    ];
  result := FFuse;
end;

function NOSE_Z: Float; begin result := -2.4; end;
function TAIL_Z: Float; begin result := 4.35; end;
function FIREWALL_Z: Float; begin result := -1.5; end;
// The opening under the canopy: windscreen base, rear of the canopy.
function CANOPY: TVec; begin result := [-1.3, 1.05]; end;

// Monotone cubic through the keys (no overshoot between stations).
function pchip(col: Integer; z: Float): Float;
var
  k: TVecArray;
  n: Integer;

  function h(i: Integer): Float;
  begin
    result := k[i + 1][0] - k[i][0];
  end;

  function d(i: Integer): Float;
  begin
    result := (k[i + 1][col] - k[i][col]) / h(i);
  end;

  function slope(i: Integer): Float;
  begin
    if i = 0 then exit(d(0));
    if i = n - 1 then exit(d(n - 2));
    var a := d(i - 1); var b := d(i);
    if a * b <= 0 then exit(0);
    var w1 := 2 * h(i) + h(i - 1); var w2 := h(i) + 2 * h(i - 1);
    result := (w1 + w2) / (w1 / a + w2 / b);
  end;

begin
  k := FUSE;
  n := k.Length;
  if z <= k[0][0] then exit(k[0][col]);
  if z >= k[n - 1][0] then exit(k[n - 1][col]);
  var i := 0;
  while (i < n - 1) and not (z < k[i + 1][0]) do Inc(i);
  if i >= n - 1 then i := n - 2;
  var t := (z - k[i][0]) / h(i);
  var y0 := k[i][col]; var y1 := k[i + 1][col]; var m0 := slope(i) * h(i); var m1 := slope(i + 1) * h(i);
  var t2 := t * t; var t3 := t2 * t;
  result := (2 * t3 - 3 * t2 + 1) * y0 + (t3 - 2 * t2 + t) * m0 + (-2 * t3 + 3 * t2) * y1 + (t3 - t2) * m1;
end;

function sec(z: Float): TDrSec;
begin
  result.w := pchip(1, z); result.top := pchip(2, z); result.mid := pchip(3, z);
  result.bot := pchip(4, z); result.nt := pchip(5, z); result.nb := pchip(6, z);
end;

// Point [x, y] on a section at angle th (0 = top, pi/2 = right side, pi = bottom).
function secPt(const s: TDrSec; th: Float): TVec;

  function e(v, n: Float): Float;
  begin
    result := MathSign(v) * Pow(Abs(v), 2 / n);
  end;

begin
  var sn := Sin(th); var cs := Cos(th);
  var n, h: Float;
  if cs > 0 then begin n := s.nt; h := s.top - s.mid; end
  else begin n := s.nb; h := s.mid - s.bot; end;
  result := [s.w * e(sn, n), s.mid + h * e(cs, n)];
end;

function fusePt(z, th: Float): TVec;
begin
  var p := secPt(sec(z), th);
  result := [p[0], p[1], z];
end;

// Outward normal of the fuselage skin at (z, th).
function fuseN(z, th: Float): TVec;
begin
  var e := 1e-3;
  var du := sub(fusePt(z + e, th), fusePt(z - e, th));
  var dv := sub(fusePt(z, th + e), fusePt(z, th - e));
  result := normalize(cross(du, dv));
end;

// Angle on the section at z whose point is at height y on the right side.
function fuseTh(z, y: Float): Float;
begin
  var s := sec(z);
  var a: Float := 0; var b: Float := PI;
  for var i := 0 to 29 do
  begin
    var m := (a + b) * 0.5;
    if secPt(s, m)[1] > y then a := m else b := m;
  end;
  result := (a + b) * 0.5;
end;

// Point on the skin at station z, height y, on side sx (+1 right), lifted by `off`: [p, n].
function onSide(z, y, sx, off: Float): TVecArray;
begin
  var th := fuseTh(z, y);
  var p := fusePt(z, th); var n := fuseN(z, th);
  p[0] := p[0] * sx;
  n[0] := n[0] * sx;
  result := [add(p, scale(n, off)), n];
end;

// How far round from the top the skin starts at station z (stops at the sill under the canopy).
function skinTh0(z: Float): Float;
begin
  var cn := CANOPY;
  var open := smoothstep(cn[0] - 0.02, cn[0] + 0.03, z) * (1 - smoothstep(cn[1] - 0.03, cn[1] + 0.02, z));
  result := 0.62 * open;
end;

// Landing gear geometry (design frame, right side for the mains).
function NOSE_R: Float; begin result := 0.165; end;
function MAIN_R: Float; begin result := 0.19; end;
function NOSE_AXLE: TVec; begin result := [0, GROUND_Y + NOSE_R, -1.98]; end;
function MAIN_AXLE: TVec; begin result := [1.3, GROUND_Y + MAIN_R, -0.4]; end;
// where the main legs come out of the wing's lower skin
function MAIN_ROOT: TVec; begin result := [1.1, -0.76, -0.55]; end;
function PROP_HUB: TVec; begin result := [0.0, -0.05, -2.46]; end;
// the pilot's eye (left front seat), design frame
function EYE: TVec; begin result := [-0.27, 0.3, -0.36]; end;

// How far outside the fuselage skin (x, y) is at station z: < 0 inside.
function secF(z, x, y: Float): Float;
begin
  var s := sec(z);
  var h, n: Float;
  if y > s.mid then begin h := s.top - s.mid; n := s.nt; end
  else begin h := s.mid - s.bot; n := s.nb; end;
  result := Pow(Abs(x) / s.w, n) + Pow(Abs(y - s.mid) / h, n) - 1;
end;

// Where a line along z through (x, y) first meets the skin, coming from the nose.
function skinZ(x, y, z0, z1: Float): Float;
begin
  var a := z0; var b := z1;
  if secF(a, x, y) < 0 then exit(a);
  for var i := 0 to 31 do
  begin
    var m := (a + b) * 0.5;
    if secF(m, x, y) > 0 then a := m else b := m;
  end;
  result := (a + b) * 0.5;
end;

// The two round cooling-air inlets either side of the spinner (the right one: x, y, radius).
function INLET: TVec; begin result := [0.225, -0.19, 0.062]; end;

procedure intakes(m: TMesh);
var
  c: TVec;
  r: Float;

  function ring(a, rr: Float): TVec;
  begin
    result := [c[0] + Cos(a) * rr, c[1] + Sin(a) * rr];
  end;

begin
  var duct := mt(mat.SATIN, 0.035, 0.034, 0.033);
  var backZ := -2.17;
  for var sx in [-1.0, 1.0] do
  begin
    c := [sx * INLET[0], INLET[1]];
    r := INLET[2];
    // The duct: from the lip back to the cylinder baffles.
    m.patch(duct, 32, 6, sx < 0, function (u, v: Float): TSP
      begin
        var a := u * TAU;
        var q := ring(a, r + 0.002);
        var z0 := skinZ(q[0], q[1], NOSE_Z, -2.0) - 0.004;
        var z := z0 + (backZ - z0) * v;
        // (Narrowing a little into the plenum.)
        q := ring(a, r + 0.002 - 0.008 * v);
        result := SP([q[0], q[1], z], u * TAU * r, z, 0);
      end);
    // The lip rolled round the opening, following the curve of the nose bowl.
    var lip: TVecArray := [];
    for var k := 0 to 48 do
    begin
      var a := (k / 48) * TAU;
      var q := ring(a, r + 0.004);
      lip.Add([q[0], q[1], skinZ(q[0], q[1], NOSE_Z, -2.0) - 0.002]);
    end;
    m.tube(WHITE, lip, lambda (t: Float): Float => 0.0055, 8, false);
    // The baffle at the back and the finned cylinder head seen through it.
    var bc: TVec := [c[0], c[1], backZ];
    m.disc(mt(mat.BLACK, 0.02, 0.02, 0.02), add(bc, [0, 0, 0.004]), NEG_Z, YV, r, 24);
    var fins := mt(mat.SATIN, 0.1, 0.1, 0.1);
    for var k := -4 to 4 do
    begin
      var y := k * 0.012;
      var hw := Sqrt(Max(Sqr(r - 0.008) - y * y, 0));
      if hw < 0.01 then continue;
      m.rbox(fins, add(bc, [0, y, -0.012]), [hw, 0.0016, 0.012], 0.001, Q_ID);
    end;
  end;
end;

// The cooling air leaves under the cowl just ahead of the firewall, below a flared lip.
procedure coolingExit(m: TMesh);
var
  z0, z1, th0: Float;

  function lip(z, th: Float): TVec;
  begin
    var k := Min(Max((z - z0) / (z1 - z0), 0), 1);
    var fade := smoothstep(th0, th0 + 0.15, th);
    result := add(fusePt(z, th), scale(fuseN(z, th), 0.003 + 0.032 * Pow(k, 1.6) * fade));
  end;

begin
  z0 := -1.7; z1 := -1.535;
  th0 := PI - 0.62;
  var half := TMesh.Create;
  half.patch(WHITE.pat(pat.COWL), 10, 12, false, function (u, v: Float): TSP
    begin
      var z := z0 + (z1 - z0) * u;
      var th := th0 + (PI - th0) * v;
      result := SP(lip(z, th), z, th, 0);
    end);
  // The dark gap under its trailing edge.
  half.patch(mt(mat.BLACK, 0.012, 0.012, 0.012), 1, 12, true, function (u, v: Float): TSP
    begin
      var th := th0 + (PI - th0) * v;
      var p := vlerp(fusePt(z1, th), lip(z1, th), u);
      result := SP(p, u, v, 0);
    end);
  m.append(half.mirrorX);
  m.append(half);
end;

// vertices of rows r0..r1 of `full` as a new mesh with pattern set, plus its mirror image
function rowsMesh(full: TMesh; nc, r0, r1, pattern: Integer): TMesh;
begin
  var m := TMesh.Create;
  var v0 := r0 * nc; var v1 := (r1 + 1) * nc;
  // (Copy compiles to slice(start, end))
  m.pos := full.pos.Copy(v0 * 3, v1 * 3);
  m.nrm := full.nrm.Copy(v0 * 3, v1 * 3);
  m.col := full.col.Copy(v0 * 4, v1 * 4);
  m.uv := full.uv.Copy(v0 * 2, v1 * 2);
  m.mat := full.mat.Copy(v0 * 4, v1 * 4);
  var i := 1;
  while i < m.mat.Length do
  begin
    m.mat[i] := pattern;
    i := i + 4;
  end;
  for var r := r0 to r1 - 1 do
    for var j := 0 to nc - 2 do
    begin
      var a := (r - r0) * nc + j;
      var c := a + nc;
      m.idx.Add(a); m.idx.Add(c); m.idx.Add(a + 1); m.idx.Add(a + 1); m.idx.Add(c); m.idx.Add(c + 1);
    end;
  var l := m.mirrorX;
  i := 1;
  while i < l.uv.Length do
  begin
    l.uv[i] := -l.uv[i];
    i := i + 2;
  end;
  m.append(l);
  result := m;
end;

procedure fuselage(b: TBuilder);
begin
  var zs: TFloatArray := [];
  var z := NOSE_Z;
  while z < TAIL_Z - 0.005 do
  begin
    zs.Add(z);
    if z < -2.25 then z := z + 0.012
    else if z > 4.1 then z := z + 0.02
    else z := z + 0.03;
  end;
  zs.Add(TAIL_Z);
  var splits: TFloatArray := [FIREWALL_Z, CANOPY[1] + 0.1];
  for var split in splits do
  begin
    var k := -1;
    for var q := 0 to zs.Length - 1 do
      if zs[q] > split then begin k := q; break; end;
    zs[k - 1] := split;
  end;
  var NT := 64; // round one side, from the top (or the sill) to the keel
  var rows: TSPRows := [];
  for var zz in zs do
  begin
    var s := sec(zz);
    var th0 := skinTh0(zz);
    var arc: Float := 0;
    var prev := secPt(s, th0);
    var row: TSPRow := [];
    for var k := 0 to NT do
    begin
      var th := th0 + ((PI - th0) * k) / NT;
      var p := secPt(s, th);
      arc := arc + Hypot2(p[0] - prev[0], p[1] - prev[1]);
      prev := p;
      row.Add(SP([p[0], p[1], zz], zz, arc, 0));
    end;
    rows.Add(row);
  end;
  var full := TMesh.Create;
  full.grid(WHITE, rows, false, false);
  var nc := NT + 1;
  var rf := -1; var rt := -1;
  var ztop := CANOPY[1] + 0.1;
  for var q := 0 to zs.Length - 1 do
  begin
    if (rf < 0) and (Abs(zs[q] - FIREWALL_Z) < 1e-6) then rf := q;
    if (rt < 0) and (Abs(zs[q] - ztop) < 1e-6) then rt := q;
  end;
  var cowl := rowsMesh(full, nc, 0, rf, pat.COWL);
  // The engine face behind the spinner (filling the open front of the cowl, just inside it).
  var s0 := sec(NOSE_Z + 0.02);
  var face: TVecArray := [];
  for var k := 0 to 47 do
  begin
    var p := secPt(s0, -(k / 48) * TAU);
    face.Add([p[0] * 0.97, s0.mid + (p[1] - s0.mid) * 0.97, NOSE_Z + 0.02]);
  end;
  cowl.fan(mt(mat.BLACK, 0.03, 0.03, 0.03), [0, s0.mid, NOSE_Z + 0.02], face, NEG_Z);
  intakes(cowl);
  coolingExit(cowl);
  // The rubber boot where the nose leg leaves the bottom of the cowl.
  begin
    var dir := normalize(sub([0, -0.8, NOSE_AXLE[2]], [0, -0.52, -1.8]));
    var s := sec(-1.82);
    var at := add([0, -0.52, -1.8], scale(dir, (-0.52 - s.bot) / -dir[1] - 0.025));
    cowl.lathe(mt(mat.RUBBER, 0.02, 0.02, 0.022), at, dir, [V2(0.075, 0), V2(0.07, 0.012), V2(0.058, 0.024), V2(0.052, 0.036), V2(0.045, 0.05), V2(0.042, 0.056), V2(0, 0.056)], 20, true);
  end;
  var cab := rowsMesh(full, nc, rf, rt, pat.FUSE);
  var tailcone := rowsMesh(full, nc, rt, zs.Length - 1, pat.FUSE);
  begin
    var s := sec(TAIL_Z);
    var ring: TVecArray := [];
    for var k := 0 to 47 do
    begin
      var p := secPt(s, (k / 48) * TAU);
      ring.Add([p[0], p[1], TAIL_Z]);
    end;
    tailcone.fan(WHITE.pat(pat.FUSE), [0, s.mid, TAIL_Z + 0.004], ring, ZV);
  end;

  // Cowling fasteners along the split line.
  for var sx in [-1.0, 1.0] do
  begin
    z := -2.25;
    while z < FIREWALL_Z - 0.05 do
    begin
      var pn := onSide(z, -0.12, sx, 0.0005);
      cowl.screw(SCREW_STEEL, pn[0], pn[1], 0.006, z * 13 + sx);
      z := z + 0.11;
    end;
  end;
  // The wing-root fairings, where the centre section meets the fuselage sides.
  for var sx in [-1.0, 1.0] do
  begin
    var f := TMesh.Create;
    f.patch(WHITE.pat(pat.FUSE), 18, 4, sx > 0, function (a, c: Float): TSP
      begin
        var zz := -1.02 + 1.78 * a;
        var pn := onSide(zz, -0.62 + 0 * c, 1, 0);
        var bulge := 0.05 * Sin(a * PI) * (1 - c);
        var q := add(add(pn[0], scale(pn[1], bulge)), [0, -0.08 * c, 0]);
        result := SP([q[0] * sx, q[1], q[2]], zz, c, 0);
      end);
    cab.append(f);
  end;
  // The boarding step behind each wing root's trailing edge.
  for var sx in [-1.0, 1.0] do
  begin
    var pn := onSide(0.86, -0.52, sx, 0);
    var p := pn[0]; var n := pn[1];
    var foot: TVec := [sx * 0.66, -0.78, 0.9];
    cab.lathe(PAINT_WHITE, p, n, [V2(0.032, -0.004), V2(0.032, 0.004), V2(0.024, 0.008), V2(0, 0.008)], 14, false);
    cab.tube(PAINT_WHITE, [p, add(add(p, scale(n, 0.05)), [0, -0.04, 0]), foot], lambda (t: Float): Float => 0.011, 10, true);
    cab.rbox(mt(mat.BLACK, 0.03, 0.03, 0.03).pat(pat.NONSLIP), add(foot, [sx * 0.02, 0.008, 0]), [0.055, 0.007, 0.045], 0.004, Q_ID);
  end;
  // The tow release under the tail cone (it tows gliders).
  begin
    var s := sec(4.0);
    var p: TVec := [0, s.bot - 0.004, 4.0];
    tailcone.rbox(mt(mat.SATIN, 0.05, 0.05, 0.055), add(p, [0, -0.016, 0]), [0.018, 0.016, 0.045], 0.005, Q_ID);
    var ring: TVecArray := [];
    for var k := 0 to 16 do
    begin
      var a := (k / 16) * TAU;
      ring.Add(add(p, [0, -0.045 - 0.016 * Cos(a), 0.05 + 0.016 * Sin(a)]));
    end;
    tailcone.tube(STEEL, ring, lambda (t: Float): Float => 0.004, 6, false);
  end;
  // Tie-down ring under the tail, the beacon on the spine behind the canopy.
  begin
    var s := sec(3.9);
    var p: TVec := [0, s.bot - 0.005, 3.9];
    var ring: TVecArray := [];
    for var k := 0 to 16 do
    begin
      var a := (k / 16) * TAU;
      ring.Add(add(p, [0, -0.03 - 0.03 * Cos(a), 0.03 * Sin(a)]));
    end;
    tailcone.tube(STEEL, ring, lambda (t: Float): Float => 0.005, 6, false);
  end;
  begin
    var s := sec(1.6);
    var top: TVec := [0, s.top, 1.6];
    tailcone.lathe(BLACK, top, YV, [V2(0.022, 0), V2(0.022, 0.01), V2(0, 0.01)], 16, false);
    tailcone.lathe(mt(mat.LAMP, 0.9, 0.06, 0.03).x(lamp.BEACON), add(top, [0, 0.01, 0]), YV, [V2(0.018, 0), V2(0.018, 0.012), V2(0.013, 0.026), V2(0, 0.03)], 16, true);
  end;
  // A com whip on the spine and the transponder blade under the belly.
  begin
    var s := sec(2.3);
    var p: TVec := [0, s.top, 2.3];
    tailcone.tube(BLACK, [p, add(p, [0, 0.45, 0.25])], lambda (t: Float): Float => 0.005 - t * 0.003, 6, true);
  end;
  begin
    var s := sec(0.3);
    var p: TVec := [0, s.bot, 0.3];
    var blade: TVecArray := [V2(-0.03, 0), V2(0.035, 0), V2(0.02, -0.085), V2(0, -0.09)];
    var none: TVecArrays := [];
    cab.slab(BLACK, blade, none, add(p, [0.003, 0, 0]), ZV, YV, 0.006);
  end;

  b.fixed('cowling', G_ENGINE, cowl);
  b.fixed('cabin skin', G_FUSE, cab);
  var t := b.fixed('tail cone', G_TAIL, tailcone);
  b.role(t, Role.TailCone);
end;

// ---------------------------------------------------------------- wings

// Half span (measured along the panels), and where the flat centre section ends.
function SPAN: Float; begin result := 4.44; end;
function KINK: Float; begin result := 1.95; end;
// 14 degrees of dihedral on the outer panels.
function DIH: Float; begin result := 0.2493; end;
function FLAP: TVec; begin result := [0.6, 1.9]; end;
function AILERON: TVec; begin result := [2.1, 4.05]; end;
// The span the wing tank in each wing fills (the main tank is in the fuselage).
function TANK: TVec; begin result := [0.6, 1.6]; end;
function ROOT_LE: Float; begin result := -1.0; end;
function ROOT_C: Float; begin result := 1.71; end;
function ROOT_Y: Float; begin result := -0.66; end;

function wingSect(xs: Float): TSect;
begin
  var out := Max(xs - KINK, 0);
  var t := out / (SPAN - KINK);
  var le := ROOT_LE + 0.06 * t;
  var c := ROOT_C - 0.56 * t;
  var tf := 1 - 0.15 * t;
  if xs > SPAN - 0.18 then
  begin
    var u := Min((xs - (SPAN - 0.18)) / 0.18, 1);
    var k := 1 - Sqrt(Max(1 - u * u, 0));
    le := le + c * 0.35 * k;
    c := c - c * 0.45 * k;
    tf := tf * Sqrt(Max(1 - u * u, 0));
  end;
  var y := ROOT_Y + out * Sin(DIH);
  var x := Min(KINK, xs) + out * Cos(DIH);
  var incl := ((3 - 2 * t) * PI) / 180;
  var d: Float := 0;
  if xs > KINK then d := DIH;
  var up := normalize([-Sin(d), Cos(d) * Cos(incl), Sin(incl)]);
  result := sect([x, y, le], c, [0, -Sin(incl), Cos(incl)], up, tf);
end;

function wingFoil: TFoil;
begin
  result := TFoil.Create(wingSect, 0.15, 0.02);
end;

// Point and outward normal on a foil: [p, n].
function foilFrame(f: TFoil; s, xc, side: Float): TVecArray;
begin
  var p := f.pt(s, xc, side, -1);
  var ds := sub(f.pt(s + 0.002, xc, side, -1), f.pt(s - 0.002, xc, side, -1));
  var dx := sub(f.pt(s, xc + 0.002, side, -1), f.pt(s, Max(xc - 0.002, 0), side, -1));
  var n := normalize(scale(cross(ds, dx), side));
  result := [p, n];
end;

function one_(s: Float): Float; begin result := 1; end;
function zero_(s: Float): Float; begin result := 0; end;

procedure wings(b: TBuilder);
var
  f: TFoil;

  // Hinge brackets under the flaps and ailerons.
  procedure bracket(w: TMesh; s, xc: Float);
  begin
    var pn := foilFrame(f, s, xc, -1);
    var p := pn[0]; var n := pn[1];
    var rot := qArc(YV, n);
    w.rbox(PAINT_WHITE, add(p, scale(n, 0.012)), [0.0035, 0.016, 0.03], 0.002, rot);
    w.bolt(STEEL, add(add(p, scale(n, 0.02)), scale(qRotate(rot, XV), 0.0035)), qRotate(rot, XV), 0.003);
  end;

begin
  f := wingFoil;
  var skin := WHITE.pat(pat.WING);
  var ctrl := WHITE.pat(pat.CTRL);
  var w := TMesh.Create;
  var fl := FLAP; var ai := AILERON;
  // Hinge lines: flaps at 75% of the chord, ailerons at 76%.
  var fh := lambda (s: Float): Float => 0.75;
  var ah := lambda (s: Float): Float => 0.76;
  f.skin(w, skin, 0, fl[0], 6, zero_, one_, 28, false);
  f.skin(w, skin, fl[0], fl[1], 16, zero_, fh, 28, false);
  f.skin(w, skin, fl[1], ai[0], 8, zero_, one_, 28, false);
  f.skin(w, skin, ai[0], ai[1], 22, zero_, ah, 28, false);
  f.skin(w, skin, ai[1], SPAN, 14, zero_, one_, 28, false);
  f.web(w, PRIMER, fl[0], fl[1], 10, fh);
  f.web(w, PRIMER, ai[0], ai[1], 12, ah);
  f.cap(w, PRIMER, fl[0], 0.75, 1, false);
  f.cap(w, PRIMER, fl[1], 0.75, 1, false);
  f.cap(w, PRIMER, ai[0], 0.76, 1, false);
  f.cap(w, PRIMER, ai[1], 0.76, 1, false);
  // Fuel filler on the centre section, inspection plates under the wing.
  begin
    var pn := foilFrame(f, 1.2, 0.3, 1);
    w.lathe(ALU, pn[0], pn[1], [V2(0.045, -0.002), V2(0.045, 0.002), V2(0.038, 0.004), V2(0, 0.004)], 24, false);
  end;
  for var sxc in [V2(0.9, 0.4), V2(2.6, 0.4), V2(3.5, 0.38)] do
  begin
    var pn := foilFrame(f, sxc[0], sxc[1], -1);
    inspectionPlate(w, add(pn[0], scale(pn[1], 0.0012)), pn[1], ZV, 0.05, 6);
  end;
  for var s in [0.8, 1.25, 1.75] do bracket(w, s, 0.75);
  for var s in [2.25, 3.05, 3.9] do bracket(w, s, 0.76);
  // The fairing strip over the joint where the outer panel meets the centre section.
  begin
    var strip := WHITE.pat(pat.WING);
    var ring: TVecArray := [];
    for var k := 0 to 40 do
    begin
      var t := k / 40;
      var side, xc: Float;
      if t < 0.5 then begin side := 1; xc := 0.97 * Sqr(1 - 2 * t); end
      else begin side := -1; xc := 0.97 * Sqr(2 * t - 1); end;
      var pn := foilFrame(f, KINK, Max(xc, 0.002), side);
      ring.Add(add(pn[0], scale(pn[1], 0.0015)));
    end;
    w.tube(strip, ring, lambda (t: Float): Float => 0.004, 6, true);
  end;
  // Fuel drain under the wing tank.
  begin
    var pn := foilFrame(f, 1.1, 0.45, -1);
    w.lathe(ALU, pn[0], pn[1], [V2(0.008, -0.002), V2(0.008, 0.006), V2(0.004, 0.009), V2(0.004, 0.016), V2(0, 0.016)], 10, false);
  end;
  // Nav light and strobe on the tip.
  begin
    var p := foilFrame(f, SPAN - 0.03, 0.06, 0)[0];
    w.lathe(mt(mat.LAMP, 0.9, 0.9, 0.9).x(lamp.STROBE), add(p, [0, 0, 0.05]), XV, [V2(0.015, 0), V2(0.015, 0.014), V2(0.011, 0.028), V2(0, 0.032)], 14, true);
    w.lathe(mt(mat.LAMP, 0.1, 0.9, 0.2).x(lamp.NAV_GREEN), add(p, [0, 0, -0.01]), [0.6, 0, -0.8], [V2(0.019, 0), V2(0.019, 0.011), V2(0.012, 0.026), V2(0, 0.03)], 16, true);
  end;
  // The landing light and the pitot, under the left wing (built on the right, moved).
  var leftExtra := TMesh.Create;
  begin
    // (on the camber line at the nose, facing ahead: side 0 has no surface normal)
    var p := f.pt(1.5, 0.004, 0, -1);
    leftExtra.disc(mt(mat.LAMP, 0.95, 0.92, 0.85).x(lamp.LANDING), sub(p, [0, 0, 0.006]), NEG_Z, YV, 0.05, 20);
  end;
  begin
    // The stall warning vane in the leading edge.
    var pn := foilFrame(f, 0.95, 0.012, -1);
    var p := pn[0]; var n := pn[1];
    var fwd := normalize(sub(NEG_Z, scale(n, dot(NEG_Z, n))));
    var rot := qFromCols(XV, n, neg(fwd));
    leftExtra.rbox(ALU, add(p, scale(n, 0.0008)), [0.022, 0.0008, 0.016], 0.0006, rot);
    leftExtra.rbox(ALU, add(add(p, scale(n, 0.003)), scale(fwd, 0.012)), [0.008, 0.0006, 0.009], 0.0004, rot);
  end;
  begin
    var pn := foilFrame(f, 3.2, 0.2, -1);
    var bend := add(pn[0], scale(pn[1], 0.09));
    leftExtra.tube(STEEL, [pn[0], bend, sub(bend, [0, 0, 0.17])], function (t: Float): Float
      begin
        if t > 0.9 then result := 0.006 else result := 0.0075;
      end, 10, true);
  end;
  var lw := w.mirrorX;
  lw.append(leftExtra.mirrorX);
  for var i := 0 to lw.count - 1 do
    if (lw.mat[i * 4] = mat.LAMP) and (lw.mat[i * 4 + 3] = lamp.NAV_GREEN) then
    begin
      lw.mat[i * 4 + 3] := lamp.NAV_RED;
      lw.col[i * 4] := 0.95;
      lw.col[i * 4 + 1] := 0.1;
      lw.col[i * 4 + 2] := 0.05;
    end;
  b.fixed('left wing', G_LWING, lw);
  b.fixed('right wing', G_RWING, w);
  var ws := TMesh.Create;
  var ribs: TVecArray := [];
  var s := 0.45;
  while s < SPAN - 0.15 do
  begin
    var &to: Float;
    if (s >= fl[0]) and (s < fl[1]) then &to := 0.73
    else if (s >= ai[0]) and (s < ai[1]) then &to := 0.74
    else &to := 0.97;
    ribs.Add([s, 0.03, &to]);
    s := s + 0.29;
  end;
  structure(f, ws, 0.4, SPAN - 0.1, [0.25, 0.62], ribs);
  var l := b.fixed('left wing structure', G_LWING, ws.mirrorX);
  var r := b.fixed('right wing structure', G_RWING, ws);
  b.role(l, Role.WingStructure(0)).role(r, Role.WingStructure(1));

  // Flaps: plain flaps on the centre section, hinged at their nose, down to 60°.
  begin
    var flm := TMesh.Create;
    f.skin(flm, ctrl, fl[0] + 0.01, fl[1] - 0.01, 16, lambda (q: Float): Float => 0.755, one_, 14, true);
    f.cap(flm, ctrl, fl[0] + 0.01, 0.755, 1, true);
    f.cap(flm, ctrl, fl[1] - 0.01, 0.755, 1, true);
    var axis := normalize(sub(f.pt(fl[1], 0.76, 0, -1), f.pt(fl[0], 0.76, 0, -1)));
    var pivot := f.pt((fl[0] + fl[1]) * 0.5, 0.76, 0, -1);
    var lr := b.pair(['left flap', 'right flap'], [G_LWING, G_RWING], flm,
      function (side: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Flaps, (60 * PI) / 180)); end, pivot, axis);
    b.role(lr.l, Role.Flap(0)).role(lr.r, Role.Flap(1));
  end;
  // Ailerons, on the outer panels (their hinge follows the dihedral).
  begin
    var al := TMesh.Create;
    f.skin(al, ctrl, ai[0] + 0.01, ai[1] - 0.01, 20, lambda (q: Float): Float => 0.765, one_, 14, true);
    f.cap(al, ctrl, ai[0] + 0.01, 0.765, 1, true);
    f.cap(al, ctrl, ai[1] - 0.01, 0.765, 1, true);
    var axis := normalize(sub(f.pt(ai[1], 0.77, 0, -1), f.pt(ai[0], 0.77, 0, -1)));
    var pivot := f.pt((ai[0] + ai[1]) * 0.5, 0.77, 0, -1);
    var lr := b.pair(['left aileron', 'right aileron'], [G_LWING, G_RWING], al,
      function (side: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Aileron(side), 0.35)); end, pivot, axis);
    b.role(lr.l, Role.Aileron(0)).role(lr.r, Role.Aileron(1));
  end;
end;

// ---------------------------------------------------------------- tail

function STAB_HALF: Float; begin result := 1.6; end;
function STAB_Y: Float; begin result := 0.06; end;
function STAB_PIVOT_Z: Float; begin result := 3.78; end;
// The anti-servo tab's hinge line, and where it stops either side of the fuselage.
function TAB_Z: Float; begin result := 4.2; end;
function TAB_IN: Float; begin result := 0.12; end;

procedure tail(b: TBuilder);
var
  stab, fin: TFoil;

  // The tab's hinge runs straight across (the trailing edge is swept forward).
  function tabX(s: Float): Float;
  begin
    var k := stab.at(s);
    result := Min(Max((TAB_Z - k.le[2]) / k.c, 0), 0.95);
  end;

  function tx(s: Float): Float;
  begin
    result := tabX(s) + 0.006;
  end;

  function rh(s: Float): Float;
  begin
    var kk := fin.at(s);
    result := (4.0 + 0.02 * s - kk.le[2]) / kk.c;
  end;

begin
  stab := TFoil.Create(function (s: Float): TSect
    begin
      var a := Abs(s);
      var le := 3.58 + (a / STAB_HALF) * 0.1;
      var te := 4.38 - (a / STAB_HALF) * 0.1;
      var c := te - le;
      var tf: Float := 1;
      if a > STAB_HALF - 0.1 then
      begin
        var u := Min((a - (STAB_HALF - 0.1)) / 0.1, 1);
        var k := 1 - Sqrt(Max(1 - u * u, 0));
        le := le + c * 0.25 * k;
        c := c - c * 0.25 * k;
        tf := Sqrt(Max(1 - u * u, 0));
      end;
      result := sect([s, STAB_Y, le], c, ZV, YV, tf);
    end, 0.1, 0);
  var tailc := WHITE.pat(pat.TAIL);
  var ctrl := WHITE.pat(pat.CTRL);
  // The stabilator: the whole surface turns about its pivot, with the
  // anti-servo tab across its trailing edge.
  var st := TMesh.Create;
  stab.skin(st, ctrl, -STAB_HALF, -TAB_IN, 26, zero_, tabX, 22, false);
  stab.skin(st, ctrl, -TAB_IN, TAB_IN, 6, zero_, one_, 22, false);
  stab.skin(st, ctrl, TAB_IN, STAB_HALF, 26, zero_, tabX, 22, false);
  for var ac in [V2(-STAB_HALF + 0.12, -TAB_IN), V2(TAB_IN, STAB_HALF - 0.12)] do stab.web(st, PRIMER, ac[0], ac[1], 10, tabX);
  for var s in [-STAB_HALF, STAB_HALF] do stab.cap(st, ctrl, s, 0, 1, false);
  // (Outboard of the tab the stabilator runs on to its trailing edge.)
  stab.skin(st, ctrl, -STAB_HALF, -STAB_HALF + 0.12, 4, tabX, one_, 8, true);
  stab.skin(st, ctrl, STAB_HALF - 0.12, STAB_HALF, 4, tabX, one_, 8, true);
  for var s in [-TAB_IN, TAB_IN] do stab.cap(st, ctrl, s, tabX(s), 1, false);
  // The anti-servo tab: it moves the same way as the trailing edge, and the trim sets it.
  var tab := TMesh.Create;
  for var ac in [V2(-STAB_HALF + 0.125, -TAB_IN - 0.005), V2(TAB_IN + 0.005, STAB_HALF - 0.125)] do
  begin
    var a := ac[0]; var c := ac[1];
    stab.skin(tab, ctrl, a, c, 18, tx, one_, 10, true);
    stab.cap(tab, ctrl, a, tx(a), 1, true);
    stab.cap(tab, ctrl, c, tx(c), 1, true);
    // Its control horn and push rod fitting, under the inboard end.
    var s: Float;
    if a < 0 then s := c - 0.06 else s := a + 0.06;
    var p := stab.pt(s, tx(s) + 0.03, -1, -1);
    tab.rbox(PAINT_WHITE, add(p, [0, -0.018, -0.005]), [0.003, 0.02, 0.018], 0.002, Q_ID);
  end;
  // Its torque tube through the fuselage, and the hinge fittings.
  st.tube(STEEL, [v3(-0.2, STAB_Y, STAB_PIVOT_Z), v3(0.2, STAB_Y, STAB_PIVOT_Z)], lambda (t: Float): Float => 0.02, 12, true);
  var k := b.add('stabilator', G_TAIL, st, Anim.hinge2(TDrive.Make(Input.Elevator, -0.3), TDrive.Make(Input.Trim, -0.4).offset(0.02)), [0, STAB_Y, STAB_PIVOT_Z], XV, -1);
  b.role(k, Role.Elevator);
  b.add('anti-servo tab', G_TAIL, tab, Anim.hinge2(TDrive.Make(Input.Elevator, -0.25), TDrive.Make(Input.Trim, 0.35)), [0, STAB_Y, TAB_Z], XV, k);

  // Fin, swept back, with its rudder.
  fin := TFoil.Create(function (s: Float): TSect
    begin
      var u := s / 0.97;
      var le := 3.15 + 0.62 * u;
      var te := 4.34 - 0.04 * u;
      var c := te - le;
      var tf: Float := 1;
      if s > 0.9 then
      begin
        var v := Min((s - 0.9) / 0.07, 1);
        var kk := 1 - Sqrt(Max(1 - v * v, 0));
        le := le + c * 0.15 * kk;
        c := c - c * 0.15 * kk;
        tf := Sqrt(Max(1 - v * v, 0.05));
      end;
      result := sect([0, 0.06 + s, le], c, ZV, XV, tf);
    end, 0.1, 0);
  var m := TMesh.Create;
  fin.skin(m, tailc, 0, 0.97, 30, zero_, lambda (s: Float): Float => rh(s) - 0.004, 22, false);
  fin.web(m, PRIMER, 0, 0.97, 16, lambda (s: Float): Float => rh(s) - 0.004);
  // The fin's root fairing into the spine, the white tail light.
  var base := fin.pt(0, 0, 0, -1);
  m.tube(tailc, [add(base, [0, -0.01, -0.35]), add(base, [0, 0, 0.02])], lambda (t: Float): Float => 0.03 * Sin(t * PI) + 0.002, 10, true);
  m.lathe(mt(mat.LAMP, 0.95, 0.95, 0.95).x(lamp.TAIL), [0, 0.04, TAIL_Z + 0.004], ZV, [V2(0.012, 0), V2(0.012, 0.01), V2(0, 0.016)], 12, true);
  var ru := TMesh.Create;
  fin.skin(ru, ctrl, -0.05, 0.96, 30, lambda (s: Float): Float => rh(s) + 0.004, one_, 12, true);
  fin.cap(ru, ctrl, -0.05, rh(-0.05) + 0.004, 1, true);
  var rax := normalize([0, 0.97, 0.02]);
  var ts := TMesh.Create;
  structure(stab, ts, -1.5, 1.5, [0.22, 0.6], [v3(-1.1, 0.03, 0.9), v3(-0.6, 0.03, 0.9), v3(0.6, 0.03, 0.9), v3(1.1, 0.03, 0.9)]);
  structure(fin, ts, 0.05, 0.9, [0.3, 0.6], [v3(0.3, 0.03, 0.72), v3(0.65, 0.03, 0.72)]);
  k := b.fixed('tail structure', G_TAIL, ts);
  b.role(k, Role.TailStructure);
  k := b.fixed('fin', G_TAIL, m);
  b.role(k, Role.Stab);
  k := b.add('rudder', G_TAIL, ru, Anim.hinge(TDrive.Make(Input.Rudder, 0.45)), [0, 0.06, 4.0], rax, -1);
  b.role(k, Role.Rudder);
end;

// ---------------------------------------------------------------- engine, propeller

procedure engine(b: TBuilder);
begin
  var m := TMesh.Create;
  // Two exhaust stubs out of the bottom of the cowl.
  for var sx in [-1.0, 1.0] do
  begin
    var pts: TVecArray := [v3(0.12 * sx, -0.45, -1.8), v3(0.14 * sx, -0.6, -1.68), v3(0.15 * sx, -0.66, -1.58)];
    m.tube(mt(mat.EXHAUST, 0.3, 0.28, 0.26), pts, lambda (t: Float): Float => 0.026, 14, false);
    var d := normalize(sub(pts[2], pts[1]));
    m.tube(mt(mat.BLACK, 0.01, 0.01, 0.01), [sub(pts[2], scale(d, 0.04)), add(pts[2], scale(d, 0.001))], lambda (t: Float): Float => 0.025, 14, true);
  end;
  b.fixed('exhaust', G_ENGINE, m);

  // Spinner and two blades.
  var sp := TMesh.Create;
  // A long pointed spinner (a tangent ogive, the point just rounded off).
  var sr := 0.165; var sl := 0.275;
  var rho := (sr * sr + sl * sl) / (2 * sr);
  var prof: TVecArray := [];
  for var k := 0 to 22 do
  begin
    var h := sl * (1 - Pow(1 - k / 22, 1.4));
    prof.Add(V2(Max(Sqrt(Max(rho * rho - h * h, 0)) + sr - rho, 0), h));
  end;
  var n := prof.Length;
  prof[n - 2][0] := Max(prof[n - 2][0], 0.006);
  prof[n - 1] := V2(0, sl + 0.002);
  var base: TVec := [0, PROP_HUB[1], NOSE_Z - 0.01];
  sp.lathe(WHITE, base, NEG_Z, prof, 40, true);
  sp.lathe(GREY, base, NEG_Z, [V2(0.172, -0.014), V2(0.172, 0), V2(0, 0)], 40, false);
  // The screws holding the dome to its back plate.
  for var k := 0 to 5 do
  begin
    var a := ((k + 0.5) / 6) * TAU;
    var r := 0.157;
    var h := 0.035;
    var p := add(base, [Cos(a) * r, Sin(a) * r, -h]);
    var nrm := normalize([Cos(a), Sin(a), -0.45]);
    sp.screw(SCREW_PAINT, p, nrm, 0.0045, k);
  end;
  var bladeM := mt(mat.PROP, 0.5, 0.5, 0.5);
  var rTip := 0.915;
  var blades := TMesh.Create;
  for var k := 0 to 1 do
  begin
    var bl := TMesh.Create;
    var blade := TFoil.Create(function (r: Float): TSect
      begin
        var beta := ArcTan(1.5 / (TAU * Max(r, 0.1))) + 0.035;
        var shank := smoothstep(0.22, 0.11, r);
        var c := 0.15 - 0.1 * Sqr((r - 0.52) / 0.4);
        c := c * (1 - shank) + 0.05 * shank;
        var tf := (0.18 - (0.11 * (r - 0.2)) / 0.72) / 0.1;
        tf := tf * (1 - shank) + 9 * shank;
        if r > rTip - 0.035 then
        begin
          var u := Min((r - (rTip - 0.035)) / 0.035, 1);
          var q := Sqrt(Max(1 - u * u, 0));
          c := c * (0.4 + 0.6 * q);
          tf := tf * Max(q, 0.05);
        end;
        var t := XV;
        var cdir := add(scale(t, -Cos(beta)), scale(ZV, Sin(beta)));
        var up := sub(scale(NEG_Z, Cos(beta)), scale(t, Sin(beta)));
        var le := sub(sub(add(PROP_HUB, scale(YV, r)), scale(cdir, 0.35 * c)), scale(up, 0.03 * c));
        result := sect(le, c, cdir, up, tf);
      end, 0.1, 0.035);
    blade.skin(bl, bladeM, 0.1, rTip, 34, zero_, one_, 14, false);
    bl.transform(0, m4Hinge(PROP_HUB, ZV, k * PI));
    blades.append(bl);
  end;
  var spin := Anim.hinge(TDrive.Make(Input.Prop, -1));
  var k := b.add('spinner', G_PROP, sp, spin, PROP_HUB, ZV, -1);
  b.role(k, Role.Prop);
  var prop := b.add('blades', G_PROP, blades, spin, PROP_HUB, ZV, -1);
  b.role(prop, Role.Prop);
  b.pieces[prop].vis := Vis_SlowProp;
  b.pieces[prop].occluder := false;
  var disc := TMesh.Create;
  disc.disc(mt(mat.PROPDISC, 0.1, 0.1, 0.1), add(PROP_HUB, [0, 0, 0.005]), ZV, YV, rTip, 64);
  var d := b.add('prop disc', G_PROP, disc, spin, PROP_HUB, ZV, -1);
  b.role(d, Role.Prop);
  b.pieces[d].vis := Vis_FastProp;
  b.pieces[d].glass := true;
  b.pieces[d].occluder := false;
end;

// ---------------------------------------------------------------- landing gear

// A wheel fairing (spat): a teardrop shell round a wheel, open underneath.
procedure spat(m: TMesh; const axle: TVec; l, w, h: Float);
begin
  var mm := WHITE.pat(pat.COWL);
  m.patch(mm, 24, 20, true, function (a, c: Float): TSP
    begin
      var th := -0.72 * PI + a * 1.44 * PI;
      var zt := -0.42 + c * 1.0;
      // Teardrop: blunt nose, long tail.
      var r: Float;
      if zt < 0 then r := Sqrt(Max(1 - Sqr(zt / 0.42), 0))
      else r := Pow(Max(1 - Pow(zt / 0.58, 1.6), 0), 0.8);
      var p: TVec := [w * 0.5 * r * Sin(th), h * 0.5 * r * Cos(th), zt * l];
      result := SP(sub(add(axle, p), [0, 0.01, 0]), a, c, 0);
    end);
end;

// A streamlined fairing round a gear leg from `top` to `bot`, `c` long and `t` thick.
procedure legFairing(m: TMesh; const top, bot: TVec; c, t: Float);
begin
  var mm := WHITE.pat(pat.COWL);
  m.patch(mm, 28, 6, false, function (u, v: Float): TSP
    begin
      var side: Float := -1;
      if u < 0.5 then side := 1;
      var w: Float;
      if u < 0.5 then w := 1 - 2 * u else w := 2 * u - 1;
      var x := 1 - Cos(w * PI * 0.5);
      var yt := 5 * 0.2 * (0.2969 * Sqrt(x) - 0.126 * x - 0.3516 * x * x + 0.2843 * Pow(x, 3) - 0.1036 * Pow(x, 4));
      var p := vlerp(top, bot, v);
      result := SP(add(p, [side * yt * c * (t / (0.2 * c)), 0, (x - 0.33) * c]), u, v, 0);
    end);
end;

procedure gear(b: TBuilder);
begin
  // Main legs: a strut down from the wing to an oleo on the axle, and the fairing.
  var leg := TMesh.Create;
  var knee := add(MAIN_AXLE, [-0.08, 0.3, -0.02]);
  leg.tube(PAINT_WHITE, [MAIN_ROOT, knee], lambda (t: Float): Float => 0.04 - 0.008 * t, 14, true);
  leg.tube(CHROME, [knee, add(MAIN_AXLE, [-0.08, 0.06, 0])], lambda (t: Float): Float => 0.026, 12, true);
  leg.rbox(PAINT_WHITE, add(MAIN_AXLE, [-0.08, 0.03, 0]), [0.018, 0.04, 0.03], 0.01, Q_ID);
  legFairing(leg, add(MAIN_AXLE, [-0.075, 0.38, -0.02]), add(MAIN_AXLE, [-0.075, 0.12, -0.02]), 0.2, 0.055);
  // The brake line down its back.
  var bl := add(MAIN_AXLE, [-0.06, 0, 0]);
  leg.tube(BLACK, [add(MAIN_AXLE, [-0.075, 0.36, 0.1]), add(MAIN_AXLE, [-0.075, 0.16, 0.095]), add(bl, [0, 0.1, 0.07])], lambda (t: Float): Float => 0.0045, 6, false);
  var legs := b.pair(['left main leg', 'right main leg'], [G_GEAR, G_GEAR], leg,
    function (s: Integer): TAnim
    begin
      var li := 2;
      if s < 0 then li := 1;
      result := Anim.slide(TDrive.Make(Input.Compress(li), 1), YV);
    end, MAIN_AXLE, YV);
  b.role(legs.l, Role.Gear(1)).role(legs.r, Role.Gear(2));
  var wh := TMesh.Create;
  wheel(wh, MAIN_AXLE, XV, MAIN_R, 0.065, 0.075, true);
  var lr := b.pair(['left main wheel', 'right main wheel'], [G_GEAR, G_GEAR], wh,
    function (s: Integer): TAnim
    begin
      var li := 2;
      if s < 0 then li := 1;
      result := Anim.hinge(TDrive.Make(Input.Wheel(li), -1));
    end, MAIN_AXLE, XV, [legs.l, legs.r]);
  b.role(lr.l, Role.Gear(1)).role(lr.r, Role.Gear(2));
  var sp := TMesh.Create;
  spat(sp, MAIN_AXLE, 0.82, 0.24, 0.42);
  lr := b.pair(['left wheel fairing', 'right wheel fairing'], [G_GEAR, G_GEAR], sp,
    function (s: Integer): TAnim begin result := Anim.Fixed; end, MAIN_AXLE, XV, [legs.l, legs.r]);
  b.role(lr.l, Role.Gear(1)).role(lr.r, Role.Gear(2));

  // Nose leg: an oleo that steers, from the engine mount under the cowl.
  var top: TVec := [0, -0.52, -1.8];
  var nl := TMesh.Create;
  nl.tube(PAINT_WHITE, [top, v3(0, -0.8, NOSE_AXLE[2])], lambda (t: Float): Float => 0.036 - 0.004 * t, 16, true);
  nl.tube(CHROME, [v3(0, -0.78, NOSE_AXLE[2]), v3(0, NOSE_AXLE[1] + 0.06, NOSE_AXLE[2])], lambda (t: Float): Float => 0.026, 12, true);
  for var sx in [-1.0, 1.0] do
  begin
    var a: TVec := [sx * 0.07, NOSE_AXLE[1] + 0.1, NOSE_AXLE[2]];
    nl.rbox(PAINT_WHITE, scale(add(add(a, NOSE_AXLE), [sx * 0.07, 0, 0]), 0.5), [0.007, 0.06, 0.022], 0.006, Q_ID);
  end;
  var fork := b.add('nose leg', G_GEAR, nl, Anim.turnSlide(TDrive.Make(Input.Steer, 1), TDrive.Make(Input.Compress(0), 1), YV), [0, NOSE_AXLE[1], NOSE_AXLE[2]], YV, -1);
  b.role(fork, Role.Gear(0));
  var nw := TMesh.Create;
  wheel(nw, NOSE_AXLE, XV, NOSE_R, 0.055, 0.06, false);
  var k := b.add('nose wheel', G_GEAR, nw, Anim.hinge(TDrive.Make(Input.Wheel(0), -1)), NOSE_AXLE, XV, fork);
  b.role(k, Role.Gear(0));
  var ns := TMesh.Create;
  spat(ns, NOSE_AXLE, 0.66, 0.2, 0.4);
  k := b.add('nose fairing', G_GEAR, ns, Anim.Fixed, NOSE_AXLE, XV, fork);
  b.role(k, Role.Gear(0));
end;

// ================================================================ cabin (port of cabin.rs)

function PANEL_Z: Float; begin result := -1.08; end;
function FLOOR_Y: Float; begin result := -0.52; end;
// The canopy's apex, and where the windscreen meets the sliding bubble.
function CANOPY_TOP: Float; begin result := 0.6; end;
function SCREEN_Z: Float; begin result := -0.8; end;
// The footwell's front wall, just aft of the firewall.
function TOE_Z: Float; begin result := FIREWALL_Z + 0.05; end;

var
  FMats: array of TMat;

function cmat(i: Integer): TMat;
begin
  if FMats.Length = 0 then
    FMats := [
      mt(mat.PLASTIC, 0.03, 0.031, 0.034),   // PANEL_COL
      mt(mat.PLASTIC, 0.3, 0.295, 0.28),     // TRIM
      mt(mat.PLASTIC, 0.038, 0.039, 0.043),  // VINYL
      mt(mat.FABRIC, 0.06, 0.075, 0.11),     // CLOTH
      mt(mat.FABRIC, 0.048, 0.05, 0.056),    // CARPET
      mt(mat.FABRIC, 0.04, 0.045, 0.055),    // STRAP
      mt(mat.PLASTIC, 0.02, 0.02, 0.022),    // KNOB
      mt(mat.PLASTIC, 0.38, 0.025, 0.02),    // RED
      mt(mat.PAINT, 0.8, 0.8, 0.78),         // FRAME
      mt(mat.GAUGE, 0.02, 0.02, 0.02)        // FACE
    ];
  result := FMats[i];
end;

function PANEL_COL: TMat; begin result := cmat(0); end;
function TRIM_COL: TMat; begin result := cmat(1); end;   // JS TRIM (Trim is an RTL function)
// Dark leatherette: seat bolsters, armrests, the sill pads.
function VINYL: TMat; begin result := cmat(2); end;
// Blue-grey velour seat inserts.
function CLOTH: TMat; begin result := cmat(3); end;
function CARPET: TMat; begin result := cmat(4); end;
function STRAP_COL: TMat; begin result := cmat(5); end;  // JS STRAP (clashes with strap())
function KNOB: TMat; begin result := cmat(6); end;
function RED: TMat; begin result := cmat(7); end;
function FRAME: TMat; begin result := cmat(8); end;
function FACE: TMat; begin result := cmat(9); end;

// Instruments: (id, x, y, radius) on the panel.
function GAUGES: TVecArray;
begin
  result := [
    V4(gauge.ASI, -0.44, 0.035, 0.04),
    V4(gauge.AI, -0.33, 0.035, 0.04),
    V4(gauge.ALT, -0.22, 0.035, 0.04),
    V4(gauge.TC, -0.44, -0.075, 0.04),
    V4(gauge.HI, -0.33, -0.075, 0.04),
    V4(gauge.VSI, -0.22, -0.075, 0.04),
    V4(gauge.TACH, -0.1, 0.035, 0.04),
    V4(gauge.CDI, -0.1, -0.075, 0.04),
    V4(gauge.FUEL_L, 0.1, 0.045, 0.024),
    V4(gauge.FUEL_R, 0.16, 0.045, 0.024),
    V4(gauge.OIL_T, 0.1, -0.015, 0.024),
    V4(gauge.OIL_P, 0.16, -0.015, 0.024),
    V4(gauge.AMPS, 0.22, -0.015, 0.024),
    V4(gauge.SUCTION, 0.22, 0.045, 0.024),
    V4(gauge.CLOCK, 0.455, 0.045, 0.028),
    V4(gauge.EGT, 0.455, -0.035, 0.024)
  ];
end;

// The radio stack's opening: x0, x1, y0, y1.
function STACK: TVec; begin result := [0.27, 0.4, -0.17, 0.08]; end;

procedure lining(m: TMesh); forward;
procedure panel(m: TMesh; b: TBuilder); forward;
procedure console_(m: TMesh; b: TBuilder); forward;
procedure seats(m: TMesh); forward;
procedure extras(m: TMesh); forward;
procedure controls(b: TBuilder); forward;
procedure canopyBuild(b: TBuilder); forward;

procedure cabinBuild(b: TBuilder);
begin
  var m := TMesh.Create;
  lining(m);
  panel(m, b);
  console_(m, b);
  seats(m);
  extras(m);
  b.fixed('cabin', G_FUSE, m);
  controls(b);
  canopyBuild(b);
end;

// ---------------------------------------------------------------- helpers

// A bar whose closed section `prof` (in (a, b)) is swept along `path`, a along ax[k], b along bx[k]; flat faces.
procedure sweep(m: TMesh; mm: TMat; const path, ax, bx, prof: TVecArray);
begin
  var np := prof.Length;
  for var e := 0 to np - 1 do
  begin
    var p0 := prof[e]; var p1 := prof[(e + 1) mod np];
    var d: TVec := [p1[0] - p0[0], p1[1] - p0[1]];
    var dl := Hypot2(d[0], d[1]);
    var n2: TVec := [d[1] / dl, -d[0] / dl];
    var base := m.count;
    var s: Float := 0;
    for var k := 0 to path.Length - 1 do
    begin
      if k > 0 then s := s + vlength(sub(path[k], path[k - 1]));
      var n := add(scale(ax[k], n2[0]), scale(bx[k], n2[1]));
      m.push(add(path[k], add(scale(ax[k], p0[0]), scale(bx[k], p0[1]))), n, [0, s], mm, 0);
      m.push(add(path[k], add(scale(ax[k], p1[0]), scale(bx[k], p1[1]))), n, [dl, s], mm, 0);
    end;
    for var k := 0 to path.Length - 2 do
    begin
      var a := base + k * 2;
      m.idx.Add(a); m.idx.Add(a + 2); m.idx.Add(a + 1); m.idx.Add(a + 1); m.idx.Add(a + 2); m.idx.Add(a + 3);
    end;
  end;
end;

// A rectangle (a from a0 to a1, b from 0 to depth), counter-clockwise.
function rectProf(a0, a1, depth: Float): TVecArray;
begin
  result := [V2(a0, 0), V2(a1, 0), V2(a1, depth), V2(a0, depth)];
end;

// A small printed label (a blank placard: no text in the Rust either).
procedure placard(m: TMesh; const c: TVec; hx, hy: Float; const rot: TQuat);
begin
  m.rbox(mt(mat.PLASTIC, 0.58, 0.58, 0.56).pat(pat.PLACARD), c, [hx, hy, 0.0004], 0.0002, rot);
end;

// c172::cabin::strap: a flat strap from a to c, its face along n.
procedure strap(m: TMesh; mm: TMat; const a, c, n: TVec; w, t: Float);
begin
  var d := normalize(sub(c, a));
  var x := normalize(cross(n, d));
  var rot := qFromCols(x, d, cross(x, d));
  m.rbox(mm, scale(add(a, c), 0.5), [w * 0.5, vlength(sub(c, a)) * 0.5, t * 0.5], t * 0.45, rot);
end;

// ---------------------------------------------------------------- shell

// The sill's point [x, y] (right side) at station z.
function sill(z: Float): TVec;
begin
  result := secPt(sec(z), 0.62);
end;

// The canopy's height along the centre line at station z.
function canopyTop(z: Float): Float;
begin
  var z0 := CANOPY[0] - 0.02; var z1 := CANOPY[1] + 0.02;
  var base := sec(z).top;
  var up := Pow(smoothstep(z0, -0.4, z), 0.75) * (1 - Pow(smoothstep(0.25, z1, z), 1.4));
  result := base + (CANOPY_TOP - base) * up;
end;

// A point on the canopy at station z, u from the right sill (0) over the top (1) to the left sill (2).
function canopyPt(z, u: Float): TVec;

  function e(v, n: Float): Float;
  begin
    result := MathSign(v) * Pow(Abs(v), 2 / n);
  end;

begin
  var s := sill(z);
  var top := canopyTop(z);
  var th := (u - 1) * FRAC_PI_2_;
  var sn := Sin(th); var cs := Cos(th);
  var bulge := 1 + 0.04 * Sin(u * PI);
  result := [-s[0] * bulge * e(sn, 2.4), s[1] + (top - s[1]) * e(cs, 2.4), z];
end;

// Half width inside the walls at station z, height y (below the sill).
function innerX(z, y: Float): Float;
begin
  var s := sec(z);
  var a := 0.62; var c: Float := PI;
  for var i := 0 to 29 do
  begin
    var m := (a + c) * 0.5;
    if secPt(s, m)[1] > y then a := m else c := m;
  end;
  result := secPt(s, (a + c) * 0.5)[0] - 0.02;
end;

// The floor: flat under the seats, rising into a heel board toward the firewall.
function floorY(z: Float): Float;
begin
  result := FLOOR_Y + 0.12 * smoothstep(-1.2, TOE_Z, z);
end;

procedure lining(m: TMesh);
begin
  // The side walls, from the sill down to the floor.
  var z0 := TOE_Z; var z1 := CANOPY[1] + 0.05;
  var nz := 70;
  var side := TMesh.Create;
  var rows: TSPRows := [];
  for var i := 0 to nz do
  begin
    var z := z0 + ((z1 - z0) * i) / nz;
    var top := sill(z)[1] - 0.01;
    var bot := floorY(z) - 0.01;
    var row: TSPRow := [];
    for var k := 0 to 14 do
    begin
      var y := top + ((bot - top) * k) / 14;
      row.Add(SP([innerX(z, y), y, z], z, y, 0));
    end;
    rows.Add(row);
  end;
  side.grid(TRIM_COL.pat(pat.LINING), rows, false, true);
  // The sill's top: a padded rail from the wall out to the skin's edge.
  var rail: TSPRows := [];
  for var i := 0 to nz do
  begin
    var z := z0 + ((z1 - z0) * i) / nz;
    var s := sill(z);
    var a := innerX(z, s[1] - 0.01); var c := s[0];
    var row: TSPRow := [];
    for var k := 0 to 4 do
    begin
      var t := k / 4;
      var y := s[1] - 0.01 + 0.012 * Sin(t * PI);
      row.Add(SP([a + (c - a) * t, y, z], z, t, 0));
    end;
    rail.Add(row);
  end;
  side.grid(VINYL, rail, false, true);
  // A beading strip along the wall under the sill.
  var bead: TVecArray := [];
  for var k := 0 to 40 do
  begin
    var z := PANEL_Z + 0.02 + ((z1 - 0.1 - PANEL_Z) * k) / 40;
    bead.Add([innerX(z, -0.02) - 0.002, -0.02, z]);
  end;
  side.tube(mt(mat.PLASTIC, 0.12, 0.12, 0.12), bead, lambda (t: Float): Float => 0.0045, 8, true);
  // Armrests for the front and rear seats, a map pocket under the front one.
  for var zab in [V2(-0.8, -0.14), V2(0.22, 0.86)] do
  begin
    var za := zab[0]; var zb := zab[1];
    var zc := (za + zb) * 0.5; var ix := innerX(zc, -0.12);
    side.rbox(VINYL, [ix - 0.026, -0.115, zc], [0.034, 0.024, (zb - za) * 0.5], 0.018, Q_ID);
    for var z in [za + 0.04, zb - 0.04] do side.screw(SCREW_BLACK, [ix - 0.026, -0.115 - 0.024, z], NEG_Y, 0.003, z);
  end;
  begin
    var ix := innerX(-0.6, -0.3);
    side.rbox(VINYL, [ix - 0.012, -0.32, -0.6], [0.012, 0.075, 0.17], 0.008, qRotZ(-0.05));
    side.tube(mt(mat.FABRIC, 0.03, 0.03, 0.033), [v3(ix - 0.02, -0.245, -0.77), v3(ix - 0.026, -0.243, -0.6), v3(ix - 0.02, -0.245, -0.43)], lambda (t: Float): Float => 0.006, 8, true);
  end;
  // Fresh-air vents just aft of the panel: a chrome ring and a black eyeball.
  begin
    var vz := PANEL_Z + 0.07; var vy := -0.02;
    var vx := innerX(vz, vy);
    side.lathe(CHROME, [vx, vy, vz], [-1.0, 0.0, 0.0], [V2(0.03, 0), V2(0.03, 0.004), V2(0.024, 0.009), V2(0.021, 0.009)], 24, false);
    side.lathe(BLACK, [vx - 0.004, vy, vz], normalize([-1, 0.1, 0.15]), [V2(0.021, 0), V2(0.02, 0.008), V2(0.015, 0.014), V2(0.009, 0.016), V2(0.009, 0.03), V2(0, 0.03)], 18, true);
  end;
  var l := side.mirrorX;
  m.append(side);
  m.append(l);
  // The floor on the centre section, carpeted, with rubber heel mats.
  m.patch(CARPET.pat(pat.CARPET), 40, 6, false, function (a, c: Float): TSP
    begin
      var z := z0 + (z1 - z0) * a;
      var y := floorY(z);
      var w := innerX(z, y);
      result := SP([(c * 2 - 1) * w, y, z], z, c, 0);
    end);
  for var xs in [-0.27, 0.27] do m.rbox(RUBBER, [xs, FLOOR_Y + 0.004, -1.03], [0.14, 0.004, 0.15], 0.003, Q_ID);
  // The bulkhead behind the baggage space, and the firewall's lining at the front.
  for var e := 0 to 1 do
  begin
    var z: Float; var n: TVec; var mm: TMat;
    if e = 0 then begin z := z1; n := NEG_Z; mm := TRIM_COL.pat(pat.LINING); end
    else begin z := z0; n := ZV; mm := mt(mat.SATIN, 0.08, 0.08, 0.085); end;
    var s := sec(z);
    var ring: TVecArray := [];
    for var k := 0 to 32 do
    begin
      var t := 0.62 + ((PI - 0.62) * k) / 32;
      var p := secPt(s, t);
      ring.Add([p[0] - 0.02, p[1], z]);
    end;
    var ring2: TVecArray := [];
    for var p in ring do ring2.Add(p);
    for var k := ring.Length - 1 downto 0 do ring2.Add([-ring[k][0], ring[k][1], ring[k][2]]);
    m.fan(mm, [0, (s.mid + FLOOR_Y) * 0.5, z], ring2, n);
  end;
  // The baggage floor behind the rear seat, with a net on the bulkhead.
  var bz0 := 0.8; var by := -0.26;
  m.patch(CARPET.pat(pat.CARPET), 6, 6, false, function (a, c: Float): TSP
    begin
      var z := bz0 + (z1 - 0.005 - bz0) * a;
      var w := innerX(z, by);
      result := SP([(c * 2 - 1) * w, by, z], z, c, 0);
    end);
  var nz_ := z1 - 0.012;
  for var k := 0 to 3 do
  begin
    var y := by + 0.06 + k * 0.07;
    var w := innerX(z1, y) - 0.04;
    strap(m, STRAP_COL.pat(pat.WEBBING), [-w, y, nz_], [w, y, nz_], NEG_Z, 0.02, 0.003);
  end;
  for var k := 0 to 4 do
  begin
    var x := -0.32 + k * 0.16;
    strap(m, STRAP_COL.pat(pat.WEBBING), [x, by + 0.02, nz_ - 0.002], [x, by + 0.28, nz_ - 0.002], NEG_Z, 0.02, 0.003);
  end;
end;

// ---------------------------------------------------------------- panel

// The panel's top edge at x.
function panelTop(x: Float): Float;
begin
  x := Abs(x);
  if x < 0.25 then result := 0.13 - 0.005 * Sqr(x / 0.25)
  else result := 0.125 - 0.025 * ((x - 0.25) / 0.25);
end;

procedure panel(m: TMesh; b: TBuilder);
begin
  var z := PANEL_Z;
  var w := 0.5;
  var outline: TVecArray := [V2(-w, -0.25), V2(w, -0.25), V2(w, 0.1), V2(0.25, 0.125), V2(0, 0.13), V2(-0.25, 0.125), V2(-w, 0.1)];
  var holes: TVecArrays := [];
  for var g in GAUGES do
  begin
    var h: TVecArray := [];
    for var k := 0 to 31 do
    begin
      var a := (-k / 32) * TAU;
      h.Add([g[1] + Cos(a) * (g[3] + 0.001), g[2] + Sin(a) * (g[3] + 0.001)]);
    end;
    holes.Add(h);
  end;
  var st := STACK;
  holes.Add([V2(st[0], st[2]), V2(st[0], st[3]), V2(st[1], st[3]), V2(st[1], st[2])]);
  m.slab(PANEL_COL.pat(pat.PANEL), outline, holes, [0, 0, z], XV, YV, 0.012);
  var f := z + 0.0005;
  // The seams round the removable flight and engine sub-panels, and their screws.
  var seam := mt(mat.BLACK, 0.008, 0.008, 0.009);
  for var r4 in [V4(-0.495, -0.045, -0.128, 0.088), V4(0.065, 0.255, -0.05, 0.08)] do
  begin
    var x0 := r4[0]; var x1 := r4[1]; var y0 := r4[2]; var y1 := r4[3];
    strap(m, seam, [x0, y0, f], [x1, y0, f], ZV, 0.0016, 0.0004);
    strap(m, seam, [x0, y1, f], [x1, y1, f], ZV, 0.0016, 0.0004);
    strap(m, seam, [x0, y0, f], [x0, y1, f], ZV, 0.0016, 0.0004);
    strap(m, seam, [x1, y0, f], [x1, y1, f], ZV, 0.0016, 0.0004);
    for var xy in [V2(x0 + 0.008, y0 + 0.008), V2(x1 - 0.008, y0 + 0.008), V2(x0 + 0.008, y1 - 0.008), V2(x1 - 0.008, y1 - 0.008)] do
      m.screw(SCREW_BLACK, [xy[0], xy[1], f], ZV, 0.0026, xy[0] * 13 + xy[1]);
  end;
  for var xy in [V2(-0.49, -0.24), V2(0.49, -0.24), V2(-0.49, 0.092), V2(0.49, 0.092), V2(0, -0.24)] do
    m.screw(SCREW_BLACK, [xy[0], xy[1], f], ZV, 0.0028, xy[0] * 7 + xy[1]);

  // The glareshield: a padded brow over the panel's top edge, then the hood
  // running forward to the windscreen's foot.
  var gs := mt(mat.PLASTIC, 0.022, 0.022, 0.024);
  var brow: TVecArray := [];
  for var k := 0 to 24 do
  begin
    var x := -w + (2 * w * k) / 24;
    brow.Add([x, panelTop(x) + 0.006, z + 0.016]);
  end;
  m.tube(gs, brow, lambda (t: Float): Float => 0.017, 12, true);
  m.patch(mt(mat.FABRIC, 0.026, 0.026, 0.028), 24, 10, false, function (a, c: Float): TSP
    begin
      var x := (a - 0.5) * 2 * w;
      var zz := z + 0.016 - c * (z + 0.016 - CANOPY[0] + 0.05);
      var top := Max(sill(zz)[1], sec(zz).top - 0.05 * (1 - smoothstep(CANOPY[0] - 0.02, CANOPY[0] + 0.1, zz)));
      var y0 := panelTop(x) + 0.022;
      var y := y0 + (top - y0) * (1 - (1 - c) * (1 - c));
      var xc := sgn(x) * Min(Abs(x), sill(zz)[0] - 0.02);
      result := SP([xc, y, zz], x, c, 0);
    end);

  // Instruments: the recessed face, its bezel and four screws.
  var gl := GAUGES;
  for var k := 0 to gl.Length - 1 do
  begin
    var id := Round(gl[k][0]); var x := gl[k][1]; var y := gl[k][2]; var r := gl[k][3];
    var c: TVec := [x, y, z - 0.01];
    m.disc(FACE.x(id), c, ZV, YV, r, 40);
    m.lathe(BLACK, c, ZV, [V2(r, 0), V2(r, 0.0095), V2(r + 0.0035, 0.0125), V2(r + 0.0065, 0.0112), V2(r + 0.0068, 0.0098)], 40, false);
    var q := r * 1.06;
    for var dd in [V2(-1, -1), V2(1, -1), V2(1, 1), V2(-1, 1)] do
      m.screw(SCREW_BLACK, [x + dd[0] * q, y + dd[1] * q, z + 0.0005], ZV, 0.0025, k * 4 + dd[0] + dd[1] * 2);
  end;
  // The radio stack: audio panel, nav-com, transponder, GPS.
  var units: TVecArray := [v3(0.078, 0.05, -1), v3(0.047, -0.01, 0), v3(-0.013, -0.065, 2), v3(-0.068, -0.168, 3)];
  for var k := 0 to units.Length - 1 do
  begin
    var y1 := units[k][0]; var y0 := units[k][1]; var disp := Round(units[k][2]);
    var cx := (st[0] + st[1]) * 0.5; var cy := (y0 + y1) * 0.5;
    var hx := (st[1] - st[0]) * 0.5 - 0.001; var hy := (y1 - y0) * 0.5 - 0.0012;
    m.rbox(mt(mat.PLASTIC, 0.045, 0.046, 0.05), [cx, cy, z - 0.003], [hx, hy, 0.008], 0.0025, Q_ID);
    var fz := z + 0.0051;
    if disp >= 0 then
    begin
      var dw, dh: Float;
      if disp = 3 then begin dw := 0.044; dh := 0.03; end else begin dw := 0.04; dh := 0.0085; end;
      var dx := cx - 0.012;
      var dy := cy;
      if disp = 3 then dy := cy + 0.006;
      m.rbox(BLACK, [dx, dy, fz - 0.0005], [dw + 0.003, dh + 0.003, 0.001], 0.001, Q_ID);
      rect(m, mt(mat.DISPLAY, 0, 0, 0).x(disp), [dx, dy, fz + 0.0007], XV, YV, dw, dh);
      // Concentric knobs on the right, a volume knob on the left.
      var kn: TVec := [st[1] - 0.012, cy - hy * 0.25, fz];
      m.lathe(KNOB.pat(pat.KNURL), kn, ZV, [V2(0.0095, 0), V2(0.0095, 0.008), V2(0.0085, 0.009), V2(0, 0.009)], 20, false);
      m.lathe(KNOB.pat(pat.KNURL), add(kn, [0, 0, 0.009]), ZV, [V2(0.0058, 0), V2(0.0058, 0.008), V2(0.005, 0.009), V2(0, 0.009)], 16, false);
      m.lathe(KNOB, [st[0] + 0.009, cy + hy * 0.4, fz], ZV, [V2(0.005, 0), V2(0.005, 0.006), V2(0, 0.007)], 14, false);
    end;
    // Push buttons along the bottom (the audio panel: one row of them, with their lamps).
    var nb := 3;
    if disp = -1 then nb := 7 else if disp = 3 then nb := 5;
    for var i := 0 to nb - 1 do
    begin
      var bx, by: Float;
      if disp = -1 then begin bx := st[0] + 0.012 + i * 0.0165; by := cy - 0.002; end
      else begin bx := cx - 0.045 + i * 0.018; by := y0 + 0.0075; end;
      m.rbox(mt(mat.PLASTIC, 0.09, 0.09, 0.095).pat(pat.PLACARD), [bx, by, fz + 0.002], [0.0055, 0.0035, 0.0025], 0.0012, Q_ID);
      if (disp = -1) and (i mod 3 = 0) then m.disc(mt(mat.LAMP, 0.2, 0.9, 0.3).x(lamp.ANNUNC), [bx, by + 0.0068, fz + 0.0005], ZV, YV, 0.0012, 8);
    end;
    for var dd in [V2(-1, -1), V2(1, 1)] do
      m.screw(SCREW_BLACK, [cx + dd[0] * (hx - 0.004), cy + dd[1] * (hy - 0.003), fz], ZV, 0.0016, k * 3 + dd[0]);
  end;
  // The magneto key switch, its key in at BOTH.
  m.lathe(CHROME, [-0.44, -0.17, f], ZV, [V2(0.016, 0), V2(0.016, 0.004), V2(0.012, 0.007), V2(0, 0.007)], 24, false);
  begin
    var key := TMesh.Create;
    key.rbox(mt(mat.STEEL, 0.6, 0.55, 0.4), [-0.44, -0.17, f + 0.014], [0.003, 0.009, 0.008], 0.0015, qRotZ(-0.5));
    key.rbox(BLACK, [-0.44, -0.17, f + 0.027], [0.004, 0.012, 0.009], 0.003, qRotZ(-0.5));
    var center: TVec := [-0.44, -0.17, f];
    var piece := b.add('magneto key', G_FUSE, key, Anim.hinge(TDrive.Make(Input.Ignition, -0.8)), center, ZV, -1);
    b.pieces[piece].hotspot := hot([0, 0, 0.027], 0.016, 'ignition', JNull, JNull);
  end;
  m.disc(mt(mat.PLASTIC, 0.32, 0.32, 0.31).pat(pat.PLACARD), [-0.44, -0.17, f - 0.0002], ZV, YV, 0.026, 32);
  // The warning lamps: alternator, fuel pressure, starter engaged.
  var lampCols: array of TMat := [mt(mat.PLASTIC, 0.25, 0.015, 0.01), mt(mat.PLASTIC, 0.3, 0.13, 0.01), mt(mat.PLASTIC, 0.25, 0.015, 0.01)];
  for var i := 0 to 2 do
  begin
    var x := -0.37 + i * 0.03;
    m.lathe(CHROME, [x, -0.142, f], ZV, [V2(0.0075, 0), V2(0.0075, 0.003), V2(0.006, 0.005)], 16, false);
    m.dome(lampCols[i], [x, -0.142, f + 0.004], ZV, 0.0058, 0.004, 14, 0);
    placard(m, [x, -0.157, f], 0.011, 0.003, Q_ID);
  end;
  // The rocker switches: master (battery and alternator, red), fuel pump,
  // taxi and landing lights, navigation lights and beacon.
  for var i := 0 to 6 do
  begin
    var x := -0.37 + i * 0.03;
    var col: TMat;
    if i < 2 then col := RED else col := mt(mat.PLASTIC, 0.03, 0.03, 0.03);
    m.rbox(BLACK, [x, -0.19, f + 0.002], [0.008, 0.013, 0.002], 0.0015, Q_ID);
    var center: TVec := [x, -0.19, f + 0.006];
    var rocker := TMesh.Create;
    rocker.rbox(col, center, [0.0062, 0.011, 0.004], 0.002, Q_ID);
    if (i = 0) or (i = 4) then
    begin
      var inp: TInput; var action: String;
      if i = 0 then begin inp := Input.Master; action := 'master'; end
      else begin inp := Input.LandingLights; action := 'landing_lights'; end;
      var piece := b.add('rocker', G_FUSE, rocker, Anim.hinge(TDrive.Make(inp, -0.36).offset(0.18)), center, XV, -1);
      b.pieces[piece].hotspot := hot(ZERO3, 0.011, action, JNull, JNull);
    end else
      m.append(rocker);
    placard(m, [x, -0.214, f], 0.011, 0.0035, Q_ID);
  end;
  placard(m, [-0.295, -0.232, f], 0.08, 0.004, Q_ID);
  // Pulls under the engine gauges: carburettor heat, cabin heat, and the primer.
  for var x in [0.0, 0.05] do
  begin
    m.tube(CHROME, [v3(x, -0.17, z - 0.02), v3(x, -0.17, z + 0.012)], lambda (t: Float): Float => 0.0042, 10, false);
    m.lathe(KNOB.pat(pat.KNURL), [x, -0.17, z + 0.012], ZV, [V2(0.0042, 0), V2(0.013, 0.004), V2(0.014, 0.016), V2(0.012, 0.019), V2(0, 0.02)], 18, true);
    placard(m, [x, -0.198, f], 0.014, 0.004, Q_ID);
  end;
  m.lathe(CHROME, [0.1, -0.17, f], ZV, [V2(0.01, 0), V2(0.01, 0.004), V2(0.006, 0.006), V2(0.0025, 0.006), V2(0.0025, 0.016), V2(0, 0.016)], 16, false);
  m.lathe(CHROME.pat(pat.KNURL), [0.1, -0.17, f + 0.016], ZV, [V2(0.0025, 0), V2(0.007, 0.002), V2(0.007, 0.012), V2(0, 0.014)], 14, true);
  placard(m, [0.1, -0.198, f], 0.014, 0.004, Q_ID);
  // The circuit breakers along the bottom right, labelled.
  for var i := 0 to 9 do
  begin
    var p: TVec := [0.2 + i * 0.027, -0.218, f];
    m.lathe(BLACK, p, ZV, [V2(0.0065, 0), V2(0.0065, 0.002), V2(0.0048, 0.003), V2(0.0048, 0.009), V2(0.004, 0.0105), V2(0, 0.0105)], 12, false);
    placard(m, add(p, [0, 0.0125, 0]), 0.0105, 0.0028, Q_ID);
  end;
  // The hour meter, and the ELT's remote switch under its red guard.
  m.rbox(BLACK, [0.455, -0.1, f + 0.002], [0.026, 0.01, 0.003], 0.002, Q_ID);
  rect(m, mt(mat.DISPLAY, 0, 0, 0).x(5), [0.455, -0.1, f + 0.0055], XV, YV, 0.021, 0.0065);
  begin
    var e: TVec := [0.455, -0.155, f];
    m.lathe(CHROME, e, ZV, [V2(0.006, 0), V2(0.006, 0.004), V2(0.003, 0.006)], 12, false);
    m.tube(CHROME, [add(e, [0, 0, 0.004]), add(e, [0, 0.004, 0.018])], lambda (t: Float): Float => 0.0022 - 0.0008 * t, 8, true);
    m.rbox(RED, add(e, [0, 0, 0.01]), [0.011, 0.013, 0.01], 0.004, Q_ID);
    placard(m, sub(e, [0, 0.022, 0]), 0.016, 0.004, Q_ID);
  end;
  // Placards: the limitations, and the type's plate.
  var plate := mt(mat.PLASTIC, 0.34, 0.34, 0.33).pat(pat.PLACARD);
  m.rbox(plate, [-0.1, -0.142, f], [0.028, 0.008, 0.0005], 0.0003, Q_ID);
  m.rbox(plate, [0.16, -0.092, f], [0.05, 0.011, 0.0005], 0.0003, Q_ID);

  // The compass on top of the glareshield, on its little pedestal.
  var c: TVec := [0, 0.178, z - 0.11];
  m.rbox(BLACK, sub(c, [0, 0.035, 0]), [0.022, 0.012, 0.03], 0.006, Q_ID);
  m.rbox(BLACK, c, [0.036, 0.03, 0.032], 0.012, Q_ID);
  rect(m, FACE.x(gauge.COMPASS), add(c, [0, 0, 0.0322]), XV, YV, 0.026, 0.017);
  m.screw(SCREW_BLACK, add(c, [0.026, -0.022, 0.0322]), ZV, 0.0022, 1);
  m.screw(SCREW_BLACK, add(c, [-0.026, -0.022, 0.0322]), ZV, 0.0022, 2);
  placard(m, add(c, [0, -0.034, 0.033]), 0.02, 0.006, Q_ID);
end;

// ---------------------------------------------------------------- console

// The centre console's sloping face, as (z, y): from the panel's foot down to the floor.
function CON_TOP: TVec; begin result := [PANEL_Z + 0.005, -0.25]; end;
function CON_FOOT: TVec; begin result := [-0.86, FLOOR_Y]; end;
function CON_HW: Float; begin result := 0.075; end;

type
  TFaceAt = record
    p: TVec;
    rot: TQuat;
  end;

// A point on the console's face, x across, s from its top (0) to the floor (1); and the face's frame.
function conFace(x, s: Float): TFaceAt;
begin
  var ct := CON_TOP; var cf := CON_FOOT;
  var p: TVec := [ct[0] + (cf[0] - ct[0]) * s, ct[1] + (cf[1] - ct[1]) * s];
  var dl := Hypot2(cf[0] - ct[0], cf[1] - ct[1]);
  var d: TVec := [(cf[0] - ct[0]) / dl, (cf[1] - ct[1]) / dl];
  var up: TVec := [0, -d[1], -d[0]];
  var n := cross(XV, up);
  result.p := add([x, p[1], p[0]], scale(n, 0.0005));
  result.rot := qFromCols(XV, up, n);
end;

procedure console_(m: TMesh; b: TBuilder);
begin
  var col := PANEL_COL.pat(pat.PANEL);
  // The console: a wedge from behind the panel down to the floor.
  var outline: TVecArray := [V2(PANEL_Z - 0.25, -0.25), V2(CON_TOP[0], CON_TOP[1]), V2(CON_FOOT[0], CON_FOOT[1]), V2(PANEL_Z - 0.25, FLOOR_Y)];
  var none: TVecArrays := [];
  m.slab(col, outline, none, [-CON_HW, 0, 0], ZV, YV, CON_HW * 2);
  // The tunnel running aft between the seats, carpeted.
  m.rbox(CARPET.pat(pat.CARPET), [0, FLOOR_Y + 0.06, -0.52], [0.07, 0.06, 0.34], 0.02, Q_ID);

  // The throttle quadrant: two slots, the mixture lever (red) on the right.
  begin
    var fa := conFace(0, 0.2);
    var q := fa.p; var rot := fa.rot;
    m.rbox(BLACK, q, [0.058, 0.055, 0.002], 0.004, rot);
    for var x in [-0.025, 0.025] do m.rbox(mt(mat.BLACK, 0.004, 0.004, 0.004), add(q, qRotate(rot, [x, 0, 0.0012])), [0.0045, 0.042, 0.001], 0.001, rot);
    placard(m, add(q, qRotate(rot, [-0.048, 0.03, 0.0022])), 0.006, 0.012, rot);
    placard(m, add(q, qRotate(rot, [-0.048, -0.03, 0.0022])), 0.006, 0.012, rot);
    var n := qRotate(rot, ZV);
    var mx := add(q, qRotate(rot, [0.025, 0.02, 0]));
    var mixture := TMesh.Create;
    mixture.tube(CHROME, [sub(mx, scale(n, 0.02)), add(mx, scale(n, 0.075))], lambda (t: Float): Float => 0.0042, 10, false);
    mixture.lathe(RED.pat(pat.KNURL), add(mx, scale(n, 0.075)), n, [V2(0.0042, 0), V2(0.012, 0.004), V2(0.013, 0.016), V2(0.011, 0.02), V2(0, 0.021)], 18, true);
    var piece := b.add('mixture lever', G_FUSE, mixture, Anim.hinge(TDrive.Make(Input.Mixture, -0.5).offset(0.25)), mx, XV, -1);
    b.pieces[piece].hotspot := hot(scale(n, 0.086), 0.014, JNull, JNull, wheelOf('mixture_rich', 'mixture_lean'));
  end;
  // The fuel selector (main tank, wings, off) and the parking brake handle.
  begin
    var fa := conFace(0, 0.55);
    var fs := fa.p; var rot := fa.rot;
    var n := qRotate(rot, ZV);
    var up := qRotate(rot, YV);
    m.lathe(CHROME, fs, n, [V2(0.05, 0), V2(0.05, 0.003), V2(0.048, 0.004)], 32, false);
    m.disc(FACE.x(gauge.FUEL_SEL_MAIN), add(fs, scale(n, 0.0045)), n, up, 0.046, 32);
    var selector := TMesh.Create;
    selector.rbox(RED, add(add(fs, scale(n, 0.012)), scale(up, 0.014)), [0.008, 0.022, 0.007], 0.004, rot);
    var piece := b.add('tank selector', G_FUSE, selector, Anim.hinge(TDrive.Make(Input.FuelValve, -FRAC_PI_2_)), fs, n, -1);
    b.pieces[piece].hotspot := hot(add(scale(n, 0.012), scale(up, 0.02)), 0.021, 'fuel_valve', JNull, wheelOf('fuel_next', 'fuel_prev'));
    m.lathe(CHROME, add(fs, scale(n, 0.004)), n, [V2(0.008, 0), V2(0.008, 0.008), V2(0, 0.009)], 12, false);
  end;
  var pbAt: TVec;
  begin
    var fa := conFace(0.042, 0.7);
    var pb := fa.p; var rot := fa.rot;
    pbAt := pb;
    var n := qRotate(rot, ZV);
    var brake := TMesh.Create;
    brake.tube(CHROME, [sub(pb, scale(n, 0.01)), add(pb, scale(n, 0.03))], lambda (t: Float): Float => 0.0035, 8, false);
    brake.rbox(RED, add(pb, scale(n, 0.034)), [0.026, 0.0065, 0.0065], 0.005, rot);
    var piece := b.add('parking brake', G_FUSE, brake, Anim.slide(TDrive.Make(Input.ParkingBrake, 0.025), n), pb, n, -1);
    b.pieces[piece].hotspot := hot(scale(n, 0.034), 0.02, 'parking_brake', JNull, JNull);
  end;
  // DR400/180 handbook items 44 and 45: separate starter pushbutton and trim wheel.
  begin
    var fa := conFace(-0.045, 0.67);
    var start := fa.p; var rot := fa.rot;
    var normal := qRotate(rot, ZV);
    var button := TMesh.Create;
    button.lathe(BLACK, start, normal, [V2(0.01, 0), V2(0.01, 0.006), V2(0.008, 0.008), V2(0, 0.008)], 16, true);
    var piece := b.fixed('starter button', G_FUSE, button);
    b.pieces[piece].hotspot := hot(add(start, scale(normal, 0.008)), 0.012, JNull, 'starter', JNull);
    // (Rust labels the parking brake with the starter's frame, `rot` shadowed.)
    placard(m, add(pbAt, qRotate(rot, [0, 0.018, 0])), 0.02, 0.0045, rot);
  end;
  for var xy in [V2(-0.06, 0.06), V2(0.06, 0.06), V2(-0.06, -0.06), V2(0.06, -0.06)] do
  begin
    var fa := conFace(xy[0], 0.45 + xy[1] * 1.2);
    m.screw(SCREW_BLACK, fa.p, qRotate(fa.rot, ZV), 0.0025, xy[0] + xy[1] * 3);
  end;

  // The trim wheel's slot on the tunnel, with its nose-up / nose-down scale.
  var top := FLOOR_Y + 0.12;
  m.rbox(BLACK, [0, top + 0.001, -0.66], [0.016, 0.002, 0.08], 0.0015, Q_ID);
  m.rbox(mt(mat.PLASTIC, 0.45, 0.45, 0.43).pat(pat.PLACARD), [0.034, top + 0.001, -0.66], [0.012, 0.0004, 0.06], 0.0002, Q_ID);
  m.rbox(mt(mat.PAINT, 0.6, 0.05, 0.03), [0.034, top + 0.0013, -0.66], [0.012, 0.0004, 0.004], 0.0002, Q_ID);
  // The flap lever's quadrant: a slotted plate with three notches.
  for var dx in [-0.016, 0.016] do
  begin
    m.rbox(ALU, [dx, top + 0.035, -0.3], [0.0025, 0.035, 0.06], 0.002, Q_ID);
    for var k := 0 to 2 do
    begin
      var a := 0.05 + k * 0.3;
      var p: TVec := [dx * 1.18, top + 0.012 + 0.05 * Sin(a), -0.27 - 0.05 * Cos(a)];
      m.disc(BLACK, p, [sgn(dx), 0, 0], YV, 0.004, 10);
    end;
  end;
  placard(m, [0, top + 0.001, -0.39], 0.014, 0.0004, Q_ID);
end;

// ---------------------------------------------------------------- seats

// A seat's cushion and back: `c` the middle of the cushion, `half` its half width;
// the back leans back by `lean` from a hinge `backZ` behind the cushion's middle.
procedure seat(m: TMesh; const c: TVec; half, backZ, lean: Float; headrest: Boolean);
var
  tilt, rot: TQuat;
  hinge: TVec;

  function at(const p: TVec): TVec;
  begin
    result := add(c, qRotate(tilt, p));
  end;

  function bk(const p: TVec): TVec;
  begin
    result := add(hinge, qRotate(rot, p));
  end;

begin
  var cloth := CLOTH.pat(pat.SEAT);
  tilt := qRotX(0.1);
  m.rbox(cloth, at([0, 0.004, 0.01]), [half - 0.035, 0.045, 0.2], 0.03, tilt);
  for var s in [-1.0, 1.0] do m.rbox(VINYL, at([s * (half - 0.022), 0.012, 0]), [0.03, 0.052, 0.215], 0.026, tilt);
  m.rbox(VINYL, at([0, -0.004, -0.198]), [half, 0.05, 0.032], 0.03, tilt);
  m.rbox(VINYL, at([0, -0.05, 0]), [half - 0.005, 0.02, 0.2], 0.01, tilt);
  // The back.
  rot := qRotX(lean);
  hinge := add(c, [0, 0.03, backZ]);
  var h := 0.29;
  m.rbox(cloth, bk([0, h, 0]), [half - 0.035, h - 0.02, 0.045], 0.035, rot);
  for var s in [-1.0, 1.0] do m.rbox(VINYL, bk([s * (half - 0.022), h, -0.012]), [0.03, h, 0.058], 0.028, rot);
  m.rbox(VINYL, bk([0, 2 * h - 0.01, -0.004]), [half, 0.03, 0.055], 0.028, rot);
  m.rbox(VINYL, bk([0, h, 0.052]), [half - 0.004, h + 0.01, 0.012], 0.01, rot);
  if headrest then
  begin
    m.rbox(VINYL, bk([0, 2 * h + 0.11, -0.005]), [0.115, 0.065, 0.045], 0.035, rot);
    m.rbox(cloth, bk([0, 2 * h + 0.11, -0.048]), [0.085, 0.042, 0.004], 0.003, rot);
    for var dx in [-0.07, 0.07] do m.tube(CHROME, [bk([dx, 2 * h + 0.005, 0]), bk([dx, 2 * h + 0.05, 0])], lambda (t: Float): Float => 0.0045, 8, false);
  end;
end;

// The top of the seat cushion at (dx, dz) from its middle `c`.
function onCushion(const c: TVec; dx, dz: Float): TVec;
begin
  result := add(c, qRotate(qRotX(0.1), [dx, 0.05, dz]));
end;

procedure seats(m: TMesh);
begin
  var belt := STRAP_COL.pat(pat.WEBBING);
  for var xs in [-0.27, 0.27] do
  begin
    var c: TVec := [xs, FLOOR_Y + 0.11, -0.5];
    seat(m, c, 0.2, 0.23, 0.28, true);
    // The seat's frame on its two rails, and the adjuster bar under the front.
    for var dx in [-0.13, 0.13] do
    begin
      m.rbox(ALU, [xs + dx, FLOOR_Y + 0.006, -0.5], [0.012, 0.006, 0.33], 0.002, Q_ID);
      for var k := 0 to 21 do m.disc(BLACK, [xs + dx, FLOOR_Y + 0.0125, -0.8 + k * 0.028], YV, ZV, 0.004, 8);
      for var dz in [-0.68, -0.32] do m.tube(BLACK, [v3(xs + dx, FLOOR_Y + 0.012, dz), v3(xs + dx, c[1] - 0.06, dz + 0.02)], lambda (t: Float): Float => 0.011, 8, false);
    end;
    m.tube(CHROME, [v3(xs - 0.06, c[1] - 0.06, -0.7), v3(xs - 0.06, c[1] - 0.075, -0.745), v3(xs + 0.06, c[1] - 0.075, -0.745), v3(xs + 0.06, c[1] - 0.06, -0.7)], lambda (t: Float): Float => 0.0045, 6, false);
    // A three-point belt: the lap belt's halves on the cushion, the shoulder strap over the outboard shoulder.
    var so := sgn(xs);
    var buckle := add(onCushion(c, -so * 0.1, -0.02), [0, 0.004, 0]);
    strap(m, belt, add(onCushion(c, so * 0.2, 0.18), [0, 0.006, 0]), sub(buckle, [so * 0.03, 0, 0]), YV, 0.045, 0.003);
    strap(m, belt, add(onCushion(c, -so * 0.2, 0.17), [0, 0.006, 0]), add(buckle, [so * 0.02, 0, 0]), YV, 0.045, 0.003);
    m.rbox(CHROME, buckle, [0.03, 0.005, 0.022], 0.003, qRotY(0.3 * so));
    m.rbox(BLACK, add(buckle, [-so * 0.03, 0.002, 0]), [0.012, 0.006, 0.018], 0.004, qRotY(0.3 * so));
    var rot := qRotX(0.28);
    var hinge := add(c, [0, 0.03, 0.23]);
    var top := add(hinge, qRotate(rot, [so * 0.13, 0.58, -0.06]));
    var lowp := add(hinge, qRotate(rot, [-so * 0.1, 0.09, -0.052]));
    strap(m, belt, top, lowp, qRotate(rot, NEG_Z), 0.045, 0.003);
    strap(m, belt, top, add(hinge, qRotate(rot, [so * 0.14, 0.62, 0.07])), qRotate(rot, YV), 0.045, 0.003);
  end;
  // The rear bench: two places, a fold-down armrest between them.
  for var xs in [-0.235, 0.235] do
  begin
    var c: TVec := [xs, FLOOR_Y + 0.12, 0.42];
    seat(m, c, 0.205, 0.24, 0.22, false);
    var so := sgn(xs);
    var buckle := add(onCushion(c, -so * 0.09, 0.02), [0, 0.004, 0]);
    strap(m, belt, add(onCushion(c, so * 0.2, 0.17), [0, 0.006, 0]), buckle, YV, 0.045, 0.003);
    m.rbox(CHROME, buckle, [0.03, 0.005, 0.022], 0.003, Q_ID);
  end;
  m.rbox(VINYL, [0, FLOOR_Y + 0.33, 0.7], [0.03, 0.12, 0.05], 0.025, qRotX(0.22));
  m.rbox(TRIM_COL, [0, FLOOR_Y + 0.035, 0.42], [0.46, 0.035, 0.21], 0.015, Q_ID);
end;

// ---------------------------------------------------------------- odds and ends

// A headset and a checklist left on the right seat.
procedure extras(m: TMesh);
begin
  var c: TVec := [0.27, FLOOR_Y + 0.11, -0.5];
  var cup := mt(mat.PLASTIC, 0.06, 0.062, 0.068);
  var seal := mt(mat.FABRIC, 0.02, 0.02, 0.022);
  var ca := add(onCushion(c, -0.08, -0.08), [0, 0.004, 0]); var cb := add(onCushion(c, 0.08, -0.02), [0, 0.004, 0]);
  for var p in [ca, cb] do
  begin
    m.lathe(seal, p, YV, [V2(0, 0), V2(0.042, 0), V2(0.047, 0.008), V2(0.044, 0.016)], 22, false);
    m.lathe(cup, add(p, [0, 0.014, 0]), YV, [V2(0.043, 0), V2(0.045, 0.012), V2(0.04, 0.03), V2(0.026, 0.04), V2(0, 0.042)], 22, false);
    m.disc(mt(mat.PAINT, 0.5, 0.5, 0.5).pat(pat.PLACARD), add(p, [0, 0.0565, 0]), YV, ZV, 0.012, 14);
  end;
  var mid := scale(add(ca, cb), 0.5);
  var side := normalize(sub(cb, ca));
  var bw := neg(normalize(cross(YV, side)));
  var band: TVecArray := [];
  for var k := 0 to 16 do
  begin
    var a := (k / 16 - 0.5) * PI;
    band.Add(add(sum3(mid, scale(side, Sin(a) * 0.085), scale(bw, Cos(a) * 0.1)), [0, 0.03, 0]));
  end;
  m.tube(cup, band, lambda (t: Float): Float => 0.0055, 8, true);
  m.tube(seal, band.Copy(4, 13), lambda (t: Float): Float => 0.011, 10, true);
  var boom: TVecArray := [];
  for var d in [v3(0, 0.03, 0), v3(-0.03, 0.028, -0.04), v3(-0.04, 0.02, -0.1), v3(-0.025, 0.012, -0.14)] do boom.Add(add(ca, d));
  m.tube(BLACK, boom, lambda (t: Float): Float => 0.0022, 6, true);
  m.dome(seal, boom[boom.Length - 1], normalize([0.3, 0.2, -1]), 0.011, 0.016, 12, 0);
  var cord: TVecArray := [];
  for var d in [v3(0, 0.01, 0.03), v3(0.03, -0.003, 0.09), v3(-0.05, -0.004, 0.13), v3(-0.1, -0.004, 0.06), v3(-0.14, -0.01, 0), v3(-0.15, -0.07, -0.03), v3(-0.15, -0.16, -0.06)] do cord.Add(add(ca, d));
  m.tube(BLACK, cord, lambda (t: Float): Float => 0.0028, 6, true);
  // A laminated checklist beside it.
  var card := qMul(qRotX(0.1), qRotY(0.35));
  var cc := add(onCushion(c, 0.08, 0.12), [0, 0.0015, 0]);
  m.rbox(mt(mat.PLASTIC, 0.75, 0.74, 0.7).pat(pat.PLACARD), cc, [0.055, 0.0012, 0.08], 0.001, card);
  m.rbox(mt(mat.PLASTIC, 0.04, 0.12, 0.35), add(cc, qRotate(card, [0, 0.0006, -0.068])), [0.0545, 0.0008, 0.011], 0.0006, card);
end;

// ---------------------------------------------------------------- controls

procedure controls(b: TBuilder);
begin
  for var xs in [-0.27, 0.27] do
  begin
    // A stick each, on a gimbal at the floor: the ball turns fore and aft with
    // the elevator, and carries the stick, which leans with the ailerons.
    var pv: TVec := [xs, FLOOR_Y + 0.02, -0.8];
    var g := TMesh.Create;
    g.lathe(BLACK, pv, YV, [V2(0, -0.02), V2(0.02, -0.015), V2(0.026, 0), V2(0.02, 0.015), V2(0, 0.02)], 14, true);
    var gim := b.add('stick gimbal', G_FUSE, g, Anim.hinge(TDrive.Make(Input.Pitch, -0.22)), pv, XV, -1);
    var s := TMesh.Create;
    var bend := add(pv, [0, 0.34, 0]);
    var top := add(pv, [0, 0.43, 0.035]);
    s.tube(BLACK, [pv, add(pv, [0, 0.3, 0]), bend, add(pv, [0, 0.38, 0.012]), top], lambda (t: Float): Float => 0.0105, 12, false);
    // The grip: shaped for the fingers, a push-to-talk switch on its front.
    var ax := normalize([0, 1, 0.3]);
    s.lathe(KNOB.pat(pat.KNURL), sub(top, scale(ax, 0.01)), ax, [V2(0.012, 0), V2(0.0165, 0.012), V2(0.0175, 0.03), V2(0.0155, 0.045), V2(0.0175, 0.06), V2(0.0185, 0.08), V2(0.0175, 0.1), V2(0.013, 0.114), V2(0, 0.12)], 18, true);
    s.lathe(mt(mat.PLASTIC, 0.015, 0.015, 0.016), sub(top, scale(ax, 0.01)), ax, [V2(0.012, -0.006), V2(0.0125, 0), V2(0, 0)], 18, false);
    var ptt := add(add(top, scale(ax, 0.09)), [0, 0, -0.016]);
    s.rbox(RED, ptt, [0.006, 0.006, 0.004], 0.003, qRotX(-0.3));
    s.dome(BLACK, add(top, scale(ax, 0.11)), ax, 0.006, 0.004, 10, 0);
    b.add('stick', G_FUSE, s, Anim.hinge(TDrive.Make(Input.Roll, -0.3)), pv, ZV, gim);
    // A leather boot over the gimbal, and its trim ring on the floor.
    var s2 := TMesh.Create;
    s2.lathe(mt(mat.PLASTIC, 0.03, 0.028, 0.026), pv, YV, [V2(0.07, -0.015), V2(0.065, 0), V2(0.05, 0.022), V2(0.032, 0.04), V2(0.022, 0.055), V2(0.013, 0.075), V2(0.0115, 0.08)], 18, true);
    s2.lathe(ALU, sub(pv, [0, 0.014, 0]), YV, [V2(0.082, 0), V2(0.082, 0.004), V2(0.07, 0.006)], 24, false);
    b.fixed('stick boot', G_FUSE, s2);

    // The rudder pedals, hinged on a torque tube low on the heel board, toe brakes on top.
    var pz := -1.33;
    var py := floorY(pz) + 0.035;
    var tt := TMesh.Create;
    tt.tube(GREY, [v3(xs - 0.14, py, pz), v3(xs + 0.14, py, pz)], lambda (t: Float): Float => 0.011, 10, true);
    for var dx in [-0.135, 0.0, 0.135] do tt.rbox(GREY, [xs + dx, py - 0.016, pz], [0.012, 0.02, 0.018], 0.004, Q_ID);
    b.fixed('rudder bar', G_FUSE, tt);
    for var dx in [-0.085, 0.085] do
    begin
      var p := TMesh.Create;
      var pv2: TVec := [xs + dx, py, pz];
      var pc := add(pv2, [0, 0.13, 0.045]);
      p.tube(GREY, [pv2, sub(pc, [0, 0.03, 0])], lambda (t: Float): Float => 0.008, 8, true);
      var tilt := qRotX(-0.5);
      p.rbox(ALU, pc, [0.036, 0.062, 0.005], 0.004, tilt);
      for var k := 0 to 3 do p.rbox(RUBBER, add(pc, qRotate(tilt, [0, -0.045 + k * 0.028, 0.0055])), [0.03, 0.0045, 0.0015], 0.001, tilt);
      p.tube(BLACK, [add(pc, qRotate(tilt, [0, 0.02, -0.006])), add(pc, qRotate(tilt, [0, 0.03, -0.06]))], lambda (t: Float): Float => 0.008, 8, true);
      var sd := sgn(dx);
      var piece := b.add('pedal', G_FUSE, p, Anim.hinge2(TDrive.Make(Input.Yaw, -sd * 0.18), TDrive.Make(Input.Brake(Round(sd)), -0.14)), pv2, XV, -1);
      var hold := 'brake_right';
      if dx < 0 then hold := 'brake_left';
      b.pieces[piece].hotspot := hot(sub(pc, pv2), 0.038, JNull, hold, JNull);
    end;
  end;
  // The throttle, in the quadrant's left slot (forward for power).
  begin
    var t := TMesh.Create;
    var fa := conFace(-0.025, 0.2);
    var n := qRotate(fa.rot, ZV);
    var tp := sub(fa.p, scale(n, 0.05));
    t.tube(CHROME, [tp, add(tp, scale(n, 0.13))], lambda (tt: Float): Float => 0.0045, 10, false);
    t.lathe(KNOB, add(tp, scale(n, 0.13)), n, [V2(0.0045, 0), V2(0.014, 0.004), V2(0.019, 0.016), V2(0.018, 0.028), V2(0.01, 0.036), V2(0, 0.038)], 20, true);
    var piece := b.add('throttle', G_FUSE, t, Anim.hinge(TDrive.Make(Input.Throttle, -0.5).offset(0.25)), tp, XV, -1);
    b.pieces[piece].hotspot := hot(scale(n, 0.15), 0.021, JNull, JNull, wheelOf('throttle_up', 'throttle_down'));
  end;
  // The pitch trim wheel, half sunk in the tunnel.
  begin
    var w := TMesh.Create;
    var wc: TVec := [0, FLOOR_Y + 0.085, -0.66];
    w.lathe(mt(mat.PLASTIC, 0.06, 0.06, 0.062).pat(pat.KNURL), sub(wc, [0.009, 0, 0]), XV, [V2(0, 0), V2(0.062, 0), V2(0.067, 0.004), V2(0.067, 0.014), V2(0.062, 0.018), V2(0, 0.018)], 40, false);
    w.rbox(PAINT_WHITE, add(wc, [0, 0, -0.066]), [0.0092, 0.003, 0.0012], 0.0008, Q_ID);
    b.add('trim wheel', G_FUSE, w, Anim.hinge(TDrive.Make(Input.Trim, 18)), wc, XV, -1);
  end;
  // The flap lever between the seats, pulled up a notch at a time.
  begin
    var fl := TMesh.Create;
    var fp: TVec := [0, FLOOR_Y + 0.135, -0.27];
    var tip := add(fp, [0, 0.035, -0.24]);
    var d := normalize(sub(tip, fp));
    fl.rbox(CHROME, scale(add(fp, tip), 0.5), [0.006, 0.012, 0.13], 0.004, qRotX(ArcTan2(d[1], -d[2])));
    fl.tube(BLACK, [add(fp, scale(d, 0.15)), add(tip, scale(d, 0.02))], lambda (t: Float): Float => 0.013 + 0.002 * Sin(t * PI), 14, true);
    fl.lathe(RED, add(tip, scale(d, 0.02)), d, [V2(0.007, 0), V2(0.007, 0.006), V2(0, 0.008)], 12, true);
    var piece := b.add('flap lever', G_FUSE, fl, Anim.hinge(TDrive.Make(Input.FlapLever, 0.6)), fp, XV, -1);
    b.pieces[piece].hotspot := hot(sub(tip, fp), 0.022, JNull, JNull, wheelOf('flaps_up', 'flaps_down'));
  end;
end;

// ---------------------------------------------------------------- canopy

// How far the bubble slides open (m), and which way: forward, rising a little on its rails.
function SLIDE: Float; begin result := 0.58; end;
function slideDir: TVec; begin result := normalize([0, 0.17, -1]); end;
// The bubble's lines, a shade bigger than the windscreen's.
function GROW: Float; begin result := 1.01; end;

function bubblePt(z, u: Float): TVec;
begin
  var p := canopyPt(z, u);
  result := [p[0] * GROW, p[1] + (GROW - 1) * 0.5, p[2]];
end;

type
  TCanopyPtFn = function(z, u: Float): TVec;

// A bow across the canopy at station z, inside the glass: `w` wide, `d` deep.
procedure canopyBow(m: TMesh; mm: TMat; z, w, d: Float; pt: TCanopyPtFn);
begin
  var n := 48;
  var path: TVecArray := [];
  for var k := 0 to n do path.Add(pt(z, (k / n) * 2));
  var inward: TVecArray := [];
  for var k := 0 to n do inward.Add(normalize(cross(ZV, sub(path[Min(k + 1, n)], path[Max(k - 1, 0)]))));
  var zs: TVecArray := [];
  for var k := 0 to n do zs.Add(ZV);
  sweep(m, mm, path, zs, inward, rectProf(-w * 0.5, w * 0.5, d));
  // The rubber seal where the glass meets it, either side.
  for var a in [-w * 0.5 - 0.003, w * 0.5 + 0.003] do
  begin
    var p2: TVecArray := [];
    for var i := 0 to path.Length - 1 do p2.Add(add(add(path[i], [0, 0, a]), scale(inward[i], 0.002)));
    sweep(m, BLACK, p2, zs, inward, rectProf(-0.003, 0.003, 0.002));
  end;
end;

// A rail along the bubble's lower edge on side sx, from za to zb.
procedure edge(m: TMesh; mm: TMat; sx, za, zb, h, d: Float);
begin
  var n := 40;
  var u: Float := 2;
  if sx > 0 then u := 0;
  var path: TVecArray := [];
  for var k := 0 to n do path.Add(bubblePt(za + ((zb - za) * k) / n, u));
  var inward: TVecArray := [];
  var up: TVecArray := [];
  for var k := 0 to n do
  begin
    inward.Add([-sx, 0, 0]);
    up.Add(YV);
  end;
  sweep(m, mm, path, up, inward, rectProf(0, h, d));
end;

function canopyGlass(za, zb: Float; nz: Integer; grow: Float): TMesh;
begin
  var nu := 48;
  var rows: TSPRows := [];
  for var i := 0 to nz do
  begin
    var z := za + ((zb - za) * i) / nz;
    var row: TSPRow := [];
    for var k := 0 to nu do
    begin
      var p := canopyPt(z, (k / nu) * 2);
      p := [p[0] * grow, p[1] + (grow - 1) * 0.5, p[2]];
      row.Add(SP(p, z, p[0], 0));
    end;
    rows.Add(row);
  end;
  var g := TMesh.Create;
  g.grid(mt(mat.GLASS, 0, 0, 0), rows, false, false);
  result := g;
end;

function bowIn(u: Float): TVec;
begin
  var z := SCREEN_Z + 0.028;
  var p := bubblePt(z, u);
  var t := sub(bubblePt(z, u + 0.01), bubblePt(z, u - 0.01));
  result := add(p, scale(normalize(cross(ZV, t)), 0.022));
end;

function openAnim: TAnim;
begin
  result := Anim.slide(TDrive.Make(Input.Canopy, SLIDE), slideDir);
end;

procedure canopyBuild(b: TBuilder);
begin
  var z0 := CANOPY[0] - 0.02; var z1 := CANOPY[1] + 0.02;
  // The windscreen, fixed to the cowl deck, and the bubble behind it.
  var k := b.fixed('windscreen', G_FUSE, canopyGlass(z0, SCREEN_Z, 30, 1));
  b.pieces[k].glass := true;
  b.pieces[k].occluder := false;
  k := b.add('canopy', G_FUSE, canopyGlass(SCREEN_Z, z1, 64, GROW), openAnim, ZERO3, ZV, -1);
  b.pieces[k].glass := true;
  b.pieces[k].occluder := false;
  // The bubble's frame: front bow with the handle, rear bow, rails, a latch either side.
  var f := TMesh.Create;
  canopyBow(f, FRAME, SCREEN_Z + 0.028, 0.05, 0.022, bubblePt);
  canopyBow(f, FRAME, CANOPY[1] - 0.06, 0.04, 0.02, bubblePt);
  for var sx in [-1.0, 1.0] do
  begin
    edge(f, FRAME, sx, SCREEN_Z + 0.004, CANOPY[1] - 0.04, 0.03, 0.012);
    var u: Float := 2;
    if sx > 0 then u := 0;
    var base := add(sub(bubblePt(SCREEN_Z + 0.12, u), [sx * 0.012, 0, 0]), [0, 0.015, 0]);
    f.rbox(BLACK, sub(base, [sx * 0.006, 0, 0]), [0.006, 0.012, 0.018], 0.003, Q_ID);
    f.tube(BLACK, [sub(base, [sx * 0.01, 0, 0]), add(base, [-sx * 0.02, 0.005, 0.06])], lambda (t: Float): Float => 0.006 - 0.001 * t, 8, true);
    f.dome(BLACK, add(base, [-sx * 0.02, 0.005, 0.06]), ZV, 0.0065, 0.005, 10, 0);
  end;
  var h := bowIn(1);
  var hl: TVecArray := [sub(h, [0.065, 0, 0]), add(h, [-0.065, -0.03, 0.008]), add(h, [0.065, -0.03, 0.008]), add(h, [0.065, 0, 0])];
  f.tube(BLACK, hl, lambda (t: Float): Float => 0.0075, 10, true);
  for var p in [hl[0], hl[3]] do
  begin
    f.rbox(BLACK, p, [0.012, 0.004, 0.016], 0.003, Q_ID);
    f.screw(SCREW_BLACK, sub(p, [0, 0.004, 0]), NEG_Y, 0.0022, p[0]);
  end;
  var piece := b.add('canopy frame', G_FUSE, f, openAnim, ZERO3, ZV, -1);
  b.pieces[piece].hotspot := hot(scale(add(hl[1], hl[2]), 0.5), 0.034, 'canopy', JNull, JNull);
  // Fixed: the windscreen's top edge and the rails on the sills.
  var r := TMesh.Create;
  var arc: TVecArray := [];
  for var kk := 0 to 40 do arc.Add(add(canopyPt(SCREEN_Z - 0.004, kk / 20), [0, 0.002, 0]));
  r.tube(FRAME, arc, lambda (t: Float): Float => 0.006, 8, true);
  for var sx in [-1.0, 1.0] do
  begin
    var rail: TVecArray := [];
    for var kk := 0 to 30 do
    begin
      var z := z0 + ((z1 - z0) * kk) / 30;
      var s := sill(z);
      rail.Add([sx * (s[0] + 0.004), s[1] + 0.006, z]);
    end;
    r.tube(CHROME, rail, lambda (t: Float): Float => 0.007, 8, true);
  end;
  b.fixed('canopy rails', G_FUSE, r);
end;

// ---------------------------------------------------------------- what the eye sees

// Whether a look from `eye` along `d` (BODY frame, d unit length) ends on
// something in the cockpit (true) or goes out through the canopy (false).
function seesDr400(const eye, d: TVec): Boolean;
begin
  var e: TVec := [eye[0], eye[1], eye[2] - DZ];
  var t := 0.02;
  while t < 3.0 do
  begin
    var p: TVec := [e[0] + d[0] * t, e[1] + d[1] * t, e[2] + d[2] * t];
    if p[1] < FLOOR_Y + 0.01 then exit(true);
    if (p[2] < PANEL_Z + 0.01) and (p[1] < 0.13 + 0.6 * Max(PANEL_Z - p[2], 0)) then exit(true);
    if (p[2] < CANOPY[0]) or (p[2] > CANOPY[1]) then exit(p[1] < sec(p[2]).top);
    var s := sill(p[2]);
    if p[1] < s[1] then
    begin
      if Abs(p[0]) > innerX(p[2], p[1]) then exit(true);
    end else
    begin
      // Out through the glass.
      var top := canopyTop(p[2]);
      var u := Min(Max((p[1] - s[1]) / Max(top - s[1], 1e-3), 0), 1);
      if (p[1] > top) or (Abs(p[0]) > s[0] * Sqrt(Max(1 - u * u, 0))) then exit(false);
    end;
    t := t + 0.015 + t * 0.01;
  end;
  result := true;
end;

end.
