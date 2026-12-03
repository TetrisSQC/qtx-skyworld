unit sw.aircraft.fa18_pit;

// 1:1 port of NativeJS/src/aircraft/fa18_pit.js
// Port of the F/A-18C's front cockpit: src/aircraft/fa18/pit.rs. Laid out
// from photographs of real ones (Swiss and US Navy C and D models): the hooded
// upper instrument panel with its two monochrome DDIs either side of the
// up-front control (keypad, scratchpad, five option windows) and the HUD on
// top of the hood, its combiner held up between two lattice brackets; the
// lower panel with the colour AMPCD, the IFEI, the landing gear handle, and
// the standby instruments with the RWR scope; the side consoles packed with
// switch panels and the two throttles; the stick and rudder pedals; an empty
// Martin-Baker ejection seat with its olive mesh cushions, the harness lying
// loose and the yellow and black firing handle.
//
// The tub is painted grey, the panels black with white legends (pat.LEGEND
// quads, b747_deck `rect`); the displays (mat.DISPLAY, extra `screens`) and
// the HUD symbology on the combiner (a glass piece) are drawn by the plane
// shader from the instrument readings. Everything here is body frame (+X
// right, +Y up, -Z forward). Numbers are copied verbatim from the Rust.
//
// Clickable (hotspots on their own moving pieces, as pit.rs): the two
// throttles (wheel throttle_up / throttle_down), the gear handle (click gear),
// the flap switch (wheel flaps_up / flaps_down), the canopy switch (click
// canopy) and the rudder pedals' toe brakes (hold brake_left / brake_right).
// Everything else (master arm, the consoles' made-up switch rows) is decorative.
//
// Renames (case-insensitive clashes): FLOOR -> PIT_FLOOR (Floor), STICK ->
// STICK_AT (stick), KNOB -> KNOB_M (knob), DZUS -> DZUS_M (dzus), CANOPY ->
// CANOPY_T, COMBINER -> combinerBase/combinerUp/combinerOutline (combiner),
// build -> buildPit, seesInside -> seesFa18.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.render.instruments, sw.aircraft.b747_deck, sw.aircraft.fa18_model;

type
  // What `mat.DISPLAY` extra the screens get (pit18.wgsl `display18`).
  screens = class
  public
    const DDI_L = 40; const DDI_R = 41; const AMPCD = 42; const SCRATCH = 43;
    // 44..48 the option windows, top to bottom
    const OPTION = 44;
    const COMM1 = 49; const COMM2 = 50; const IFEI_L = 51; const IFEI_R = 52; const RWR = 53;
  end;

  TUpFn = function(const p: TVec): TVec;

function GREY: TMat;
function GREY_DK: TMat;
function BLK: TMat;
function BEZEL: TMat;
function KNOB_M: TMat;
function GLARE: TMat;
function INK: TMat;
function SEAT_GREY: TMat;
function FLOOR_M: TMat;
function DZUS_M: TMat;
function COMBINER_FRAME: TMat;
function MIRROR: TMat;
function RED_LENS: TMat;
function GREEN_LENS: TMat;
function COMBINER_GLASS: TMat;
function stripes(pitch: Float; rings: Boolean): TMat;

function PIT_FLOOR: Float;
function CON_Y: Float;
function CON_X: Float;
function SRP: TVec;
function STICK_AT: TVec;
function THR_X: TFloatArray;

function rrect(hx, hy, r: Float): TVecArray;
function wind(const v: TVecArray; hole: Boolean): TVecArray;
procedure quadTo(m: TMesh; mm: TMat; const p: TVecArray; const toward: TVec);
function ccw(const v: TVecArray): TVecArray;
function octagon(hx, hy, c: Float): TVecArray;
function catmull(const p: TVecArray; sub_: Integer): TVecArray;

procedure word(m: TMesh; f: TFace; u, v, h: Float; const s: String);
procedure fake(m: TMesh; f: TFace; u, v, hw, hh: Float);
procedure dzus(m: TMesh; f: TFace; u, v, seed: Float);
procedure plate(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float);
procedure knob(m: TMesh; f: TFace; u, v, r, seed: Float; scl: Boolean);
procedure toggle(m: TMesh; f: TFace; u, v: Float; up: Boolean);
procedure guarded(m: TMesh; f: TFace; u, v: Float; hazard: Boolean);
procedure pbutton(m: TMesh; f: TFace; u, v, hw, hh: Float; st, s: Integer);
procedure rbutton(m: TMesh; f: TFace; u, v, r: Float);
procedure light(m: TMesh; f: TFace; u, v, hw, hh: Float; s: Integer; lens: TMat);
procedure populate(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float; title: String = '');
procedure instrument(m: TMesh; f: TFace; u, v, r: Float; id: Integer; seed: Float);
procedure quadrant(m: TMesh; f: TFace; u0, u1, v0, v1: Float);
procedure seat(m: TMesh);
procedure strap(m: TMesh; mm: TMat; const pts: TVecArray; w: Float; up: TUpFn);
procedure controls(b: TBuilder; pedalAdjustment: Float);

// The combiner glass (pit.rs `combiner`): its foot's centre, its up axis
// (leaning aft at the top) and its outline in (across, up) metres.
function combinerBase: TVec;
function combinerUp: TVec;
function combinerOutline: TVecArray;

// Build the cockpit's pieces into the Builder `b` (pit.rs `build`).
procedure buildPit(b: TBuilder);
// Looking down or behind from the seat, the view is mostly of the cockpit.
function seesFa18(const eye, d: TVec): Boolean;

implementation

type
  TZFn = function(z: Float): Float;
  TXZFn = function(x, z: Float): Float;

function FRAC_PI_2: Float; begin result := PI / 2; end;
function XV: TVec; begin result := [1.0, 0.0, 0.0]; end;
function YV: TVec; begin result := [0.0, 1.0, 0.0]; end;
function ZV: TVec; begin result := [0.0, 0.0, 1.0]; end;
function NEG_Y: TVec; begin result := [0.0, -1.0, 0.0]; end;
function NEG_Z: TVec; begin result := [0.0, 0.0, -1.0]; end;
function Q_ID: TQuat; begin result := [0.0, 0.0, 0.0, 1.0]; end;
function neg(const a: TVec): TVec; begin result := [-a[0], -a[1], -a[2]]; end;
function clampP(x, a, b: Float): Float; begin result := Min(Max(x, a), b); end;

// p + v0 * s0 + v1 * s1 + ...
function madd(const p, v0: TVec; s0: Float): TVec; overload;
begin
  result := [p[0], p[1], p[2]];
  result[0] := result[0] + v0[0] * s0; result[1] := result[1] + v0[1] * s0; result[2] := result[2] + v0[2] * s0;
end;

function madd(const p, v0: TVec; s0: Float; const v1: TVec; s1: Float): TVec; overload;
begin
  result := madd(madd(p, v0, s0), v1, s1);
end;

function madd(const p, v0: TVec; s0: Float; const v1: TVec; s1: Float; const v2: TVec; s2: Float): TVec; overload;
begin
  result := madd(madd(madd(p, v0, s0), v1, s1), v2, s2);
end;

function hot(const at: TVec; r: Float; click, hold, wheel: Variant): Variant;
begin
  result := NewObj;
  result.at := at;
  result.r := r;
  result.click := Coalesce(click, JNull);
  result.hold := Coalesce(hold, JNull);
  result.wheel := Coalesce(wheel, JNull);
end;

function QUADS: TVecArray; begin result := [V2(-1, -1), V2(1, -1), V2(1, 1), V2(-1, 1)]; end;

function revArr(const v: TVecArray): TVecArray;
begin
  result := [];
  for var i := v.Length - 1 downto 0 do result.Add(v[i]);
end;

// ---------------------------------------------------------------- materials

function GREY: TMat; begin result := mt(mat.SATIN, 0.20, 0.205, 0.215).pat(pat.PIT); end;
function GREY_DK: TMat; begin result := mt(mat.SATIN, 0.10, 0.104, 0.11).pat(pat.PIT); end;
function BLK: TMat; begin result := mt(mat.PLASTIC, 0.028, 0.028, 0.030).pat(pat.PANEL); end;
function BEZEL: TMat; begin result := mt(mat.PLASTIC, 0.036, 0.037, 0.039).pat(pat.PANEL); end;
function KNOB_M: TMat; begin result := mt(mat.PLASTIC, 0.013, 0.013, 0.014); end;
function KNOB_ALU: TMat; begin result := mt(mat.ALU, 0.40, 0.41, 0.43); end;
function BTN: TMat; begin result := mt(mat.RUBBER, 0.045, 0.045, 0.047); end;
function GLARE: TMat; begin result := mt(mat.BLACK, 0.028, 0.028, 0.030); end;
function INK: TMat; begin result := mt(mat.PLASTIC, 0.72, 0.72, 0.69); end;
function OLIVE: TMat; begin result := mt(mat.FABRIC, 0.115, 0.135, 0.052).pat(pat.MESH); end;
function OLIVE_DK: TMat; begin result := mt(mat.FABRIC, 0.050, 0.060, 0.030).pat(pat.MESH); end;
function WEB: TMat; begin result := mt(mat.FABRIC, 0.040, 0.050, 0.032).pat(pat.WEBBING); end;
function WEB_RED: TMat; begin result := mt(mat.FABRIC, 0.30, 0.028, 0.022).pat(pat.WEBBING); end;
function SEAT_GREY: TMat; begin result := mt(mat.SATIN, 0.055, 0.057, 0.06).pat(pat.PIT); end;
function FLOOR_M: TMat; begin result := mt(mat.SATIN, 0.032, 0.033, 0.035).pat(pat.NONSLIP); end;
function HOSE_M: TMat; begin result := mt(mat.RUBBER, 0.055, 0.065, 0.040).pat(pat.HOSE); end;
function DZUS_M: TMat; begin result := mt(mat.STEEL, 0.30, 0.30, 0.31); end;
function COMBINER_FRAME: TMat; begin result := mt(mat.PLASTIC, 0.022, 0.022, 0.024); end;
function MIRROR: TMat; begin result := mt(mat.STEEL, 0.55, 0.56, 0.57).x(1.0); end;
function RED_LENS: TMat; begin result := mt(mat.LAMP, 1.0, 0.08, 0.04).x(lamp.ANNUNC); end;
function GREEN_LENS: TMat; begin result := mt(mat.LAMP, 0.2, 1.0, 0.25).x(lamp.GEAR_DOWN); end;
function COMBINER_GLASS: TMat; begin result := mt(mat.GLASS, 0.1, 0.1, 0.1); end;

// Yellow and black hazard stripes, `pitch` m apart: diagonal across a flat
// face, or rings along a tube or a strap (`rings`).
function stripes(pitch: Float; rings: Boolean): TMat;
begin
  var e := pitch;
  if rings then e := -pitch;
  result := mt(mat.PAINT, 0.56, 0.42, 0.02).pat(pat.STRIPE).x(e);
end;

function blkCol: TVec; begin result := BLK.col; end;

// ---------------------------------------------------------------- where things are

function PIT_FLOOR: Float; begin result := 0.16; end;
// Side consoles: height of their tops, inner edge, front and back.
function CON_Y: Float; begin result := 0.415; end;
function CON_X: Float; begin result := 0.235; end;
function CON_Z0: Float; begin result := -5.38; end;
function CON_Z1: Float; begin result := -3.80; end;
// The seat reference point: where the back and pan cushions meet.
function SRP: TVec; begin result := [0.0, 0.27, -4.42]; end;
// The stick's pivot in the floor.
function STICK_AT: TVec; begin result := [0.0, PIT_FLOOR + 0.02, -4.99]; end;

var
  FCanopy: TVecArray;

// The canopy (fa18.py CANOPY): Blender station, half width at the sill, height of the top.
function CANOPY_T: TVecArray;
begin
  if FCanopy.Length = 0 then
    FCanopy := [v3(6.25, 0.40, 0.64), v3(6.00, 0.45, 0.80), v3(5.70, 0.50, 1.00), v3(5.40, 0.52, 1.12), v3(5.00, 0.53, 1.20),
      v3(4.50, 0.53, 1.22), v3(4.00, 0.52, 1.20), v3(3.50, 0.48, 1.12), v3(3.10, 0.42, 0.98), v3(2.70, 0.34, 0.80)];
  result := FCanopy;
