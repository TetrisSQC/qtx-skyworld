unit sw.aircraft.b747_model;

// 1:1 port of NativeJS/src/aircraft/b747_model.js
// Port of the Boeing 747-400's exterior: src/aircraft/b747/mod.rs (everything
// but SPEC, LIVERIES and the tests). A 747-400 with PW4056 engines built to
// Boeing's airport planning document (D6-58326-1 rev F): 70.67 m long,
// 64.44 m span, 19.4 m to the top of the fin, a 6.50 m wide fuselage with the
// upper deck in its hump. Numbers are copied verbatim.
//
// Body frame: the origin is the centre of gravity, 31.6 m behind the nose and
// 5.0 m above the ground with the aircraft at rest on its gear. Drawing
// positions are `d` (distance back from the nose) and `h` (height above the
// ground): `bz(d)`, `by(h)`.
//
// The interface holds what the flight deck (b747_deck), the spec and the
// build use (JS exports everything, as Rust's `use super::*`). The windows and
// gear wells are cut in the fragment shader with `window(p) < 0` and
// `well(p) < 0` (plane.wgsl window747 / well747; keep in step).
// Port notes: float constants are functions (CLAUDE.md); JS `null` results of
// fuseBottomY / wingBottomY are NaN here (test with IsNaNJS).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe;

type
  // The section at a body station (body frame heights).
  TB7Sec = record
    w, top, mid, bot, nt, nb: Float;
  end;

  TWipersFn = procedure(m: TMesh);

// Nose to the centre of gravity, and the ground to it (m).
function ZN: Float;
function YG: Float;
// Body z and y from drawing distance-from-nose and height-above-ground.
function bz(d: Float): Float;
function by(h: Float): Float;
function sec(z: Float): TB7Sec;
function secPt(const s: TB7Sec; th: Float): TVec;
function fusePt(z, th: Float): TVec;
function fuseN(z, th: Float): TVec;
function fuseTh(z, y: Float): Float;
function onSide(z, y, sx, off: Float): TVecArray;
function fuseBottomY(z, x: Float): Float;   // NaN outside
function wingBottomY(x, z: Float): Float;   // NaN outside
function skinBottom(z, x: Float): Float;

function SPAN: Float;
function wingSect(x: Float): TSect;
function wingFoil: TFoil;
function IB_FLAP: TVec;
function IB_AIL: TVec;
function OB_FLAP: TVec;
function OB_AIL: TVec;
function TANK: TVec;
function TYRE_R: Float;
function FIN_ROOT_H: Float;
function FIN_H: Float;
function STAB_SPAN: Float;
function EYE: TVec;
// m/s per knot (mod.rs KT).
function KT: Float;

// The flight deck windows (front view |x|, y) and the side windows.
function WSHIELD: TVecArray;
function WIN: TVecArray;
// Signed distance to the nearest window opening (negative inside), body frame.
function window(const p: TVec): Float;
// Signed distance to the gear wells (5 mm inside their walls).
function well(const p: TVec): Float;

// The model's parts (b747_build puts them together).
procedure fuselage(b: TBuilder; wipers: TWipersFn);
procedure flightDeck(b: TBuilder);
procedure wings(b: TBuilder);
procedure engines(b: TBuilder);
procedure tail(b: TBuilder);
procedure gear(b: TBuilder);
// The exterior's occlusion bake (Rust build(): vox 0.14, reach 14, 20 rays; 'fast' coarser).
procedure bakeExteriorAo(const pieces: TPieceArray; full: Boolean; progress: TAoProgressFn);

implementation

function FRAC_PI_2_: Float; begin result := PI / 2; end;
function XV: TVec; begin result := [1.0, 0.0, 0.0]; end;
function YV: TVec; begin result := [0.0, 1.0, 0.0]; end;
function ZV: TVec; begin result := [0.0, 0.0, 1.0]; end;
function NEG_Y: TVec; begin result := [0.0, -1.0, 0.0]; end;
function NEG_Z: TVec; begin result := [0.0, 0.0, -1.0]; end;
function ZERO3: TVec; begin result := [0.0, 0.0, 0.0]; end;
function Q_ID: TQuat; begin result := [0.0, 0.0, 0.0, 1.0]; end;

function sum3(const a, b, c: TVec): TVec; begin result := add(add(a, b), c); end;
function sum4(const a, b, c, d: TVec): TVec; begin result := add(add(add(a, b), c), d); end;

// f32::signum (+0 -> 1, -0 -> -1)
function sgn(v: Float): Float;
begin
  asm @result = (@v > 0 || Object.is(@v, 0) ? 1 : -1); end;
end;

function clampf(x, a, b: Float): Float; begin result := Min(Max(x, a), b); end;
function radf(d: Float): Float; begin result := (d * PI) / 180; end;

// Mesh::mirror_x and wind the triangles back (they turn inside out).
function mirrorWound(m: TMesh): TMesh;
begin
  var l := m.mirrorX;
  var t := 0;
  while t < l.idx.Length do
  begin
    var a := l.idx[t + 1];
    l.idx[t + 1] := l.idx[t + 2];
    l.idx[t + 2] := a;
    t := t + 3;
  end;
  result := l;
end;

function len2(const v: TVec): Float; begin result := Hypot2(v[0], v[1]); end;
function norm2(const v: TVec): TVec;
begin
  var l := len2(v);
  result := [v[0] / l, v[1] / l];
end;

function ZN: Float; begin result := 31.6; end;
function YG: Float; begin result := 5.0; end;
function bz(d: Float): Float; begin result := d - ZN; end;
function by(h: Float): Float; begin result := h - YG; end;

// ---------------------------------------------------------------- fuselage

var
  FFuse: TVecArray;

// Fuselage sections traced from the side, plan and front views: distance
// from the nose, half width, top, height of the widest point, bottom
// (heights above the ground), squareness of the upper and the lower half.
function FUSE: TVecArray;
begin
  if FFuse.Length = 0 then
    FFuse := [
      V7(0.00, 0.06, 5.36, 5.30, 5.24, 2.0, 2.0), V7(0.10, 0.33, 5.62, 5.30, 4.98, 2.0, 2.0),
      V7(0.25, 0.58, 5.96, 5.30, 4.71, 2.0, 2.0), V7(0.50, 0.86, 6.14, 5.30, 4.48, 2.0, 2.0),
      V7(0.75, 1.07, 6.33, 5.30, 4.33, 2.0, 2.0), V7(1.00, 1.22, 6.49, 5.30, 4.14, 2.0, 2.0),
      V7(1.50, 1.40, 6.77, 5.30, 3.92, 1.95, 2.0), V7(2.00, 1.54, 7.02, 5.30, 3.70, 1.9, 2.0),
      V7(2.50, 1.67, 7.30, 5.30, 3.51, 1.85, 2.0), V7(3.00, 1.81, 7.55, 5.30, 3.32, 1.8, 2.0),
      V7(3.50, 1.93, 7.80, 5.30, 3.17, 1.75, 2.0), V7(4.00, 2.03, 8.08, 5.30, 3.04, 1.7, 2.0),
      V7(5.00, 2.24, 8.86, 5.30, 2.79, 1.62, 2.0), V7(5.50, 2.37, 9.17, 5.30, 2.68, 1.62, 1.98),
      V7(6.00, 2.47, 9.43, 5.35, 2.60, 1.65, 1.96), V7(7.00, 2.61, 9.65, 5.45, 2.45, 1.72, 1.94),
      V7(8.00, 2.79, 9.80, 5.55, 2.32, 1.78, 1.92), V7(9.00, 2.91, 9.93, 5.62, 2.23, 1.82, 1.90),
      V7(10.0, 3.00, 9.99, 5.66, 2.14, 1.85, 1.88), V7(11.0, 3.09, 10.05, 5.70, 2.07, 1.88, 1.86),
      V7(12.0, 3.18, 10.05, 5.70, 2.01, 1.9, 1.85), V7(13.0, 3.22, 10.05, 5.70, 1.98, 1.9, 1.85),
      V7(14.0, 3.25, 10.05, 5.70, 1.95, 1.9, 1.85), V7(17.0, 3.25, 10.05, 5.70, 1.95, 1.9, 1.85),
      V7(20.0, 3.25, 10.05, 5.70, 1.92, 1.9, 2.6), V7(22.0, 3.25, 10.02, 5.70, 1.90, 1.9, 3.1),
      V7(23.0, 3.25, 9.96, 5.70, 1.89, 1.92, 3.2), V7(24.0, 3.25, 9.90, 5.70, 1.88, 1.94, 3.2),
      V7(25.0, 3.25, 9.83, 5.70, 1.88, 1.96, 3.2), V7(26.0, 3.25, 9.74, 5.70, 1.88, 1.98, 3.2),
      V7(27.0, 3.25, 9.62, 5.70, 1.88, 2.0, 3.2), V7(28.0, 3.25, 9.49, 5.70, 1.88, 2.03, 3.2),
      V7(29.0, 3.25, 9.34, 5.70, 1.88, 2.06, 3.2), V7(30.0, 3.25, 9.24, 5.70, 1.88, 2.08, 3.2),
      V7(31.0, 3.25, 9.21, 5.70, 1.88, 2.1, 3.2), V7(36.0, 3.25, 9.21, 5.70, 1.92, 2.1, 3.1),
      V7(38.0, 3.25, 9.21, 5.70, 2.00, 2.1, 2.6), V7(40.0, 3.25, 9.21, 5.70, 2.12, 2.1, 2.0),
      V7(42.0, 3.25, 9.21, 5.72, 2.16, 2.1, 1.85), V7(44.0, 3.25, 9.21, 5.75, 2.18, 2.1, 1.85),
      V7(46.0, 3.24, 9.21, 5.82, 2.25, 2.1, 1.85), V7(48.0, 3.19, 9.21, 5.98, 2.53, 2.1, 1.88),
      V7(50.0, 3.11, 9.21, 6.19, 2.97, 2.1, 1.9), V7(52.0, 3.01, 9.20, 6.40, 3.41, 2.1, 1.95),
      V7(54.0, 2.82, 9.20, 6.63, 3.85, 2.1, 2.0), V7(56.0, 2.57, 9.19, 6.86, 4.29, 2.1, 2.0),
      V7(58.0, 2.23, 9.17, 7.09, 4.69, 2.1, 2.0), V7(60.0, 1.84, 9.15, 7.34, 5.13, 2.1, 2.0),
      V7(62.0, 1.50, 9.12, 7.58, 5.57, 2.1, 2.0), V7(64.0, 1.14, 9.08, 7.83, 6.01, 2.1, 2.0),
      V7(66.0, 0.79, 9.03, 8.08, 6.44, 2.1, 2.0), V7(67.0, 0.62, 8.98, 8.16, 6.66, 2.1, 2.0),
      V7(68.0, 0.45, 8.92, 8.25, 6.88, 2.0, 2.0), V7(68.6, 0.32, 8.86, 8.35, 7.40, 2.0, 2.0),
      V7(69.0, 0.24, 8.85, 8.48, 7.95, 2.0, 2.0), V7(69.2, 0.20, 8.85, 8.55, 8.15, 2.0, 2.0),
      V7(69.4, 0.15, 8.84, 8.63, 8.35, 2.0, 2.0), V7(69.55, 0.11, 8.84, 8.70, 8.50, 2.0, 2.0),
      V7(69.7, 0.08, 8.83, 8.75, 8.62, 2.0, 2.0), V7(69.8, 0.05, 8.82, 8.78, 8.71, 2.0, 2.0),
      V7(69.86, 0.03, 8.82, 8.79, 8.76, 2.0, 2.0), V7(69.9, 0.01, 8.82, 8.80, 8.79, 2.0, 2.0)
    ];
  result := FFuse;
end;

// Fuselage from the nose tip to the APU exhaust (drawing distances).
function D_NOSE: Float; begin result := 0.0; end;
function D_TAIL: Float; begin result := 69.9; end;
// Where the radome, the flight deck section and the tail cone join the rest.
function D_RADOME: Float; begin result := 2.2; end;
function D_DECK: Float; begin result := 8.4; end;
function D_CONE: Float; begin result := 53.0; end;

