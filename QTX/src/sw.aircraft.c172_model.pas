unit sw.aircraft.c172_model;

// 1:1 port of NativeJS/src/aircraft/c172_model.js
// Port of the exterior model in src/aircraft/c172/mod.rs (`build()` and its
// helpers): a Cessna 172RG-class high-wing single with retractable gear. A
// lofted superellipse fuselage, NACA-section wings and tail, a twisted
// propeller, the gear with its linkages.
//
// The cockpit is a port of src/aircraft/c172/cabin.rs: lining, carpet, gear
// hump and tubs, firewall, window and door trim, the instrument panel with its
// gauges (faces drawn in render/instruments), radio stack, switch row,
// breakers and printed legends, the compass, OAT gauge, overhead console and
// extinguisher, seats, and the moving controls (yokes, pedals, throttle,
// mixture, prop, flap lever, gear handle, trim wheel, ignition key, master and
// landing light switches, fuel selector, cowl flap lever, parking brake),
// driven through `Anim`/`Drive`/`Input` (pose). Each control carries its
// mouse target (`hotspot`, an offset from the piece's pivot, so it moves with
// the piece); cockpit picks them. The targets that never move (trim wheel,
// instruments, NAV radio) are `C172.hotspots` (c172_spec).
//
// Window and gear-well openings are not cut in the mesh: as in Rust, the skin
// (pattern FUSE / COWL) is cut in the fragment shader with `window(p) < 0`
// and `well(p) < 0` (keep in step with plane.wgsl).
//
// Port notes: only what other modules import is in the interface (JS exports
// used by tests only stay in the implementation); `seesInside` is `seesC172`
// (main's import alias), so it does not clash with the other aircraft.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.render.instruments, sw.airframe;

type
  TC172Opts = record
    noAo: Boolean;       // JS opts.ao === false
    aoFull: Boolean;     // JS opts.aoQuality === 'full'
    noCabin: Boolean;    // JS opts.cabin === false
  end;

  // Instrument ids (vertex mat.w on GAUGE); keep in step with render/instruments.
  gauge = class
  public
    const ASI = 0; const AI = 1; const ALT = 2; const TC = 3; const HI = 4; const VSI = 5; const TACH = 6;
    const MP = 7; const FUEL_L = 8; const FUEL_R = 9; const OIL_T = 10; const OIL_P = 11; const AMPS = 12;
    const SUCTION = 13; const CLOCK = 14; const CDI = 15; const EGT = 16; const COMPASS = 17; const CHT = 18;
    const FUEL_SEL = 19; const OAT = 20; const ADF = 30; const TRIM_SCALE = 31; const FLAP_SCALE = 32;
    const FUEL_SEL_MAIN = 33;
  end;

function C172_PANEL_Z: Float;
function C172_FLOOR_Y: Float;

// Build the C172 model.
function buildC172: TModel; overload;
function buildC172(const opts: TC172Opts): TModel; overload;
// Signed distance to the nearest window opening (negative inside), body frame.
function c172Window(const p: TVec): Float;
// Signed distance to the landing gear wells in the skin.
function c172Well(const p: TVec): Float;
// Where the gear legs and torque links are (mat4, piece frame at rest -> posed).
function kinematics(anim: TAnim; p: TPiece; legs, steer: Float; const comp: TFloatArray): TMat4;
// A flat rectangle (dr400 uses it).
procedure rect(m: TMesh; mm: TMat; const c, ax, ay: TVec; hx, hy: Float);
// Is the eye inside the cabin shell looking along d?
function seesC172(const eye, d: TVec): Boolean;

implementation


  // FRAC_PI_2_ (a function: see tools/const2fn.py)
function FRAC_PI_2_: Float;
begin
  result := PI / 2;
end;

function C172_PANEL_Z: Float; begin result := -1.3; end;
function C172_FLOOR_Y: Float; begin result := -0.585; end;

function Q_ID: TQuat; begin result := [0.0, 0.0, 0.0, 1.0]; end;
function XV: TVec; begin result := [1.0, 0.0, 0.0]; end;
function YV: TVec; begin result := [0.0, 1.0, 0.0]; end;
function ZV: TVec; begin result := [0.0, 0.0, 1.0]; end;
function NEG_Y: TVec; begin result := [0.0, -1.0, 0.0]; end;
function NEG_Z: TVec; begin result := [0.0, 0.0, -1.0]; end;

function sum3(const a, b, c: TVec): TVec;
begin
  result := add(add(a, b), c);
end;

function vmulX(const v: TVec; sx: Float): TVec;
begin
  result := [v[0] * sx, v[1], v[2]];
end;

// forward declarations (JS hoisting)
procedure fuselage(b: TBuilder); forward;
procedure wings(b: TBuilder); forward;
procedure tail(b: TBuilder); forward;
procedure engine(b: TBuilder); forward;
procedure gear(b: TBuilder); forward;
procedure cabin(b: TBuilder); forward;
function window(const p: TVec): Float; forward;
function well(const p: TVec): Float; forward;

function buildC172: TModel;
begin
  var o: TC172Opts;
  result := buildC172(o);
end;

function buildC172(const opts: TC172Opts): TModel;
begin
  var b := TBuilder.Create;
  fuselage(b);
  wings(b);
  tail(b);
  engine(b);
  gear(b);
  if not opts.noCabin then cabin(b);
  if not opts.noAo then
  begin
    var full := opts.aoFull;
    var cfg: TAoCfg;
    if full then cfg.vox := 0.025 else cfg.vox := 0.04;
    cfg.reach := 2.6;
    if full then cfg.rays := 28 else cfg.rays := 12;
    cfg.open := function (const q: TVec; pattern: Float): Boolean
      begin
        result := (window(q) < 0) or (wellCutBy(pattern) and (well(q) < 0));
      end;
    bakeAo(b.pieces, cfg);
  end;
  result := TModel.finish(b.pieces);
end;

function c172Window(const p: TVec): Float;
begin
  result := window(p);
end;

function c172Well(const p: TVec): Float;
begin
  result := well(p);
end;

// ---------------------------------------------------------------- fuselage


  // NOSE_Z (a function: see tools/const2fn.py)
function NOSE_Z: Float;
begin
  result := -3.17;
end;


  // TAIL_Z (a function: see tools/const2fn.py)
function TAIL_Z: Float;
begin
  result := 4.62;
end;


  // FIREWALL_Z (a function: see tools/const2fn.py)
function FIREWALL_Z: Float;
begin
  result := -2.05;
end;

var
  FFuse: TVecArray;

// Fuselage cross-section keys: station z, half width, top, waist height,
// bottom, squareness of the upper and the lower half.
function FUSE: TVecArray;
begin
  if FFuse.Length = 0 then
    FFuse := [
      V7(-3.17, 0.215, 0.175, -0.035, -0.245, 2.0, 2.0),
      V7(-3.14, 0.3, 0.215, -0.04, -0.33, 2.2, 2.2),
      V7(-3.08, 0.385, 0.245, -0.05, -0.44, 2.4, 2.4),
      V7(-2.98, 0.445, 0.268, -0.06, -0.54, 2.6, 2.7),
      V7(-2.75, 0.505, 0.292, -0.07, -0.61, 2.8, 3.0),
      V7(-2.4, 0.538, 0.31, -0.075, -0.65, 3.0, 3.2),
      V7(-2.05, 0.556, 0.322, -0.075, -0.68, 3.2, 3.4),
      V7(-1.72, 0.57, 0.335, -0.065, -0.705, 3.4, 3.6),
      V7(-1.35, 0.58, 0.5, -0.05, -0.72, 3.7, 3.6),
      V7(-0.97, 0.585, 0.655, -0.04, -0.73, 4.2, 3.6),
      V7(-0.6, 0.585, 0.64, -0.04, -0.73, 4.4, 3.6),
      V7(0.5, 0.585, 0.64, -0.04, -0.73, 4.4, 3.6),
      V7(0.85, 0.565, 0.625, -0.045, -0.725, 4.0, 3.5),
      V7(1.3, 0.52, 0.56, -0.05, -0.715, 3.4, 3.2),
      V7(1.8, 0.45, 0.48, -0.045, -0.62, 3.0, 2.9),
      V7(2.4, 0.36, 0.405, -0.02, -0.45, 2.6, 2.6),
      V7(3.2, 0.245, 0.335, 0.04, -0.22, 2.4, 2.4),
      V7(4.0, 0.135, 0.3, 0.1, -0.04, 2.2, 2.2),
      V7(4.45, 0.065, 0.28, 0.15, 0.06, 2.0, 2.0),
      V7(4.62, 0.02, 0.262, 0.17, 0.12, 2.0, 2.0)
    ];
  result := FFuse;
end;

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

type
  TSec = record
    w, top, mid, bot, nt, nb: Float;
  end;

// Fuselage section at station z.
function sec(z: Float): TSec;
begin
  result.w := pchip(1, z); result.top := pchip(2, z); result.mid := pchip(3, z);
  result.bot := pchip(4, z); result.nt := pchip(5, z); result.nb := pchip(6, z);
end;

// Point [x, y] on a section at angle th (0 = top, pi/2 = right side, pi = bottom).
function secPt(const s: TSec; th: Float): TVec;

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

// Height of the upper skin at station z, lateral position x.
function fuseTopY(z, x: Float): Float;
begin
  var s := sec(z);
  x := Min(Abs(x), s.w * 0.999);
  var a: Float := 0; var b: Float := FRAC_PI_2_;
  for var i := 0 to 29 do
  begin
    var m := (a + b) * 0.5;
    if secPt(s, m)[0] < x then a := m else b := m;
  end;
  result := secPt(s, (a + b) * 0.5)[1];
end;

// Height of the lower skin at station z, lateral position x.
function fuseBottomY(z, x: Float): Float;
begin
  var s := sec(z);
  x := Min(Abs(x), s.w * 0.999);
  var a: Float := FRAC_PI_2_; var b: Float := PI;
  for var i := 0 to 29 do
  begin
    var m := (a + b) * 0.5;
    if secPt(s, m)[0] > x then a := m else b := m;
  end;
  result := secPt(s, (a + b) * 0.5)[1];
end;

// Height of a well roof at (z, x): `top`, but never closer than 5 cm to the skin.
function roofY(z, x, top: Float): Float;
begin
  result := Max(top, fuseBottomY(z, x) + 0.05);
end;

// Walls rising from an opening in the lower skin, outline in [z, x, roof height].
procedure wellWalls(m: TMesh; const outline: TVecArray);
begin
  for var k := 0 to outline.Length - 1 do
  begin
    var a := outline[k]; var b := outline[(k + 1) mod outline.Length];
    var n := 12;
    var rows: TSPRows := [];
    for var i := 0 to n do
    begin
      var t := i / n;
      var z := a[0] + (b[0] - a[0]) * t; var x := a[1] + (b[1] - a[1]) * t;
      var ys := fuseBottomY(z, x) - 0.004;
      var yt := roofY(z, x, a[2]);
      rows.Add([SP([x, ys, z], z, ys, 0), SP([x, yt, z], z, yt, 0)]);
    end;
    m.grid(PRIMER, rows, false, false);
  end;
end;

// A roof over a convex opening, outline in [z, x].
procedure wellRoof(m: TMesh; const outline: TVecArray; top: Float);
begin
  var ring: TVecArray := [];
  for var k := 0 to outline.Length - 1 do
  begin
    var a := outline[k]; var b := outline[(k + 1) mod outline.Length];
    for var i := 0 to 7 do
    begin
      var t := i / 8;
      var z := a[0] + (b[0] - a[0]) * t; var x := a[1] + (b[1] - a[1]) * t;
      ring.Add([x, roofY(z, x, top), z]);
    end;
  end;
  var c: TVec := [0.0, 0.0, 0.0];
  for var p in ring do c := add(c, p);
  c := scale(c, 1 / ring.Length);
  m.fan(PRIMER, c, ring, NEG_Y);
end;

// x span [lo, hi] of a convex outline in [z, x] at station z.
function spanAt(const outline: TVecArray; z: Float): TVec;
begin
  var lo := Inf; var hi := -Inf;
  for var k := 0 to outline.Length - 1 do
  begin
    var a := outline[k]; var b := outline[(k + 1) mod outline.Length];
    if ((a[0] - z) * (b[0] - z) <= 0) and (a[0] <> b[0]) then
    begin
      var x := a[1] + ((b[1] - a[1]) * (z - a[0])) / (b[0] - a[0]);
      lo := Min(lo, x);
      hi := Max(hi, x);
    end;
  end;
  result := [lo, hi];
end;

// A gear door filling a convex opening between z0 and z1, flush with the skin.
function gearDoor(const outline: TVecArray; z0, z1, gap: Float): TMesh;
var
  m: TMesh;

  function at(a, c, lift: Float): TSP;
  begin
    var z := z0 + (z1 - z0) * a;
    var lh := spanAt(outline, z);
    var lo := lh[0]; var hi := lh[1];
    var x := lo + gap + (hi - lo - 2 * gap) * c;
    result := SP([x, fuseBottomY(z, x) + lift, z], z, x, 0);
  end;

  // Thin edges all round, so the door has a thickness when it opens.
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
      rows.Add([at(a, c, -0.002), at(a, c, 0.004)]);
    end;
    m.grid(PRIMER, rows, false, false);
  end;

begin
  m := TMesh.Create;
  m.patch(WHITE, 16, 8, true, function (a, c: Float): TSP begin result := at(a, c, -0.002); end);
  m.patch(PRIMER, 16, 8, false, function (a, c: Float): TSP begin result := at(a, c, 0.004); end);
  edge(0); edge(1); edge(2); edge(3);
  result := m;
end;

// Outward normal of the fuselage skin at (z, th).
function fuseN(z, th: Float): TVec;
begin
  var e := 1e-3;
  var du := sub(fusePt(z + e, th), fusePt(z - e, th));
  var dv := sub(fusePt(z, th + e), fusePt(z, th - e));
  result := normalize(cross(du, dv));
end;

// Point and normal on the skin at station z, height y, side sx (+1 right), lifted by `off`: [p, n].
function onSide(z, y, sx, off: Float): TVecArray;
begin
  var th := fuseTh(z, y);
  var p := fusePt(z, th); var n := fuseN(z, th);
  p[0] := p[0] * sx;
  n[0] := n[0] * sx;
  result := [add(p, scale(n, off)), n];
end;

// Signed distance to the nearest window opening (negative inside), body frame.
// Keep in step with `window()` in plane.wgsl.
function window(const p: TVec): Float;
begin
  var zy: TVec := [p[2], p[1]];
  var ws: TVecArray := [V2(-1.72, 0.31), V2(-1.52, 0.07), V2(-1.03, 0.64), V2(-1.0, 0.8), V2(-1.75, 0.8)];
  var d := sdPoly(zy, ws) + 0.01;
  if (Abs(p[0]) > 0.3) and (p[1] < 0.6) then
  begin
    d := Min(d, sdPoly(zy, [V2(-1.36, 0.12), V2(-0.6, 0.12), V2(-0.6, 0.48), V2(-0.98, 0.48)]) - 0.04);
    d := Min(d, sdPoly(zy, [V2(-0.42, 0.12), V2(0.62, 0.12), V2(0.42, 0.48), V2(-0.42, 0.48)]) - 0.04);
  end;
  if p[1] > 0.35 then d := Min(d, sdPoly([p[2], p[0]], [V2(0.84, -0.3), V2(1.48, -0.17), V2(1.48, 0.17), V2(0.84, 0.3)]) - 0.04);
  result := d;
end;

// Nose gear bay in the belly, [z0, z1, half width].
function NOSE_BAY: TVec; begin result := [-3.0, -1.915, 0.135]; end;
// Main gear bays, right side, [z, x].
function MAIN_TROUGH: TVecArray; begin result := [V2(0.215, 0.37), V2(1.15, 0.183), V2(1.15, 0.427), V2(0.215, 0.55)]; end;
function MAIN_BAY: TVecArray; begin result := [V2(1.14, 0.03), V2(1.545, 0.03), V2(1.545, 0.43), V2(1.27, 0.505), V2(1.14, 0.44)]; end;


  // TROUGH_TOP (a function: see tools/const2fn.py)
function TROUGH_TOP: Float;
begin
  result := -0.47;
end;


  // BAY_TOP (a function: see tools/const2fn.py)
function BAY_TOP: Float;
begin
  result := -0.25;
end;


  // BAY_Z (a function: see tools/const2fn.py)
function BAY_Z: Float;
begin
  result := 1.14;
end;


  // TROUGH_DOOR_Z (a function: see tools/const2fn.py)
function TROUGH_DOOR_Z: Float;
begin
  result := 0.372;
end;

// Signed distance to the landing gear wells in the skin. Keep in step with plane.wgsl.
function well(const p: TVec): Float;
begin
  var d: Float := 1;
  if p[1] < -0.4 then
  begin
    var nb := NOSE_BAY;
    var z0 := nb[0]; var z1 := nb[1]; var hw := nb[2];
    d := Min(d, sdPoly([p[2], p[0]], [V2(z0, -hw), V2(z1, -hw), V2(z1, hw), V2(z0, hw)]) + 0.005);
    var q: TVec := [p[2], Abs(p[0])];
    d := Min(d, Min(sdPoly(q, MAIN_TROUGH), sdPoly(q, MAIN_BAY)) + 0.005);
  end;
  result := d;
end;