end;

function canopyAt(z: Float): TVec;
begin
  var c := CANOPY_T;
  var y := -z;
  if y >= c[0][0] then exit(c[0]);
  for var i := 0 to c.Length - 2 do
  begin
    var a := c[i]; var b := c[i + 1];
    if (a[0] >= y) and (y >= b[0]) then
    begin
      var t := (a[0] - y) / (a[0] - b[0]);
      exit([y, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]);
    end;
  end;
  result := c[c.Length - 1];
end;

// Height of the fuselage's upper skin at station z, x out.
function skinY(z, x: Float): Float;
begin
  var r := fuseAt(-z);
  var hw := r[1]; var top := r[2]; var mid := r[3]; var p := r[5];
  var f := Pow(Max(1 - Pow(Min(Abs(x), hw) / Max(hw, 1e-6), p), 0), 1 / p);
  result := mid + (top - mid) * f;
end;

// Half width of the fuselage skin at station z, height y.
function skinHw(z, y: Float): Float;
begin
  var r := fuseAt(-z);
  var hw := r[1]; var top := r[2]; var mid := r[3]; var bot := r[4]; var p := r[5];
  var f: Float;
  if y >= mid then f := (y - mid) / (top - mid) else f := (mid - y) / (mid - bot);
  result := hw * Pow(Max(1 - Pow(clampP(f, 0, 1), p), 0), 1 / p);
end;

// The inner face of the canopy sill (fa18.py: w - 0.022), and its top.
function sillX(z: Float): Float; begin result := canopyAt(z)[1] - 0.025; end;
function sillTop(z: Float): Float; begin result := fuseAt(-z)[2] - 0.022; end;

// The cockpit's side walls: inside the sill, and inside the skin below it.
function wallX(z, y: Float): Float;
begin
  // (Above the foot of the sill the skin is cut away: the sill is the wall.)
  var foot := skinY(z, sillX(z)) - 0.04;
  result := Max(Min(sillX(z) - 0.004, skinHw(z, Min(y, foot)) - 0.035), 0.26);
end;

// Height of the canopy glass's inside at station z, x out (fa18.py canopy_arc).
function glassY(z, x: Float): Float;
begin
  var ca := canopyAt(z);
  var w := ca[1]; var zt := ca[2];
  var z0 := fuseAt(-z)[2] - 0.04;
  var c := Min(Abs(x) / w, 1);
  result := z0 + (zt - z0) * Sqrt(1 - c * c) - 0.006;
end;

// ---------------------------------------------------------------- outlines

// Rectangle with rounded corners, clockwise (so slab walls face out).
function rrect(hx, hy, r: Float): TVecArray;
begin
  result := [];
  var cs: TVecArray := [V2(1, -1), V2(-1, -1), V2(-1, 1), V2(1, 1)];
  for var q := 0 to 3 do
  begin
    var sx := cs[q][0]; var sy := cs[q][1];
    var c: TVec := [sx * (hx - r), sy * (hy - r)];
    for var i := 0 to 4 do
    begin
      var a := -FRAC_PI_2 * q - (i / 4) * FRAC_PI_2;
      result.Add(V2(c[0] + Cos(a) * r, c[1] + Sin(a) * r));
    end;
  end;
end;

// An outline turned clockwise (slab walls then face out); `hole` turns it the other way.
function wind(const v: TVecArray; hole: Boolean): TVecArray;
begin
  var n := v.Length;
  var area: Float := 0;
  for var i := 0 to n - 1 do
  begin
    var a := v[i]; var b := v[(i + 1) mod n];
    area := area + (a[0] * b[1] - a[1] * b[0]);
  end;
  if (area > 0) <> hole then result := revArr(v) else result := v;
end;

// A quad facing `toward`.
procedure quadTo(m: TMesh; mm: TMat; const p: TVecArray; const toward: TVec);
begin
  var n := cross(sw.math.sub(p[1], p[0]), sw.math.sub(p[2], p[0]));
  var c := scale(add(add(p[0], p[1]), add(p[2], p[3])), 0.25);
  if dot(n, sw.math.sub(toward, c)) < 0 then m.quad(mm, revArr(p)) else m.quad(mm, p);
end;

function ccw(const v: TVecArray): TVecArray; begin result := revArr(v); end;

// Octagon (a box with its corners cut by `c`), clockwise.
function octagon(hx, hy, c: Float): TVecArray;
begin
  result := [V2(hx - c, -hy), V2(-hx + c, -hy), V2(-hx, -hy + c), V2(-hx, hy - c),
    V2(-hx + c, hy), V2(hx - c, hy), V2(hx, hy - c), V2(hx, -hy + c)];
end;

// Catmull-Rom through p, `sub_` segments a span.
function catmull(const p: TVecArray; sub_: Integer): TVecArray;
begin
  var n := p.Length;
  result := [];
  for var i := 0 to n - 2 do
  begin
    var a := p[Max(i - 1, 0)]; var b := p[i]; var c := p[i + 1]; var d := p[Min(i + 2, n - 1)];
    for var k := 0 to sub_ - 1 do
    begin
      var t := k / sub_;
      var t2 := t * t; var t3 := t2 * t;
      var o: TVec := [];
      for var j := 0 to 2 do
        o.Add(0.5 * (2 * b[j] + (-a[j] + c[j]) * t + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t2 + (-a[j] + 3 * b[j] - 3 * c[j] + d[j]) * t3));
      result.Add(o);
    end;
  end;
  result.Add(p[n - 1]);
end;

// ---------------------------------------------------------------- what sits on a panel

procedure word(m: TMesh; f: TFace; u, v, h: Float; const s: String);
begin
  var n := Max(s.Length, 1);
  var hw := (n * 1.45 - 0.45) * h * 0.25 + h * 0.3;
  rect(m, legendMat(style.TEXT, sid(s), blkCol), f.atH(u, v, 0.0004), f.ax, f.ay, hw, h * 0.72);
end;

// Made-up lettering filling `hw` x `hh`.
procedure fake(m: TMesh; f: TFace; u, v, hw, hh: Float);
begin
  rect(m, legendMat(style.TEXT, 0, blkCol), f.atH(u, v, 0.0004), f.ax, f.ay, hw, hh);
end;

procedure dzus(m: TMesh; f: TFace; u, v, seed: Float);
begin
  var c := f.at(u, v);
  m.lathe(DZUS_M, c, f.n, [V2(0.0036, 0.0), V2(0.0036, 0.0006), V2(0.0029, 0.0013), V2(0.0, 0.0014)], 10, true);
  m.rbox(KNOB_M, madd(c, f.n, 0.0013), [0.0028, 0.00045, 0.00025], 0.0001, qMul(f.rot, qRotZ(hash(seed) * PI)));
end;

// A console panel: a black plate standing proud with a Dzus fastener in each corner.
procedure plate(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float);
begin
  var cu := (u0 + u1) * 0.5; var cv := (v0 + v1) * 0.5;
  var hu := (u1 - u0) * 0.5 - 0.0007; var hv := (v1 - v0) * 0.5 - 0.0007;
  m.rbox(BLK, f.atH(cu, cv, 0.0015), [hu, hv, 0.0028], 0.0012, f.rot);
  var g := f.sub(0, 0, 0.0043);
  var qs := QUADS;
  for var k := 0 to 3 do
    dzus(m, g, cu + qs[k][0] * (hu - 0.0055), cv + qs[k][1] * (hv - 0.0055), seed + k);
end;

// A black knob with a white pointer line, and its scale printed round it.
procedure knob(m: TMesh; f: TFace; u, v, r, seed: Float; scl: Boolean);
begin
  var c := f.at(u, v);
  var n := f.n;
  m.lathe(KNOB_M, c, n, [V2(r * 1.35, 0.0), V2(r * 1.35, r * 0.32), V2(r * 1.12, r * 0.45), V2(r * 0.92, r * 0.5), V2(r * 0.92, r * 1.45), V2(r * 0.82, r * 1.62), V2(0.0, r * 1.65)], 16, false);
  var a := (hash(seed) - 0.5) * 2.6;
  var rot := qMul(f.rot, qRotZ(a));
  m.rbox(INK, add(madd(c, n, r * 1.65), qRotate(rot, [0, r * 0.42, 0])), [r * 0.11, r * 0.42, 0.0003], 0.0001, rot);
  m.rbox(INK, add(madd(c, n, r * 0.42), qRotate(rot, [0, r * 1.25, 0])), [r * 0.08, r * 0.12, 0.0003], 0.0001, rot);
  if scl then rect(m, legendMat(style.SCALE, Floor(hash(seed + 3) * 9), blkCol), madd(c, n, 0.0004), f.ax, f.ay, r * 2.7, r * 2.7);
end;

// A chunky machined knob (the UFC's channel selectors).
procedure knobAlu(m: TMesh; f: TFace; u, v, r: Float);
begin
  var c := f.at(u, v);
  m.lathe(KNOB_ALU.pat(pat.KNURL), c, f.n, [V2(r * 1.1, 0.0), V2(r * 1.1, r * 0.25), V2(r, r * 0.3), V2(r, r * 1.1), V2(r * 0.9, r * 1.25), V2(0.0, r * 1.28)], 18, false);
  m.disc(KNOB_M, madd(c, f.n, r * 1.285), f.n, f.ay, r * 0.55, 14);
end;

// Lever-lock toggle switch.
procedure toggle(m: TMesh; f: TFace; u, v: Float; up: Boolean);
begin
  var c := f.at(u, v);
  var n := f.n;
  m.lathe(CHROME, c, n, [V2(0.0048, 0.0), V2(0.0048, 0.0016), V2(0.0036, 0.0020), V2(0.0036, 0.0040), V2(0.0, 0.0042)], 8, false);
  var dv := -0.0055;
  if up then dv := 0.0055;
  var tip := madd(c, n, 0.0145, f.ay, dv);
  m.tube(CHROME, [madd(c, n, 0.004), tip], lambda (t: Float): Float => 0.0016 + 0.0006 * t, 8, true);
  m.dome(CHROME, tip, normalize(sw.math.sub(tip, c)), 0.0023, 0.0018, 8, 0.0);
end;

// A switch under a hinged guard: red, or striped yellow and black.
procedure guarded(m: TMesh; f: TFace; u, v: Float; hazard: Boolean);
begin
  toggle(m, f, u, v, false);
  var col: TMat;
  if hazard then col := stripes(0.005, false) else col := mt(mat.PAINT, 0.34, 0.03, 0.02);
  var rot := qMul(f.rot, qRotX(-0.12));
  m.rbox(col, f.atH(u, v - 0.002, 0.011), [0.0085, 0.015, 0.0085], 0.0022, rot);
end;

// Square push button with its legend.
procedure pbutton(m: TMesh; f: TFace; u, v, hw, hh: Float; st, s: Integer);
begin
  m.rbox(BEZEL, f.atH(u, v, 0.0035), [hw + 0.0014, hh + 0.0014, 0.0035], 0.0011, f.rot);
  rect(m, legendMat(st, s, [0.02, 0.02, 0.021]), f.atH(u, v, 0.0072), f.ax, f.ay, hw, hh);
end;

// A round push button.
procedure rbutton(m: TMesh; f: TFace; u, v, r: Float);
begin
  m.lathe(BEZEL, f.at(u, v), f.n, [V2(r * 1.4, 0.0), V2(r * 1.4, r * 0.3), V2(r, r * 0.35), V2(r, r * 1.0), V2(r * 0.85, r * 1.15), V2(0.0, r * 1.18)], 12, false);
end;

// A warning light: a lens with its legend, dark until lit.
procedure light(m: TMesh; f: TFace; u, v, hw, hh: Float; s: Integer; lens: TMat);
begin
  m.rbox(BEZEL, f.atH(u, v, 0.003), [hw + 0.002, hh + 0.002, 0.003], 0.0012, f.rot);
  m.rbox(lens, f.atH(u, v, 0.0062), [hw, hh, 0.0006], 0.0004, f.rot);
  rect(m, legendMat(style.BUTTON, s, [0.03, 0.02, 0.02]), f.atH(u, v, 0.0070), f.ax, f.ay, hw, hh);
end;