// Monotone cubic through the table (no overshoot between stations).
function pchip(col: Integer; d: Float): Float;
var
  k: TVecArray;
  n: Integer;

  function h(i: Integer): Float;
  begin
    result := k[i + 1][0] - k[i][0];
  end;

  function dd(i: Integer): Float;
  begin
    result := (k[i + 1][col] - k[i][col]) / h(i);
  end;

  function slope(i: Integer): Float;
  begin
    if (i = 0) or (i = n - 1) then
    begin
      if i = 0 then exit(dd(0)) else exit(dd(n - 2));
    end;
    var a := dd(i - 1); var b := dd(i);
    if a * b <= 0 then exit(0);
    var w1 := 2 * h(i) + h(i - 1); var w2 := h(i) + 2 * h(i - 1);
    result := (w1 + w2) / (w1 / a + w2 / b);
  end;

begin
  k := FUSE;
  n := k.Length;
  if d <= k[0][0] then exit(k[0][col]);
  if d >= k[n - 1][0] then exit(k[n - 1][col]);
  var i := n - 2;
  for var j := 0 to n - 2 do
    if d < k[j + 1][0] then
    begin
      i := j;
      break;
    end;
  var t := (d - k[i][0]) / h(i);
  var y0 := k[i][col]; var y1 := k[i + 1][col]; var m0 := slope(i) * h(i); var m1 := slope(i + 1) * h(i);
  var t2 := t * t; var t3 := t2 * t;
  result := (2 * t3 - 3 * t2 + 1) * y0 + (t3 - 2 * t2 + t) * m0 + (-2 * t3 + 3 * t2) * y1 + (t3 - t2) * m1;
end;

function sec(z: Float): TB7Sec;
begin
  var d := z + ZN;
  result.w := pchip(1, d); result.top := by(pchip(2, d)); result.mid := by(pchip(3, d));
  result.bot := by(pchip(4, d)); result.nt := pchip(5, d); result.nb := pchip(6, d);
end;

function secPt(const s: TB7Sec; th: Float): TVec;

  function e(v, n: Float): Float;
  begin
    result := sgn(v) * Pow(Abs(v), 2 / n);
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

function fuseN(z, th: Float): TVec;
begin
  var e := 1e-3;
  var du := sub(fusePt(z + e, th), fusePt(z - e, th));
  var dv := sub(fusePt(z, th + e), fusePt(z, th - e));
  // (Down the right side as th grows, aft as z grows: their cross product points out.)
  result := normalize(cross(du, dv));
end;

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

function onSide(z, y, sx, off: Float): TVecArray;
begin
  var th := fuseTh(z, y);
  var p := fusePt(z, th); var n := fuseN(z, th);
  p[0] := p[0] * sx;
  n[0] := n[0] * sx;
  result := [add(p, scale(n, off)), n];
end;

function fuseBottomY(z, x: Float): Float;
begin
  var s := sec(z);
  if Abs(x) >= s.w * 0.999 then exit(NaN);
  x := Abs(x);
  var a := FRAC_PI_2_; var b: Float := PI;
  for var i := 0 to 29 do
  begin
    var m := (a + b) * 0.5;
    if secPt(s, m)[0] > x then a := m else b := m;
  end;
  result := secPt(s, (a + b) * 0.5)[1];
end;

// ---------------------------------------------------------------- wing

// Span station of the wing tip, where the winglet stands.
function SPAN: Float; begin result := 31.4; end;

// Leading and trailing edge positions (drawing distance from the nose) at a
// span station: 42 then 40 degrees of leading-edge sweep, and the trailing
// edge's inboard extension out to the kink at 13.4 m.
function leD(x: Float): Float;
begin
  if x < 21.0 then result := 18.06 + 0.906 * x else result := 37.086 + 0.841 * (x - 21.0);
end;

function teD(x: Float): Float;
begin
  if x < 13.4 then result := 34.93 + 0.315 * x else result := 39.151 + 0.58 * (x - 13.4);
end;

// Height above the ground of the wing's mean plane (about 5° of dihedral at rest).
function wingMidH(x: Float): Float;
begin
  if x < 15.0 then result := 3.72 + 0.1 * (x - 3.25) else result := 4.895 + 0.083 * (x - 15.0);
end;

// Thickness to chord: 13.4% at the root, 9.3% at the kink, 8% at the tip.
function wingTc(x: Float): Float;
begin
  if x <= 3.3 then exit(0.134);
  if x < 13.4 then exit(0.134 + ((RT(0.093) - 0.134) * (x - 3.3)) / 10.1);
  result := 0.093 + (RT(0.08) - 0.093) * Min((x - 13.4) / 18.2, 1);
end;

// Incidence: 2° at the root washing out to -1.5° at the tip.
function wingInc(x: Float): Float;
begin
  var d: Float;
  if x <= 3.3 then d := 2.0
  else if x < 13.4 then d := 2.0 - (1.5 * (x - 3.3)) / 10.1
  else d := 0.5 - 2.0 * Min((x - 13.4) / 18.2, 1);
  result := radf(d);
end;

function wingSect(x: Float): TSect;
begin
  x := Max(x, 0);
  var le := bz(leD(x));
  var c := teD(x) - leD(x);
  var incl := wingInc(x);
  var dih := 0.093;
  var ym := by(wingMidH(x));
  result := sect([x, ym + Sin(incl) * c * 0.5, le], c, [0, -Sin(incl), Cos(incl)], normalize([-dih, Cos(incl), Sin(incl)]), wingTc(x) / 0.134);
end;

function wingFoil: TFoil;
begin
  result := TFoil.Create(wingSect, 0.134, 0.018);
end;

// Control surfaces along the span: inboard flap, the inboard (all-speed)
// aileron behind the inboard engine, outboard flap, outboard (low-speed) aileron.
function IB_FLAP: TVec; begin result := [3.3, 10.95]; end;
function IB_AIL: TVec; begin result := [11.0, 13.35]; end;
function OB_FLAP: TVec; begin result := [13.4, 24.0]; end;
function OB_AIL: TVec; begin result := [24.05, 30.5]; end;
// The chord fraction each starts at.
function XF: TVec; begin result := [0.7, 0.76, 0.73, 0.77]; end;
function TANK: TVec; begin result := [3.3, 29.0]; end;
// Engines: span station, height of the centreline above the ground, inlet lip from the nose.
// (JS ENGINES: the name clashes with engines())
function ENGINE_POS: TVecArray; begin result := [v3(11.68, 2.5, 23.24), v3(21.0, 3.42, 32.41)]; end;

// Point and outward normal [p, n] on a foil.
function foilFrame(f: TFoil; s, xc, side: Float): TVecArray;
begin
  var p := f.pt(s, xc, side, -1);
  var ds := sub(f.pt(s + 0.01, xc, side, -1), f.pt(s - 0.01, xc, side, -1));
  var dx := sub(f.pt(s, xc + 0.002, side, -1), f.pt(s, Max(xc - 0.002, 0), side, -1));
  var n := normalize(scale(cross(ds, dx), side));
  result := [p, n];
end;

function wingBottomY(x, z: Float): Float;
begin
  x := Abs(x);
  if x > SPAN then exit(NaN);
  var k := wingSect(x);
  var xc := (z - k.le[2]) / k.c;
  if not ((xc >= 0) and (xc <= 1)) then exit(NaN);
  result := wingFoil.pt(x, xc, -1, -1)[1];
end;

function skinBottom(z, x: Float): Float;
begin
  var a := fuseBottomY(z, x); var b := wingBottomY(x, z);
  if (not IsNaNJS(a)) and (not IsNaNJS(b)) then exit(Min(a, b));
  if not IsNaNJS(a) then exit(a);
  if not IsNaNJS(b) then exit(b);
  result := sec(z).bot;
end;

// ---------------------------------------------------------------- openings

function WSHIELD: TVecArray;
begin
  result := [V2(0.13, 3.19), V2(1.05, 3.07), V2(1.12, 3.14), V2(0.84, 3.49), V2(0.13, 3.75)];
end;

function WIN: TVecArray;
begin
  result := [V4(0.0, 0.0, 0.0, 0.0), V4(5.3, 5.86, 0.3, 0.55), V4(5.98, 6.4, 0.36, 0.55)];
end;

function window(const p: TVec): Float;
begin
  var d := p[2] + ZN;
  if not ((d >= 3.9) and (d <= 6.7)) or (p[1] < 2.0) then exit(1.0);
  var best: Float := 1.0;
  if d < 5.45 then best := Max(sdPoly([Abs(p[0]), p[1]], WSHIELD) - 0.06, d - 5.26);
  var th := ArcTan2(Abs(p[0]), p[1] - 0.3);
  var wins := WIN;
  for var i := 1 to wins.Length - 1 do
  begin
    var w := wins[i];
    // A rounded box in metres: the angle scaled by the local radius.
    var r := 0.06;
    var qx := Abs(d - (w[0] + w[1]) * 0.5) - (w[1] - w[0]) * 0.5 + r;
    var qy := (Abs(th - (w[2] + w[3]) * 0.5) - (w[3] - w[2]) * 0.5) * 3.4 + r;
    best := Min(best, Hypot2(Max(qx, 0), Max(qy, 0)) + Min(Max(qx, qy), 0) - r);
  end;
  result := best;
end;

// Gear wells in the belly and the lower wing root, in plan (z, |x|).
function NOSE_WELL: TVec; begin result := [-27.35, -22.95, 0.0, 0.78]; end;
function WING_WELL: TVec; begin result := [-0.95, 0.45, 1.15, 4.0]; end;
function BODY_WELL: TVec; begin result := [0.15, 3.05, 1.05, 2.8]; end;
function BODY_SLOT: TVec; begin result := [3.0, 5.75, 1.6, 2.24]; end;
// The wing gear leg's slot: from its trunnion inboard to where the truck stows.
function WING_SLOT: TVecArray; begin result := [V2(0.85, 5.75), V2(-0.3, 2.75)]; end;
function WING_SLOT_W: Float; begin result := 0.36; end;

function sdBox(const p, b: TVec): Float;
begin
  var qx := Abs(p[0] - (b[0] + b[1]) * 0.5) - (b[1] - b[0]) * 0.5;
  var qy := Abs(p[1] - (b[2] + b[3]) * 0.5) - (b[3] - b[2]) * 0.5;
  result := Hypot2(Max(qx, 0), Max(qy, 0)) + Min(Max(qx, qy), 0);
end;

function sdSeg(const p, a, b: TVec): Float;
begin
  var pa: TVec := [p[0] - a[0], p[1] - a[1]]; var ba: TVec := [b[0] - a[0], b[1] - a[1]];
  var h := clampf((pa[0] * ba[0] + pa[1] * ba[1]) / (ba[0] * ba[0] + ba[1] * ba[1]), 0, 1);
  result := Hypot2(pa[0] - ba[0] * h, pa[1] - ba[1] * h);
end;

function well(const p: TVec): Float;
begin
  if p[1] > -1.2 then exit(1.0);
  var q: TVec := [p[2], Abs(p[0])];
  var nw := NOSE_WELL;
  var d := sdBox(q, [nw[0], nw[1], -nw[3], nw[3]]);
  d := Min(d, Min(sdBox(q, WING_WELL), Min(sdBox(q, BODY_WELL), sdBox(q, BODY_SLOT))));
  var ws := WING_SLOT;
  d := Min(d, sdSeg(q, ws[0], ws[1]) - WING_SLOT_W);
  result := d + 0.005;
end;

// ---------------------------------------------------------------- the gear

// Tyres: 49 x 19 on the mains, 49 x 17 on the nose (1.245 m across).
function TYRE_R: Float; begin result := 0.622; end;
// Nose gear: trunnion and axle (fully extended), the wheels either side.
function NOSE_PIVOT: TVec; begin result := [0.0, -1.5, -23.4]; end;
function NOSE_AXLE: TVec; begin result := [0.0, -4.53, -23.85]; end;
function NOSE_STOWED: TVec; begin result := [0.0, -1.35, -26.46]; end;
function NOSE_TRACK: Float; begin result := 0.44; end;
// Wing gear (right): trunnion, truck centre extended and stowed.
function WING_PIVOT: TVec; begin result := [5.62, -1.5, 0.72]; end;
function WING_AXLE: TVec; begin result := [5.5, -4.65, 0.22]; end;
function WING_STOWED: TVec; begin result := [2.58, -1.34, -0.24]; end;
// Body gear (right).
function BODY_PIVOT: TVec; begin result := [1.92, -1.4, 5.45]; end;
function BODY_AXLE: TVec; begin result := [1.92, -4.65, 3.29]; end;
function BODY_STOWED: TVec; begin result := [1.92, -1.4, 1.55]; end;
// Four-wheel trucks: 1.47 m between axles, 1.12 m between the tyres' centres;
// tilted 13° aft-down until weight comes on them.
function TRUCK_L: Float; begin result := 1.47; end;
function TRUCK_W: Float; begin result := 1.12; end;
function TILT: Float; begin result := 0.23; end;

