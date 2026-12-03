unit sw.aircraft.a350_deck;

// 1:1 port of NativeJS/src/aircraft/a350_deck.js
// Port of src/aircraft/a350/deck.rs: the A350-941's flight deck, Airbus's
// two-crew forward-facing deck with side-sticks and six identical 15-inch
// landscape display units, laid out from docs/a350-cockpit.md and fitted
// inside the nose's skin (sw.aircraft.a350_model `section`, the glazing
// outlines). Every depth and height is the Rust's estimate; numbers are
// copied verbatim.
//
// Body frame (+X right, +Y up, -Z forward); positions are given as drawing
// stations (`P3(x, d, h)`, JS `p`: m right, m behind the radome's tip, m above
// the ground at rest), as in sw.aircraft.a350_model.
// Names: JS `p` is P3, `screen` is the class scr350, `build` is buildDeck350,
// the JS helpers of fa18_pit (`hp.`) are called qualified, `toggle` is tgl350.
// Float constants are functions (DWS folds constant arithmetic to 15 digits).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.render.instruments, sw.aircraft.b747_deck,
  sw.aircraft.fa18_pit, sw.aircraft.a350_model;

type
  // What the screens show (mat.DISPLAY extra); keep in step with deck350.js.
  scr350 = class
  public
    // The captain's outer DU (OIS), inner DU (PFD left half, ND right half),
    // the ECAM DU, the F/O's inner DU (ND left, PFD right) and outer DU (OIS).
    const OIS_L = 100; const PFD_ND_L = 101; const ECAM = 102; const PFD_ND_R = 103; const OIS_R = 104;
    // The lower centre DU: the captain's MFD on the left half, the F/O's on the right.
    const MFD = 105;
    // The standby flight display left of the MFD.
    const SFD = 106;
    // The FCU's two LCD windows (SPD | HDG, ALT | V/S) and the EFIS CPs' baro windows.
    const FCU_SPD_HDG = 107; const FCU_ALT_VS = 108; const BARO_L = 109; const BARO_R = 110;
    // The radio management panels' displays.
    const RMP_1 = 111; const RMP_2 = 112; const RMP_3 = 113;
    // The green bars in the FCU's pushbuttons that light when engaged: 120 + index of AP1, AP2, A/THR, LOC, APPR, FD, FD2.
    const FCU_LIGHT = 120;
  end;

// Body point at `x` right, drawing station `d` behind the radome's tip, `h` above the ground (JS p).
function P3(x, d, h: Float): TVec;
function INSET: Float;
function FL: Float;
function D_FWD: Float;
function D_AFT: Float;
function SEAT_X: Float;
function mip: TFace;
function DU_HALF: TVec;
function INNER_U: Float;
function WING_U: Float;
function WING_ANG: Float;
function MIP_TOP: Float;
function MIP_BOT: Float;
function wing(sx: Float): TFace;
function lower: TFace;
function GS_D: Float;
function GS_BOT: Float;
function GS_TOP_MID: Float;
function GS_TOP_SIDE: Float;
function HUMP: Float;
function GS_TILT: Float;
function wingBack(x: Float): Float;
function gsTop(x: Float): Float;
function gsD(x, h: Float): Float;
function gsMid: TFace;
function gsSide: TFace;
function gsWing(sx: Float): TFace;
function PED_W: Float;
function PED_TOP: Float;
function PED_ROWS: TVec;
function THR_X: TVec;
function THR_PIVOT: TVec;
function THR_ARM: Float;
function CON_X: Float;
function CON_H: Float;
function CON_D: TVec;
function CON_SILL: Float;
function STICK: TVec;
function POD_H: Float;
function TILLER: TVec;
function OH_D: TVec;
function OH_H: TVec;
function OH_W: TVec;
function ohH(d: Float): Float;
function HATCH_D: TVec;
function HATCH_X: TVec;
function radial(const q: TVec): TVec;
function linPt(const q: TVec; inset: Float): TVec;
function linX(z, y: Float): Float;
function linTop(z, x: Float): Float;
function ringDist(const r: TVecArray; const q: TVec): Float;
function glazeSd(const q: TVec): Float;
function otherDist(k: Integer; const q: TVec): Float;
function nearestRing(const q: TVec): Integer;
function trimW(const q: TVec): Float;
function cutAt(const q: TVec): Float;
function sill(x: Float): TVec;
// Does a look from the seat end on the flight deck, rather than out through
// a window (deck.rs `sees_inside`)? Followed out to the lining: it is a
// window only where the skin beyond has an opening.
function seesInside(const eye, d: TVec): Boolean;
// Half width and half height (m) of each screen's quad, by id - 100.
function HALF: TVecArray;
// Build the flight deck into the builder (deck.rs `build`).
procedure buildDeck350(b: TBuilder);

implementation

function rad(d: Float): Float; begin result := (d * PI) / 180; end;
function XV: TVec; begin result := [1.0, 0.0, 0.0]; end;
function YV: TVec; begin result := [0.0, 1.0, 0.0]; end;
function ZV: TVec; begin result := [0.0, 0.0, 1.0]; end;
function Q_ID: TQuat; begin result := [0.0, 0.0, 0.0, 1.0]; end;

// ---------------------------------------------------------------- where things are

function P3(x, d, h: Float): TVec; begin result := [x, by(h), bz(d)]; end;
function INSET: Float; begin result := 0.05; end;
function FL: Float; begin result := 5.05; end;
function D_FWD: Float; begin result := 1.8; end;
function D_AFT: Float; begin result := 4.95; end;
function SEAT_X: Float; begin result := 0.53; end;
function MIP_D: Float; begin result := 2.26; end;
function MIP_H: Float; begin result := 5.755; end;
function mip: TFace;
begin
  var t := rad(15);
  result := TFace.Make(P3(0, MIP_D, MIP_H), XV, [0, Cos(t), -Sin(t)]);
end;
function DU_HALF: TVec; begin result := [0.17, 0.125]; end;
function INNER_U: Float; begin result := 0.405; end;
function WING_U: Float; begin result := 0.582; end;
function WING_ANG: Float; begin result := 20.0; end;
function MIP_TOP: Float; begin result := 0.135; end;
function MIP_BOT: Float; begin result := -0.14; end;
function wing(sx: Float): TFace;
begin
  var f := mip;
  var a := rad(WING_ANG);
  result := TFace.Make(f.at(sx * WING_U, 0), add(scale(f.ax, Cos(a)), scale(f.n, sx * Sin(a))), f.ay);
end;
function LC_D: Float; begin result := 2.38; end;
function LC_H: Float; begin result := 5.53; end;
function LC_W: Float; begin result := 0.28; end;
function lower: TFace;
begin
  var t := rad(40);
  result := TFace.Make(P3(0, LC_D, LC_H), XV, [0, Cos(t), -Sin(t)]);
end;
function GS_D: Float; begin result := 2.395; end;
function GS_BOT: Float; begin result := 5.96; end;
function GS_TOP_MID: Float; begin result := 6.07; end;
function GS_TOP_SIDE: Float; begin result := 6.035; end;
function HUMP: Float; begin result := 0.39; end;
function GS_TILT: Float; begin result := 10.0; end;
function wingBack(x: Float): Float; begin result := Max(Abs(x) - WING_U, 0) * Tan(rad(WING_ANG)); end;
function gsTop(x: Float): Float; begin result := GS_TOP_SIDE + (GS_TOP_MID - GS_TOP_SIDE) * smoothstep(HUMP + 0.012, HUMP - 0.012, Abs(x)); end;
function gsD(x, h: Float): Float; begin result := GS_D + wingBack(x) - (h - GS_BOT) * Tan(rad(GS_TILT)); end;
function gsMid: TFace;
begin
  var t := rad(GS_TILT);
  var hm := (GS_TOP_MID + GS_BOT) * 0.5;
  result := TFace.Make(P3(0, gsD(0, hm), hm), XV, [0, Cos(t), -Sin(t)]);
end;
function gsSide: TFace;
begin
  var t := rad(GS_TILT);
  var hm := (GS_TOP_SIDE + GS_BOT) * 0.5;
  result := TFace.Make(P3(0, gsD(0, hm), hm), XV, [0, Cos(t), -Sin(t)]);
end;
function gsWing(sx: Float): TFace;
begin
  var f := gsSide;
  var a := rad(WING_ANG);
  var o := f.at(sx * WING_U, 0);
  result := TFace.Make(o, [Cos(a), 0, sx * Sin(a)], f.ay);
end;
function PED_W: Float; begin result := 0.28; end;
function PED_TOP: Float; begin result := 5.425; end;
function PED_ROWS: TVec; begin result := [2.478, 2.765, 2.985, 3.165, 3.4]; end;
function THR_X: TVec; begin result := [-0.042, 0.042]; end;
function THR_PIVOT: TVec; begin result := [2.6, 5.35]; end;
function THR_ARM: Float; begin result := 0.205; end;
function CON_X: Float; begin result := 0.82; end;
function CON_H: Float; begin result := 5.66; end;
function CON_D: TVec; begin result := [2.56, 3.56]; end;
function CON_SILL: Float; begin result := 1.18; end;
function STICK: TVec; begin result := [0.93, 2.7]; end;
function POD_H: Float; begin result := 5.695; end;
function TILLER: TVec; begin result := [1.03, 2.93]; end;
function OH_D: TVec; begin result := [2.8, 2.98, 3.56, 3.84]; end;
function OH_H: TVec; begin result := [6.66, 6.8, 7.06, 7.16]; end;
function OH_W: TVec; begin result := [0.46, 0.5, 0.5]; end;
// [face, half length]
function ohFace(k: Integer; var half: Float): TFace;
begin
  var od := OH_D; var oh := OH_H;
  var a := P3(0, od[k], oh[k]);
  var b := P3(0, od[k + 1], oh[k + 1]);
  result := TFace.Make(scale(add(a, b), 0.5), XV, sw.math.sub(b, a));
  half := vlength(sw.math.sub(b, a)) * 0.5;
end;
function ohH(d: Float): Float;
begin
  var od := OH_D; var oh := OH_H;
  var k := 2;
  if d < od[1] then k := 0 else if d < od[2] then k := 1;
  var t := Min(Max((d - od[k]) / (od[k + 1] - od[k]), 0), 1);
  result := oh[k] + (oh[k + 1] - oh[k]) * t;
end;
function HATCH_D: TVec; begin result := [3.88, 4.38]; end;
function HATCH_X: TVec; begin result := [0.04, 0.56]; end;

// ---------------------------------------------------------------- the skin, the lining, the glazing

function radial(const q: TVec): TVec;
begin
  var r := normalizeOrZero([q[0], q[1] - section(q[2]).mid, 0]);
  if (r[0] = 0) and (r[1] = 0) then result := [0.0, 1.0, 0.0] else result := r;
end;
function linPt(const q: TVec; inset: Float): TVec;
begin
  var s := toSkin(q);
  result := sw.math.sub(s, scale(radial(s), inset));
end;
function linX(z, y: Float): Float; begin result := Max(skinHalfWidth(z, y) - INSET, 0); end;
function linTop(z, x: Float): Float; begin result := skinHeight(z, x, true) - INSET; end;

// The six openings, and each one's outline unrolled on the skin: (station, angle round the section).
function unroll(const q: TVec): TVec; begin result := [q[2] + CG_D, ArcTan2(q[1] - section(q[2]).mid, q[0])]; end;

var
  FGlazeRings: array of TVecArray;
  FGlazeBoxes: array of TVecArray;  // [lo, hi]
  FGlazeUnrolled: array of TVecArray;

procedure glaze;
begin
  if FGlazeRings.Length > 0 then exit;
  FGlazeRings := [windshieldOutline(-1), windshieldOutline(1), sideWindowOutline(-1, 0), sideWindowOutline(1, 0),
    sideWindowOutline(-1, 1), sideWindowOutline(1, 1)];
  // (each ring's bounding box: most look-ups are far from all but one)
  for var r in FGlazeRings do
  begin
    var lo: TVec := [Inf, Inf, Inf];
    var hi: TVec := [-Inf, -Inf, -Inf];
    for var q in r do
      for var c := 0 to 2 do
      begin
        lo[c] := Min(lo[c], q[c]);
        hi[c] := Max(hi[c], q[c]);
      end;
    FGlazeBoxes.Add([lo, hi]);
    var u: TVecArray := [];
    for var q in r do u.Add(unroll(q));
    FGlazeUnrolled.Add(u);
  end;
end;

function ringDist(const r: TVecArray; const q: TVec): Float;
begin
  var best := Inf;
  var n := r.Length;
  for var i := 0 to n - 1 do
  begin
    var a := r[i]; var b := r[(i + 1) mod n];
    var e0 := b[0] - a[0]; var e1 := b[1] - a[1]; var e2 := b[2] - a[2];
    var w0 := q[0] - a[0]; var w1 := q[1] - a[1]; var w2 := q[2] - a[2];
    var t := Min(Max((w0 * e0 + w1 * e1 + w2 * e2) / Max(e0 * e0 + e1 * e1 + e2 * e2, 1e-12), 0), 1);
    var d := Hypot3(a[0] + e0 * t - q[0], a[1] + e1 * t - q[1], a[2] + e2 * t - q[2]);
    if d < best then best := d;
  end;
  result := best;
end;

function glazeSd(const q: TVec): Float;
begin
  glaze;
  var u := unroll(q);
  var inside := false;
  for var r in FGlazeUnrolled do if sdPoly(u, r) < 0 then begin inside := true; break; end;
  var dist := Inf;
  for var r in FGlazeRings do dist := Min(dist, ringDist(r, q));
  if inside then result := -dist else result := dist;
end;

function otherDist(k: Integer; const q: TVec): Float;
begin
  glaze;
  var d := Inf;
  for var j := 0 to FGlazeRings.Length - 1 do if j <> k then d := Min(d, ringDist(FGlazeRings[j], q));
  result := d;
end;

function nearestRing(const q: TVec): Integer;
begin
  glaze;
  var best := 0;
  var bd := Inf;
  for var j := 0 to FGlazeRings.Length - 1 do
  begin
    var d := ringDist(FGlazeRings[j], q);
    if d < bd then begin bd := d; best := j; end;
  end;
  result := best;
end;

function trimW(const q: TVec): Float; begin result := Min(Max(otherDist(nearestRing(q), q) * 0.5 - 0.002, 0.012), 0.05); end;
function cutAt(const q: TVec): Float; begin result := Max(trimW(q) - 0.008, 0.004); end;

// Turn the normals of the vertices from `from` on to face the point `toward(p)` gives.
type TToward = function(const q: TVec): TVec;
procedure faceTo(m: TMesh; from: Integer; toward: TToward);
begin
  for var i := from to m.count - 1 do
  begin
    var q := m.getPos(i);
    var n := m.getNrm(i);
    if dot(n, sw.math.sub(toward(q), q)) < 0 then
    begin
      m.nrm[i * 3] := -n[0];
      m.nrm[i * 3 + 1] := -n[1];
      m.nrm[i * 3 + 2] := -n[2];
    end;
  end;
end;
// A point on the fuselage's axis level with q: what the lining faces.
function axisOf(const q: TVec): TVec; begin result := [0, section(q[2]).mid, q[2]]; end;

var FSill: TVecArray;
function sill(x: Float): TVec;
begin
  if FSill.Length = 0 then
  begin
    var ring := windshieldOutline(1);
    // (the lower edge: for each x the lowest point of the outline)
    var ws := WINDSHIELD;
    for var k := 0 to 48 do
    begin
      var xx := 0.065 + ((ws[1][0] - 0.065) * k) / 48;
      var lo: TVec := [];
      for var q in ring do if (Abs(q[0] - xx) < 0.02) and ((lo.Length = 0) or (q[1] < lo[1])) then lo := q;
      if lo.Length > 0 then FSill.Add([xx, lo[1] + CG_H, lo[2] + CG_D]);
    end;
  end;
  var s := FSill;
  x := Abs(x);
  var i := -1;
  for var k := 0 to s.Length - 1 do if s[k][0] >= x then begin i := k; break; end;
  if i = 0 then exit([s[0][2], s[0][1]]);
  if i > 0 then
  begin
    var a := s[i - 1]; var b := s[i];
    var t := (x - a[0]) / Max(b[0] - a[0], 1e-6);
    exit([a[2] + (b[2] - a[2]) * t, a[1] + (b[1] - a[1]) * t]);
  end;
  var l := s[s.Length - 1];
  result := [l[2], l[1]];
end;

// ---------------------------------------------------------------- what the eye sees

function inOverhead(const q: TVec): Boolean;
begin
  var d := q[2] + CG_D;
  var od := OH_D;
  if not ((d >= od[0]) and (d < od[3])) then exit(false);
  var k := 2;
  if d < od[1] then k := 0 else if d < od[2] then k := 1;
  result := (Abs(q[0]) < OH_W[k]) and (q[1] + CG_H > ohH(d));
end;

function seesInside(const eye, d: TVec): Boolean;
begin
  var dn := normalizeOrZero(d);
  var t := 0.04;
  while t < 6.0 do
  begin
    var q: TVec := [eye[0] + dn[0] * t, eye[1] + dn[1] * t, eye[2] + dn[2] * t];
    var dd := q[2] + CG_D; var h := q[1] + CG_H;
    if (dd > D_AFT - 0.01) or (dd < D_FWD) or (q[1] < FLOOR_Y + 0.005) then exit(true);
    // The panel and the glareshield: under the lip, and under the coaming
    // sloping down from it to the windshield's sill; the overhead.
    var lipD := gsD(q[0], gsTop(q[0])) + 0.024;
    var lipH := gsTop(q[0]) + 0.012;
    if dd < lipD then
    begin
      var sl := sill(q[0]);
      var sd := sl[0]; var sh := sl[1];
      var tt := Min(Max((dd - sd) / Max(lipD - sd, 0.05), 0), 1);
      if h < sh + (lipH - sh) * tt then exit(true);
    end;
    if inOverhead(q) then exit(true);
    if skinDepth(q) < INSET then exit(glazeSd(toSkin(q)) >= 0);
    t := t + 0.015;
  end;
  result := true;
end;

// ---------------------------------------------------------------- small vector helpers

function neg3(const a: TVec): TVec; begin result := [-a[0], -a[1], -a[2]]; end;
function lerp3(const a, b: TVec; t: Float): TVec; begin result := [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]; end;
// p + v * k
function madd(const q, v: TVec; k: Float): TVec; overload; begin result := [q[0] + v[0] * k, q[1] + v[1] * k, q[2] + v[2] * k]; end;
// p + v0 * k0 + v1 * k1 (JS madd(q, v0, k0, v1, k1): accumulated in that order)
function madd(const q, v0: TVec; k0: Float; const v1: TVec; k1: Float): TVec; overload;
begin
  result := madd(madd(q, v0, k0), v1, k1);