// Fill a console panel with rows of knobs, toggles and buttons and their
// legends, made up from `seed` the way the Hornet's panels look.
procedure populate(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float; title: String = '');
begin
  var g := f.sub(0, 0, 0.0043);
  var w := u1 - u0;
  var top := v1;
  if title <> '' then
  begin
    word(m, g, (u0 + u1) * 0.5, v1 - 0.007, 0.0042, title);
    top := top - 0.012;
  end;
  var h := top - v0;
  var rows := Max(Floor(h / 0.044), 1);
  var rh := h / rows;
  for var r := 0 to rows - 1 do
  begin
    var vy := top - (r + 0.55) * rh;
    var kind := Floor(hash(seed + r * 3.1) * 5);
    var pitch: Float;
    if kind = 0 then pitch := 0.042 else if kind = 1 then pitch := 0.030 else if kind = 2 then pitch := 0.032 else pitch := 0.036;
    var n := Max(Floor((w - 0.016) / pitch), 1);
    var start := (u0 + u1) * 0.5 - (n - 1) * pitch * 0.5;
    for var i := 0 to n - 1 do
    begin
      var x := start + i * pitch;
      var s2 := seed + r * 13 + i * 1.37;
      var pick := hash(s2);
      if pick < 0.14 then continue;
      case kind of
        0: begin
          knob(m, g, x, vy - 0.004, 0.0058, s2, true);
          fake(m, g, x, vy + 0.0155, 0.013, 0.003);
        end;
        1: begin
          toggle(m, g, x, vy - 0.002, pick > 0.55);
          fake(m, g, x, vy + 0.0125, 0.011, 0.0028);
          fake(m, g, x, vy - 0.0145, 0.008, 0.0026);
        end;
        2: begin
          if pick > 0.8 then guarded(m, g, x, vy - 0.002, pick > 0.93)
          else toggle(m, g, x, vy - 0.002, pick > 0.4);
          fake(m, g, x, vy + 0.0145, 0.012, 0.0028);
        end;
        3: begin
          pbutton(m, g, x, vy - 0.002, 0.0095, 0.0085, style.BUTTON, 0);
          fake(m, g, x, vy + 0.014, 0.012, 0.0028);
        end;
      else
        if pick > 0.5 then knob(m, g, x, vy - 0.003, 0.0048, s2, false)
        else toggle(m, g, x, vy - 0.002, pick > 0.3);
        fake(m, g, x, vy + 0.0135, 0.012, 0.0028);
      end;
    end;
  end;
end;

// ---------------------------------------------------------------- forward declarations

procedure walls(m: TMesh); forward;
procedure rear(m: TMesh); forward;
procedure canopyFittings(m: TMesh); forward;
function upperFace: TFace; forward;
procedure upperPanel(m: TMesh; f: TFace); forward;
procedure hood(m: TMesh); forward;
procedure hud(m: TMesh); forward;
procedure lowerPanel(m: TMesh; b: TBuilder); forward;
procedure consoles(m: TMesh; b: TBuilder); forward;
procedure combiner(m: TMesh); forward;
function hoodLipY(x: Float): Float; forward;

// ---------------------------------------------------------------- the cockpit

procedure buildPit(b: TBuilder);
begin
  var tub := TMesh.Create;
  walls(tub);
  rear(tub);
  canopyFittings(tub);
  b.fixed('cockpit tub', G_ENGINE, tub);

  var p := TMesh.Create;
  var up := upperFace;
  upperPanel(p, up);
  hood(p);
  hud(p);
  lowerPanel(p, b);
  b.fixed('instrument panel', G_ENGINE, p);

  var c := TMesh.Create;
  consoles(c, b);
  b.fixed('consoles', G_ENGINE, c);

  var s := TMesh.Create;
  seat(s);
  b.fixed('ejection seat', G_ENGINE, s);

  var g := TMesh.Create;
  combiner(g);
  var k := b.fixed('hud combiner', G_ENGINE, g);
  b.pieces[k].glass := true;

  controls(b, 0.12);
end;

// ---------------------------------------------------------------- walls, floor, rear deck

procedure walls(m: TMesh);
begin
  var z0 := -6.02; var z1 := -3.40;
  for var s in [-1.0, 1.0] do
  begin
    // The side wall: from the floor up to the canopy sill, following the skin.
    m.patch(GREY, 40, 14, s < 0, function (u, v: Float): TSP
      begin
        var z := z0 + (z1 - z0) * u;
        var top := sillTop(z) - 0.004;
        var y := PIT_FLOOR - 0.02 + (top - PIT_FLOOR + 0.02) * v;
        result := SP([s * wallX(z, y), y, z], z, y, 0);
      end);
    // The rounded inner lip of the sill on top of it, with the canopy's lock hooks.
    var lip: TVecArray := [];
    for var i := 0 to 40 do
    begin
      var z := z0 + 0.1 + ((z1 - z0 - 0.1) * i) / 40;
      lip.Add([s * (sillX(z) - 0.008), sillTop(z) - 0.007, z]);
    end;
    m.tube(GREY, lip, lambda (t: Float): Float => 0.010, 14, true);
    for var k := 0 to 6 do
    begin
      var z := -5.55 + k * 0.30;
      var p: TVec := [s * (sillX(z) - 0.020), sillTop(z) - 0.012, z];
      m.rbox(GREY_DK, p, [0.008, 0.012, 0.016], 0.003, Q_ID);
      m.bolt(STEEL, add(p, [-s * 0.008, 0, 0]), scale(XV, -s), 0.0035);
      m.rbox(GREY_DK, add(p, [s * 0.006, -0.018, 0]), [0.004, 0.012, 0.024], 0.002, Q_ID);
    end;
  end;
  // Rows of screws along the walls' panel joints above the consoles, and a seam between them.
  for var s in [-1.0, 1.0] do
  begin
    var rowsY: TFloatArray := [0.455, 0.585];
    for var row in rowsY do
      for var k := 0 to 25 do
      begin
        var z := -5.15 + k * 0.052;
        var x := s * (wallX(z, row) - 0.0005);
        m.screw(SCREW_PAINT, [x, row, z], scale(XV, -s), 0.0022, k + row * 10);
      end;
    for var k := 0 to 5 do
    begin
      var z := -5.0 + k * 0.26;
      var y0 := CON_Y + 0.01; var y1 := sillTop(z) - 0.03;
      m.tube(GREY_DK, [v3(s * (wallX(z, y0) - 0.001), y0, z), v3(s * (wallX(z, y1) - 0.001), y1, z)], lambda (t: Float): Float => 0.0012, 4, false);
    end;
  end;
  // The floor, its gritty walkway, and the pedal well in front.
  m.patch(FLOOR_M, 6, 16, true, function (u, v: Float): TSP
    begin
      var z := -6.0 + 2.25 * v;
      var x := (u * 2 - 1) * (wallX(z, PIT_FLOOR) + 0.01);
      result := SP([x, PIT_FLOOR, z], x, z, 0);
    end);
  quadTo(m, GREY_DK, [v3(-0.36, PIT_FLOOR - 0.01, -5.98), v3(0.36, PIT_FLOOR - 0.01, -5.98), v3(0.36, 0.30, -5.98), v3(-0.36, 0.30, -5.98)], EYE);
end;

function deckY(x, z: Float): Float; begin result := skinY(z, x) - 0.035; end;
function deckAt(x, z, h: Float): TVec; begin result := [x, deckY(x, z) + h, z]; end;

// Behind the seat: the bulkhead, the deck under the back of the canopy and what is on it.
procedure rear(m: TMesh);
begin
  var zb := -3.74;
  m.patch(GREY, 12, 8, true, function (u, v: Float): TSP
    begin
      var x := (u * 2 - 1) * (wallX(zb, 0.4) + 0.01);
      var top := deckY(x, zb);
      var y := PIT_FLOOR - 0.02 + (top - PIT_FLOOR + 0.02) * v;
      result := SP([x, y, zb], x, y, 0);
    end);
  m.patch(GREY, 14, 8, true, function (u, v: Float): TSP
    begin
      var z := zb + (-3.12 - zb) * v;
      var x := (u * 2 - 1) * (sillX(z) + 0.004);
      result := SP([x, deckY(x, z), z], x, z, 0);
    end);
  // Avionics boxes and the canopy actuator's housing on the deck.
  m.rbox(GREY_DK, deckAt(0, -3.45, 0.04), [0.09, 0.05, 0.20], 0.02, Q_ID);
  m.tube(CHROME, [deckAt(0, -3.62, 0.06), deckAt(0, -3.30, 0.11)], lambda (t: Float): Float => 0.012, 12, true);
  for var s in [-1.0, 1.0] do
  begin
    m.rbox(BLK, deckAt(s * 0.24, -3.55, 0.025), [0.08, 0.03, 0.12], 0.006, Q_ID);
    for var k := 0 to 2 do
      dzus(m, TFace.Make(deckAt(s * 0.24, -3.55, 0.056), XV, NEG_Z), -0.06 + k * 0.06, 0.1, k + s);
  end;
  // (facing forward, toward the seat)
  var f := TFace.Make([-0.20, deckY(0, zb) - 0.12, zb - 0.0005], neg(XV), YV);
  rect(m, legendMat(style.RED_PLACARD, sid('DANGER'), GREY.col), f.o, f.ax, f.ay, 0.035, 0.012);
end;

// Inside the canopy: the windscreen arch's lining and its three rear-view
// mirrors, the canopy's frame along the sills.
procedure canopyFittings(m: TMesh);
begin
  var za := -5.55;
  var ca := canopyAt(za);
  var w := ca[1]; var zt := ca[2];
  var z0 := fuseAt(-za)[2] - 0.04;
  var arc := function (a, grow: Float): TVec
    begin
      result := [(w - grow) * Cos(a), z0 + (zt - grow - z0) * Sin(a), za];
    end;
  // The arch's inner face: a broad black band with a row of bolts.
  var n := 40;
  var band: TSPRows := [];
  var dzs: TFloatArray := [-0.035, 0.0, 0.030];
  var gs: TFloatArray := [0.034, 0.040, 0.034];
  for var i := 0 to n do
  begin
    var a := (PI * i) / n;
    var row: TSPRow := [];
    for var j := 0 to 2 do
      row.Add(SP(madd(arc(a, gs[j]), ZV, dzs[j]), a, dzs[j], 0));
    band.Add(row);
  end;
  m.grid(BLK, band, false, false);
  for var i := 1 to 23 do
  begin
    var a := (PI * i) / 24;
    var p := arc(a, 0.041);
    var nrm := neg(normalize([p[0], p[1] - z0, 0]));
    m.screw(SCREW_BLACK, madd(p, ZV, 0.008), nrm, 0.0028, i);
  end;
  // Mirrors: top centre and one each side, angled to show the pilot what is behind.
  var mirrors: TVecArray := [V2(FRAC_PI_2, 0.0), V2(FRAC_PI_2 + 0.62, 0.30), V2(FRAC_PI_2 - 0.62, -0.30)];
  for var ay in mirrors do
  begin
    var a := ay[0]; var yaw := ay[1];
    var p := madd(arc(a, 0.050), ZV, 0.035);
    var down := neg(normalize([p[0], p[1] - z0, 0]));
    var rot := qMul(qArc(NEG_Y, down), qRotY(yaw));
    m.tube(BLK, [arc(a, 0.040), p], lambda (t: Float): Float => 0.005, 8, false);
    var faceRot := qMul(rot, qRotX(-0.55));
    var bc := add(p, qRotate(rot, [0, -0.012, 0.01]));
    m.rbox(BLK, bc, [0.050, 0.020, 0.007], 0.005, faceRot);
    var c := add(bc, qRotate(faceRot, [0, 0, 0.0085]));
    m.rbox(MIRROR, c, [0.045, 0.016, 0.0006], 0.004, faceRot);
  end;
  // The canopy's own frame along each sill: rounded, black inside.
  for var s in [-1.0, 1.0] do
  begin
    var rail: TVecArray := [];
    for var i := 0 to 36 do
    begin
      var z := -6.15 + (3.40 * i) / 36;
      rail.Add([s * (canopyAt(z)[1] - 0.012), sillTop(z) + 0.022, z]);
    end;
    m.tube(BLK, rail, lambda (t: Float): Float => 0.013, 14, true);
  end;
end;

// ---------------------------------------------------------------- instrument panel

// The upper panel (DDIs and UFC), leaning back 18 degrees.
function upperFace: TFace;
begin
  var t := (18 * PI) / 180;
  result := TFace.Make([0.0, 0.635, -5.27], XV, [0, Cos(t), -Sin(t)]);