type
  TStow = record
    axis: TVec;
    ang: Float;
  end;

// How far a gear leg turns to stow (rad) and about which axis.
function stow(const pivot, axle, stowed: TVec): TStow;
begin
  var a := normalize(sub(axle, pivot)); var b := normalize(sub(stowed, pivot));
  result.axis := normalize(cross(a, b));
  result.ang := ArcCos(clampf(dot(a, b), -1, 1));
end;

// The cockpit eye: the captain's seat.
function EYE: TVec; begin result := [-0.53, 3.4, -25.95]; end;

// ---------------------------------------------------------------- materials

var
  FMats: array of TMat;

function bmat(i: Integer): TMat;
begin
  if FMats.Length = 0 then
    FMats := [
      mt(mat.LIVERY, 0.45, 0.47, 0.5),   // GREY_SKIN
      mt(mat.SATIN, 0.17, 0.19, 0.17),   // WELL
      mt(mat.BLACK, 0.02, 0.02, 0.022),  // DARK
      mt(mat.SATIN, 0.62, 0.63, 0.64),   // LINER
      mt(mat.STEEL, 0.5, 0.5, 0.52),     // TITANIUM
      mt(mat.EXHAUST, 0.3, 0.28, 0.26),  // NOZZLE
      mt(mat.PAINT, 0.62, 0.63, 0.64),   // STRUT
      mt(mat.BLACK, 0.03, 0.03, 0.032),  // HOSE
      mt(mat.STEEL, 0.55, 0.56, 0.58)    // PIPE
    ];
  result := FMats[i];
end;

function SKIN: TMat; begin result := WHITE; end;
function GREY_SKIN: TMat; begin result := bmat(0); end;
function WELL_M: TMat; begin result := bmat(1); end;   // JS WELL (clashes with well())
function DARK: TMat; begin result := bmat(2); end;
function LINER: TMat; begin result := bmat(3); end;
function TITANIUM: TMat; begin result := bmat(4); end;
function NOZZLE: TMat; begin result := bmat(5); end;
function STRUT: TMat; begin result := bmat(6); end;
function HOSE: TMat; begin result := bmat(7); end;
function PIPE: TMat; begin result := bmat(8); end;

// A static discharger: a thin composite rod trailing aft from a trailing edge,
// its brush tip at the end.
procedure wick(m: TMesh; const at, dir: TVec);
begin
  var d := normalize(dir);
  m.rbox(mt(mat.SATIN, 0.5, 0.5, 0.5), add(at, scale(d, 0.01)), [0.012, 0.006, 0.03], 0.004, qArc(ZV, d));
  m.tube(DARK, [sub(at, scale(d, 0.02)), add(at, scale(d, 0.17))], lambda (t: Float): Float => 0.0065 * (1 - 0.45 * t), 6, true);
  m.tube(mt(mat.SATIN, 0.35, 0.35, 0.36), [add(at, scale(d, 0.17)), add(at, scale(d, 0.205))], lambda (t: Float): Float => 0.0022, 4, true);
end;

// ---------------------------------------------------------------- the model

procedure bakeExteriorAo(const pieces: TPieceArray; full: Boolean; progress: TAoProgressFn);
begin
  var cfg: TAoCfg;
  cfg.progress := progress;
  if full then cfg.vox := 0.14 else cfg.vox := 0.2;
  cfg.reach := 14.0;
  if full then cfg.rays := 20 else cfg.rays := 10;
  cfg.open := function (const q: TVec; p: Float): Boolean
    begin
      result := (window(q) < 0) or ((p <> pat.LINING) and (well(q) < 0));
    end;
  bakeAo(pieces, cfg);
end;

// The fuselage skin between two stations, both halves, with `pattern`.
function skinRows(d0, d1: Float; pattern: Integer; inset: Float; flip: Boolean; m: TMat): TMesh;
begin
  var ds: TFloatArray := [];
  var d := d0;
  while d < d1 - 1e-4 do
  begin
    ds.Add(d);
    if d < 1.0 then d := d + 0.05
    else if d < 8.0 then d := d + 0.15
    else if d > 66.0 then d := d + 0.08
    else d := d + 0.4;
  end;
  ds.Add(d1);
  var NT := 96;
  var rows: TSPRows := [];
  for var dd in ds do
  begin
    var z := bz(dd);
    var s := sec(z);
    var arc: Float := 0;
    var prev := secPt(s, 0);
    var row: TSPRow := [];
    for var k := 0 to NT do
    begin
      var th := (k / NT) * PI;
      var p := secPt(s, th);
      arc := arc + Hypot2(p[0] - prev[0], p[1] - prev[1]);
      prev := p;
      var q: TVec := [p[0], p[1], z];
      if inset <> 0 then q := sub(q, scale(fuseN(z, th), inset));
      row.Add(SP(q, z, arc, 0));
    end;
    rows.Add(row);
  end;
  var r := TMesh.Create;
  r.grid(m.pat(pattern), rows, false, flip);
  var l := mirrorWound(r);
  // The left half is the mirror image, its surface coordinate negative.
  var i := 1;
  while i < l.uv.Length do
  begin
    l.uv[i] := -l.uv[i];
    i := i + 2;
  end;
  r.append(l);
  result := r;
end;

procedure wells(body, deck: TMesh); forward;

procedure blade(m: TMesh; d: Float; up: Boolean; h: Float);
begin
  var z := bz(d);
  var s := sec(z);
  var y, dir: Float;
  if up then begin y := s.top; dir := 1; end else begin y := s.bot; dir := -1; end;
  var pts: TVecArray := [V2(-0.18, 0), V2(0.18, 0), V2(0.06, h * dir), V2(-0.04, h * dir)];
  var none: TVecArrays := [];
  m.slab(DARK, pts, none, [0.012, y, z], ZV, YV, 0.024);
end;

// The fuselage: radome, flight deck section (with deck.rs `wipers` on it),
// the body and the tail cone.
procedure fuselage(b: TBuilder; wipers: TWipersFn);
begin
  var radome := skinRows(D_NOSE, D_RADOME, pat.FUSE, 0, false, SKIN);
  var deck := skinRows(D_RADOME, D_DECK, pat.FUSE, 0, false, SKIN);
  var body := skinRows(D_DECK, D_CONE, pat.FUSE, 0, false, SKIN);
  var cone := skinRows(D_CONE, D_TAIL, pat.FUSE, 0, false, SKIN);
  var none: TVecArrays := [];
  // The APU exhaust at the very tip of the tail cone.
  begin
    var s := sec(bz(69.55));
    cone.disc(DARK, [0, s.mid, bz(69.6)], ZV, YV, 0.1, 16);
  end;

  // Gear wells: walls rising from the openings in the skin to their roofs.
  wells(body, deck);

  // Lights: red beacons on top behind the wing and under the belly, a white
  // light and a strobe on the tail cone.
  var beacon := mt(mat.LAMP, 0.9, 0.06, 0.03).x(lamp.BEACON);
  var top: TVec := [0, sec(bz(34.0)).top, bz(34.0)];
  body.lathe(beacon, top, YV, [V2(0.09, 0.0), V2(0.09, 0.04), V2(0.06, 0.11), V2(0.0, 0.13)], 16, true);
  var bot: TVec := [0, sec(bz(25.0)).bot, bz(25.0)];
  body.lathe(beacon, bot, NEG_Y, [V2(0.09, 0.0), V2(0.09, 0.04), V2(0.06, 0.11), V2(0.0, 0.13)], 16, true);
  var tl: TVec := [0, sec(bz(69.0)).mid, bz(69.0)];
  for var sx in [-1.0, 1.0] do
    cone.lathe(mt(mat.LAMP, 0.95, 0.95, 0.95).x(lamp.TAIL), add(tl, [sx * 0.23, 0.15, 0]), [sx, 0, 0.3], [V2(0.04, 0.0), V2(0.04, 0.02), V2(0.0, 0.04)], 10, true);
  cone.lathe(mt(mat.LAMP, 0.9, 0.9, 0.9).x(lamp.STROBE), add(tl, [0, 0.37, 0]), YV, [V2(0.035, 0.0), V2(0.035, 0.03), V2(0.0, 0.05)], 10, true);

  // Antennas: blades on the hump and the crown, under the belly; the satcom
  // fairing on top behind the hump.
  for var duh in [v3(14.0, 1, 0.32), v3(19.0, 1, 0.28), v3(39.0, 1, 0.3), v3(44.0, 1, 0.25), v3(20.0, 0, 0.22), v3(45.0, 0, 0.22), v3(12.0, 0, 0.16)] do
  begin
    var target := body;
    if duh[0] > D_CONE then target := cone;
    blade(target, duh[0], duh[1] <> 0, duh[2]);
  end;
  begin
    var z := bz(33.0);
    body.rbox(mt(mat.PAINT, 0.8, 0.8, 0.78), [0, sec(z).top + 0.05, z], [0.35, 0.1, 0.9], 0.09, Q_ID);
  end;
  // Pitot probes and the angle-of-attack vanes on the nose.
  for var sx in [-1.0, 1.0] do
  begin
    for var dy in [V2(3.6, -0.55), V2(4.0, -0.85)] do
    begin
      var pn := onSide(bz(dy[0]), dy[1], sx, 0);
      var p := pn[0]; var n := pn[1];
      deck.tube(ALU, [sub(p, scale(n, 0.02)), add(p, scale(n, 0.09)), sub(add(p, scale(n, 0.11)), scale(ZV, 0.16))], lambda (t: Float): Float => 0.012, 8, true);
    end;
    var pn := onSide(bz(4.5), -0.25, sx, 0);
    deck.slab(DARK, [V2(0, 0), V2(0.09, 0), V2(0.06, 0.06), V2(0, 0.06)], none, pn[0], ZV, pn[1], 0.01);
  end;
  // Drain masts under the belly, ahead of and behind the wing: small swept blades.
  for var d in [16.0, 47.0] do
  begin
    var z := bz(d);
    var y := sec(z).bot;
    var pts: TVecArray := [V2(-0.07, 0), V2(0.07, 0), V2(0.11, -0.15), V2(0.07, -0.16)];
    body.slab(mt(mat.PAINT, 0.7, 0.7, 0.69), pts, none, [0.012, y + 0.01, z], ZV, YV, 0.024);
    body.tube(DARK, [v3(0, y - 0.15, z + 0.08), v3(0, y - 0.16, z + 0.12)], lambda (t: Float): Float => 0.006, 6, true);
  end;
  // The total air temperature probe on the left of the nose, and an ice detector on the right.
  begin
    var pn := onSide(bz(6.3), -0.75, -1, 0);
    var p := pn[0]; var n := pn[1];
    deck.slab(ALU, [V2(-0.05, 0), V2(0.07, 0), V2(0.06, 0.09), V2(0, 0.1)], none, sub(p, scale(n, 0.01)), ZV, n, 0.014);
    deck.tube(ALU, [add(p, scale(n, 0.09)), add(add(p, scale(n, 0.1)), scale(ZV, 0.03))], lambda (t: Float): Float => 0.012, 8, true);
    pn := onSide(bz(6.6), -0.55, 1, 0);
    p := pn[0]; n := pn[1];
    deck.tube(ALU, [sub(p, scale(n, 0.01)), add(p, scale(n, 0.07)), add(add(p, scale(n, 0.08)), scale(ZV, 0.02))], lambda (t: Float): Float => 0.014 - 0.006 * t, 8, true);
  end;
  // Rows of fasteners round the radome joint.
  begin
    var zr := bz(D_RADOME) + 0.03;
    var s := sec(zr);
    for var k := 0 to 95 do
    begin
      var th := (k / 96) * TAU;
      var t, sx: Float;
      if th > PI then begin t := TAU - th; sx := -1; end else begin t := th; sx := 1; end;
      var q := secPt(s, t);
      var p: TVec := [q[0] * sx, q[1], zr];
      var fn := fuseN(zr, t);
      var n: TVec := [fn[0] * sx, fn[1], fn[2]];
      deck.screw(SCREW_PAINT, add(p, scale(n, 0.001)), n, 0.008, k);
    end;
  end;

  b.fixed('radome', G_PROP, radome);
  if Assigned(wipers) then wipers(deck);
  b.fixed('flight deck section', G_ENGINE, deck);
  b.fixed('fuselage', G_FUSE, body);
  var t := b.fixed('tail cone', G_TAIL, cone);
  b.role(t, Role.TailCone);