// Landing gear geometry (body frame, right side for the mains).
function NOSE_PIVOT: TVec; begin result := [0.0, -0.5, -2.95]; end;
function NOSE_AXLE: TVec; begin result := [0.0, -1.335, -2.87]; end;
function MAIN_ROOT: TVec; begin result := [0.45, -0.6, 0.3]; end;
function MAIN_AXLE: TVec; begin result := [1.25, -1.31, 0.3]; end;
function MAIN_STOWED: TVec; begin result := [0.235, -0.46, 1.338]; end;
function PROP_HUB: TVec; begin result := [0.0, -0.03, -3.3]; end;
// the pilot's eye
function EYE: TVec; begin result := [-0.27, 0.46, -0.52]; end;


  // NOSE_R (a function: see tools/const2fn.py)
function NOSE_R: Float;
begin
  result := 0.165;
end;


  // NOSE_FOLD (a function: see tools/const2fn.py)
function NOSE_FOLD: Float;
begin
  result := 1.487;
end;


  // MAIN_R (a function: see tools/const2fn.py)
function MAIN_R: Float;
begin
  result := 0.19;
end;

// vertices of rows r0..r1 of `full` as a new mesh, pattern set
function rowsMesh(full: TMesh; nc, r0, r1, pattern: Integer): TMesh;
begin
  var m := TMesh.Create;
  var v0 := r0 * nc; var v1 := (r1 + 1) * nc;
  m.pos := full.pos.Copy(v0 * 3, v1 * 3); // (Copy compiles to slice(start, end))
  m.nrm := full.nrm.Copy(v0 * 3, v1 * 3); // (Copy compiles to slice(start, end))
  m.col := full.col.Copy(v0 * 4, v1 * 4); // (Copy compiles to slice(start, end))
  m.uv := full.uv.Copy(v0 * 2, v1 * 2); // (Copy compiles to slice(start, end))
  m.mat := full.mat.Copy(v0 * 4, v1 * 4); // (Copy compiles to slice(start, end))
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
  // The left half is the mirror image, its surface coordinate negative.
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
  // Stations: finer around the nose bowl and the tail cap.
  var zs: TFloatArray := [];
  var z: Float := NOSE_Z;
  while z < TAIL_Z - 0.005 do
  begin
    zs.Add(z);
    if z < -3.0 then z := z + 0.012
    else if z > 4.4 then z := z + 0.02
    else z := z + 0.035;
  end;
  zs.Add(TAIL_Z);
  for var split in [FIREWALL_Z, 1.0] do
  begin
    var k := -1;
    for var q := 0 to zs.Length - 1 do
      if zs[q] > split then begin k := q; break; end;
    zs[k - 1] := split;
  end;
  var NT := 72; // around one side, top to bottom
  var rows: TSPRows := [];
  for var zz in zs do
  begin
    var s := sec(zz);
    var arc: Float := 0;
    var prev := secPt(s, 0);
    var row: TSPRow := [];
    for var k := 0 to NT do
    begin
      var p := secPt(s, (k / NT) * PI);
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
  for var q := 0 to zs.Length - 1 do
  begin
    if (rf < 0) and (Abs(zs[q] - FIREWALL_Z) < 1e-6) then rf := q;
    if (rt < 0) and (Abs(zs[q] - 1.0) < 1e-6) then rt := q;
  end;
  var cowl := rowsMesh(full, nc, 0, rf, pat.COWL);
  // The engine face behind the spinner.
  cowl.disc(mt(mat.BLACK, 0.03, 0.03, 0.03), [0, -0.035, NOSE_Z + 0.03], NEG_Z, YV, 0.26, 24);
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

  // Gear wells: walls and a roof behind each opening in the skin.
  var nb := NOSE_BAY;
  var z0 := nb[0]; var z1 := nb[1]; var hw := nb[2];
  var NOSE_TOP := -0.31;
  var nose: TVecArray := [V2(z0, -hw), V2(z1, -hw), V2(z1, hw), V2(z0, hw)];
  var nose3: TVecArray := [];
  for var q in nose do nose3.Add([q[0], q[1], NOSE_TOP]);
  wellWalls(cowl, nose3);
  wellRoof(cowl, nose, NOSE_TOP);
  var bays := TMesh.Create;
  var t := MAIN_TROUGH; var w := MAIN_BAY;
  var tio := spanAt(t, BAY_Z);
  var ti := tio[0]; var too := tio[1];
  // One outline round the trough and the bay, each edge with its roof height.
  wellWalls(bays, [
    v3(t[0][0], t[0][1], TROUGH_TOP),
    v3(BAY_Z, ti, BAY_TOP),
    v3(w[0][0], w[0][1], BAY_TOP),
    v3(w[1][0], w[1][1], BAY_TOP),
    v3(w[2][0], w[2][1], BAY_TOP),
    v3(w[3][0], w[3][1], BAY_TOP),
    v3(w[4][0], w[4][1], BAY_TOP),
    v3(BAY_Z, too, TROUGH_TOP),
    v3(t[3][0], t[3][1], TROUGH_TOP)
  ]);
  wellRoof(bays, [V2(t[0][0], t[0][1]), V2(BAY_Z, ti), V2(BAY_Z, too), V2(t[3][0], t[3][1])], TROUGH_TOP);
  var w2: TVecArray := [];
  for var v in w do w2.Add(V2(v[0], v[1]));
  wellRoof(bays, w2, BAY_TOP);
  // The step up from the trough roof to the bay roof.
  begin
    var srows: TSPRows := [];
    for var i := 0 to 8 do
    begin
      var x := ti + ((too - ti) * i) / 8;
      var a := roofY(BAY_Z, x, TROUGH_TOP); var c := roofY(BAY_Z, x, BAY_TOP);
      srows.Add([SP([x, a, BAY_Z], x, a, 0), SP([x, c, BAY_Z], x, c, 0)]);
    end;
    bays.grid(PRIMER, srows, false, false);
  end;
  cab.append(bays.mirrorX);
  cab.append(bays);

  // Cowling fasteners along the split line and around the nose bowl and firewall.
  for var sx in [-1.0, 1.0] do
  begin
    z := -2.92;
    while z < -2.1 do
    begin
      var pn := onSide(z, -0.085, sx, 0.0005);
      cowl.screw(SCREW_PAINT, pn[0], pn[1], 0.0065, z * 13 + sx);
      z := z + 0.105;
    end;
    for var k := 0 to 8 do
    begin
      var y := 0.24 - k * 0.105;
      for var zz in [-2.975, FIREWALL_Z - 0.025] do
      begin
        var pn := onSide(zz, y, sx, 0.0005);
        cowl.screw(SCREW_PAINT, pn[0], pn[1], 0.006, y * 7 + zz + sx);
      end;
    end;
  end;
  // Oil filler door on top of the cowl, two quarter-turn latches.
  for var x in [-0.07, 0.07] do
  begin
    var zz := -2.36;
    var th := Abs(ArcSin(x / 0.55)) * 0.7;
    var p := fusePt(zz, th);
    cowl.screw(SCREW_STEEL, [x, p[1] + 0.0005, zz], YV, 0.008, x * 3);
  end;
  // Rows of screws around the cabin door frames and along the wing root fairing.
  var door: TVecArray := [V2(-1.47, -0.42), V2(-0.47, -0.42), V2(-0.47, 0.59), V2(-0.99, 0.59), V2(-1.47, 0.03)];
  for var sx in [-1.0, 1.0] do
  begin
    for var k := 0 to door.Length - 1 do
    begin
      var a := door[k]; var c := door[(k + 1) mod door.Length];
      var len := Hypot2(c[0] - a[0], c[1] - a[1]);
      var nz_ := (c[1] - a[1]) / len; var ny := -(c[0] - a[0]) / len;
      var n := Max(Round(MathRound(len / 0.085)), 1);
      for var i := 0 to n - 1 do
      begin
        var tt := (i + 0.5) / n;
        var zz := a[0] + (c[0] - a[0]) * tt - nz_ * 0.022; var y := a[1] + (c[1] - a[1]) * tt - ny * 0.022;
        var pn := onSide(zz, y, sx, 0.0004);
        if (window(pn[0]) > 0.015) and (y < 0.57) then cab.screw(SCREW_PAINT, pn[0], pn[1], 0.0045, y * 31 + zz + sx);
      end;
    end;
    z := -0.95;
    while z < 0.7 do
    begin
      var pn := onSide(z, 0.6, sx, 0.0004);
      cab.screw(SCREW_PAINT, pn[0], pn[1], 0.0045, z * 17 + sx);
      z := z + 0.08;
    end;
  end;
  // Inspection plates on the belly and tail cone.
  for var zxr in [v3(2.1, 0, 0.07), v3(3.05, 0, 0.055), v3(-0.3, 0, 0.08)] do
  begin
    var zz := zxr[0]; var x := zxr[1]; var r := zxr[2];
    var s := sec(zz);
    var target := cab;
    if zz > 1 then target := tailcone;
    inspectionPlate(target, [x, s.bot - 0.0012, zz], NEG_Y, ZV, r, 6);
  end;
  for var sx in [-1.0, 1.0] do
  begin
    var pn := onSide(2.6, 0.05, sx, 0.0012);
    inspectionPlate(tailcone, pn[0], pn[1], YV, 0.05, 6);
  end;
  // Static port, left side.
  begin
    var pn := onSide(0.95, 0.02, -1, 0);
    cab.lathe(ALU, pn[0], pn[1], [V2(0.016, 0), V2(0.016, 0.0015), V2(0.004, 0.0015), V2(0.004, -0.001), V2(0, -0.001)], 16, false);
  end;
  // Door handles and hinges, the fuel-up step and grab handle.
  for var sx in [-1.0, 1.0] do
  begin
    begin
      var pn := onSide(-0.62, -0.01, sx, 0.004);
      var p := pn[0]; var n := pn[1];
      var rot := qArc(XV, n);
      cab.rbox(CHROME, p, [0.004, 0.012, 0.055], 0.004, rot);
      cab.rbox(BLACK, sub(p, scale(n, 0.003)), [0.002, 0.02, 0.07], 0.002, rot);
    end;
    for var y in [-0.3, -0.04] do
    begin
      var pn := onSide(-1.49, y, sx, 0.006);
      var p := pn[0]; var n := pn[1];
      cab.rbox(STEEL, p, [0.006, 0.035, 0.012], 0.004, qArc(XV, n));
      cab.bolt(STEEL, add(p, scale(n, 0.006)), n, 0.0035);
    end;
    begin
      var pn := onSide(-1.88, -0.36, sx, 0);
      var p := pn[0]; var n := pn[1];
      cowl.tube(STEEL, [sub(p, scale(n, 0.02)), add(p, scale(n, 0.06)), sum3(p, scale(n, 0.08), [0, 0.012, 0])], lambda (t: Float): Float => 0.011, 10, true);
    end;
    begin
      var pn := onSide(-1.8, 0.12, sx, 0);
      var p := pn[0]; var n := pn[1];
      var path: TVecArray := [];
      for var k := 0 to 10 do
      begin
        var a := (k / 10) * PI;
        path.Add(sum3(p, scale(n, 0.035 * Sin(a)), [0, 0.06 * Cos(a), 0]));
      end;
      cowl.tube(STEEL, path, lambda (t: Float): Float => 0.008, 8, true);
    end;
  end;

  // Antennas: two com whips on the cabin top, the transponder blade under
  // the belly, the ELT whip and the GPS puck on the tail cone.
  for var zx in [V2(1.68, 0), V2(2.25, 0)] do
  begin
    var s := sec(zx[0]);
    var p: TVec := [zx[1], s.top, zx[0]];
    tailcone.rbox(BLACK, add(p, [0, 0.006, 0]), [0.02, 0.006, 0.035], 0.004, Q_ID);
    var tip := add(p, [0, 0.55, 0.32]);
    tailcone.tube(BLACK, [add(p, [0, 0.01, 0]), tip], lambda (t: Float): Float => 0.006 - t * 0.0035, 6, true);
    tailcone.dome(BLACK, tip, sub(tip, p), 0.004, 0.004, 6, 0);
  end;
  begin
    var s := sec(0.15);
    var p: TVec := [0, s.bot, 0.15];
    var blade: TVecArray := [V2(-0.03, 0), V2(0.035, 0), V2(0.02, -0.085), V2(0, -0.09)];
    var none: TVecArrays := [];
    cab.slab(BLACK, blade, none, add(p, [0.003, 0, 0]), ZV, YV, 0.006);
  end;
  begin
    var s := sec(2.9);
    var p: TVec := [0, s.top, 2.9];
    tailcone.tube(BLACK, [p, add(p, [0, 0.38, 0.12])], lambda (t: Float): Float => 0.004 - t * 0.0025, 6, true);
  end;
  begin
    var s := sec(3.35);
    tailcone.lathe(mt(mat.PLASTIC, 0.62, 0.62, 0.6), [0, s.top, 3.35], YV, [V2(0.045, 0), V2(0.045, 0.006), V2(0.038, 0.014), V2(0.02, 0.019), V2(0, 0.02)], 20, true);
  end;
  // Tail tie-down ring.
  begin
    var s := sec(4.25);
    var p: TVec := [0, s.bot - 0.005, 4.25];
    var ring: TVecArray := [];
    for var k := 0 to 16 do
    begin
      var a := (k / 16) * TAU;
      ring.Add(add(p, [0, -0.03 - 0.03 * Cos(a), 0.03 * Sin(a)]));
    end;
    tailcone.tube(STEEL, ring, lambda (t: Float): Float => 0.005, 6, false);
  end;

  b.fixed('cowling', G_ENGINE, cowl);
  b.fixed('cabin skin', G_FUSE, cab);
  var tc := b.fixed('tail cone', G_TAIL, tailcone);
  b.role(tc, Role.TailCone);
end;

// ---------------------------------------------------------------- wings


  // SPAN (a function: see tools/const2fn.py)
function SPAN: Float;
begin
  result := 5.5;
end;

function FLAP: TVec; begin result := [0.62, 3.05]; end;
function AILERON: TVec; begin result := [3.07, 5.13]; end;
function TANK: TVec; begin result := [0.62, 2.55]; end;

// Right wing section at span station xs.
function wingSect(xs: Float): TSect;
begin
  var le, c: Float;
  if xs <= 2.55 then
  begin
    le := -0.97;
    c := 1.65;
  end else
  begin
    var t := (xs - 2.55) / (SPAN - 2.55);
    c := 1.65 - 0.5 * t;
    le := 0.68 - c;
  end;
  var tf: Float := 1;
  var y := 0.7 + 0.0302 * xs;
  if xs > 5.3 then
  begin
    // Rounded, slightly drooped tip.
    var u := Min((xs - 5.3) / (SPAN - 5.3), 1);
    var k := 1 - Sqrt(Max(1 - u * u, 0));
    le := le + c * 0.3 * k;
    c := c - c * 0.3 * k;
    tf := Sqrt(Max(1 - u * u, 0));
  end;
  if xs > 5.0 then y := y - 0.05 * Sqr((xs - 5.0) / 0.5);
  var incl := ((1.5 - (3.0 * xs) / SPAN) * PI) / 180;
  var dih := 0.0302;
  result := sect([xs, y, le], c, [0, -Sin(incl), Cos(incl)], normalize([-dih, Cos(incl), Sin(incl)]), tf);
end;

function wingFoil: TFoil;
begin
  result := TFoil.Create(wingSect, 0.12, 0.02);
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

function wingStructure(f: TFoil): TMesh; forward;