end;

// The lower panel (AMPCD, IFEI, standby instruments), further forward and steeper.
function lowerFace: TFace;
begin
  var t := (8 * PI) / 180;
  result := TFace.Make([0.0, 0.385, -5.425], XV, [0, Cos(t), -Sin(t)]);
end;

// A face at (u, v) on f, turned about its up axis to look toward the eye by `share`.
function towardEye(f: TFace; u, v, share: Float): TFace;
begin
  var o := f.at(u, v);
  var n := normalize(vlerp(f.n, normalize(sw.math.sub(EYE, o)), share));
  var ax := normalize(cross(f.ay, n));
  result := TFace.Make(o, ax, cross(n, ax));
end;

function DDI_U: Float; begin result := 0.205; end;
function DDI_H: Float; begin result := 0.090; end;

procedure ddi(m: TMesh; f: TFace; id: Integer; h, seed: Float); forward;
procedure ufc(m: TMesh; f: TFace); forward;
procedure hudControls(m: TMesh; f: TFace); forward;
procedure masterArm(m: TMesh; f: TFace); forward;
procedure firePanel(m: TMesh; f: TFace); forward;

procedure upperPanel(m: TMesh; f: TFace);
begin
  var none: TVecArrays := [];
  // The panel itself, and its side wings angled in toward the seat.
  m.slab(BLK, rrect(0.335, 0.122, 0.01), none, f.atH(0, 0, 0), f.ax, f.ay, 0.03);
  for var s in [-1.0, 1.0] do
  begin
    var e := f.at(s * 0.335, 0);
    var dx := Abs(s * (wallX(e[2], e[1]) + 0.004) - e[0]);
    var outp: TVec := [s * (wallX(e[2], e[1]) + 0.004), e[1], e[2] + 0.55 * dx];
    var wing := TFace.Make(scale(add(e, outp), 0.5), scale(sw.math.sub(outp, e), s), f.ay);
    var hw := Max(vlength(sw.math.sub(outp, e)) * 0.5 + 0.004, 0.03);
    // (web port) The outer top corner is cut down to the sill: square, it
    // stood above the side wall in front of the canopy glass. The switches
    // move in a little to stay on the panel.
    var hh := 0.122;
    var cosT := Cos((18 * PI) / 180);
    var vOut := Min((Min(sillTop(outp[2]), hoodLipY(Abs(outp[0]))) - 0.006 - e[1]) / cosT, hh);
    var cut := 0.10;
    var outline: TVecArray;
    if s > 0 then outline := [V2(hw, -hh), V2(-hw, -hh), V2(-hw, hh), V2(hw - cut, hh), V2(hw, vOut)]
    else outline := [V2(hw, -hh), V2(-hw, -hh), V2(-hw, vOut), V2(-hw + cut, hh), V2(hw, hh)];
    m.slab(BLK, outline, none, wing.o, wing.ax, wing.ay, 0.02);
    var g := wing.sub(-s * 0.03, 0, 0);
    if s < 0 then masterArm(m, g) else firePanel(m, g);
  end;
  // The two DDIs, canted toward the pilot, and the UFC between them.
  ddi(m, towardEye(f, -DDI_U, 0, 0.55), screens.DDI_L, DDI_H, 1);
  ddi(m, towardEye(f, DDI_U, 0, 0.55), screens.DDI_R, DDI_H, 7);
  ufc(m, f.sub(0, 0.032, 0));
  hudControls(m, f.sub(0, -0.082, 0));
end;

// A display: the octagonal bezel, five buttons a side, mode, brightness and
// contrast knobs in its corners, the screen recessed behind it.
procedure ddi(m: TMesh; f: TFace; id: Integer; h, seed: Float);
begin
  var s := h * 0.71;
  var holes: TVecArrays := [ccw(rrect(s + 0.003, s + 0.003, 0.004))];
  m.slab(BEZEL, octagon(h, h, h * 0.26), holes, f.atH(0, 0, 0.018), f.ax, f.ay, 0.018);
  // The lip round the glass, and the screen behind it.
  var holes2: TVecArrays := [ccw(rrect(s, s, 0.002))];
  m.slab(BLK, rrect(s + 0.003, s + 0.003, 0.004), holes2, f.atH(0, 0, 0.009), f.ax, f.ay, 0.002);
  screenQuad(m, mt(mat.DISPLAY, 0, 0, 0).x(id), f.atH(0, 0, 0.0085), f.ax, f.ay, s, s);
  var g := f.sub(0, 0, 0.018);
  var e := h - 0.0125;
  for var k := 0 to 4 do
  begin
    var t := (k - 2) * 0.024;
    var bs: TVecArray := [v3(t, e, 0), v3(t, -e, 0), v3(-e, t, FRAC_PI_2), v3(e, t, FRAC_PI_2)];
    for var bq in bs do
    begin
      var q := qMul(g.rot, qRotZ(bq[2]));
      m.rbox(BTN, g.atH(bq[0], bq[1], 0.0022), [0.0062, 0.0050, 0.0024], 0.0016, q);
    end;
  end;
  var c := h - h * 0.13 - 0.004;
  knob(m, g, -c, c, 0.0055, seed, false);
  knob(m, g, -c, -c, 0.0050, seed + 1, false);
  knob(m, g, c, -c, 0.0050, seed + 2, false);
  word(m, g, -c + 0.003, c + 0.011, 0.003, 'NIGHT');
  word(m, g, -c - 0.001, -c - 0.010, 0.0028, 'BRT');
  word(m, g, c + 0.0, -c - 0.010, 0.0028, 'CONT');
  var sc: TVecArray := [V2(-1, 0.62), V2(1, 0.62), V2(-1, -0.62), V2(1, -0.62)];
  for var dd in sc do
    m.screw(SCREW_BLACK, g.atH(dd[0] * (h - 0.004), dd[1] * (h - 0.03), 0), g.n, 0.0018, seed + dd[0] + dd[1]);
end;

// The up-front control: keypad, scratchpad, the five option windows and
// their select buttons, the radio channel knobs and the function buttons.
procedure ufc(m: TMesh; f: TFace);
begin
  var hw := 0.086; var hh := 0.088;
  var none: TVecArrays := [];
  m.slab(BEZEL, rrect(hw, hh, 0.006), none, f.atH(0, 0, 0.012), f.ax, f.ay, 0.012);
  var g := f.sub(0, 0, 0.012);
  // Scratchpad and option windows, each sunk in a black well.
  var win := procedure (u, v, w, h: Float; id: Integer)
    begin
      m.rbox(BLK, g.atH(u, v, 0.0004), [w + 0.003, h + 0.003, 0.0012], 0.0012, g.rot);
      screenQuad(m, mt(mat.DISPLAY, 0, 0, 0).x(id), g.atH(u, v, 0.0018), g.ax, g.ay, w, h);
    end;
  win(-0.024, 0.068, 0.034, 0.0085, screens.SCRATCH);
  for var k := 0 to 4 do
  begin
    var v := 0.068 - k * 0.0245;
    win(0.046, v, 0.022, 0.0082, screens.OPTION + k);
    rbutton(m, g, 0.0165, v, 0.0042);
  end;
  // Keypad: 1 2 3 / 4 5 6 / 7 8 9 / CLR 0 ENT.
  var keys: TStrArray := ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'CLR', '0', 'ENT'];
  for var i := 0 to keys.Length - 1 do
  begin
    var c := i mod 3; var r := i div 3;
    pbutton(m, g, -0.044 + c * 0.0205, 0.044 - r * 0.021, 0.0080, 0.0072, style.KEY, sid(keys[i]));
  end;
  // Left column: I/P, the ADF switch, volume, COMM 1 and its channel window.
  var lx := -0.074;
  rbutton(m, g, lx, 0.066, 0.0042);
  word(m, g, lx, 0.076, 0.0026, 'I/P');
  toggle(m, g, lx, 0.044, true);
  word(m, g, lx, 0.053, 0.0026, 'ADF');
  knob(m, g, lx, 0.018, 0.0045, 3, false);
  word(m, g, lx, 0.028, 0.0026, 'VOL');
  word(m, g, lx, 0.005, 0.0024, 'COMM 1');
  win(lx, -0.010, 0.0065, 0.0065, screens.COMM1);
  // Right column: brightness, EMCON, volume, COMM 2.
  var rx := 0.078;
  knob(m, g, rx, 0.066, 0.0042, 4, false);
  word(m, g, rx, 0.076, 0.0026, 'BRT');
  rbutton(m, g, rx, 0.044, 0.0042);
  word(m, g, rx, 0.0525, 0.0024, 'EMCON');
  knob(m, g, rx, 0.018, 0.0045, 5, false);
  word(m, g, rx, 0.028, 0.0026, 'VOL');
  word(m, g, rx, 0.005, 0.0024, 'COMM 2');
  win(rx, -0.010, 0.0065, 0.0065, screens.COMM2);
  // Function buttons along the bottom, the channel knobs at the corners.
  var fns: TStrArray := ['A/P', 'IFF', 'TCN', 'ILS', 'D/L', 'BCN', 'ON/OFF'];
  for var i := 0 to fns.Length - 1 do
    pbutton(m, g, -0.0515 + i * 0.0172, -0.040, 0.0070, 0.0058, style.KEY, sid(fns[i]));
  knobAlu(m, g, -0.072, -0.066, 0.0085);
  knobAlu(m, g, 0.072, -0.066, 0.0085);
  var sc: TVecArray := [V2(-1, 1), V2(1, 1)];
  for var dd in sc do
    m.screw(SCREW_BLACK, g.at(dd[0] * (hw - 0.005), dd[1] * (hh - 0.005)), g.n, 0.0017, dd[0] * 3 + dd[1]);
end;

// The HUD's control panel under the UFC: knobs and switches with their legends.
procedure hudControls(m: TMesh; f: TFace);
begin
  var none: TVecArrays := [];
  m.slab(BLK, rrect(0.086, 0.036, 0.004), none, f.atH(0, 0, 0.006), f.ax, f.ay, 0.006);
  var g := f.sub(0, 0, 0.006);
  var items: TVecArray := [v3(-0.068, 0.010, 1), v3(-0.040, 0.012, 0), v3(-0.012, 0.010, 1), v3(0.016, 0.012, 2), v3(0.046, 0.010, 1),
    v3(0.072, 0.012, 0), v3(-0.040, -0.020, 2), v3(-0.010, -0.020, 1), v3(0.022, -0.020, 1)];
  var names: TStrArray := ['NORM', 'BRT', 'DAY', 'BLK LVL', 'W/B', 'BAL', 'AOA', 'ALT', 'ATT'];
  for var k := 0 to items.Length - 1 do
  begin
    var u := items[k][0]; var v := items[k][1]; var t := Round(items[k][2]);
    if t = 0 then knob(m, g, u, v - 0.004, 0.0062, k, false)
    else if t = 1 then toggle(m, g, u, v - 0.003, k mod 2 = 0)
    else knob(m, g, u, v - 0.004, 0.0048, k + 9, false);
    word(m, g, u, v + 0.0125, 0.0027, names[k]);
  end;
  word(m, g, 0.003, -0.033, 0.0024, 'BARO');
  word(m, g, 0.040, -0.026, 0.0024, 'INS');
end;

// Left of the left DDI: fire extinguisher, master arm, A/A and A/G, the emergency jettison button.
procedure masterArm(m: TMesh; f: TFace);
begin
  light(m, f, 0, 0.088, 0.022, 0.014, sid('FIRE'), RED_LENS);
  light(m, f, 0, 0.058, 0.020, 0.010, sid('MASTER CAUTION'), mt(mat.LAMP, 1.0, 0.55, 0.05).x(lamp.ANNUNC));
  guarded(m, f, -0.012, 0.022, true);
  word(m, f, 0.012, 0.022, 0.0026, 'EXTGH');
  pbutton(m, f, 0.012, -0.010, 0.010, 0.007, style.BUTTON, sid('A/A'));
  pbutton(m, f, 0.012, -0.030, 0.010, 0.007, style.BUTTON, sid('A/G'));
  toggle(m, f, -0.016, -0.020, false);
  word(m, f, -0.016, -0.004, 0.0026, 'MASTER ARM');
  m.lathe(stripes(0.004, false), f.at(0, -0.075), f.n, [V2(0.017, 0.0), V2(0.017, 0.004), V2(0.0, 0.004)], 20, false);
  m.lathe(BEZEL, f.atH(0, -0.075, 0.004), f.n, [V2(0.011, 0.0), V2(0.011, 0.006), V2(0.009, 0.008), V2(0.0, 0.008)], 18, false);
  word(m, f, 0, -0.100, 0.0028, 'EMERG JETT');
