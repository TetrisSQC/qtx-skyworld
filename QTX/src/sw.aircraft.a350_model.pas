unit sw.aircraft.a350_model;

// 1:1 port of NativeJS/src/aircraft/a350_model.js
// Port of the Airbus A350-941's model: src/aircraft/a350/mod.rs (everything
// but SPEC, LAW, RIG and the tests; SPEC is sw.aircraft.a350_spec).
//
// Like the Hornet, the airframe is modelled in Blender and exported to
// `a350.bin.gz` (public/aircraft/a350.bin.gz): one mesh per piece, with the
// hinge each one turns about. How the pieces move, what they belong to and
// what they are to the damage model is set here, by name (`PIECES`, `anim`).
// Its file is the model format's version 2: every vertex carries a uv as well,
// the fuselage's and the fin's place in the fictional airlines' paint pictures.
//
// The flight deck inside is built in Pascal (sw.aircraft.a350_deck, the port
// of deck.rs) and gets its own, finer occlusion bake, shut in by the nose
// section's skin.
//
// Body frame as everywhere: +X right, +Y up, -Z forward, origin at the
// reference centre of gravity: 30.93 m behind the radome's tip, 5.00 m above
// the ground at rest. Drawing positions are given as `d` (m behind the
// radome's tip) and `h` (m above the ground, at rest): `bz(d)`, `by(h)`.
// (Float constants are functions: DWS folds constant arithmetic to 15 digits.)

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.aircraft.fa18_model;

type
  // the skin's section (mod.rs section): half width, top, widest point and bottom (body y), exponents
  TA350Sec = record
    hw, top, mid, bot, pUp, pLo: Float;
  end;

  TA350Opts = record
    noAo: Boolean;       // JS opts.ao === false
    aoFull: Boolean;     // JS opts.aoQuality === 'full'
    deck: TPitBuildFn;   // JS opts.deck (nil: no flight deck)
  end;

// The reference centre of gravity behind the radome's tip, and its height above the ground at rest (m).
function CG_D: Float;
function CG_H: Float;
// Body z and y of a drawing station `d` (m behind the radome's tip) and height `h` (m above the ground).
function bz(d: Float): Float;
function by(h: Float): Float;
function NOSE_Z: Float;
function RADOME_Z: Float;
function DECK_Z: Float;
function FLOOR_Y: Float;
function EYE: TVec;
function D_TAIL: Float;
function section(z: Float): TA350Sec;
function skinPoint(z, a, inset: Float): TVec;
function skinHalfWidth(z, y: Float): Float;
function skinHeight(z, x: Float; upper: Boolean): Float;
function skinDepth(const p: TVec): Float;
function toSkin(const p: TVec): TVec;
function WINDSHIELD: TVecArray;
function WS_R: TVec;
function SIDE_WINDOWS(k: Integer): TVecArray;
function SW_R(k: Integer): TVec;
// A closed outline through these 2D corners, each rounded off to its radius (a350.py `fillet`).
function fillet(const corners: TVecArray; const r: TVec; n: Integer): TVecArray;
function densify(const p: TVecArray; step: Float): TVecArray;
function windshieldOutline(s: Integer): TVecArray;
function sideWindowOutline(s, k: Integer): TVecArray;
function inGlazing(const p: TVec): Boolean;
function W_X1: Float;
function W_H0: Float;
function wingSect(x: Float): TSect;
function a350Fuse(z: Float): TVec;  // JS fuse
const MODEL_URL = 'aircraft/a350.bin.gz';
// Fetch and parse the model file (browser): a promise of the Map.
function loadA350Model: Variant; overload;   // JS loadModel
function loadA350Model(const url: String): Variant; overload;
function a350Anim(const name: String; stow: Float; const axis: TVec): TAnim;  // JS anim
function buildA350(objs: Variant; const opts: TA350Opts): TModel;

implementation

function CG_D: Float; begin result := 30.93; end;
function CG_H: Float; begin result := 5.0; end;
function bz(d: Float): Float; begin result := d - CG_D; end;
function by(h: Float): Float; begin result := h - CG_H; end;
function NOSE_Z: Float; begin result := bz(0.0); end;
function RADOME_Z: Float; begin result := bz(1.4); end;
function DECK_Z: Float; begin result := bz(5.0); end;
function FLOOR_Y: Float; begin result := by(5.05); end;
function EYE: TVec; begin result := [-0.53, by(6.27), bz(3.04)]; end;
function D_TAIL: Float; begin result := 65.26; end;