procedure wings(b: TBuilder);
begin
  var f := wingFoil;
  var skin := WHITE.pat(pat.WING);
  var ctrl := WHITE.pat(pat.CTRL);
  var w := TMesh.Create;
  var fl := FLAP; var ai := AILERON;
  f.skin(w, skin, 0, fl[0], 6, zero_, one_, 28, false);
  f.skin(w, skin, fl[0], fl[1], 24, zero_, lambda (s: Float): Float => 0.7, 28, false);
  f.skin(w, skin, fl[1], ai[1], 22, zero_, lambda (s: Float): Float => 0.75, 28, false);
  f.skin(w, skin, ai[1], SPAN, 18, zero_, one_, 28, false);
  f.web(w, PRIMER, fl[0], fl[1], 12, lambda (s: Float): Float => 0.7);
  f.web(w, PRIMER, fl[1], ai[1], 12, lambda (s: Float): Float => 0.75);
  f.cap(w, PRIMER, fl[0], 0.7, 1, false);
  f.cap(w, PRIMER, fl[1], 0.7, 0.75, false);
  f.cap(w, PRIMER, ai[1], 0.75, 1, false);

  // Fuel filler, sump drain, inspection plates, tie-down ring.
  begin
    var pn := foilFrame(f, 1.55, 0.3, 1);
    var p := pn[0]; var n := pn[1];
    w.lathe(ALU, p, n, [V2(0.05, -0.002), V2(0.05, 0.002), V2(0.042, 0.004), V2(0, 0.004)], 28, false);
    w.lathe(mt(mat.ALU, 0.5, 0.5, 0.52), add(p, scale(n, 0.004)), n, [V2(0.036, 0), V2(0.036, 0.006), V2(0.03, 0.009), V2(0, 0.009)], 24, false);
    var tab := anyOrtho(n);
    w.rbox(mt(mat.PAINT, 0.5, 0.04, 0.03), add(p, scale(n, 0.016)), [0.026, 0.007, 0.003], 0.0025, qFromCols(tab, n, cross(tab, n)));
  end;
  for var sxc in [V2(0.9, 0.4), V2(2.2, 0.42), V2(3.4, 0.4), V2(4.5, 0.38)] do
  begin
    var pn := foilFrame(f, sxc[0], sxc[1], -1);
    inspectionPlate(w, add(pn[0], scale(pn[1], 0.0012)), pn[1], ZV, 0.055, 6);
  end;
  begin
    var pn := foilFrame(f, 0.85, 0.42, -1);
    w.tube(STEEL, [pn[0], add(pn[0], scale(pn[1], 0.025))], lambda (t: Float): Float => 0.004, 8, true);
  end;
  begin
    var p := foilFrame(f, 2.75, 0.3, -1)[0];
    var ring: TVecArray := [];
    for var k := 0 to 16 do
    begin
      var a := (k / 16) * TAU;
      ring.Add(add(p, [0, -0.03 + 0.03 * Cos(a), 0.03 * Sin(a)]));
    end;
    w.tube(STEEL, ring, lambda (t: Float): Float => 0.005, 6, false);
  end;
  // Rows of screws along the leading-edge skin joint and the tip.
  for var k := 0 to 35 do
  begin
    var s := 0.7 + k * 0.13;
    for var side in [-1.0, 1.0] do
    begin
      var pn := foilFrame(f, s, 0.13, side);
      w.screw(SCREW_PAINT, add(pn[0], scale(pn[1], 0.0003)), pn[1], 0.0035, s * 7 + side);
    end;
  end;

  // Nav light and strobe on the tip, the strut and its fittings.
  begin
    var tip := TMesh.Create;
    var p := foilFrame(f, 5.47, 0.05, 0)[0];
    tip.lathe(mt(mat.LAMP, 0.9, 0.9, 0.9).x(lamp.STROBE), add(p, [0, 0, 0.05]), XV, [V2(0.016, 0), V2(0.016, 0.015), V2(0.012, 0.03), V2(0, 0.034)], 14, true);
    tip.lathe(mt(mat.LAMP, 0.1, 0.9, 0.2).x(lamp.NAV_GREEN), add(p, [0, 0, -0.01]), [0.6, 0, -0.8], [V2(0.02, 0), V2(0.02, 0.012), V2(0.013, 0.028), V2(0, 0.032)], 16, true);
    w.append(tip);
  end;
  begin
    var strutW := foilFrame(f, 2.7, 0.24, -1)[0];
    var strutF: TVec := [0.575, -0.4, -0.18];
    var d := normalize(sub(strutW, strutF));
    var cd := normalize(sub(ZV, scale(d, d[2])));
    var up := normalize(cross(d, cd));
    var len := vlength(sub(strutW, strutF));
    var strut := TFoil.Create(function (s: Float): TSect
      begin
        result := sect(sub(add(strutF, scale(d, s)), scale(cd, 0.04)), 0.11, cd, up, 1);
      end, 0.34, 0);
    var st := TMesh.Create;
    strut.skin(st, WHITE, 0.03, len - 0.03, 24, zero_, one_, 14, false);
    var ends: TVecArrays := [VV(strutF, neg(d)), VV(strutW, d)];
    for var pn in ends do
    begin
      var c := add(pn[0], scale(pn[1], 0.015));
      st.rbox(WHITE, sub(c, scale(pn[1], 0.02)), [0.035, 0.035, 0.035], 0.015, qArc(YV, d));
      st.bolt(STEEL, add(c, scale(up, 0.03)), up, 0.006);
      st.bolt(STEEL, sub(c, scale(up, 0.03)), neg(up), 0.006);
    end;
    w.append(st);
  end;

  // Landing lights in the left leading edge (built on the right, moved later).
  var ll := TMesh.Create;
  for var s0 in [1.25, 1.42] do
  begin
    var lens := mt(mat.LAMP, 0.95, 0.92, 0.85).x(lamp.LANDING);
    ll.patch(lens, 8, 10, false, function (a, bb: Float): TSP
      begin
        var s := s0 + (a - 0.5) * 0.13;
        var side: Float := -1;
        if bb < 0.5 then side := 1;
        var xc := Abs(bb - 0.5) * 2 * 0.025;
        var pn := foilFrame(f, s, Max(xc, 0.0005), side);
        result := SP(add(pn[0], scale(pn[1], 0.0015)), (a - 0.5) * 2, (bb - 0.5) * 2, 0);
      end);
  end;
  // The left wing gets the landing lights, a pitot tube, the stall warning
  // vane and a fuel vent; the right one the green light.
  var leftExtra := ll;
  begin
    var pn := foilFrame(f, 3.5, 0.2, -1);
    var p := pn[0]; var n := pn[1];
    var bend := add(p, scale(n, 0.09));
    var none: TVecArrays := [];
    leftExtra.slab(WHITE, [V2(-0.03, 0), V2(0.03, 0), V2(0.012, -0.085), V2(-0.012, -0.085)], none, add(p, [0.003, 0, 0]), ZV, YV, 0.006);
    leftExtra.tube(STEEL, [add(bend, [0, 0, 0.04]), sub(bend, [0, 0, 0.17])], function (t: Float): Float
      begin
        if t > 0.9 then result := 0.006 else result := 0.0075;
      end, 10, true);
  end;
  begin
    var pn := foilFrame(f, 1.72, 0.004, -1);
    leftExtra.rbox(ALU, add(pn[0], scale(pn[1], 0.003)), [0.012, 0.002, 0.008], 0.0015, Q_ID);
  end;
  begin
    var pn := foilFrame(f, 2.4, 0.35, -1);
    var p := pn[0]; var n := pn[1];
    leftExtra.tube(ALU, [p, add(p, scale(n, 0.05)), sub(add(p, scale(n, 0.06)), [0, 0, 0.06])], lambda (t: Float): Float => 0.005, 8, true);
  end;
  // Mirror the extras: built on the right, they belong to the left wing.
  leftExtra := leftExtra.mirrorX;
  var lw := w.mirrorX;
  lw.append(leftExtra);
  // Left wing tip light is red.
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
  var ws := wingStructure(f);
  var l := b.fixed('left wing structure', G_LWING, ws.mirrorX);
  var r := b.fixed('right wing structure', G_RWING, ws);
  b.role(l, Role.WingStructure(0)).role(r, Role.WingStructure(1));

  // Flaps (Fowler: they ride down and back on a hinge below the wing).
  begin
    var flm := TMesh.Create;
    f.skin(flm, ctrl, fl[0] + 0.01, fl[1] - 0.01, 22, lambda (s: Float): Float => 0.7, one_, 14, true);
    f.cap(flm, ctrl, fl[0] + 0.01, 0.7, 1, true);
    f.cap(flm, ctrl, fl[1] - 0.01, 0.7, 1, true);
    var sm := (fl[0] + fl[1]) * 0.5;
    var k := wingSect(sm);
    var axis := normalize(sub(f.pt(fl[1], 0.7, 0, -1), f.pt(fl[0], 0.7, 0, -1)));
    var pivot := sub(f.pt(sm, 0.66, -1, -1), scale(k.up, 0.09));
    // Flap tracks hanging under the wing.
    for var s in [fl[0] + 0.35, fl[1] - 0.35] do
    begin
      var pn := foilFrame(f, s, 0.62, -1);
      var p := pn[0]; var n := pn[1];
      flm.tube(GREY, [p, sum3(p, scale(n, 0.05), scale(k.cdir, 0.04)), sum3(p, scale(n, 0.07), scale(k.cdir, 0.12))], lambda (t: Float): Float => 0.007, 6, true);
    end;
    var lr := b.pair(['left flap', 'right flap'], [G_LWING, G_RWING], flm,
      function (side: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Flaps, (30 * PI) / 180)); end, pivot, axis);
    b.role(lr.l, Role.Flap(0)).role(lr.r, Role.Flap(1));
  end;

  // Ailerons.
  begin
    var al := TMesh.Create;
    f.skin(al, ctrl, ai[0], ai[1], 20, lambda (s: Float): Float => 0.755, one_, 14, true);
    f.cap(al, ctrl, ai[0], 0.755, 1, true);
    f.cap(al, ctrl, ai[1], 0.755, 1, true);
    var axis := normalize(sub(f.pt(ai[1], 0.78, 0, -1), f.pt(ai[0], 0.78, 0, -1)));
    var pivot := f.pt((ai[0] + ai[1]) * 0.5, 0.78, 0, -1);
    // Hinge brackets.
    for var s in [ai[0] + 0.3, ai[1] - 0.4] do
    begin
      var pn := foilFrame(f, s, 0.76, -1);
      al.rbox(ALU, add(pn[0], scale(pn[1], 0.012)), [0.004, 0.012, 0.03], 0.003, Q_ID);
    end;
    var lr := b.pair(['left aileron', 'right aileron'], [G_LWING, G_RWING], al,
      function (side: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Aileron(side), 0.35)); end, pivot, axis);
    b.role(lr.l, Role.Aileron(0)).role(lr.r, Role.Aileron(1));
  end;
end;

function wingStructure(f: TFoil): TMesh;
begin
  var m := TMesh.Create;
  var ribs: TVecArray := [];
  var s := 0.62;
  while s < 5.3 do
  begin
    // Ribs stop at the control surface webs; the tip bay is closed.
    var &to: Float;
    if s < FLAP[1] then &to := 0.68
    else if s < AILERON[1] then &to := 0.73
    else &to := 0.97;
    ribs.Add([s, 0.03, &to]);
    s := s + 0.305;
  end;
  structure(f, m, 0.45, SPAN - 0.1, [0.25, 0.64], ribs);
  result := m;
end;

// ---------------------------------------------------------------- tail

procedure tail(b: TBuilder);
var
  stab, fin: TFoil;

  function hinge(s: Float): Float;
  begin
    var k := stab.at(s);
    result := (4.16 - k.le[2]) / k.c;
  end;

  function fh(s: Float): Float;
  begin
    var k := fin.at(s);
    result := (4.3 + (0.12 * s) / 1.53 - k.le[2]) / k.c;
  end;

begin
  stab := TFoil.Create(function (s: Float): TSect
    begin
      var a := Abs(s);
      var le := 3.5 + (a / 1.7) * 0.38;
      var te := 4.58 - (a / 1.7) * 0.1;
      var c := te - le;
      var tf: Float := 1;
      if a > 1.58 then
      begin
        var u := Min((a - 1.58) / 0.12, 1);
        var k := 1 - Sqrt(Max(1 - u * u, 0));
        le := le + c * 0.25 * k;
        c := c - c * 0.25 * k;
        tf := Sqrt(Max(1 - u * u, 0));
      end;
      result := sect([s, 0.11, le], c, ZV, YV, tf);
    end, 0.1, 0);
  var m := TMesh.Create;
  stab.skin(m, WHITE.pat(pat.TAIL), -1.7, 1.7, 60, zero_, lambda (s: Float): Float => hinge(s) - 0.004, 24, false);
  stab.web(m, PRIMER, -1.7, 1.7, 30, lambda (s: Float): Float => hinge(s) - 0.004);
  for var s in [-1.0, 1.0] do
  begin
    var p := stab.pt(s * 0.9, 0.3, -1, -1);
    inspectionPlate(m, sub(p, [0, 0.0012, 0]), NEG_Y, ZV, 0.04, 4);
  end;
  var el := TMesh.Create;
  var ctrl := WHITE.pat(pat.CTRL);
  stab.skin(el, ctrl, -1.68, 1.68, 60, lambda (s: Float): Float => hinge(s) + 0.004, one_, 12, true);
  for var s in [-1.68, 1.68] do stab.cap(el, ctrl, s, hinge(s) + 0.004, 1, true);

  fin := TFoil.Create(function (s: Float): TSect
    begin
      var u := s / 1.53;
      var le := 3.98 - 0.98 * Pow(Max(1 - u, 0), 1.6);
      var te := 4.66 - 0.04 * u;
      var c := te - le;
      var tf: Float := 1;
      if s > 1.43 then
      begin
        var v := Min((s - 1.43) / 0.1, 1);
        var k := 1 - Sqrt(Max(1 - v * v, 0));
        le := le + c * 0.15 * k;
        c := c - c * 0.15 * k;
        tf := Sqrt(Max(1 - v * v, 0.05));
      end;
      result := sect([0, 0.27 + s, le], c, ZV, XV, tf);
    end, 0.09, 0);
  fin.skin(m, WHITE.pat(pat.TAIL), 0, 1.53, 40, zero_, lambda (s: Float): Float => fh(s) - 0.004, 24, false);
  fin.web(m, PRIMER, 0, 1.53, 20, lambda (s: Float): Float => fh(s) - 0.004);
  // Beacon on the fin tip, VOR whiskers, the white tail light.
  var top := fin.pt(1.5, 0.35, 0, -1);
  m.lathe(BLACK, add(top, [0, 0.01, 0]), YV, [V2(0.022, 0), V2(0.022, 0.012), V2(0, 0.012)], 16, false);
  m.lathe(mt(mat.LAMP, 0.9, 0.06, 0.03).x(lamp.BEACON), add(top, [0, 0.022, 0]), YV, [V2(0.018, 0), V2(0.018, 0.012), V2(0.013, 0.028), V2(0, 0.032)], 16, true);
  for var sx in [-1.0, 1.0] do
  begin
    var p := fin.pt(1.2, 0.08, 0, -1);
    m.tube(BLACK, [p, add(p, [sx * 0.38, 0.08, -0.2])], lambda (t: Float): Float => 0.005 - 0.002 * t, 6, true);
  end;
  m.lathe(mt(mat.LAMP, 0.95, 0.95, 0.95).x(lamp.TAIL), [0, 0.19, TAIL_Z + 0.004], ZV, [V2(0.012, 0), V2(0.012, 0.01), V2(0, 0.016)], 12, true);

  var ru := TMesh.Create;
  fin.skin(ru, ctrl, -0.05, 1.52, 40, lambda (s: Float): Float => fh(s) + 0.004, one_, 12, true);
  fin.cap(ru, ctrl, -0.05, fh(-0.05) + 0.004, 1, true);
  // Rudder and elevator control horns with their cable bolts.
  var hp: TVec := [0, 0.18, 4.36];
  ru.rbox(GREY, hp, [0.08, 0.012, 0.025], 0.004, Q_ID);
  for var sx in [-1.0, 1.0] do ru.bolt(STEEL, add(hp, [sx * 0.075, 0.012, 0]), YV, 0.004);
  var rax := normalize([0, 1.53, 0.12]);
  // Spars and ribs for the stump when either surface is broken off.
  var ts := TMesh.Create;
  structure(stab, ts, -1.6, 1.6, [0.22, 0.52], [v3(-1.3, 0.03, 0.56), v3(-0.9, 0.03, 0.56), v3(-0.5, 0.03, 0.56), v3(0.5, 0.03, 0.56), v3(0.9, 0.03, 0.56), v3(1.3, 0.03, 0.56)]);
  structure(fin, ts, 0.05, 1.45, [0.3, 0.6], [v3(0.4, 0.03, 0.72), v3(0.8, 0.03, 0.72), v3(1.2, 0.03, 0.72)]);
  var k := b.fixed('tail structure', G_TAIL, ts);
  b.role(k, Role.TailStructure);
  k := b.fixed('stabiliser', G_TAIL, m);
  b.role(k, Role.Stab);
  // The trim tab holds the elevator a little up or down from the stick.
  k := b.add('elevator', G_TAIL, el, Anim.hinge2(TDrive.Make(Input.Elevator, -0.4), TDrive.Make(Input.Trim, -0.5).offset(0.02)), [0, 0.11, 4.16], XV, -1);
  b.role(k, Role.Elevator);
  k := b.add('rudder', G_TAIL, ru, Anim.hinge(TDrive.Make(Input.Rudder, 0.42)), [0, 0.27, 4.3], rax, -1);
  b.role(k, Role.Rudder);
end;

// ---------------------------------------------------------------- engine, propeller