end;

// Right of the right DDI: the right engine's and the APU's fire lights, IR cooling, the HMD knob, the spin recovery switch.
procedure firePanel(m: TMesh; f: TFace);
begin
  light(m, f, 0, 0.088, 0.022, 0.014, sid('FIRE'), RED_LENS);
  light(m, f, 0, 0.058, 0.020, 0.010, sid('APU FIRE'), RED_LENS);
  guarded(m, f, -0.01, 0.022, false);
  word(m, f, -0.01, 0.038, 0.0026, 'IR COOL');
  knob(m, f, 0, -0.012, 0.0055, 2, true);
  word(m, f, 0, 0.004, 0.0026, 'HMD');
  // The spin recovery switch under its striped guard, on a striped plate.
  m.rbox(stripes(0.006, false), f.atH(0, -0.068, 0.002), [0.022, 0.03, 0.002], 0.002, f.rot);
  guarded(m, f, 0, -0.066, true);
  word(m, f, 0, -0.034, 0.0028, 'SPIN');
end;

// (web port) Height of the hood's rear lip at |x| (its outline in hood()).
function hoodLipY(x: Float): Float;
begin
  var pts: TVecArray := [V2(0.0, 0.782), V2(0.26, 0.778), V2(0.43, 0.755), V2(0.482, 0.70), V2(0.494, 0.60)];
  if x <= 0 then exit(pts[0][1]);
  for var i := 0 to pts.Length - 2 do
  begin
    var x0 := pts[i][0]; var y0 := pts[i][1]; var x1 := pts[i + 1][0]; var y1 := pts[i + 1][1];
    if x <= x1 then exit(y0 + ((y1 - y0) * (x - x0)) / (x1 - x0));
  end;
  result := pts[pts.Length - 1][1];
end;

// The glareshield's hood over the upper panel, running forward under the windscreen.
procedure hood(m: TMesh);
begin
  // The hood's rear edge seen from the seat: a broad flat top, rounded
  // corners, the sides coming down beside the DDIs.
  var rearPts := catmull([
    v3(-0.488, 0.47, -5.17), v3(-0.494, 0.60, -5.18), v3(-0.482, 0.70, -5.20), v3(-0.43, 0.755, -5.225),
    v3(-0.26, 0.778, -5.25), v3(0.0, 0.782, -5.26), v3(0.26, 0.778, -5.25), v3(0.43, 0.755, -5.225),
    v3(0.482, 0.70, -5.20), v3(0.494, 0.60, -5.18), v3(0.488, 0.47, -5.17)], 5);
  var nz := 14;
  var frontZ := -6.16;
  var rows: TSPRows := [];
  for var i := 0 to nz do
  begin
    var t := i / nz;
    var row: TSPRow := [];
    for var p in rearPts do
    begin
      var z := p[2] + (frontZ - p[2]) * t;
      // Forward, the hood drops to the skin under the windscreen and spreads to the glass.
      var e := t * t * (3 - 2 * t);
      var flr := skinY(z, p[0] * 0.9) + 0.005;
      var lim := glassY(z, p[0]) - 0.02;
      var y0 := Min(p[1], lim);
      var y := Max(Min(y0 + (Max(flr, 0.5) - y0) * e * 0.85, lim), Min(flr, y0));
      row.Add(SP([p[0] * (1 - 0.04 * t), y, z], p[0], z, 0));
    end;
    rows.Add(row);
  end;
  m.grid(GLARE.pat(pat.PIT), rows, false, true);
  // Its underside back from the lip, and the thick rolled lip itself.
  var under: TSPRows := [];
  for var i := 0 to 3 do
  begin
    var t := (i / 3) * 0.11;
    var row: TSPRow := [];
    for var p in rearPts do row.Add(SP([p[0] * 0.985, p[1] - 0.016, p[2] - t], p[0], t, 0));
    under.Add(row);
  end;
  m.grid(GLARE, under, false, false);
  var lip: TVecArray := [];
  for var p in rearPts do lip.Add(add(p, [0, -0.007, 0.004]));
  m.tube(GLARE, lip, lambda (t: Float): Float => 0.0095, 12, true);
end;

// The HUD on top of the hood: its body, the lock and shoot lights, the
// combiner's lattice brackets and the camera at their foot.
procedure hud(m: TMesh);
begin
  var body: TVec := [0.0, 0.818, -5.37];
  m.rbox(BLK, body, [0.096, 0.042, 0.13], 0.012, qRotX(0.06));
  // Its rear face, sloping, with the two lights.
  var rf := TFace.Make([0.0, 0.826, -5.236], XV, [0, 1, 0.25]);
  m.rbox(BEZEL, rf.o, [0.094, 0.030, 0.006], 0.004, rf.rot);
  var g := rf.sub(0, 0, 0.006);
  m.lathe(GREEN_LENS, g.at(0, 0.010), g.n, [V2(0.0045, 0.0), V2(0.0045, 0.002), V2(0.0, 0.003)], 12, true);
  m.lathe(mt(mat.LAMP, 1.0, 0.85, 0.1).x(lamp.GEAR_UP), g.at(0, -0.006), g.n, [V2(0.0045, 0.0), V2(0.0045, 0.002), V2(0.0, 0.003)], 12, true);
  word(m, g, 0.024, 0.010, 0.0026, 'LOCK');
  word(m, g, 0.024, -0.006, 0.0026, 'SHOOT');
  knob(m, g, -0.05, 0, 0.004, 7, false);
  // The combiner's brackets: angled plates, open in the middle, leaning toward the pilot.
  for var s in [-1.0, 1.0] do
  begin
    var x := s * 0.098;
    var o0: TVec := [x, 0.862, -5.30];
    var outline: TVecArray := [V2(0.0, 0.0), V2(-0.05, 0.0), V2(-0.004, 0.115), V2(0.018, 0.200), V2(0.036, 0.200), V2(0.040, 0.188), V2(0.018, 0.10)];
    var hole: TVecArray := [V2(-0.012, 0.022), V2(-0.030, 0.022), V2(0.004, 0.110), V2(0.020, 0.170), V2(0.024, 0.165), V2(0.008, 0.10)];
    // (u aft along +z, v up; the plate's face looks inboard, 1 cm thick.)
    var o: TVec; var ax: TVec;
    if s > 0 then begin o := madd(o0, XV, -0.005); ax := ZV; end
    else begin o := madd(o0, XV, 0.005); ax := NEG_Z; end;
    var fo: TVecArray := []; for var p in outline do fo.Add(V2(p[0] * s, p[1]));
    var fh: TVecArray := []; for var p in hole do fh.Add(V2(p[0] * s, p[1]));
    var holes: TVecArrays := [wind(fh, true)];
    m.slab(COMBINER_FRAME, wind(fo, false), holes, o, ax, YV, 0.010);
  end;
  // A bar across the foot of the combiner, the camera on its left.
  m.rbox(COMBINER_FRAME, [0.0, 0.866, -5.285], [0.100, 0.007, 0.012], 0.004, Q_ID);
  m.lathe(BLK, [-0.045, 0.882, -5.27], ZV, [V2(0.0, -0.03), V2(0.012, -0.03), V2(0.012, 0.012), V2(0.009, 0.016), V2(0.0, 0.016)], 14, false);
  m.disc(mt(mat.GLASS, 0.05, 0.05, 0.06), [-0.045, 0.882, -5.2535], ZV, YV, 0.007, 12);
  m.rbox(BLK, [-0.045, 0.873, -5.285], [0.012, 0.008, 0.02], 0.003, Q_ID);
end;

function combinerBase: TVec; begin result := [0.0, 0.872, -5.262]; end;
function combinerUp: TVec; begin result := normalize([0, 1, 0.30]); end;
function combinerOutline: TVecArray;
begin
  result := [V2(-0.090, 0.0), V2(0.090, 0.0), V2(0.092, 0.13), V2(0.062, 0.180), V2(-0.062, 0.180), V2(-0.092, 0.13)];
end;

// The combiner glass, leaning aft at the top (drawn in the glass pass;
// the shader draws the symbology on it).
procedure combiner(m: TMesh);
begin
  var base := combinerBase; var up := combinerUp;
  var ring: TVecArray := [];
  for var q in combinerOutline do ring.Add(madd(base, XV, q[0], up, q[1]));
  var n := cross(XV, up);
  var acc: TVec := [0, 0, 0];
  for var p in ring do acc := add(acc, p);
  var c := scale(acc, 1 / ring.Length);
  m.fan(COMBINER_GLASS, c, ring, n);
end;

type
  TGearPanel = record
    f: TFace;
    hw: Float;
  end;

// The left vertical console is aft of the lower instrument panel. The
// equipment face, flap switch and landing gear lever share this frame.
function gearPanel: TGearPanel;
begin
  var f := lowerFace;
  var inner := add(f.at(-0.372, 0.04), [0.0, 0.070, 0.215]);
  var outer: TVec := [-wallX(inner[2] + 0.07, inner[1]), inner[1], inner[2] + 0.07];
  result.f := TFace.Make(scale(add(inner, outer), 0.5), sw.math.sub(inner, outer), f.ay);
  result.hw := distance(inner, outer) * 0.5 + 0.004;
end;