end;

// Wall from the skin up to `roof` along an outline in plan (z, x).
procedure wellWall(m: TMesh; const pts: TVecArray; roof: Float);
begin
  for var k := 0 to pts.Length - 1 do
  begin
    var a := pts[k]; var c := pts[(k + 1) mod pts.Length];
    var n := 10;
    var rows: TSPRows := [];
    for var i := 0 to n do
    begin
      var t := i / n;
      var z := a[0] + (c[0] - a[0]) * t; var x := a[1] + (c[1] - a[1]) * t;
      var ys := skinBottom(z, x) - 0.01;
      var yt := Max(roof, ys + 0.05);
      rows.Add([SP([x, ys, z], z, ys, 0), SP([x, yt, z], z, yt, 0)]);
    end;
    m.grid(WELL_M, rows, false, false);
  end;
end;

// A flat roof over a convex outline in plan (z, x), facing down.
procedure wellRoof(m: TMesh; const pts: TVecArray; roof: Float);
begin
  var ring: TVecArray := [];
  for var q in pts do ring.Add([q[1], Max(roof, skinBottom(q[0], q[1]) + 0.05), q[0]]);
  var c: TVec := [0.0, 0.0, 0.0];
  for var p in ring do c := add(c, p);
  c := scale(c, 1 / ring.Length);
  m.fan(WELL_M, c, ring, NEG_Y);
end;

function boxPts(const b: TVec): TVecArray;
begin
  result := [V2(b[0], b[2]), V2(b[1], b[2]), V2(b[1], b[3]), V2(b[0], b[3])];
end;

function reversed(const a: TVecArray): TVecArray;
begin
  result := [];
  for var i := a.Length - 1 downto 0 do result.Add(a[i]);
end;

procedure wells(body, deck: TMesh);
begin
  // The nose gear's, under the flight deck section.
  var nw := NOSE_WELL;
  var z0 := nw[0]; var z1 := nw[1]; var hw := nw[3];
  var nose: TVecArray := [V2(z0, -hw), V2(z1, -hw), V2(z1, hw), V2(z0, hw)];
  wellWall(deck, reversed(nose), -0.62);
  wellRoof(deck, nose, -0.62);
  var side := TMesh.Create;
  // Wing gear well and the slot its leg swings through; the body gear's.
  var ww := boxPts(WING_WELL);
  wellWall(side, reversed(ww), -0.6);
  wellRoof(side, ww, -0.6);
  var a := WING_SLOT[0]; var c := WING_SLOT[1];
  var d := norm2([c[0] - a[0], c[1] - a[1]]);
  var n: TVec := [-d[1] * WING_SLOT_W, d[0] * WING_SLOT_W];
  var slot: TVecArray := [V2(a[0] + n[0], a[1] + n[1]), V2(c[0] + n[0], c[1] + n[1]), V2(c[0] - n[0], c[1] - n[1]), V2(a[0] - n[0], a[1] - n[1])];
  wellWall(side, slot, -1.3);
  wellRoof(side, slot, -1.3);
  for var bx in [BODY_WELL, BODY_SLOT] do
  begin
    var p := boxPts(bx);
    wellWall(side, reversed(p), -1.2);
    wellRoof(side, p, -1.2);
  end;
  var l := mirrorWound(side);
  body.append(side);
  body.append(l);
end;

// The flight deck windows' glass (the deck itself is in b747_deck).
procedure flightDeck(b: TBuilder);
begin
  // The windows: a sheet just inside the skin over the whole window band.
  var g := TMesh.Create;
  var rows: TSPRows := [];
  for var i := 0 to 110 do
  begin
    var d := 3.9 + (2.65 * i) / 110;
    var z := bz(d);
    var s := sec(z);
    var row: TSPRow := [];
    for var j := 0 to 72 do
    begin
      var th := (0.9 * j) / 72;
      var p := secPt(s, th);
      var q := sub([p[0], p[1], z], scale(fuseN(z, th), 0.012));
      row.Add(SP(q, d, th, 0));
    end;
    rows.Add(row);
  end;
  g.grid(mt(mat.GLASS, 0.1, 0.1, 0.1), rows, false, false);
  g.append(mirrorWound(g));
  var k := b.fixed('windows', G_ENGINE, g);
  b.pieces[k].glass := true;
  b.pieces[k].occluder := false;
end;

// ---------------------------------------------------------------- wings

function one_(s: Float): Float; begin result := 1.0; end;
function zero_(s: Float): Float; begin result := 0.0; end;

// Flap track fairings ("canoes") under the wing: the front of each fixed,
// the back riding down with its flap.
procedure canoe(wf: TFoil; mFixed, mFlap: TMesh; s, xf: Float);
var
  k: TSect;

  function path(xc: Float): TVec;
  begin
    if xc <= 1 then result := wf.pt(s, xc, -1, -1)
    else result := add(wf.pt(s, 1, -1, -1), scale(k.cdir, (xc - 1) * k.c));
  end;

  // Deep and blunt, tapering to a point a fifth of a chord past the trailing edge.
  function r(xc: Float): Float;
  begin
    var t := clampf((xc - 0.45) / 0.77, 0, 1);
    result := 0.52 * Pow(Max(Sin(t * PI), 0), 0.4) * (1 - 0.3 * t);
  end;

  procedure sample(a, bb: Float; n: Integer; var pts: TVecArray; var rs: TFloatArray);
  begin
    pts := []; rs := [];
    for var i := 0 to n do
    begin
      var x := a + ((bb - a) * i) / n;
      pts.Add(sub(path(x), scale(k.up, r(x) * 0.55)));
      rs.Add(Max(r(x), 0.02));
    end;
  end;

begin
  k := wf.at(s);
  var p1: TVecArray; var r1: TFloatArray;
  sample(0.45, xf, 12, p1, r1);
  mFixed.tube(GREY_SKIN, p1, lambda (t: Float): Float => r1[Min(Round(MathRound(t * 12)), 12)], 14, false);
  var p2: TVecArray; var r2: TFloatArray;
  sample(xf, 1.22, 12, p2, r2);
  mFlap.tube(GREY_SKIN, p2, lambda (t: Float): Float => r2[Min(Round(MathRound(t * 12)), 12)], 14, true);
end;