var FFuse: TVecArray;

// The fuselage's sections (a350.py FUSE_DH): station d, half width, top,
// height of the widest point, bottom (h), superellipse exponents of the upper and lower half.
function FUSE: TVecArray;
begin
  if FFuse.Length = 0 then
    FFuse := [
      V7(0.00, 0.000, 4.020, 4.020, 4.020, 2.0, 2.0),
      V7(0.03, 0.130, 4.110, 4.020, 3.920, 2.0, 2.0),
      V7(0.10, 0.290, 4.270, 4.030, 3.770, 2.0, 2.0),
      V7(0.25, 0.470, 4.510, 4.050, 3.580, 2.0, 2.0),
      V7(0.50, 0.660, 4.790, 4.080, 3.380, 2.0, 2.0),
      V7(0.75, 0.810, 5.010, 4.110, 3.240, 2.05, 2.0),
      V7(1.00, 0.940, 5.210, 4.150, 3.130, 2.1, 2.0),
      V7(1.40, 1.150, 5.550, 4.220, 3.000, 2.2, 2.0),
      V7(2.00, 1.380, 6.060, 4.350, 2.820, 2.25, 2.0),
      V7(2.50, 1.550, 6.550, 4.460, 2.710, 2.25, 2.0),
      V7(3.00, 1.710, 7.000, 4.580, 2.610, 2.25, 2.0),
      V7(3.50, 1.860, 7.300, 4.690, 2.550, 2.25, 2.0),
      V7(4.00, 2.000, 7.550, 4.800, 2.500, 2.25, 2.0),
      V7(5.00, 2.250, 7.890, 4.980, 2.440, 2.2, 2.0),
      V7(6.00, 2.470, 8.150, 5.120, 2.400, 2.15, 2.0),
      V7(7.00, 2.650, 8.300, 5.220, 2.400, 2.1, 2.0),
      V7(8.00, 2.800, 8.400, 5.300, 2.400, 2.05, 2.0),
      V7(9.00, 2.900, 8.460, 5.350, 2.400, 2.0, 2.0),
      V7(10.00, 2.960, 8.490, 5.380, 2.400, 2.0, 2.0),
      V7(11.00, 2.980, 8.490, 5.390, 2.400, 2.0, 2.0),
      V7(19.00, 2.980, 8.490, 5.390, 2.400, 2.0, 2.0),
      V7(21.00, 2.980, 8.490, 5.390, 2.360, 2.0, 2.2),
      V7(23.00, 2.980, 8.490, 5.390, 2.230, 2.0, 2.8),
      V7(25.00, 2.980, 8.490, 5.390, 2.090, 2.0, 3.8),
      V7(27.00, 2.980, 8.490, 5.390, 2.000, 2.0, 4.8),
      V7(29.00, 2.980, 8.490, 5.390, 1.965, 2.0, 5.4),
      V7(34.50, 2.980, 8.490, 5.390, 1.960, 2.0, 5.4),
      V7(36.50, 2.980, 8.490, 5.390, 1.990, 2.0, 4.8),
      V7(38.50, 2.980, 8.490, 5.390, 2.080, 2.0, 3.8),
      V7(40.50, 2.980, 8.490, 5.390, 2.230, 2.0, 2.8),
      V7(42.50, 2.980, 8.490, 5.390, 2.360, 2.0, 2.2),
      V7(44.00, 2.980, 8.490, 5.390, 2.400, 2.0, 2.0),
      V7(46.00, 2.970, 8.490, 5.400, 2.450, 2.0, 2.0),
      V7(48.00, 2.950, 8.490, 5.460, 2.600, 2.0, 2.0),
      V7(50.00, 2.910, 8.490, 5.600, 2.870, 2.0, 2.0),
      V7(52.00, 2.720, 8.400, 5.800, 3.290, 2.0, 2.0),
      V7(54.00, 2.430, 8.280, 6.000, 3.720, 2.0, 2.0),
      V7(56.00, 2.040, 8.150, 6.170, 4.190, 2.0, 2.0),
      V7(58.00, 1.540, 7.990, 6.330, 4.660, 2.0, 2.0),
      V7(60.00, 1.200, 7.760, 6.450, 5.170, 2.0, 2.0),
      V7(62.00, 0.920, 7.390, 6.520, 5.640, 2.0, 2.0),
      V7(63.50, 0.680, 7.080, 6.570, 6.020, 2.0, 2.0),
      V7(64.50, 0.480, 6.950, 6.620, 6.280, 2.0, 2.0),
      V7(65.00, 0.340, 6.900, 6.660, 6.420, 2.0, 2.0),
      V7(65.26, 0.260, 6.880, 6.700, 6.520, 2.0, 2.0)];
  result := FFuse;