procedure lowerPanel(m: TMesh; b: TBuilder);
begin
  var none: TVecArrays := [];
  var f := lowerFace;
  // A grey sheet-metal panel, cut away below beside the console fronts.
  var outline: TVecArray := [
    V2(0.372, -0.02), V2(0.24, -0.02), V2(0.225, -0.035), V2(0.225, -0.142), V2(-0.225, -0.142), V2(-0.225, -0.035),
    V2(-0.24, -0.02), V2(-0.372, -0.02), V2(-0.372, 0.118), V2(0.372, 0.118)];
  m.slab(GREY, wind(outline, false), none, f.atH(0, 0, 0), f.ax, f.ay, 0.02);
  // The shelf from the upper panel's foot back to this one's top.
  var up := upperFace;
  var a := up.atH(0, -0.122, -0.03);
  var bb := f.at(0, 0.118);
  quadTo(m, GREY_DK, [v3(-0.34, a[1], a[2]), v3(0.34, a[1], a[2]), v3(0.34, bb[1], bb[2]), v3(-0.34, bb[1], bb[2])], EYE);
  ddi(m, towardEye(f, 0, -0.005, 0.3), screens.AMPCD, 0.098, 13);
  var g := f.sub(0, 0, 0);
  // The IFEI: engine readouts on the left screen, fuel and time on the right, its buttons below.
  var ifei := towardEye(g, -0.262, 0.040, 0.35);
  m.rbox(BLK, ifei.atH(0, 0, 0.010), [0.088, 0.072, 0.010], 0.004, ifei.rot);
  var h := ifei.sub(0, 0, 0.020);
  var us: TFloatArray := [-0.040, 0.042];
  var ids: TIntArray := [screens.IFEI_L, screens.IFEI_R];
  for var k := 0 to 1 do
  begin
    var u := us[k];
    m.rbox(BLK, h.atH(u, 0.012, 0.0004), [0.039, 0.046, 0.0012], 0.0015, h.rot);
    screenQuad(m, mt(mat.DISPLAY, 0, 0, 0).x(ids[k]), h.atH(u, 0.012, 0.0018), h.ax, h.ay, 0.036, 0.043);
  end;
  var bt: TStrArray := ['MODE', 'QTY', 'UP', 'DOWN', 'ZONE', 'ET'];
  for var i := 0 to bt.Length - 1 do
    pbutton(m, h, -0.065 + i * 0.026, -0.052, 0.0085, 0.0058, style.KEY, sid(bt[i]));
  // Under the IFEI: the clock and the brake pressure gauge.
  instrument(m, g, -0.300, -0.072, 0.019, 14, 3);
  instrument(m, g, -0.255, -0.072, 0.019, 21, 4);
  // The standby instruments, the RWR scope above them on the right.
  instrument(m, g, 0.168, 0.060, 0.034, 1, 5);
  m.rbox(BLK, g.atH(0.288, 0.060, 0.010), [0.050, 0.048, 0.010], 0.004, g.rot);
  var rw := g.sub(0.288, 0.064, 0.020);
  m.disc(mt(mat.DISPLAY, 0, 0, 0).x(screens.RWR), rw.o, rw.n, rw.ay, 0.036, 40);
  m.lathe(BLK, rw.o, rw.n, [V2(0.036, 0.0), V2(0.036, 0.003), V2(0.040, 0.004), V2(0.042, 0.003)], 36, false);
  word(m, rw, 0.034, -0.044, 0.0028, 'INT');
  knob(m, rw, 0.041, -0.036, 0.004, 9, false);
  instrument(m, g, 0.138, -0.044, 0.026, 0, 6);
  instrument(m, g, 0.212, -0.048, 0.030, 2, 7);
  instrument(m, g, 0.298, -0.048, 0.030, 5, 8);
  word(m, g, 0.168, 0.105, 0.0028, 'CRS');
  knob(m, g, 0.122, 0.096, 0.005, 2, false);
  // The ECM panel under the AMPCD, and the striped jettison guard beside it.
  plate(m, g, -0.105, -0.140, 0.105, -0.108, 31);
  var gg := g.sub(0, 0, 0.0043);
  for var i := 0 to 5 do pbutton(m, gg, -0.07 + i * 0.028, -0.124, 0.0085, 0.0065, style.BUTTON, 0);
  word(m, gg, -0.09, -0.112, 0.0026, 'ECM');
  m.rbox(stripes(0.006, false), g.atH(0.15, -0.125, 0.004), [0.026, 0.014, 0.004], 0.002, g.rot);
  // Left of the IFEI, on a wing turned toward the seat: the landing gear
  // and flap panel (position lights; the gear handle is a piece of its own).
  var gpn := gearPanel;
  var wing := gpn.f; var hw := gpn.hw;
  m.slab(GREY, rrect(hw, 0.078, 0.006), none, wing.o, wing.ax, wing.ay, 0.02);
  var w := wing.sub(0, 0, 0);
  m.rbox(BLK, w.atH(0, 0, 0.003), [hw - 0.006, 0.074, 0.003], 0.003, w.rot);
  w := w.sub(0, 0, 0.006);
  word(m, w, 0, 0.066, 0.0028, 'LDG GEAR');
  var l1: TStrArray := ['NOSE', 'LEFT', 'RIGHT'];
  for var i := 0 to 2 do light(m, w, 0.022, 0.040 - i * 0.018, 0.012, 0.0065, sid(l1[i]), GREEN_LENS);
  var l2: TStrArray := ['HALF', 'FULL'];
  for var i := 0 to 1 do light(m, w, 0.022, -0.020 - i * 0.018, 0.012, 0.0065, sid(l2[i]), GREEN_LENS);
  var flap := TMesh.Create;
  toggle(flap, w, -0.022, -0.050, true);
  var piece := b.add('flap switch', G_ENGINE, flap, sw.airframe.Anim.hinge(TDrive.Make(Input.FlapLever, 0.74)), w.at(-0.022, -0.050), w.ax, -1);
  b.pieces[piece].hotspot := hot(madd(scale(w.n, 0.0145), w.ay, 0.0055), 0.012, JNull, JNull, Arr(['flaps_up', 'flaps_down']));
  word(m, w, -0.022, -0.034, 0.0026, 'FLAPS');
  word(m, w, 0.005, -0.068, 0.0024, 'AUTO');
  // The gear handle's slot.
  m.rbox(BLK, w.atH(-0.022, 0.030, 0), [0.005, 0.034, 0.002], 0.002, w.rot);
end;

// A standby instrument in its black case (mat.GAUGE extra `id`).
procedure instrument(m: TMesh; f: TFace; u, v, r: Float; id: Integer; seed: Float);
begin
  var rot := f.rot;
  m.rbox(BLK, f.atH(u, v, 0.006), [r + 0.008, r + 0.008, 0.006], 0.004, rot);
  // (The face sits just proud of its case, whose top is 0.012 up.)
  var c := f.atH(u, v, 0.0125);
  m.disc(mt(mat.GAUGE, 0.02, 0.02, 0.02).x(id), c, f.n, f.ay, r, 36);
  m.lathe(BLK, c, f.n, [V2(r, 0.0), V2(r, 0.005), V2(r + 0.003, 0.0065), V2(r + 0.006, 0.006)], 36, false);
  var qs := QUADS;
  for var k := 0 to 3 do
    m.screw(SCREW_BLACK, f.atH(u + qs[k][0] * (r + 0.0045), v + qs[k][1] * (r + 0.0045), 0.012), f.n, 0.0018, seed + k);
end;

// ---------------------------------------------------------------- side consoles

type
  TConPanel = record
    z0, z1: Float;
    title: String;
  end;

function cp(z0, z1: Float; const title: String): TConPanel;
begin
  result.z0 := z0; result.z1 := z1; result.title := title;
end;

procedure consoles(m: TMesh; b: TBuilder);
begin
  for var s in [-1.0, 1.0] do
  begin
    // Inner side down to the floor, the front facing the pedals.
    quadTo(m, GREY, [v3(s * CON_X, PIT_FLOOR - 0.01, CON_Z1), v3(s * CON_X, PIT_FLOOR - 0.01, CON_Z0), v3(s * CON_X, CON_Y, CON_Z0), v3(s * CON_X, CON_Y, CON_Z1)], [0.0, 0.3, -4.6]);
    var xo := function (z: Float): Float begin result := s * (wallX(z, CON_Y) + 0.004); end;
    quadTo(m, GREY, [v3(s * CON_X, PIT_FLOOR - 0.01, CON_Z0), v3(xo(CON_Z0), PIT_FLOOR - 0.01, CON_Z0), v3(xo(CON_Z0), CON_Y, CON_Z0), v3(s * CON_X, CON_Y, CON_Z0)], [0.0, 0.3, -6.0]);
    quadTo(m, GREY, [v3(s * CON_X, PIT_FLOOR - 0.01, CON_Z1), v3(xo(CON_Z1), PIT_FLOOR - 0.01, CON_Z1), v3(xo(CON_Z1), CON_Y, CON_Z1), v3(s * CON_X, CON_Y, CON_Z1)], [0.0, 0.3, -3.0]);
    // The top: a grey tray the panels sit in, its rounded inner edge.
    m.patch(GREY, 2, 16, s > 0, function (u, v: Float): TSP
      begin
        var z := CON_Z0 + (CON_Z1 - CON_Z0) * v;
        var x := s * CON_X + (xo(z) - s * CON_X) * u;
        result := SP([x, CON_Y, z], x, z, 0);
      end);
    m.tube(GREY, [v3(s * CON_X, CON_Y - 0.004, CON_Z0), v3(s * CON_X, CON_Y - 0.004, CON_Z1)], lambda (t: Float): Float => 0.006, 10, true);
  end;
  // Panels, front to back. The face's u runs inboard to outboard, v aft to forward.
  var left: array of TConPanel := [cp(-5.38, -5.25, 'ELEC'), cp(-5.25, -5.06, 'FUEL'), cp(-5.06, -4.92, 'EXT LT'), cp(-4.92, -4.48, ''), cp(-4.48, -4.30, 'APU'), cp(-4.30, -4.12, 'FCS'), cp(-4.12, -3.95, 'COMM'), cp(-3.95, -3.81, '')];
  var right: array of TConPanel := [cp(-5.38, -5.20, 'ELEC'), cp(-5.20, -4.98, 'ECS'), cp(-4.98, -4.76, 'INTR LT'), cp(-4.76, -4.50, 'SNSR'), cp(-4.50, -4.28, 'KY-58'), cp(-4.28, -4.06, 'DEFOG'), cp(-4.06, -3.81, '')];
  var seed := 50;
  for var side := 0 to 1 do
  begin
    var s: Float := -1;
    var list := left;
    if side = 1 then begin s := 1; list := right; end;
    for var pn in list do
    begin
      var z0 := pn.z0; var z1 := pn.z1; var title := pn.title;
      seed := seed + 7;
      var xo := wallX((z0 + z1) * 0.5, CON_Y) - 0.004;
      // Looking down from the seat: u is x, v forward.
      var f := TFace.Make([0.0, CON_Y, 0.0], XV, NEG_Z);
      var ua, ub: Float;
      if s < 0 then begin ua := -xo; ub := -CON_X - 0.003; end
      else begin ua := CON_X + 0.003; ub := xo; end;
      var va := -z1; var vb := -z0;
      if (title = '') and (s < 0) and (z0 < -4.6) then
      begin
        // The throttle quadrant's panels either side of it.
        plate(m, f, ua, va, ua + 0.09, vb, seed);
        populate(m, f, ua + 0.004, va + 0.004, ua + 0.086, vb - 0.004, seed, 'EXT LT');
        plate(m, f, ub - 0.03, va, ub, vb, seed + 1);
        quadrant(m, f, ua + 0.09, ub - 0.03, va, vb);
        continue;
      end;
      plate(m, f, ua, va, ub, vb, seed);
      if title = '' then
      begin
        // Map case and a placard.
        rect(m, legendMat(style.PLACARD, 0, [0.7, 0.7, 0.66]), f.atH((ua + ub) * 0.5, (va + vb) * 0.5, 0.0047), f.ax, f.ay, (ub - ua) * 0.32, (vb - va) * 0.3);
        continue;
      end;
      populate(m, f, ua + 0.004, va + 0.004, ub - 0.004, vb - 0.004, seed, title);
    end;
  end;
  // The canopy jettison handle on the right wall, the canopy switch below the rail.
  var z := -4.62;
  var x := wallX(z, 0.52) - 0.012;
  var base: TVec := [x, 0.52, z];
  m.rbox(BLK, madd(base, XV, 0.006), [0.008, 0.035, 0.05], 0.004, Q_ID);
  var hd := catmull([add(base, [-0.004, -0.015, -0.035]), add(base, [-0.030, -0.012, -0.030]), add(base, [-0.034, -0.008, 0.0]), add(base, [-0.030, -0.012, 0.030]), add(base, [-0.004, -0.015, 0.035])], 6);
  m.tube(stripes(0.012, true), hd, lambda (t: Float): Float => 0.0065, 10, true);
  var wf := TFace.Make([x - 0.001, 0.56, -4.50], ZV, YV);
  word(m, wf, 0, 0, 0.004, 'CANOPY');
  m.rbox(BLK, wf.atH(0, -0.025, 0.004), [0.02, 0.015, 0.004], 0.003, wf.rot);
  var canopyM := TMesh.Create;
  toggle(canopyM, wf.sub(0, -0.025, 0.008), 0, 0, true);
  var pivot := wf.atH(0, -0.025, 0.008);
  var piece := b.add('canopy switch', G_ENGINE, canopyM, sw.airframe.Anim.hinge(TDrive.Make(Input.Canopy, 0.74)), pivot, wf.ax, -1);
  b.pieces[piece].hotspot := hot(madd(scale(wf.n, 0.0145), wf.ay, 0.0055), 0.012, 'canopy', JNull, JNull);
  // the battery switch on the right console's electrical panel (forward is on),
  // and the engine crank switch on the left console's apu panel (forward cranks)
  var deck := TFace.Make([0.0, CON_Y, 0.0], XV, NEG_Z);
  for var k := 0 to 1 do
  begin
    var u: Float := 0.268; var v: Float := 5.29; var name := 'battery switch';
    var drv := TDrive.Make(Input.Master, -0.74).offset(0.74);
    var hClick: Variant := 'master'; var hHold: Variant := JNull;
    if k = 1 then
    begin
      u := -0.268; v := 4.39; name := 'engine crank switch';
      drv := TDrive.Make(Input.Ignition, -0.49).offset(0.74);
      hClick := JNull; hHold := 'starter';
    end;
    var sf := deck.sub(u, v, 0.0052);
    var swm := TMesh.Create;
    m.rbox(BLK, sf.atH(0, 0, -0.001), [0.012, 0.012, 0.002], 0.002, sf.rot);
    toggle(swm, sf, 0, 0, true);
    var pv := sf.atH(0, 0, 0);
    var pc := b.add(name, G_ENGINE, swm, sw.airframe.Anim.hinge(drv), pv, sf.ax, -1);
    b.pieces[pc].hotspot := hot(madd(scale(sf.n, 0.0145), sf.ay, 0.0055), 0.012, hClick, hHold, JNull);
  end;
  // On the left wall forward: the yellow and black striped handle by the hood.
  var lz := -5.13;
  var lx := -(wallX(lz, 0.6) - 0.012);
  var pts: TVecArray := [];
  for var i := 0 to 10 do pts.Add([lx, 0.50 + (0.13 * i) / 10, lz + (0.01 * i) / 10]);
  m.tube(stripes(0.012, true), pts, lambda (t: Float): Float => 0.0055, 10, true);
  m.rbox(BLK, [lx - 0.004, 0.495, lz], [0.009, 0.009, 0.012], 0.003, Q_ID);
  m.rbox(BLK, [lx - 0.004, 0.635, lz + 0.01], [0.009, 0.009, 0.012], 0.003, Q_ID);