procedure engine(b: TBuilder);
begin
  var m := TMesh.Create;
  // Exhaust stack out of the lower right cowl, and the cowl flaps.
  var pts: TVecArray := [v3(0.18, -0.45, -2.35), v3(0.28, -0.6, -2.26), v3(0.32, -0.7, -2.17), v3(0.335, -0.75, -2.1)];
  m.tube(mt(mat.EXHAUST, 0.3, 0.28, 0.26), pts, lambda (t: Float): Float => 0.03 + 0.006 * smoothstep(0.85, 1, t), 16, false);
  var ed := normalize(sub(pts[3], pts[2]));
  m.tube(mt(mat.BLACK, 0.01, 0.01, 0.01), [sub(pts[3], scale(ed, 0.05)), add(pts[3], scale(ed, 0.001))], lambda (t: Float): Float => 0.029, 16, true);
  for var sx in [-1.0, 1.0] do
  begin
    var p: TVec := [0.17 * sx, sec(-2.12).bot + 0.015, -2.12];
    m.rbox(WHITE, p, [0.13, 0.004, 0.055], 0.003, qRotX(0.18));
  end;
  b.fixed('exhaust', G_ENGINE, m);

  // Spinner and blades.
  var sp := TMesh.Create;
  var prof: TVecArray := [];
  for var k := 0 to 16 do
  begin
    var h := (k / 16) * 0.42;
    prof.Add(V2(0.205 * Sqrt(Max(1 - Pow(h / 0.42, 2.2), 0)), h));
  end;
  sp.lathe(WHITE, [0, -0.035, NOSE_Z - 0.01], NEG_Z, prof, 40, true);
  sp.lathe(GREY, [0, -0.035, NOSE_Z - 0.01], NEG_Z, [V2(0.21, -0.012), V2(0.21, 0), V2(0, 0)], 40, false);
  for var k := 0 to 5 do
  begin
    var a := (k / 6) * TAU + 0.5;
    var p := add([0, -0.035, NOSE_Z - 0.03], scale([Cos(a), Sin(a), 0], 0.196));
    sp.screw(SCREW_STEEL, p, [Cos(a), Sin(a), -0.15], 0.005, k);
  end;
  var bladeM := mt(mat.PROP, 0.5, 0.5, 0.5);
  var blades := TMesh.Create;
  for var k := 0 to 1 do
  begin
    var bl := TMesh.Create;
    var blade := TFoil.Create(function (r: Float): TSect
      begin
        var beta := ArcTan(1.55 / (TAU * Max(r, 0.1))) + 0.035;
        var shank := smoothstep(0.24, 0.12, r);
        var c := 0.155 - 0.11 * Sqr((r - 0.55) / 0.42);
        c := c * (1 - shank) + 0.055 * shank;
        var tf := (0.18 - (0.11 * (r - 0.22)) / 0.75) / 0.1;
        tf := tf * (1 - shank) + 9 * shank;
        if r > 0.93 then
        begin
          var u := Min((r - 0.93) / 0.035, 1);
          var q := Sqrt(Max(1 - u * u, 0));
          c := c * (0.4 + 0.6 * q);
          tf := tf * Max(q, 0.05);
        end;
        var t := XV;
        var cdir := add(scale(t, -Cos(beta)), scale(ZV, Sin(beta)));
        var up := sub(scale(NEG_Z, Cos(beta)), scale(t, Sin(beta)));
        result := sect(sub(sub(add(PROP_HUB, [0, r, 0]), scale(cdir, 0.35 * c)), scale(up, 0.03 * c)), c, cdir, up, tf);
      end, 0.1, 0.035);
    blade.skin(bl, bladeM, 0.1, 0.965, 36, zero_, one_, 14, false);
    bl.transform(0, m4Mul(m4Translation(PROP_HUB), m4Mul(m4RotTrans(qRotZ(k * PI)), m4Translation(neg(PROP_HUB)))));
    blades.append(bl);
  end;
  var spin := Anim.hinge(TDrive.Make(Input.Prop, -1));
  var k := b.add('spinner', G_PROP, sp, spin, PROP_HUB, ZV, -1);
  b.role(k, Role.Prop);
  var prop := b.add('blades', G_PROP, blades, spin, PROP_HUB, ZV, -1);
  b.role(prop, Role.Prop);
  b.pieces[prop].vis := Vis_SlowProp;
  var disc := TMesh.Create;
  disc.disc(mt(mat.PROPDISC, 0.1, 0.1, 0.1), add(PROP_HUB, [0, 0, 0.005]), ZV, YV, 0.975, 64);
  var d := b.add('prop disc', G_PROP, disc, spin, PROP_HUB, ZV, -1);
  b.role(d, Role.Prop);
  b.pieces[d].vis := Vis_FastProp;
  b.pieces[d].glass := true;
  b.pieces[d].occluder := false;
  // Spinning blades are a blur, not something that shades the cowl.
  b.pieces[prop].occluder := false;
end;

// ---------------------------------------------------------------- landing gear

procedure gear(b: TBuilder);
begin
  var gap := 0.004;
  // Main legs: tapered spring-steel tubes swinging back into the belly.
  var leg := TMesh.Create;
  var &end: TVec := [1.152, -1.29, 0.3];
  leg.tube(PAINT_WHITE, [MAIN_ROOT, add(vlerp(MAIN_ROOT, &end, 0.5), [0, 0.01, 0]), &end], lambda (t: Float): Float => 0.036 - 0.01 * t, 14, true);
  leg.rbox(PAINT_WHITE, add(&end, [-0.005, 0, 0]), [0.012, 0.045, 0.035], 0.01, Q_ID);
  leg.lathe(GREY, MAIN_ROOT, normalize(sub(&end, MAIN_ROOT)), [V2(0.05, -0.02), V2(0.05, 0.05), V2(0.04, 0.07)], 16, false);
  // Brake caliper and its line.
  var cal := add(MAIN_AXLE, [-0.087, 0.075, 0.045]);
  leg.rbox(mt(mat.SATIN, 0.08, 0.08, 0.09), cal, [0.014, 0.03, 0.022], 0.006, qRotX(-0.5));
  leg.bolt(STEEL, add(cal, [-0.014, 0.012, 0]), [-1.0, 0.0, 0.0], 0.004);
  leg.bolt(STEEL, add(cal, [-0.014, -0.012, 0]), [-1.0, 0.0, 0.0], 0.004);
  var line: TVecArray := [];
  for var k := 0 to 8 do
  begin
    var t := k / 8;
    var kick: TVec := [0.0, 0.0, 0.0];
    if k = 0 then kick := [-0.02, 0.04, 0];
    line.Add(sum3(vlerp(MAIN_ROOT, &end, 1 - t), [0, 0, 0.04], kick));
  end;
  leg.tube(RUBBER, line, lambda (t: Float): Float => 0.0045, 6, false);
  var wh := TMesh.Create;
  wheel(wh, MAIN_AXLE, XV, MAIN_R, 0.075, 0.08, true);
  var lr := b.pair(['left main leg', 'right main leg'], [G_GEAR, G_GEAR], leg, Anim.MainLeg, MAIN_ROOT, ZV);
  b.role(lr.l, Role.Gear(1)).role(lr.r, Role.Gear(2));
  begin
    var w := b.pair(['left main wheel', 'right main wheel'], [G_GEAR, G_GEAR], wh,
      function (s: Integer): TAnim
      begin
        var leg_ := 2;
        if s < 0 then leg_ := 1;
        result := Anim.hinge(TDrive.Make(Input.Wheel(leg_), -1));
      end, MAIN_AXLE, XV, [lr.l, lr.r]);
    b.role(w.l, Role.Gear(1)).role(w.r, Role.Gear(2));
  end;
  // Main gear doors, closed with the gear up and down: one over the trough,
  // hinged on its inboard edge, and one over the wheel bay, hinged near the keel.
  begin
    var z0 := TROUGH_DOOR_Z; var z1 := BAY_Z - 0.003;
    var hinge: function (z: Float): TVec := function (z: Float): TVec
      begin
        var x := spanAt(MAIN_TROUGH, z)[0] + gap;
        result := [x, fuseBottomY(z, x), z];
      end;
    var h0 := hinge(z0); var h1 := hinge(z1);
    b.pair(['left trough door', 'right trough door'], [G_GEAR, G_GEAR], gearDoor(MAIN_TROUGH, z0, z1, gap),
      function (s: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Gear, -1.75).pulse(0, 0.12, 0.88, 1)); end, h0, sub(h1, h0));
  end;
  begin
    var z0 := BAY_Z + 0.003; var z1 := MAIN_BAY[1][0] - gap;
    var x := MAIN_BAY[0][1] + gap;
    var h0: TVec := [x, fuseBottomY(z0, x), z0]; var h1: TVec := [x, fuseBottomY(z1, x), z1];
    b.pair(['left bay door', 'right bay door'], [G_GEAR, G_GEAR], gearDoor(MAIN_BAY, z0, z1, gap),
      function (s: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Gear, -1.5).pulse(0, 0.12, 0.88, 1)); end, h0, sub(h1, h0));
  end;

  // Nose leg: oleo strut that steers, with torque links and a shimmy damper.
  var px := NOSE_PIVOT; var top := add(NOSE_PIVOT, [0, 0.04, 0]);
  var nl := TMesh.Create;
  nl.tube(PAINT_WHITE, [top, v3(0, -0.97, px[2])], lambda (t: Float): Float => 0.044 - 0.004 * t, 18, true);
  nl.tube(STEEL, [sub(px, [0.1, 0, 0]), add(px, [0.1, 0, 0])], lambda (t: Float): Float => 0.02, 12, true);
  nl.rbox(PAINT_WHITE, add(px, [0, -0.02, 0]), [0.06, 0.04, 0.032], 0.012, Q_ID);
  nl.lathe(GREY, [0, -0.66, px[2]], YV, [V2(0.058, 0), V2(0.058, 0.035), V2(0.045, 0.045)], 20, false);
  // Shimmy damper alongside the strut, so it folds into the bay with it.
  var dmp: TVecArray := [v3(0.064, -0.62, px[2] + 0.02), v3(0.064, -0.79, px[2] + 0.02)];
  nl.tube(mt(mat.SATIN, 0.1, 0.1, 0.11), dmp, lambda (t: Float): Float => 0.016, 10, true);
  nl.tube(CHROME, [dmp[1], sub(dmp[1], [0, 0.07, 0])], lambda (t: Float): Float => 0.006, 8, true);
  for var y in [-0.64, -0.86] do nl.tube(GREY, [v3(0.04, y, px[2] + 0.02), v3(0.064, y, px[2] + 0.02)], lambda (t: Float): Float => 0.008, 8, true);
  nl.rbox(GREY, [0, -0.94, px[2] + 0.044], [0.03, 0.012, 0.012], 0.004, Q_ID);
  var nleg := b.add('nose leg', G_GEAR, nl, Anim.NoseLeg, NOSE_PIVOT, XV, -1);
  b.role(nleg, Role.Gear(0));

  var fk := TMesh.Create;
  fk.tube(CHROME, [v3(0, -0.72, px[2]), v3(0, -1.09, px[2])], lambda (t: Float): Float => 0.031, 16, true);
  var crown: TVec := [0, -1.105, px[2] + 0.01];
  fk.rbox(PAINT_WHITE, crown, [0.105, 0.022, 0.05], 0.012, Q_ID);
  for var sx in [-1.0, 1.0] do
  begin
    var a := add(crown, [sx * 0.088, 0, 0]);
    var c := add(NOSE_AXLE, [sx * 0.088, 0, 0]);
    var mid := vlerp(a, c, 0.5);
    var dir := normalize(sub(c, a));
    fk.rbox(PAINT_WHITE, mid, [0.008, vlength(sub(c, a)) * 0.5 + 0.02, 0.025], 0.006, qArc(YV, neg(dir)));
    fk.bolt(STEEL, add(c, [sx * 0.008, 0, 0]), [sx, 0, 0], 0.007);
  end;
  fk.rbox(GREY, [0, -1.1, px[2] + 0.044], [0.03, 0.012, 0.012], 0.004, Q_ID);
  var fork := b.add('nose fork', G_GEAR, fk, Anim.slide(TDrive.Make(Input.Compress(0), 1), YV), NOSE_PIVOT, YV, nleg);
  b.role(fork, Role.Gear(0));
  var nw := TMesh.Create;
  wheel(nw, NOSE_AXLE, XV, NOSE_R, 0.062, 0.065, false);
  var k := b.add('nose wheel', G_GEAR, nw, Anim.hinge(TDrive.Make(Input.Wheel(0), -1)), NOSE_AXLE, XV, fork);
  b.role(k, Role.Gear(0));
  // Torque links: two arms meeting at an apex behind the strut.
  var u: TVec := [0, -0.94, px[2] + 0.05]; var l: TVec := [0, -1.1, px[2] + 0.05];
  var apex := add(scale(add(u, l), 0.5), [0, 0, Sqrt(0.095 * 0.095 - 0.08 * 0.08)]);
  for var li := 0 to 1 do
  begin
    var a, c: TVec; var lanim: TAnim; var parent: Integer; var name: String;
    if li = 0 then begin a := u; c := apex; lanim := Anim.LinkUpper; parent := nleg; name := 'upper torque link'; end
    else begin a := l; c := apex; lanim := Anim.LinkLower; parent := fork; name := 'lower torque link'; end;
    var lk := TMesh.Create;
    for var sx in [-1.0, 1.0] do
    begin
      var off: TVec := [sx * 0.018, 0, 0];
      lk.rbox(GREY, add(scale(add(a, c), 0.5), off), [0.004, 0.012, vlength(sub(c, a)) * 0.5 + 0.008], 0.004, qArc(ZV, normalize(sub(c, a))));
    end;
    lk.tube(STEEL, [sub(a, [0.026, 0, 0]), add(a, [0.026, 0, 0])], lambda (t: Float): Float => 0.006, 8, true);
    lk.tube(STEEL, [sub(c, [0.026, 0, 0]), add(c, [0.026, 0, 0])], lambda (t: Float): Float => 0.006, 8, true);
    k := b.add(name, G_GEAR, lk, lanim, a, XV, parent);
    b.role(k, Role.Gear(0));
  end;

  // Nose gear doors, following the cowl bottom.
  var dr := TMesh.Create;
  var nz0 := NOSE_BAY[0] + 0.01; var nz1 := NOSE_BAY[1] - 0.01;
  dr.patch(WHITE, 16, 6, true, function (a, c: Float): TSP
    begin
      var z := nz0 + (nz1 - nz0) * a;
      var x := 0.002 + 0.128 * c;
      result := SP([x, fuseBottomY(z, x) - 0.002, z], z, x, 0);
    end);
  dr.patch(PRIMER, 16, 6, false, function (a, c: Float): TSP
    begin
      var z := nz0 + (nz1 - nz0) * a;
      var x := 0.002 + 0.128 * c;
      result := SP([x, fuseBottomY(z, x) + 0.004, z], z, x, 0);
    end);
  var h0: TVec := [0.13, fuseBottomY(nz0, 0.13), nz0];
  var h1: TVec := [0.13, fuseBottomY(nz1, 0.13), nz1];
  b.pair(['left nose door', 'right nose door'], [G_ENGINE, G_ENGINE], dr,
    function (s: Integer): TAnim begin result := Anim.hinge(TDrive.Make(Input.Gear, 1.45).smooth(0, 0.12)); end, h0, sub(h1, h0));
end;

// ---------------------------------------------------------------- gear kinematics

function compAt(const comp: TFloatArray; i: Integer): Float;
begin
  if (i >= 0) and (i < comp.Length) and not IsUndef(Variant(comp[i])) then result := comp[i] else result := 0;
end;

// Where the Cessna's gear legs and torque links are (mat4, piece frame at
// rest -> posed): the nose leg folds back and steers, the links scissor with
// the oleo, the main legs swing back and up and flex with the load. `legs`
// is how far the legs have come down (0..1), `steer` the nose wheel angle,
// `comp` each oleo's travel.
function kinematics(anim: TAnim; p: TPiece; legs, steer: Float; const comp: TFloatArray): TMat4;

  function hinge(a: Float): TMat4;
  begin
    result := m4Hinge(p.pivot, p.axis, a);
  end;

  function ang(d: Float; upper: Boolean): Float;
  begin
    var half := d * 0.5;
    var h := Sqrt(Max(0.095 * 0.095 - half * half, 0));
    if upper then result := ArcTan2(-h, -half) else result := ArcTan2(-h, half);
  end;

  // Torque link angles for a given oleo compression.
  function link(c: Float; upper: Boolean): Float;
  begin
    result := ang(0.16 - c, upper) - ang(0.16, upper);
  end;

  function around(const q: TQuat; const at: TVec): TMat4;
  begin
    result := m4Mul(m4Translation(at), m4Mul(m4RotTrans(q), m4Translation(neg(at))));
  end;

begin
  if anim.kind = 'noseLeg' then
    exit(around(qMul(qRotX(-(1 - legs) * NOSE_FOLD), qRotY(-steer)), p.pivot));
  // The links sit behind the strut: mirrored fore and aft, the angles change sign.
  if anim.kind = 'linkUpper' then exit(hinge(-link(compAt(comp, 0), true)));
  if anim.kind = 'linkLower' then exit(hinge(-link(compAt(comp, 0), false)));
  if anim.kind = 'mainLeg' then
  begin
    var side := anim.side;
    var root := vmulX(MAIN_ROOT, side); var axle := vmulX(MAIN_AXLE, side); var stowed := vmulX(MAIN_STOWED, side);
    var up := qArc(normalize(sub(axle, root)), normalize(sub(stowed, root)));
    var ci := 2;
    if side < 0 then ci := 1;
    var q := qMul(qSlerp([0.0, 0.0, 0.0, 1.0], up, 1 - legs), qRotZ((side * compAt(comp, ci)) / 1.07));
    exit(around(q, root));
  end;
  result := M4I;
end;

// ---------------------------------------------------------------- cabin (port of cabin.rs)


  // PANEL_Z (a function: see tools/const2fn.py)
function PANEL_Z: Float;
begin
  result := C172_PANEL_Z;
end;


  // FLOOR_Y (a function: see tools/const2fn.py)
function FLOOR_Y: Float;
begin
  result := C172_FLOOR_Y;
end;

function GEAR_PIVOT: TVec; begin result := [-0.185, -0.185, PANEL_Z]; end;

var
  FCabinMats: array of TMat;

function cabinMat(i: Integer): TMat;
begin
  if FCabinMats.Length = 0 then
    FCabinMats := [
      mt(mat.PLASTIC, 0.035, 0.036, 0.038),  // PANEL_COL
      mt(mat.PLASTIC, 0.3, 0.29, 0.27),      // TRIM
      mt(mat.FABRIC, 0.085, 0.09, 0.105),    // UPHOLSTERY
      mt(mat.FABRIC, 0.05, 0.055, 0.065),    // STRAP
      mt(mat.PLASTIC, 0.02, 0.02, 0.022),    // KNOB
      mt(mat.PLASTIC, 0.34, 0.33, 0.31)      // SURROUND
    ];
  result := FCabinMats[i];
end;

function PANEL_COL: TMat; begin result := cabinMat(0); end;
function TRIM_COL: TMat; begin result := cabinMat(1); end; // JS TRIM (Trim is an RTL function)
function UPHOLSTERY: TMat; begin result := cabinMat(2); end;
function STRAP_COL: TMat; begin result := cabinMat(3); end; // JS STRAP (clashes with strap())
function KNOB: TMat; begin result := cabinMat(4); end;
function SURROUND: TMat; begin result := cabinMat(5); end;