end;

// Column `col` of a station table at x: a cubic through the stations with finite-difference slopes (a350.py hermite).
function hermite(const t: TVecArray; x: Float; col: Integer): Float;
begin
  var n := t.Length;
  x := Min(Max(x, t[0][0]), t[n - 1][0]);
  for var i := 0 to n - 2 do
  begin
    var x0 := t[i][0]; var x1 := t[i + 1][0];
    if (x0 <= x) and (x <= x1) then
    begin
      var v0 := t[i][col]; var v1 := t[i + 1][col];
      var a := t[Max(i - 1, 0)]; var d := t[Min(i + 2, n - 1)];
      var m0 := (v1 - a[col]) / (x1 - a[0]);
      var m1 := (d[col] - v0) / (d[0] - x0);
      var h := x1 - x0;
      var u := (x - x0) / h;
      var u2 := u * u; var u3 := u2 * u;
      exit((2 * u3 - 3 * u2 + 1) * v0 + (u3 - 2 * u2 + u) * h * m0 + (-2 * u3 + 3 * u2) * v1 + (u3 - u2) * h * m1);
    end;
  end;
  result := t[n - 1][col];
end;

function section(z: Float): TA350Sec;
begin
  var d := z + CG_D;
  var f := FUSE;
  result.hw := Max(hermite(f, d, 1), 0);
  result.top := by(hermite(f, d, 2));
  result.mid := by(hermite(f, d, 3));
  result.bot := by(hermite(f, d, 4));
  result.pUp := hermite(f, d, 5);
  result.pLo := hermite(f, d, 6);
end;

function sg(v: Float): Float; begin if v >= 0 then result := 1 else result := -1; end;

function skinPoint(z, a, inset: Float): TVec;
begin
  var s := section(z);
  var c := Cos(a); var sn := Sin(a);
  var p, h: Float;
  if sn >= 0 then begin p := s.pUp; h := s.top - s.mid; end else begin p := s.pLo; h := s.mid - s.bot; end;
  var e := 2 / p;
  result := [Max(s.hw - inset, 0) * sg(c) * Pow(Abs(c), e), s.mid + Max(h - inset, 0) * sg(sn) * Pow(Abs(sn), e), z];
end;

function skinHalfWidth(z, y: Float): Float;
begin
  var s := section(z);
  var h, p: Float;
  if y >= s.mid then begin h := s.top - s.mid; p := s.pUp; end else begin h := s.mid - s.bot; p := s.pLo; end;
  var f := Min(Abs(y - s.mid) / Max(h, 1e-6), 1);
  result := s.hw * Pow(Max(1 - Pow(f, p), 0), 1 / p);
end;

function skinHeight(z, x: Float; upper: Boolean): Float;
begin
  var s := section(z);
  var p: Float;
  if upper then p := s.pUp else p := s.pLo;
  var f := Pow(Max(1 - Pow(Min(Abs(x), s.hw) / Max(s.hw, 1e-6), p), 0), 1 / p);
  if upper then result := s.mid + (s.top - s.mid) * f else result := s.mid - (s.mid - s.bot) * f;
end;

function skinDepth(const p: TVec): Float;
begin
  var d := p[2] + CG_D;
  if not ((d >= 0) and (d < D_TAIL)) then exit(-1);
  result := Min(Min(p[1] - skinHeight(p[2], p[0], false), skinHeight(p[2], p[0], true) - p[1]), skinHalfWidth(p[2], p[1]) - Abs(p[0]));
end;

function toSkin(const p: TVec): TVec;
begin
  var c: TVec := [0, section(p[2]).mid, p[2]];
  var r := normalizeOrZero([p[0], p[1] - c[1], 0]);
  if (r[0] = 0) and (r[1] = 0) then r := [0.0, 1.0, 0.0];
  var lo: Float := 0;
  var hi: Float := 4;
  for var i := 0 to 43 do
  begin
    var m := 0.5 * (lo + hi);
    if skinDepth([c[0] + r[0] * m, c[1] + r[1] * m, c[2]]) > 0 then lo := m else hi := m;
  end;
  result := [c[0] + r[0] * lo, c[1] + r[1] * lo, c[2]];