end;
function clampF(x, a, b: Float): Float; begin result := Min(Max(x, a), b); end;
function sgn(v: Float): Float; begin if v >= 0 then result := 1 else result := -1; end;
// (Mesh::rbox_lod: no rounding on the smallest boxes)
procedure rbox(m: TMesh; mm: TMat; const c, h: TVec; r: Float; const rot: TQuat);
begin
  if r < 0.0016 then m.rbox(mm, c, h, 0, rot) else m.rbox(mm, c, h, r, rot);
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

// ---------------------------------------------------------------- the displays

function HALF: TVecArray;
begin
  result := [V2(0.1585, 0.1055), V2(0.1585, 0.1055), V2(0.1585, 0.1055), V2(0.1585, 0.1055), V2(0.1585, 0.1055), V2(0.1585, 0.1055),
    V2(0.038, 0.038),
    V2(0.046, 0.0115), V2(0.048, 0.0115),
    V2(0.02, 0.009), V2(0.02, 0.009),
    V2(0.04, 0.02), V2(0.04, 0.02), V2(0.04, 0.02)];
end;
function FCU_LIGHT_HALF: TVec; begin result := [0.0055, 0.0011]; end;

// ---------------------------------------------------------------- materials

function PANEL_COL: TVec; begin result := [0.1, 0.128, 0.158]; end;
function PANEL: TMat; begin result := mt(mat.PLASTIC, 0.1, 0.128, 0.158).pat(pat.PANEL); end;
function PANEL_DK: TMat; begin result := mt(mat.PLASTIC, 0.055, 0.068, 0.084).pat(pat.PANEL); end;
function DU_BEZEL: TMat; begin result := mt(mat.PLASTIC, 0.024, 0.027, 0.032).pat(pat.PANEL); end;
function MASK: TMat; begin result := mt(mat.PLASTIC, 0.008, 0.008, 0.009); end;
function GLARE: TMat; begin result := mt(mat.FABRIC, 0.021, 0.023, 0.027); end;
function LINER: TMat; begin result := mt(mat.SATIN, 0.36, 0.41, 0.47).pat(pat.PIT); end;
function LINER_DK: TMat; begin result := mt(mat.SATIN, 0.22, 0.255, 0.295).pat(pat.PIT); end;
function TRIM_MAT: TMat; // JS TRIM (Trim is an RTL function)
 begin result := mt(mat.PLASTIC, 0.31, 0.355, 0.4); end;
function SEAL: TMat; begin result := mt(mat.RUBBER, 0.02, 0.02, 0.022); end;
function CARPET: TMat; begin result := mt(mat.FABRIC, 0.03, 0.033, 0.04).pat(pat.CARPET); end;
function SEAT_FAB: TMat; begin result := mt(mat.FABRIC, 0.022, 0.03, 0.072).pat(pat.SEAT); end;
function SEAT_SHELL: TMat; begin result := mt(mat.PLASTIC, 0.33, 0.39, 0.45); end;
function SEAT_DK: TMat; begin result := mt(mat.PLASTIC, 0.035, 0.038, 0.045); end;
function HEADREST: TMat; begin result := mt(mat.FABRIC, 0.028, 0.03, 0.04).pat(pat.SEAT); end;
function KEYM: TMat; begin result := mt(mat.PLASTIC, 0.03, 0.034, 0.041); end;  // JS KEY
function KNOB_G: TMat; begin result := mt(mat.PLASTIC, 0.5, 0.52, 0.55); end;
function KNOB_DK: TMat; begin result := mt(mat.PLASTIC, 0.2, 0.215, 0.235); end;
function HANDLE: TMat; begin result := mt(mat.PLASTIC, 0.018, 0.018, 0.02); end;
function REDM: TMat; begin result := mt(mat.PAINT, 0.45, 0.025, 0.02); end;   // JS RED
function SCREW_G: TMat; begin result := mt(mat.SCREW, 0.26, 0.28, 0.31); end;

// The A350's cap legends (deck350.js `legend350`, styles 11-15 on this aircraft).
const
  CAP_PB = 11; CAP_WARN = 12; CAP_CAUT = 13; CAP_LIT_W = 14; CAP_MIMIC = 15;

function HP_INK: TMat; begin result := sw.aircraft.fa18_pit.INK; end;
function HP_BEZEL: TMat; begin result := sw.aircraft.fa18_pit.BEZEL; end;
function HP_GREEN_LENS: TMat; begin result := sw.aircraft.fa18_pit.GREEN_LENS; end;

// ---------------------------------------------------------------- lining, window trims, floor

function sdLin(const q: TVec): Float; begin result := glazeSd(toSkin(q)); end;

procedure lining(m: TMesh);
begin
  var nz := 150; var na := 260;
  var rows: TSPRows := [];
  // Each vertex: 0 kept, 1 moved onto the cut's edge, 2 deep in an opening (dropped).
  var state: TIntArray := [];
  glaze;
  for var i := 0 to nz do
  begin
    var z := bz(D_FWD + ((D_AFT - D_FWD) * i) / nz);
    // Round from the floor on the right over the crown to the floor on the left.
    var lo := -PI / 2;
    var hi := PI / 2;
    for var it := 0 to 29 do
    begin
      var a := (lo + hi) * 0.5;
      if skinPoint(z, a, 0)[1] < FLOOR_Y - 0.02 then lo := a else hi := a;
    end;
    var a0 := (lo + hi) * 0.5;
    var row: TSPRow := [];
    var arc: Float := 0;
    var prev: TVec := [0.0, 0.0, 0.0];
    for var j := 0 to na do
    begin
      var a := a0 + ((PI - 2 * a0) * j) / na;
      var q := skinPoint(z, a, 0);
      // Near an opening, the vertex slides along the skin onto the cut's
      // edge, so the edge is smooth. (Far from every opening it is kept as
      // it is without the exact distance: the bounding boxes tell.)
      var near := false;
      for var bx in FGlazeBoxes do
      begin
        var bl := bx[0]; var bh := bx[1];
        if (q[0] > bl[0] - 0.12) and (q[0] < bh[0] + 0.12) and (q[1] > bl[1] - 0.12) and (q[1] < bh[1] + 0.12) and (q[2] > bl[2] - 0.12) and (q[2] < bh[2] + 0.12) then
        begin
          near := true;
          break;
        end;
      end;
      var st := 0;
      if near then
      begin
        var sd := glazeSd(q); var cut := cutAt(q);
        if sd >= cut then st := 0 else if sd > cut - 0.045 then st := 1 else st := 2;
      end;
      if st = 1 then
      begin
        for var it := 0 to 3 do
        begin
          var sd := glazeSd(q); var cut := cutAt(q);
          if Abs(sd - cut) < 0.0005 then break;
          var e: Float := 0.003;
          var gv: TVec := [
            (sdLin(madd(q, [1.0, 0.0, 0.0], e)) - sdLin(madd(q, [1.0, 0.0, 0.0], -e))) / (2 * e),
            (sdLin(madd(q, YV, e)) - sdLin(madd(q, YV, -e))) / (2 * e),
            (sdLin(madd(q, ZV, e)) - sdLin(madd(q, ZV, -e))) / (2 * e)];
          var nr := radial(q);
          var gt := madd(gv, nr, -dot(gv, nr));
          var l2 := dot(gt, gt);
          if l2 < 1e-6 then break;
          q := toSkin(madd(q, gt, (cut - sd) / l2));
        end;
      end;
      var lp := madd(q, radial(q), -INSET);
      if j > 0 then arc := arc + vlength(sw.math.sub(lp, prev));
      prev := lp;
      row.Add(SP(lp, [z, arc], 0));
      state.Add(st);
    end;
    rows.Add(row);
  end;
  var g := TMesh.Create;
  g.grid(LINER, rows, false, false);
  faceTo(g, 0, axisOf);
  // The light blue-grey lining, a darker band low on the walls by the floor;
  // the escape hatch's panel a shade apart.
  var lc := LINER.col; var ldc := LINER_DK.col;
  var hd := HATCH_D; var hx := HATCH_X;
  for var i := 0 to g.count - 1 do
  begin
    var x := g.pos[i * 3]; var h := g.pos[i * 3 + 1] + CG_H; var d := g.pos[i * 3 + 2] + CG_D;
    var tt := smoothstep(5.45, 5.25, h);
    var c: TVec := [];
    for var k := 0 to 2 do c.Add(lc[k] + (ldc[k] - lc[k]) * tt);
    if (d >= hd[0]) and (d < hd[1]) and (x >= hx[0]) and (x < hx[1]) and (h > 7.2) then c := [c[0] * 0.93, c[1] * 0.93, c[2] * 0.93];
    g.col[i * 4] := c[0];
    g.col[i * 4 + 1] := c[1];
    g.col[i * 4 + 2] := c[2];
  end;
  // Leave out the triangles with a corner deep in an opening, or all three on the cut's edge.
  var idx: TIntArray := [];
  var t := 0;
  while t < g.idx.Length do
  begin
    var t0 := g.idx[t]; var t1 := g.idx[t + 1]; var t2 := g.idx[t + 2];
    if (state[t0] < 2) and (state[t1] < 2) and (state[t2] < 2) and ((state[t0] = 0) or (state[t1] = 0) or (state[t2] = 0)) then
    begin
      idx.Add(t0); idx.Add(t1); idx.Add(t2);
    end;
    t := t + 3;
  end;
  g.idx := idx;
  m.append(g);
end;

// A closed ring resampled every `step` metres, back on the skin.
function resample(const r: TVecArray; step: Float): TVecArray;
begin
  result := [];
  for var i := 0 to r.Length - 1 do
  begin
    var a := r[i]; var c := r[(i + 1) mod r.Length];
    var k := Max(Ceil(vlength(sw.math.sub(c, a)) / step), 1);
    for var j := 0 to k - 1 do result.Add(toSkin(lerp3(a, c, j / k)));
  end;
end;

// the inner seal and the trim rows' points round opening k (JS `at`)
function trimAt(const q, gt: TVec; a, inset: Float): TVec; begin result := linPt(madd(q, gt, a), inset); end;

// The moulded trim round each opening: a rubber seal against the glass, the
// reveal in from the skin to the lining, a rounded surround over the lining's
// cut edge; where two openings are close (the posts) the surrounds meet half way.
procedure trims(m: TMesh);
begin
  glaze;
  for var k := 0 to FGlazeRings.Length - 1 do
  begin
    var ring := resample(FGlazeRings[k], 0.012);
    var n := ring.Length;
    var sealRows: TSPRows := [];
    var trimRows: TSPRows := [];
    var arc: Float := 0;
    for var i := 0 to n do
    begin
      var q := ring[i mod n];
      if i > 0 then arc := arc + vlength(sw.math.sub(q, ring[i - 1]));
      var nr := radial(q);
      var e: Float := 0.004;
      var gv: TVec := [
        sdLin(madd(q, [1.0, 0.0, 0.0], e)) - sdLin(madd(q, [1.0, 0.0, 0.0], -e)),
        sdLin(madd(q, YV, e)) - sdLin(madd(q, YV, -e)),
        sdLin(madd(q, ZV, e)) - sdLin(madd(q, ZV, -e))];
      var gt := normalizeOrZero(madd(gv, nr, -dot(gv, nr)));
      var w := clampF(otherDist(k, q) * 0.5 - 0.002, 0.012, 0.05);
      // Keep the inner seal behind the recessed pane along the whole lip.
      sealRows.Add([SP(trimAt(q, gt, -0.006, 0.018), [arc, 0], 0), SP(trimAt(q, gt, -0.001, 0.02), [arc, 0.004], 0), SP(trimAt(q, gt, 0.002, 0.022), [arc, 0.008], 0)]);
      trimRows.Add([
        SP(trimAt(q, gt, 0.002, 0.022), [arc, 0], 0),
        SP(trimAt(q, gt, 0.006, INSET - 0.005), [arc, 0.03], 0),
        SP(trimAt(q, gt, 0.013, INSET - 0.009), [arc, 0.04], 0),
        SP(trimAt(q, gt, w * 0.6, INSET - 0.01), [arc, 0.04 + w * 0.6], 0),
        SP(trimAt(q, gt, w - 0.003, INSET - 0.009), [arc, 0.04 + w], 0),
        SP(trimAt(q, gt, w, INSET - 0.003), [arc, 0.05 + w], 0),
        SP(trimAt(q, gt, w + 0.002, INSET + 0.001), [arc, 0.06 + w], 0)]);
    end;
    var start := m.count;
    m.grid(SEAL, sealRows, false, false);
    faceTo(m, start, axisOf);
    start := m.count;
    m.grid(TRIM_MAT, trimRows, false, false);
    faceTo(m, start, axisOf);
  end;
end;

function upOf(const q: TVec): TVec; begin result := add(q, YV); end;
function fwdOf(const q: TVec): TVec; begin result := add(q, ZV); end;
function backOf(const q: TVec): TVec; begin result := sw.math.sub(q, ZV); end;
function downOf(const q: TVec): TVec; begin result := sw.math.sub(q, YV); end;

// a point on the lining's roof over (d, x) (JS hz)
function hatchPt(dd, x: Float): TVec;
begin
  var q := P3(x, dd, 0);
  result := [x, linTop(q[2], x) - 0.004, q[2]];
end;

procedure floorAndBulkheads(m: TMesh);
begin
  var flY := FLOOR_Y; // (a local `flY` would hide FL)
  var s0 := m.count;
  m.patch(CARPET, 44, 14, false, function (u, v: Float): TSP
    begin
      var z := bz(D_FWD + 0.005 + (D_AFT - D_FWD - 0.01) * u);
      var x := (v * 2 - 1) * (linX(z, flY) + 0.01);
      result := SP([x, flY, z], [x, z], 0);
    end);
  faceTo(m, s0, upOf);
  // Seat tracks either side of each seat.
  var sxs: TVec := [-1.0, 1.0];
  var dxs: TVec := [-0.15, 0.15];
  for var sx in sxs do for var dx in dxs do rbox(m, ALU.pat(pat.KNURL), P3(sx * SEAT_X + dx, 3.2, FL + 0.006), [0.014, 0.006, 0.4], 0.002, Q_ID);
  // The wall ahead of the pedals, up under the panel.
  var zf := bz(D_FWD);
  s0 := m.count;
  m.patch(LINER_DK, 12, 8, false, function (u, v: Float): TSP
    begin
      var y := flY - 0.02 + (by(5.8) - flY + 0.02) * v;
      result := SP([(u * 2 - 1) * (linX(zf, y) + 0.01), y, zf], [u, y], 0);
    end);
  faceTo(m, s0, fwdOf);
  // The bulkhead behind, with the cockpit door.
  var za := bz(D_AFT) - 0.002;
  s0 := m.count;
  m.patch(LINER, 16, 12, false, function (u, v: Float): TSP
    begin
      var y := flY - 0.02 + (linTop(za, 0) + 0.025 - flY + 0.02) * v;
      result := SP([(u * 2 - 1) * (linX(za, y) + 0.02), y, za], [u, y], 0);
    end);
  faceTo(m, s0, backOf);
  // The reinforced cockpit door: its frame, the viewer, the handle and the placard.
  var d := TFace.Make(P3(0, D_AFT - 0.006, FL + 1.0), [-1.0, 0.0, 0.0], YV);
  rbox(m, mt(mat.PLASTIC, 0.3, 0.345, 0.39), d.atH(0, 0, 0.006), [0.4, 0.98, 0.006], 0.004, d.rot);
  var frame: TVecArray := [d.atH(-0.42, -1.0, 0.004), d.atH(-0.42, 1.0, 0.004), d.atH(0.42, 1.0, 0.004), d.atH(0.42, -1.0, 0.004)];
  m.tube(TRIM_MAT, frame, lambda (t: Float): Float => 0.016, 8, false);
  rbox(m, mt(mat.ALU, 0.62, 0.63, 0.65), d.atH(0.33, 0.02, 0.022), [0.012, 0.06, 0.012], 0.006, d.rot);
  m.disc(mt(mat.GLASS, 0, 0, 0), d.atH(0, 0.58, 0.0135), d.n, YV, 0.02, 18);
  rect(m, legendMat(style.PLACARD, 0, [0.8, 0.79, 0.75]), d.atH(0, 0.3, 0.0125), d.ax, d.ay, 0.08, 0.05);
  // The two observer seats folded against the bulkhead either side of the door.
  for var sx in sxs do
  begin
    var j := TFace.Make(P3(sx * 0.78, D_AFT - 0.006, FL + 0.8), [-1.0, 0.0, 0.0], YV);
    rbox(m, SEAT_FAB, j.atH(0, 0.12, 0.04), [0.2, 0.3, 0.04], 0.03, j.rot);
    rbox(m, SEAT_SHELL, j.atH(0, -0.24, 0.06), [0.21, 0.07, 0.06], 0.02, j.rot);
    rbox(m, HEADREST, j.atH(0, 0.58, 0.04), [0.12, 0.08, 0.04], 0.03, j.rot);
  end;
  // The roof escape hatch: its frame round the panel, the handle, the rope's stowage.
  var hd := HATCH_D; var hx := HATCH_X;
  var corners: TVecArray := [hatchPt(hd[0], hx[0]), hatchPt(hd[0], hx[1]), hatchPt(hd[1], hx[1]), hatchPt(hd[1], hx[0])];
  var edge: TVecArray := [];
  for var k := 0 to 3 do
    for var j := 0 to 7 do
    begin
      var q := lerp3(corners[k], corners[(k + 1) mod 4], j / 8);
      edge.Add([q[0], linTop(q[2], q[0]) - 0.006, q[2]]);
    end;
  edge.Add(edge[0]);
  m.tube(TRIM_MAT, edge, lambda (t: Float): Float => 0.012, 8, false);
  var hc := hatchPt((hd[0] + hd[1]) * 0.5, (hx[0] + hx[1]) * 0.5);
  rbox(m, mt(mat.PLASTIC, 0.12, 0.13, 0.14), madd(hc, YV, -0.02), [0.09, 0.015, 0.025], 0.01, Q_ID);
  rbox(m, REDM, madd(hc, YV, -0.04), [0.07, 0.01, 0.012], 0.006, Q_ID);
  var rope := hatchPt(hd[1] + 0.1, 0.3);
  rbox(m, mt(mat.PLASTIC, 0.22, 0.25, 0.28), madd(rope, YV, -0.03), [0.1, 0.03, 0.06], 0.015, Q_ID);
  rect(m, legendMat(style.RED_PLACARD, sid('ESCAPE ROPE'), [0.22, 0.25, 0.28]), madd(rope, YV, -0.0605), [1.0, 0.0, 0.0], ZV, 0.06, 0.012);
end;

// ---------------------------------------------------------------- what sits on a panel

// The printed legends' largest glyph heights: about 3 mm, titles about 4 mm.
function LEGEND_H: Float; begin result := 0.0034; end;
function TITLE_H: Float; begin result := 0.0042; end;

function split15(const s: String): TStrArray;
begin
  result := [];
  var a := 0; var last := 0;
  for var i := 0 to Length(s) do
  begin
    if (i < Length(s)) and (s[i + 1] <> ' ') then continue;
    if (i - a > 15) and (last > a) then
    begin
      result.Add(Copy(s, a + 1, last - a));
      a := last + 1;
    end;
    last := i;
  end;
  result.Add(Copy(s, a + 1, Length(s) - a));