// (instrument, x, y, face radius)
function GAUGES: TVecArray;
begin
  result := [
    V4(gauge.ASI, -0.365, 0.09, 0.04),
    V4(gauge.AI, -0.27, 0.09, 0.04),
    V4(gauge.ALT, -0.175, 0.09, 0.04),
    V4(gauge.TC, -0.365, -0.005, 0.04),
    V4(gauge.HI, -0.27, -0.005, 0.04),
    V4(gauge.VSI, -0.175, -0.005, 0.04),
    V4(gauge.MP, 0.39, 0.1, 0.029),
    V4(gauge.TACH, 0.46, 0.1, 0.029),
    V4(gauge.EGT, 0.25, 0.035, 0.03),
    V4(gauge.CDI, -0.075, 0.09, 0.04),
    V4(gauge.ADF, -0.075, -0.005, 0.04),
    V4(gauge.CLOCK, 0.25, 0.1, 0.029),
    V4(gauge.SUCTION, 0.32, 0.1, 0.026),
    V4(gauge.AMPS, -0.47, -0.055, 0.026),
    V4(gauge.FUEL_L, -0.47, 0.095, 0.029),
    V4(gauge.FUEL_R, -0.47, 0.02, 0.029),
    V4(gauge.OIL_T, -0.365, -0.1, 0.029),
    V4(gauge.OIL_P, -0.27, -0.125, 0.029),
    V4(gauge.CHT, -0.175, -0.1, 0.029)
  ];
end;

function GAUGE_LAYOUT: TVecArray;
begin
  result := GAUGES;
end;

function STACK: TVec; begin result := [-0.022, 0.162, -0.128, 0.152]; end; // x0, x1, y0, y1

procedure lining(m: TMesh); forward;
procedure windowTrim(m: TMesh); forward;
procedure doorTrim(m: TMesh); forward;
procedure panel(m: TMesh); forward;
procedure seats(m: TMesh); forward;
procedure fittings(m: TMesh); forward;
procedure extras(m: TMesh); forward;
procedure controls(b: TBuilder); forward;
procedure switches(b: TBuilder); forward;
procedure glass(b: TBuilder); forward;
procedure strap(m: TMesh; mm: TMat; const a, c, n: TVec; w, t: Float); forward;

procedure cabin(b: TBuilder);
begin
  var m := TMesh.Create;
  lining(m);
  windowTrim(m);
  doorTrim(m);
  panel(m);
  seats(m);
  fittings(m);
  extras(m);
  b.fixed('cabin', G_FUSE, m);
  controls(b);
  switches(b);
  glass(b);
end;

function corners: TVecArray;
begin
  result := [V2(-1, -1), V2(1, -1), V2(1, 1), V2(-1, 1)];
end;

// Quad with a [-1, 1] local frame, facing ax x ay.
procedure rect(m: TMesh; mm: TMat; const c, ax, ay: TVec; hx, hy: Float);
begin
  var n := normalize(cross(ax, ay));
  var base := m.count;
  for var uv in corners do m.push(add(c, add(scale(ax, uv[0] * hx), scale(ay, uv[1] * hy))), n, uv, mm, 0);
  m.idx.Add(base); m.idx.Add(base + 1); m.idx.Add(base + 2); m.idx.Add(base); m.idx.Add(base + 2); m.idx.Add(base + 3);
end;

// A printed legend (b747/deck.rs `rect` with a LEGEND material): uv x spans
// -asp..asp, the aspect rides in the wear channel; style 0, string `text`.
procedure legend(m: TMesh; const c: TVec; hx, hy: Float; const text: String);
begin
  var mm := mt(mat.PLASTIC, 0.035, 0.036, 0.038).pat(pat.LEGEND).x(16 * sid(text));
  var asp := hx / hy;
  var base := m.count;
  for var uv in corners do m.push(add(c, [uv[0] * hx, uv[1] * hy, 0]), ZV, [uv[0] * asp, uv[1]], mm, asp);
  m.idx.Add(base); m.idx.Add(base + 1); m.idx.Add(base + 2); m.idx.Add(base); m.idx.Add(base + 2); m.idx.Add(base + 3);
end;

function inner(z: Float): TSec;
begin
  result := sec(z);
  result.w := result.w - 0.035;
  result.top := result.top - 0.045;
end;

// Half width of the cabin lining at station z, height y.
function innerX(z, y: Float): Float;
begin
  var s := inner(z);
  var a: Float := 0; var c: Float := PI;
  for var i := 0 to 29 do
  begin
    var mid := (a + c) * 0.5;
    if secPt(s, mid)[1] > y then a := mid else c := mid;
  end;
  result := secPt(s, (a + c) * 0.5)[0];
end;

// Height of the cabin lining's roof at station z, lateral position x.
function innerTopY(z, x: Float): Float;
begin
  var s := inner(z);
  x := Abs(x);
  var a: Float := 0; var c: Float := FRAC_PI_2_;
  for var i := 0 to 29 do
  begin
    var mid := (a + c) * 0.5;
    if secPt(s, mid)[0] < x then a := mid else c := mid;
  end;
  result := secPt(s, (a + c) * 0.5)[1];
end;

procedure cover(m: TMesh; mm: TMat; const outline: TVecArray; top: Float; const walls: array of Boolean); forward;

function floorY(z: Float): Float;
begin
  if z > -1.62 then result := FLOOR_Y else result := FLOOR_Y + (-1.62 - z) * 0.28;
end;

procedure lining(m: TMesh);
begin
  var z0 := -2.03;
  var z1 := 1.55;
  // Side walls and headliner, one side then its mirror (windows cut in the shader).
  var nz := 110; var nt := 60;
  var side := TMesh.Create;
  var rows: TSPRows := [];
  for var i := 0 to nz do
  begin
    var z := z0 + ((z1 - z0) * i) / nz;
    var s := inner(z);
    var a: Float := 0; var c: Float := PI;
    for var k := 0 to 29 do
    begin
      var mid := (a + c) * 0.5;
      if secPt(s, mid)[1] > FLOOR_Y - 0.015 then a := mid else c := mid;
    end;
    var thf := a;
    var arc: Float := 0;
    var prev := secPt(s, 0);
    var row: TSPRow := [];
    for var k := 0 to nt do
    begin
      var p := secPt(s, (k / nt) * thf);
      arc := arc + Hypot2(p[0] - prev[0], p[1] - prev[1]);
      prev := p;
      row.Add(SP([p[0], p[1], z], z, arc, 0));
    end;
    rows.Add(row);
  end;
  side.grid(TRIM_COL.pat(pat.LINING), rows, false, true);
  for var i := 0 to side.count - 1 do
  begin
    var y := side.pos[i * 3 + 1];
    var c: TVec;
    if y > 0.47 then c := [0.5, 0.49, 0.46]
    else if y < -0.36 then c := [0.1, 0.1, 0.1]
    else c := [0.3, 0.29, 0.27];
    side.col[i * 4] := c[0];
    side.col[i * 4 + 1] := c[1];
    side.col[i * 4 + 2] := c[2];
    if y > 0.47 then side.mat[i * 4] := mat.FABRIC;
  end;
  var l := side.mirrorX;
  m.append(side);
  m.append(l);
  // Baggage bulkhead.
  begin
    var s := inner(z1);
    var ring: TVecArray := [];
    for var k := 0 to 47 do
    begin
      var p := secPt(s, (k / 48) * TAU);
      ring.Add([p[0], Max(p[1], FLOOR_Y), z1]);
    end;
    m.fan(TRIM_COL, [0, 0, z1], ring, NEG_Z);
  end;
  // Carpet, rising toward the firewall in the footwells, with the nose wheel hump.
  var carpet := mt(mat.FABRIC, 0.045, 0.048, 0.055).pat(pat.CARPET);
  m.patch(carpet, 80, 16, false, function (a, c: Float): TSP
    begin
      var z := z0 + (z1 - z0) * a;
      var x := (c - 0.5) * 2 * (innerX(z, floorY(z)) + 0.008);
      result := SP([x, floorY(z), z], z, x, 0);
    end);
  // The nose wheel stows under the hump, through a notch in the firewall.
  cover(m, carpet, [V2(-2.07, -0.17), V2(-1.86, -0.17), V2(-1.86, 0.17), V2(-2.07, 0.17)], -0.29, [true, true, true, false]);
  // The main gear legs fold into troughs under the rear floor, the wheels into tubs in the baggage area.
  var tubs := TMesh.Create;
  cover(tubs, carpet, [V2(0.2, 0.355), V2(1.13, 0.17), V2(1.13, 0.46), V2(0.2, 0.46)], -0.455, [true, false, true, true]);
  cover(tubs, carpet, [V2(1.13, 0.0), V2(1.549, 0.0), V2(1.549, 0.46), V2(1.13, 0.46)], -0.235, [false, true, true, true]);
  m.append(tubs.mirrorX);
  m.append(tubs);
  // Firewall (inside the lining at its front edge).
  for var xxy in [v3(-0.55, -0.145, -0.47), v3(-0.145, 0.145, -0.3), v3(0.145, 0.55, -0.47)] do
  begin
    var x0 := xxy[0]; var x1 := xxy[1]; var y0 := xxy[2];
    m.patch(GREY, 6, 6, false, function (a, c: Float): TSP
      begin
        var x := x0 + (x1 - x0) * a;
        var top := Min(0.3, innerTopY(-2.03, x) - 0.005);
        var y := y0 + (top - y0) * c;
        x := MathSign(x) * Min(Abs(x), innerX(-2.03, y) - 0.005);
        result := SP([x, y, -2.03], x, y, 0);
      end);
  end;
  // Seat rails.
  for var xs in [-0.27, 0.27] do
    for var dx in [-0.15, 0.15] do
      m.rbox(ALU.pat(pat.KNURL), [xs + dx, FLOOR_Y + 0.008, -0.62], [0.012, 0.009, 0.42], 0.003, Q_ID);
  // Door armrests, handles and window latches; vents, sun visors.
  for var sx in [-1.0, 1.0] do
  begin
    m.rbox(mt(mat.PLASTIC, 0.22, 0.21, 0.2), [sx * 0.515, -0.07, -0.95], [0.035, 0.028, 0.2], 0.02, Q_ID);
    var hx := innerX(-0.62, -0.01);
    m.rbox(BLACK, [sx * (hx - 0.004), -0.01, -0.62], [0.004, 0.025, 0.06], 0.004, Q_ID);
    m.rbox(CHROME, [sx * (hx - 0.016), -0.01, -0.62], [0.008, 0.008, 0.05], 0.006, qRotX(0.3));
    var c: TVec := [sx * 0.47, 0.545, -0.93];
    m.lathe(KNOB, c, [-sx * 0.3, -1, 0.5], [V2(0.03, -0.004), V2(0.03, 0), V2(0.024, 0.006), V2(0.02, 0.006)], 20, false);
    m.dome(mt(mat.PLASTIC, 0.12, 0.12, 0.12), c, [-sx * 0.3, -1, 0.5], 0.02, 0.012, 14, 0);
    m.rbox(mt(mat.PLASTIC, 0.06, 0.07, 0.06), [sx * 0.27, 0.565, -0.93], [0.16, 0.004, 0.065], 0.004, qRotX(0.12));
    m.tube(CHROME, [v3(sx * 0.1, 0.575, -0.995), v3(sx * 0.44, 0.575, -0.995)], lambda (t: Float): Float => 0.004, 6, true);
  end;
  // Dome light.
  m.lathe(mt(mat.PLASTIC, 0.7, 0.7, 0.66), [0, inner(-0.2).top, -0.2], NEG_Y, [V2(0.04, 0), V2(0.04, 0.006), V2(0.032, 0.012), V2(0, 0.014)], 20, true);
end;

// A carpeted box rising from the floor over an outline in (z, x): a flat top
// and the side walls whose edges are flagged; trimmed to lean against the lining.
procedure cover(m: TMesh; mm: TMat; const outline: TVecArray; top: Float; const walls: array of Boolean);

  function at(z, x, y: Float): TVec;
  begin
    result := [MathSign(x) * Min(Abs(x), innerX(z, y) - 0.008), y, z];
  end;

begin
  var base := FLOOR_Y - 0.01;
  var ring: TVecArray := [];
  for var k := 0 to outline.Length - 1 do
  begin
    var a := outline[k]; var b := outline[(k + 1) mod outline.Length];
    var rows: TSPRows := [];
    for var i := 0 to 8 do
    begin
      var t := i / 8;
      var z := a[0] + (b[0] - a[0]) * t; var x := a[1] + (b[1] - a[1]) * t;
      if i < 8 then ring.Add(at(z, x, top));
      var p := at(z, x, base); var q := at(z, x, top);
      rows.Add([SP(p, z + x, p[1], 0), SP(q, z + x, q[1], 0)]);
    end;
    if walls[k] then m.grid(mm, rows, false, false);
  end;
  var c: TVec := [0.0, 0.0, 0.0];
  for var p in ring do c := add(c, p);
  c := scale(c, 1 / ring.Length);
  m.fan(mm, c, ring, YV);
end;

// ---------------------------------------------------------------- window trim

  // Scale on the polar angle so the (z, angle) plane is roughly isotropic.

  // POLAR_R (a function: see tools/const2fn.py)
function POLAR_R: Float;
begin
  result := 0.55;
end;

function v2add(const a, b: TVec): TVec; begin result := [a[0] + b[0], a[1] + b[1]]; end;
function v2scale(const a: TVec; s: Float): TVec; begin result := [a[0] * s, a[1] * s]; end;
function v2lerp(const a, b: TVec; t: Float): TVec; begin result := [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]; end;

// Where a ray from the waist centre of section s at polar angle phi
// (0 straight up, positive toward the right) meets it.
function rayHit(const s: TSec; phi: Float): TVec;
begin
  var a := Min(Abs(phi), PI);
  var lo: Float := 0; var hi: Float := PI;
  for var i := 0 to 23 do
  begin
    var mid := (lo + hi) * 0.5;
    var p := secPt(s, mid);
    if ArcTan2(p[0], p[1] - s.mid) < a then lo := mid else hi := mid;
  end;
  var p := secPt(s, (lo + hi) * 0.5);
  if phi < 0 then result := [-p[0], p[1]] else result := [p[0], p[1]];
end;

type
  TSurfFn = function(const q: TVec): TVec;

function skinAt(const q: TVec): TVec;
begin
  var p := rayHit(sec(q[0]), q[1] / POLAR_R);
  result := [p[0], p[1], q[0]];
end;

function linAt(const q: TVec): TVec;
begin
  var p := rayHit(inner(q[0]), q[1] / POLAR_R);
  result := [p[0], p[1], q[0]];
end;

function surfN(f: TSurfFn; const q: TVec): TVec;
begin
  var e := 0.002;
  var dz := sub(f([q[0] + e, q[1]]), f([q[0] - e, q[1]]));
  var dp := sub(f([q[0], q[1] + e]), f([q[0], q[1] - e]));
  result := normalize(cross(dz, dp));
end;

function skinWindow(const q: TVec): Float;
begin
  result := window(skinAt(q));
end;

// Unit direction in the plane away from the opening (up the distance field).
function away(const q: TVec): TVec;
begin
  var e := 0.002;
  var g: TVec := [skinWindow([q[0] + e, q[1]]) - skinWindow([q[0] - e, q[1]]), skinWindow([q[0], q[1] + e]) - skinWindow([q[0], q[1] - e])];
  var l := Hypot2(g[0], g[1]);
  if l > 1e-12 then result := [g[0] / l, g[1] / l] else result := [0.0, 0.0];
end;

// The edge of the skin's opening round centre c, every ~8 mm, closed.
function traceOpening(const c: TVec): TVecArray;
begin
  var n := 720;
  var raw: TVecArray := [];
  for var k := 0 to n - 1 do
  begin
    var a := (k / n) * TAU;
    var d: TVec := [Cos(a), Sin(a)];
    var step := 0.008;
    var t: Float := 0;
    while (t < 1.6) and (skinWindow(v2add(c, v2scale(d, t + step))) < 0) do t := t + step;
    var lo := t; var hi := t + step;
    for var i := 0 to 17 do
    begin
      var mm := (lo + hi) * 0.5;
      if skinWindow(v2add(c, v2scale(d, mm))) < 0 then lo := mm else hi := mm;
    end;
    raw.Add(v2add(c, v2scale(d, (lo + hi) * 0.5)));
  end;
  // Even spacing along the skin.
  var pts: TVecArray := [];
  for var q in raw do pts.Add(skinAt(q));
  var acc: TFloatArray := [0.0];
  for var k := 0 to n - 1 do acc.Add(acc[k] + vlength(sub(pts[(k + 1) mod n], pts[k])));
  var total := acc[n];
  var mN := Round(MathRound(total / 0.008));
  result := [];
  var j := 0;
  for var i := 0 to mN - 1 do
  begin
    var s := (total * i) / mN;
    while acc[j + 1] < s do Inc(j);
    var t := (s - acc[j]) / Max(acc[j + 1] - acc[j], 1e-9);
    result.Add(v2lerp(raw[j], raw[(j + 1) mod n], t));
  end;
end;

type
  TFrameP = record
    q, g, s, ns, u, nl: TVec;
    k: Float;
  end;

  TScrewAt = record
    p, n: TVec;
    seed: Float;
  end;
  TScrewArray = array of TScrewAt;

  TCutFn = function(const p: TVec): Boolean;

  TRun = record
    g, t: TSPRows;
  end;

// One window's frame from inside: a rubber gasket where the glass meets the
// skin, a reveal straight in to the lining, and a moulded surround with a
// rounded lip that laps over the lining's cut edge. Returns screw points.
function frameWindow(m: TMesh; const c: TVec; flange: Float; cut: TCutFn): TScrewArray;

  function onLin(const p: TFrameP; a, h, w: Float): TVec;
  begin
    result := sub(linAt(v2add(p.q, v2scale(p.g, a * p.k))), scale(p.nl, h));
  end;