end;

// ---------------------------------------------------------------- the flight deck's six windows

function WINDSHIELD: TVecArray; begin result := [V2(0.065, 5.8), V2(0.94, 5.86), V2(0.98, 6.68), V2(0.065, 6.71)]; end;
function WS_R: TVec; begin result := [0.05, 0.1, 0.1, 0.05]; end;
function SIDE_WINDOWS(k: Integer): TVecArray;
begin
  if k = 0 then result := [V2(2.26, 5.88), V2(3.16, 6.02), V2(3.4, 6.86), V2(3.14, 6.7)]
  else result := [V2(3.3, 6.04), V2(3.82, 6.12), V2(3.98, 6.98), V2(3.56, 6.89)];
end;
function SW_R(k: Integer): TVec; begin result := [0.06, 0.08, 0.08, 0.08]; end;

function lerpf(a, b, t: Float): Float; begin result := a + (b - a) * t; end;

function nrm2(const v: TVec): TVec;
begin
  var l := Hypot2(v[0], v[1]);
  result := [v[0] / l, v[1] / l];
end;

function fillet(const corners: TVecArray; const r: TVec; n: Integer): TVecArray;
begin
  result := [];
  for var i := 0 to 3 do
  begin
    var p := corners[i]; var a := corners[(i + 3) mod 4]; var b := corners[(i + 1) mod 4];
    var u := nrm2([a[0] - p[0], a[1] - p[1]]); var w := nrm2([b[0] - p[0], b[1] - p[1]]);
    // (glam's angle_to: the signed angle from u to w)
    var th := Abs(ArcTan2(u[0] * w[1] - u[1] * w[0], u[0] * w[0] + u[1] * w[1])) * 0.5;
    var t := Min(Min(r[i] / Tan(th), Hypot2(a[0] - p[0], a[1] - p[1]) * 0.45), Hypot2(b[0] - p[0], b[1] - p[1]) * 0.45);
    var rr := t * Tan(th);
    var bis := nrm2([u[0] + w[0], u[1] + w[1]]);
    var c: TVec := [p[0] + bis[0] * RT(rr / Sin(th)), p[1] + bis[1] * RT(rr / Sin(th))];
    var t1: TVec := [p[0] + u[0] * t, p[1] + u[1] * t];
    var t2: TVec := [p[0] + w[0] * t, p[1] + w[1] * t];
    var a1 := ArcTan2(t1[1] - c[1], t1[0] - c[0]);
    var a2 := ArcTan2(t2[1] - c[1], t2[0] - c[0]);
    var da := RemEuclid(a2 - a1 + PI, TAU) - PI;
    for var k := 0 to n do
    begin
      var ang := a1 + (da * k) / n;
      result.Add([c[0] + rr * Cos(ang), c[1] + rr * Sin(ang)]);
    end;
  end;
end;

function densify(const p: TVecArray; step: Float): TVecArray;
begin
  result := [];
  for var i := 0 to p.Length - 1 do
  begin
    var a := p[i]; var b := p[(i + 1) mod p.Length];
    var n := Max(MathRound(Hypot2(b[0] - a[0], b[1] - a[1]) / step), 1);
    for var k := 0 to Integer(n) - 1 do result.Add([lerpf(a[0], b[0], k / n), lerpf(a[1], b[1], k / n)]);
  end;
end;

// The station on the nose's rising crown where the upper skin, x out, is h high.
function topD(x, h: Float): Float;
begin
  var lo: Float := 0.2;
  var hi: Float := 9.0;
  for var i := 0 to 49 do
  begin
    var m := 0.5 * (lo + hi);
    if skinHeight(bz(m), x, true) < by(h) then lo := m else hi := m;
  end;
  result := 0.5 * (lo + hi);
end;

var FOutlines: Variant;

function cached(const key: String): Variant;
begin
  if not Truthy(FOutlines) then FOutlines := NewMap;
  result := FOutlines.get(key);
end;

function windshieldOutline(s: Integer): TVecArray;
begin
  var key := 'w' + IntToStr(s);
  var c := cached(key);
  if Truthy(c) then
  begin
    asm @result = @c; end;
    exit;
  end;
  var o: TVecArray := [];
  for var q in densify(fillet(WINDSHIELD, WS_R, 4), 0.03) do
  begin
    var z := bz(topD(q[0], q[1]));
    o.Add([s * q[0], skinHeight(z, q[0], true), z]);
  end;
  var ov: Variant;
  asm @ov = @o; end;
  FOutlines.set(key, ov);
  result := o;