end;

procedure wordOn(m: TMesh; f: TFace; u, v, h: Float; const s: String; const col: TVec);
begin
  if s = '' then exit;
  var len := Length(s);
  if len > 15 then
  begin
    var left := u - (len * 1.45 - 0.45) * 0.25 * h;
    var start := 0;
    for var piece in split15(s) do
    begin
      var n := Length(piece);
      wordOn(m, f, left + (start * 1.45 + (n * 1.45 - 0.45) * 0.5) * 0.5 * h, v, h, piece, col);
      start := start + n + 1;
    end;
    exit;
  end;
  var n := Max(len, 1);
  var hw := (n * 1.45 - 0.45) * h * 0.25 + h * 0.3;
  rect(m, legendMat(style.TEXT, sid(s), col), f.atH(u, v, 0.0004), f.ax, f.ay, hw, h * 0.72);
end;
// A printed legend in white on the panel, glyph height `h` (pieces of at most 15 glyphs).
procedure word(m: TMesh; f: TFace; u, v, h: Float; const s: String);
begin
  wordOn(m, f, u, v, h, s, PANEL_COL);
end;
// An '&' of glyph height h centred at (u, v), in strokes of white paint (the stroke font has none).
procedure ampersand(m: TMesh; f: TFace; u, v, h: Float);
begin
  var segs: TVecArray := [V4(0.95, 0.0, 0.25, 1.45), V4(0.25, 1.45, 0.35, 1.9), V4(0.35, 1.9, 0.6, 1.9), V4(0.6, 1.9, 0.7, 1.6), V4(0.7, 1.6, 0.1, 0.8),
    V4(0.1, 0.8, 0.1, 0.3), V4(0.1, 0.3, 0.35, 0.0), V4(0.35, 0.0, 0.6, 0.0), V4(0.6, 0.0, 0.95, 0.6)];
  var s := h * 0.5;
  for var sg_ in segs do
  begin
    var a: TVec := [(sg_[0] - 0.5) * s, (sg_[1] - 1) * s];
    var c: TVec := [(sg_[2] - 0.5) * s, (sg_[3] - 1) * s];
    var mid: TVec := [(a[0] + c[0]) * 0.5, (a[1] + c[1]) * 0.5];
    var dd: TVec := [c[0] - a[0], c[1] - a[1]];
    var rot := qMul(f.rot, qRotZ(ArcTan2(dd[1], dd[0])));
    rbox(m, HP_INK, f.atH(u + mid[0], v + mid[1], 0.0004), [Hypot2(dd[0], dd[1]) * 0.5 + s * 0.09, s * 0.09, 0.0002], 0, rot);
  end;
end;
// A name printed on the panel, as small as it must be to fit `room` (m) across.
procedure label350(m: TMesh; f: TFace; u, v, room: Float; const s: String);
begin
  if s = '' then exit;
  var n := Length(s);
  word(m, f, u, v, Min((room * 0.47) / ((n * 1.45 - 0.45) * 0.25 + 0.3), LEGEND_H), s);
end;
// A panel's title, larger than the names under it (as Airbus prints them).
procedure title(m: TMesh; f: TFace; u, v, room: Float; const s: String);
begin
  if s = '' then exit;
  var n := Length(s);
  word(m, f, u, v, Min((room * 0.47) / ((n * 1.45 - 0.45) * 0.25 + 0.3), TITLE_H), s);
end;
// A panel plate standing proud with a quarter-turn fastener in each corner; its face is 4.3 mm up.
procedure plate(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float);
begin
  var cu := (u0 + u1) * 0.5; var cv := (v0 + v1) * 0.5;
  var hu := (u1 - u0) * 0.5 - 0.0007; var hv := (v1 - v0) * 0.5 - 0.0007;
  rbox(m, PANEL, f.atH(cu, cv, 0.0015), [hu, hv, 0.0028], 0.0012, f.rot);
  if (hu > 0.02) and (hv > 0.012) then
  begin
    var cs: TVecArray := [V2(-1, -1), V2(1, -1), V2(1, 1), V2(-1, 1)];
    for var k := 0 to 3 do m.screw(SCREW_G, f.atH(cu + cs[k][0] * (hu - 0.0045), cv + cs[k][1] * (hv - 0.0045), 0.0044), f.n, 0.002, seed + k);
  end;
end;
// The plate's face, for what sits on it.
function on(f: TFace): TFace; begin result := f.sub(0, 0, 0.0043); end;
procedure capLegends(m: TMesh; f: TFace; u, v, hw: Float; const top, bot: String; h: Float);
begin
  if top <> '' then rect(m, legendMat(CAP_PB, sid(top), KEYM.col), f.atH(u, v + 0.45 * hw, h), f.ax, f.ay, hw * 0.92, hw * 0.42);
  if bot <> '' then rect(m, legendMat(CAP_PB, sid(bot), KEYM.col), f.atH(u, v + -0.45 * hw, h), f.ax, f.ay, hw * 0.92, hw * 0.42);
end;
// An Airbus square pushbutton: a dark cap in its bezel with the two-part legend, unlit.
procedure pb(m: TMesh; f: TFace; u, v, hw: Float; const top, bot: String);
begin
  rbox(m, HP_BEZEL, f.atH(u, v, 0.0025), [hw + 0.0018, hw + 0.0018, 0.0025], 0.001, f.rot);
  rbox(m, KEYM, f.atH(u, v, 0.0055), [hw, hw, 0.003], 0.001, f.rot);
  capLegends(m, f, u, v, hw, top, bot, 0.0086);
end;
// A key with its legend (`style.KEY`; '' a blank).
procedure key(m: TMesh; f: TFace; u, v, hw, hh: Float; const s: String);
begin
  rbox(m, KEYM, f.atH(u, v, 0.0022), [hw, hh, 0.0022], 0.001, f.rot);
  var si := 0;
  if s <> '' then si := sid(s);
  rect(m, legendMat(style.KEY, si, KEYM.col), f.atH(u, v, 0.0046), f.ax, f.ay, hw * 0.88, hh * 0.8);
end;
// An Airbus rotary selector: a light grey skirt and a bar knob with its index line.
procedure selector(m: TMesh; f: TFace; u, v, r, angle: Float);
begin
  var c := f.at(u, v);
  var n := f.n;
  m.lathe(KNOB_G, c, n, [V2(r * 1.25, 0), V2(r * 1.25, r * 0.25), V2(r * 1.05, r * 0.32), V2(0, r * 0.34)], 18, false);
  var rot := qMul(f.rot, qRotZ(angle));
  rbox(m, KNOB_G, madd(c, n, r * 0.75), [r * 0.38, r * 1.15, r * 0.42], r * 0.2, rot);
  rbox(m, HP_INK, add(madd(c, n, r * 1.175), qRotate(rot, [0, r * 0.6, 0])), [r * 0.07, r * 0.45, 0.0002], 0.0001, rot);
end;
// A round light grey knob (FCU, EFIS, rheostats), knurled, with its pointer.
procedure knob(m: TMesh; f: TFace; u, v, r, seed: Float);
begin
  var c := f.at(u, v);
  var n := f.n;
  m.lathe(KNOB_G.pat(pat.KNURL), c, n, [V2(r * 1.2, 0), V2(r * 1.2, r * 0.25), V2(r, r * 0.35), V2(r, r * 1.3), V2(r * 0.88, r * 1.45), V2(0, r * 1.48)], 18, false);
  var a := (hash(seed) - 0.5) * 2.4;
  var rot := qMul(f.rot, qRotZ(a));
  rbox(m, mt(mat.PLASTIC, 0.05, 0.05, 0.055), add(madd(c, n, r * 1.48), qRotate(rot, [0, r * 0.45, 0])), [r * 0.09, r * 0.38, 0.0003], 0.0001, rot);
end;
// A metal toggle switch, its lever up (+v) or down.
procedure tgl350(m: TMesh; f: TFace; u, v: Float; up: Boolean);
begin
  sw.aircraft.fa18_pit.toggle(m, f, u, v, up);
end;
// A small round pushbutton.
procedure rbtn(m: TMesh; f: TFace; u, v, r: Float);
begin
  m.lathe(HP_BEZEL, f.at(u, v), f.n, [V2(r * 1.4, 0), V2(r * 1.4, r * 0.3), V2(r, r * 0.35), V2(r, r * 0.9), V2(r * 0.85, r * 1.05), V2(0, r * 1.08)], 14, false);
end;
// A guard over a pushbutton or switch: red, or striped yellow and black.
procedure guard(m: TMesh; f: TFace; u, v, hw: Float; hazard: Boolean);
begin
  var col: TMat;
  if hazard then col := sw.aircraft.fa18_pit.stripes(0.005, false) else col := REDM;
  rbox(m, col, f.atH(u + -1 * (hw + 0.003), v, 0.007), [0.0014, hw + 0.002, 0.007], 0.0006, f.rot);
  rbox(m, col, f.atH(u + 1 * (hw + 0.003), v, 0.007), [0.0014, hw + 0.002, 0.007], 0.0006, f.rot);
  rbox(m, col, f.atH(u, v + hw + 0.003, 0.0125), [hw + 0.0044, 0.0014, 0.0015], 0.0006, f.rot);
end;
// A small readout window (a `screen` id).
procedure readout(m: TMesh; f: TFace; u, v: Float; id: Integer);
begin
  var hh := HALF[id - 100];
  var hw := hh[0]; var hy := hh[1];
  rbox(m, MASK, f.atH(u, v, 0.0008), [hw + 0.0025, hy + 0.0025, 0.001], 0.0008, f.rot);
  screenQuad(m, mt(mat.DISPLAY, 0, 0, 0).x(id), f.atH(u, v, 0.0019), f.ax, f.ay, hw, hy);
end;

// a row of a panel: its caption and its controls (JS [caption, items])
type TPanelRow = record
  caption: String;
  items: TStrArray;
end;
function prow(const caption: String; const items: TStrArray): TPanelRow;
begin
  result.caption := caption;
  result.items := items;
end;
type TPanelRows = array of TPanelRow;

// A panel plate under its title with rows of controls (deck.rs `panel`). Rows
// run from the title down, each with a caption ('' for none) and its controls:
// "NAME" a pushbutton with FAULT / OFF on its cap, "NAME/ON" one normally off,
// "NAME/AVAIL" AVAIL over ON; "*NAME" a rotary selector, "@NAME" a round
// knob, "^NAME" a toggle, "!NAME" a red-guarded pushbutton, "-" a gap.
procedure panel350(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float; const name: String; const rows: TPanelRows);
begin
  plate(m, f, u0, v0, u1, v1, seed);
  var g := on(f);
  var top := v1;
  if name <> '' then
  begin
    title(m, g, (u0 + u1) * 0.5, v1 - 0.0058, (u1 - u0) * 0.8, name);
    top := top - 0.009;
  end;
  var rh := (top - v0) / Max(rows.Length, 1);
  for var r := 0 to rows.Length - 1 do
  begin
    var caption := rows[r].caption;
    var items := rows[r].items;
    var cv := top - (r + 0.5) * rh - 0.002;
    if caption <> '' then label350(m, g, (u0 + u1) * 0.5, cv + rh * 0.5 - 0.003, (u1 - u0) * 0.8, caption);
    var n := Max(items.Length, 1);
    var pitch := Min((u1 - u0 - 0.008) / n, 0.034);
    var start := (u0 + u1) * 0.5 - (n - 1) * pitch * 0.5;
    var hw := Min(clampF(pitch * 0.5 - 0.004, 0.0045, 0.0085), rh * 0.3);
    for var i := 0 to items.Length - 1 do
    begin
      var it := items[i];
      var x := start + i * pitch;
      if it = '-' then continue;
      var kind := ' ';
      if Pos(Copy(it, 1, 1), '*@^!') > 0 then kind := Copy(it, 1, 1);
      var nm0 := it;
      if kind <> ' ' then nm0 := Copy(it, 2, Length(it));
      var y := cv - 0.002;
      if kind = '*' then selector(m, g, x, y, hw * 0.85, (hash(seed + i) - 0.5) * 1.4)
      else if kind = '@' then knob(m, g, x, y, hw * 0.8, seed + i * 1.7)
      else if kind = '^' then tgl350(m, g, x, y, true)
      else if kind = '!' then
      begin
        pb(m, g, x, y, hw, '', '');
        guard(m, g, x, y, hw, false);
      end
      else
      begin
        var sl := Pos('/', nm0);
        if sl > 0 then
        begin
          var lg := Copy(nm0, sl + 1, Length(nm0));
          if lg = 'ON' then pb(m, g, x, y, hw, '', 'ON')
          else if lg = 'AVAIL' then pb(m, g, x, y, hw, 'AVAIL', 'ON')
          else pb(m, g, x, y, hw, '', '');
        end
        else pb(m, g, x, y, hw, 'FAULT', 'OFF');
      end;
      var nm := nm0;
      if Pos('/', nm0) > 0 then nm := Copy(nm0, 1, Pos('/', nm0) - 1);
      label350(m, g, x, y + hw + 0.0062, pitch * 0.96, nm);
    end;
  end;
end;
// A mimic line on the overhead, lit green while powered: from a to c, straight across or along.
procedure mimic(m: TMesh; f: TFace; const a, c: TVec);
begin
  var cu := (a[0] + c[0]) * 0.5; var cv := (a[1] + c[1]) * 0.5;
  rect(m, legendMat(CAP_MIMIC, 0, PANEL_COL), f.atH(cu, cv, 0.0003), f.ax, f.ay, Abs((c[0] - a[0]) * 0.5) + 0.0007, Abs((c[1] - a[1]) * 0.5) + 0.0007);
end;
// A display unit: the case, the black mask round the screen, the screen
// under its glass (a `screen` id), the case's screws and light sensor.
procedure du(m: TMesh; f: TFace; u, v: Float; id: Integer; seed: Float);
begin
  var dh := DU_HALF;
  var hx := dh[0]; var hy := dh[1];
  rbox(m, DU_BEZEL, f.atH(u, v, 0.012), [hx, hy, 0.012], 0.006, f.rot);
  rbox(m, MASK, f.atH(u, v + 0.002, 0.0242), [0.1625, 0.1095, 0.0006], 0.002, f.rot);
  var hh := HALF[id - 100];
  screenQuad(m, mt(mat.DISPLAY, 0, 0, 0).x(id), f.atH(u, v + 0.002, 0.025), f.ax, f.ay, hh[0], hh[1]);
  var cs: TVecArray := [V2(-1, -1), V2(1, -1), V2(1, 1), V2(-1, 1)];
  for var k := 0 to 3 do m.screw(SCREW_BLACK, f.atH(u + cs[k][0] * (hx - 0.004), v + cs[k][1] * (hy - 0.004), 0.0242), f.n, 0.0016, seed + k);
  m.disc(mt(mat.GLASS, 0, 0, 0), f.atH(u + hx - 0.01, v - hy + 0.0055, 0.0243), f.n, f.ay, 0.0018, 10);
end;

// ---------------------------------------------------------------- the main instrument panel

function rrPanel(u0, u1: Float): TVecArray; begin result := [V2(u1, MIP_TOP), V2(u0, MIP_TOP), V2(u0, MIP_BOT), V2(u1, MIP_BOT)]; end;

// The lateral panel outboard of each OIS DU: MAP LT, CONSOLE LT, PEDALS LT; the OIS group.
procedure lateralPanel(m: TMesh; w: TFace; sx: Float);
begin
  var u0 := sx * 0.356; var u1 := sx * 0.44;
  plate(m, w, Min(u0, u1), -0.122, Max(u0, u1), 0.122, 60 + sx);
  var g := on(w);
  var cu := sx * 0.398;
  var names: TStrArray := ['MAP LT', 'CONSOLE LT'];
  for var k := 0 to 1 do
  begin
    var v := 0.09 - k * 0.048;
    knob(m, g, cu, v - 0.006, 0.0065, 61 + k + sx);
    label350(m, g, cu, v + 0.012, 0.07, names[k]);
    word(m, g, cu - 0.02, v - 0.02, 0.0022, 'OFF');
    word(m, g, cu + 0.02, v - 0.02, 0.0022, 'BRT');
  end;
  label350(m, g, cu, -0.008, 0.07, 'PEDALS LT');
  tgl350(m, g, cu, -0.026, true);
  label350(m, g, cu, -0.052, 0.07, 'OIS');
  tgl350(m, g, cu - sx * 0.016, -0.078, true);
  word(m, g, cu - sx * 0.016, -0.062, 0.0022, 'AVNCS');
  word(m, g, cu - sx * 0.016, -0.096, 0.0022, 'EFB');
  pb(m, g, cu + sx * 0.016, -0.08, 0.0065, '', '');
  label350(m, g, cu + sx * 0.016, -0.101, 0.034, 'VIEW OPPOSITE');
end;

// The gear lever's slot on the right strip (u, v of its middle, half travel).
function GEAR_U: Float; begin result := 0.202; end;
function GEAR_V: Float; begin result := -0.062; end;
function GEAR_TRAVEL: Float; begin result := 0.04; end;