begin
  var opening := traceOpening(c);
  var pts: array of TFrameP := [];
  for var q in opening do
  begin
    var fp: TFrameP;
    fp.q := q;
    fp.g := away(q);
    fp.s := skinAt(q);
    fp.ns := surfN(skinAt, q);
    fp.u := normalize(sub(skinAt(v2add(q, v2scale(fp.g, 0.003))), fp.s));
    var l := linAt(q);
    fp.nl := surfN(linAt, q);
    fp.k := 0.003 / Max(vlength(sub(linAt(v2add(q, v2scale(fp.g, 0.003))), l)), 1e-6);
    pts.Add(fp);
  end;
  // How far out the surround has to reach to cover the lining's cut.
  var need := flange;
  for var p in pts do
  begin
    var a: Float := 0;
    while (a < 0.08) and (window(linAt(v2add(p.q, v2scale(p.g, a * p.k)))) < 0.006) do a := a + 0.002;
    need := Max(need, a + 0.008);
  end;
  var w := Min(need, 0.075);
  var flangeProf: TVecArray := [V2(-0.004, 0.0065), V2(-0.001, 0.0105), V2(0.004, 0.0125), V2(0.01, 0.0118), V2(0.3, 0.0085),
                                V2(0.55, 0.0055), V2(0.78, 0.003), V2(0.93, 0.0015), V2(1.0, 0.0006)];
  var gasket: TSPRows := [];
  var trim: TSPRows := [];
  var arc: Float := 0;
  var screws: TScrewArray := [];
  var runs: array of TRun := [];
  var n := pts.Length;
  for var i := 0 to n do
  begin
    var p := pts[i mod n];
    if i > 0 then arc := arc + vlength(sub(p.s, pts[i - 1].s));
    if cut(p.s) then
    begin
      // Hidden (under the glareshield): end this run here.
      if gasket.Length > 1 then
      begin
        var r: TRun; r.g := gasket; r.t := trim;
        runs.Add(r);
      end;
      gasket := [];
      trim := [];
      continue;
    end;
    var s := p.s; var ns := p.ns; var u := p.u;
    gasket.Add([
      SP(sub(sub(s, scale(u, 0.009)), scale(ns, 0.0012)), arc, 0, 0),
      SP(sub(sub(s, scale(u, 0.007)), scale(ns, 0.004)), arc, 0.003, 0),
      SP(sub(sub(s, scale(u, 0.0035)), scale(ns, 0.0062)), arc, 0.007, 0),
      SP(sub(add(s, scale(u, 0.002)), scale(ns, 0.0072)), arc, 0.012, 0)
    ]);
    var row: TSPRow := [SP(sub(add(s, scale(u, 0.0005)), scale(ns, 0.0055)), arc, 0, 0)];
    // The reveal: straight in from the skin to the lip.
    var lip := onLin(p, -0.004, 0.0065, w);
    for var t in [0.33, 0.66] do row.Add(SP(vlerp(s, lip, t), arc, 0.045 * t, 0));
    for var ah in flangeProf do
    begin
      var a := ah[0];
      if a > 0.02 then a := a * w;
      row.Add(SP(onLin(p, a, ah[1], w), arc, 0.05 + a, 0));
    end;
    trim.Add(row);
    if (FMod(arc / 0.23, 1) < 0.008 / 0.23) and (arc > 0.05) then
    begin
      var sc: TScrewAt;
      sc.p := onLin(p, 0.55 * w, 0.0055 + 0.0006, w);
      sc.n := neg(p.nl);
      sc.seed := arc;
      screws.Add(sc);
    end;
  end;
  if gasket.Length > 1 then
  begin
    var r: TRun; r.g := gasket; r.t := trim;
    runs.Add(r);
  end;
  for var run in runs do
    for var e := 0 to 1 do
    begin
      var rows: TSPRows; var mm: TMat; var probe: Integer;
      if e = 0 then begin rows := run.g; mm := RUBBER; probe := 1; end
      else begin rows := run.t; mm := SURROUND; probe := 5; end;
      var start := m.count;
      var nc := rows[0].Length;
      m.grid(mm, rows, false, false);
      // Face the cabin (probe a point on the lip / the gasket's crown).
      var vi := start + (rows.Length div 2) * nc + probe;
      var pv := m.getPos(vi);
      var inward: TVec := [-pv[0], (0.1 - pv[1]) * 0.5, 0];
      if vlength(inward) < 0.05 then inward := NEG_Y;
      if dot(m.getNrm(vi), inward) < 0 then
        for var k := start * 3 to m.nrm.Length - 1 do m.nrm[k] := -m.nrm[k];
    end;
  result := screws;
end;

// A Phillips screw in a cup washer, painted over with the trim.
procedure trimScrew(m: TMesh; const p, n: TVec; seed: Float);
begin
  m.lathe(mt(mat.PLASTIC, 0.3, 0.29, 0.275), p, n, [V2(0.0046, 0), V2(0.0046, 0.0005), V2(0.0034, 0.0013), V2(0, 0.0013)], 16, false);
  m.screw(mt(mat.SCREW, 0.32, 0.31, 0.29).x(1), add(p, scale(n, 0.001)), n, 0.0026, seed);
end;

function never_(const p: TVec): Boolean;
begin
  result := false;
end;

function underGs(const p: TVec): Boolean;
begin
  result := (p[2] < PANEL_Z - 0.02) and (p[1] < 0.3) and (Abs(p[0]) < 0.47);
end;

procedure windowTrim(m: TMesh);

  function phi(z, y: Float): Float;
  begin
    var s := sec(z);
    var p := secPt(s, fuseTh(z, y));
    result := ArcTan2(p[0], p[1] - s.mid) * POLAR_R;
  end;

begin
  var side := TMesh.Create;
  var screws: TScrewArray := [];
  // Door window and rear side window, right side (mirrored below).
  for var sc in frameWindow(side, [-0.9, phi(-0.9, 0.3)], 0.03, never_) do screws.Add(sc);
  for var sc in frameWindow(side, [0.05, phi(0.05, 0.3)], 0.03, never_) do screws.Add(sc);
  for var sc in screws do trimScrew(side, sc.p, sc.n, sc.seed);
  m.append(side.mirrorX);
  m.append(side);
  // Windshield (both sides at once) and the rear window in the roof; ahead of
  // the panel the windshield's lower edge runs under the glareshield.
  var s := frameWindow(m, [-1.4, 0], 0.034, underGs);
  for var sc in frameWindow(m, [1.16, 0], 0.03, never_) do s.Add(sc);
  for var sc in s do trimScrew(m, sc.p, sc.n, sc.seed);
end;

// The doors from inside: the opening window's hinge and latch, a map pocket, a pull strap.
procedure doorTrim(m: TMesh);
begin
  var z0 := -1.02;
  var z1 := -0.6;
  var d := TMesh.Create;
  var hinge: TVecArray := [];
  for var k := 0 to 12 do hinge.Add(onSide(z0 + ((z1 - z0) * k) / 12, 0.507, 1, -0.01)[0]);
  d.tube(mt(mat.ALU, 0.5, 0.5, 0.52), hinge, lambda (t: Float): Float => 0.0042, 10, true);
  for var k := 0 to 6 do
  begin
    var p := onSide(z0 + 0.02 + k * 0.063, 0.507, 1, -0.01)[0];
    d.lathe(mt(mat.ALU, 0.42, 0.42, 0.44), sub(p, [0, 0, 0.004]), ZV, [V2(0.0049, 0), V2(0.0049, 0.008), V2(0, 0.008)], 10, true);
  end;
  // Latch: a cast body on the window frame, a lever, and its catch on the sill.
  var lpn := onSide(-0.95, 0.098, 1, -0.012);
  var lp := lpn[0]; var ln := lpn[1];
  d.rbox(BLACK, lp, [0.006, 0.01, 0.022], 0.004, qArc(XV, neg(ln)));
  var lever: TVecArray := [];
  for var abc in [v3(0.004, 0.004, 0), v3(0.016, 0.01, 0.018), v3(0.022, 0.012, 0.045)] do
    lever.Add(sum3(sub(lp, scale(ln, abc[0])), [0, abc[1], 0], [0, 0, abc[2]]));
  d.tube(BLACK, lever, lambda (t: Float): Float => 0.0042 - 0.001 * t, 8, true);
  d.dome(BLACK, lever[lever.Length - 1], ZV, 0.0055, 0.006, 10, 0);
  var cpn := onSide(-0.95, 0.058, 1, -0.042);
  d.rbox(CHROME, cpn[0], [0.004, 0.008, 0.018], 0.002, qArc(XV, neg(cpn[1])));
  // The placard under it: the window stays shut above 163 KIAS.
  var ppn := onSide(-0.88, 0.054, 1, -0.0505);
  d.rbox(PAINT_WHITE.pat(pat.PLACARD), ppn[0], [0.0004, 0.0055, 0.03], 0.0002, qArc(XV, neg(ppn[1])));
  // Map pocket low on the door: a moulded tray with a stiff lip.
  var pocket := mt(mat.PLASTIC, 0.2, 0.195, 0.185);
  var zp0 := -1.3; var zp1 := -0.72;
  var rows: TSPRows := [];
  for var i := 0 to 16 do
  begin
    var z := zp0 + ((zp1 - zp0) * i) / 16;
    var ends := Pow(Max(Sin(((z - zp0) / (zp1 - zp0)) * PI), 0), 0.3);
    var bulge := 0.032 * ends;
    var prof: TVecArray := [V2(-0.4, 0.0015), V2(-0.385, bulge * 0.6), V2(-0.36, bulge), V2(-0.3, bulge), V2(-0.255, bulge * 0.95), V2(-0.25, bulge * 0.9), V2(-0.252, 0.004)];
    var row: TSPRow := [];
    for var j := 0 to prof.Length - 1 do
    begin
      var y := prof[j][0]; var o := prof[j][1];
      row.Add(SP([innerX(z, y) - o, y, z], z, j * 0.02, 0));
    end;
    rows.Add(row);
  end;
  var start := d.count;
  d.grid(pocket, rows, false, false);
  if d.nrm[(start + 8 * 7 + 3) * 3] > 0 then
    for var k := start * 3 to d.nrm.Length - 1 do d.nrm[k] := -d.nrm[k];
  // Pull strap on the door just under the window, for closing it.
  var apn := onSide(-0.82, 0.03, 1, -0.043);
  var a := apn[0]; var an := apn[1];
  var bb := onSide(-0.68, 0.03, 1, -0.043)[0];
  var midp := scale(add(a, bb), 0.5);
  var sag := sub(sub(midp, scale(an, 0.012)), [0, 0.012, 0]);
  var sp: TVecArray := [];
  for var k := 0 to 8 do
  begin
    var t := k / 8;
    sp.Add(add(vlerp(a, bb, t), scale(sub(sag, midp), 4 * t * (1 - t))));
  end;
  for var k := 0 to sp.Length - 2 do strap(d, STRAP_COL, sp[k], sp[k + 1], neg(an), 0.022, 0.003);
  for var p in [a, bb] do trimScrew(d, sub(p, scale(an, 0.002)), neg(an), p[2] * 9);
  m.append(d.mirrorX);
  m.append(d);
end;

// ---------------------------------------------------------------- instrument panel

function circle(const c: TVec; r: Float; n: Integer): TVecArray;
begin
  result := [];
  for var k := 0 to n - 1 do
  begin
    var a := (-k / n) * TAU;
    result.Add([c[0] + Cos(a) * r, c[1] + Sin(a) * r]);
  end;
end;

function KEY: TVec; begin result := [-0.48, -0.15, PANEL_Z + 0.0005]; end;
function MASTER: TVec; begin result := [-0.495, -0.205, PANEL_Z + 0.0065]; end;
function MIXTURE: TVec; begin result := [0.094, -0.195, PANEL_Z]; end;
function PARK_BRAKE: TVec; begin result := [-0.4, -0.265, PANEL_Z + 0.01]; end;