procedure wings(b: TBuilder);
begin
  var f := wingFoil;
  var skin := GREY_SKIN.pat(pat.WING);
  var ctrl := GREY_SKIN.pat(pat.CTRL);
  var w := TMesh.Create;
  var xfs := XF;
  // Skin, leaving the trailing edge where the flaps and ailerons are.
  var spans: TVecArray := [v3(0.0, IB_FLAP[0], 1.0), v3(IB_FLAP[0], IB_FLAP[1], xfs[0]), v3(IB_FLAP[1], IB_AIL[0], 1.0),
    v3(IB_AIL[0], IB_AIL[1], xfs[1]), v3(IB_AIL[1], OB_FLAP[0], 1.0), v3(OB_FLAP[0], OB_FLAP[1], xfs[2]),
    v3(OB_FLAP[1], OB_AIL[0], 1.0), v3(OB_AIL[0], OB_AIL[1], xfs[3]), v3(OB_AIL[1], SPAN, 1.0)];
  for var sp in spans do
  begin
    var s0 := sp[0]; var s1 := sp[1]; var x1 := sp[2];
    var ns := Max(Ceil((s1 - s0) * 2.5), 1);
    f.skin(w, skin, s0, s1, ns, zero_, lambda (q: Float): Float => x1, 34, false);
    if x1 < 1.0 then
    begin
      f.web(w, WELL_M, s0, s1, ns, lambda (q: Float): Float => x1);
      f.cap(w, WELL_M, s0, x1, 1.0, false);
      f.cap(w, WELL_M, s1, x1, 1.0, false);
    end;
  end;
  f.cap(w, skin, SPAN, 0.0, 1.0, false);
  // Landing lights in the leading edge at the root (two each side).
  for var s0 in [3.9, 4.6] do
  begin
    var lens := mt(mat.LAMP, 0.95, 0.92, 0.85).x(lamp.LANDING);
    w.patch(lens, 8, 10, false, function (a, bb: Float): TSP
      begin
        var s := s0 + (a - 0.5) * 0.5;
        var side: Float := -1;
        if bb < 0.5 then side := 1;
        var xc := Abs(bb - 0.5) * 2 * 0.012;
        var pn := foilFrame(f, s, Max(xc, 0.0004), side);
        result := SP(add(pn[0], scale(pn[1], 0.006)), (a - 0.5) * 2, (bb - 0.5) * 2, 0);
      end);
  end;
  // Fuel vents and the overwing fuelling-panel dots of paint; fasteners along the spars.
  for var k := 0 to 89 do
  begin
    var s := 3.5 + k * 0.31;
    if s > SPAN - 0.4 then break;
    for var side in [1.0, -1.0] do
    begin
      var pn := foilFrame(f, s, 0.13, side);
      w.screw(SCREW_PAINT, add(pn[0], scale(pn[1], 0.001)), pn[1], 0.011, s * 7 + side);
    end;
  end;
  for var sxc in [V2(6.0, 0.4), V2(9.0, 0.42), V2(15.0, 0.4), V2(18.5, 0.41), V2(25.0, 0.4), V2(28.5, 0.42)] do
  begin
    var pn := foilFrame(f, sxc[0], sxc[1], -1);
    inspectionPlate(w, add(pn[0], scale(pn[1], 0.003)), pn[1], ZV, 0.13, 8);
  end;

  // Flaps: triple-slotted, running back and down on their tracks (a hinge
  // well below the wing gives the motion).
  for var fi := 0 to 1 do
  begin
    var span: TVec; var xf: Float; var name: array of String; var tracks: TFloatArray;
    if fi = 0 then begin span := IB_FLAP; xf := xfs[0]; name := ['left inboard flap', 'right inboard flap']; tracks := [5.8, 9.6]; end
    else begin span := OB_FLAP; xf := xfs[2]; name := ['left outboard flap', 'right outboard flap']; tracks := [16.0, 22.5]; end;
    var fl := TMesh.Create;
    var s0 := span[0] + 0.03; var s1 := span[1] - 0.03;
    var ns := Ceil((s1 - s0) * 2);
    f.skin(fl, ctrl, s0, s1, ns, lambda (q: Float): Float => xf + 0.004, one_, 16, true);
    f.cap(fl, ctrl, s0, xf + 0.004, 1.0, true);
    f.cap(fl, ctrl, s1, xf + 0.004, 1.0, true);
    // The vane slots: dark lines across the flap's upper surface.
    for var xs in [xf + 0.07, xf + 0.17] do
      fl.patch(DARK, ns, 1, false, function (a, bb: Float): TSP
        begin
          var s := s0 + (s1 - s0) * a;
          var pn := foilFrame(f, s, xs + bb * 0.006, 1);
          result := SP(add(pn[0], scale(pn[1], 0.004)), s, bb, 0);
        end);
    for var t in tracks do canoe(f, w, fl, t, xf);
    var sm := (s0 + s1) * 0.5;
    var k := wingSect(sm);
    var axis := normalize(sub(f.pt(s1, xf, 0, -1), f.pt(s0, xf, 0, -1)));
    var pivot := sub(f.pt(sm, xf + 0.05, -1, -1), scale(k.up, 0.11 * k.c));
    var lr := b.pair(name, [G_LWING, G_RWING], fl,
      function (side: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Flaps, radf(30))); end, pivot, axis);
    b.role(lr.l, Role.Flap(0)).role(lr.r, Role.Flap(1));
  end;
  // A fairing under each engine pylon's back end, and the outboard canoe.
  for var e in ENGINE_POS do canoe(f, w, TMesh.Create, e[0], 0.95);
  canoe(f, w, TMesh.Create, 27.5, 0.98);

  // Ailerons.
  for var ai := 0 to 1 do
  begin
    var span: TVec; var xf: Float; var name: array of String;
    if ai = 0 then begin span := IB_AIL; xf := xfs[1]; name := ['left inboard aileron', 'right inboard aileron']; end
    else begin span := OB_AIL; xf := xfs[3]; name := ['left outboard aileron', 'right outboard aileron']; end;
    var al := TMesh.Create;
    var s0 := span[0] + 0.02; var s1 := span[1] - 0.02;
    var ns := Ceil((s1 - s0) * 2);
    f.skin(al, ctrl, s0, s1, ns, lambda (q: Float): Float => xf + 0.005, one_, 14, true);
    f.cap(al, ctrl, s0, xf + 0.005, 1.0, true);
    f.cap(al, ctrl, s1, xf + 0.005, 1.0, true);
    if ai = 1 then
    begin
      for var k := 0 to 3 do
      begin
        var s := s0 + 0.5 + (k * (s1 - s0 - 1.0)) / 3;
        wick(al, f.pt(s, 1, 0, -1), wingSect(s).cdir);
      end;
    end else
    begin
      var s := (s0 + s1) * 0.5;
      wick(al, f.pt(s, 1, 0, -1), wingSect(s).cdir);
    end;
    var axis := normalize(sub(f.pt(s1, xf + 0.02, 0, -1), f.pt(s0, xf + 0.02, 0, -1)));
    var pivot := f.pt((s0 + s1) * 0.5, xf + 0.02, 0, -1);
    var lr := b.pair(name, [G_LWING, G_RWING], al,
      function (side: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Aileron(side), 0.35)); end, pivot, axis);
    b.role(lr.l, Role.Aileron(0)).role(lr.r, Role.Aileron(1));
  end;

  // Spoilers: six panels on each upper surface, ahead of the flaps; they
  // rise on the wing going down, as speedbrakes, and all of them on landing.
  var spoilers: TVecArray := [v3(4.2, 7.4, xfs[0]), v3(7.4, 10.6, xfs[0]), v3(13.6, 16.1, xfs[2]), v3(16.1, 18.6, xfs[2]), v3(18.6, 21.1, xfs[2]), v3(21.1, 23.6, xfs[2])];
  for var k := 0 to spoilers.Length - 1 do
  begin
    var s0 := spoilers[k][0]; var s1 := spoilers[k][1]; var xf := spoilers[k][2];
    var spm := TMesh.Create;
    var x0 := 0.585; var x1 := xf - 0.003;
    spm.patch(skin, 10, 6, false, function (a, c: Float): TSP
      begin
        var s := s0 + (s1 - s0) * a;
        var pn := foilFrame(f, s, x0 + (x1 - x0) * c, 1);
        result := SP(add(pn[0], scale(pn[1], 0.009)), s, (x0 + (x1 - x0) * c) * wingSect(s).c, 0);
      end);
    spm.patch(WELL_M, 10, 6, true, function (a, c: Float): TSP
      begin
        var s := s0 + (s1 - s0) * a;
        var pn := foilFrame(f, s, x0 + (x1 - x0) * c, 1);
        result := SP(add(pn[0], scale(pn[1], 0.003)), s, c, 0);
      end);
    var axis := normalize(sub(f.pt(s1, x0, 1, -1), f.pt(s0, x0, 1, -1)));
    var pivot := f.pt((s0 + s1) * 0.5, x0, 1, -1);
    b.pair(['left spoiler ' + IntToStr(k + 1), 'right spoiler ' + IntToStr(k + 1)], [G_LWING, G_RWING], spm,
      function (side: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Spoiler(side), -0.95)); end, pivot, axis);
  end;

  // Leading-edge Krueger flaps under the leading edge: three inboard, the
  // variable-camber ones outboard; they swing down and forward.
  var kruegers: TVecArray := [V2(4.0, 6.3), V2(6.3, 8.6), V2(8.6, 10.9), V2(12.3, 14.4), V2(14.4, 16.4), V2(16.4, 18.4), V2(18.4, 20.4),
    V2(21.6, 23.4), V2(23.4, 25.2), V2(25.2, 27.0), V2(27.0, 28.8), V2(28.8, 30.6)];
  for var k := 0 to kruegers.Length - 1 do
  begin
    var s0 := kruegers[k][0]; var s1 := kruegers[k][1];
    var kr := TMesh.Create;
    var x0 := 0.006; var x1 := 0.115;
    kr.patch(ALU, 8, 5, true, function (a, c: Float): TSP
      begin
        var s := s0 + (s1 - s0) * a;
        var pn := foilFrame(f, s, x0 + (x1 - x0) * c, -1);
        result := SP(add(pn[0], scale(pn[1], 0.008)), s, c, 0.2);
      end);
    kr.patch(WELL_M, 8, 5, false, function (a, c: Float): TSP
      begin
        var s := s0 + (s1 - s0) * a;
        var pn := foilFrame(f, s, x0 + (x1 - x0) * c, -1);
        result := SP(add(pn[0], scale(pn[1], 0.003)), s, c, 0);
      end);
    var axis := normalize(sub(f.pt(s1, x0, -1, -1), f.pt(s0, x0, -1, -1)));
    var pivot := f.pt((s0 + s1) * 0.5, x0, -1, -1);
    b.pair(['left krueger ' + IntToStr(k + 1), 'right krueger ' + IntToStr(k + 1)], [G_LWING, G_RWING], kr,
      function (side: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Slats, 2.1)); end, pivot, axis);
  end;

  // Winglet: 1.8 m tall, canted out 25°, its leading edge swept 62°.
  var cant := radf(25);
  var root := wingSect(SPAN);
  var spanDir: TVec := [Sin(cant), Cos(cant), 0];
  var wl := TFoil.Create(function (s: Float): TSect
    begin
      var u := clampf(s / 1.83, 0, 1);
      var c := root.c + (1.25 - root.c) * u;
      var le := add(add(root.le, scale(spanDir, s)), scale(ZV, Max(s, 0) * Tan(radf(62))));
      var tf := 1.0;
      var cc := c;
      if s > 1.72 then
      begin
        var v := Min((s - 1.72) / 0.11, 1);
        var k := 1 - Sqrt(Max(1 - v * v, 0));
        le := add(le, scale(ZV, c * 0.2 * k));
        cc := cc - c * 0.3 * k;
        tf := Sqrt(Max(1 - v * v, 0.05));
      end;
      result := sect(le, cc, ZV, [Cos(cant), -Sin(cant), 0], tf);
    end, 0.09, 0.0);
  var tip := TMesh.Create;
  wl.skin(tip, GREY_SKIN.pat(pat.TAIL), -0.25, 1.83, 16, zero_, one_, 20, false);
  // Lights at the tip: the green navigation light ahead of the winglet,
  // a strobe beside it, and the white tail light at its trailing edge.
  begin
    var p := foilFrame(f, SPAN - 0.12, 0.02, 0)[0];
    tip.lathe(mt(mat.LAMP, 0.1, 0.9, 0.2).x(lamp.NAV_GREEN), add(p, [0, 0, -0.06]), [0.5, 0, -0.86], [V2(0.07, 0.0), V2(0.07, 0.04), V2(0.05, 0.1), V2(0.0, 0.12)], 16, true);
    tip.lathe(mt(mat.LAMP, 0.9, 0.9, 0.9).x(lamp.STROBE), add(p, [0.05, 0.08, 0.12]), XV, [V2(0.05, 0.0), V2(0.05, 0.05), V2(0.0, 0.08)], 12, true);
    var te := wl.pt(0.15, 1, 0, -1);
    tip.lathe(mt(mat.LAMP, 0.95, 0.95, 0.95).x(lamp.TAIL), te, ZV, [V2(0.04, 0.0), V2(0.04, 0.03), V2(0.0, 0.05)], 10, true);
  end;
  // Static dischargers on the winglet's trailing edge.
  for var s in [0.55, 1.1, 1.6] do wick(tip, wl.pt(s, 1, 0, -1), ZV);
  w.append(tip);
  // Static dischargers on the wing tip's trailing edge, the fuel jettison
  // nozzle beside them.
  for var s in [30.75, 31.15] do wick(w, f.pt(s, 1, 0, -1), wingSect(s).cdir);
  begin
    var jp := f.pt(30.6, 0.95, -1, -1);
    var cd := wingSect(30.6).cdir;
    w.tube(ALU, [add(jp, scale(YV, 0.03)), sub(add(jp, scale(cd, 0.32)), scale(YV, 0.02))], lambda (t: Float): Float => 0.028 - 0.008 * t, 10, true);
    w.disc(DARK, sub(add(jp, scale(cd, 0.322)), scale(YV, 0.02)), cd, YV, 0.018, 10);
  end;
  // A row of vortex generators along the outboard wing, ahead of the ailerons.
  begin
    var k := 0;
    var s := 21.8;
    var none: TVecArrays := [];
    while s < 30.2 do
    begin
      var pn := foilFrame(f, s, 0.1, 1);
      var p := pn[0]; var n := pn[1];
      var fwd := neg(wingSect(s).cdir);
      var tw: Float := -0.26;
      if k mod 2 = 0 then tw := 0.26;
      var ax := qRotate(qAxisAngle(n, tw), fwd);
      var side := normalize(cross(n, ax));
      var pts: TVecArray := [V2(-0.05, 0), V2(0.05, 0), V2(-0.03, 0.045), V2(-0.05, 0.045)];
      w.slab(GREY_SKIN, pts, none, add(sub(p, scale(n, 0.004)), scale(side, 0.0015)), ax, n, 0.003);
      s := s + 0.42;
      k := k + 1;
    end;
  end;

  var lw := mirrorWound(w);
  // The left wing's tip light is red.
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
  // Spars and ribs for the stump when a wing breaks.
  var ws := TMesh.Create;
  var ribs: TVecArray := [];
  begin
    var s := 3.4;
    while s < SPAN - 0.3 do
    begin
      var &to: Float := 1.0;
      for var q in spans do
        if (s >= q[0]) and (s < q[1]) then begin &to := q[2]; break; end;
      &to := &to - 0.03;
      ribs.Add([s, 0.03, Min(&to, 0.97)]);
      s := s + 0.9;
    end;
  end;
  structure(f, ws, 2.0, SPAN - 0.3, [0.15, 0.62], ribs);
  var lws := mirrorWound(ws);
  var l := b.fixed('left wing structure', G_LWING, lws);
  var r := b.fixed('right wing structure', G_RWING, ws);
  b.role(l, Role.WingStructure(0)).role(r, Role.WingStructure(1));
end;

// ---------------------------------------------------------------- engines

type
  TEngineParts = record
    m, rev, fan: TMesh;
    c: TVec;
  end;