end;

function sideWindowOutline(s, k: Integer): TVecArray;
begin
  var key := 's' + IntToStr(s) + IntToStr(k);
  var c := cached(key);
  if Truthy(c) then
  begin
    asm @result = @c; end;
    exit;
  end;
  var o: TVecArray := [];
  for var q in densify(fillet(SIDE_WINDOWS(k), SW_R(k), 4), 0.03) do
  begin
    var z := bz(q[0]); var y := by(q[1]);
    o.Add([s * skinHalfWidth(z, y), y, z]);
  end;
  var ov: Variant;
  asm @ov = @o; end;
  FOutlines.set(key, ov);
  result := o;
end;

var
  FGlazeSide: array of TVecArray;
  FGlazeWs: TVecArray;

function inGlazing(const p: TVec): Boolean;
begin
  if FGlazeSide.Length = 0 then
  begin
    for var k := 0 to 1 do FGlazeSide.Add(densify(fillet(SIDE_WINDOWS(k), SW_R(k), 4), 0.05));
    FGlazeWs := [];
    for var q in windshieldOutline(1) do FGlazeWs.Add([q[2] + CG_D, q[0]]);
  end;
  var d := p[2] + CG_D; var h := p[1] + CG_H;
  for var side in FGlazeSide do if sdPoly([d, h], side) < 0 then exit(true);
  result := (h > 5.5) and (sdPoly([d, Abs(p[0])], FGlazeWs) < 0);
end;

// ---------------------------------------------------------------- the wing (in step with a350.py)

function W_X1: Float; begin result := 29.5; end;
function W_ROOT: Float; begin result := 2.98; end;
function WING_LE: TVecArray; begin result := [V2(0.0, 20.1), V2(2.98, 22.4), V2(7.75, 26.0), V2(10.2, 27.7), V2(29.5, 41.4)]; end;
function WING_TE: TVecArray; begin result := [V2(0.0, 35.9), V2(10.2, 35.9), V2(29.5, 43.8)]; end;
function W_H0: Float; begin result := 3.957; end;
function W_DIH_IN: Float; begin result := 0.13521; end;
function W_DIH_OUT: Float; begin result := 0.087489; end;
function W_BLEND: TVec; begin result := [8.0, 12.0]; end;
function W_INC: TVec; begin result := [2.5, -1.5]; end;

function pl(const t: TVecArray; x: Float): Float;
begin
  if x <= t[0][0] then exit(t[0][1]);
  for var i := 0 to t.Length - 2 do
    if x <= t[i + 1][0] then exit(lerpf(t[i][1], t[i + 1][1], (x - t[i][0]) / (t[i + 1][0] - t[i][0])));
  result := t[t.Length - 1][1];
end;

function wingH(x: Float): Float;
begin
  var bl := W_BLEND;
  var a := bl[0]; var b := bl[1];
  if x <= a then exit(W_H0 + W_DIH_IN * x);
  var t := Min(x, b) - a;
  result := W_H0 + W_DIH_IN * a + W_DIH_IN * t - ((W_DIH_IN - W_DIH_OUT) * t * t) / (2 * (b - a)) + W_DIH_OUT * Max(x - b, 0);
end;

function wingSlope(x: Float): Float;
begin
  var bl := W_BLEND;
  var a := bl[0]; var b := bl[1];
  if x <= a then result := W_DIH_IN
  else if x >= b then result := W_DIH_OUT
  else result := lerpf(W_DIH_IN, W_DIH_OUT, (x - a) / (b - a));
end;

function wingSect(x: Float): TSect;
begin
  x := Min(Max(x, 0), W_X1);
  var wi := W_INC;
  var i := (lerpf(wi[0], wi[1], Min(Max((x - W_ROOT) / (W_X1 - W_ROOT), 0), 1)) * PI) / 180;
  var c := pl(WING_TE, x) - pl(WING_LE, x);
  result := new TSect;
  result.le := [x, by(wingH(x) + 0.4 * c * Sin(i)), bz(pl(WING_LE, x))];
  result.c := c;
  result.cdir := [0, -Sin(i), Cos(i)];
  result.up := normalize([-wingSlope(x), Cos(i), Sin(i)]);
  result.tf := 1;
end;

function a350Fuse(z: Float): TVec;
begin
  var s := section(z);
  result := [s.top, s.mid, s.bot];