end;

// The throttles' slots (x, body frame) and their pivot under the console.
function THR_X: TFloatArray; begin result := [-0.352, -0.318]; end;
function THR_PIVOT: TVec; begin result := [0.0, CON_Y - 0.17, -4.70]; end;

// The throttle quadrant's housing: slots, detent markings, the friction lever.
procedure quadrant(m: TMesh; f: TFace; u0, u1, v0, v1: Float);
begin
  var cu := (u0 + u1) * 0.5; var cv := (v0 + v1) * 0.5;
  m.rbox(BLK, f.atH(cu, cv, 0.012), [(u1 - u0) * 0.5, (v1 - v0) * 0.5, 0.012], 0.008, f.rot);
  var g := f.sub(0, 0, 0.024);
  for var x in THR_X do
  begin
    var u := x;
    if not (f.ax[0] > 0) then u := -x;
    m.rbox(mt(mat.BLACK, 0.004, 0.004, 0.004), g.atH(u, cv + 0.02, 0.0003), [0.004, 0.12, 0.0004], 0.0003, g.rot);
  end;
  var dets: TStrArray := ['OFF', 'IDLE', 'MIL', 'MAX'];
  for var i := 0 to 3 do word(m, g, u1 - 0.012, cv - 0.10 + i * 0.07, 0.0034, dets[i]);
  m.rbox(BLK, g.atH(u0 + 0.012, cv - 0.11, 0.01), [0.004, 0.02, 0.01], 0.003, g.rot);
end;

// ---------------------------------------------------------------- the seat

// Points on the seat: `a` forward of the reference point along the pan, `b`
// up the back, x across.
function pan(x, a, h: Float): TVec; begin result := add(SRP, [x, a * 0.10 + h, -a]); end;
function backDir: TVec; begin result := normalize([0, 1, 0.24]); end;
function back(x, b, h: Float): TVec;
begin
  var up := backDir;
  var fwd: TVec := [0, up[2], -up[1]];
  result := madd(SRP, XV, x, up, b, fwd, h);
end;

procedure seat(m: TMesh);
begin
  var up := backDir;
  var tilt := qArc(YV, up);
  var panRot := qRotX(0.10);
  // The bucket: side plates either side of the pan and up the back, the survival kit under the cushion.
  for var s in [-1.0, 1.0] do
  begin
    m.rbox(SEAT_GREY, pan(s * 0.232, 0.22, -0.06), [0.008, 0.11, 0.25], 0.004, panRot);
    m.rbox(SEAT_GREY, back(s * 0.222, 0.30, -0.045), [0.008, 0.33, 0.05], 0.004, tilt);
    // The seat rails behind it.
    m.rbox(GREY_DK, back(s * 0.13, 0.48, -0.17), [0.018, 0.55, 0.022], 0.005, tilt);
  end;
  m.rbox(OLIVE_DK, pan(0, 0.22, -0.10), [0.21, 0.06, 0.23], 0.02, panRot);
  // Cushions: the pan, the back in two parts, the headrest pad.
  m.rbox(OLIVE, pan(0, 0.23, -0.028), [0.212, 0.030, 0.225], 0.022, panRot);
  m.rbox(OLIVE, back(0, 0.17, 0.028), [0.19, 0.14, 0.028], 0.022, tilt);
  m.rbox(OLIVE, back(0, 0.47, 0.024), [0.18, 0.15, 0.026], 0.022, tilt);
  m.rbox(OLIVE_DK, back(0, 0.74, 0.030), [0.115, 0.09, 0.032], 0.025, tilt);
  // The back plate behind the cushions, and the headbox with the canopy breakers on top.
  m.rbox(SEAT_GREY, back(0, 0.32, -0.02), [0.215, 0.33, 0.012], 0.006, tilt);
  m.rbox(SEAT_GREY, back(0, 0.76, -0.085), [0.165, 0.15, 0.095], 0.04, tilt);
  for var s in [-1.0, 1.0] do
    m.lathe(STEEL, back(s * 0.10, 0.90, -0.06), up, [V2(0.010, 0.0), V2(0.010, 0.012), V2(0.006, 0.03), V2(0.0, 0.045)], 10, false);
  // Warning triangles on the headbox's sides.
  for var s in [-1.0, 1.0] do
  begin
    var c := back(s * 0.166, 0.78, -0.085);
    var f := TFace.Make(c, scale(ZV, -s), up);
    rect(m, legendMat(style.RED_PLACARD, sid('EJECTION SEAT'), SEAT_GREY.col), madd(c, XV, s * 0.0005), f.ax, f.ay, 0.045, 0.012);
  end;
  // Harness: the shoulder straps lying down the back cushion onto the pan,
  // the lap belts from the bucket sides, all ending in their fittings.
  var srpY := SRP[1];
  for var s in [-1.0, 1.0] do
  begin
    var sh := catmull([back(s * 0.07, 0.66, 0.05), back(s * 0.075, 0.50, 0.054), back(s * 0.09, 0.26, 0.060), back(s * 0.11, 0.08, 0.06), pan(s * 0.14, 0.05, 0.004), pan(s * 0.15, 0.14, 0.003)], 5);
    strap(m, WEB, sh, 0.044, function (const p: TVec): TVec
      begin
        if p[1] > srpY + 0.04 then result := [0, up[2], -up[1]] else result := YV;
      end);
    var endp := pan(s * 0.15, 0.15, 0.006);
    m.rbox(ALU, endp, [0.022, 0.005, 0.03], 0.003, panRot);
    m.rbox(STEEL, add(endp, [0.0, 0.004, -0.032]), [0.02, 0.004, 0.006], 0.002, panRot);
    // "UPPER" tags on the right strap.
    if s > 0 then
    begin
      var p := back(0.083, 0.42, 0.058);
      rect(m, legendMat(style.PLACARD, sid('UPPER'), [0.70, 0.66, 0.40]), p, neg(XV), up, 0.02, 0.035);
    end;
    var lap := catmull([pan(s * 0.235, 0.06, 0.03), pan(s * 0.22, 0.10, 0.004), pan(s * 0.17, 0.24, 0.002), pan(s * 0.10, 0.30, 0.002)], 5);
    strap(m, WEB, lap, 0.05, function (const p: TVec): TVec begin result := YV; end);
    m.rbox(ALU, pan(s * 0.09, 0.31, 0.006), [0.025, 0.005, 0.02], 0.003, panRot);
    // Leg restraint lines: red straps from the floor to the seat's front.
    var legPts := catmull([v3(s * 0.20, PIT_FLOOR + 0.005, -4.92), v3(s * 0.21, PIT_FLOOR + 0.04, -4.88), pan(s * 0.205, 0.46, -0.05), pan(s * 0.20, 0.40, 0.004)], 5);
    strap(m, WEB_RED, legPts, 0.022, function (const p: TVec): TVec
      begin
        if p[2] < -4.86 then result := normalize([0, 0.3, 1]) else result := YV;
      end);
    m.lathe(mt(mat.PLASTIC, 0.05, 0.25, 0.08), pan(s * 0.19, 0.40, 0.008), YV, [V2(0.016, 0.0), V2(0.016, 0.004), V2(0.010, 0.004), V2(0.010, 0.0)], 16, false);
  end;
  // The firing handle at the front of the pan: a striped loop.
  var c := pan(0, 0.47, -0.02);
  var loop: TVecArray := [];
  for var i := 0 to 20 do
  begin
    var a := (PI * i) / 20;
    loop.Add(add(c, [-0.045 * Cos(a), 0.055 * Sin(a), -0.012 * Sin(a)]));
  end;
  m.tube(stripes(0.014, true), loop, lambda (t: Float): Float => 0.0075, 10, true);
  m.rbox(SEAT_GREY, add(c, [0.0, -0.004, 0.0]), [0.06, 0.012, 0.018], 0.004, Q_ID);
  // The safe/arm handle on the right of the headbox, the manual override on the left of the bucket.
  m.rbox(stripes(0.006, false), back(0.18, 0.62, -0.03), [0.012, 0.035, 0.010], 0.004, tilt);
  m.rbox(stripes(0.006, false), pan(-0.245, 0.12, 0.02), [0.008, 0.014, 0.05], 0.004, panRot);
  // The oxygen and comm hose from the seat's left, drooping over the console.
  var hoseP := catmull([pan(-0.22, 0.05, 0.05), pan(-0.24, 0.12, 0.10), v3(-0.26, CON_Y + 0.025, -4.38), v3(-0.30, CON_Y + 0.018, -4.25), v3(-0.36, CON_Y + 0.03, -4.10)], 8);
  m.tube(HOSE_M, hoseP, lambda (t: Float): Float => 0.011, 12, true);
end;

// A strap lying on a surface: a thin ribbon along `pts`, `w` wide, lying
// on the surface whose normal `up(p)` gives.
procedure strap(m: TMesh; mm: TMat; const pts: TVecArray; w: Float; up: TUpFn);
begin
  var n := pts.Length;
  var along: Float := 0;
  var top: TSPRows := [];
  var bot: TSPRows := [];
  for var i := 0 to n - 1 do
  begin
    if i > 0 then along := along + distance(pts[i], pts[i - 1]);
    var t := normalize(sw.math.sub(pts[Min(i + 1, n - 1)], pts[Max(i - 1, 0)]));
    var nn0 := up(pts[i]);
    var side := normalize(cross(t, nn0));
    var nn := normalize(cross(side, t));
    var rt: TSPRow := [];
    var rb: TSPRow := [];
    for var j := 0 to 2 do
    begin
      var a := (j - 1) * 0.5 * w;
      // A slight crown across the webbing.
      var crown := 0.0012 * (1 - Pow(2 * a / w, 2));
      rt.Add(SP(madd(pts[i], side, a, nn, 0.0025 + crown), a, along, 0));
      rb.Add(SP(madd(pts[i], side, a, nn, 0.0005 + crown), a, along, 0));
    end;
    top.Add(rt);
    bot.Add(rb);
  end;
  m.grid(mm, top, false, true);
  m.grid(mm, bot, false, false);
end;

// ---------------------------------------------------------------- what moves

procedure stick(m: TMesh); forward;
procedure throttle(m: TMesh; x: Float; left: Boolean); forward;