// One PW4056 in its nacelle with its pylon (right side), lip at `lip`: the
// nacelle, the reverser sleeve that slides back, and the fan that turns.
function engine(const e: TVec; f: TFoil): TEngineParts;
begin
  var c: TVec := [e[0], by(e[1]), bz(e[2])];
  var ax := ZV;
  var cowl := SKIN.pat(pat.NACELLE);
  var m := TMesh.Create;
  // Inlet: the acoustic liner inside, the polished lip, the fan cowl outside.
  m.lathe(LINER, c, ax, [V2(1.195, 1.3), V2(1.19, 1.0), V2(1.16, 0.6), V2(1.1, 0.22), V2(1.088, 0.12)], 48, true);
  m.lathe(mt(mat.ALU, 0.8, 0.81, 0.83), c, ax, [V2(1.088, 0.12), V2(1.1, 0.035), V2(1.135, 0.004), V2(1.18, 0.0), V2(1.225, 0.025), V2(1.255, 0.09), V2(1.27, 0.2)], 48, true);
  m.lathe(cowl, c, ax, [V2(1.27, 0.2), V2(1.285, 0.45), V2(1.292, 0.9), V2(1.292, 1.9)], 48, true);
  // Behind the fan: the dark duct and the core's intake.
  m.disc(DARK, add(c, scale(ax, 1.48)), NEG_Z, YV, 1.19, 40);
  // The core's splitter lip, and the ring of outlet guide vanes behind the fan.
  m.lathe(mt(mat.ALU, 0.6, 0.61, 0.63), c, ax, [V2(0.7, 1.47), V2(0.68, 1.4), V2(0.655, 1.385), V2(0.63, 1.4), V2(0.62, 1.47)], 40, true);
  var ogv := mt(mat.SATIN, 0.22, 0.22, 0.23);
  for var k := 0 to 43 do
  begin
    var a := ((k + 0.5) / 44) * TAU;
    var rot := qRotZ(a);
    var radial := qRotate(rot, YV); var tang := qRotate(rot, [-1.0, 0.0, 0.0]);
    // Cambered to turn the swirl back to axial: leading edge angled with the flow.
    for var fo := 0 to 1 do
    begin
      var flip := fo = 1;
      var off: Float := 0.004;
      if flip then off := -0.004;
      m.patch(ogv, 2, 4, flip, function (u, v: Float): TSP
        begin
          var r := 0.7 + (RT(1.185) - 0.7) * u;
          var z := 1.28 + 0.14 * v;
          var sw := 0.05 * (1 - v) * (1 - v);
          result := SP(sum4(c, scale(radial, r), scale(tang, sw + off), scale(ax, z)), r, z, 0);
        end);
    end;
  end;
  // The reverser cascades the sleeve uncovers, and the fan duct's inner wall.
  m.lathe(DARK, c, ax, [V2(1.27, 1.88), V2(1.27, 2.5)], 48, false);
  m.lathe(mt(mat.SATIN, 0.15, 0.15, 0.16), c, ax, [V2(1.15, 2.95), V2(1.17, 2.2), V2(1.19, 1.48)], 48, true);
  // Core cowl, primary nozzle and plug.
  m.lathe(mt(mat.SATIN, 0.42, 0.43, 0.45), c, ax, [V2(0.62, 1.5), V2(0.86, 2.2), V2(0.88, 2.97), V2(0.82, 3.8), V2(0.7, 4.8), V2(0.56, 5.94)], 40, true);
  m.lathe(NOZZLE, c, ax, [V2(0.56, 5.94), V2(0.53, 5.96), V2(0.5, 5.8)], 40, false);
  m.lathe(NOZZLE, c, ax, [V2(0.47, 5.7), V2(0.47, 5.94), V2(0.38, 6.4), V2(0.2, 6.95), V2(0.02, 7.27), V2(0.0, 7.28)], 40, true);
  // Cowl latches along the bottom, and the pylon.
  for var k := 0 to 4 do
  begin
    var t := 0.5 + k * 0.3;
    m.rbox(mt(mat.SATIN, 0.55, 0.55, 0.56), add(c, [0, -1.292, t]), [0.06, 0.006, 0.03], 0.004, Q_ID);
  end;
  // The pylon: from the top of the nacelle up into the wing, swept forward
  // over the fan cowl and back along the core to under the wing.
  var wk := wingSect(e[0]);
  var wingLo := f.pt(e[0], 0.25, -1, -1)[1];
  var y0 := c[1] + 1.1; var y1 := wingLo + 0.35;
  var f0 := c[2] + 0.85; var f1 := wk.le[2] - 0.6;
  var b0 := c[2] + 6.0; var b1 := wk.le[2] + 0.62 * wk.c;
  var pylon := TFoil.Create(function (s: Float): TSect
    begin
      var u := clampf(s, 0, 1);
      var le: TVec := [e[0], y0 + (y1 - y0) * u, f0 + (f1 - f0) * u];
      var cc := b0 + (b1 - b0) * u - le[2];
      result := sect(le, cc, ZV, XV, 1.0);
    end, 0.11, 0.0);
  pylon.skin(m, SKIN.pat(pat.NACELLE), 0.0, 1.0, 10, zero_, one_, 18, false);
  // The reverser sleeve.
  var rev := TMesh.Create;
  rev.lathe(cowl, c, ax, [V2(1.292, 1.9), V2(1.29, 2.3), V2(1.265, 2.7), V2(1.225, 2.97)], 48, true);
  rev.lathe(mt(mat.SATIN, 0.5, 0.5, 0.52), c, ax, [V2(1.225, 2.97), V2(1.2, 2.98), V2(1.15, 2.95)], 48, false);
  // The fan: spinner and 38 blades.
  var fan := TMesh.Create;
  // (tip first, so the lathe's normals face out)
  var sp: TVecArray := [];
  for var k := 0 to 14 do
  begin
    var u := k / 14;
    sp.Add(V2(0.44 * Sqrt(Max(1 - Pow(1 - u, 2.2), 0)), 0.72 + 0.42 * u));
  end;
  fan.lathe(mt(mat.SATIN, 0.2, 0.2, 0.21).pat(pat.SPINNER), c, ax, sp, 32, true);
  fan.disc(mt(mat.SATIN, 0.2, 0.2, 0.21), add(c, scale(ax, 1.14)), ZV, YV, 0.44, 32);
  for var k := 0 to 37 do
  begin
    var a0 := (k / 38) * TAU;
    var rot := qRotZ(a0);
    var blade := TFoil.Create(function (r: Float): TSect
      begin
        // Stagger from about 30° at the hub to 62° at the tip.
        var g := clampf((r - 0.44) / 0.74, 0, 1);
        var beta := radf(30 + 32 * g);
        var radial := qRotate(rot, YV);
        var tang := qRotate(rot, [-1.0, 0.0, 0.0]);
        var cdir := normalize(add(scale(ZV, Cos(beta)), scale(tang, Sin(beta))));
        var up := normalize(sub(scale(tang, Cos(beta)), scale(ZV, Sin(beta))));
        var ch := 0.22 + 0.06 * g;
        result := sect(sub(add(add(c, scale(ZV, 1.06)), scale(radial, r)), scale(cdir, ch * 0.5)), ch, cdir, up, 1 - 0.5 * g);
      end, 0.06, 0.03);
    blade.skin(fan, TITANIUM, 0.45, 1.175, 6, zero_, one_, 6, false);
  end;
  result.m := m;
  result.rev := rev;
  result.fan := fan;
  result.c := c;
end;

procedure engines(b: TBuilder);
begin
  var f := wingFoil;
  var names: array of TStrArray := [
    S2('left inboard nacelle', 'right inboard nacelle'), S2('left inboard reverser', 'right inboard reverser'), S2('left inboard fan', 'right inboard fan'),
    S2('left outboard nacelle', 'right outboard nacelle'), S2('left outboard reverser', 'right outboard reverser'), S2('left outboard fan', 'right outboard fan')
  ];
  var es := ENGINE_POS;
  for var k := 0 to es.Length - 1 do
  begin
    var ep := engine(es[k], f);
    var c := ep.c;
    b.pair(names[k * 3], [G_LWING, G_RWING], ep.m, function (s: Integer): TAnim begin result := Anim.Fixed; end, ZERO3, XV);
    b.pair(names[k * 3 + 1], [G_LWING, G_RWING], ep.rev, function (s: Integer): TAnim begin result := Anim.slide(TDrive.Make(Input.Reverser, 0.55), ZV); end, ZERO3, XV);
    b.pair(names[k * 3 + 2], [G_LWING, G_RWING], ep.fan, function (s: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Prop, -1.0)); end, c, ZV);
  end;
end;

// ---------------------------------------------------------------- tail

// Horizontal stabiliser leading and trailing edges at span station x.
function stabLe(x: Float): Float; begin result := 60.3 + 0.92 * (x - 3.4); end;
function stabTe(x: Float): Float; begin result := 67.95 + 0.27 * (x - 3.4); end;
function STAB_SPAN: Float; begin result := 11.085; end;
function stabHinge(x: Float): Float; begin result := 0.707 + (RT(0.8) - 0.707) * clampf((x - 3.4) / 5.6, 0, 1.3); end;
// The fin: root at 9.2 m (on the crown), 10.16 m tall.
function FIN_ROOT_H: Float; begin result := 9.2; end;
function FIN_H: Float; begin result := 10.16; end;

function fh(s: Float): Float; begin result := 0.707; end;

type
  TElevator = record
    el: TMesh;
    p0, axis: TVec;
  end;

procedure tail(b: TBuilder);
begin
  var stab := TFoil.Create(function (s: Float): TSect
    begin
      var x := Abs(s);
      var le := bz(stabLe(x));
      var c := stabTe(x) - stabLe(x);
      var tf := 1 - 0.2 * (x / STAB_SPAN);
      if x > STAB_SPAN - 0.2 then
      begin
        var u := Min((x - (STAB_SPAN - 0.2)) / 0.2, 1);
        var k := 1 - Sqrt(Max(1 - u * u, 0));
        le := le + c * 0.25 * k;
        c := c - c * 0.3 * k;
        tf := tf * Sqrt(Max(1 - u * u, 0.05));
      end;
      var y := by(7.65 + 0.1228 * (x - 3.4));
      result := sect([s, y, le], c, ZV, [-0.122 * sgn(s), 0.992, 0], tf);
    end, 0.1, 0.0);
  var m := TMesh.Create;
  var grey := GREY_SKIN.pat(pat.WING);
  // Right half then left, each from inside the tail cone out to the tip.
  for var sg in [1.0, -1.0] do
  begin
    var s0: Float := 0.0; var s1 := STAB_SPAN * sg;
    var a, bb: Float;
    if sg > 0 then begin a := s0; bb := s1; end else begin a := s1; bb := s0; end;
    stab.skin(m, grey, a, bb, 40, zero_, lambda (s: Float): Float => stabHinge(Abs(s)) - 0.004, 24, false);
    stab.web(m, WELL_M, a, bb, 20, lambda (s: Float): Float => stabHinge(Abs(s)) - 0.004);
  end;
  var ctrl := GREY_SKIN.pat(pat.CTRL);
  var elevators: array of TElevator := [];
  for var xx in [V2(1.1, 6.5), V2(6.55, 10.9)] do
  begin
    var x0 := xx[0]; var x1 := xx[1];
    var el := TMesh.Create;
    stab.skin(el, ctrl, x0, x1, 16, lambda (s: Float): Float => stabHinge(s) + 0.004, one_, 12, true);
    stab.cap(el, ctrl, x0, stabHinge(x0) + 0.004, 1.0, true);
    stab.cap(el, ctrl, x1, stabHinge(x1) + 0.004, 1.0, true);
    var p0 := stab.pt(x0, stabHinge(x0), 0, -1);
    var p1 := stab.pt(x1, stabHinge(x1), 0, -1);
    if x1 > 10.0 then for var x in [8.0, 9.3, 10.5] do wick(el, stab.pt(x, 1, 0, -1), ZV);
    var ev: TElevator;
    ev.el := el; ev.p0 := p0; ev.axis := sub(p1, p0);
    elevators.Add(ev);
  end;

  var fin := TFoil.Create(function (s: Float): TSect
    begin
      var u := clampf(s / FIN_H, 0, 1);
      var le := 23.04 + 12.36 * u;
      var te := 35.07 + 4.03 * u;
      var c := te - le;
      var tf := 1 - 0.1 * u;
      if s > FIN_H - 0.15 then
      begin
        var v := Min((s - (FIN_H - 0.15)) / 0.15, 1);
        var k := 1 - Sqrt(Max(1 - v * v, 0));
        le := le + c * 0.08 * k;
        c := c - c * 0.1 * k;
        tf := tf * Sqrt(Max(1 - v * v, 0.05));
      end;
      result := sect([0, by(FIN_ROOT_H) + s, le], c, ZV, XV, tf);
    end, 0.1, 0.0);
  var fm := TMesh.Create;
  var tl := SKIN.pat(pat.TAIL);
  fin.skin(fm, tl, -0.6, 0.9, 4, zero_, one_, 26, false);
  fin.skin(fm, tl, 0.9, 9.7, 36, zero_, lambda (s: Float): Float => fh(s) - 0.004, 26, false);
  fin.skin(fm, tl, 9.7, FIN_H, 4, zero_, one_, 26, false);
  fin.web(fm, WELL_M, 0.9, 9.7, 20, lambda (s: Float): Float => fh(s) - 0.004);
  fin.cap(fm, WELL_M, 0.9, fh(0.9) - 0.004, 1.0, false);
  fin.cap(fm, WELL_M, 9.7, fh(9.7) - 0.004, 1.0, false);
  fin.cap(fm, SKIN.pat(pat.TAIL), FIN_H, 0.0, 1.0, false);
  wick(fm, fin.pt(FIN_H - 0.25, 1, 0, -1), ZV);
  // A dorsal fillet blending the fin's root into the crown.
  var fillet := TFoil.Create(function (s: Float): TSect
    begin
      var u := clampf(s / 0.9, 0, 1);
      var le := bz(52.2) + (23.04 + (RT(0.9) * 12.36) / FIN_H - bz(52.2)) * Sqrt(u);
      result := sect([0, by(FIN_ROOT_H) - 0.3 + s, le], bz(60.0) - le, ZV, XV, 1.0);
    end, 0.13, 0.0);
  fillet.skin(fm, SKIN.pat(pat.TAIL), 0.0, 0.9, 8, zero_, one_, 16, false);
  // Spars and ribs for when they break.
  var ts := TMesh.Create;
  structure(stab, ts, -10.5, 10.5, [0.15, 0.62], [v3(-9.0, 0.03, 0.66), v3(-6.0, 0.03, 0.66), v3(-3.0, 0.03, 0.66), v3(3.0, 0.03, 0.66), v3(6.0, 0.03, 0.66), v3(9.0, 0.03, 0.66)]);
  structure(fin, ts, 0.2, 9.8, [0.15, 0.6], [v3(2.0, 0.03, 0.68), v3(4.5, 0.03, 0.68), v3(7.0, 0.03, 0.68)]);
  var k := b.fixed('tail structure', G_TAIL, ts);
  b.role(k, Role.TailStructure);
  k := b.fixed('stabiliser', G_TAIL, m);
  b.role(k, Role.Stab);
  k := b.fixed('fin', G_TAIL, fm);
  b.role(k, Role.Stab);
  var enames: array of TStrArray := [S2('left inboard elevator', 'right inboard elevator'), S2('left outboard elevator', 'right outboard elevator')];
  for var i := 0 to elevators.Length - 1 do
  begin
    var lr := b.pair(enames[i], [G_TAIL, G_TAIL], elevators[i].el,
      function (s: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Elevator, -0.4)); end, elevators[i].p0, elevators[i].axis);
    b.role(lr.l, Role.Elevator).role(lr.r, Role.Elevator);
  end;
  // Upper and lower rudder.
  for var ri := 0 to 1 do
  begin
    var s0, s1: Float; var name: String;
    if ri = 0 then begin s0 := 0.9; s1 := 5.0; name := 'lower rudder'; end
    else begin s0 := 5.05; s1 := 9.65; name := 'upper rudder'; end;
    var ru := TMesh.Create;
    fin.skin(ru, SKIN.pat(pat.CTRL), s0, s1, 16, lambda (s: Float): Float => fh(s) + 0.004, one_, 12, true);
    fin.cap(ru, SKIN.pat(pat.CTRL), s0, fh(s0) + 0.004, 1.0, true);
    fin.cap(ru, SKIN.pat(pat.CTRL), s1, fh(s1) + 0.004, 1.0, true);
    if s1 > 9.0 then for var s in [6.6, 7.9, 9.2] do wick(ru, fin.pt(s, 1, 0, -1), ZV);
    var p0 := fin.pt(s0, 0.707, 0, -1);
    var p1 := fin.pt(s1, 0.707, 0, -1);
    var kk := b.add(name, G_TAIL, ru, Anim.hinge(TDrive.Make(Input.Rudder, 0.45)), p0, sub(p1, p0), -1);
    b.role(kk, Role.Rudder);
  end;