end;

// ---------------------------------------------------------------- the asset

function loadA350Model: Variant;
begin
  result := loadA350Model(MODEL_URL);
end;

function loadA350Model(const url: String): Variant;
begin
  result := JFetch(url).then(function (r: Variant): Variant
    begin
      if not Truthy(r.ok) then JSThrow('a350 model: ' + JStr(r.status));
      result := r.arrayBuffer();
    end).then(function (ab: Variant): Variant
    begin
      result := gunzip(U8(ab));
    end).then(function (u: Variant): Variant
    begin
      result := parseModel(u, 'a350');
    end);
end;

// ---------------------------------------------------------------- the model

type
  TA350Piece = record
    name: String;
    group: Integer;
    role: TRole;
    parent: String;   // '' = none
  end;

function pd(const name: String; group: Integer; role: TRole; parent: String = ''): TA350Piece;
begin
  result.name := name; result.group := group; result.role := role; result.parent := parent;
end;

// Every piece (mod.rs PIECES): name (as in the .blend), breakable group, what
// it is to the damage model, and the piece it hangs from (listed before it).
// The engines hang from the wings: they go with them.
function PIECES: array of TA350Piece;
begin
  result := [
    pd('radome', G_PROP, Role.Other), pd('nose section', G_ENGINE, Role.Other), pd('windshield', G_ENGINE, Role.Other),
    pd('windshield frame', G_ENGINE, Role.Other), pd('fuselage', G_FUSE, Role.Other), pd('door 1L', G_FUSE, Role.Other),
    pd('cabin windows', G_FUSE, Role.Other), pd('tail cone', G_TAIL, Role.TailCone), pd('tail light', G_TAIL, Role.Other),
    pd('fin', G_TAIL, Role.Stab), pd('rudder', G_TAIL, Role.Rudder), pd('stabiliser', G_TAIL, Role.Stab),
    pd('left elevator', G_TAIL, Role.Elevator), pd('right elevator', G_TAIL, Role.Elevator),
    pd('left wing', G_LWING, Role.Other), pd('right wing', G_RWING, Role.Other),
    pd('left droop nose', G_LWING, Role.Other), pd('right droop nose', G_RWING, Role.Other)];
  for var k := 1 to 6 do
  begin
    result.Add(pd('left slat ' + IntToStr(k), G_LWING, Role.Other));
    result.Add(pd('right slat ' + IntToStr(k), G_RWING, Role.Other));
  end;
  result.Add(pd('left inboard flap', G_LWING, Role.Flap(0)));
  result.Add(pd('right inboard flap', G_RWING, Role.Flap(1)));
  result.Add(pd('left outboard flap', G_LWING, Role.Flap(0)));
  result.Add(pd('right outboard flap', G_RWING, Role.Flap(1)));
  result.Add(pd('left inboard aileron', G_LWING, Role.Aileron(0)));
  result.Add(pd('right inboard aileron', G_RWING, Role.Aileron(1)));
  result.Add(pd('left outboard aileron', G_LWING, Role.Aileron(0)));
  result.Add(pd('right outboard aileron', G_RWING, Role.Aileron(1)));
  result.Add(pd('left droop panel', G_LWING, Role.Other));
  result.Add(pd('right droop panel', G_RWING, Role.Other));
  for var k := 1 to 7 do
  begin
    result.Add(pd('left spoiler ' + IntToStr(k), G_LWING, Role.Other));
    result.Add(pd('right spoiler ' + IntToStr(k), G_RWING, Role.Other));
  end;
  result.Add(pd('left nav light', G_LWING, Role.Other));
  result.Add(pd('right nav light', G_RWING, Role.Other));
  result.Add(pd('left landing light', G_LWING, Role.Other));
  result.Add(pd('right landing light', G_RWING, Role.Other));
  result.Add(pd('left nacelle', G_LWING, Role.Other));
  result.Add(pd('right nacelle', G_RWING, Role.Other));
  result.Add(pd('left fan', G_LWING, Role.Other, 'left nacelle'));
  result.Add(pd('right fan', G_RWING, Role.Other, 'right nacelle'));
  result.Add(pd('left reverser', G_LWING, Role.Other, 'left nacelle'));
  result.Add(pd('right reverser', G_RWING, Role.Other, 'right nacelle'));
  result.Add(pd('nose leg', G_GEAR, Role.Gear(0)));
  result.Add(pd('nose fork', G_GEAR, Role.Gear(0), 'nose leg'));
  result.Add(pd('nose wheel', G_GEAR, Role.Gear(0), 'nose fork'));
  result.Add(pd('left main leg', G_GEAR, Role.Gear(1)));
  result.Add(pd('left main oleo', G_GEAR, Role.Gear(1), 'left main leg'));
  result.Add(pd('left main bogie', G_GEAR, Role.Gear(1), 'left main oleo'));
  result.Add(pd('left main front wheels', G_GEAR, Role.Gear(1), 'left main bogie'));
  result.Add(pd('left main rear wheels', G_GEAR, Role.Gear(1), 'left main bogie'));
  result.Add(pd('right main leg', G_GEAR, Role.Gear(2)));
  result.Add(pd('right main oleo', G_GEAR, Role.Gear(2), 'right main leg'));
  result.Add(pd('right main bogie', G_GEAR, Role.Gear(2), 'right main oleo'));
  result.Add(pd('right main front wheels', G_GEAR, Role.Gear(2), 'right main bogie'));
  result.Add(pd('right main rear wheels', G_GEAR, Role.Gear(2), 'right main bogie'));
  result.Add(pd('left nose gear door', G_ENGINE, Role.Other));
  result.Add(pd('right nose gear door', G_ENGINE, Role.Other));
  result.Add(pd('left aft nose gear door', G_ENGINE, Role.Other));
  result.Add(pd('right aft nose gear door', G_ENGINE, Role.Other));
  result.Add(pd('left main gear door', G_FUSE, Role.Other));
  result.Add(pd('right main gear door', G_FUSE, Role.Other));