// The strips either side of the ECAM DU.
procedure centreStrips(m: TMesh; f: TFace);
begin
  var g := on(f);
  // Left: the LIMIT SPD placard, AIR DATA and FMS.
  var u0 := -0.232; var u1 := -0.176;
  plate(m, f, u0, MIP_BOT + 0.004, u1, MIP_TOP - 0.004, 70);
  var cu := (u0 + u1) * 0.5;
  rect(m, legendMat(style.PLACARD, 0, [0.7, 0.72, 0.74]), g.atH(cu, 0.085, 0.0006), g.ax, g.ay, 0.024, 0.036);
  wordOn(m, g, cu, 0.116, 0.0021, 'LIMIT SPD', [0.7, 0.72, 0.74]);
  label350(m, g, cu, 0.031, 0.05, 'AIR DATA');
  selector(m, g, cu, 0.008, 0.0065, 0);
  word(m, g, cu - 0.019, 0.019, 0.0013, 'CAPT');
  word(m, g, cu, 0.022, 0.0013, 'AUTO');
  word(m, g, cu + 0.019, 0.019, 0.0013, 'F/O');
  label350(m, g, cu, -0.03, 0.05, 'FMS');
  selector(m, g, cu, -0.053, 0.0065, 0);
  word(m, g, cu - 0.019, -0.042, 0.0013, 'BOTH 1');
  word(m, g, cu, -0.039, 0.0013, 'NORM');
  word(m, g, cu + 0.019, -0.042, 0.0013, 'BOTH 2');
  // Right: BRK FAN, ANTI SKID, RWY COND, A/BRK; the gear lever's gate.
  u0 := 0.176; u1 := 0.232;
  plate(m, f, u0, MIP_BOT + 0.004, u1, MIP_TOP - 0.004, 71);
  cu := (u0 + u1) * 0.5;
  label350(m, g, cu, 0.122, 0.04, 'BRK FAN');
  pb(m, g, cu, 0.108, 0.0062, '', 'ON');
  label350(m, g, cu, 0.093, 0.04, 'ANTI SKID');
  tgl350(m, g, cu, 0.08, true);
  word(m, g, cu + 0.013, 0.071, 0.0014, 'OFF');
  knob(m, g, cu, 0.048, 0.006, 72);
  word(m, g, cu - 0.019, 0.06, 0.0013, 'RWY COND');
  word(m, g, cu + 0.017, 0.06, 0.0013, 'BRAKING');
  label350(m, g, cu, 0.031, 0.04, 'A/BRK');
  pb(m, g, cu, 0.017, 0.0068, '', 'ON');
  rbox(m, MASK, g.atH(GEAR_U, GEAR_V, 0.0002), [0.0055, GEAR_TRAVEL + 0.016, 0.0012], 0.002, g.rot);
  word(m, g, cu + 0.019, GEAR_V + GEAR_TRAVEL, 0.0022, 'UP');
  word(m, g, cu + 0.019, GEAR_V - GEAR_TRAVEL, 0.002, 'DOWN');
  var arrows: TVecArray := [V2(1, GEAR_V + GEAR_TRAVEL - 0.014), V2(-1, GEAR_V - GEAR_TRAVEL + 0.014)];
  for var ar in arrows do
  begin
    var s := ar[0]; var v := ar[1];
    rbox(m, HP_INK, g.atH(cu + 0.019, v - s * 0.006, 0.0003), [0.0006, 0.007, 0.0002], 0.0001, g.rot);
    var ks: TVec := [-1.0, 1.0];
    for var k in ks do rbox(m, HP_INK, g.atH(cu + 0.019 + k * 0.0018, v - 0.0012 * s, 0.0003), [0.0005, 0.003, 0.0002], 0.0001, qMul(g.rot, qRotZ(k * s * 0.6)));
  end;
  label350(m, g, cu - 0.019, GEAR_V, 0.01, 'L/G');
end;

// The centre panel under the ECAM, leaning back 40 degrees: the MFD, the SFD
// left of it, the blank SND position right of it, the OIS ON CENTER pushbuttons.
procedure lowerCentre(m: TMesh);
begin
  var f := lower;
  m.slab(PANEL, sw.aircraft.fa18_pit.wind([V2(LC_W, 0.14), V2(-LC_W, 0.14), V2(-LC_W, -0.15), V2(LC_W, -0.15)], false), [], f.o, f.ax, f.ay, 0.03);
  du(m, f, 0, -0.01, scr350.MFD, 9);
  var g := on(f);
  var su := -0.226;
  plate(m, f, -LC_W + 0.004, -0.146, -0.174, 0.136, 73);
  rbox(m, DU_BEZEL, g.atH(su, 0.05, 0.008), [0.048, 0.05, 0.008], 0.004, g.rot);
  readout(m, g.sub(0, 0, 0.016), su, 0.052, scr350.SFD);
  knob(m, g.sub(0, 0, 0.016), su + 0.038, 0.01, 0.0045, 74);
  for var k := 0 to 1 do pb(m, g, su - 0.015 + k * 0.03, -0.018, 0.0062, '', '');
  label350(m, g, su, -0.04, 0.06, 'CAPT OIS');
  pb(m, g, su, -0.058, 0.007, '', 'ON');
  label350(m, g, su, -0.075, 0.06, 'ON CENTER');
  plate(m, f, 0.174, -0.146, LC_W - 0.004, 0.136, 75);
  rbox(m, PANEL_DK, g.atH(-su, 0.05, 0.002), [0.048, 0.05, 0.002], 0.003, g.rot);
  label350(m, g, -su, -0.04, 0.06, 'F/O OIS');
  pb(m, g, -su, -0.058, 0.007, '', 'ON');
  label350(m, g, -su, -0.075, 0.06, 'ON CENTER');
  pb(m, g, -su, -0.11, 0.0062, '', '');
  label350(m, g, -su, -0.094, 0.06, 'DISPLAY CYCLE');
end;

// the knee box's profile at x: (d, h) from the panel's lip round under it
function kneeProf(x, d0, h0: Float): TVecArray;
begin
  var bk := wingBack(x);
  result := [V2(d0 + bk - 0.02, h0 + 0.005), V2(d0 + bk + 0.12, h0 + 0.002), V2(d0 + bk + 0.13, h0 - 0.012), V2(d0 + bk + 0.13, h0 - 0.08), V2(d0 + bk + 0.11, h0 - 0.095), V2(d0 + bk - 0.1, h0 - 0.095)];
end;
function kneeFace(const q: TVec): TVec; begin result := add(q, [0, 0.3, 0.8]); end;

// Under each pilot's DUs: the OIS table's housing, the pedal adjustment handle under it.
procedure kneeBoxes(m: TMesh);
begin
  var f := mip;
  var lip := f.at(0, MIP_BOT);
  var d0 := lip[2] + CG_D; var h0 := lip[1] + CG_H;
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    var xs: TVec := [];
    for var k := 0 to 12 do xs.Add(sx * (LC_W + 0.005 + ((0.8 - LC_W - 0.005) * k) / 12));
    var rows: TSPRows := [];
    for var x in xs do
    begin
      var pr := kneeProf(x, d0, h0);
      var row: TSPRow := [];
      for var k := 0 to pr.Length - 1 do row.Add(SP(P3(x, pr[k][0], pr[k][1]), [x, k * 0.05], 0));
      rows.Add(row);
    end;
    var s0 := m.count;
    m.grid(PANEL_DK, rows, false, false);
    faceTo(m, s0, kneeFace);
    var ends: TVec := [xs[0], xs[12]];
    for var x in ends do
    begin
      var ring: TVecArray := [];
      for var q in kneeProf(x, d0, h0) do ring.Add(P3(x, q[0], q[1]));
      var acc: TVec := [0.0, 0.0, 0.0];
      for var q in ring do acc := add(acc, q);
      var c := scale(acc, 1 / ring.Length);
      var nx := -sx;
      if Abs(x) > 0.5 then nx := sx;
      m.fan(PANEL_DK, c, ring, [nx, 0, 0]);
    end;
    var bk := wingBack(sx * 0.55);
    var face := TFace.Make(P3(sx * 0.55, d0 + bk + 0.131, h0 - 0.045), [1.0, 0.0, 0.0], YV);
    rbox(m, KNOB_DK, face.atH(0, 0.02, 0.002), [0.06, 0.004, 0.003], 0.002, Q_ID);
    var hx := sx * (LC_W + 0.06);
    var hb := P3(hx, d0 + 0.1, h0 - 0.14);
    m.tube(HANDLE, [hb, madd(hb, YV, -0.05)], lambda (t: Float): Float => 0.005, 8, true);
    rbox(m, HANDLE, madd(hb, YV, -0.055), [0.03, 0.008, 0.01], 0.005, Q_ID);
    var pf := TFace.Make(P3(hx, d0 + wingBack(hx) + 0.1315, h0 - 0.065), [1.0, 0.0, 0.0], YV);
    wordOn(m, pf, 0, 0, 0.004, 'FULL TO ADJUST PEDALS', PANEL_DK.col);
  end;
end;

procedure mainPanel(m: TMesh);
begin
  var f := mip;
  // The middle part: the inner DUs and the ECAM with the strips between.
  m.slab(PANEL, sw.aircraft.fa18_pit.wind(rrPanel(-WING_U, WING_U), false), [], f.o, f.ax, f.ay, 0.03);
  // The outer parts, turned in toward each pilot.
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    var w := wing(sx);
    var a: Float := 0; var c: Float := 0.445;
    if sx < 0 then begin a := -0.445; c := 0; end;
    m.slab(PANEL, sw.aircraft.fa18_pit.wind(rrPanel(a, c), false), [], w.o, w.ax, w.ay, 0.03);
  end;
  // The five upper DUs.
  du(m, f, -INNER_U, 0, scr350.PFD_ND_L, 1);
  du(m, f, 0, 0, scr350.ECAM, 2);
  du(m, f, INNER_U, 0, scr350.PFD_ND_R, 3);
  for var sx in sxs do
  begin
    var id := scr350.OIS_R;
    if sx < 0 then id := scr350.OIS_L;
    var w := wing(sx);
    du(m, w, sx * 0.18, 0, id, 5 + sx);
    lateralPanel(m, w, sx);
  end;
  centreStrips(m, f);
  lowerCentre(m);
  kneeBoxes(m);
end;

// ---------------------------------------------------------------- the glareshield

// An EFIS control panel: TAXI, the baro window and knob, the ten overlay
// pushbuttons round their legend window, the ND mode and range knobs, LS and
// VV; the F/O's is the mirror image.
procedure efisCp(m: TMesh; b: TBuilder; g: TFace; sx: Float);
begin
  var o := function (a: Float): Float begin result := sx * (0.386 - a); end;
  pb(m, g, o(0.014), 0.04, 0.005, '', '');
  word(m, g, o(0.014), 0.03, 0.0015, 'TAXI');
  var bid := scr350.BARO_R;
  if sx < 0 then bid := scr350.BARO_L;
  readout(m, g, o(0.034), 0.02, bid);
  // The baro knob (a mouse target: pulled, the QNH).
  var kk := TMesh.Create;
  knob(kk, g, o(0.034), -0.014, 0.0085, 90 + sx);
  var i := b.fixed('efis baro knob', G_ENGINE, kk);
  b.pieces[i].hotspot := hot(g.atH(o(0.034), -0.014, 0.012), 0.011, 'baro_qnh', JNull, JNull);
  word(m, g, o(0.034) - 0.016, -0.002, 0.0015, 'PUSH STD');
  word(m, g, o(0.034) + 0.014, -0.03, 0.0015, 'PULL QNH');
  var lv: TStrArray := ['LS', 'VV'];
  for var k := 0 to 1 do
  begin
    var u := o(0.012 + k * 0.02);
    pb(m, g, u, -0.044, 0.006, '', '');
    word(m, g, u, -0.034, 0.0021, lv[k]);
  end;
  // The overlay matrix: five pushbuttons above the legend window, five under it.
  var top: TStrArray := ['CSTR', 'WPT', 'VORD', 'NDB', 'ARPT'];
  var bot: TStrArray := ['VOR 1', 'WX', 'TERR', 'TRAF', 'VOR 2'];
  rbox(m, MASK, g.atH(sx * 0.282, 0.02, 0.0008), [0.077, 0.0115, 0.001], 0.0008, g.rot);
  for var k := 0 to 4 do
  begin
    var j := 4 - k;
    if sx < 0 then j := k;
    var u := sx * 0.282 + (k - 2) * 0.03;
    var ts, bs: String;
    if sx < 0 then begin ts := top[j]; bs := bot[j]; end else begin ts := top[4 - j]; bs := bot[4 - j]; end;
    wordOn(m, g, u, 0.026, 0.0026, ts, [0.01, 0.01, 0.01]);
    wordOn(m, g, u, 0.014, 0.0026, bs, [0.01, 0.01, 0.01]);
    var vs: TVec := [0.042, -0.002];
    for var v in vs do
    begin
      rbox(m, KEYM, g.atH(u, v, 0.0025), [0.0105, 0.006, 0.0025], 0.001, g.rot);
      var dn: Float := 1;
      if v > 0 then dn := -1;
      var ss: TVec := [-1.0, 1.0];
      for var s in ss do rbox(m, HP_INK, g.atH(u + s * 0.0022, v, 0.0051), [0.0028, 0.0005, 0.0002], 0.0001, qMul(g.rot, qRotZ(s * dn * 0.9)));
    end;
  end;
  // The ND mode and range knobs, their positions round them with a green LED at the selected one.
  var modes: TStrArray := ['LS', 'VOR', 'NAV', 'ARC', 'PLAN'];
  var ranges: TStrArray := ['ZOOM', '10', '20', '40', '80', '160', '320', '640'];
  for var kk2 := 0 to 1 do
  begin
    var u0 := sx * 0.322;
    var list := modes;
    if kk2 = 1 then
    begin
      u0 := sx * 0.232;
      list := ranges;
    end;
    var sel := 3;
    var u := u0;
    if sx > 0 then
    begin
      if kk2 = 0 then u := 0.232 else u := 0.322;
    end;
    var v := -0.034;
    m.lathe(KNOB_DK, g.at(u, v), g.n, [V2(0.0125, 0), V2(0.0125, 0.0018), V2(0, 0.0018)], 18, false);
    var n := list.Length;
    for var k := 0 to n - 1 do
    begin
      var a := -2.2 + (4.4 * k) / (n - 1);
      word(m, g, u + Sin(a) * 0.0215, v + Cos(a) * 0.0175, 0.0013, list[k]);
      var led: TMat;
      if (k = sel) and (kk2 = 0) then led := HP_GREEN_LENS else led := mt(mat.PLASTIC, 0.02, 0.02, 0.02);
      m.disc(led, g.atH(u + Sin(a) * 0.0145, v + Cos(a) * 0.0145, 0.0006), g.n, g.ay, 0.0011, 8);
    end;
    if kk2 = 0 then knob(m, g, u, v, 0.008, 92 + kk2 + sx)
    else
    begin
      // The range selector works the ND's range (plane.ndRange): a piece of
      // its own, turning a detent a notch, its pointer and the green LED
      // beside it at the selected range.
      var r := 0.008;
      var c := g.at(u, v);
      var km := TMesh.Create;
      km.lathe(KNOB_G.pat(pat.KNURL), c, g.n, [V2(r * 1.2, 0), V2(r * 1.2, r * 0.25), V2(r, r * 0.35), V2(r, r * 1.3), V2(r * 0.88, r * 1.45), V2(0, r * 1.48)], 18, false);
      rbox(km, mt(mat.PLASTIC, 0.05, 0.05, 0.055), madd(c, g.n, r * 1.48, g.ay, r * 0.45), [r * 0.09, r * 0.38, 0.0003], 0.0001, g.rot);
      km.disc(HP_GREEN_LENS, g.atH(u, v + 0.0145, 0.0009), g.n, g.ay, 0.0011, 8);
      var step := 4.4 / (n - 1);
      var pi_ := b.add('efis range selector', G_ENGINE, km, sw.airframe.Anim.hinge(TDrive.Make(Input.NdRange, -step).offset(2.2)), c, g.n, -1);
      b.pieces[pi_].hotspot := hot(scale(g.n, 0.008), 0.0105, JNull, JNull, Arr(['nd_range_up', 'nd_range_down']));
    end;
  end;
end;

// A knob of the FCU that is a mouse target of its own; `star`: the HDG knob's serrated bezel ring.
procedure fcuKnob(b: TBuilder; g: TFace; const name: String; u, v, r: Float; star: Boolean; h: Variant);
begin
  var k := TMesh.Create;
  var c := g.at(u, v);
  if star then
    for var i := 0 to 15 do
    begin
      var rot := qMul(g.rot, qRotZ((i / 16) * PI * 2));
      rbox(k, KNOB_G, add(madd(c, g.n, 0.0025), qRotate(rot, [0, r * 1.38, 0])), [0.0016, 0.0028, 0.0025], 0.0006, rot);
    end;
  k.lathe(KNOB_G.pat(pat.KNURL), c, g.n, [V2(r * 1.25, 0), V2(r * 1.25, r * 0.3), V2(r, r * 0.4), V2(r, r * 1.35), V2(r * 0.85, r * 1.5), V2(0, r * 1.52)], 20, false);
  var i := b.fixed(name, G_ENGINE, k);
  b.pieces[i].hotspot := h;
end;

// A square pushbutton of the FCU with its legend and the green light bar under it (a
// FCU_LIGHT quad, light < 0: none); a mouse target when `id` is given.
procedure fcuPb(m: TMesh; b: TBuilder; g: TFace; u, v: Float; const s: String; light: Integer; const id: String);
begin
  var k := TMesh.Create;
  var hw := 0.0085; var hh := 0.007;
  rbox(k, HP_BEZEL, g.atH(u, v, 0.0022), [hw + 0.0015, hh + 0.0015, 0.0022], 0.001, g.rot);
  rbox(k, KEYM, g.atH(u, v, 0.0045), [hw, hh, 0.0025], 0.0012, g.rot);
  rect(k, legendMat(CAP_PB, sid(s), KEYM.col), g.atH(u, v + 0.0018, 0.0072), g.ax, g.ay, hw * 0.9, 0.003);
  if light >= 0 then
  begin
    var lh := FCU_LIGHT_HALF;
    screenQuad(k, mt(mat.DISPLAY, 0, 0, 0).x(scr350.FCU_LIGHT + light), g.atH(u, v - 0.0035, 0.0072), g.ax, g.ay, lh[0], lh[1]);
  end;
  if id <> '' then
  begin
    var i := b.fixed('fcu button', G_ENGINE, k);
    b.pieces[i].hotspot := hot(g.atH(u, v, 0.0075), 0.0095, id, JNull, JNull);
  end
  else m.append(k);
end;

// The FCU: SPD/HDG, the AP block, ALT/V/S, left to right; knobs and buttons
// that work the autopilot are mouse targets of their own.
procedure fcu(m: TMesh; b: TBuilder; g: TFace);
begin
  // The SPD/HDG block.
  rbtn(m, g, -0.14, 0.04, 0.004);
  word(m, g, -0.14, 0.049, 0.0015, 'SPD MACH');
  rbtn(m, g, -0.088, 0.04, 0.004);
  word(m, g, -0.088, 0.049, 0.0015, 'TRUE MAG');
  readout(m, g, -0.112, 0.019, scr350.FCU_SPD_HDG);
  fcuKnob(b, g, 'fcu spd knob', -0.137, -0.017, 0.0105, false, hot(g.atH(-0.137, -0.017, 0.015), 0.0125, JNull, JNull, Arr(['ap_spd_up', 'ap_spd_down'])));
  fcuKnob(b, g, 'fcu hdg knob', -0.086, -0.017, 0.0105, true, hot(g.atH(-0.086, -0.017, 0.015), 0.0125, 'ap_hdg', JNull, Arr(['ap_hdg_right', 'ap_hdg_left'])));
  fcuPb(m, b, g, -0.086, -0.044, 'LOC', 3, 'ap_nav');
  // The middle: HDG V/S - TRK FPA, FD, AP1 AP2, A/THR.
  rbtn(m, g, 0, 0.04, 0.004);
  word(m, g, -0.02, 0.044, 0.0014, 'HDG V/S');
  word(m, g, 0.02, 0.044, 0.0014, 'TRK FPA');
  fcuPb(m, b, g, 0, 0.017, 'FD', 5, '');
  fcuPb(m, b, g, -0.0165, -0.011, 'AP1', 0, 'ap');
  fcuPb(m, b, g, 0.0165, -0.011, 'AP2', 1, 'ap');
  fcuPb(m, b, g, 0, -0.037, 'A/THR', 2, 'ap_at');
  // The ALT/VS block.
  rbtn(m, g, 0.074, 0.04, 0.004);
  word(m, g, 0.074, 0.049, 0.0015, 'METRIC');
  readout(m, g, 0.112, 0.019, scr350.FCU_ALT_VS);
  fcuKnob(b, g, 'fcu alt knob', 0.08, -0.017, 0.0105, false, hot(g.atH(0.08, -0.017, 0.015), 0.0125, JNull, JNull, Arr(['ap_alt_up', 'ap_alt_down'])));
  m.lathe(KNOB_DK, g.at(0.08, -0.017), g.n, [V2(0.017, 0), V2(0.017, 0.0022), V2(0, 0.0022)], 20, false);
  word(m, g, 0.08 - 0.018, -0.004, 0.0013, '100');
  word(m, g, 0.08 + 0.018, -0.004, 0.0013, '1000');
  fcuKnob(b, g, 'fcu vs knob', 0.14, -0.017, 0.0105, false, hot(g.atH(0.14, -0.017, 0.015), 0.0125, 'ap_vs', JNull, Arr(['ap_vs_up', 'ap_vs_down'])));
  word(m, g, 0.14 - 0.016, -0.002, 0.0015, 'UP');
  word(m, g, 0.14 - 0.016, -0.032, 0.0015, 'DN');
  fcuPb(m, b, g, 0.08, -0.044, 'ALT', -1, 'ap_alt');
  fcuPb(m, b, g, 0.14, -0.044, 'APPR', 4, 'ap_apr');