end;

// ---------------------------------------------------------------- landing gear

// A truck's four wheels on two axles: one axle's pair (one mesh).
function wheelPair(const axle: TVec; halfW, rim: Float): TMesh;
begin
  var m := TMesh.Create;
  for var sx in [-1.0, 1.0] do
  begin
    var c := add(axle, scale(XV, sx * TRUCK_W * 0.5));
    wheel(m, c, scale(XV, sx), TYRE_R, halfW, rim, true);
  end;
  m.tube(STRUT, [sub(axle, scale(XV, TRUCK_W * 0.5 - 0.2)), add(axle, scale(XV, TRUCK_W * 0.5 - 0.2))], lambda (t: Float): Float => 0.08, 12, true);
  // Carbon brake stacks inboard of each wheel: the housing with its ring of
  // pistons, the heat-tinted stack showing through the hub.
  var heat := mt(mat.STEEL, 0.32, 0.29, 0.27).x(2.0);
  for var sx in [-1.0, 1.0] do
  begin
    var inner := add(axle, scale(XV, sx * (TRUCK_W * 0.5 - halfW)));
    m.tube(heat, [inner, sub(inner, scale(XV, sx * 0.07))], lambda (t: Float): Float => rim * 0.82, 24, true);
    m.tube(STRUT, [sub(inner, scale(XV, sx * 0.07)), sub(inner, scale(XV, sx * 0.11))], lambda (t: Float): Float => rim * 0.6, 20, true);
    for var k := 0 to 7 do
    begin
      var a := (k / 8) * TAU;
      var o := scale([0, Cos(a), Sin(a)], rim * 0.68);
      m.tube(STRUT, [sub(add(inner, o), scale(XV, sx * 0.07)), sub(add(inner, o), scale(XV, sx * 0.12))], lambda (t: Float): Float => 0.022, 8, true);
    end;
  end;
  result := m;
end;

// A main gear leg (right side) and its truck. `extra` is the extra tilt the
// truck takes to stow (rad), `legs` its indices among the legs (left, right).
procedure mainGear(b: TBuilder; const names: array of TStrArray; const pivot, axle, stowed: TVec; const legs: TIntArray; extra: Float; const slot: TVecArray);
var
  axis: TVec;
  ang: Float;

  function slotAt(a, c: Float): TVec;
  begin
    result := vlerp(vlerp(slot[0], slot[1], a), vlerp(slot[3], slot[2], a), c);
  end;

begin
  var st := stow(pivot, axle, stowed);
  axis := st.axis; ang := st.ang;
  var down := normalize(sub(axle, pivot));
  var len := vlength(sub(axle, pivot));
  // The leg: the outer cylinder from the trunnion, its side brace, and the
  // door that covers its slot once it is stowed.
  var leg := TMesh.Create;
  var top := sub(pivot, scale(down, 0.1));
  var lowp := add(pivot, scale(down, len - 1.25));
  leg.tube(STRUT, [top, lowp], lambda (t: Float): Float => 0.24 - 0.04 * t, 18, true);
  leg.tube(STEEL, [sub(pivot, scale(axis, 0.45)), add(pivot, scale(axis, 0.45))], lambda (t: Float): Float => 0.13, 12, true);
  var braceA := add(pivot, scale(down, len * 0.45));
  var side := normalize(cross(axis, down));
  leg.tube(STRUT, [braceA, sub(add(pivot, scale(side, 1.1)), scale(down, 0.15))], lambda (t: Float): Float => 0.08, 10, true);
  // The brace's lock link, and the hydraulic lines clamped down the leg.
  leg.tube(STEEL, [sub(add(braceA, scale(side, 0.55)), scale(down, 0.08)), add(add(pivot, scale(down, len * 0.25)), scale(side, 0.05))], lambda (t: Float): Float => 0.035, 8, true);
  var q := normalize(add(scale(axis, 0.8), scale(side, 0.6)));
  var offs: TFloatArray := [0.0, 0.05];
  for var k := 0 to 1 do
  begin
    var o := offs[k];
    var off := add(scale(q, 0.255 + o * 0.6), scale(cross(axis, q), o - 0.025));
    var mm := PIPE;
    if k = 0 then mm := HOSE;
    leg.tube(mm, [add(top, scale(off, 1.08)), add(lowp, scale(off, 0.92))], lambda (t: Float): Float => 0.013, 8, true);
  end;
  for var t in [0.2, 0.45, 0.7, 0.92] do
  begin
    var p := vlerp(top, lowp, t);
    var rr := 0.24 - 0.04 * t;
    leg.lathe(STRUT, p, down, [V2(rr + 0.005, -0.025), V2(rr + 0.035, -0.02), V2(rr + 0.035, 0.02), V2(rr + 0.005, 0.025)], 18, false);
  end;
  // The slot door: flush with the skin when stowed, so modelled there and
  // carried back to where it sits with the gear down.
  if slot.Length >= 4 then
  begin
    var back := qAxisAngle(axis, -ang);
    var door := TMesh.Create;
    var n := 12;
    door.patch(GREY_SKIN, n, 2, true, function (a, c: Float): TSP
      begin
        var p := slotAt(a, c);
        var qq: TVec := [p[0], skinBottom(p[2], p[0]) - 0.006, p[2]];
        result := SP(add(pivot, qRotate(back, sub(qq, pivot))), qq[2], qq[0], 0);
      end);
    door.patch(WELL_M, n, 2, false, function (a, c: Float): TSP
      begin
        var p := slotAt(a, c);
        var qq: TVec := [p[0], skinBottom(p[2], p[0]) + 0.03, p[2]];
        result := SP(add(pivot, qRotate(back, sub(qq, pivot))), qq[2], qq[0], 0);
      end);
    // Its arms to the leg.
    for var t in [0.25, 0.75] do
    begin
      var p := slotAt(t, 0.5);
      var qq: TVec := [p[0], skinBottom(p[2], p[0]) + 0.02, p[2]];
      var at := add(pivot, qRotate(back, sub(qq, pivot)));
      var onLeg := add(pivot, scale(down, clampf(dot(sub(at, pivot), down), 0.2, len - 1.0)));
      door.tube(STRUT, [at, onLeg], lambda (tt: Float): Float => 0.04, 8, true);
    end;
    leg.append(door);
  end;
  var stowD := TDrive.Make(Input.Gear, -ang).smooth(0.15, 0.85).offset(ang);
  var llr := b.pair(names[0], [G_GEAR, G_GEAR], leg, function (s: Integer): TAnim begin result := Anim.hinge(stowD); end, pivot, axis);
  b.role(llr.l, Role.Gear(legs[0])).role(llr.r, Role.Gear(legs[1]));
  // The oleo: the chromed piston sliding up into the cylinder as it takes the weight.
  var oleo := TMesh.Create;
  oleo.tube(CHROME, [sub(lowp, scale(down, 0.3)), sub(axle, scale(down, 0.12))], lambda (t: Float): Float => 0.16, 16, true);
  oleo.rbox(STRUT, sub(axle, scale(down, 0.05)), [0.22, 0.14, 0.26], 0.05, qArc(YV, neg(down)));
  // Torque links in front of the strut.
  var fwd := NEG_Z;
  var mid := add(scale(add(lowp, axle), 0.5), scale(fwd, 0.28));
  oleo.tube(STRUT, [add(lowp, scale(fwd, 0.12)), mid], lambda (t: Float): Float => 0.05, 8, true);
  oleo.tube(STRUT, [mid, add(sub(axle, scale(down, 0.25)), scale(fwd, 0.1))], lambda (t: Float): Float => 0.045, 8, true);
  oleo.tube(STEEL, [sub(mid, scale(XV, 0.07)), add(mid, scale(XV, 0.07))], lambda (t: Float): Float => 0.03, 10, true);
  // The brake hoses looping down to the truck.
  begin
    var q2 := normalize(add(scale(axis, 0.8), scale(side, 0.6)));
    oleo.tube(HOSE, [sub(add(lowp, scale(q2, 0.22)), scale(down, 0.25)), add(add(lowp, scale(q2, 0.3)), scale(down, 0.25)), add(sub(axle, scale(down, 0.3)), scale(q2, 0.2))], lambda (t: Float): Float => 0.016, 8, true);
  end;
  var up := neg(down);
  var olr := b.pair(names[1], [G_GEAR, G_GEAR], oleo,
    function (s: Integer): TAnim
    begin
      var li := legs[1];
      if s < 0 then li := legs[0];
      result := Anim.slide(TDrive.Make(Input.Compress(li), 1.0), [up[0] * s, up[1], up[2]]);
    end, axle, XV, [llr.l, llr.r]);
  b.role(olr.l, Role.Gear(legs[0])).role(olr.r, Role.Gear(legs[1]));
  // The truck beam, tilted aft-down in the air (and further to stow).
  var truck := TMesh.Create;
  truck.tube(STRUT, [add(axle, scale(ZV, TRUCK_L * 0.5 + 0.12)), sub(axle, scale(ZV, TRUCK_L * 0.5 + 0.12))], lambda (t: Float): Float => 0.13, 14, true);
  // Brake rods and the pitch trimmer.
  truck.tube(STEEL, [add(axle, [0, 0.35, -0.15]), add(axle, [0, 0.12, -TRUCK_L * 0.5])], lambda (t: Float): Float => 0.035, 8, true);
  for var sx in [-1.0, 1.0] do
  begin
    truck.tube(PIPE, [add(axle, [sx * 0.11, 0.1, -TRUCK_L * 0.5 + 0.1]), add(axle, [sx * 0.11, 0.14, 0]), add(axle, [sx * 0.11, 0.1, TRUCK_L * 0.5 - 0.1])], lambda (t: Float): Float => 0.012, 6, true);
    for var dz in [-TRUCK_L * 0.5, TRUCK_L * 0.5] do
      truck.tube(HOSE, [add(axle, [sx * 0.11, 0.1, dz * 0.85]), add(axle, [sx * (TRUCK_W * 0.5 - 0.3), 0.12, dz])], lambda (t: Float): Float => 0.012, 6, true);
  end;
  // Axle-end fittings with the towing lugs.
  for var dz in [-TRUCK_L * 0.5 - 0.12, TRUCK_L * 0.5 + 0.12] do
    truck.lathe(STEEL, add(axle, scale(ZV, dz)), scale(ZV, sgn(dz)), [V2(0.13, 0.0), V2(0.1, 0.04), V2(0.0, 0.05)], 14, true);
  var tlr := b.pair(names[2], [G_GEAR, G_GEAR], truck,
    function (s: Integer): TAnim
    begin
      var li := legs[1];
      if s < 0 then li := legs[0];
      result := Anim.hinge2(TDrive.Make(Input.Compress(li), -TILT).smooth(0.0, 0.05).offset(TILT), TDrive.Make(Input.Gear, -extra).smooth(0.86, 0.98).offset(extra));
    end, axle, XV, [olr.l, olr.r]);
  b.role(tlr.l, Role.Gear(legs[0])).role(tlr.r, Role.Gear(legs[1]));
  // The wheels, a pair on each axle.
  for var wi := 0 to 1 do
  begin
    var kn: Integer; var dz: Float;
    if wi = 0 then begin kn := 3; dz := -TRUCK_L * 0.5; end else begin kn := 4; dz := TRUCK_L * 0.5; end;
    var a := add(axle, scale(ZV, dz));
    var wm := wheelPair(a, 0.24, 0.28);
    var wlr := b.pair(names[kn], [G_GEAR, G_GEAR], wm,
      function (s: Integer): TAnim
      begin
        var li := legs[1];
        if s < 0 then li := legs[0];
        result := Anim.hinge(TDrive.Make(Input.Wheel(li), -1.0));
      end, a, XV, [tlr.l, tlr.r]);
    b.role(wlr.l, Role.Gear(legs[0])).role(wlr.r, Role.Gear(legs[1]));
  end;