end;

function startsWith(const s, p: String): Boolean; begin result := Copy(s, 1, Length(p)) = p; end;
function endsWith(const s, p: String): Boolean; begin result := (Length(s) >= Length(p)) and (Copy(s, Length(s) - Length(p) + 1, Length(p)) = p); end;
function includes(const s, p: String): Boolean; begin result := Pos(p, s) > 0; end;

function a350Anim(const name: String; stow: Float; const axis: TVec): TAnim;
begin
  var left := startsWith(name, 'left');
  var s := 1;
  if left then s := -1;
  var legK := 2;
  if startsWith(name, 'nose') then legK := 0 else if left then legK := 1;
  // the forward passenger door: worked by the canopy key
  if name = 'door 1L' then exit(sw.airframe.Anim.slide(TDrive.Make(Input.Canopy, stow), axis));
  if endsWith(name, ' flap') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Flaps, stow)));
  if endsWith(name, 'droop nose') or includes(name, ' slat ') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Slats, stow)));
  // about 25 degrees either way, drooping 5 with the flaps (estimates)
  if endsWith(name, 'aileron') then exit(sw.airframe.Anim.hinge2(TDrive.Make(Input.Aileron(s), 0.44), TDrive.Make(Input.Flaps, 0.09)));
  // it only droops (12 degrees at full flap) to close the gap over the flap
  if endsWith(name, 'droop panel') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Flaps, -0.21)));
  if includes(name, 'spoiler') then exit(sw.airframe.Anim.hinge2(TDrive.Make(Input.Spoiler(s), stow), TDrive.Make(Input.Flaps, -0.21)));
  if endsWith(name, 'elevator') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Elevator, 0.45)));
  if name = 'rudder' then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Rudder, 0.52)));
  if endsWith(name, 'reverser') then exit(sw.airframe.Anim.slide(TDrive.Make(Input.Reverser, stow), axis));
  if endsWith(name, ' fan') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Prop, -1.0)));
  if endsWith(name, ' leg') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Gear, -stow).smooth(0.15, 0.85).offset(stow)));
  // open for the wheels to pass, shut again behind them either way
  if endsWith(name, 'main gear door') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Gear, -stow).pulse(0.0, 0.15, 0.88, 1.0).offset(stow)));
  // either side of the strut where it leaves the well: open before the leg
  // comes down, and open as long as it is down; shut once it is up
  if endsWith(name, 'aft nose gear door') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Gear, -stow).smooth(0.0, 0.15).offset(stow)));
  // the well's forward doors: open for the wheels to pass, shut again behind them
  if endsWith(name, 'nose gear door') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Gear, -stow).pulse(0.0, 0.15, 0.88, 1.0).offset(stow)));
  if name = 'nose fork' then
    // Compression is vertical wheel travel. Slide along the inclined oleo
    // while preserving that vertical displacement at the contact point.
    exit(sw.airframe.Anim.turnSlide(TDrive.Make(Input.Steer, 1.0), TDrive.Make(Input.Compress(0), 1.0), scale(axis, 1 / axis[1])));
  if name = 'nose wheel' then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Wheel(0), -1.0)));
  // up the leg as it takes the weight
  if endsWith(name, 'main oleo') then exit(sw.airframe.Anim.slide(TDrive.Make(Input.Compress(legK), 1.0), axis));
  // tilted rear axle down while the oleo is extended, level on the ground;
  // levelled by its pitch trimmer before the leg folds
  if endsWith(name, 'main bogie') then
    exit(sw.airframe.Anim.hinge2(TDrive.Make(Input.Compress(legK), -stow).smooth(0.0, 0.05).offset(stow), TDrive.Make(Input.Gear, stow).smooth(0.86, 0.98).offset(-stow)));
  if endsWith(name, 'wheels') then exit(sw.airframe.Anim.hinge(TDrive.Make(Input.Wheel(legK), -1.0)));
  result := sw.airframe.Anim.Fixed;