end;

function glarePt(x, t, wEnd: Float): TVec;
begin
  var h := GS_BOT + (gsTop(x) - GS_BOT) * t;
  result := P3(x, gsD(x, h), h);
end;
function glareLim(const q: TVec): Float; begin result := linX(q[2], q[1]) - 0.012; end;
function glareFaceDir(const q: TVec): TVec; begin result := add(q, [0, 0.2, 1]); end;

procedure glareshield(m: TMesh; b: TBuilder);
begin
  var wEnd := 0.975;
  // The face: from its foot to its top at each x.
  var s0 := m.count;
  m.patch(PANEL_DK, 120, 4, false, function (u, v: Float): TSP
    begin
      var x := (u * 2 - 1) * wEnd;
      result := SP(glarePt(x, v, wEnd), [x, v], 0);
    end);
  faceTo(m, s0, glareFaceDir);
  // The rolled lip along its top, and the coaming forward to the windshield's sill.
  var lip: TVecArray := [];
  for var k := 0 to 120 do lip.Add(add(glarePt((k / 60 - 1) * wEnd, 1, wEnd), [0, -0.002, 0.012]));
  m.tube(GLARE, lip, lambda (t: Float): Float => 0.012, 10, true);
  s0 := m.count;
  var ws1 := WINDSHIELD[1][0];
  m.patch(GLARE, 120, 12, false, function (u, v: Float): TSP
    begin
      var x := (u * 2 - 1) * wEnd;
      var a := add(glarePt(x, 1, wEnd), [0, 0.01, 0.004]);
      var sl := sill(x);
      var sd := sl[0]; var sh := sl[1];
      if Abs(x) > ws1 then sd := Max(sd, a[2] + CG_D - 0.25);
      var front := P3(x, sd + 0.015, sh - 0.012);
      // (a little fuller in the middle, over the FCU)
      var q := madd(lerp3(a, front, v), YV, 0.012 * Sin(v * PI));
      var l := glareLim(q);
      result := SP([clampF(q[0], -l, l), q[1], q[2]], [x, v], 0);
    end);
  faceTo(m, s0, upOf);
  // The underside, from the face's foot back to the panel's top.
  var f := mip;
  s0 := m.count;
  m.patch(PANEL_DK, 120, 2, false, function (u, v: Float): TSP
    begin
      var x := (u * 2 - 1) * wEnd;
      var a := glarePt(x, 0, wEnd);
      var top: TVec;
      if Abs(x) <= WING_U then top := f.atH(x, MIP_TOP, -0.004)
      else
      begin
        var w := wing(sgn(x));
        var sd := Min((Abs(x) - WING_U) / Cos(rad(WING_ANG)), 0.445);
        top := w.atH(sgn(x) * sd, MIP_TOP, -0.004);
      end;
      var q := lerp3(a, top, v);
      var l := glareLim(q);
      result := SP([clampF(q[0], -l, l), q[1], q[2]], [x, v], 0);
    end);
  faceTo(m, s0, downOf);
  // The ends, closed against the lining.
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    var x := sx * wEnd;
    var a := glarePt(x, 0, wEnd); var c := glarePt(x, 1, wEnd);
    var sl := sill(x);
    var sd := sl[0]; var sh := sl[1];
    sw.aircraft.fa18_pit.quadTo(m, PANEL_DK, [a, c, P3(x, Max(sd, c[2] + CG_D - 0.25) + 0.015, sh - 0.012), P3(x, a[2] + CG_D - 0.15, a[1] + CG_H - 0.03)], [0, a[1], a[2]]);
  end;
  // On the raised middle: the captain's EFIS CP, the FCU, the F/O's EFIS CP.
  var gm := gsMid;
  var hh := ((GS_TOP_MID - GS_BOT) * 0.5) / Cos(rad(GS_TILT));
  plate(m, gm, -0.168, -hh + 0.004, 0.168, hh - 0.006, 80);
  for var sx in sxs do
  begin
    var a: Float := 0.172; var c: Float := 0.386;
    if sx < 0 then begin a := -0.386; c := -0.172; end;
    plate(m, gm, a, -hh + 0.004, c, hh - 0.006, 81 + sx);
    efisCp(m, b, on(gm), sx);
  end;
  fcu(m, b, on(gm));
  // The lateral parts: MASTER WARN over MASTER CAUT, SIDESTICK PRIORITY,
  // CHRONO; over each OIS DU the LOUDSPEAKER knob and two pushbuttons.
  var gsd := gsSide;
  var hs := ((GS_TOP_SIDE - GS_BOT) * 0.5) / Cos(rad(GS_TILT));
  for var sx in sxs do
  begin
    var a: Float := 0.392; var c: Float := 0.575;
    if sx < 0 then begin a := -0.575; c := -0.392; end;
    plate(m, gsd, a, -hs + 0.004, c, hs - 0.005, 84 + sx);
    var g := on(gsd);
    var u := sx * 0.415;
    for var k := 0 to 1 do
    begin
      var st := CAP_WARN; var s2 := 'WARN';
      if k = 1 then begin st := CAP_CAUT; s2 := 'CAUT'; end;
      var v := 0.0125 - k * 0.0255;
      rbox(m, HP_BEZEL, g.atH(u, v, 0.003), [0.0125, 0.0115, 0.003], 0.001, g.rot);
      rbox(m, KEYM, g.atH(u, v, 0.006), [0.011, 0.01, 0.003], 0.001, g.rot);
      rect(m, legendMat(st, sid('MASTER'), KEYM.col), g.atH(u, v + 0.0045, 0.0092), g.ax, g.ay, 0.0095, 0.0038);
      rect(m, legendMat(st, sid(s2), KEYM.col), g.atH(u, v - 0.0045, 0.0092), g.ax, g.ay, 0.0095, 0.0038);
    end;
    // SIDESTICK PRIORITY: a dark lens.
    u := sx * 0.458;
    label350(m, g, u, 0.022, 0.032, 'SIDESTICK');
    label350(m, g, u, 0.016, 0.032, 'PRIORITY');
    rbox(m, HP_BEZEL, g.atH(u, -0.006, 0.003), [0.0115, 0.0105, 0.003], 0.001, g.rot);
    rbox(m, mt(mat.GLASS, 0.02, 0.02, 0.02), g.atH(u, -0.006, 0.0062), [0.0095, 0.0085, 0.0006], 0.0005, g.rot);
    u := sx * 0.5;
    label350(m, g, u, 0.016, 0.024, 'CHRONO');
    rbtn(m, g, u, -0.004, 0.0062);
    // A blank (the HUD control panel's place when the HUD is fitted).
    rbox(m, PANEL_DK, g.atH(sx * 0.545, 0, 0.0008), [0.022, 0.024, 0.0008], 0.002, g.rot);
    // Over the OIS DU: a PTT button with its light, LOUDSPEAKER, two pushbuttons.
    var gw := gsWing(sx);
    var a2: Float := 0; var c2: Float := 0.395;
    if sx < 0 then begin a2 := -0.395; c2 := 0; end;
    plate(m, gw, a2, -hs + 0.004, c2, hs - 0.005, 86 + sx);
    g := on(gw);
    rbtn(m, g, sx * 0.04, -0.002, 0.0055);
    rbox(m, HP_GREEN_LENS, g.atH(sx * 0.04, 0.016, 0.001), [0.003, 0.002, 0.001], 0.0005, g.rot);
    word(m, g, sx * 0.04, -0.018, 0.0022, 'PTT');
    knob(m, g, sx * 0.11, -0.004, 0.0072, 87 + sx);
    label350(m, g, sx * 0.11, 0.019, 0.06, 'LOUDSPEAKER');
    word(m, g, sx * 0.11 - 0.017, -0.02, 0.0021, 'OFF');
    word(m, g, sx * 0.11 + 0.017, -0.02, 0.0021, 'MAX');
    pb(m, g, sx * 0.18, -0.002, 0.008, '', '');
    pb(m, g, sx * 0.215, -0.002, 0.008, '', '');
    label350(m, g, sx * 0.18, 0.017, 0.03, 'ATC MSG');
  end;
end;

// ---------------------------------------------------------------- the pedestal

// One block of the pedestal's body between x0 and x1: its sides and its top
// along the profile `prof` (drawing d, h from the floor forward round to the floor aft).
procedure prism(m: TMesh; mm: TMat; x0, x1: Float; const prof: TVecArray);
begin
  var c: TVec := [0.0, 0.0];
  for var q in prof do c := [c[0] + q[0] / prof.Length, c[1] + q[1] / prof.Length];
  var ends: TVecArray := [V2(x0, -1), V2(x1, 1)];
  for var e in ends do
  begin
    var ring: TVecArray := [];
    for var q in prof do ring.Add(P3(e[0], q[0], q[1]));
    m.fan(mm, P3(e[0], c[0], c[1]), ring, [e[1], 0, 0]);
  end;
  var xm := (x0 + x1) * 0.5;
  for var k := 0 to prof.Length - 2 do
  begin
    var d0 := prof[k][0]; var h0 := prof[k][1]; var d1 := prof[k + 1][0]; var h1 := prof[k + 1][1];
    var mid := P3(xm, (d0 + d1) * 0.5, (h0 + h1) * 0.5);
    sw.aircraft.fa18_pit.quadTo(m, mm, [P3(x0, d0, h0), P3(x1, d0, h0), P3(x1, d1, h1), P3(x0, d1, h1)], madd(mid, sw.math.sub(mid, P3(xm, c[0], c[1])), 4));
  end;
end;
// Looking down on the pedestal: u across (right), v forward, its face at the top.
function pedFace: TFace; begin result := TFace.Make(P3(0, 0, PED_TOP), [1.0, 0.0, 0.0], [0.0, 0.0, -1.0]); end;
// v on the pedestal's face (whose origin is at station 0) of a station d.
function pedV(d: Float): Float; begin result := -d; end;
// Where the levers on the pedestal are: the speed brake (x), the flaps (x),
// the station both pivot under, half their travel; the park brake; the pitch trim.
function SPD_X: Float; begin result := -0.215; end;
function FLAP_X: Float; begin result := 0.172; end;
function LEVER_D: Float; begin result := 3.075; end;
function LEVER_SWEEP: Float; begin result := 0.055; end;
function PB_X: Float; begin result := -0.215; end;
function PB_D: Float; begin result := 3.3; end;
function TRIM_X: Float; begin result := 0.04; end;
function TRIM_D: Float; begin result := 3.215; end;
// The ENG MASTER levers (x either side) and the station of the ENG START panel's middle.
function ENG_X: Float; begin result := 0.04; end;
function ENG_D: Float; begin result := 2.808; end;

// A KCCU: its keyboard (function keys, the alphabet, numbers), the trackball
// under its grey palm-rest dome at the outboard aft corner.
procedure kccu(m: TMesh; sx: Float);
begin
  var pr := PED_ROWS;
  var r0 := pr[0]; var r1 := pr[1];
  var a := 0.078; var c := PED_W - 0.004;
  if sx < 0 then begin a := -PED_W + 0.004; c := -0.078; end;
  // Tilted toward its pilot a little, front edge low.
  var t := qRotX(-0.08);
  var kf := TFace.Create(P3((a + c) * 0.5, (r0 + r1) * 0.5, PED_TOP + 0.01), qRotate(t, [1.0, 0.0, 0.0]), qRotate(t, [0.0, 0.0, -1.0]));
  var hw := (c - a) * 0.5; var hl := (r1 - r0) * 0.5 - 0.004;
  rbox(m, PANEL_DK, kf.atH(0, 0, -0.012), [hw, hl, 0.014], 0.004, kf.rot);
  plate(m, kf, -hw, -hl, hw, hl, 120 + sx);
  var g := on(kf);
  var fk: TStrArray := ['MFD', 'ND', 'OIS', 'MAILBOX', 'DIR', 'PERF', 'INIT', 'DATA'];
  for var i := 0 to fk.Length - 1 do key(m, g, -hw + 0.03 + (i mod 4) * 0.036, hl - 0.016 - (i div 4) * 0.018, 0.016, 0.0065, fk[i]);
  var qw := 'QWERTYUIOPASDFGHJKLZXCVBNM';
  var rs: TIntArray := [0, 10, 19, 26];
  for var r := 0 to 2 do
    for var i := 0 to rs[r + 1] - rs[r] - 1 do
      key(m, g, -hw + 0.012 + r * 0.004 + i * 0.0135, hl - 0.06 - r * 0.0145, 0.0058, 0.006, Copy(qw, rs[r] + i + 1, 1));
  key(m, g, -hw + 0.06, hl - 0.104, 0.03, 0.0058, 'SP');
  var nk: TStrArray := ['1', '2', '3', '4', '5', '6', '7', '8', '9', '.', '0', '+/-'];
  for var k := 0 to nk.Length - 1 do key(m, g, -hw + 0.15 + (k mod 3) * 0.013, hl - 0.06 - (k div 3) * 0.0145, 0.0055, 0.006, nk[k]);
  // The palm rest over the trackball, the scroll wheel and the validation keys.
  var du_ := sx * (hw - 0.04);
  var dv := -hl + 0.05;
  m.dome(mt(mat.PLASTIC, 0.3, 0.33, 0.37), g.at(du_, dv), g.n, 0.038, 0.034, 20, 0);
  m.lathe(mt(mat.PLASTIC, 0.1, 0.11, 0.12).pat(pat.KNURL), madd(g.at(du_ - sx * 0.05, dv), g.ax, -sx * 0.004), g.ax, [V2(0, -0.004), V2(0.008, -0.004), V2(0.008, 0.004), V2(0, 0.004)], 14, false);
  key(m, g, du_ - sx * 0.05, dv + 0.022, 0.01, 0.006, '');
  key(m, g, du_ - sx * 0.05, dv - 0.022, 0.01, 0.006, '');
end;

// The thrust quadrant between the KCCUs: a cover curved about the levers'
// pivot with a slot for each, the detents printed along the sides.
procedure thrustQuadrant(m: TMesh);
var
  piv: TVec;

  function awayFromPiv(const q: TVec): TVec;
  begin
    result := add(q, sw.math.sub(q, piv));
  end;

begin
  var tp := THR_PIVOT;
  piv := P3(0, tp[0], tp[1]);
  var qr := 0.088; var qw := 0.074;
  var pv := piv;
  var s0 := m.count;
  m.patch(PANEL_DK, 18, 6, false, function (u, v: Float): TSP
    begin
      var a := (u - 0.5) * 1.9;
      var x := (v - 0.5) * 2 * qw;
      result := SP(add(pv, [x, Cos(a) * qr, Sin(a) * qr]), [x, a], 0);
    end);
  faceTo(m, s0, awayFromPiv);
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    var ring: TVecArray := [];
    for var k := 0 to 18 do
    begin
      var a := (k / 18 - 0.5) * 1.9;
      ring.Add(add(piv, [sx * qw, Cos(a) * qr, Sin(a) * qr]));
    end;
    ring.Add(v3(sx * qw, by(PED_TOP) - 0.004, piv[2] + 0.075));
    ring.Add(v3(sx * qw, by(PED_TOP) - 0.004, piv[2] - 0.075));
    m.fan(PANEL_DK, [sx * qw, by(PED_TOP) + 0.02, piv[2]], ring, [sx, 0, 0]);
    // The detents, printed along the side: TOGA, FLX MCT, CL, IDLE, REV.
    var side := TFace.Make([sx * (qw + 0.0005), piv[1], piv[2]], [0, 0, -sx], YV);
    var dn: TStrArray := ['TOGA', 'FLX MCT', 'CL', 'IDLE', 'REV'];
    var da: TVec := [-0.66, -0.46, -0.2, 0.14, 0.45];
    for var k := 0 to 4 do
    begin
      var a := da[k];
      var q: TVec := [-Sin(a) * (qr - 0.012), Cos(a) * (qr - 0.012)];
      var qu := q[0];
      if sx > 0 then qu := -q[0];
      wordOn(m, side, qu, q[1] - 0.003, 0.004, dn[k], PANEL_DK.col);
    end;
  end;
  for var x in THR_X do
  begin
    var ring: TVecArray := [];
    for var k := 0 to 16 do
    begin
      var a := (k / 16 - 0.5) * 1.5;
      ring.Add(add(piv, [x, Cos(a) * (qr + 0.0008), Sin(a) * (qr + 0.0008)]));
    end;
    m.tube(MASK, ring, lambda (t: Float): Float => 0.005, 6, true);
  end;
end;

// A radio management panel: its display (a `screen` id), line keys either
// side, the keypad, the volume knobs.
procedure rmp(m: TMesh; f: TFace; u0, v0, u1, v1: Float; id: Integer; seed: Float);
begin
  plate(m, f, u0, v0, u1, v1, seed);
  var g := on(f);
  var cu := (u0 + u1) * 0.5;
  var top := v1 - 0.032;
  readout(m, g, cu, top, id);
  var ss: TVec := [-1.0, 1.0];
  for var s in ss do for var k := 0 to 2 do key(m, g, cu + s * 0.052, top + 0.013 - k * 0.013, 0.0055, 0.0045, '');
  var keys: TStrArray := ['VHF1', 'VHF2', 'VHF3', 'HF1', 'HF2', 'TEL', 'INT', 'CAB', 'PA', 'NAV', 'XFR', 'CLR'];
  var rows := Max(Floor((top - 0.03 - (v0 + 0.012)) / 0.016), 1);
  for var k := 0 to Min(rows * 4, keys.Length) - 1 do key(m, g, cu - 0.045 + (k mod 4) * 0.03, top - 0.034 - (k div 4) * 0.016, 0.011, 0.0055, keys[k]);
  if v1 - v0 > 0.18 then for var k := 0 to 4 do knob(m, g, cu - 0.048 + k * 0.024, v0 + 0.016, 0.0048, seed + k);