procedure controls(b: TBuilder; pedalAdjustment: Float);
begin
  // The stick: a gimbal ring at its foot turns fore and aft, the stick in it from side to side.
  var boot := TMesh.Create;
  var prof: TVecArray := [];
  for var i := 0 to 12 do
  begin
    var t := i / 12;
    prof.Add(V2(0.055 - 0.035 * t + 0.006 * RT(i mod 2), t * 0.12));
  end;
  boot.lathe(mt(mat.RUBBER, 0.03, 0.03, 0.032), STICK_AT, YV, prof, 20, true);
  boot.lathe(GREY_DK, madd(STICK_AT, YV, -0.015), YV, [V2(0.075, 0.0), V2(0.075, 0.012), V2(0.062, 0.018), V2(0.0, 0.018)], 24, false);
  var g := b.add('stick gimbal', G_ENGINE, boot, sw.airframe.Anim.hinge(TDrive.Make(Input.Pitch, 0.20)), STICK_AT, XV, -1);
  var st := TMesh.Create;
  stick(st);
  b.add('stick', G_ENGINE, st, sw.airframe.Anim.hinge(TDrive.Make(Input.Roll, -0.22)), STICK_AT, ZV, g);

  // The throttles: an arm up through each slot to its grip.
  var tx := THR_X;
  for var k := 0 to tx.Length - 1 do
  begin
    var x := tx[k];
    var t := TMesh.Create;
    throttle(t, x, k = 0);
    var piv: TVec := [x, THR_PIVOT[1], THR_PIVOT[2]];
    var piece := b.add('throttle', G_ENGINE, t, sw.airframe.Anim.hinge(TDrive.Make(Input.Throttle, -0.55).offset(0.30)), piv, XV, -1);
    b.pieces[piece].hotspot := hot([0.0, 0.293, -0.010], 0.025, JNull, JNull, Arr(['throttle_up', 'throttle_down']));
  end;

  // The landing gear handle: a wheel-shaped knob (red light inside) on an arm moving up and down its slot.
  var wing := gearPanel.f;
  var w := wing.sub(-0.022, 0.030, 0.006);
  var gh := TMesh.Create;
  var armTop := w.atH(0, 0, 0.05);
  gh.tube(STEEL, [w.atH(0, 0, -0.01), armTop], lambda (t: Float): Float => 0.0045, 10, false);
  var wheelC := madd(armTop, w.n, 0.004);
  gh.lathe(mt(mat.PLASTIC, 0.75, 0.74, 0.70), madd(wheelC, w.ax, -0.012), w.ax, [V2(0.0, 0.0), V2(0.016, 0.0), V2(0.019, 0.003), V2(0.019, 0.021), V2(0.016, 0.024), V2(0.0, 0.024)], 22, false);
  gh.lathe(RED_LENS, madd(wheelC, w.ax, -0.013), w.ax, [V2(0.0, 0.0), V2(0.009, 0.0), V2(0.009, 0.026), V2(0.0, 0.026)], 14, false);
  var gp := b.add('gear handle', G_ENGINE, gh, sw.airframe.Anim.slide(TDrive.Make(Input.GearHandle, -0.028), w.ay), w.o, XV, -1);
  b.pieces[gp].hotspot := hot(sw.math.sub(wheelC, w.o), 0.021, 'gear', JNull, JNull);
  // the emergency and parking brake handle beside it, lower and inboard: a T handle pulled out to set
  var pk := wing.sub(0.024, -0.024, 0.006);
  var ph := TMesh.Create;
  ph.tube(STEEL, [pk.atH(0, 0, -0.004), pk.atH(0, 0, 0.022)], lambda (t: Float): Float => 0.004, 10, false);
  ph.tube(mt(mat.PLASTIC, 0.08, 0.08, 0.085), [pk.atH(-0.022, 0, 0.026), pk.atH(0.022, 0, 0.026)], lambda (t: Float): Float => 0.0055, 10, true);
  var pbp := b.add('parking brake handle', G_ENGINE, ph, sw.airframe.Anim.slide(TDrive.Make(Input.ParkingBrake, 0.03), pk.n), pk.o, XV, -1);
  b.pieces[pbp].hotspot := hot(scale(pk.n, 0.026), 0.016, 'parking_brake', JNull, JNull);

  // Rudder pedals, hinged at the top of their arms under the panel.
  for var s in [-1.0, 1.0] do
  begin
    var p := TMesh.Create;
    var pv: TVec := [s * 0.125, 0.40, -5.66 + pedalAdjustment];
    var pc: TVec := [s * 0.125, 0.235, -5.60 + pedalAdjustment];
    p.tube(GREY_DK, [pv, pc], lambda (t: Float): Float => 0.011, 10, true);
    var tilt := qRotX(-0.42);
    p.rbox(GREY_DK, add(pc, [0.0, 0.0, 0.012]), [0.048, 0.075, 0.009], 0.006, tilt);
    p.rbox(mt(mat.RUBBER, 0.03, 0.03, 0.032).pat(pat.KNURL), add(pc, [0.0, 0.003, 0.021]), [0.042, 0.066, 0.002], 0.0015, tilt);
    // The heel guard.
    p.rbox(GREY_DK, add(pc, [0.0, -0.075, 0.035]), [0.05, 0.012, 0.006], 0.004, qRotX(0.6));
    var piece := b.add('rudder pedal', G_ENGINE, p, sw.airframe.Anim.hinge2(TDrive.Make(Input.Yaw, s * 0.16), TDrive.Make(Input.Brake(Round(s)), 0.14)), pv, XV, -1);
    // The lower half of the rubber face is visible below the instrument panel lip.
    var pad := add(add(pc, [0.0, 0.003, 0.021]), qRotate(tilt, [0.0, -0.035, 0.002]));
    var hold := 'brake_right';
    if s < 0 then hold := 'brake_left';
    b.pieces[piece].hotspot := hot(sw.math.sub(pad, pv), 0.038, JNull, hold, JNull);
  end;
  // The pedals' box and the cross-tube they hang from.
  var pb := TMesh.Create;
  pb.tube(GREY_DK, [v3(-0.20, 0.40, -5.66 + pedalAdjustment), v3(0.20, 0.40, -5.66 + pedalAdjustment)], lambda (t: Float): Float => 0.014, 12, true);
  pb.rbox(GREY_DK, [0.0, 0.42, -5.75 + pedalAdjustment], [0.22, 0.04, 0.10], 0.01, Q_ID);
  b.fixed('pedal box', G_ENGINE, pb);
end;

// The stick from its foot: a straight shaft, then the grip curving forward
// into its head with the trigger, the weapon release and trim buttons, the
// sensor control switch and the autopilot paddle.
procedure stick(m: TMesh);
begin
  var base := madd(STICK_AT, YV, 0.08);
  var s0 := add(base, [0.0, 0.15, 0.010]);
  m.tube(mt(mat.BLACK, 0.025, 0.025, 0.027), [madd(STICK_AT, YV, 0.02), base, s0], lambda (t: Float): Float => 0.0135, 14, false);
  // The grip: a loft of ovals along a curve, wider fore and aft than across.
  var spine := catmull([s0, add(s0, [0.0, 0.04, -0.004]), add(s0, [0.0, 0.10, -0.016]), add(s0, [0.0, 0.145, -0.042]), add(s0, [0.0, 0.158, -0.070])], 6);
  var n := spine.Length;
  var grip := mt(mat.PLASTIC, 0.022, 0.022, 0.024).pat(pat.KNURL);
  var rows: TSPRows := [];
  for var i := 0 to n - 1 do
  begin
    var t := i / (n - 1);
    var tan := normalize(sw.math.sub(spine[Min(i + 1, n - 1)], spine[Max(i - 1, 0)]));
    var side := XV;
    var fwd := normalize(cross(side, tan));
    // half width across, half depth fore and aft; swelling under the palm, the head domed
    var a := 0.0145 + 0.006 * Sin(t * PI) + 0.004 * smoothstep(0.75, 0.9, t);
    var d := 0.016 + 0.010 * Sin(t * PI * 0.9) + 0.006 * smoothstep(0.7, 0.9, t);
    var cap := 1.0;
    if i = n - 1 then cap := 0.3;
    var row: TSPRow := [];
    for var k := 0 to 16 do
    begin
      var ang := (k / 16) * TAU;
      row.Add(SP(madd(spine[i], side, Cos(ang) * a * cap, fwd, Sin(ang) * d * cap), ang * a, t * 0.16, 0));
    end;
    rows.Add(row);
  end;
  m.grid(grip, rows, true, false);
  var top := spine[n - 1];
  m.dome(grip, top, normalize([0, 0.4, -1]), 0.012, 0.008, 14, 0);
  // Head: the weapon release (red) on the left, the trim hat in the middle, the castle switch on the right.
  var head := add(s0, [0.0, 0.150, -0.030]);
  m.dome(mt(mat.PLASTIC, 0.40, 0.025, 0.02), add(head, [-0.012, 0.012, 0.0]), normalize([-0.3, 1, 0.1]), 0.0055, 0.004, 12, 0);
  m.lathe(BLK, add(head, [0.002, 0.016, -0.004]), YV, [V2(0.0045, 0.0), V2(0.0045, 0.003), V2(0.0025, 0.0045), V2(0.0, 0.0048)], 10, false);
  m.rbox(BLK, add(head, [0.016, 0.004, -0.006]), [0.004, 0.006, 0.006], 0.002, Q_ID);
  // The gun trigger in its guard at the front, the paddle switch low on the front.
  var tg := add(s0, [0.0, 0.095, -0.036]);
  m.tube(BLK, catmull([add(tg, [0.0, 0.020, 0.010]), add(tg, [0.0, 0.010, -0.010]), add(tg, [0.0, -0.012, -0.006])], 4), lambda (t: Float): Float => 0.0045, 8, true);
  m.tube(BLK, catmull([add(tg, [0.0, 0.03, 0.012]), add(tg, [0.0, 0.025, -0.030]), add(tg, [0.0, -0.025, -0.022]), add(tg, [0.0, -0.035, 0.008])], 4), lambda (t: Float): Float => 0.0025, 6, true);
  m.rbox(BLK, add(s0, [0.0, 0.045, -0.028]), [0.012, 0.010, 0.004], 0.002, qRotX(0.3));
  // The nose wheel steering button on the right side.
  m.dome(BLK, add(s0, [0.022, 0.08, -0.004]), XV, 0.004, 0.003, 10, 0);
end;

// One throttle grip: the left one wide, with its switches (speedbrake, comm,
// cage), the right one with the designator controller on top.
procedure throttle(m: TMesh; x: Float; left: Boolean);
begin
  var piv: TVec := [x, THR_PIVOT[1], THR_PIVOT[2]];
  var top := madd(piv, YV, 0.235);
  m.rbox(mt(mat.STEEL, 0.25, 0.25, 0.26), madd(piv, YV, 0.17), [0.005, 0.08, 0.012], 0.003, Q_ID);
  var grip := mt(mat.PLASTIC, 0.024, 0.024, 0.026);
  var w := 0.016;
  var dx := 0.004; var ww := 0.0;
  if left then begin dx := -0.006; ww := 0.004; end;
  var c := add(top, [dx, 0.035, -0.008]);
  m.rbox(grip, c, [w + ww, 0.042, 0.034], 0.014, qRotX(-0.15));
  m.rbox(grip, add(c, [0.0, 0.032, -0.022]), [w, 0.016, 0.022], 0.012, qRotX(-0.5));
  var swp := add(c, [0.0, 0.040, -0.040]);
  if left then
  begin
    // Speedbrake (a slide switch), comm (a hat), cage/uncage.
    m.rbox(BLK, add(c, [-0.021, 0.02, -0.02]), [0.003, 0.012, 0.004], 0.0015, Q_ID);
    m.lathe(BLK, swp, normalize([0, 0.5, -1]), [V2(0.004, 0.0), V2(0.004, 0.003), V2(0.0, 0.004)], 10, false);
    m.rbox(mt(mat.PLASTIC, 0.06, 0.06, 0.062), add(c, [-0.022, -0.008, -0.03]), [0.002, 0.005, 0.005], 0.0015, Q_ID);
  end else
  begin
    // The target designator: a pressure-sensitive pad on top.
    m.lathe(mt(mat.RUBBER, 0.05, 0.05, 0.05), add(c, [0.0, 0.050, -0.022]), normalize([0, 1, -0.4]), [V2(0.0065, 0.0), V2(0.0065, 0.003), V2(0.005, 0.005), V2(0.0, 0.0055)], 12, false);
    m.rbox(BLK, add(c, [0.018, 0.015, -0.01]), [0.003, 0.006, 0.006], 0.0015, Q_ID);
  end;
end;

// Looking down or behind from the seat, the view is mostly of the cockpit.
function seesFa18(const eye, d: TVec): Boolean;
begin
  var hl := Max(Hypot2(d[0], d[2]), 1e-4);
  if (d[2] > 0) and (Abs(d[0]) < 0.35 * hl) and (d[1] < 0.2) then exit(true); // the headbox
  // How far out the cockpit's edge is that way, and how far below the eye.
  var fwd := Max(-d[2] / hl, 0);
  var side := Abs(d[0] / hl);
  var reach := 1 / Max(Sqrt(Pow(fwd / 0.66, 2) + Pow(side / 0.50, 2)), 1e-3);
  var drop := eye[1] - Max(0.78 * fwd + 0.63 * (1 - fwd), 0.6);
  result := d[1] / hl < -drop / reach;
end;

end.