end;

function getObj(objs: Variant; const name: String): TFaObj;
begin
  asm @result = (@objs).get(@name) || null; end;
end;

function buildA350(objs: Variant; const opts: TA350Opts): TModel;
begin
  var ao := not opts.noAo;
  var full := opts.aoFull;
  var b := TBuilder.Create;
  var at := NewMap;
  for var p in PIECES do
  begin
    var o := getObj(objs, p.name);
    if o = nil then JSThrow('a350 model has no piece called ' + JsonStringify(p.name));
    var parent := -1;
    if p.parent <> '' then parent := at.get(p.parent);
    var k := b.add(p.name, p.group, o.mesh.clone, a350Anim(p.name, o.angle, o.axis), o.pivot, o.axis, parent);
    b.role(k, p.role);
    if (p.name = 'windshield') or (p.name = 'cabin windows') then b.pieces[k].glass := true;
    at.set(p.name, k);
  end;
  // (Rust: 0.14 m voxels, 24 rays; coarser here, it is baked in the browser)
  if ao then
  begin
    var cfg: TAoCfg;
    if full then cfg.vox := 0.14 else cfg.vox := 0.22;
    cfg.reach := 5.0;
    if full then cfg.rays := 24 else cfg.rays := 10;
    cfg.open := function (const q: TVec; pp: Float): Boolean begin result := false; end;
    bakeAo(b.pieces, cfg);
  end;
  if Assigned(opts.deck) then
  begin
    // The flight deck gets its own, finer bake, shut in by the nose section's
    // skin; the light comes in through the openings.
    var c := TBuilder.Create;
    opts.deck(c);
    var nDeck := c.pieces.Length;
    var rz := RADOME_Z;
    var dz := DECK_Z + 0.05;
    for var name in ['nose section', 'windshield frame'] do
    begin
      var k := -1;
      for var i := 0 to b.pieces.Length - 1 do if b.pieces[i].name = name then begin k := i; break; end;
      if k < 0 then continue;
      var skin := b.pieces[k].mesh.clone;
      var idx: TIntArray := [];
      var t := 0;
      while t < skin.idx.Length do
      begin
        var ok := true;
        for var q := 0 to 2 do
        begin
          var z := skin.pos[skin.idx[t + q] * 3 + 2];
          if not ((z > rz) and (z < dz)) then ok := false;
        end;
        if ok then
        begin
          idx.Add(skin.idx[t]); idx.Add(skin.idx[t + 1]); idx.Add(skin.idx[t + 2]);
        end;
        t := t + 3;
      end;
      skin.idx := idx;
      c.fixed('skin (occluder)', G_ENGINE, skin);
    end;
    if ao then
    begin
      var cfg: TAoCfg;
      if full then cfg.vox := 0.02 else cfg.vox := 0.03;
      cfg.reach := 1.6;
      if full then cfg.rays := 32 else cfg.rays := 12;
      cfg.open := function (const q: TVec; pp: Float): Boolean begin result := false; end;
      bakeAo(c.pieces, cfg);
    end;
    var off := b.pieces.Length;
    for var i := 0 to nDeck - 1 do
    begin
      var p := c.pieces[i];
      if p.parent >= 0 then p.parent := p.parent + off;
      b.pieces.Add(p);
    end;
  end;
  result := TModel.finish(b.pieces);
end;

end.