end;

// The ENG START panel (the levers and the selector are pieces of their own)
// and the ECAM control panel aft of it.
procedure engStart(m: TMesh; f, g: TFace);
begin
  var pr := PED_ROWS;
  var r1 := pr[1]; var r2 := pr[2];
  plate(m, f, -0.102, pedV(ENG_D) - 0.024, 0.102, pedV(r1) - 0.004, 102);
  label350(m, g, 0, pedV(r1) - 0.011, 0.07, 'ENG START');
  var nums: TStrArray := ['1', '2'];
  var fl: TStrArray := ['FIRE', 'FAULT'];
  for var k := 0 to 1 do
  begin
    var sx: Float := -1;
    if k = 1 then sx := 1;
    var u := sx * ENG_X;
    rbox(m, MASK, g.atH(u, pedV(ENG_D), 0.0004), [0.0055, 0.02, 0.0012], 0.002, g.rot);
    word(m, g, u + sx * 0.02, pedV(ENG_D) + 0.014, 0.0022, 'ON');
    word(m, g, u + sx * 0.02, pedV(ENG_D) - 0.014, 0.0022, 'OFF');
    word(m, g, u - sx * 0.024, pedV(ENG_D) + 0.006, 0.0045, nums[k]);
    for var j := 0 to 1 do
    begin
      var v := pedV(ENG_D) + 0.01 - j * 0.02;
      rbox(m, HP_BEZEL, g.atH(u + sx * 0.048, v, 0.002), [0.0085, 0.0065, 0.002], 0.001, g.rot);
      rect(m, legendMat(CAP_PB, sid(fl[j]), KEYM.col), g.atH(u + sx * 0.048, v, 0.0042), g.ax, g.ay, 0.0075, 0.003);
    end;
  end;
  // The ENG MODE selector's positions.
  var mu: Float := 0;
  var mv := pedV(ENG_D) - 0.002;
  m.lathe(KNOB_G, g.at(mu, mv), g.n, [V2(0.013, 0), V2(0.013, 0.003), V2(0, 0.0034)], 18, false);
  var mn: TStrArray := ['CRANK', 'NORM', 'IGN START'];
  var ma: TVec := [-0.785, 0, 0.785];
  for var k := 0 to 2 do word(m, g, mu + Sin(ma[k]) * 0.026, mv + Cos(ma[k]) * 0.021, 0.0022, mn[k]);
  label350(m, g, 0, mv - 0.02, 0.04, 'MODE');
  // The ECP: two rows of page keys, the check keys and scroll wheels, the SD page and VIDEO knobs.
  plate(m, f, -0.102, pedV(r2) + 0.004, 0.102, pedV(ENG_D) - 0.028, 103);
  var top := pedV(ENG_D) - 0.04;
  var pk0: TStrArray := ['ENG', 'APU', 'BLEED', 'COND', 'PRESS', 'ELEC AC'];
  var pk1: TStrArray := ['ELEC DC', 'FUEL', 'HYD', 'WHEEL', 'F/CTL', 'DOOR'];
  var pk: array of TStrArray := [pk0, pk1];
  for var r := 0 to 1 do for var i := 0 to 5 do key(m, g, -0.075 + i * 0.03, top - r * 0.016, 0.012, 0.0058, pk[r][i]);
  var ck: TStrArray := ['STS', 'C/B', 'MORE', 'RCL', 'T.O CONFIG', 'CLR'];
  for var i := 0 to 5 do key(m, g, -0.075 + i * 0.03, top - 0.036, 0.012, 0.0058, ck[i]);
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    var u := sx * 0.072;
    rbox(m, MASK, g.atH(u, top - 0.062, 0.0004), [0.01, 0.006, 0.0014], 0.003, g.rot);
    m.lathe(KNOB_DK.pat(pat.KNURL), g.at(u - 0.006, top - 0.062), g.ax, [V2(0, 0), V2(0.0055, 0), V2(0.0055, 0.012), V2(0, 0.012)], 14, false);
    key(m, g, u - sx * 0.026, top - 0.062, 0.008, 0.0058, 'CHECK');
  end;
  knob(m, g, -0.012, top - 0.062, 0.006, 104);
  knob(m, g, 0.016, top - 0.062, 0.006, 105);
  word(m, g, 0.016, top - 0.075, 0.0021, 'VIDEO');
  rbox(m, REDM, g.atH(0.04, top - 0.008, 0.003), [0.006, 0.0045, 0.003], 0.001, g.rot);
end;

procedure pedestal(m: TMesh);
begin
  var pr := PED_ROWS;
  var r0 := pr[0]; var r1 := pr[1]; var r2 := pr[2]; var r3 := pr[3]; var r4 := pr[4];
  prism(m, PANEL_DK, -PED_W, PED_W, [V2(r0, FL), V2(r0, PED_TOP - 0.004), V2(r4, PED_TOP - 0.004), V2(r4 + 0.02, PED_TOP - 0.03), V2(r4 + 0.02, FL)]);
  var f := pedFace;
  var g := on(f);
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do kccu(m, sx);
  thrustQuadrant(m);
  // Row 2: RMP 1, ENG START over the ECP, RMP 2.
  for var sx in sxs do
  begin
    var a := 0.106; var c := PED_W - 0.004; var id := scr350.RMP_2;
    if sx < 0 then begin a := -PED_W + 0.004; c := -0.106; id := scr350.RMP_1; end;
    rmp(m, f, a, pedV(r2) + 0.004, c, pedV(r1) - 0.004, id, 100 + sx);
  end;
  engStart(m, f, g);
  // Row 3: the SPEED BRAKE lever's panel, TCAS, the FLAPS lever's panel.
  plate(m, f, -PED_W + 0.004, pedV(r3) + 0.004, -0.106, pedV(r2) - 0.004, 104);
  var cs := (-PED_W - 0.106) * 0.5;
  label350(m, g, cs - 0.03, pedV(r2) - 0.04, 0.05, 'SPEED');
  label350(m, g, cs - 0.03, pedV(r2) - 0.048, 0.05, 'BRAKE');
  rbox(m, MASK, g.atH(SPD_X, pedV(LEVER_D), 0.0002), [0.0045, 0.07, 0.0012], 0.002, g.rot);
  var sb: TStrArray := ['RET', '1/2', 'FULL'];
  for var k := 0 to 2 do word(m, g, SPD_X + 0.024, pedV(LEVER_D) + 0.055 - k * 0.055, 0.0026, sb[k]);
  pb(m, g, cs - 0.03, pedV(r3) + 0.03, 0.008, '', '');
  label350(m, g, cs - 0.03, pedV(r3) + 0.046, 0.04, 'EMER DES');
  plate(m, f, -0.102, pedV(r3) + 0.004, 0.102, pedV(r2) - 0.004, 105);
  label350(m, g, 0, pedV(r2) - 0.01, 0.08, 'TCAS');
  for var k := 0 to 1 do
  begin
    var s: Float := -1;
    if k = 1 then s := 1;
    for var j := 0 to 2 do knob(m, g, s * 0.07, pedV(r2) - 0.035 - j * 0.048, 0.0068, 106 + k * 3 + j);
    for var j := 0 to 3 do
    begin
      var bt := '';
      if (j = 1) or (j = 2) then bt := 'ON';
      pb(m, g, s * 0.03, pedV(r2) - 0.032 - j * 0.036, 0.008, '', bt);
    end;
  end;
  plate(m, f, 0.106, pedV(r3) + 0.004, PED_W - 0.004, pedV(r2) - 0.004, 107);
  var cf := (PED_W + 0.106) * 0.5;
  label350(m, g, cf + 0.035, pedV(r2) - 0.012, 0.05, 'FLAPS');
  rbox(m, MASK, g.atH(FLAP_X, pedV(LEVER_D), 0.0002), [0.0045, 0.07, 0.0012], 0.002, g.rot);
  var fls: TStrArray := ['0', '1', '2', '3', 'FULL'];
  for var k := 0 to 4 do
  begin
    var v := pedV(LEVER_D) + LEVER_SWEEP - k * LEVER_SWEEP * 0.5;
    word(m, g, FLAP_X + 0.03, v, 0.0034, fls[k]);
    rbox(m, HP_INK, g.atH(FLAP_X + 0.012, v, 0.0003), [0.006, 0.0005, 0.0003], 0.0001, g.rot);
  end;
  // Row 4, left: PARK BRK, L/G GRVTY EXTN under its striped guard, CKPT LT,
  // the rudder trim knob and RESET, the door control, the XWB badge.
  plate(m, f, -PED_W + 0.004, pedV(r4) + 0.004, -0.004, pedV(r3) - 0.004, 110);
  label350(m, g, PB_X, pedV(PB_D) + 0.03, 0.05, 'PARK BRK');
  word(m, g, PB_X - 0.0135, pedV(PB_D) - 0.026, 0.0024, 'PULL');
  word(m, g, PB_X + 0.0135, pedV(PB_D) - 0.026, 0.0024, 'TURN');
  ampersand(m, g, PB_X, pedV(PB_D) - 0.026, 0.0024);
  m.lathe(MASK, g.at(PB_X, pedV(PB_D)), g.n, [V2(0.02, 0), V2(0.02, 0.0012), V2(0, 0.0012)], 20, false);
  var gu := -0.205;
  label350(m, g, gu, pedV(r3) - 0.08, 0.05, 'L/G GRVTY EXTN');
  pb(m, g, gu, pedV(r3) - 0.11, 0.011, '', '');
  rbox(m, sw.aircraft.fa18_pit.stripes(0.006, false), g.atH(gu, pedV(r3) - 0.11, 0.016), [0.016, 0.019, 0.002], 0.0015, g.rot);
  label350(m, g, -0.15, pedV(r3) - 0.02, 0.06, 'CKPT LT');
  for var k := 0 to 3 do knob(m, g, -0.19 + k * 0.032, pedV(r3) - 0.042, 0.0065, 111 + k);
  m.lathe(mt(mat.PLASTIC, 0.06, 0.1, 0.3), g.at(-0.065, pedV(r3) - 0.055), g.n, [V2(0.02, 0), V2(0.02, 0.0012), V2(0, 0.0015)], 24, false);
  rect(m, legendMat(style.TEXT, sid('XWB'), [0.06, 0.1, 0.3]), g.atH(-0.065, pedV(r3) - 0.055, 0.0016), g.ax, g.ay, 0.012, 0.005);
  label350(m, g, -0.12, pedV(r4) + 0.075, 0.06, 'RUD TRIM');
  selector(m, g, -0.12, pedV(r4) + 0.048, 0.0095, 0);
  word(m, g, -0.142, pedV(r4) + 0.06, 0.002, 'L');
  word(m, g, -0.098, pedV(r4) + 0.06, 0.002, 'R');
  pb(m, g, -0.075, pedV(r4) + 0.048, 0.0075, '', '');
  word(m, g, -0.075, pedV(r4) + 0.063, 0.002, 'RESET');
  pb(m, g, -0.205, pedV(r4) + 0.03, 0.0085, '', '');
  label350(m, g, -0.205, pedV(r4) + 0.047, 0.05, 'CKPT DOOR');
  // Row 4, right: the pitch trim switch's panel aft of the flaps lever, RMP 3.
  plate(m, f, 0.004, pedV(r4) + 0.004, PED_W - 0.004, pedV(r3) - 0.004, 112);
  label350(m, g, TRIM_X, pedV(TRIM_D) + 0.026, 0.05, 'PITCH TRIM');
  word(m, g, TRIM_X + 0.022, pedV(TRIM_D) + 0.012, 0.002, 'NOSE DN');
  word(m, g, TRIM_X + 0.022, pedV(TRIM_D) - 0.012, 0.002, 'NOSE UP');
  guard(m, g, TRIM_X, pedV(TRIM_D), 0.01, false);
  rmp(m, f, 0.09, pedV(r4) + 0.008, PED_W - 0.008, pedV(r3) - 0.07, scr350.RMP_3, 113);
  // The hand microphone in its cradle across the aft end.
  var hc := P3(0, r4 - 0.035, PED_TOP + 0.012);
  rbox(m, HANDLE, hc, [0.11, 0.012, 0.022], 0.01, Q_ID);
  rbox(m, HANDLE, add(hc, [-0.09, 0.012, 0]), [0.025, 0.01, 0.022], 0.008, Q_ID);
  var coil: TVecArray := [];
  for var k := 0 to 40 do
  begin
    var t := k / 40;
    coil.Add(add(hc, [0.11 + 0.02 * Sin(t * 30), -0.02 - 0.02 * Cos(t * 30), t * 0.06]));
  end;
  m.tube(HANDLE, coil, lambda (t: Float): Float => 0.0025, 6, false);
end;

// ---------------------------------------------------------------- the overhead panel

// The exterior lights' toggles along the front strip, and where they are.
function EXT_LT: TStrArray; begin result := ['STROBE', 'BEACON', 'WING', 'NAV', 'LOGO', 'RWY TURN OFF', 'LAND', 'NOSE']; end;
function EXT_U0: Float; begin result := -0.415; end;
function EXT_DU: Float; begin result := 0.0645; end;
// BAT 1 and BAT 2 on the ELEC panel's last row (u, and v on the middle face).
function BAT_U: TVec; begin result := [-0.11, 0.11]; end;
function batV: Float;
begin
  var l: Float;
  ohFace(1, l);
  var va := -l + 0.004; var vb := l - 0.004;
  var p0 := va + (vb - va) * 0.58; var p1 := vb;
  var rh := (p1 - 0.009 - p0) / 4;
  result := p0 + rh * 0.5 - 0.002;
end;

function toLin(const a, c: TVec): TVecArray;
begin
  result := [a, c, v3(c[0], linTop(c[2], c[0]) + 0.02, c[2]), v3(a[0], linTop(a[2], a[0]) + 0.02, a[2])];
end;

// one entry of a column of overhead panels: [from, to, title, rows]
type TOhPanel = record
  a, c: Float;
  t: String;
  rows: TPanelRows;
end;
function ohp(a, c: Float; const t: String; const rows: TPanelRows): TOhPanel;
begin
  result.a := a; result.c := c; result.t := t; result.rows := rows;
end;
function R1(const items: TStrArray): TPanelRows; begin result := [prow('', items)]; end;
function R2(const a, b: TStrArray): TPanelRows; begin result := [prow('', a), prow('', b)]; end;