end;

type
  TWellDoor = record
    m: TMesh;
    h0, ax: TVec;
  end;

// A door over a well (plan box), following the skin, hinged along its inner edge.
function wellDoor(const bx: TVec; gap: Float): TWellDoor;
var
  m: TMesh;

  function at(a, c, lift: Float): TSP;
  begin
    var z := bx[0] + gap + (bx[1] - bx[0] - 2 * gap) * a;
    var x := bx[2] + gap + (bx[3] - bx[2] - 2 * gap) * c;
    result := SP([x, skinBottom(z, x) + lift, z], z, x, 0);
  end;

  procedure edge(mode: Integer);
  begin
    var rows: TSPRows := [];
    for var i := 0 to 16 do
    begin
      var t := i / 16;
      var a, c: Float;
      case mode of
        0: begin a := t; c := 0; end;
        1: begin a := t; c := 1; end;
        2: begin a := 0; c := t; end;
      else
        begin a := 1; c := t; end;
      end;
      rows.Add([at(a, c, -0.004), at(a, c, 0.025)]);
    end;
    m.grid(WELL_M, rows, false, false);
  end;

begin
  m := TMesh.Create;
  m.patch(GREY_SKIN, 16, 8, true, function (a, c: Float): TSP begin result := at(a, c, -0.004); end);
  m.patch(WELL_M, 16, 8, false, function (a, c: Float): TSP begin result := at(a, c, 0.025); end);
  edge(0); edge(1); edge(2); edge(3);
  var h0 := at(0, 0, 0).p;
  var h1 := at(1, 0, 0).p;
  result.m := m;
  result.h0 := h0;
  result.ax := sub(h1, h0);
end;

procedure gear(b: TBuilder);
begin
  // Nose gear: forward-retracting, steering, two wheels.
  var st0 := stow(NOSE_PIVOT, NOSE_AXLE, NOSE_STOWED);
  var axis := st0.axis; var ang := st0.ang;
  var down := normalize(sub(NOSE_AXLE, NOSE_PIVOT));
  var len := vlength(sub(NOSE_AXLE, NOSE_PIVOT));
  var nl := TMesh.Create;
  var lowp := add(NOSE_PIVOT, scale(down, len - 1.05));
  nl.tube(STRUT, [sub(NOSE_PIVOT, scale(down, 0.08)), lowp], lambda (t: Float): Float => 0.17 - 0.02 * t, 16, true);
  nl.tube(STEEL, [sub(NOSE_PIVOT, scale(XV, 0.4)), add(NOSE_PIVOT, scale(XV, 0.4))], lambda (t: Float): Float => 0.1, 12, true);
  // The drag brace forward to the well's front, and the taxi lights on the strut.
  nl.tube(STRUT, [add(NOSE_PIVOT, scale(down, 1.1)), add(NOSE_PIVOT, [0, 0.05, -1.45])], lambda (t: Float): Float => 0.07, 10, true);
  for var sx in [-0.12, 0.12] do
  begin
    var c := add(add(NOSE_PIVOT, scale(down, 1.35)), [sx, 0, -0.2]);
    nl.rbox(STRUT, c, [0.06, 0.07, 0.06], 0.02, Q_ID);
    nl.disc(mt(mat.LAMP, 0.95, 0.92, 0.85).x(lamp.LANDING), add(c, [0, 0, -0.062]), NEG_Z, YV, 0.05, 14);
  end;
  for var o in [0.0, 0.04] do
  begin
    var q := add([0.19, 0, 0], scale(ZV, 0.08 + o));
    nl.tube(HOSE, [add(add(NOSE_PIVOT, scale(down, 0.1)), q), add(lowp, scale(q, 0.95))], lambda (t: Float): Float => 0.011, 8, true);
  end;
  nl.lathe(STRUT, sub(lowp, scale(down, 0.05)), down, [V2(0.17, -0.03), V2(0.21, -0.025), V2(0.21, 0.025), V2(0.17, 0.03)], 18, false);
  var leg := b.add('nose leg', G_GEAR, nl, Anim.hinge(TDrive.Make(Input.Gear, -ang).smooth(0.15, 0.85).offset(ang)), NOSE_PIVOT, axis, -1);
  b.role(leg, Role.Gear(0));
  // Steering collar, then the oleo, then the wheels.
  var st := TMesh.Create;
  st.lathe(STEEL, add(lowp, scale(down, 0.05)), down, [V2(0.22, 0.0), V2(0.22, 0.12), V2(0.18, 0.15)], 18, false);
  st.tube(STRUT, [add(add(lowp, scale(down, 0.2)), scale(ZV, 0.2)), add(add(lowp, scale(down, 0.55)), scale(ZV, 0.32)), add(sub(NOSE_AXLE, scale(down, 0.3)), scale(ZV, 0.18))], lambda (t: Float): Float => 0.045, 8, true);
  var steer := b.add('nose steering', G_GEAR, st, Anim.hinge(TDrive.Make(Input.Steer, 1.0)), NOSE_AXLE, down, leg);
  b.role(steer, Role.Gear(0));
  var ol := TMesh.Create;
  ol.tube(CHROME, [sub(lowp, scale(down, 0.25)), sub(NOSE_AXLE, scale(down, 0.1))], lambda (t: Float): Float => 0.12, 14, true);
  ol.tube(STRUT, [sub(NOSE_AXLE, scale(XV, 0.25)), add(NOSE_AXLE, scale(XV, 0.25))], lambda (t: Float): Float => 0.09, 12, true);
  var oleo := b.add('nose oleo', G_GEAR, ol, Anim.slide(TDrive.Make(Input.Compress(0), 1.0), neg(down)), NOSE_AXLE, XV, steer);
  b.role(oleo, Role.Gear(0));
  var nw := TMesh.Create;
  for var sx in [-1.0, 1.0] do wheel(nw, add(NOSE_AXLE, scale(XV, sx * NOSE_TRACK)), scale(XV, sx), TYRE_R, 0.215, 0.254, false);
  var k := b.add('nose wheels', G_GEAR, nw, Anim.hinge(TDrive.Make(Input.Wheel(0), -1.0)), NOSE_AXLE, XV, oleo);
  b.role(k, Role.Gear(0));
  // Nose gear doors: the long forward ones close again behind the gear, the
  // aft ones on the strut's sides stay open while it is down.
  begin
    var nwl := NOSE_WELL;
    var z0 := nwl[0]; var z1 := nwl[1]; var hw := nwl[3];
    var zm := z1 - 1.25;
    for var di := 0 to 1 do
    begin
      var a, c: Float; var drv: TDrive;
      if di = 0 then begin a := z0; c := zm; drv := TDrive.Make(Input.Gear, 1.45).pulse(0.0, 0.1, 0.9, 1.0); end
      else begin a := zm; c := z1; drv := TDrive.Make(Input.Gear, 1.45).smooth(0.0, 0.1); end;
      var dr := TMesh.Create;
      var at: function (u, v, lift: Float): TSP := function (u, v, lift: Float): TSP
        begin
          var z := a + 0.01 + (c - a - 0.02) * u;
          var x := 0.004 + (hw - 0.01) * v;
          result := SP([x, skinBottom(z, x) + lift, z], z, x, 0);
        end;
      dr.patch(SKIN, 12, 6, true, function (u, v: Float): TSP begin result := at(u, v, -0.004); end);
      dr.patch(WELL_M, 12, 6, false, function (u, v: Float): TSP begin result := at(u, v, 0.02); end);
      var h0: TVec := [hw, skinBottom(a, hw), a];
      var h1: TVec := [hw, skinBottom(c, hw), c];
      var names: TStrArray;
      if a = z0 then names := ['left nose door', 'right nose door'] else names := ['left aft nose door', 'right aft nose door'];
      b.pair(names, [G_ENGINE, G_ENGINE], dr, function (s: Integer): TAnim begin result := Anim.hinge(drv); end, h0, sub(h1, h0));
    end;
  end;

  // Wing gear: swinging inboard, the truck tilted near upright first so it
  // lies across the belly once stowed.
  begin
    var a := WING_SLOT[0]; var c := WING_SLOT[1];
    var d := norm2([c[0] - a[0], c[1] - a[1]]);
    var n: TVec := [-d[1] * WING_SLOT_W, d[0] * WING_SLOT_W];
    var slot: TVecArray := [v3(a[1] + n[1], 0, a[0] + n[0]), v3(c[1] + n[1], 0, c[0] + n[0]), v3(c[1] - n[1], 0, c[0] - n[0]), v3(a[1] - n[1], 0, a[0] - n[0])];
    mainGear(b,
      [S2('left wing gear leg', 'right wing gear leg'), S2('left wing gear oleo', 'right wing gear oleo'), S2('left wing gear truck', 'right wing gear truck'),
       S2('left wing gear front wheels', 'right wing gear front wheels'), S2('left wing gear rear wheels', 'right wing gear rear wheels')],
      WING_PIVOT, WING_AXLE, WING_STOWED, [1, 2], 1.35, slot);
  end;
  // Body gear: swinging forward, the truck kept level as it goes.
  begin
    var bodyAng := stow(BODY_PIVOT, BODY_AXLE, BODY_STOWED).ang;
    var bs := BODY_SLOT;
    var slot: TVecArray := [v3(bs[2], 0, bs[1]), v3(bs[2], 0, bs[0]), v3(bs[3], 0, bs[0]), v3(bs[3], 0, bs[1])];
    mainGear(b,
      [S2('left body gear leg', 'right body gear leg'), S2('left body gear oleo', 'right body gear oleo'), S2('left body gear truck', 'right body gear truck'),
       S2('left body gear front wheels', 'right body gear front wheels'), S2('left body gear rear wheels', 'right body gear rear wheels')],
      BODY_PIVOT, BODY_AXLE, BODY_STOWED, [3, 4], -(bodyAng + TILT), slot);
  end;
  // The well doors: closed with the gear up and down, open while it moves.
  for var wd := 0 to 1 do
  begin
    var bx: TVec; var names: TStrArray; var open: Float;
    if wd = 0 then begin bx := WING_WELL; names := ['left wing gear door', 'right wing gear door']; open := -1.5; end
    else begin bx := BODY_WELL; names := ['left body gear door', 'right body gear door']; open := -1.45; end;
    var door := wellDoor(bx, 0.01);
    b.pair(names, [G_GEAR, G_GEAR], door.m, function (s: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Gear, open).pulse(0.0, 0.1, 0.9, 1.0)); end, door.h0, door.ax);
  end;
end;

// ---------------------------------------------------------------- the spec's helpers

function KT: Float; begin result := RT(1.0) / 1.94384; end;

end.