procedure panel(m: TMesh);
begin
  var z := PANEL_Z;
  var outline: TVecArray := [V2(-0.545, -0.245), V2(0.545, -0.245), V2(0.545, 0.15), V2(0.3, 0.166), V2(0, 0.171), V2(-0.3, 0.166), V2(-0.545, 0.15)];
  var holes: TVecArrays := [];
  for var g in GAUGES do holes.Add(circle([g[1], g[2]], g[3] + 0.001, 32));
  var st := STACK;
  holes.Add([V2(st[0], st[2]), V2(st[0], st[3]), V2(st[1], st[3]), V2(st[1], st[2])]);
  m.slab(PANEL_COL.pat(pat.PANEL), outline, holes, [0, 0, z], XV, YV, 0.012);
  // The glareshield: a padded shelf from the panel lip to the windshield.
  var gs := mt(mat.FABRIC, 0.03, 0.03, 0.032);
  m.patch(gs, 24, 10, false, function (a, c: Float): TSP
    begin
      var x := (a - 0.5) * 1.09;
      var t := c;
      var zz := z + 0.025 - t * 0.46;
      var arch := 0.008 * (1 - Sqr(x / 0.55));
      var y := 0.166 + arch + 0.022 * Sin(t * PI) * Sqrt(Max(1 - t, 0)) + 0.12 * t * t * t;
      y := Min(y, fuseTopY(zz, x) - 0.025);
      var xc := MathSign(x) * Min(Abs(x), innerX(zz, y) - 0.012);
      y := Min(y, fuseTopY(zz, xc) - 0.025);
      xc := MathSign(xc) * Min(Abs(xc), innerX(zz, y) - 0.012);
      result := SP([xc, y, zz], x, t, 0);
    end);
  m.tube(gs, [v3(-0.545, 0.172, z + 0.022), v3(0, 0.18, z + 0.022), v3(0.545, 0.172, z + 0.022)], lambda (t: Float): Float => 0.012, 10, true);
  // Instruments: recessed face, bezel, four mounting screws.
  var gl := GAUGES;
  for var k := 0 to gl.Length - 1 do
  begin
    var id := Round(gl[k][0]); var x := gl[k][1]; var y := gl[k][2]; var r := gl[k][3];
    var c: TVec := [x, y, z - 0.01];
    m.disc(mt(mat.GAUGE, 0.02, 0.02, 0.02).x(id), c, ZV, YV, r, 40);
    m.lathe(BLACK, c, ZV, [V2(r, 0), V2(r, 0.0095), V2(r + 0.0035, 0.0125), V2(r + 0.0065, 0.0112), V2(r + 0.0068, 0.0098)], 40, false);
    var q := r * 1.06;
    for var dd in corners do
      m.screw(SCREW_BLACK, [x + dd[0] * q, y + dd[1] * q, z + 0.0005], ZV, 0.0028, k * 4 + dd[0] + dd[1] * 2);
  end;
  // Radio stack: audio panel, GPS-com, nav-com, transponder, autopilot (display ids, -1 none).
  var units: TVecArray := [v3(0.152, 0.12, -1), v3(0.118, 0.045, 3), v3(0.043, -0.003, 0), v3(-0.005, -0.05, 2), v3(-0.052, -0.126, 1)];
  for var k := 0 to units.Length - 1 do
  begin
    var y1 := units[k][0]; var y0 := units[k][1]; var disp := Round(units[k][2]);
    var cx := (st[0] + st[1]) * 0.5; var cy := (y0 + y1) * 0.5;
    var hx := (st[1] - st[0]) * 0.5 - 0.001; var hy := (y1 - y0) * 0.5 - 0.0012;
    m.rbox(mt(mat.PLASTIC, 0.045, 0.046, 0.05), [cx, cy, z - 0.003], [hx, hy, 0.008], 0.0025, Q_ID);
    var fz := z + 0.0051;
    if disp >= 0 then
    begin
      var dw, dh, dx: Float;
      if disp = 3 then begin dw := 0.052; dh := 0.027; dx := cx - 0.012; end
      else begin dw := 0.048; dh := 0.0085; dx := cx - 0.01; end;
      m.rbox(BLACK, [dx, cy, fz - 0.0005], [dw + 0.003, dh + 0.003, 0.001], 0.001, Q_ID);
      rect(m, mt(mat.DISPLAY, 0, 0, 0).x(disp), [dx, cy, fz + 0.0007], XV, YV, dw, dh);
    end;
    // Concentric knobs on the right, buttons along the bottom.
    var kn: TVec := [st[1] - 0.016, cy - hy * 0.25, fz];
    if disp <> -1 then
    begin
      m.lathe(KNOB.pat(pat.KNURL), kn, ZV, [V2(0.011, 0), V2(0.011, 0.009), V2(0.0095, 0.01), V2(0, 0.01)], 20, false);
      m.lathe(KNOB.pat(pat.KNURL), add(kn, [0, 0, 0.01]), ZV, [V2(0.0065, 0), V2(0.0065, 0.009), V2(0.0055, 0.01), V2(0, 0.01)], 16, false);
      m.lathe(KNOB, [st[0] + 0.011, cy - hy * 0.3, fz], ZV, [V2(0.006, 0), V2(0.006, 0.006), V2(0, 0.007)], 14, false);
    end;
    var nb := 4;
    if disp = -1 then nb := 10;
    for var i := 0 to nb - 1 do
    begin
      var bx, by: Float;
      if disp = -1 then begin bx := st[0] + 0.012 + i * 0.0155; by := cy; end
      else begin bx := cx - 0.04 + i * 0.02; by := y0 + 0.0065; end;
      m.rbox(mt(mat.PLASTIC, 0.09, 0.09, 0.095).pat(pat.PLACARD), [bx, by, fz + 0.002], [0.0055, 0.0035, 0.0025], 0.0012, Q_ID);
      if (disp = -1) and (i mod 3 = 0) then m.disc(mt(mat.LAMP, 0.2, 0.9, 0.3).x(lamp.ANNUNC), [bx, by + 0.0062, fz + 0.0005], ZV, YV, 0.0012, 8);
    end;
    for var dd in [V2(-1, -1), V2(1, 1)] do
      m.screw(SCREW_BLACK, [cx + dd[0] * (hx - 0.004), cy + dd[1] * (hy - 0.003), fz], ZV, 0.0018, k * 3 + dd[0]);
  end;
  // Ignition key bezel, the rocker switch row, placards.
  var f := z + 0.0005;
  m.lathe(CHROME, [-0.48, -0.15, f], ZV, [V2(0.016, 0), V2(0.016, 0.004), V2(0.012, 0.007), V2(0, 0.007)], 24, false);
  var names: TStrArray := ['ALT', 'BAT', 'FUEL PUMP', 'BCN', 'LANDING', 'TAXI', 'NAV', 'STROBE', 'PITOT HT'];
  for var i := 0 to 8 do
  begin
    var x := -0.525 + i * 0.03;
    var col: TMat;
    if i < 2 then col := mt(mat.PLASTIC, 0.35, 0.02, 0.02) else col := mt(mat.PLASTIC, 0.03, 0.03, 0.03);
    m.rbox(BLACK, [x, -0.205, f + 0.002], [0.008, 0.013, 0.002], 0.0015, Q_ID);
    // (The battery master and the landing light switch move: see `switches`.)
    var tilt := -0.18;
    if i mod 3 = 1 then tilt := 0.18;
    if (i <> 1) and (i <> 4) then m.rbox(col, [x, -0.205, f + 0.006], [0.0062, 0.011, 0.004], 0.002, qRotX(tilt));
    legend(m, [x, -0.229, f + 0.001], 0.013, 0.004, names[i]);
  end;
  legend(m, [-0.27, -0.168, f + 0.001], 0.04, 0.006, 'OIL P');
  legend(m, [0.355, 0.058, f + 0.001], 0.03, 0.006, 'SUCTION');
  legend(m, [-0.47, 0.135, f + 0.001], 0.035, 0.008, 'FUEL');
  legend(m, [0.07, -0.155, f + 0.001], 0.065, 0.009, 'THR PROP MIX');
  // Gear position lights over the gear handle.
  for var k := 0 to 1 do
  begin
    var x: Float; var l: Integer; var col: TMat;
    if k = 0 then begin x := GEAR_PIVOT[0] - 0.02; l := lamp.GEAR_DOWN; col := mt(mat.LAMP, 0.1, 0.9, 0.15); end
    else begin x := GEAR_PIVOT[0] + 0.02; l := lamp.GEAR_UP; col := mt(mat.LAMP, 0.95, 0.5, 0.05); end;
    m.lathe(CHROME, [x, -0.138, f], ZV, [V2(0.009, 0), V2(0.009, 0.004), V2(0.007, 0.006)], 16, false);
    m.dome(col.x(l), [x, -0.138, f + 0.005], ZV, 0.0068, 0.005, 14, 0);
  end;
  m.lathe(CHROME, [0, -0.195, f], ZV, [V2(0.012, 0), V2(0.012, 0.003), V2(0, 0.003)], 18, false);
  // Flap lever slot with its detent plate.
  m.rbox(BLACK, [0.15, -0.195, f + 0.001], [0.012, 0.04, 0.002], 0.002, Q_ID);
  rect(m, mt(mat.GAUGE, 0.02, 0.02, 0.02).x(gauge.FLAP_SCALE), [0.125, -0.195, f + 0.001], XV, YV, 0.008, 0.04);
  // Circuit breakers, two rows.
  for var row := 0 to 1 do
    for var i := 0 to 10 do
    begin
      var p: TVec := [0.225 + i * 0.029, -0.172 - row * 0.036, f];
      m.lathe(BLACK, p, ZV, [V2(0.0065, 0), V2(0.0065, 0.002), V2(0.0048, 0.003), V2(0.0048, 0.009), V2(0.004, 0.0105), V2(0, 0.0105)], 12, false);
      legend(m, add(p, [0, 0.0115, 0.001]), 0.011, 0.003, 'SPARE');
    end;
  // Glovebox door and latch, hour meter.
  m.rbox(PANEL_COL.pat(pat.PANEL), [0.39, -0.068, f + 0.003], [0.13, 0.045, 0.004], 0.003, Q_ID);
  m.rbox(CHROME, [0.39, -0.035, f + 0.008], [0.02, 0.004, 0.003], 0.002, Q_ID);
  m.rbox(BLACK, [0.45, 0.034, f + 0.002], [0.026, 0.01, 0.003], 0.002, Q_ID);
  rect(m, mt(mat.DISPLAY, 0, 0, 0).x(5), [0.45, 0.034, f + 0.0055], XV, YV, 0.021, 0.0065);
  // Screws holding the panel's removable centre section.
  for var xy in [V2(-0.53, 0.135), V2(0.53, 0.135), V2(-0.53, -0.232), V2(0.53, -0.232), V2(-0.03, 0.158), V2(0.17, 0.158), V2(-0.03, -0.232), V2(0.17, -0.232)] do
    m.screw(SCREW_BLACK, [xy[0], xy[1], f], ZV, 0.0028, xy[0] * 11 + xy[1]);
  // The pedestal under the panel, with the trim wheel slot and fuel selector plate.
  var ped := mt(mat.PLASTIC, 0.04, 0.041, 0.044).pat(pat.PANEL);
  m.rbox(ped, [0, -0.4, z - 0.03], [0.072, 0.17, 0.05], 0.015, qRotX(0.12));
  m.rbox(BLACK, [0, -0.4, z + 0.02], [0.012, 0.075, 0.004], 0.003, qRotX(0.12));
  rect(m, mt(mat.GAUGE, 0.02, 0.02, 0.02).x(gauge.TRIM_SCALE), [0.03, -0.4, z + 0.025], XV, qRotate(qRotX(0.12), YV), 0.012, 0.06);
  var fs: TVec := [0, FLOOR_Y + 0.004, -0.98];
  m.disc(mt(mat.GAUGE, 0.02, 0.02, 0.02).x(gauge.FUEL_SEL), add(fs, [0, 0.0055, 0]), YV, NEG_Z, 0.06, 32);
  m.lathe(CHROME, fs, YV, [V2(0.062, 0), V2(0.062, 0.004), V2(0.06, 0.005)], 32, false);
  // (The fuel handle is a moving piece: see `switches`.)
end;

// ---------------------------------------------------------------- compass, extinguisher, odds and ends

procedure fittings(m: TMesh);
begin
  var c: TVec := [0, 0.555, -0.965];
  m.rbox(BLACK, c, [0.036, 0.03, 0.032], 0.012, Q_ID);
  rect(m, mt(mat.GAUGE, 0.02, 0.02, 0.02).x(gauge.COMPASS), add(c, [0, 0, 0.0322]), XV, YV, 0.026, 0.017);
  m.tube(BLACK, [add(c, [0, 0.025, 0]), add(c, [0, 0.06, -0.01])], lambda (t: Float): Float => 0.006, 8, false);
  m.screw(SCREW_BLACK, add(c, [0.026, -0.022, 0.0322]), ZV, 0.0022, 1);
  m.screw(SCREW_BLACK, add(c, [-0.026, -0.022, 0.0322]), ZV, 0.0022, 2);
  // Fire extinguisher in its bracket between the front seats.
  var a: TVec := [0, -0.535, -0.56]; var e: TVec := [0, -0.535, -0.28];
  m.tube(mt(mat.PAINT, 0.45, 0.03, 0.02), [a, e], function (t: Float): Float
    begin
      if (t < 0.05) or (t > 0.95) then result := 0.03 else result := 0.034;
    end, 18, true);
  m.lathe(BLACK, e, ZV, [V2(0.02, 0), V2(0.015, 0.03), V2(0.008, 0.034)], 12, true);
  m.rbox(BLACK, add(e, [0, 0.03, 0.025]), [0.006, 0.006, 0.035], 0.003, qRotX(-0.3));
  m.rbox(mt(mat.PAINT, 0.7, 0.68, 0.6).pat(pat.PLACARD), add(vlerp(a, e, 0.45), [0, 0.0342, 0]), [0.018, 0.0004, 0.05], 0.0002, Q_ID);
  for var t in [0.2, 0.8] do strap(m, ALU, add(vlerp(a, e, t), [-0.04, -0.035, 0]), add(vlerp(a, e, t), [0.04, -0.035, 0]), YV, 0.02, 0.002);
end;

// An outside air thermometer, the overhead console, the parking brake and cowl flap legends.
procedure extras(m: TMesh);
begin
  var z0 := -0.88;
  var z1 := -0.6;
  // Outside air thermometer: a dial on a stem through the top left of the windshield.
  var gp: TVec := [-0.36, fuseTopY(-1.2, -0.36), -1.2];
  var nIn := normalize([0, -0.89, 0.455]);
  var c := add(gp, scale(nIn, 0.03));
  var face := normalize(sub(EYE, c));
  var up := normalize(sub(YV, scale(face, face[1])));
  m.tube(CHROME, [sub(gp, scale(nIn, 0.05)), sub(c, scale(face, 0.006))], lambda (t: Float): Float => 0.0035, 8, true);
  m.lathe(CHROME, gp, nIn, [V2(0.009, -0.002), V2(0.009, 0.004), V2(0, 0.004)], 14, false);
  m.lathe(BLACK, sub(c, scale(face, 0.012)), face, [V2(0.004, 0), V2(0.025, 0.002), V2(0.026, 0.011), V2(0.0255, 0.0125), V2(0.022, 0.013)], 28, false);
  m.disc(mt(mat.GAUGE, 0.02, 0.02, 0.02).x(gauge.OAT), add(c, scale(face, 0.0005)), face, up, 0.0215, 32);
  // Overhead console: speaker grille, map light, two switches, a placard.
  var top := inner(-0.75).top;
  var con := mt(mat.PLASTIC, 0.28, 0.27, 0.255).pat(pat.PANEL);
  m.rbox(con, [0, top - 0.012, (z0 + z1) * 0.5], [0.085, 0.016, (z1 - z0) * 0.5], 0.008, Q_ID);
  var fy := top - 0.0285;
  for var i := 0 to 6 do
    for var j := 0 to 4 do
      m.disc(BLACK, [-0.045 + j * 0.0125 + (i mod 2) * 0.006, fy, -0.7 + i * 0.011], NEG_Y, ZV, 0.0035, 8);
  m.lathe(mt(mat.PLASTIC, 0.6, 0.6, 0.57), [0.045, fy, -0.82], NEG_Y, [V2(0.016, 0), V2(0.016, 0.004), V2(0.012, 0.008), V2(0, 0.009)], 18, true);
  m.lathe(CHROME, [0.045, fy - 0.009, -0.82], NEG_Y, [V2(0.006, 0), V2(0.006, 0.004), V2(0, 0.005)], 10, true);
  var xs: TFloatArray := [-0.055, -0.03];
  for var k := 0 to 1 do
  begin
    var p: TVec := [xs[k], fy, -0.82];
    m.lathe(CHROME, p, NEG_Y, [V2(0.006, 0), V2(0.006, 0.002), V2(0.004, 0.003), V2(0, 0.003)], 12, false);
    var ang := -0.35;
    if k = 0 then ang := 0.35;
    var d := qRotate(qRotX(ang), NEG_Y);
    m.tube(CHROME, [p, add(p, scale(d, 0.014))], lambda (t: Float): Float => 0.0022 - 0.0007 * t, 8, true);
  end;
  m.rbox(PAINT_WHITE.pat(pat.PLACARD), [-0.0425, fy - 0.0002, -0.795], [0.022, 0.0003, 0.006], 0.0002, Q_ID);
  legend(m, add(PARK_BRAKE, [0, 0.016, -0.008]), 0.025, 0.0045, 'PARK BRAKE');
  var cf: TVec := [0, -0.53, PANEL_Z + 0.01];
  m.rbox(BLACK, cf, [0.008, 0.035, 0.003], 0.002, qRotX(0.12));
  legend(m, add(cf, [0.035, 0, 0.006]), 0.022, 0.007, 'COWL FLAPS');
end;

// ---------------------------------------------------------------- controls

// A mouse target (aircraft::Hotspot): a sphere at `at` (offset from the piece's
// pivot), r big, and the actions a click, a held button and the wheel stand for.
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

procedure controls(b: TBuilder);
begin
  // Yokes on their shafts.
  for var xs in [-0.27, 0.27] do
  begin
    var y := TMesh.Create;
    var c: TVec := [xs, -0.06, -1.06];
    y.tube(CHROME, [v3(xs, -0.06, PANEL_Z - 0.014), sub(c, [0, 0, 0.02])], lambda (t: Float): Float => 0.0115, 14, false);
    var path: TVecArray := [];
    for var dd in [V2(-0.132, 0.085), V2(-0.142, 0.04), V2(-0.135, 0), V2(-0.105, -0.03), V2(-0.05, -0.042), V2(0.05, -0.042), V2(0.105, -0.03), V2(0.135, 0), V2(0.142, 0.04), V2(0.132, 0.085)] do
      path.Add(add(c, [dd[0], dd[1], 0.012]));
    y.tube(KNOB, path, lambda (t: Float): Float => 0.0155 + 0.004 * (1 - Sin(t * PI)), 14, true);
    y.rbox(KNOB, add(c, [0, -0.03, 0.006]), [0.055, 0.032, 0.022], 0.014, Q_ID);
    y.disc(mt(mat.ALU, 0.6, 0.6, 0.62), add(c, [0, -0.03, 0.0285]), ZV, YV, 0.014, 20);
    y.rbox(PAINT_WHITE.pat(pat.PLACARD), add(c, [0, -0.005, 0.0285]), [0.02, 0.005, 0.0004], 0.0002, Q_ID);
    // Push-to-talk and trim switch on the left horn.
    y.dome(mt(mat.PLASTIC, 0.35, 0.03, 0.03), add(c, [-0.13, 0.095, 0.012]), [0, 1, 0.2], 0.006, 0.004, 10, 0);
    y.rbox(mt(mat.PLASTIC, 0.08, 0.08, 0.08), add(c, [-0.115, 0.06, 0.028]), [0.004, 0.008, 0.004], 0.002, Q_ID);
    y.screw(SCREW_BLACK, add(c, [0.04, -0.055, 0.0285]), ZV, 0.0022, xs);
    y.screw(SCREW_BLACK, add(c, [-0.04, -0.055, 0.0285]), ZV, 0.0022, xs + 1);
    var piece := b.add('yoke', G_FUSE, y, Anim.turnSlide(TDrive.Make(Input.Roll, -0.6), TDrive.Make(Input.Pitch, 0.06), ZV), c, ZV);
    b.pieces[piece].hotspot := hot([-0.115, 0.06, 0.028], 0.009, JNull, JNull, wheelOf('trim_down', 'trim_up'));
    // The shaft collar where it comes through the panel.
    var col := TMesh.Create;
    col.lathe(BLACK, [xs, -0.06, PANEL_Z], ZV, [V2(0.03, 0), V2(0.03, 0.004), V2(0.016, 0.008), V2(0.013, 0.008)], 24, false);
    b.fixed('yoke collar', G_FUSE, col);
    // Rudder pedals with toe brakes, hanging from a pivot under the panel.
    for var dx in [-0.085, 0.085] do
    begin
      var p := TMesh.Create;
      var pv: TVec := [xs + dx, -0.27, -1.36];
      var pc: TVec := [xs + dx, -0.47, -1.15];
      p.tube(GREY, [pv, pc], lambda (t: Float): Float => 0.009, 8, true);
      var tilt := qRotX(-0.45);
      p.rbox(ALU, add(pc, [0, 0, 0.008]), [0.034, 0.06, 0.005], 0.004, tilt);
      p.rbox(RUBBER.pat(pat.KNURL), add(pc, [0, -0.005, 0.0145]), [0.03, 0.04, 0.0025], 0.002, tilt);
      p.tube(CHROME, [add(pc, [0, 0.05, 0]), add(pc, [0, 0.1, -0.08])], lambda (t: Float): Float => 0.005, 8, true);
      var sgn := Round(MathSign(dx));
      var pdi := b.add('pedal', G_FUSE, p, Anim.hinge2(TDrive.Make(Input.Yaw, sgn * 0.2), TDrive.Make(Input.Brake(sgn), 0.14)), pv, XV);
      // The pilot's toe brakes (cabin.rs HOTSPOTS: held, on the pedal's top).
      if xs < 0 then
      begin
        var hold := 'brake_right';
        if dx < 0 then hold := 'brake_left';
        b.pieces[pdi].hotspot := hot([0, -0.2, 0.225], 0.04, JNull, hold, JNull);
      end;
    end;
  end;
  // Throttle.
  var t := TMesh.Create;
  t.tube(CHROME, [v3(0, -0.195, PANEL_Z - 0.09), v3(0, -0.195, PANEL_Z + 0.02)], lambda (tt: Float): Float => 0.005, 12, false);
  t.lathe(KNOB, [0, -0.195, PANEL_Z + 0.02], ZV, [V2(0.005, 0), V2(0.017, 0.006), V2(0.019, 0.02), V2(0.017, 0.027), V2(0, 0.028)], 22, true);
  var i := b.add('throttle', G_FUSE, t, Anim.slide(TDrive.Make(Input.Throttle, -0.06).offset(0.06), ZV), [0.0, 0.0, 0.0], ZV);
  b.pieces[i].hotspot := hot([0, -0.195, PANEL_Z + 0.04], 0.022, JNull, JNull, wheelOf('throttle_up', 'throttle_down'));
  // Gear handle: a lever with a wheel-shaped knob.
  var g := TMesh.Create;
  var gp := GEAR_PIVOT;
  g.tube(CHROME, [gp, add(gp, [0, 0, 0.05])], lambda (tt: Float): Float => 0.004, 8, false);
  g.lathe(mt(mat.PLASTIC, 0.85, 0.85, 0.83), add(gp, [-0.007, 0, 0.05]), XV, [V2(0, 0), V2(0.013, 0), V2(0.015, 0.003), V2(0.015, 0.011), V2(0.013, 0.014), V2(0, 0.014)], 20, false);
  i := b.add('gear handle', G_FUSE, g, Anim.hinge(TDrive.Make(Input.GearHandle, 0.45)), gp, XV);
  b.pieces[i].hotspot := hot([0, 0, 0.05], 0.02, 'gear', JNull, JNull);
  // Flap lever with its airfoil-shaped knob.
  var fl := TMesh.Create;
  var fp: TVec := [0.15, -0.195, PANEL_Z - 0.01];
  fl.tube(CHROME, [fp, add(fp, [0, 0, 0.035])], lambda (tt: Float): Float => 0.0035, 8, false);
  var foil: TVecArray := [];
  for var k := 0 to 19 do
  begin
    var a := (k / 20) * TAU;
    foil.Add(V2(0.016 * Cos(a), 0.006 * Sin(a) * (1 - 0.5 * Cos(a))));
  end;
  var none: TVecArrays := [];
  fl.slab(PAINT_WHITE, foil, none, add(fp, [0, 0, 0.045]), XV, YV, 0.01);
  i := b.add('flap lever', G_FUSE, fl, Anim.hinge(TDrive.Make(Input.FlapLever, 0.7).offset(-0.35)), fp, XV);
  // (one notch per wheel step)
  b.pieces[i].hotspot := hot([0, 0, 0.045], 0.02, JNull, JNull, wheelOf('flaps_up', 'flaps_down'));
  // Elevator trim wheel.
  var w := TMesh.Create;
  var wc: TVec := [0, -0.4, PANEL_Z];
  w.lathe(BLACK.pat(pat.KNURL), sub(wc, [0.008, 0, 0]), XV, [V2(0, 0), V2(0.058, 0), V2(0.062, 0.004), V2(0.062, 0.012), V2(0.058, 0.016), V2(0, 0.016)], 40, false);
  // (The wheel turns: its target is the static one in `C172.hotspots`.)
  b.add('trim wheel', G_FUSE, w, Anim.hinge(TDrive.Make(Input.Trim, 9.0)), wc, XV);