procedure overhead(m: TMesh);
begin
  var ow := OH_W;
  // The box: its three faces, the sides up to the lining, the front end.
  var sxs: TVec := [-1.0, 1.0];
  for var k := 0 to 2 do
  begin
    var l: Float;
    var f := ohFace(k, l);
    var w := ow[k];
    rbox(m, PANEL_DK, f.atH(0, 0, -0.01), [w, l, 0.01], 0.003, f.rot);
    for var sx in sxs do
    begin
      var a := f.at(sx * w, -l); var c := f.at(sx * w, l);
      var ta := linTop(a[2], a[0]) + 0.02; var tc := linTop(c[2], c[0]) + 0.02;
      sw.aircraft.fa18_pit.quadTo(m, PANEL_DK, [a, c, v3(a[0], tc, c[2]), v3(a[0], ta, a[2])], [0, a[1], a[2]]);
    end;
  end;
  begin
    var l: Float;
    var f := ohFace(0, l);
    sw.aircraft.fa18_pit.quadTo(m, PANEL_DK, toLin(f.at(-ow[0], -l), f.at(ow[0], -l)), EYE);
    for var k := 0 to 1 do
    begin
      var l0: Float;
      var f0 := ohFace(k, l0);
      for var sx in sxs do
      begin
        var a := f0.at(sx * ow[k], l0);
        sw.aircraft.fa18_pit.quadTo(m, PANEL_DK, toLin(a, [sx * ow[k + 1], a[1], a[2]]), EYE);
      end;
    end;
    var l2: Float;
    var f2 := ohFace(2, l2);
    sw.aircraft.fa18_pit.quadTo(m, PANEL_DK, toLin(f2.at(-ow[2], l2), f2.at(ow[2], l2)), madd(EYE, ZV, 3));
  end;
  // The sloping front: EXT LT (the LAND toggle is a piece of its own), SIGNS,
  // EMER EXIT LT and INT LT.
  var l: Float;
  var f := ohFace(0, l);
  var g := on(f);
  var v0 := -l + 0.006; var v1 := l - 0.004;
  plate(m, f, -0.445, v0, 0.095, v1, 130);
  title(m, g, -0.175, v1 - 0.008, 0.1, 'EXT LT');
  var ext := EXT_LT;
  for var i := 0 to ext.Length - 1 do
  begin
    var s := ext[i];
    var u := EXT_U0 + i * EXT_DU;
    label350(m, g, u, 0.03, EXT_DU * 0.95, s);
    if s <> 'LAND' then tgl350(m, g, u, 0.004, true);
    var onw := 'ON';
    if s = 'STROBE' then onw := 'AUTO';
    word(m, g, u + 0.016, 0.01, 0.0021, onw);
    word(m, g, u + 0.016, -0.01, 0.0021, 'OFF');
  end;
  plate(m, f, 0.099, v0, 0.3, v1, 131);
  title(m, g, 0.2, v1 - 0.008, 0.1, 'SIGNS');
  var signs: TStrArray := ['SEAT BELTS', 'NO MOBILE', 'EMER EXIT LT'];
  for var k := 0 to 2 do
  begin
    var u := 0.13 + k * 0.068;
    label350(m, g, u, 0.03, 0.064, signs[k]);
    tgl350(m, g, u, 0.004, true);
  end;
  plate(m, f, 0.304, v0, 0.445, v1, 132);
  title(m, g, 0.375, v1 - 0.008, 0.1, 'INT LT');
  var intl: TStrArray := ['OVHD INTEG LT', 'ANN LT', 'DOME'];
  for var k := 0 to 2 do
  begin
    var u := 0.33 + k * 0.045;
    label350(m, g, u, 0.03, 0.044, intl[k]);
    if k = 0 then knob(m, g, u, 0.002, 0.007, 133)
    else tgl350(m, g, u, 0.004, true);
  end;

  // The systems: three columns (seen from the seats u is to the right, v aft).
  f := ohFace(1, l);
  g := on(f);
  var va := -l + 0.004; var vb := l - 0.004;
  var vr := function (a, c: Float): TVec begin result := [va + (vb - va) * a, va + (vb - va) * c]; end;
  var cl: TVec := [-0.48, -0.17]; var cm: TVec := [-0.16, 0.16]; var cr: TVec := [0.17, 0.48];
  var left: array of TOhPanel := [
    ohp(0.0, 0.12, 'WIPER', R1(['*WIPER', '-', '@RAIN RPLNT'])),
    ohp(0.12, 0.25, 'CALLS', R1(['MECH', 'ALL', 'FWD', 'AFT', 'EMER/ON'])),
    ohp(0.25, 0.37, 'OXYGEN', R1(['CREW SUPPLY/ON', '-', 'PAX SYS/ON'])),
    ohp(0.37, 0.47, 'RCDR', R1(['RCDR GND CTL/ON', '-', 'CVR TEST/ON'])),
    ohp(0.47, 0.58, 'EVAC', R1(['COMMAND/ON', '-', 'HORN SHUT OFF/ON'])),
    ohp(0.58, 0.8, 'F/CTL', R2(['PRIM 1', 'PRIM 2', 'PRIM 3'], ['SEC 1', 'SEC 2', 'SEC 3'])),
    ohp(0.8, 1.0, 'ADIRS', R2(['IR 1', 'IR 3', 'IR 2'], ['*IR 1', '*IR 3', '*IR 2']))];
  for var k := 0 to left.Length - 1 do
  begin
    var pp := vr(left[k].a, left[k].c);
    panel350(m, f, cl[0], pp[0], cl[1], pp[1], 140 + k, left[k].t, left[k].rows);
  end;
  var right: array of TOhPanel := [
    ohp(0.0, 0.12, 'WIPER', R1(['@RAIN RPLNT', '-', '*WIPER'])),
    ohp(0.12, 0.26, 'CARGO SMOKE', R1(['FWD/ON', 'AFT/ON', '!DISCH'])),
    ohp(0.26, 0.42, 'CARGO AIR COND', R1(['@FWD', '@BULK', 'HOT AIR'])),
    ohp(0.42, 0.54, 'FUEL', R1(['JETTISON/ON', '-', 'ARM/ON'])),
    ohp(0.54, 0.7, 'ELEC PUMPS', [prow('GREEN', ['A/ON', 'B/ON']), prow('YELLOW', ['A/ON', 'B/ON'])]),
    ohp(0.7, 0.82, '', R1(['', '', ''])),
    ohp(0.82, 1.0, 'SURV', R1(['XPDR', 'TCAS', 'WXR']))];
  for var k := 0 to right.Length - 1 do
  begin
    var pp := vr(right[k].a, right[k].c);
    panel350(m, f, cr[0], pp[0], cr[1], pp[1], 150 + k, right[k].t, right[k].rows);
  end;
  // The middle column, forward to aft: APU, ANTI ICE, CABIN PRESS, AIR, FUEL, ELEC.
  var pp := vr(0, 0.1);
  var p0 := pp[0]; var p1 := pp[1];
  panel350(m, f, cm[0], p0, -0.004, p1, 160, 'APU', R1(['MASTER SW/ON', 'START/AVAIL']));
  panel350(m, f, 0.004, p0, cm[1], p1, 161, 'ANTI ICE', R1(['WING/ON', 'ENG 1/ON', 'ENG 2/ON']));
  pp := vr(0.1, 0.21); p0 := pp[0]; p1 := pp[1];
  panel350(m, f, cm[0], p0, cm[1], p1, 162, 'CABIN PRESS', R1(['*CABIN ALT MODE', '@CABIN ALT TRGT', '-', 'DITCHING/ON']));
  pp := vr(0.21, 0.39); p0 := pp[0]; p1 := pp[1];
  panel350(m, f, cm[0], p0, cm[1], p1, 163, 'AIR', [prow('', ['@CKPT', '@CABIN', '@FLOW']), prow('', ['PACK 1', '-', 'PACK 2']), prow('', ['ENG 1 BLEED', 'APU BLEED/ON', 'X BLEED', 'ENG 2 BLEED'])]);
  var rh := (p1 - 0.009 - p0) / 3;
  mimic(m, g, [-0.13, p0 + rh * 0.5 + 0.01], [0.13, p0 + rh * 0.5 + 0.01]);
  mimic(m, g, [-0.1, p0 + rh * 1.5 - 0.002], [-0.1, p0 + rh * 0.5 + 0.01]);
  mimic(m, g, [0.1, p0 + rh * 1.5 - 0.002], [0.1, p0 + rh * 0.5 + 0.01]);
  pp := vr(0.39, 0.58); p0 := pp[0]; p1 := pp[1];
  panel350(m, f, cm[0], p0, cm[1], p1, 164, 'FUEL', R2(['L TK MAIN', 'L TK STBY', 'CTR TK L', 'CTR TK R', 'R TK STBY', 'R TK MAIN'], ['ENG 1 X FEED/ON', '-', 'ENG 2 X FEED/ON']));
  rh := (p1 - 0.009 - p0) / 2;
  mimic(m, g, [-0.14, p0 + rh - 0.004], [0.14, p0 + rh - 0.004]);
  pp := vr(0.58, 1.0); p0 := pp[0]; p1 := pp[1];
  panel350(m, f, cm[0], p0, cm[1], p1, 165, 'ELEC', [
    prow('', ['GEN 1', 'BUS TIE/ON', 'APU GEN', 'BUS TIE/ON', 'GEN 2']),
    prow('', ['EXT 1/AVAIL', '-', '-', 'EXT 2/AVAIL']),
    prow('', ['AC ESS FEED', '-', '-', 'DC ESS FEED']),
    prow('', ['-', 'BAT EMER 1/ON', 'BAT EMER 2/ON', '-'])]);
  rh := (p1 - 0.009 - p0) / 4;
  for var r := 0 to 2 do mimic(m, g, [-0.14, p0 + rh * (r + 1) - 0.002], [0.14, p0 + rh * (r + 1) - 0.002]);
  mimic(m, g, [-0.1, p0 + rh], [-0.1, p0 + rh * 3]);
  mimic(m, g, [0.1, p0 + rh], [0.1, p0 + rh * 3]);
  var bu := BAT_U;
  var bn: TStrArray := ['BAT 1', 'BAT 2'];
  for var k := 0 to 1 do label350(m, g, bu[k], batV + 0.0145, 0.03, bn[k]);

  // Aft: HYD, the FIRE panel and the maintenance panel in the middle; CABIN,
  // CVR and the CKPT EQPT POWER SUPPLY rows outboard.
  f := ohFace(2, l);
  g := on(f);
  va := -l + 0.004; vb := l - 0.004;
  pp := vr(0, 0.28); p0 := pp[0]; p1 := pp[1];
  panel350(m, f, cm[0], p0, cm[1], p1, 170, 'HYD', [prow('ENG 1   ENG 2', ['GREEN', 'YELLOW', '-', 'GREEN', 'YELLOW'])]);
  rh := p1 - 0.009 - p0;
  mimic(m, g, [-0.13, p0 + rh * 0.5 - 0.016], [0.13, p0 + rh * 0.5 - 0.016]);
  var hu: TVec := [-0.0952, -0.0476, 0.0476, 0.0952];
  for var k := 0 to 3 do
  begin
    var col: TVec := [0.55, 0.45, 0.02];
    if k mod 2 = 0 then col := [0.05, 0.3, 0.08];
    rbox(m, mt(mat.PAINT, col[0], col[1], col[2]), g.atH(hu[k], p0 + rh * 0.5 + 0.02, 0.0003), [0.012, 0.0025, 0.0004], 0.0002, g.rot);
  end;
  pp := vr(0.28, 0.76); p0 := pp[0]; p1 := pp[1];
  plate(m, f, cm[0], p0, cm[1], p1, 171);
  var fires: TStrArray := ['ENG 1', 'APU', 'ENG 2'];
  for var k := 0 to 2 do
  begin
    var u := -0.1 + k * 0.1;
    var v := (p0 + p1) * 0.5 + 0.018;
    label350(m, g, u, v + 0.036, 0.05, fires[k]);
    // The fire pushbutton under its red guard, the AGENT pushbuttons under it.
    rbox(m, HP_BEZEL, g.atH(u, v, 0.004), [0.022, 0.016, 0.004], 0.002, g.rot);
    rbox(m, mt(mat.PLASTIC, 0.2, 0.02, 0.02), g.atH(u, v, 0.008), [0.02, 0.014, 0.004], 0.002, g.rot);
    rect(m, legendMat(CAP_PB, sid('FIRE'), [0.2, 0.02, 0.02]), g.atH(u, v, 0.0122), g.ax, g.ay, 0.016, 0.006);
    for var s2 in sxs do rbox(m, REDM, g.atH(u + s2 * 0.025, v, 0.01), [0.0015, 0.018, 0.01], 0.0006, g.rot);
    var ds: TVec := [-0.016, 0.016];
    if k = 1 then ds := [0.0];
    for var d in ds do
    begin
      pb(m, g, u + d, v - 0.04, 0.0075, '', '');
      word(m, g, u + d, v - 0.026, 0.0021, 'AGENT');
    end;
    if k = 1 then word(m, g, u, v - 0.058, 0.0022, 'TEST');
  end;
  for var s in sxs do word(m, g, s * 0.15, (p0 + p1) * 0.5 + 0.018, 0.003, 'FIRE');
  pp := vr(0.76, 1.0); p0 := pp[0]; p1 := pp[1];
  plate(m, f, cm[0], p0, cm[1], p1, 172);
  title(m, g, 0, p1 - 0.008, 0.1, 'MAINTENANCE');
  rbox(m, mt(mat.PLASTIC, 0.7, 0.72, 0.7), g.atH(0, (p0 + p1) * 0.5 - 0.004, 0.006), [0.022, 0.012, 0.006], 0.004, g.rot);
  for var side in sxs do
  begin
    var u0, u1: Float;
    if side < 0 then begin u0 := cl[0]; u1 := cl[1]; end else begin u0 := cr[0]; u1 := cr[1]; end;
    pp := vr(0, 0.45); p0 := pp[0]; p1 := pp[1];
    if side < 0 then panel350(m, f, u0, p0, u1, p1, 173, 'CABIN', R2(['PAX SYS', 'LAVATORY', 'GALLEY'], ['IFE', 'COMMERCIAL', '-']))
    else panel350(m, f, u0, p0, u1, p1, 174, 'CVR', R2(['CVR TEST/ON', '-', 'ERASE/ON'], ['-', '-', '-']));
    pp := vr(0.45, 1.0); p0 := pp[0]; p1 := pp[1];
    plate(m, f, u0, p0, u1, p1, 175 + side);
    title(m, g, (u0 + u1) * 0.5, p1 - 0.008, 0.2, 'CKPT EQPT POWER SUPPLY');
    for var r := 0 to 2 do
      for var c := 0 to 5 do
      begin
        var u := u0 + 0.03 + c * 0.05; var v := p1 - 0.03 - r * 0.032;
        m.lathe(mt(mat.PLASTIC, 0.03, 0.03, 0.033), g.at(u, v), g.n, [V2(0.006, 0), V2(0.006, 0.0045), V2(0.0045, 0.0055), V2(0, 0.0056)], 12, false);
        rect(m, legendMat(style.TEXT, 0, PANEL_COL), g.atH(u, v + 0.011, 0.0004), g.ax, g.ay, 0.014, 0.0022);
      end;
  end;
end;

// ---------------------------------------------------------------- side consoles

function flatOf(const q: TVec): TVec; begin result := [0, q[1], q[2]]; end;

procedure sideConsoles(m: TMesh);
begin
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    var cd := CON_D;
    var d0 := cd[0]; var d1 := cd[1];
    var y := by(CON_H);
    // The top, from the inner edge out to where it turns up into the sill.
    var outF := function (d: Float): Float begin result := Min(linX(bz(d), y) - 0.005, CON_SILL); end;
    var s0 := m.count;
    m.patch(PANEL_DK, 2, 16, false, function (u, v: Float): TSP
      begin
        var d := d0 + (d1 - d0) * v;
        var x := CON_X + (outF(d) - CON_X) * u;
        result := SP(P3(sx * x, d, CON_H), [x, d], 0);
      end);
    faceTo(m, s0, upOf);
    // The sill panel, up from the top's outer edge to the lining under the windows.
    s0 := m.count;
    m.patch(mt(mat.PLASTIC, 0.25, 0.29, 0.335), 4, 16, false, function (u, v: Float): TSP
      begin
        var d := d0 + (d1 - d0) * v;
        var z := bz(d);
        var h := CON_H + (5.92 - CON_H) * u;
        var x := outF(d) + (linX(z, by(h)) + 0.004 - outF(d)) * u;
        result := SP(P3(sx * x, d, h), [u, d], 0);
      end);
    faceTo(m, s0, flatOf);
    // The inner face down to the floor, the ends.
    var x := sx * CON_X;
    sw.aircraft.fa18_pit.quadTo(m, PANEL_DK, [P3(x, d0, FL), P3(x, d1, FL), P3(x, d1, CON_H), P3(x, d0, CON_H)], [0, y, bz((d0 + d1) * 0.5)]);
    var ends: TVec := [d0, d1];
    for var d in ends do
    begin
      var z := bz(d);
      var xb := sx * (linX(z, FLOOR_Y) + 0.02); var xt := sx * outF(d);
      sw.aircraft.fa18_pit.quadTo(m, PANEL_DK, [P3(x, d, FL), v3(xb, FLOOR_Y, z), v3(xt, y, z), P3(x, d, CON_H)], [0, y, z + (z - EYE[2]) * 4]);
    end;
    m.tube(PANEL, [P3(x, d0, CON_H - 0.006), P3(x, d1, CON_H - 0.006)], lambda (t: Float): Float => 0.008, 8, true);
    // The side-stick's pod at the forward end, the stepped rubber boot.
    rbox(m, PANEL_DK, P3(sx * 0.96, 2.67, (CON_H + POD_H) * 0.5), [0.12, (POD_H - CON_H) * 0.5 + 0.01, 0.11], 0.02, Q_ID);
    var st := STICK;
    var bc := P3(sx * st[0], st[1], POD_H);
    for var k := 0 to 3 do
    begin
      var r := 0.034 - k * 0.006;
      rbox(m, RUBBER, madd(bc, YV, 0.004 + k * 0.008), [r, 0.004, r], 0.003, Q_ID);
    end;
    // The loudspeaker grille on the pod's inboard face, the vent knobs.
    var gf := TFace.Make(P3(sx * (0.96 - 0.12 - 0.0005), 2.67, CON_H - 0.02), [0, 0, sx], YV);
    for var i := 0 to 5 do for var j := 0 to 2 do m.disc(MASK, gf.atH(-0.05 + i * 0.018, -0.01 + j * 0.01, 0), gf.n, gf.ay, 0.003, 8);
    var vf := TFace.Make(P3(0, 0, POD_H + 0.002), [1.0, 0.0, 0.0], [0.0, 0.0, -1.0]).sub(sx * 1.02, pedV(2.6), 0);
    var vents: TStrArray := ['LAT VENT', 'FOOT VENT'];
    for var k := 0 to 1 do
    begin
      knob(m, vf, (k - 0.5) * 0.05, 0, 0.006, 200 + k + sx);
      label350(m, vf, (k - 0.5) * 0.05, 0.016, 0.046, vents[k]);
    end;
    // Behind the stick and tiller: the armrest, the stowage tray, two cup holders.
    var tf := TFace.Make(P3(0, 0, CON_H + 0.0005), [1.0, 0.0, 0.0], [0.0, 0.0, -1.0]);
    rbox(m, mt(mat.FABRIC, 0.05, 0.055, 0.065).pat(pat.SEAT), P3(sx * 0.98, 3.18, CON_H + 0.03), [0.06, 0.03, 0.17], 0.025, Q_ID);
    rbox(m, MASK, tf.atH(sx * 1.08, pedV(3.2), 0), [0.035, 0.1, 0.0015], 0.01, tf.rot);
    for var k := 0 to 1 do m.lathe(MASK, P3(sx * (0.92 + k * 0.085), 3.46, CON_H + 0.001), YV, [V2(0.038, 0), V2(0.038, 0.002), V2(0, 0.002)], 20, false);
    // The oxygen mask's stowage box low on the console's inner face.
    rbox(m, mt(mat.PLASTIC, 0.2, 0.23, 0.26), P3(sx * (CON_X - 0.004), 3.3, 5.4), [0.004, 0.08, 0.1], 0.003, Q_ID);
    rect(m, legendMat(style.RED_PLACARD, sid('OXYGEN'), [0.2, 0.23, 0.26]), P3(sx * (CON_X - 0.0085), 3.3, 5.43), [0, 0, sx], YV, 0.03, 0.008);
  end;
end;

// ---------------------------------------------------------------- seats

procedure seat(m: TMesh; sx: Float);
var
  x: Float;

  function at(dx, d, h: Float): TVec;
  begin
    result := P3(x + dx, d, FL + h);
  end;

begin
  x := sx * SEAT_X;
  rbox(m, SEAT_DK, at(0, 3.18, 0.12), [0.15, 0.11, 0.22], 0.03, Q_ID);
  rbox(m, SEAT_SHELL, at(0, 3.1, 0.3), [0.24, 0.05, 0.23], 0.03, Q_ID);
  rbox(m, SEAT_FAB, at(0, 3.08, 0.385), [0.215, 0.05, 0.22], 0.045, qRotX(-0.06));
  // The back, leaning back 12 degrees, and the headrest behind the pilot's head.
  var lean := qRotX(0.21);
  var bc := at(0, 3.38, 0.8);
  rbox(m, SEAT_SHELL, add(bc, qRotate(lean, [0, 0, 0.07])), [0.245, 0.39, 0.045], 0.04, lean);
  rbox(m, SEAT_FAB, bc, [0.21, 0.36, 0.055], 0.05, lean);
  rbox(m, HEADREST, add(bc, qRotate(lean, [0, 0.48, 0.01])), [0.13, 0.09, 0.055], 0.045, lean);
  // The shell's back: the A350 badge and the red 2 LIFE VESTS placard.
  var bf := TFace.Make(add(bc, qRotate(lean, [0, 0, 0.1155])), qRotate(lean, [-1.0, 0.0, 0.0]), qRotate(lean, YV));
  rbox(m, mt(mat.PAINT, 0.62, 0.52, 0.18), bf.atH(0, 0.25, 0.002), [0.05, 0.02, 0.002], 0.015, bf.rot);
  rect(m, legendMat(style.TEXT, sid('A350'), [0.62, 0.52, 0.18]), bf.atH(0, 0.25, 0.0042), bf.ax, bf.ay, 0.04, 0.014);
  rect(m, legendMat(style.RED_PLACARD, sid('2 LIFE VESTS'), [0.7, 0.7, 0.68]), bf.atH(0, -0.18, 0.0012), bf.ax, bf.ay, 0.055, 0.01);
  var axs: TVec := [-1.0, 1.0];
  for var ax in axs do
  begin
    var q := at(ax * 0.255, 3.12, 0.62);
    rbox(m, SEAT_SHELL, q, [0.026, 0.03, 0.16], 0.024, Q_ID);
    rbox(m, SEAT_DK, add(q, [0, -0.07, 0.13]), [0.018, 0.07, 0.022], 0.01, Q_ID);
  end;
  var dxs: TVec := [-0.08, 0.08];
  for var dx in dxs do
  begin
    var a := add(bc, qRotate(lean, [dx, 0.36, -0.03]));
    m.tube(mt(mat.FABRIC, 0.05, 0.05, 0.055), [a, add(a, [0, -0.02, -0.06]), at(dx * 1.4, 3.06, 0.44)], lambda (t: Float): Float => 0.01, 6, true);
  end;
  rbox(m, CHROME, at(0, 2.96, 0.44), [0.045, 0.007, 0.035], 0.007, Q_ID);