end;

// ---------------------------------------------------------------- switches

// The switches and knobs that show what they are set to, worked by the keys
// and by the mouse (their hotspots).
procedure switches(b: TBuilder);
begin
  // The key turns clockwise from OFF to BOTH, and on to START while the starter runs.
  var k := TMesh.Create;
  k.rbox(mt(mat.STEEL, 0.6, 0.55, 0.4), add(KEY, [0, 0, 0.014]), [0.003, 0.009, 0.008], 0.0015, Q_ID);
  k.rbox(BLACK, add(KEY, [0, 0, 0.028]), [0.004, 0.012, 0.009], 0.003, Q_ID);
  var i := b.add('ignition key', G_FUSE, k, Anim.hinge(TDrive.Make(Input.Ignition, -0.8)), KEY, ZV);
  b.pieces[i].hotspot := hot([0, 0, 0.02], 0.025, 'ignition', 'starter', JNull);
  // The red battery master rocker: its top pressed in when on.
  var r := TMesh.Create;
  r.rbox(mt(mat.PLASTIC, 0.35, 0.02, 0.02), MASTER, [0.0062, 0.011, 0.004], 0.002, Q_ID);
  i := b.add('master switch', G_FUSE, r, Anim.hinge(TDrive.Make(Input.Master, -0.36).offset(0.18)), sub(MASTER, [0, 0, 0.004]), XV);
  b.pieces[i].hotspot := hot([0, 0, 0.004], 0.014, 'master', JNull, JNull);
  var lights := TMesh.Create;
  var lp: TVec := [-0.405, -0.205, PANEL_Z + 0.0065];
  lights.rbox(KNOB, lp, [0.0062, 0.011, 0.004], 0.002, Q_ID);
  i := b.add('landing light switch', G_FUSE, lights, Anim.hinge(TDrive.Make(Input.LandingLights, -0.36).offset(0.18)), sub(lp, [0, 0, 0.004]), XV);
  b.pieces[i].hotspot := hot([0, 0, 0.004], 0.014, 'landing_lights', JNull, JNull);
  var fuel := TMesh.Create;
  var fs: TVec := [0, FLOOR_Y + 0.004, -0.98];
  fuel.rbox(mt(mat.PLASTIC, 0.35, 0.03, 0.02), add(fs, [0, 0.012, -0.018]), [0.009, 0.008, 0.026], 0.006, Q_ID);
  i := b.add('fuel selector', G_FUSE, fuel, Anim.hinge(TDrive.Make(Input.FuelValve, -FRAC_PI_2_)), fs, YV);
  b.pieces[i].hotspot := hot([0, 0.012, 0], 0.04, 'fuel_valve', JNull, wheelOf('fuel_next', 'fuel_prev'));
  var prop := TMesh.Create;
  var pp: TVec := [0.048, -0.195, PANEL_Z];
  prop.tube(CHROME, [sub(pp, [0, 0, 0.02]), add(pp, [0, 0, 0.02])], lambda (t: Float): Float => 0.0045, 10, false);
  prop.lathe(mt(mat.PLASTIC, 0.02, 0.05, 0.25).pat(pat.KNURL), add(pp, [0, 0, 0.02]), ZV, [V2(0.0045, 0), V2(0.014, 0.004), V2(0.015, 0.018), V2(0.013, 0.022), V2(0, 0.023)], 18, true);
  i := b.add('prop control', G_FUSE, prop, Anim.slide(TDrive.Make(Input.PropControl, -0.05).offset(0.05), ZV), pp, ZV);
  b.pieces[i].hotspot := hot([0, 0, 0.034], 0.018, JNull, JNull, wheelOf('prop_up', 'prop_down'));
  // Cowl flaps: a lever in a gated slot low on the pedestal.
  var cowl := TMesh.Create;
  var cf: TVec := [0, -0.53, PANEL_Z + 0.01];
  cowl.tube(CHROME, [cf, add(cf, [0, 0.01, 0.04])], lambda (t: Float): Float => 0.003, 8, false);
  cowl.rbox(mt(mat.PLASTIC, 0.03, 0.03, 0.03), add(cf, [0, 0.012, 0.045]), [0.018, 0.006, 0.01], 0.004, qRotX(0.12));
  i := b.add('cowl flap lever', G_FUSE, cowl, Anim.slide(TDrive.Make(Input.CowlFlaps, 0.035), ZV), cf, ZV);
  b.pieces[i].hotspot := hot([0, 0.012, 0.045], 0.023, JNull, JNull, wheelOf('cowl_open', 'cowl_close'));
  // The mixture knob: pushed in rich, pulled out to lean and cut off.
  var x := TMesh.Create;
  x.tube(CHROME, [sub(MIXTURE, [0, 0, 0.02]), add(MIXTURE, [0, 0, 0.02])], lambda (t: Float): Float => 0.0045, 10, false);
  x.lathe(mt(mat.PLASTIC, 0.35, 0.02, 0.02).pat(pat.KNURL), add(MIXTURE, [0, 0, 0.02]), ZV, [V2(0.0045, 0), V2(0.014, 0.004), V2(0.015, 0.018), V2(0.013, 0.022), V2(0, 0.023)], 18, true);
  i := b.add('mixture knob', G_FUSE, x, Anim.slide(TDrive.Make(Input.Mixture, -0.05).offset(0.05), ZV), MIXTURE, ZV);
  b.pieces[i].hotspot := hot([0, 0, 0.034], 0.019, JNull, JNull, wheelOf('mixture_rich', 'mixture_lean'));
  // The parking brake: a red T handle, pulled out when set.
  var p := TMesh.Create;
  p.tube(CHROME, [sub(PARK_BRAKE, [0, 0, 0.03]), add(PARK_BRAKE, [0, 0, 0.02])], lambda (t: Float): Float => 0.0035, 8, false);
  p.rbox(mt(mat.PLASTIC, 0.35, 0.03, 0.02), add(PARK_BRAKE, [0, 0, 0.026]), [0.028, 0.007, 0.007], 0.005, Q_ID);
  i := b.add('parking brake', G_FUSE, p, Anim.slide(TDrive.Make(Input.ParkingBrake, 0.04), ZV), PARK_BRAKE, ZV);
  b.pieces[i].hotspot := hot([0, 0, 0.026], 0.025, 'parking_brake', JNull, JNull);
end;

// Strap or bar between two points, w wide, lying flat against n.
procedure strap(m: TMesh; mm: TMat; const a, c, n: TVec; w, t: Float);
begin
  var d := normalize(sub(c, a));
  var x := normalize(cross(n, d));
  var rot := qFromCols(x, d, cross(x, d));
  m.rbox(mm, scale(add(a, c), 0.5), [w * 0.5, vlength(sub(c, a)) * 0.5, t * 0.5], t * 0.45, rot);
end;

procedure seats(m: TMesh);
begin
  var up := UPHOLSTERY.pat(pat.SEAT);
  var side := mt(mat.FABRIC, 0.05, 0.052, 0.06).pat(pat.SEAT);
  for var xs in [-0.27, 0.27] do
  begin
    m.rbox(up, [xs, -0.36, -0.68], [0.19, 0.045, 0.22], 0.035, qRotX(-0.06));
    for var dx in [-0.205, 0.205] do m.rbox(side, [xs + dx, -0.35, -0.66], [0.025, 0.06, 0.22], 0.022, qRotX(-0.06));
    var tilt := qRotX(0.26);
    m.rbox(up, [xs, 0, -0.34], [0.2, 0.3, 0.05], 0.04, tilt);
    m.rbox(side, [xs, 0, -0.31], [0.215, 0.29, 0.035], 0.03, tilt);
    m.rbox(up, [xs, 0.4, -0.21], [0.11, 0.07, 0.04], 0.035, tilt);
    for var dx in [-0.07, 0.07] do m.tube(CHROME, [v3(xs + dx, 0.24, -0.285), v3(xs + dx, 0.34, -0.22)], lambda (t: Float): Float => 0.006, 8, true);
    for var dxz in [V2(-0.15, -0.88), V2(0.15, -0.88), V2(-0.15, -0.46), V2(0.15, -0.46)] do
      m.tube(ALU, [v3(xs + dxz[0], FLOOR_Y + 0.015, dxz[1]), v3(xs + dxz[0], -0.4, dxz[1] + 0.02)], lambda (t: Float): Float => 0.011, 8, false);
    m.tube(ALU, [v3(xs - 0.15, -0.41, -0.88), v3(xs + 0.15, -0.41, -0.88)], lambda (t: Float): Float => 0.01, 8, false);
    m.tube(CHROME, [v3(xs - 0.05, -0.43, -0.88), v3(xs - 0.05, -0.44, -0.93), v3(xs + 0.05, -0.44, -0.93), v3(xs + 0.05, -0.43, -0.88)], lambda (t: Float): Float => 0.0045, 6, false);
    var sx := MathSign(xs);
    strap(m, STRAP_COL, [xs - 0.21, -0.32, -0.5], [xs - 0.03, -0.312, -0.62], YV, 0.045, 0.003);
    strap(m, STRAP_COL, [xs + 0.21, -0.32, -0.5], [xs + 0.04, -0.312, -0.6], YV, 0.045, 0.003);
    m.rbox(CHROME, [xs + 0.01, -0.307, -0.61], [0.03, 0.004, 0.022], 0.003, qRotY(0.4));
    strap(m, STRAP_COL, [sx * 0.535, 0.56, -0.25], [sx * 0.52, -0.25, -0.43], XV, 0.045, 0.003);
    m.rbox(CHROME, [sx * 0.522, -0.2, -0.42], [0.004, 0.025, 0.018], 0.003, Q_ID);
  end;
  // Rear bench.
  m.rbox(up, [0, -0.37, 0.42], [0.46, 0.05, 0.22], 0.04, Q_ID);
  m.rbox(up, [0, 0, 0.72], [0.46, 0.3, 0.05], 0.045, qRotX(0.2));
  m.rbox(TRIM_COL, [0, -0.48, 0.42], [0.47, 0.06, 0.2], 0.02, Q_ID);
  for var xs in [-0.24, 0.24] do strap(m, STRAP_COL, [xs - 0.18, -0.315, 0.58], [xs, -0.315, 0.42], YV, 0.045, 0.003);
end;

procedure glass(b: TBuilder);
begin
  var z0 := -1.8;
  var z1 := 1.56;
  var nz := 140; var nt := 70;
  var rows: TSPRows := [];
  for var i := 0 to nz do
  begin
    var z := z0 + ((z1 - z0) * i) / nz;
    var row: TSPRow := [];
    for var k := 0 to nt do
    begin
      var p := fusePt(z, (k / nt) * (FRAC_PI_2_ + 0.4));
      row.Add(SP(p, z, p[1], 0));
    end;
    rows.Add(row);
  end;
  var g := TMesh.Create;
  g.grid(mt(mat.GLASS, 0, 0, 0), rows, false, false);
  // Keep only what lies over an opening (and compact away the unused vertices).
  var keep: array of Boolean := [];
  for var i := 0 to g.count - 1 do keep.Add(window(g.getPos(i)) < 0.02);
  var out := TMesh.Create;
  var remap := TIntArray(I32(g.count));
  for var i := 0 to g.count - 1 do remap[i] := -1;
  var t := 0;
  while t < g.idx.Length do
  begin
    var a := g.idx[t]; var bb := g.idx[t + 1]; var c := g.idx[t + 2];
    var tri: TIntArray := [a, bb, c];
    if keep[a] or keep[bb] or keep[c] then
      for var i in tri do
      begin
        if remap[i] < 0 then remap[i] := out.pushFrom(g, i);
        out.idx.Add(remap[i]);
      end;
    t := t + 3;
  end;
  out.append(out.mirrorX);
  var k := b.fixed('windows', G_FUSE, out);
  b.pieces[k].glass := true;
  b.pieces[k].occluder := false;
end;

// ---------------------------------------------------------------- what the eye sees (cabin.rs sees_inside)


  // SHELL_STEP (a function: see tools/const2fn.py)
function SHELL_STEP: Float;
begin
  result := 0.02;
end;

type
  TShell = record
    z0, y0: Float;
    nz, ny: Integer;
    half: TFloatArray;
  end;

var
  shellCache: TShell;
  shellBuilt: Boolean;

// The cabin lining's half width on a (z, y) grid (cabin.rs `shell`, `inner_x`): -1 above the roof.
function shell: TShell;
begin
  if shellBuilt then exit(shellCache);
  var z0 := -2.06; var y0 := FLOOR_Y;
  var nz := Floor((1.6 - z0) / SHELL_STEP) + 1;
  var ny := Floor((0.75 - y0) / SHELL_STEP) + 1;
  var half := TFloatArray(F32(nz * ny));
  for var i := 0 to nz - 1 do
  begin
    var s := sec(z0 + i * SHELL_STEP);
    s.w := s.w - 0.035;
    s.top := s.top - 0.045;
    for var j := 0 to ny - 1 do
    begin
      var y := y0 + j * SHELL_STEP;
      if y >= s.top then
      begin
        half[i * ny + j] := -1;
        continue;
      end;
      var a: Float := 0; var c: Float := PI;
      for var k := 0 to 29 do
      begin
        var m := (a + c) * 0.5;
        if secPt(s, m)[1] > y then a := m else c := m;
      end;
      half[i * ny + j] := secPt(s, (a + c) * 0.5)[0];
    end;
  end;
  shellCache.z0 := z0; shellCache.y0 := y0; shellCache.nz := nz; shellCache.ny := ny; shellCache.half := half;
  shellBuilt := true;
  result := shellCache;
end;

// Whether a look from `eye` along `d` (body frame) ends on something in the
// cabin (true) or goes out through the glass (false).
function seesC172(const eye, d: TVec): Boolean;
begin
  var s := shell;
  var t := 0.02;
  while t < 3.5 do
  begin
    var p: TVec := [eye[0] + d[0] * t, eye[1] + d[1] * t, eye[2] + d[2] * t];
    if p[1] < FLOOR_Y + 0.01 then exit(true);
    // the panel, and the glareshield over it
    if p[2] < PANEL_Z + 0.01 then
    begin
      var g := Min(Max((PANEL_Z + 0.025 - p[2]) / 0.46, 0), 1);
      if p[1] < 0.185 + 0.12 * g * g * g then exit(true);
    end;
    var i := Round(MathRound((p[2] - s.z0) / SHELL_STEP));
    var j := Round(MathRound((p[1] - s.y0) / SHELL_STEP));
    if (i < 0) or (i >= s.nz) or (j >= s.ny) then exit(window(p) >= 0);
    var half := s.half[i * s.ny + j];
    if (Abs(p[0]) > half) or (p[2] > 1.55) or (p[2] < -2.03) then exit(window(p) >= 0);
    t := t + 0.015 + t * 0.01;
  end;
  result := true;
end;

end.