end;

// ---------------------------------------------------------------- what moves

// The tiller: a crank handle on a round base with its scale. (JS tiller)
procedure tillerPiece(b: TBuilder; const tc: TVec; sx: Float);
begin
  var base := TMesh.Create;
  base.lathe(PANEL, tc, YV, [V2(0.04, 0), V2(0.04, 0.006), V2(0, 0.006)], 24, false);
  for var k := 0 to 8 do
  begin
    var a := (k - 4) * 0.3;
    rbox(base, HP_INK, add(tc, [Sin(a) * 0.036, 0.0063, -Cos(a) * 0.036]), [0.0006, 0.0002, 0.003], 0.0001, qRotY(-a));
  end;
  b.fixed('tiller base', G_ENGINE, base);
  var t := TMesh.Create;
  t.lathe(HANDLE, madd(tc, YV, 0.006), YV, [V2(0.03, 0), V2(0.03, 0.01), V2(0.026, 0.014), V2(0, 0.015)], 20, false);
  var arm := add(tc, [0, 0.016, -0.022]);
  rbox(t, HANDLE, arm, [0.008, 0.004, 0.022], 0.003, Q_ID);
  t.tube(HANDLE, [add(arm, [0, 0, -0.018]), add(arm, [0, 0.05, -0.018])], lambda (tt: Float): Float => 0.0075, 10, true);
  b.add('tiller', G_ENGINE, t, sw.airframe.Anim.hinge(TDrive.Make(Input.Steer, -1.8)), tc, YV, -1);
end;

procedure controls(b: TBuilder);
begin
  var tp0 := THR_PIVOT;
  // The two thrust levers: a stem up out of its slot to a black grip, the red
  // A/THR disconnect button outboard, the reverse latch on its front.
  for var x in THR_X do
  begin
    var pv := P3(x, tp0[0], tp0[1]);
    var s := sgn(x);
    var m := TMesh.Create;
    rbox(m, HANDLE, madd(pv, YV, (0.07 + THR_ARM) * 0.5), [0.0065, (THR_ARM - 0.07) * 0.5, 0.012], 0.003, Q_ID);
    var gc := madd(pv, YV, THR_ARM);
    rbox(m, HANDLE, gc, [0.022, 0.016, 0.026], 0.012, Q_ID);
    rbox(m, mt(mat.PLASTIC, 0.05, 0.05, 0.055), add(gc, [0, 0.0165, 0]), [0.018, 0.0015, 0.02], 0.001, Q_ID);
    m.lathe(REDM, add(gc, [s * 0.022, 0, 0.004]), [s, 0, 0], [V2(0, 0), V2(0.0055, 0), V2(0.0055, 0.003), V2(0, 0.0035)], 12, false);
    var rl := add(gc, [0, -0.022, -0.03]);
    m.tube(HANDLE, [add(gc, [0, -0.03, -0.014]), rl], lambda (t: Float): Float => 0.0035, 8, true);
    rbox(m, mt(mat.PLASTIC, 0.1, 0.1, 0.11), rl, [0.012, 0.004, 0.005], 0.002, Q_ID);
    var k := b.add('thrust lever', G_ENGINE, m, sw.airframe.Anim.hinge2(TDrive.Make(Input.Throttle, -0.8).offset(0.14), TDrive.Make(Input.Reverser, 0.38)), pv, [1.0, 0.0, 0.0], -1);
    // (The grip's target a little aft and up of its middle, the latch's under
    // the grip's front, so that neither covers the other.)
    b.pieces[k].hotspot := hot([0, THR_ARM + 0.006, 0.008], 0.022, JNull, JNull, Arr(['throttle_up', 'throttle_down']));
    var r := TMesh.Create;
    rbox(r, KEYM, madd(rl, YV, -0.004), [0.006, 0.002, 0.003], 0.001, Q_ID);
    var rk := b.add('reverse latch', G_ENGINE, r, sw.airframe.Anim.Fixed, pv, [1.0, 0.0, 0.0], k);
    b.pieces[rk].hotspot := hot(add(sw.math.sub(rl, pv), [0, -0.004, -0.006]), 0.01, JNull, 'reversers', JNull);
  end;
  // The speed brake and flaps levers, hinged inside the pedestal.
  var lx: TVec := [SPD_X, FLAP_X];
  var ln: TStrArray := ['speedbrake lever', 'flap lever'];
  for var li := 0 to 1 do
  begin
    var x := lx[li];
    var pv := P3(x, LEVER_D, PED_TOP - 0.07);
    var m := TMesh.Create;
    m.tube(HANDLE, [madd(pv, YV, 0.06), madd(pv, YV, 0.135)], lambda (t: Float): Float => 0.0045, 8, false);
    var kc := madd(pv, YV, 0.145);
    if x < 0 then
    begin
      m.lathe(HANDLE, madd(kc, [1.0, 0.0, 0.0], -0.025), [1.0, 0.0, 0.0], [V2(0, 0), V2(0.009, 0), V2(0.011, 0.004), V2(0.011, 0.046), V2(0.009, 0.05), V2(0, 0.05)], 14, false);
      var k := b.add(ln[li], G_ENGINE, m, sw.airframe.Anim.hinge(TDrive.Make(Input.Speedbrake, 0.62).offset(-0.31)), pv, [1.0, 0.0, 0.0], -1);
      b.pieces[k].hotspot := hot([0, 0.145, 0], 0.024, 'speedbrake', JNull, JNull);
    end
    else
    begin
      rbox(m, mt(mat.PLASTIC, 0.08, 0.085, 0.09), kc, [0.03, 0.012, 0.016], 0.009, Q_ID);
      rbox(m, mt(mat.PLASTIC, 0.05, 0.05, 0.055), add(kc, [0, 0, -0.016]), [0.026, 0.006, 0.004], 0.003, Q_ID);
      var k := b.add(ln[li], G_ENGINE, m, sw.airframe.Anim.hinge(TDrive.Make(Input.FlapLever, 0.62).offset(-0.31)), pv, [1.0, 0.0, 0.0], -1);
      b.pieces[k].hotspot := hot([0, 0.145, 0], 0.022, JNull, JNull, Arr(['flaps_up', 'flaps_down']));
    end;
  end;
  // PARK BRK: a black T-handle, pulled up and turned clockwise to set.
  var pv := P3(PB_X, PB_D, PED_TOP + 0.004);
  var pbm := TMesh.Create;
  pbm.tube(HANDLE, [pv, madd(pv, YV, 0.022)], lambda (t: Float): Float => 0.006, 10, false);
  rbox(pbm, HANDLE, madd(pv, YV, 0.028), [0.03, 0.009, 0.011], 0.007, Q_ID);
  var k := b.add('parking brake handle', G_ENGINE, pbm, sw.airframe.Anim.turnSlide(TDrive.Make(Input.ParkingBrake, -PI / 2), TDrive.Make(Input.ParkingBrake, 0.012), YV), pv, YV, -1);
  b.pieces[k].hotspot := hot([0, 0.028, 0], 0.022, 'parking_brake', JNull, JNull);
  // The pitch trim switch aft of the flaps lever: a split rocker under its guard.
  var tp := P3(TRIM_X, TRIM_D, PED_TOP + 0.0045);
  var t := TMesh.Create;
  var dxs: TVec := [-0.004, 0.004];
  for var dx in dxs do rbox(t, KEYM, add(tp, [dx, 0.006, 0]), [0.0032, 0.006, 0.008], 0.0015, Q_ID);
  k := b.fixed('pitch trim switch', G_ENGINE, t);
  b.pieces[k].hotspot := hot(madd(tp, YV, 0.014), 0.011, JNull, JNull, Arr(['trim_down', 'trim_up']));
  // ENG MASTER 1 and 2: lift-and-move levers with square light grey caps, ON forward, OFF aft.
  var g := on(pedFace);
  var nums: TStrArray := ['1', '2'];
  var masters: TStrArray := ['eng_master_1', 'eng_master_2'];
  for var n := 0 to 1 do
  begin
    var sx: Float := -1;
    if n = 1 then sx := 1;
    var c := g.atH(sx * ENG_X, pedV(ENG_D), 0);
    var s := TMesh.Create;
    s.tube(CHROME, [c, madd(c, YV, 0.022)], lambda (tt: Float): Float => 0.0028, 10, false);
    rbox(s, KNOB_G, madd(c, YV, 0.03), [0.0095, 0.008, 0.0095], 0.002, Q_ID);
    rect(s, legendMat(style.TEXT, sid(nums[n]), KNOB_G.col), madd(c, YV, 0.0381), [1.0, 0.0, 0.0], [0.0, 0.0, -1.0], 0.004, 0.005);
    var kk := b.add('eng master switch', G_ENGINE, s, sw.airframe.Anim.hinge(TDrive.Make(Input.FuelControl(n), -0.7).offset(0.35)), c, [1.0, 0.0, 0.0], -1);
    b.pieces[kk].hotspot := hot([0, 0.03, 0], 0.013, masters[n], JNull, JNull);
  end;
  // The ENG MODE selector: a light grey bar knob, NORM up, IGN START clockwise.
  var c := g.atH(0, pedV(ENG_D) - 0.002, 0.0034);
  var sm := TMesh.Create;
  rbox(sm, KNOB_G, madd(c, YV, 0.008), [0.0055, 0.008, 0.016], 0.003, Q_ID);
  rbox(sm, HP_INK, add(c, [0, 0.0162, -0.008]), [0.0008, 0.0003, 0.006], 0.0001, Q_ID);
  k := b.add('eng mode selector', G_ENGINE, sm, sw.airframe.Anim.hinge(TDrive.Make(Input.Ignition, -0.785).smooth(1.1, 1.4)), c, YV, -1);
  b.pieces[k].hotspot := hot([0, 0.01, 0], 0.014, 'eng_mode', JNull, JNull);
  // The landing gear lever: a dark handle on its arm out of the gate, up and down it.
  var w := on(mip).sub(GEAR_U, GEAR_V, 0);
  var gh := TMesh.Create;
  gh.tube(STEEL, [w.atH(0, 0, -0.01), w.atH(0, 0, 0.04)], lambda (tt: Float): Float => 0.004, 10, false);
  c := w.atH(0, 0, 0.046);
  gh.lathe(HANDLE, madd(c, w.ax, -0.014), w.ax, [V2(0, 0), V2(0.011, 0), V2(0.013, 0.003), V2(0.013, 0.025), V2(0.011, 0.028), V2(0, 0.028)], 16, false);
  k := b.add('gear lever', G_ENGINE, gh, sw.airframe.Anim.slide(TDrive.Make(Input.GearHandle, -GEAR_TRAVEL), w.ay), w.o, [1.0, 0.0, 0.0], -1);
  b.pieces[k].hotspot := hot(sw.math.sub(c, w.o), 0.017, 'gear', JNull, JNull);
  // BAT 1 and BAT 2 on the overhead's ELEC panel: pushed in (AUTO) while on,
  // out with OFF lit white once the aircraft is powered.
  var l1: Float;
  var g1 := on(ohFace(1, l1));
  var bv := batV;
  var bu := BAT_U;
  var bats: TStrArray := ['bat_1', 'bat_2'];
  for var n := 0 to 1 do
  begin
    var gf := TFace.Create(g1.at(bu[n], bv), g1.ax, g1.ay);
    var hw := 0.008;
    var bm := TMesh.Create;
    rbox(bm, HP_BEZEL, gf.atH(0, 0, 0.0025), [hw + 0.0018, hw + 0.0018, 0.0025], 0.001, gf.rot);
    b.fixed('battery switch bezel', G_ENGINE, bm);
    var face := gf.atH(0, 0, 0.009);
    var cm := TMesh.Create;
    rbox(cm, KEYM, madd(face, gf.n, -0.0035), [hw, hw, 0.0035], 0.001, gf.rot);
    rect(cm, legendMat(CAP_PB, sid('FAULT'), KEYM.col), madd(face, gf.n, 0.0002, gf.ay, hw * 0.45), gf.ax, gf.ay, hw * 0.92, hw * 0.42);
    var piece := b.add('battery switch', G_ENGINE, cm, sw.airframe.Anim.slide(TDrive.Make(Input.Battery(n), -0.0022), gf.n), face, gf.n, -1);
    b.pieces[piece].hotspot := hot(scale(gf.n, -0.002), 0.0105, bats[n], JNull, JNull);
    var lit := TMesh.Create;
    rect(lit, legendMat(CAP_LIT_W, sid('OFF'), KEYM.col), madd(face, gf.n, 0.0004, gf.ay, -hw * 0.45), gf.ax, gf.ay, hw * 0.92, hw * 0.42);
    b.add('battery OFF legend', G_ENGINE, lit, sw.airframe.Anim.slide(TDrive.Make(Input.Battery(n), -0.0016), gf.n), face, gf.n, piece);
  end;
  // The LAND toggle on the EXT LT strip: ON forward, OFF aft.
  var l0: Float;
  var g0 := on(ohFace(0, l0));
  var ext := EXT_LT;
  var landI := 0;
  for var i := 0 to ext.Length - 1 do if ext[i] = 'LAND' then begin landI := i; break; end;
  c := g0.at(EXT_U0 + landI * EXT_DU, 0.004);
  var lm := TMesh.Create;
  lm.lathe(CHROME, c, g0.n, [V2(0.0048, 0), V2(0.0048, 0.0016), V2(0.0036, 0.002), V2(0.0036, 0.004), V2(0, 0.0042)], 8, false);
  var tip := madd(c, g0.n, 0.015);
  lm.tube(CHROME, [madd(c, g0.n, 0.004), tip], lambda (tt: Float): Float => 0.0016 + 0.0006 * tt, 8, true);
  lm.dome(CHROME, tip, g0.n, 0.0023, 0.0018, 8, 0);
  k := b.add('landing light switch', G_ENGINE, lm, sw.airframe.Anim.hinge(TDrive.Make(Input.LandingLights, 0.9).offset(-0.45)), c, g0.ax, -1);
  b.pieces[k].hotspot := hot(scale(g0.n, 0.012), 0.011, 'landing_lights', JNull, JNull);
  // The side-sticks: a gimbal (left and right) carrying the grip (fore and
  // aft); the red take-over button on top, the PTT trigger on its front.
  var st := STICK;
  var tl := TILLER;
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do
  begin
    var base := P3(sx * st[0], st[1], POD_H + 0.03);
    var gm := TMesh.Create;
    gm.lathe(HANDLE, madd(base, YV, -0.012), YV, [V2(0.016, 0), V2(0.016, 0.006), V2(0, 0.006)], 12, false);
    var roll := b.add('sidestick gimbal', G_ENGINE, gm, sw.airframe.Anim.hinge(TDrive.Make(Input.Roll, 0.3)), base, [0.0, 0.0, -1.0], -1);
    var s := TMesh.Create;
    s.tube(HANDLE, [madd(base, YV, -0.01), madd(base, YV, 0.03)], lambda (tt: Float): Float => 0.011, 10, false);
    var gp := sw.aircraft.fa18_pit.catmull([add(base, [0, 0.025, 0.004]), add(base, [0, 0.06, 0]), add(base, [0, 0.1, -0.008]), add(base, [sx * 0.004, 0.125, -0.012])], 4);
    s.tube(HANDLE, gp, lambda (tt: Float): Float => 0.016 + 0.004 * Sin(tt * PI), 12, true);
    rbox(s, HANDLE, add(base, [-sx * 0.018, 0.105, -0.006]), [0.01, 0.006, 0.016], 0.005, Q_ID);
    s.dome(REDM, add(base, [-sx * 0.009, 0.132, -0.01]), [-sx * 0.4, 1, 0], 0.0055, 0.003, 10, 0);
    rbox(s, KEYM, add(base, [0, 0.09, -0.027]), [0.006, 0.01, 0.004], 0.002, Q_ID);
    b.add('sidestick', G_ENGINE, s, sw.airframe.Anim.hinge(TDrive.Make(Input.Pitch, -0.28)), base, [1.0, 0.0, 0.0], roll);
    tillerPiece(b, P3(sx * tl[0], tl[1], CON_H), sx);
    // Rudder pedals with their toe brakes (the captain's toe brakes are targets).
    var x := sx * SEAT_X;
    var pdx: TVec := [-0.11, 0.11];
    for var dx in pdx do
    begin
      var pm := TMesh.Create;
      var pv2 := P3(x + dx, 2.0, 5.56);
      var pc := P3(x + dx, 2.1, 5.27);
      pm.tube(STEEL, [pv2, add(pc, [0, 0.06, -0.01])], lambda (tt: Float): Float => 0.01, 8, true);
      var tilt := qRotX(-0.55);
      rbox(pm, mt(mat.PLASTIC, 0.035, 0.037, 0.04), pc, [0.05, 0.09, 0.01], 0.007, tilt);
      rbox(pm, RUBBER.pat(pat.KNURL), add(pc, qRotate(tilt, [0, 0, 0.011])), [0.044, 0.08, 0.0025], 0.002, tilt);
      var kk := b.add('rudder pedal', G_ENGINE, pm, sw.airframe.Anim.hinge2(TDrive.Make(Input.Yaw, sgn(dx) * 0.16), TDrive.Make(Input.Brake(Round(sgn(dx))), 0.12)), pv2, [1.0, 0.0, 0.0], -1);
      if sx < 0 then
      begin
        var hs := 'brake_right';
        if dx < 0 then hs := 'brake_left';
        b.pieces[kk].hotspot := hot(add(sw.math.sub(pc, pv2), [0, 0.03, 0.02]), 0.04, JNull, hs, JNull);
      end;
    end;
  end;
end;

// ---------------------------------------------------------------- the build

// Build the flight deck into the builder (deck.rs `build`).
procedure buildDeck350(b: TBuilder);
begin
  var l := TMesh.Create;
  lining(l);
  floorAndBulkheads(l);
  b.fixed('flight deck lining', G_ENGINE, l);
  // (The window trims cast no occlusion: they would darken the lining under
  // them, and that shows as a stepped shadow past their edges.)
  var t := TMesh.Create;
  trims(t);
  var k := b.fixed('window trims', G_ENGINE, t);
  b.pieces[k].occluder := false;

  var m := TMesh.Create;
  mainPanel(m);
  glareshield(m, b);
  b.fixed('instrument panel', G_ENGINE, m);

  var c := TMesh.Create;
  pedestal(c);
  b.fixed('pedestal', G_ENGINE, c);

  // ("flight deck panels": a solid part the mouse cannot click through, cockpit.js blockers)
  var ov := TMesh.Create;
  overhead(ov);
  b.fixed('flight deck panels', G_ENGINE, ov);

  var s := TMesh.Create;
  sideConsoles(s);
  b.fixed('consoles', G_ENGINE, s);

  var st := TMesh.Create;
  var sxs: TVec := [-1.0, 1.0];
  for var sx in sxs do seat(st, sx);
  b.fixed('crew seats', G_ENGINE, st);

  controls(b);
end;

end.
