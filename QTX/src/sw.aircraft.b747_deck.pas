unit sw.aircraft.b747_deck;

// 1:1 port of NativeJS/src/aircraft/b747_deck.js (port of src/aircraft/b747/deck.rs):
// the flight deck of the 747-400, laid out from photographs of real ones (JAL,
// KLM, Martinair, Lufthansa, Cathay and Air China ships on Wikimedia Commons):
// the two-crew glass cockpit with its six 8-inch displays (PFD and ND for each
// pilot, the two EICAS screens in the middle), the mode control panel along the
// glareshield with an EFIS control panel at each end, the three standby
// instruments, the gear lever, the control columns, the pedestal with three
// CDUs, the four thrust levers, speedbrake and flap levers, fuel control
// switches and the radio panels, the overhead panel, side consoles with the
// tiller and oxygen masks, two observer seats and the circuit breaker panels
// behind the pilots. Numbers are copied verbatim.
//
// Everything is painted Boeing's brown-grey with white legends (drawn in the
// shader from the `pat.LEGEND` quads placed here), the knobs a cream plastic,
// the lining an off-white. What is shown on the displays is drawn in the
// shader from the instrument readings (deck747.wgsl; ids in `screen`).
// Port notes: JS `TRIM` is `TRIM_W` (Trim is an RTL function), `seesInside`
// is `seesB747`, `Face.new` is `TFace.Make`, float constants are functions.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.render.instruments, sw.aircraft.b747_model;

type
  // Legend styles (see deck747.wgsl `legend`).
  style = class
  public
    const TEXT = 0; const TEXT2 = 1; const BUTTON = 2; const BUTTON_AMBER = 3; const BUTTON_ON = 4;
    const SCALE = 5; const LINES = 6; const PLACARD = 7; const KEY = 8; const RED_PLACARD = 9; const BUTTON_LIT = 10;
  end;

  // What the displays show (`mat.DISPLAY` extra); keep in step with deck747.wgsl.
  screen = class
  public
    const PFD = 20; const ND = 21; const EICAS = 22; const EICAS2 = 23; const CDU = 24; const CDU_C = 25;
    const RADIO = 26; const MCP_IAS = 27; const MCP_HDG = 28; const MCP_VS = 29; const MCP_ALT = 30;
    const XPDR = 31; const CLOCK = 32; const EFIS_MINS = 33;
  end;

  // A flat face: origin, right and up axes; it faces `ax × ay` (toward the crew).
  TFace = class
  public
    o, ax, ay: TVec;
    constructor Create(const ao, aax, aay: TVec);
    // Face::new: ax normalised, ay made square to it.
    class function Make(const ao, aax, aay: TVec): TFace; static;
    function n: TVec;
    function at(u, v: Float): TVec;
    function atH(u, v, h: Float): TVec;
    function rot: TQuat;
    // The same face moved to (u, v), raised by h.
    function sub(u, v, h: Float): TFace;
  end;

// The floor (body y) and how far the lining sits inside the skin.
function FLOOR_Y: Float;
// The lining's window openings are this much larger than the skin's (JS TRIM).
function TRIM_W: Float;
function D_FRONT: Float;
function D_BACK: Float;

// A legend's material: style + 16 * string index (deck.rs legend_mat).
function legendMat(st, s: Integer; const col: TVec): TMat;
// Quad with uv in units of its half height (u ±hx/hy, v ±1), carrying its aspect in `wear`.
procedure rect(m: TMesh; mm: TMat; const c, ax, ay: TVec; hx, hy: Float);
// Quad with uv the local frame scaled to [-1, 1] (displays).
procedure screenQuad(m: TMesh; mm: TMat; const c, ax, ay: TVec; hx, hy: Float);
// Half width of the lining at station z, height y; its height overhead.
function linX(z, y: Float): Float;
function linTop(z, x: Float): Float;
// The lining's distance to its window cut-outs.
function liningWindow(const q: TVec): Float;
// deck::build: the flight deck's pieces onto a Builder.
procedure buildDeck(b: TBuilder);
// The windshield wipers (fixed to the flight deck section's skin).
procedure wipers(m: TMesh);
// Whether a look from `eye` along `d` (body frame) ends on something in the flight deck.
function seesB747(const eye, d: TVec): Boolean;

implementation

function FRAC_PI_2_: Float; begin result := PI / 2; end;
function Q_ID: TQuat; begin result := [0.0, 0.0, 0.0, 1.0]; end;
function XV: TVec; begin result := [1.0, 0.0, 0.0]; end;
function YV: TVec; begin result := [0.0, 1.0, 0.0]; end;
function ZV: TVec; begin result := [0.0, 0.0, 1.0]; end;
function NEG_X: TVec; begin result := [-1.0, 0.0, 0.0]; end;
function NEG_Y: TVec; begin result := [0.0, -1.0, 0.0]; end;
function NEG_Z: TVec; begin result := [0.0, 0.0, -1.0]; end;
function ZERO3: TVec; begin result := [0.0, 0.0, 0.0]; end;
// f32::signum (0 -> +1)
function sgn(v: Float): Float; begin if v >= 0 then result := 1 else result := -1; end;
function fract(x: Float): Float; begin result := x - MathFloor(x); end;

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

function madd(const p, v0: TVec; s0: Float; const v1: TVec; s1: Float; const v2: TVec; s2: Float; const v3_: TVec; s3: Float): TVec; overload;
begin
  result := madd(madd(madd(madd(p, v0, s0), v1, s1), v2, s2), v3_, s3);
end;

// A flat wall from centre c out to a closed ring, as `Mesh.fan` but in
// concentric rings: the occlusion is baked per vertex, and a fan's long
// slivers smear it into streaks fanning out from the centre.
procedure disk(mesh: TMesh; m: TMat; const c: TVec; const ring: TVecArray; const n: TVec; rings: Integer = 16);
var
  b, nk: Integer;

  function at(r, k: Integer): Integer;
  begin
    result := b + 1 + (r - 1) * nk + (k mod nk);
  end;

begin
  b := mesh.push(c, n, [0.0, 0.0], m, 0);
  nk := ring.Length;
  for var r := 1 to rings do
  begin
    var t := r / rings;
    for var q in ring do
    begin
      var d := scale(sw.math.sub(q, c), t);
      mesh.push(add(c, d), n, [d[0] + d[2], d[1]], m, 0);
    end;
  end;
  for var k := 0 to nk - 1 do
  begin
    mesh.idx.Add(b); mesh.idx.Add(at(1, k)); mesh.idx.Add(at(1, k + 1));
  end;
  for var r := 1 to rings - 1 do
    for var k := 0 to nk - 1 do
    begin
      mesh.idx.Add(at(r, k)); mesh.idx.Add(at(r + 1, k)); mesh.idx.Add(at(r + 1, k + 1));
      mesh.idx.Add(at(r, k)); mesh.idx.Add(at(r + 1, k + 1)); mesh.idx.Add(at(r, k + 1));
    end;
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

function wheelOf(const a, b: String): Variant;
begin
  result := Arr([a, b]);
end;

function QUAD_UV: TVecArray; begin result := [V2(-1, -1), V2(1, -1), V2(1, 1), V2(-1, 1)]; end;

function FLOOR_Y: Float; begin result := 2.1; end;
function INSET: Float; begin result := 0.1; end;
function TRIM_W: Float; begin result := 0.03; end;

// ---------------------------------------------------------------- materials

function panelCol: TVec; begin result := [0.15, 0.124, 0.098]; end;

var
  FMats: array of TMat;

function dmat(i: Integer): TMat;
begin
  if FMats.Length = 0 then
    FMats := [
      mt(mat.PLASTIC, 0.15, 0.124, 0.098).pat(pat.PANEL),     // PANEL
      mt(mat.PLASTIC, 0.105, 0.088, 0.072).pat(pat.PANEL),    // PANEL_DK
      mt(mat.PLASTIC, 0.135, 0.112, 0.09).pat(pat.PANEL),     // BEZEL
      mt(mat.FABRIC, 0.006, 0.0058, 0.0056).pat(pat.LINING),  // GLARE
      mt(mat.PLASTIC, 0.46, 0.43, 0.38).pat(pat.LINING),      // LINER
      mt(mat.FABRIC, 0.032, 0.034, 0.04).pat(pat.CARPET),     // CARPET
      mt(mat.PLASTIC, 0.6, 0.56, 0.46),                       // CREAM
      mt(mat.PLASTIC, 0.02, 0.02, 0.022),                     // BTN
      mt(mat.PLASTIC, 0.048, 0.037, 0.031),                   // COLUMN
      mt(mat.PLASTIC, 0.05, 0.05, 0.052),                     // FRAME
      mt(mat.FABRIC, 0.36, 0.34, 0.31).pat(pat.FLEECE),       // FLEECE
      mt(mat.FABRIC, 0.05, 0.05, 0.055).pat(pat.SEAT),        // SEAT_SIDE
      mt(mat.PLASTIC, 0.1, 0.095, 0.09),                      // SEAT_SHELL
      mt(mat.PLASTIC, 0.012, 0.012, 0.013)                    // CB_BLACK
    ];
  result := FMats[i];
end;

function PANEL: TMat; begin result := dmat(0); end;
function PANEL_DK: TMat; begin result := dmat(1); end;
function BEZEL: TMat; begin result := dmat(2); end;
// Anti-glare flock: near black.
function GLARE: TMat; begin result := dmat(3); end;
function LINER: TMat; begin result := dmat(4); end;
function CARPET: TMat; begin result := dmat(5); end;
function CREAM: TMat; begin result := dmat(6); end;
function BTN: TMat; begin result := dmat(7); end;
function COLUMN: TMat; begin result := dmat(8); end;
function FRAME: TMat; begin result := dmat(9); end;
function FLEECE: TMat; begin result := dmat(10); end;
function SEAT_SIDE: TMat; begin result := dmat(11); end;
function SEAT_SHELL: TMat; begin result := dmat(12); end;
function CB_BLACK: TMat; begin result := dmat(13); end;

function legendMat(st, s: Integer; const col: TVec): TMat;
begin
  result := mt(mat.PLASTIC, col[0], col[1], col[2]).pat(pat.LEGEND).x(st + 16 * s);
end;

// ---------------------------------------------------------------- shell geometry

// The lining's section at station z.
function lsec(z: Float): TB7Sec;
begin
  result := sec(z);
  result.w := result.w - INSET;
  result.top := result.top - INSET;
  result.bot := result.bot + INSET;
end;

// Where a ray from (0, 0.3) at angle `th` from the vertical (toward +x) meets a section.
function rayPt(const s: TB7Sec; th: Float): TVec;

  function f(const p: TVec): Float;
  begin
    var up := p[1] > s.mid;
    var n, h: Float;
    if up then begin n := s.nt; h := s.top - s.mid; end else begin n := s.nb; h := s.mid - s.bot; end;
    result := Pow(Abs(p[0] / s.w), n) + Pow(Abs((p[1] - s.mid) / h), n);
  end;

begin
  var dir: TVec := [Sin(th), Cos(th)];
  var o: TVec := [0.0, 0.3];
  var a: Float := 0; var b: Float := 6;
  for var i := 0 to 39 do
  begin
    var m := (a + b) * 0.5;
    if f([o[0] + dir[0] * m, o[1] + dir[1] * m]) < 1 then a := m else b := m;
  end;
  var t := (a + b) * 0.5;
  result := [o[0] + dir[0] * t, o[1] + dir[1] * t];
end;

function linX(z, y: Float): Float;
begin
  var s := lsec(z);
  if y >= s.top then exit(0);
  var a: Float := 0; var c: Float := PI;
  for var i := 0 to 29 do
  begin
    var m := (a + c) * 0.5;
    if secPt(s, m)[1] > y then a := m else c := m;
  end;
  result := secPt(s, (a + c) * 0.5)[0];
end;

function linTop(z, x: Float): Float;
begin
  var s := lsec(z);
  x := Min(Abs(x), s.w * 0.999);
  var a: Float := 0; var c := FRAC_PI_2_;
  for var i := 0 to 29 do
  begin
    var m := (a + c) * 0.5;
    if secPt(s, m)[0] < x then a := m else c := m;
  end;
  result := secPt(s, (a + c) * 0.5)[1];
end;

// Clamp a point to stay `gap` inside the lining (at its own station).
function inside(const p: TVec; gap: Float): TVec;
begin
  var y := Min(p[1], linTop(p[2], p[0]) - gap);
  var hx := Max(linX(p[2], y) - gap, 0);
  result := [Min(Max(p[0], -hx), hx), y, p[2]];
end;

// A window's outline in (distance from the nose, angle) grown by `e` (m), `n` points a corner.
function outline(const w: TVec; e: Float; n: Integer): TVecArray;
begin
  var c: TVec := [(w[0] + w[1]) * 0.5, (w[2] + w[3]) * 0.5 * 3.4];
  var h: TVec := [(w[1] - w[0]) * 0.5, (w[3] - w[2]) * 0.5 * 3.4];
  var r := 0.06;
  var k: TVec := [h[0] - r, h[1] - r];
  var rr := r + e;
  var corners: TVecArray := [V2(1, 1), V2(-1, 1), V2(-1, -1), V2(1, -1)];
  var pts: TVecArray := [];
  for var q := 0 to 3 do
  begin
    var cc: TVec := [c[0] + corners[q][0] * k[0], c[1] + corners[q][1] * k[1]];
    for var i := 0 to n do
    begin
      var a := (q + i / n) * FRAC_PI_2_;
      pts.Add([cc[0] + Cos(a) * rr, cc[1] + Sin(a) * rr]);
    end;
  end;
  // Fill in the straight runs between the corners.
  result := [];
  for var i := 0 to pts.Length - 1 do
  begin
    var a := pts[i]; var b := pts[(i + 1) mod pts.Length];
    var m := Max(Ceil(Hypot2(b[0] - a[0], b[1] - a[1]) / 0.04), 1);
    for var j := 0 to m - 1 do
    begin
      var t := j / m;
      var p: TVec := [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
      result.Add([p[0], p[1] / 3.4]);
    end;
  end;
end;

// Normalised 2D vector or zero (glam normalize_or_zero).
function n2(x, y: Float): TVec;
begin
  var l := Hypot2(x, y);
  if (l > 1e-30) and IsFiniteJS(l) then result := [x / l, y / l] else result := [0.0, 0.0];
end;

function liningWindow(const q: TVec): Float;
begin
  var r := n2(q[0], q[1] - 0.3);
  result := window(madd(q, [r[0], r[1], 0], INSET)) - TRIM_W;
end;

// The station where the skin (or the lining) at height y is x wide, on the nose.
function stationAt(x, y: Float; lining: Boolean): Float;
begin
  var a := bz(3.0); var b := bz(5.6);
  for var i := 0 to 31 do
  begin
    var m := (a + b) * 0.5;
    var s: TB7Sec;
    if lining then s := lsec(m) else s := sec(m);
    var w: Float;
    if y >= s.top then w := 0
    else
    begin
      var p: Float := 0; var q: Float := PI;
      for var j := 0 to 23 do
      begin
        var t := (p + q) * 0.5;
        if secPt(s, t)[1] > y then p := t else q := t;
      end;
      w := secPt(s, (p + q) * 0.5)[0];
    end;
    if w < x then a := m else b := m;
  end;
  result := (a + b) * 0.5;
end;

// Window k's opening grown by e, as points on the skin (or the lining): the
// windshield (0) drawn in the front view, the side windows round their section.
function windowRing(k: Integer; e: Float; lining: Boolean): TVecArray;
var
  area: Float;

  function outN(const a, b: TVec): TVec;
  begin
    var d := n2(b[0] - a[0], b[1] - a[1]);
    if area > 0 then result := [d[1], -d[0]] else result := [-d[1], d[0]];
  end;

begin
  if k = 0 then
  begin
    var v := WSHIELD;
    var n := v.Length;
    area := 0;
    for var i := 0 to n - 1 do area := area + v[i][0] * v[(i + 1) mod n][1] - v[i][1] * v[(i + 1) mod n][0];
    var r := 0.06 + e;
    var pts: TVecArray := [];
    for var i := 0 to n - 1 do
    begin
      var pv := v[(i + n - 1) mod n]; var c := v[i]; var nx := v[(i + 1) mod n];
      var n0 := outN(pv, c); var n1 := outN(c, nx);
      var a0 := ArcTan2(n0[1], n0[0]);
      var a1 := ArcTan2(n1[1], n1[0]);
      if area > 0 then
      begin
        while a1 < a0 do a1 := a1 + TAU;
      end else
        while a1 > a0 do a1 := a1 - TAU;
      for var j := 0 to 6 do
      begin
        var a := a0 + ((a1 - a0) * j) / 6;
        pts.Add([c[0] + Cos(a) * r, c[1] + Sin(a) * r]);
      end;
      // The straight run to the next corner.
      var s: TVec := [c[0] + n1[0] * r, c[1] + n1[1] * r]; var t: TVec := [nx[0] + n1[0] * r, nx[1] + n1[1] * r];
      var m := Ceil(Hypot2(t[0] - s[0], t[1] - s[1]) / 0.04);
      for var j := 1 to m - 1 do pts.Add([s[0] + ((t[0] - s[0]) * j) / m, s[1] + ((t[1] - s[1]) * j) / m]);
    end;
    // Past the aft limit (5.26 m from the nose) the cut is a station; clamp.
    result := [];
    for var p in pts do result.Add([p[0], p[1], Min(stationAt(p[0], p[1], lining), bz(5.26 + e))]);
    exit;
  end;
  result := [];
  for var dth in outline(WIN[k], e, 6) do
  begin
    var z := bz(dth[0]);
    var s: TB7Sec;
    if lining then s := lsec(z) else s := sec(z);
    var p := rayPt(s, dth[1]);
    result.Add([p[0], p[1], z]);
  end;
end;

// ---------------------------------------------------------------- a panel face and what sits on it

constructor TFace.Create(const ao, aax, aay: TVec);
begin
  o := ao; ax := aax; ay := aay;
end;

class function TFace.Make(const ao, aax, aay: TVec): TFace;
begin
  var a := normalize(aax);
  var b := normalize(sw.math.sub(aay, scale(a, dot(aay, a))));
  result := TFace.Create(ao, a, b);
end;

function TFace.n: TVec;
begin
  result := normalize(cross(ax, ay));
end;

function TFace.at(u, v: Float): TVec;
begin
  result := madd(o, ax, u, ay, v);
end;

function TFace.atH(u, v, h: Float): TVec;
begin
  result := madd(at(u, v), n, h);
end;

function TFace.rot: TQuat;
begin
  result := qFromCols(ax, ay, n);
end;

function TFace.sub(u, v, h: Float): TFace;
begin
  result := TFace.Create(atH(u, v, h), ax, ay);
end;

procedure rect(m: TMesh; mm: TMat; const c, ax, ay: TVec; hx, hy: Float);
begin
  var n := normalize(cross(ax, ay));
  // A legend's made-up text is seeded by where it is (the fraction of its code).
  if mm.pattern = pat.LEGEND then
    mm := TMat.Create(mm.id, mm.pattern, mm.col, MathFloor(mm.extra) + 0.05 + 0.9 * hash(c[0] * 17.3 + c[1] * 31.1 + c[2] * 7.7));
  var asp := hx / hy;
  var base := m.count;
  for var uv in QUAD_UV do m.push(madd(c, ax, uv[0] * hx, ay, uv[1] * hy), n, [uv[0] * asp, uv[1]], mm, asp);
  m.idx.Add(base); m.idx.Add(base + 1); m.idx.Add(base + 2); m.idx.Add(base); m.idx.Add(base + 2); m.idx.Add(base + 3);
end;

procedure screenQuad(m: TMesh; mm: TMat; const c, ax, ay: TVec; hx, hy: Float);
begin
  var n := normalize(cross(ax, ay));
  var base := m.count;
  for var uv in QUAD_UV do m.push(madd(c, ax, uv[0] * hx, ay, uv[1] * hy), n, uv, mm, 0);
  m.idx.Add(base); m.idx.Add(base + 1); m.idx.Add(base + 2); m.idx.Add(base); m.idx.Add(base + 2); m.idx.Add(base + 3);
end;

// A printed legend on a face, centred at (u, v): `hw` x `hh` half size.
procedure legend(m: TMesh; f: TFace; u, v, hw, hh: Float; st, s: Integer);
begin
  rect(m, legendMat(st, s, panelCol), f.atH(u, v, 0.0004), f.ax, f.ay, hw, hh);
end;

procedure legendC(m: TMesh; f: TFace; u, v, hw, hh: Float; st, s: Integer; const col: TVec);
begin
  rect(m, legendMat(st, s, col), f.atH(u, v, 0.0004), f.ax, f.ay, hw, hh);
end;

// the code points of a string (JS [...s])
function charCount(const s: String): Integer;
begin
  asm @result = [...(@s)].length; end;
end;

// A word's worth of legend sized for its text (glyph height `h`).
procedure word(m: TMesh; f: TFace; u, v, h: Float; const s: String);
begin
  var n := Max(charCount(s), 1);
  var hw := (n * 1.45 - 0.45) * h * 0.25 + h * 0.3;
  legend(m, f, u, v, hw, h * 0.72, style.TEXT, sid(s));
end;

// A Dzus fastener: the quarter-turn stud every Boeing panel is held in by.
procedure dzus(m: TMesh; f: TFace; u, v, seed: Float);
begin
  var c := f.at(u, v);
  m.lathe(mt(mat.PLASTIC, 0.12, 0.1, 0.085), c, f.n, [V2(0.0042, 0), V2(0.0042, 0.0008), V2(0.0034, 0.0016), V2(0, 0.0018)], 10, true);
  m.rbox(BTN, madd(c, f.n, 0.0017), [0.0032, 0.0005, 0.0003], 0.0002, qMul(f.rot, qRotZ(hash(seed) * PI)));
end;

// A panel plate standing proud of its face with a fastener at each corner.
procedure plate(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float);
begin
  var cu := (u0 + u1) * 0.5; var cv := (v0 + v1) * 0.5;
  var hu := (u1 - u0) * 0.5 - 0.0008; var hv := (v1 - v0) * 0.5 - 0.0008;
  m.rbox(PANEL, f.atH(cu, cv, 0.0015), [hu, hv, 0.0028], 0.0012, f.rot);
  var g := f.sub(0, 0, 0.0043);
  var q := QUAD_UV;
  for var k := 0 to 3 do dzus(m, g, cu + q[k][0] * (hu - 0.007), cv + q[k][1] * (hv - 0.0065), seed + k);
end;

// A Boeing rotary knob: cream skirt and grip with a pointer line, a scale round it.
procedure knob(m: TMesh; f: TFace; u, v, r, seed: Float; scl: Boolean);
begin
  var c := f.at(u, v);
  var n := f.n;
  m.lathe(CREAM, c, n, [V2(r * 1.25, 0), V2(r * 1.25, r * 0.25), V2(r * 1.05, r * 0.4), V2(r * 0.95, r * 0.45), V2(r * 0.95, r * 1.3), V2(r * 0.85, r * 1.4), V2(0, r * 1.42)], 14, false);
  // The pointer: a dark line across the top of the grip.
  var a := (hash(seed) - 0.5) * 2.4;
  var rot := qMul(f.rot, qRotZ(a));
  m.rbox(BTN, madd(c, n, r * 1.42), [r * 0.12, r * 0.8, 0.0004], 0.0002, rot);
  if scl then rect(m, legendMat(style.SCALE, Floor(hash(seed + 3) * 9), panelCol), madd(c, n, 0.0004), f.ax, f.ay, r * 2.6, r * 2.6);
end;

// Bat-handle toggle switch.
procedure toggle(m: TMesh; f: TFace; u, v: Float; up: Boolean);
begin
  var c := f.at(u, v);
  var n := f.n;
  m.lathe(CHROME, c, n, [V2(0.0055, 0), V2(0.0055, 0.0018), V2(0.0042, 0.0022), V2(0.0042, 0.0042), V2(0, 0.0044)], 6, false);
  var dy := -0.006;
  if up then dy := 0.006;
  var tip := madd(c, n, 0.016, f.ay, dy);
  m.tube(CHROME, [madd(c, n, 0.004), tip], lambda (t: Float): Float => 0.0018 + 0.0006 * t, 8, true);
  m.dome(CHROME, tip, normalize(sw.math.sub(tip, c)), 0.0026, 0.002, 8, 0);
end;

// A guarded switch: the toggle under a hinged cover (red for the ones that matter).
procedure guarded(m: TMesh; f: TFace; u, v: Float; red: Boolean);
begin
  toggle(m, f, u, v, false);
  var col: TMat;
  if red then col := mt(mat.PAINT, 0.36, 0.025, 0.02) else col := mt(mat.PLASTIC, 0.03, 0.03, 0.032);
  var rot := qMul(f.rot, qRotX(-0.15));
  m.rbox(col, f.atH(u, v - 0.002, 0.012), [0.009, 0.016, 0.009], 0.0025, rot);
end;

// Square push-button switch with its legend lit or dark (`st` a BUTTON style).
procedure pbutton(m: TMesh; f: TFace; u, v, hw, hh: Float; st, s: Integer);
begin
  m.rbox(BTN, f.atH(u, v, 0.004), [hw + 0.0015, hh + 0.0015, 0.004], 0.0012, f.rot);
  rect(m, legendMat(st, s, [0.022, 0.022, 0.024]), f.atH(u, v, 0.0082), f.ax, f.ay, hw, hh);
end;

// A small round push button (the MCP's, the CDU's line keys).
procedure rbutton(m: TMesh; f: TFace; u, v, r: Float; col: TMat);
begin
  m.lathe(col, f.at(u, v), f.n, [V2(r * 1.3, 0), V2(r * 1.3, r * 0.3), V2(r, r * 0.35), V2(r, r * 1.2), V2(0, r * 1.25)], 12, false);
end;

// A display unit: the bezel, the black mask, the screen under its glass and the brightness knob.
procedure display(m: TMesh; f: TFace; u, v, half: Float; id: Integer; seed: Float);
begin
  var rot := f.rot;
  m.rbox(BEZEL, f.atH(u, v, 0.006), [half, half, 0.01], 0.005, rot);
  // The bezel's chamfered inner lip and the black mask behind the glass.
  var s := half * 0.74;
  m.rbox(FRAME, f.atH(u, v, 0.0145), [s + 0.012, s + 0.012, 0.0022], 0.008, rot);
  screenQuad(m, mt(mat.DISPLAY, 0, 0, 0).x(id), f.atH(u, v, 0.0168), f.ax, f.ay, s, s);
  var q := QUAD_UV;
  for var k := 0 to 3 do m.screw(SCREW_BLACK, f.atH(u + q[k][0] * (half - 0.008), v + q[k][1] * (half - 0.008), 0.016), f.n, 0.0024, seed + k);
  // Brightness knob in the lower corner.
  var g := f.sub(0, 0, 0.016);
  m.lathe(BTN, g.at(u + half - 0.016, v - half + 0.014), f.n, [V2(0.006, 0), V2(0.006, 0.006), V2(0.005, 0.007), V2(0, 0.007)], 10, false);
end;

// An instrument (standby gauge) with its bezel and screws.
procedure instrument(m: TMesh; f: TFace; u, v, r: Float; id: Integer; seed: Float);
begin
  var rot := f.rot;
  m.rbox(BEZEL, f.atH(u, v, 0.004), [r + 0.009, r + 0.009, 0.006], 0.004, rot);
  var c := f.atH(u, v, 0.0105);
  m.disc(mt(mat.GAUGE, 0.02, 0.02, 0.02).x(id), c, f.n, f.ay, r, 36);
  m.lathe(BTN, c, f.n, [V2(r, 0), V2(r, 0.006), V2(r + 0.003, 0.0075), V2(r + 0.0055, 0.007)], 36, false);
  var q := QUAD_UV;
  for var k := 0 to 3 do m.screw(SCREW_BLACK, f.atH(u + q[k][0] * (r + 0.004), v + q[k][1] * (r + 0.004), 0.0102), f.n, 0.0022, seed + k);
end;

// A small window showing a readout (MCP counters, radio frequencies).
procedure readout(m: TMesh; f: TFace; u, v, hw, hh: Float; id: Integer);
begin
  m.rbox(BTN, f.atH(u, v, 0.0006), [hw + 0.003, hh + 0.003, 0.0012], 0.001, f.rot);
  screenQuad(m, mt(mat.DISPLAY, 0, 0, 0).x(id), f.atH(u, v, 0.0022), f.ax, f.ay, hw, hh);
end;

procedure annunciator(m: TMesh; f: TFace; u, v, hw, hh: Float; s: Integer; lit: Boolean);
begin
  m.rbox(BTN, f.atH(u, v, 0.002), [hw + 0.002, hh + 0.002, 0.002], 0.001, f.rot);
  var st := style.BUTTON;
  if lit then st := style.BUTTON_LIT;
  rect(m, legendMat(st, s, [0.03, 0.028, 0.026]), f.atH(u, v, 0.0042), f.ax, f.ay, hw, hh);
end;

// Fill a panel with controls: rows of knobs, switches and buttons with
// their legends, made up from `seed` the way Boeing panels look.
procedure populate(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float);
begin
  var w := u1 - u0;
  var h := v1 - v0;
  var rows := Max(Floor(h / 0.052), 1);
  var rh := h / rows;
  var g := f.sub(0, 0, 0.0043);
  // A title along the top of some panels.
  if (hash(seed * 1.7) > 0.4) and (h > 0.06) then legend(m, g, (u0 + u1) * 0.5, v1 - 0.0075, Min(w * 0.22, 0.04), 0.0038, style.TEXT, 0);
  for var r := 0 to rows - 1 do
  begin
    var vy := v1 - (r + 0.6) * rh - 0.003;
    var kind := Floor(hash(seed + r * 3.1) * 6);
    var pitch: Float;
    if (kind = 0) or (kind = 1) then pitch := 0.04
    else if kind = 2 then pitch := 0.03
    else if kind = 3 then pitch := 0.034
    else pitch := 0.038;
    var n := Max(Floor((w - 0.02) / pitch), 1);
    var start := (u0 + u1) * 0.5 - (n - 1) * pitch * 0.5;
    for var i := 0 to n - 1 do
    begin
      var x := start + i * pitch;
      var s2 := seed + r * 13 + i * 1.37;
      var pick := hash(s2);
      if pick < 0.12 then continue;
      case kind of
        0, 1:
          begin
            knob(m, g, x, vy - 0.004, 0.0062, s2, true);
            legend(m, g, x, vy + 0.016, 0.014, 0.0032, style.TEXT, 0);
          end;
        2:
          begin
            toggle(m, g, x, vy - 0.003, pick > 0.55);
            legend(m, g, x, vy + 0.013, 0.012, 0.003, style.TEXT, 0);
            legend(m, g, x, vy - 0.016, 0.009, 0.0028, style.TEXT, 0);
          end;
        3:
          begin
            var st: Integer;
            if pick > 0.93 then st := style.BUTTON_AMBER
            else if pick > 0.88 then st := style.BUTTON_ON
            else st := style.BUTTON;
            pbutton(m, g, x, vy - 0.003, 0.0115, 0.0105, st, 0);
            legend(m, g, x, vy + 0.0155, 0.013, 0.003, style.TEXT, 0);
          end;
        4:
          begin
            if pick > 0.6 then guarded(m, g, x, vy - 0.003, pick > 0.85)
            else toggle(m, g, x, vy - 0.003, pick > 0.35);
            legend(m, g, x, vy + 0.016, 0.013, 0.003, style.TEXT, 0);
          end;
      else
        begin
          annunciator(m, g, x, vy, 0.012, 0.0065, 0, pick > 0.95);
          legend(m, g, x, vy - 0.013, 0.012, 0.0028, style.TEXT, 0);
        end;
      end;
    end;
  end;
end;

// A stretch of panel made of plates, each populated.
procedure panelRun(m: TMesh; f: TFace; u0, v0, u1, v1: Float; cols, rows: Integer; seed: Float);
begin
  var dw := (u1 - u0) / cols; var dh := (v1 - v0) / rows;
  for var i := 0 to cols - 1 do
    for var j := 0 to rows - 1 do
    begin
      var a := u0 + i * dw; var b := v0 + j * dh;
      var s := seed + (i * 7 + j * 3);
      plate(m, f, a, b, a + dw, b + dh, s);
      populate(m, f, a + 0.004, b + 0.004, a + dw - 0.004, b + dh - 0.004, s);
    end;
end;

// ---------------------------------------------------------------- the deck

procedure lining(m: TMesh); forward;
procedure floor_(m: TMesh); forward;
function mainPanel(m: TMesh): TFace; forward;
procedure glareshield(m: TMesh; f: TFace; b: TBuilder); forward;
procedure pedestalFixed(m: TMesh; b: TBuilder); forward;
procedure overhead(o: TMesh; b: TBuilder); forward;
procedure seats(s: TMesh); forward;
procedure sideConsoles(s: TMesh); forward;
procedure aftDeck(s: TMesh); forward;
procedure levers(b: TBuilder); forward;
procedure columns(b: TBuilder); forward;

procedure buildDeck(b: TBuilder);
begin
  var shell := TMesh.Create;
  lining(shell);
  floor_(shell);
  b.fixed('flight deck lining', G_ENGINE, shell);

  var m := TMesh.Create;
  var mf := mainPanel(m);
  glareshield(m, mf, b);
  pedestalFixed(m, b);
  b.fixed('flight deck panels', G_ENGINE, m);

  var o := TMesh.Create;
  overhead(o, b);
  b.fixed('overhead panel', G_ENGINE, o);

  var s := TMesh.Create;
  seats(s);
  sideConsoles(s);
  aftDeck(s);
  b.fixed('flight deck furnishings', G_ENGINE, s);

  levers(b);
  columns(b);
end;

// ---------------------------------------------------------------- lining, windows, floor

// The flight deck's ends (stations): the bulkheads fore and aft.
function D_FRONT: Float; begin result := 3.85; end;
function D_BACK: Float; begin result := 7.85; end;

// How far the lining and the floor run on behind the bulkheads.
function TUCK: Float; begin result := 0.02; end;

// A bulkhead's outline at station z (see deck.rs).
function bulkheadRing(z: Float): TVecArray;
begin
  var s := lsec(z);
  var y0 := FLOOR_Y + 0.001;
  var a: Float := 0; var c: Float := PI;
  for var j := 0 to 29 do
  begin
    var mid := (a + c) * 0.5;
    if secPt(s, mid)[1] > y0 then a := mid else c := mid;
  end;
  var ring: TVecArray := [];
  var n := 64;
  for var k := 0 to n do
  begin
    var th := -a + (2 * a * k) / n;
    var q := secPt(s, Abs(th));
    var x := q[0];
    if th < 0 then x := -q[0];
    var o := n2(x, q[1] - s.mid);
    ring.Add([x + o[0] * 0.008, Max(q[1] + o[1] * 0.008, y0), z]);
  end;
  var xr := ring[n][0]; var xl := ring[0][0];
  var nf := 16;
  for var k := 1 to nf - 1 do ring.Add([xr + ((xl - xr) * k) / nf, y0, z]);
  result := ring;
end;

procedure windowFrames(m: TMesh); forward;

procedure lining(m: TMesh);
begin
  var z0 := bz(D_FRONT) - TUCK; var z1 := bz(D_BACK) + TUCK;
  var nz := 120;
  var nt := 72;
  var side := TMesh.Create;
  var rows: TSPRows := [];
  for var i := 0 to nz do
  begin
    var z := z0 + ((z1 - z0) * i) / nz;
    var s := lsec(z);
    // Down to just under the floor.
    var a: Float := 0; var c: Float := PI;
    for var j := 0 to 29 do
    begin
      var mid := (a + c) * 0.5;
      if secPt(s, mid)[1] > FLOOR_Y - 0.02 then a := mid else c := mid;
    end;
    var arc: Float := 0;
    var prev := secPt(s, 0);
    var row: TSPRow := [];
    for var k := 0 to nt do
    begin
      var p := secPt(s, (k / nt) * a);
      arc := arc + Hypot2(p[0] - prev[0], p[1] - prev[1]);
      prev := p;
      row.Add(SP([p[0], p[1], z], z, arc, 0));
    end;
    rows.Add(row);
  end;
  side.grid(LINER, rows, false, true);
  // Off-white overhead, a warmer grey on the walls, darker kick panels.
  for var i := 0 to side.count - 1 do
  begin
    var y := side.pos[i * 3 + 1];
    var z := side.pos[i * 3 + 2];
    var c: TVec;
    if y > 3.75 then c := [0.4, 0.38, 0.34]
    else if y < FLOOR_Y + 0.45 then c := [0.12, 0.105, 0.09]
    else c := [0.31, 0.285, 0.25];
    // Ahead of the glareshield and under the windshield: anti-glare black.
    var k := smoothstep(bz(4.7), bz(4.58), z) * smoothstep(3.75, 3.55, y);
    c := vlerp(c, GLARE.col, k);
    side.col[i * 4] := c[0];
    side.col[i * 4 + 1] := c[1];
    side.col[i * 4 + 2] := c[2];
    side.col[i * 4 + 3] := 1;
    if k > 0.5 then side.mat[i * 4] := mat.FABRIC;
  end;
  m.append(side.mirrorX);
  m.append(side);

  // The window frames and the post covers between the windows.
  windowFrames(m);

  // The bulkheads: in front, under the windshield; behind, round the door.
  var zf := bz(D_FRONT);
  var ring := bulkheadRing(zf);
  disk(m, mt(mat.PLASTIC, 0.1, 0.09, 0.08), [0, FLOOR_Y + 0.5, zf], ring, ZV);
end;

// ---------------------------------------------------------------- window frames and posts

var
  FFrameMats: array of TMat;

function fmat(i: Integer): TMat;
begin
  if FFrameMats.Length = 0 then
    FFrameMats := [
      mt(mat.PLASTIC, 0.285, 0.262, 0.226),  // SURROUND
      mt(mat.PLASTIC, 0.262, 0.24, 0.205),   // POST
      mt(mat.RUBBER, 0.022, 0.022, 0.024)    // SEAL
    ];
  result := FFrameMats[i];
end;

function SURROUND: TMat; begin result := fmat(0); end;
function POST_M: TMat; begin result := fmat(1); end;   // JS POST
function SEAL: TMat; begin result := fmat(2); end;

// Signed distance to one window's opening, as `window` measures it (0 the
// right windshield, 1 and 2 the right side windows; negative inside).
function winK(k: Integer; const p: TVec): Float;
begin
  var d := p[2] + ZN;
  if k = 0 then
    exit(Max(sdPoly([p[0], p[1]], WSHIELD) - 0.06, d - 5.26));
  var w := WIN[k];
  var th := ArcTan2(p[0], p[1] - 0.3);
  var qx := Abs(d - (w[0] + w[1]) * 0.5) - (w[1] - w[0]) * 0.5 + 0.06;
  var qy := (Abs(th - (w[2] + w[3]) * 0.5) - (w[3] - w[2]) * 0.5) * 3.4 + 0.06;
  result := Hypot2(Max(qx, 0), Max(qy, 0)) + Min(Max(qx, qy), 0) - 0.06;
end;

// The same for the lining's cut round window k (`liningWindow`).
function linK(k: Integer; const q: TVec): Float;
begin
  var r := n2(q[0], q[1] - 0.3);
  result := winK(k, madd(q, [r[0], r[1], 0], INSET)) - TRIM_W;
end;

// The opening that is not window k nearest to p (the left windshield counts).
function winOther(k: Integer; const p: TVec): Float;
begin
  var d := winK(0, [-p[0], p[1], p[2]]);
  for var j := 0 to 2 do if j <> k then d := Min(d, winK(j, p));
  result := d;
end;

// Angle round the section (from the crown, about 0.3 m up) of a point.
function polar(const p: TVec): Float;
begin
  result := ArcTan2(p[0], p[1] - 0.3);
end;

// The skin (or the lining) at station z, polar angle a.
function shellPt(z, a: Float; lining: Boolean): TVec;
begin
  var s: TB7Sec;
  if lining then s := lsec(z) else s := sec(z);
  var q := rayPt(s, a);
  result := [q[0], q[1], z];
end;

// The point of the skin (or the lining) radially in line with p.
function snap(const p: TVec; lining: Boolean): TVec;
begin
  result := shellPt(p[2], polar(p), lining);
end;

// Outward normal of the skin (or the lining) at p.
function shellN(const p: TVec; lining: Boolean): TVec;
begin
  var z := p[2]; var a := polar(p); var e := 0.002;
  var dz := sw.math.sub(shellPt(z + e, a, lining), shellPt(z - e, a, lining));
  var da := sw.math.sub(shellPt(z, a + e, lining), shellPt(z, a - e, lining));
  var n := normalizeOrZero(cross(dz, da));
  if dot(n, [p[0], p[1] - 0.3, 0]) < 0 then result := neg(n) else result := n;
end;

type
  TPtFn = function(const p: TVec): Float;

// Direction along a shell (normal n) in which f grows fastest.
function gradOn(const p, n: TVec; f: TPtFn): TVec;
begin
  var e := 0.002;
  var g: TVec := [
    f(madd(p, XV, e)) - f(madd(p, XV, -e)),
    f(madd(p, YV, e)) - f(madd(p, YV, -e)),
    f(madd(p, ZV, e)) - f(madd(p, ZV, -e))
  ];
  result := normalizeOrZero(madd(g, n, -dot(g, n)));
end;

// From p, along the shell in direction g, the point where f reaches `level`.
function walk(const p, g: TVec; lining: Boolean; f: TPtFn; level: Float): TVec;

  function at(t: Float): TVec;
  begin
    result := snap(madd(p, g, t), lining);
  end;

begin
  var t0: Float := 0; var v0 := f(p);
  var t1 := level - v0;
  var v1 := f(at(t1));
  for var i := 0 to 9 do
  begin
    if (Abs(v1 - level) < 2e-5) or (Abs(v1 - v0) < 1e-7) then break;
    var t2 := t1 + Min(Max(((level - v1) * (t1 - t0)) / (v1 - v0), -0.05), 0.05);
    t0 := t1;
    v0 := v1;
    t1 := t2;
    v1 := f(at(t1));
  end;
  result := at(t1);
end;

// Whether p is inside the lining's section (in the cabin).
function inCabin(const p: TVec): Boolean;
begin
  var s := lsec(p[2]);
  var up := p[1] > s.mid;
  var n, h: Float;
  if up then begin n := s.nt; h := s.top - s.mid; end else begin n := s.nb; h := s.mid - s.bot; end;
  result := Pow(Abs(p[0] / s.w), n) + Pow(Abs((p[1] - s.mid) / h), n) < 1;
end;

// A closed ring resampled every `step` metres.
function evenRing(const ring: TVecArray; step: Float): TVecArray; // JS even (Even is an RTL function)
begin
  var n := ring.Length;
  var acc: TFloatArray := [0.0];
  for var k := 0 to n - 1 do acc.Add(acc[k] + vlength(sw.math.sub(ring[(k + 1) mod n], ring[k])));
  var total := acc[n];
  var m := Max(Round(MathRound(total / step)), 3);
  var j := 0;
  result := [];
  for var i := 0 to m - 1 do
  begin
    var s := (total * i) / m;
    while acc[j + 1] < s do Inc(j);
    var t := (s - acc[j]) / Max(acc[j + 1] - acc[j], 1e-9);
    result.Add(vlerp(ring[j], ring[(j + 1) mod n], t));
  end;
end;

// Window k's opening in the skin, every centimetre, exactly on its edge.
function edgeRing(k: Integer): TVecArray;
begin
  var f: TPtFn := function (const p: TVec): Float begin result := winK(k, p); end;
  result := [];
  for var p0 in evenRing(windowRing(k, 0, false), 0.01) do
  begin
    var p := snap(p0, false);
    result.Add(walk(p, gradOn(p, shellN(p, false), f), false, f, 0));
  end;
end;

// Moving average along an open run, ends held (numbers).
procedure smoothN(var v: TFloatArray; passes: Integer);
begin
  for var s := 0 to passes - 1 do
  begin
    var o := v.Copy(0, v.Length);
    for var i := 1 to v.Length - 2 do v[i] := o[i - 1] * 0.25 + o[i] * 0.5 + o[i + 1] * 0.25;
  end;
end;

// The same for points.
procedure smoothV(var v: TVecArray; passes: Integer);
begin
  for var s := 0 to passes - 1 do
  begin
    var o := v.Copy(0, v.Length);
    for var i := 1 to v.Length - 2 do v[i] := madd(scale(o[i - 1], 0.25), o[i], 0.5, o[i + 1], 0.25);
  end;
end;

type
  // A post between two windows: its centre line on the skin and half width.
  TPost = class
  public
    c: TVecArray;
    half: TFloatArray;
    // 0 standing proud of the lining, 1 sunk behind it (the ends).
    sink: TFloatArray;
    // Along the line, across it, and into the cabin: [t, s, d].
    ax: TVecArrays;
    // How far the face stands in from the skin.
    depth: TFloatArray;
    constructor Create(const ac: TVecArray; const ahalf, asink: TFloatArray; const aax: TVecArrays; const adepth: TFloatArray);
    function covers(const p: TVec; margin: Float): Boolean;
    function face(f: Float): TFace;
  end;
  TPostArray = array of TPost;

constructor TPost.Create(const ac: TVecArray; const ahalf, asink: TFloatArray; const aax: TVecArrays; const adepth: TFloatArray);
begin
  c := ac; half := ahalf; sink := asink; ax := aax; depth := adepth;
end;

// Whether a point of the skin lies at least `margin` inside the cover where it stands proud.
function TPost.covers(const p: TVec; margin: Float): Boolean;
begin
  for var i := 0 to c.Length - 1 do
    if (sink[i] < 0.5) and (vlength(sw.math.sub(c[i], p)) + margin < half[i]) then exit(true);
  result := false;
end;

// A face on the cover's crown at fraction f of its proud length, upright along the post.
function TPost.face(f: Float): TFace;
begin
  var proud: TIntArray := [];
  for var i := 0 to c.Length - 1 do if sink[i] < 0.5 then proud.Add(i);
  if c[proud[0]][1] > c[proud[proud.Length - 1]][1] then proud.Reverse;
  var i := proud[Round(MathRound((proud.Length - 1) * Min(Max(f, 0), 1)))];
  var t := ax[i][0]; var d := ax[i][2];
  result := TFace.Make(madd(c[i], d, depth[i] + 0.0048), cross(t, d), t);
end;

type
  TNear = record
    p: TVec;
    d: Float;
  end;

// The post where the openings `a` and `b` (edge rings) come within `maxgap`
// of each other; the cover laps `over` onto the glass either side, at least
// `minHalf` wide, and runs on `ext` past where the gap opens up.
function postBetween(const a, b: TVecArray; maxgap, over, minHalf, ext: Float): TPost;
begin
  var n := a.Length;
  var near: array of TNear := [];
  for var p in a do
  begin
    var q := b[0]; var best := Inf;
    for var x in b do
    begin
      var l := vlength(sw.math.sub(x, p));
      if l < best then
      begin
        best := l;
        q := x;
      end;
    end;
    var nr: TNear;
    nr.p := snap(scale(add(p, q), 0.5), false);
    nr.d := vlength(sw.math.sub(q, p));
    near.Add(nr);
  end;
  // The longest run (round the ring) where the openings are close.
  var start := 0;
  for var i := 0 to n - 1 do
    if near[i].d >= maxgap then
    begin
      start := i;
      break;
    end;
  var bestRun: array of TNear := [];
  var cur: array of TNear := [];
  for var k := 1 to n do
  begin
    var i := (start + k) mod n;
    if near[i].d < maxgap then cur.Add(near[i])
    else if cur.Length > 0 then
    begin
      if cur.Length > bestRun.Length then bestRun := cur;
      cur := [];
    end;
  end;
  if cur.Length > bestRun.Length then bestRun := cur;
  var c: TVecArray := [];
  var gap: TFloatArray := [];
  for var x in bestRun do
  begin
    c.Add(x.p);
    gap.Add(x.d);
  end;
  smoothV(c, 12);
  smoothN(gap, 12);
  // Even spacing along the line, then the ends carried on.
  var acc: TFloatArray := [0.0];
  for var k := 1 to c.Length - 1 do acc.Add(acc[k - 1] + vlength(sw.math.sub(c[k], c[k - 1])));
  var total := acc[acc.Length - 1];
  var m := Max(Ceil(total / 0.012), 2);
  var j := 0;
  var line: TVecArray := [];
  var half: TFloatArray := [];
  for var i := 0 to m do
  begin
    var s := (total * i) / m;
    while (j + 2 < acc.Length) and (acc[j + 1] < s) do Inc(j);
    var t := Min(Max((s - acc[j]) / Max(acc[j + 1] - acc[j], 1e-9), 0), 1);
    line.Add(snap(vlerp(c[j], c[j + 1], t), false));
    half.Add((gap[j] + (gap[j + 1] - gap[j]) * t) * 0.5 + over);
  end;
  // Carried on past each end, sinking into the lining as it goes.
  var sink: TFloatArray := [];
  for var i := 0 to line.Length - 1 do sink.Add(0);
  for var e := 0 to 1 do
  begin
    var p, q: TVec;
    if e = 0 then begin p := line[0]; q := line[3]; end
    else begin p := line[line.Length - 1]; q := line[line.Length - 4]; end;
    var d := normalize(sw.math.sub(p, q));
    var steps := Ceil(ext / 0.012);
    for var s := 1 to steps do
    begin
      var f := s / steps;
      var ep := snap(madd(p, d, ext * f), false);
      var h: Float;
      if e = 0 then h := half[0] else h := half[half.Length - 1];
      var k := smoothstep(0.15, 0.85, f);
      if e = 0 then
      begin
        line.Insert(0, ep);
        half.Insert(0, h);
        sink.Insert(0, k);
      end else
      begin
        line.Add(ep);
        half.Add(h);
        sink.Add(k);
      end;
    end;
  end;
  for var i := 0 to half.Length - 1 do half[i] := Max(half[i], minHalf);
  smoothN(half, 6);
  var nn := line.Length;
  var ax: TVecArrays := [];
  for var i := 0 to nn - 1 do
  begin
    var t := normalize(sw.math.sub(line[Min(i + 1, nn - 1)], line[Max(i - 1, 0)]));
    if t[1] < 0 then t := neg(t);
    var out := shellN(line[i], false);
    var d := normalize(madd(neg(out), t, dot(out, t)));
    var fr: TVecArray := [t, normalize(cross(t, d)), d];
    ax.Add(fr);
  end;
  // How deep the lining is along the cover's own axis: it stands 2 cm proud.
  var depth: TFloatArray := [];
  for var i := 0 to nn - 1 do
  begin
    var cc := line[i]; var d := ax[i][2];
    var t: Float := 0;
    while (t < 0.25) and not inCabin(madd(cc, d, t)) do t := t + 0.002;
    t := Min(Max(t, 0.04), 0.16);
    depth.Add(t + 0.02 - 0.034 * sink[i]);
  end;
  smoothN(depth, 10);
  result := TPost.Create(line, half, sink, ax, depth);
end;

// Flip every normal from vertex `start` on.
procedure flipFrom(m: TMesh; start: Integer);
begin
  for var i := start * 3 to m.nrm.Length - 1 do m.nrm[i] := -m.nrm[i];
end;

// The moulded cover over a post: a shallow box section from the glass on
// one side to the glass on the other, standing a little proud of the
// lining, with a seal along each edge and its ends closed.
procedure postCover(m: TMesh; p: TPost);
begin
  var n := p.c.Length;
  var frames := p.ax; var depth := p.depth;
  var rows: TSPRows := [];
  var seal0: TVecArray := [];
  var seal1: TVecArray := [];
  var arc: Float := 0;
  for var i := 0 to n - 1 do
  begin
    if i > 0 then arc := arc + vlength(sw.math.sub(p.c[i], p.c[i - 1]));
    var c := p.c[i]; var s := frames[i][1]; var d := frames[i][2]; var h := p.half[i]; var dd := depth[i];
    var side: TVecArray := [V2(h, 0.002), V2(h - 0.002, 0.008), V2(h - 0.009, dd * 0.45), V2(h - 0.018, dd - 0.011), V2(h - 0.025, dd - 0.003), V2(h - 0.036, dd), V2(h * 0.45, dd + 0.004)];
    var prof: TVecArray := [];
    for var q in side do prof.Add(V2(-q[0], q[1]));
    prof.Add(V2(0, dd + 0.0048));
    for var k := side.Length - 1 downto 0 do prof.Add(side[k]);
    var u: Float := 0;
    var row: TSPRow := [];
    for var j := 0 to prof.Length - 1 do
    begin
      var x := prof[j][0]; var y := prof[j][1];
      if j > 0 then u := u + Hypot2(x - prof[j - 1][0], y - prof[j - 1][1]);
      row.Add(SP(madd(c, s, x, d, y), arc, u, 0));
    end;
    rows.Add(row);
    seal0.Add(madd(c, s, -(h - 0.0005), d, 0.0025));
    seal1.Add(madd(c, s, h - 0.0005, d, 0.0025));
  end;
  var start := m.count;
  var nc := rows[0].Length;
  m.grid(POST_M, rows, false, false);
  var probe := start + (n div 2) * nc + (nc div 2);
  if dot(m.getNrm(probe), frames[n div 2][2]) < 0 then flipFrom(m, start);
  for var e := 0 to 1 do
  begin
    var i: Integer; var sg: Float;
    if e = 0 then begin i := 0; sg := -1; end else begin i := n - 1; sg := 1; end;
    var ring: TVecArray := [];
    for var r in rows[i] do ring.Add(r.p);
    var cen: TVec := [0.0, 0.0, 0.0];
    for var q in ring do cen := add(cen, q);
    cen := scale(cen, 1 / ring.Length);
    m.fan(POST_M, cen, ring, scale(frames[i][0], sg));
  end;
  m.tube(SEAL, seal0, lambda (t: Float): Float => 0.0042, 8, true);
  m.tube(SEAL, seal1, lambda (t: Float): Float => 0.0042, 8, true);
end;

type
  TScrewAt = record
    p, n: TVec;
    seed: Float;
  end;
  TScrewArray = array of TScrewAt;

  TRun = record
    g, t: TSPRows;
  end;

// One window's frame from inside: a rubber seal round the glass, the reveal
// straight in from the skin to the lining, and a moulded surround whose
// rounded lip laps over the lining's cut edge. Skips what a post covers.
// Returns where screws go.
function frameWindow(m: TMesh; k: Integer; const ring: TVecArray; const posts: TPostArray): TScrewArray;
var
  l0, nl, gl: TVec;
  fl: TPtFn;

  function onLin(a, h: Float): TVec;
  begin
    result := madd(walk(l0, gl, true, fl, a), nl, -h);
  end;

begin
  var fs: TPtFn := function (const p: TVec): Float begin result := winK(k, p); end;
  fl := function (const p: TVec): Float begin result := linK(k, p); end;
  var n := ring.Length;
  // How wide the surround can be before it meets the next window's.
  var w: TFloatArray := [];
  for var p in ring do w.Add(Min(Max((winOther(k, p) - 2 * TRIM_W) * 0.5 - 0.004, 0.012), 0.042));
  for var s := 0 to 7 do
  begin
    var o := w.Copy(0, w.Length);
    for var i := 0 to n - 1 do
    begin
      var a := o[(i + n - 1) mod n]; var b := o[i]; var c := o[(i + 1) mod n];
      w[i] := Min(a, Min(b, c)) * 0.5 + (a + b + c) / 6;
    end;
  end;
  var prof: TVecArray := [V2(-0.004, 0.0065), V2(-0.001, 0.0105), V2(0.004, 0.0125), V2(0.01, 0.0118), V2(0.3, 0.0085),
                          V2(0.55, 0.0055), V2(0.78, 0.003), V2(0.93, 0.0015), V2(1.0, 0.0006)];
  // Where a post hides the whole frame (out to the lining's cut) leave it out;
  // where it hides only part, the frame runs on under the post's side.
  var hidden: array of Boolean := [];
  for var p in ring do
  begin
    var hd := false;
    for var q in posts do if q.covers(p, TRIM_W + 0.006) then begin hd := true; break; end;
    hidden.Add(hd);
  end;
  // Start the loop where it is hidden, so runs don't wrap.
  var first := 0;
  for var i := 0 to n - 1 do
    if hidden[i] then
    begin
      first := i + 1;
      break;
    end;
  var runs: array of TRun := [];
  var sealRows: TSPRows := [];
  var trim: TSPRows := [];
  var screws: TScrewArray := [];
  var arc: Float := 0;
  var closed := true;
  for var hd in hidden do if hd then closed := false;
  var count := n;
  if closed then count := n + 1;
  for var s := 0 to count - 1 do
  begin
    var i := (first + s) mod n;
    var p := ring[i];
    if s > 0 then arc := arc + vlength(sw.math.sub(p, ring[(first + s - 1) mod n]));
    if hidden[i] then
    begin
      if sealRows.Length > 1 then
      begin
        var r: TRun; r.g := sealRows; r.t := trim;
        runs.Add(r);
      end;
      sealRows := [];
      trim := [];
      continue;
    end;
    var ns := shellN(p, false);
    var g := gradOn(p, ns, fs);
    l0 := snap(p, true);
    nl := shellN(l0, true);
    gl := gradOn(l0, nl, fl);
    sealRows.Add([
      SP(madd(p, g, -0.01, ns, -0.0012), arc, 0, 0),
      SP(madd(p, g, -0.008, ns, -0.0042), arc, 0.003, 0),
      SP(madd(p, g, -0.004, ns, -0.0065), arc, 0.007, 0),
      SP(madd(p, g, 0.001, ns, -0.0075), arc, 0.012, 0)
    ]);
    var lip := onLin(-0.004, 0.0065);
    var a0 := madd(p, g, 0.0005, ns, -0.006);
    var row: TSPRow := [SP(a0, arc, 0, 0)];
    for var t in [0.33, 0.66] do row.Add(SP(vlerp(a0, lip, t), arc, 0.1 * t, 0));
    for var ah in prof do
    begin
      var a := ah[0];
      if a > 0.02 then a := a * w[i];
      row.Add(SP(onLin(a, ah[1]), arc, 0.12 + a, 0));
    end;
    trim.Add(row);
    if (fract(arc / 0.32) < 0.01 / 0.32) and (arc > 0.05) then
    begin
      var sc: TScrewAt;
      sc.p := onLin(0.55 * w[i], 0.0061);
      sc.n := neg(nl);
      sc.seed := arc + k * 7;
      screws.Add(sc);
    end;
  end;
  if sealRows.Length > 1 then
  begin
    var r: TRun; r.g := sealRows; r.t := trim;
    runs.Add(r);
  end;
  for var run in runs do
    for var e := 0 to 1 do
    begin
      var rows: TSPRows; var mm: TMat; var probe: Integer; var lin: Boolean;
      if e = 0 then begin rows := run.g; mm := SEAL; probe := 2; lin := false; end
      else begin rows := run.t; mm := SURROUND; probe := 5; lin := true; end;
      var start := m.count;
      var nc := rows[0].Length;
      m.grid(mm, rows, false, false);
      // Face the cabin.
      var vi := start + (rows.Length div 2) * nc + probe;
      var into := neg(shellN(m.getPos(vi), lin));
      if dot(m.getNrm(vi), into) < 0 then flipFrom(m, start);
      // Along the windshield's bottom the surround is part of the glareshield:
      // the same black flock right up to the glass, no beige sill in the view.
      if (k = 0) and (e = 1) then
      begin
        var ws := WSHIELD;
        var a := ws[0]; var b := ws[1];
        for var i := start to m.count - 1 do
        begin
          var x := Abs(m.pos[i * 3]); var y := m.pos[i * 3 + 1];
          var t := Min(Max((x - a[0]) / (b[0] - a[0]), 0), 1);
          if y > a[1] + (b[1] - a[1]) * t + 0.03 then continue;
          m.col[i * 4] := GLARE.col[0];
          m.col[i * 4 + 1] := GLARE.col[1];
          m.col[i * 4 + 2] := GLARE.col[2];
          m.mat[i * 4] := mat.FABRIC;
        end;
      end;
    end;
  result := screws;
end;

// A screw in a cup washer, painted over with the trim.
procedure trimScrew(m: TMesh; const p, n: TVec; seed: Float);
begin
  m.lathe(mt(mat.PLASTIC, 0.27, 0.25, 0.215), p, n, [V2(0.0048, 0), V2(0.0048, 0.0005), V2(0.0035, 0.0013), V2(0, 0.0013)], 14, false);
  m.screw(mt(mat.SCREW, 0.3, 0.28, 0.25).x(1), madd(p, n, 0.001), n, 0.0027, seed);
end;

procedure windowFittings(m: TMesh; const rings: TVecArrays; fwd, aft: TPost); forward;

procedure windowFrames(m: TMesh);
begin
  var rings: TVecArrays := [edgeRing(0), edgeRing(1), edgeRing(2)];
  var left: TVecArray := [];
  for var p in rings[0] do left.Add([-p[0], p[1], p[2]]);
  // The centre post between the windshields, and on each side the post
  // between the windshield and the first side window and the one between
  // the side windows.
  var centre := postBetween(rings[0], left, 0.17, 0.04, 0.085, 0.1);
  var fwd := postBetween(rings[0], rings[1], 0.12, 0.045, 0.072, 0.1);
  var aft := postBetween(rings[1], rings[2], 0.16, 0.042, 0.07, 0.14);
  postCover(m, centre);
  var side := TMesh.Create;
  postCover(side, fwd);
  postCover(side, aft);
  var screws: TScrewArray := [];
  var posts: TPostArray := [centre, fwd, aft];
  for var k := 0 to 2 do
    for var sc in frameWindow(side, k, rings[k], posts) do screws.Add(sc);
  for var sc in screws do trimScrew(side, sc.p, sc.n, sc.seed);
  windowFittings(side, rings, fwd, aft);
  m.append(side.mirrorX);
  m.append(side);
  // A deviation card under the standby compass at the top of the centre post.
  var f := centre.face(0.94);
  rect(m, mt(mat.PLASTIC, 0.05, 0.05, 0.05), f.atH(0, 0, 0.0008), f.ax, f.ay, 0.034, 0.026);
  rect(m, legendMat(style.PLACARD, 0, [0.8, 0.79, 0.74]), f.atH(0, 0, 0.0016), f.ax, f.ay, 0.03, 0.022);
  for var uv in [V2(-0.028, 0.02), V2(0.028, 0.02), V2(-0.028, -0.02), V2(0.028, -0.02)] do
    m.screw(SCREW_BLACK, f.atH(uv[0], uv[1], 0.0012), f.n, 0.0018, uv[0] * 31 + uv[1]);
end;

// The lining `a` metres out beyond window k's cut, out from its edge point
// p, and the way into the cabin there: [q, n].
function beyond(k: Integer; const p: TVec; a: Float): TVecArray;
begin
  var fl: TPtFn := function (const q: TVec): Float begin result := linK(k, q); end;
  var l0 := snap(p, true);
  var nl := shellN(l0, true);
  var q := walk(l0, gradOn(l0, nl, fl), true, fl, a);
  result := [q, neg(shellN(q, true))];
end;

// A face lying on the lining at q (normal `n` into the cabin), its x axis
// along the station (aft), raised by h.
function liningFace(const q, n: TVec; h: Float): TFace;
begin
  var ax := normalize(madd(ZV, n, -n[2]));
  result := TFace.Make(madd(q, n, h), ax, cross(n, ax));
end;

function mean(const pts: TVecArray): TVec;
begin
  var c: TVec := [0.0, 0.0, 0.0];
  for var p in pts do c := add(c, p);
  result := scale(c, 1 / pts.Length);
end;

// A rounded rectangle outline, half sizes hx, hy and corner radius r.
function outlineRr(hx, hy, r: Float): TVecArray;
begin
  result := [];
  var cs: TVecArray := [V2(1, 1), V2(-1, 1), V2(-1, -1), V2(1, -1)];
  for var q := 0 to 3 do
  begin
    var c: TVec := [cs[q][0] * (hx - r), cs[q][1] * (hy - r)];
    for var i := 0 to 6 do
    begin
      var a := (q + i / 6) * FRAC_PI_2_;
      result.Add([c[0] + Cos(a) * r, c[1] + Sin(a) * r]);
    end;
  end;
end;

// What hangs round the windows: flood lights along the windshield header,
// the sun visors stowed above the side windows on their tracks, the No. 2
// window's slide rails and its opening handle, gaspers on the posts.
procedure windowFittings(m: TMesh; const rings: TVecArrays; fwd, aft: TPost);
var
  hf: TFace;
  side: Float;

  function at(u, v, h: Float): TVec;
  begin
    result := hf.atH(u * side, v, h);
  end;

begin
  var black := mt(mat.PLASTIC, 0.035, 0.034, 0.033);
  var none: TVecArrays := [];
  // Flood lights: four swivelling cans on the header over each windshield,
  // aimed down at the glareshield and the panel.
  var xts: TFloatArray := [0.5, 0.6, 0.7, 0.8];
  for var k := 0 to 3 do
  begin
    var xt := xts[k];
    var found := false;
    var p: TVec;
    for var q in rings[0] do
      if Abs(q[0] - xt) < 0.012 then
        if (not found) or (q[1] >= p[1]) then
        begin
          p := q;
          found := true;
        end;
    if not found then continue;
    var qn := beyond(0, p, 0.062);
    var q := qn[0]; var n := qn[1];
    m.lathe(black, q, n, [V2(0.016, -0.002), V2(0.016, 0.002), V2(0.012, 0.005), V2(0, 0.006)], 16, false);
    var ball := madd(q, n, 0.008);
    m.dome(black, madd(ball, n, -0.003), n, 0.0075, 0.0075, 10, 0);
    var aim := normalize(sw.math.sub([xt * 0.55, 3.1, EYE[2] - 0.8 + k * 0.05], ball));
    var can := madd(ball, aim, 0.007);
    m.lathe(black, can, aim, [V2(0, 0), V2(0.01, 0), V2(0.012, 0.008), V2(0.012, 0.027), V2(0.0125, 0.0285), V2(0.0125, 0.031), V2(0.0102, 0.031)], 16, false);
    m.disc(mt(mat.PLASTIC, 0.16, 0.15, 0.13), madd(can, aim, 0.0295), aim, YV, 0.0103, 16);
    // The cooling ribs round the back of the can.
    for var r := 0 to 2 do m.lathe(black, madd(can, aim, 0.01 + r * 0.005), aim, [V2(0.0121, 0), V2(0.0129, 0.001), V2(0.0121, 0.002)], 16, true);
  end;

  // Sun visor stowed flat against the ceiling over the No. 2 window, on a
  // track running fore and aft.
  var c1 := mean(rings[1]);
  var top: TVec;
  var foundTop := false;
  for var p in rings[1] do
    if (Abs(p[2] - c1[2]) < 0.02) and (p[1] > c1[1]) then
      if (not foundTop) or (p[1] >= top[1]) then
      begin
        top := p;
        foundTop := true;
      end;
  var qn := beyond(1, top, 0.13);
  var f := liningFace(qn[0], qn[1], 0.016);
  var visor := outlineRr(0.15, 0.08, 0.025);
  var rim := outlineRr(0.156, 0.086, 0.029);
  m.slab(black, rim, [visor.Copy(0, visor.Length)], f.atH(0, 0, 0.0025), f.ax, f.ay, 0.006);
  m.slab(mt(mat.PAINT, 0.075, 0.068, 0.058), visor, none, f.atH(0, 0, 0.001), f.ax, f.ay, 0.003);
  // Its arm to the carriage on the track, the track screwed to the ceiling.
  var tqn := beyond(1, top, 0.225);
  var tf := liningFace(tqn[0], tqn[1], 0);
  var rail: TVecArray := [];
  for var j := 0 to 8 do
  begin
    var p := snap(tf.at(-0.13 + j * 0.04, 0), true);
    rail.Add(madd(p, shellN(p, true), -0.006));
  end;
  m.tube(mt(mat.ALU, 0.36, 0.36, 0.37), rail, lambda (t: Float): Float => 0.005, 8, true);
  for var j in [1, 4, 7] do m.screw(SCREW_STEEL, madd(rail[j], tf.n, 0.0048), tf.n, 0.0018, j);
  var car := tf.atH(-0.07, 0, 0.01);
  m.rbox(black, car, [0.02, 0.011, 0.009], 0.004, tf.rot);
  var hinge := f.atH(-0.07, 0.083, 0.004);
  m.tube(black, [car, hinge], lambda (t: Float): Float => 0.004, 8, true);
  m.lathe(CHROME, hinge, f.ax, [V2(0.0055, -0.018), V2(0.0055, 0.018)], 10, false);

  // The No. 2 window slides aft to open: rails along its sill and head.
  var fs: TPtFn := function (const p: TVec): Float begin result := winK(1, p); end;
  for var upper in [false, true] do
  begin
    var pts: TVecArray := [];
    for var p in rings[1] do
      if (Abs(p[2] - c1[2]) < 0.2) and ((p[1] > c1[1]) = upper) then pts.Add(p);
    pts.Sort(function (a, b: TVec): Integer begin result := Sign(a[2] - b[2]); end);
    var rl: TVecArray := [];
    var i := 0;
    while i < pts.Length do
    begin
      var p := pts[i];
      var ns := shellN(p, false);
      var g := gradOn(p, ns, fs);
      rl.Add(madd(p, ns, -0.022, g, -0.006));
      i := i + 3;
    end;
    if rl.Length > 2 then m.tube(mt(mat.ALU, 0.42, 0.42, 0.43), rl, lambda (t: Float): Float => 0.0045, 8, true);
  end;
  // Its handle low on the post ahead of it: a cast housing, the crank
  // folded down, the red-tipped lock lever and the placard.
  var pf := fwd.face(0.3);
  side := sgn(dot(sw.math.sub(c1, pf.o), pf.ax));
  hf := pf.sub(side * 0.004, 0, 0);
  m.rbox(black, at(0, 0, 0.01), [0.026, 0.045, 0.012], 0.008, hf.rot);
  var hub := at(0, 0.012, 0.024);
  m.lathe(CHROME, madd(hub, hf.n, -0.004), hf.n, [V2(0.013, 0), V2(0.013, 0.006), V2(0.01, 0.009), V2(0, 0.009)], 14, false);
  var tip := at(0.008, -0.085, 0.03);
  m.tube(black, [madd(hub, hf.n, 0.004), at(0.004, -0.04, 0.03), tip], lambda (t: Float): Float => 0.0058 - 0.0015 * t, 8, true);
  m.lathe(black, tip, hf.n, [V2(0.0075, 0), V2(0.0085, 0.012), V2(0.0078, 0.026), V2(0, 0.028)], 12, true);
  var lock: TVecArray := [at(-0.012, -0.02, 0.02), at(-0.026, -0.035, 0.024)];
  m.tube(black, lock, lambda (t: Float): Float => 0.0042, 8, true);
  m.dome(mt(mat.PAINT, 0.55, 0.05, 0.04), lock[1], normalize(sw.math.sub(lock[1], lock[0])), 0.0055, 0.008, 10, 0);
  rect(m, legendMat(style.PLACARD, 0, [0.8, 0.79, 0.74]), at(0, 0.075, 0.0012), hf.ax, hf.ay, 0.022, 0.016);

  // Gaspers on the posts, at shoulder height.
  for var pi_ := 0 to 1 do
  begin
    var post: TPost; var fr: Float;
    if pi_ = 0 then begin post := fwd; fr := 0.42; end else begin post := aft; fr := 0.55; end;
    var pf2 := post.face(fr);
    var c := pf2.atH(0, 0, 0);
    var nn := pf2.n;
    m.lathe(mt(mat.PLASTIC, 0.2, 0.19, 0.17), c, nn, [V2(0.026, -0.001), V2(0.026, 0.004), V2(0.022, 0.01), V2(0.016, 0.012)], 18, true);
    var aim := normalize(madd(scale(nn, 0.85), normalize(sw.math.sub(EYE, c)), 0.5));
    m.dome(mt(mat.PLASTIC, 0.16, 0.155, 0.14), madd(c, nn, 0.006), aim, 0.0155, 0.012, 14, 0);
    m.lathe(CHROME, madd(c, nn, 0.006, aim, 0.01), aim, [V2(0.0065, 0), V2(0.0065, 0.008), V2(0.0045, 0.009), V2(0, 0.009)], 12, false);
  end;
end;

procedure floor_(m: TMesh);
begin
  var z0 := bz(D_FRONT) - TUCK; var z1 := bz(D_BACK) + TUCK;
  m.patch(CARPET, 60, 24, false, function (a, c: Float): TSP
    begin
      var z := z0 + (z1 - z0) * a;
      var x := (c - 0.5) * 2 * (linX(z, FLOOR_Y) + 0.01);
      result := SP([x, FLOOR_Y, z], z, x, 0);
    end);
  // Seat tracks either side of each pilot, scuff plates at the side walls.
  for var sx in [-1.0, 1.0] do
    for var dx in [-0.17, 0.17] do
      m.rbox(ALU.pat(pat.KNURL), [sx * Abs(EYE[0]) + dx, FLOOR_Y + 0.006, EYE[2] - 0.05], [0.016, 0.006, 0.42], 0.002, Q_ID);
end;

// ---------------------------------------------------------------- main instrument panel

// The main panel's face: displays centred at v = 0.
function mainFace: TFace;
begin
  var tilt := 0.17;
  result := TFace.Make([0, EYE[1] - 0.47, EYE[2] - 0.82], XV, [0, Cos(tilt), -Sin(tilt)]);
end;

// Display units: half size of the bezel, and where they sit (u).
function DU: Float; begin result := 0.11; end;
function PFD_U: Float; begin result := 0.55; end;
function ND_U: Float; begin result := 0.33; end;

function mainPanel(m: TMesh): TFace;
begin
  var f := mainFace;
  var none: TVecArrays := [];
  // The panel itself: a wide band behind the displays, the centre running
  // down to meet the pedestal, angled wings at the ends.
  var top := 0.175;
  var bot := -0.2;
  var out: TVecArray := [V2(-0.9, top), V2(0.9, top), V2(0.97, bot), V2(0.145, bot), V2(0.145, -0.43), V2(-0.145, -0.43), V2(-0.145, bot), V2(-0.97, bot)];
  m.slab(PANEL_DK, out, none, f.o, f.ax, f.ay, 0.03);
  // A lip along the bottom edge of the outboard panels.
  for var sx in [-1.0, 1.0] do
  begin
    var a := f.atH(sx * 0.15, bot, 0.005);
    var c := f.atH(sx * 0.96, bot, 0.005);
    m.tube(PANEL, [a, c], lambda (t: Float): Float => 0.012, 10, true);
  end;

  var g := f.sub(0, 0, 0);
  // Six displays.
  for var sx in [-1.0, 1.0] do
  begin
    display(m, g, sx * PFD_U, 0, DU, screen.PFD, sx * 4);
    display(m, g, sx * ND_U, 0, DU, screen.ND, sx * 8);
  end;
  display(m, g, 0, 0, DU, screen.EICAS, 20);
  display(m, g, 0, -0.285, DU * 0.98, screen.EICAS2, 24);

  // Standby instruments between the captain's ND and the EICAS: airspeed,
  // attitude, altimeter, stacked.
  var su := -0.18;
  plate(m, g, -0.222, -0.112, -0.114, 0.112, 31);
  plate(m, g, -0.222, -0.19, -0.145, -0.112, 35);
  var gi := g.sub(0, 0, 0.0043);
  instrument(m, gi, su, 0.017, 0.024, 0, 32);
  instrument(m, gi, su, -0.06, 0.028, 1, 33);
  instrument(m, gi, su, -0.137, 0.024, 2, 34);
  // Right of the EICAS: the gear lever panel with its lock override and
  // the alternate gear extension switches, the flap limit placard over it.
  plate(m, g, 0.114, -0.112, 0.222, 0.112, 41);
  var gp := g.sub(0, 0, 0.0043);
  rect(m, mt(mat.PLASTIC, 0.012, 0.012, 0.012), gp.atH(0.15, 0, 0.0005), f.ax, f.ay, 0.011, 0.075);
  legend(m, gp, 0.198, 0.089, 0.018, 0.016, style.TEXT2, sid('FLAPS'));
  word(m, gp, 0.135, 0.068, 0.0045, 'UP');
  word(m, gp, 0.135, 0, 0.0045, 'OFF');
  word(m, gp, 0.135, -0.068, 0.0045, 'DN');
  rbutton(m, gp, 0.195, 0.03, 0.006, BTN);
  word(m, gp, 0.195, 0.045, 0.0035, 'LOCK OVRD');
  pbutton(m, gp, 0.195, -0.02, 0.011, 0.01, style.BUTTON, sid('NOSE/BODY'));
  pbutton(m, gp, 0.195, -0.055, 0.011, 0.01, style.BUTTON, sid('WING'));
  word(m, gp, 0.195, -0.075, 0.0032, 'ALTN');

  // Above the displays: heading reference and display source switches over
  // each pilot's pair, the clocks outboard, warning lights.
  for var sx in [-1.0, 1.0] do
  begin
    var s := sx * 10;
    plate(m, g, sx * 0.665 - 0, 0.112, sx * 0.22, 0.172, 50 + s);
    var gq := g.sub(0, 0, 0.0043);
    var srcs: TIntArray := [sid('EIU'), sid('FMC'), sid('IRS'), sid('NAV')];
    for var k := 0 to 3 do
    begin
      var u := sx * (0.29 + k * 0.09);
      knob(m, gq, u, 0.136, 0.0058, s + k, true);
      legend(m, gq, u, 0.159, 0.017, 0.0033, style.TEXT, srcs[k]);
    end;
    // Outboard: the clock, master warning and caution, the panel light knobs.
    var oo := sx * 0.78;
    plate(m, g, sx * 0.665, -0.19, sx * 0.88, 0.172, 60 + s);
    instrument(m, gq, oo, 0.075, 0.032, 14, 61 + s);
    readout(m, gq.sub(0, 0, 0.011), oo, 0.062, 0.014, 0.0055, screen.CLOCK);
    pbutton(m, gq, oo - 0.03, -0.012, 0.016, 0.011, style.BUTTON_LIT, sid('WARNING'));
    pbutton(m, gq, oo + 0.03, -0.012, 0.016, 0.011, style.BUTTON, sid('CAUTION'));
    var lights: TIntArray := [sid('PANEL'), sid('FLOOD'), sid('DSPL')];
    for var k := 0 to 2 do
    begin
      knob(m, gq, oo + (k - 1) * 0.04, -0.085, 0.0055, s + 20 + k, true);
      legend(m, gq, oo + (k - 1) * 0.04, -0.062, 0.016, 0.003, style.TEXT, lights[k]);
    end;
    pbutton(m, gq, oo, -0.15, 0.02, 0.012, style.BUTTON, sid('GND PROX'));
    // Under each pilot's pair: the ground proximity panel and the
    // display select switches.
    plate(m, g, sx * 0.665, -0.19, sx * 0.222, -0.112, 70 + s);
    // (747-400: the GPWS inhibit and override switches, the inboard and
    // lower display selectors.)
    var btn: TStrArray := ['G/S INHB', '', 'FLAP OVRD', '', 'GEAR OVRD'];
    var cap: TStrArray := ['GND PROX', 'INBD CRT', 'GND PROX', 'LWR CRT', 'GND PROX'];
    for var k := 0 to 4 do
    begin
      var u := sx * (0.27 + k * 0.085);
      if k mod 2 = 0 then pbutton(m, gq, u, -0.145, 0.012, 0.0105, style.BUTTON, sid(btn[k]))
      else toggle(m, gq, u, -0.148, k = 1);
      legend(m, gq, u, -0.126, 0.018, 0.003, style.TEXT, sid(cap[k]));
    end;
  end;
  // Over the EICAS: the EICAS event record button and the brake pressure gauge.
  plate(m, g, -0.114, 0.112, 0.114, 0.172, 80);
  var gq := g.sub(0, 0, 0.0043);
  for var k := 0 to 3 do annunciator(m, gq, -0.075 + k * 0.05, 0.142, 0.016, 0.009, 0, false);
  // Under the upper EICAS, the autobrake selector.
  plate(m, g, -0.145, -0.17, 0.145, -0.112, 90);
  knob(m, gq, -0.06, -0.142, 0.009, 91, true);
  legend(m, gq, -0.06, -0.12, 0.03, 0.0032, style.TEXT, sid('AUTOBRAKES'));
  pbutton(m, gq, 0.05, -0.142, 0.013, 0.011, style.BUTTON, sid('EICAS'));
  pbutton(m, gq, 0.09, -0.142, 0.013, 0.011, style.BUTTON, sid('STAT'));
  result := f;
end;

// ---------------------------------------------------------------- glareshield and the mode control panel

// The autopilot's knobs and buttons are mouse targets (not in Rust's deck:
// the web port's own): each its own fixed piece, the target on its face.
procedure mcpHot(b: TBuilder; e: TFace; const name: String; u, v, z, r: Float; click, wheel: Variant; k: TMesh);
begin
  var i := b.fixed(name, G_ENGINE, k);
  b.pieces[i].hotspot := hot(e.atH(u, v, z), r, click, JNull, wheel);
end;

procedure mcpButton(b: TBuilder; e: TFace; u, v, hw, hh: Float; st: Integer; const s, id: String);
begin
  var k := TMesh.Create;
  pbutton(k, e, u, v, hw, hh, st, sid(s));
  mcpHot(b, e, 'mcp button', u, v, 0.009, Max(hw, hh) + 0.002, id, JNull, k);
end;

procedure mcpKnob(b: TBuilder; e: TFace; u, v, r, seed: Float; star: Boolean; wheel: Variant);
begin
  var k := TMesh.Create;
  knob(k, e, u, v, r, seed, star);
  mcpHot(b, e, 'mcp knob', u, v, 0.011, r + 0.003, JNull, wheel, k);
end;

procedure glareshield(m: TMesh; f: TFace; b: TBuilder);
begin
  // The MCP's face: under the glareshield's lip, leaning back.
  var lip := f.atH(0, 0.175, 0);
  var mcpT := 0.38;
  var mcp := TFace.Make(add(lip, [0, 0.006, 0.135]), XV, [0, Cos(mcpT), -Sin(mcpT)]);
  var mh := 0.058; // half height of the MCP strip
  var topEdge := mcp.at(0, mh + 0.004);

  // The shroud: a padded top from the MCP's top edge forward to the
  // windshield, the overhang either side over the displays.
  var zBack := topEdge[2] + 0.02;
  var zFront := bz(3.95);
  var yBack := topEdge[1] + 0.012;
  m.patch(GLARE, 48, 16, false, function (a, c: Float): TSP
    begin
      var t := c;
      var z := zBack + (zFront - zBack) * t;
      var x := (a - 0.5) * 2;
      // Lower toward the sides (the shroud curves down round the panel's wings) and forward.
      var y := yBack - 0.1 * t * t - 0.05 * Pow(x, 4) + 0.01 * (1 - x * x);
      var half := linX(z, y) - 0.012;
      var p := inside([x * Min(half, 1.05), y, z], 0.012);
      result := SP(p, x, z, 0);
    end);
  // The rounded aft edge of the shroud, over the MCP and out over the panel.
  var edge: TVecArray := [];
  for var k := 0 to 24 do
  begin
    var x := (k / 24 - 0.5) * 2;
    var y := yBack - 0.012 - 0.05 * Pow(x, 4) + 0.01 * (1 - x * x);
    edge.Add(inside([x * 1.02, y, zBack + 0.005 + 0.03 * x * x], 0.025));
  end;
  m.tube(GLARE, edge, lambda (t: Float): Float => 0.018, 10, true);
  // Its underside: a dark band from the edge down to the panel top.
  m.patch(GLARE, 24, 3, true, function (a, c: Float): TSP
    begin
      var x := (a - 0.5) * 2;
      var y := yBack - 0.03 - 0.05 * Pow(x, 4) + 0.01 * (1 - x * x);
      var e := inside([x * 1.02, y, zBack + 0.005 + 0.03 * x * x], 0.025);
      var p := f.atH(x * 0.9, 0.175, 0);
      result := SP(vlerp(e, [e[0], Min(p[1], e[1]), p[2]], c), x, c, 0);
    end);

  // The MCP box and its face.
  m.rbox(PANEL_DK, mcp.atH(0, 0, -0.03), [0.69, mh + 0.004, 0.03], 0.004, mcp.rot);
  var g := mcp.sub(0, 0, 0);
  // EFIS control panels at the ends, the MCP proper in the middle.
  for var sx in [-1.0, 1.0] do
  begin
    var c := sx * 0.375;
    plate(m, g, c - 0.093, -mh, c + 0.093, mh, 200 + sx);
    var e := g.sub(0, 0, 0.0043);
    // Minimums and baro knobs (concentric), mode and range selectors, map option buttons.
    knob(m, e, c - 0.062, 0.012, 0.0072, 201 + sx, false);
    readout(m, e, c - 0.062, -0.025, 0.012, 0.0045, screen.EFIS_MINS);
    legend(m, e, c - 0.062, 0.042, 0.012, 0.0032, style.TEXT, sid('MINS'));
    knob(m, e, c + 0.062, 0.012, 0.0072, 202 + sx, false);
    legend(m, e, c + 0.062, 0.042, 0.012, 0.0032, style.TEXT, sid('BARO'));
    knob(m, e, c - 0.02, 0.008, 0.0068, 203 + sx, true);
    legend(m, e, c - 0.02, 0.042, 0.012, 0.0032, style.TEXT, sid('MAP'));
    knob(m, e, c + 0.022, 0.008, 0.0068, 204 + sx, true);
    legend(m, e, c + 0.022, 0.042, 0.014, 0.0032, style.TEXT, sid('RANGE'));
    var opts: TStrArray := ['WXR', 'STA', 'WPT', 'ARPT', 'DATA', 'POS', 'TERR'];
    for var k := 0 to opts.Length - 1 do
    begin
      var u := c - 0.075 + k * 0.025;
      rbutton(m, e, u, -0.037, 0.0052, BTN);
      legend(m, e, u, -0.024, 0.011, 0.0028, style.TEXT, sid(opts[k]));
    end;
  end;
  plate(m, g, -0.282, -mh, 0.282, mh, 210);
  var e := g.sub(0, 0, 0.0043);
  // Left to right: F/D switch, A/T arm, THR / SPD, IAS/MACH window and
  // knob, LNAV / VNAV / FL CH, HDG window, bank limit and HDG knob, HOLD,
  // V/S window and wheel, ALT window and knob, ALT HOLD, autopilot CMD
  // buttons, disengage bar, LOC / APP, F/D on the right.
  // Speed, heading, V/S and altitude knobs turn with the wheel; the mode
  // buttons do what the autopilot keys do (LNAV and LOC both the NAV mode,
  // which follows NAV 1; each CMD button the autopilot on or off).
  toggle(m, e, -0.268, -0.005, true);
  legend(m, e, -0.268, 0.024, 0.008, 0.0045, style.TEXT2, sid('F/D'));
  toggle(m, e, -0.238, 0.014, true);
  legend(m, e, -0.238, 0.041, 0.012, 0.003, style.TEXT, sid('A/T ARM'));
  pbutton(m, e, -0.238, -0.021, 0.0095, 0.0085, style.BUTTON, sid('THR'));
  mcpButton(b, e, -0.238, -0.044, 0.0095, 0.0085, style.BUTTON, 'SPD', 'ap_at');
  readout(m, e, -0.19, 0.022, 0.022, 0.0085, screen.MCP_IAS);
  legend(m, e, -0.19, 0.043, 0.017, 0.0032, style.TEXT, sid('IAS/MACH'));
  mcpKnob(b, e, -0.19, -0.022, 0.0088, 211, false, wheelOf('ap_spd_up', 'ap_spd_down'));
  rbutton(m, e, -0.215, -0.004, 0.0035, BTN);
  mcpButton(b, e, -0.142, 0.026, 0.0095, 0.0085, style.BUTTON_LIT, 'LNAV', 'ap_nav');
  pbutton(m, e, -0.142, 0.002, 0.0095, 0.0085, style.BUTTON_LIT, sid('VNAV'));
  pbutton(m, e, -0.142, -0.028, 0.0095, 0.0085, style.BUTTON, sid('FL CH'));
  readout(m, e, -0.09, 0.022, 0.02, 0.0085, screen.MCP_HDG);
  legend(m, e, -0.09, 0.043, 0.008, 0.0032, style.TEXT, sid('HDG'));
  mcpKnob(b, e, -0.09, -0.014, 0.0085, 212, true, wheelOf('ap_hdg_right', 'ap_hdg_left'));
  mcpButton(b, e, -0.09, -0.044, 0.0095, 0.0075, style.BUTTON, 'HOLD', 'ap_hdg');
  readout(m, e, -0.03, 0.022, 0.022, 0.0085, screen.MCP_VS);
  legend(m, e, -0.03, 0.043, 0.016, 0.0032, style.TEXT, sid('VERT SPD'));
  // The V/S thumbwheel.
  var vsw := TMesh.Create;
  vsw.lathe(CREAM.pat(pat.KNURL), madd(e.atH(-0.03, -0.014, 0.004), XV, -0.006), XV, [V2(0, 0), V2(0.011, 0), V2(0.011, 0.012), V2(0, 0.012)], 18, false);
  mcpHot(b, e, 'mcp vs wheel', -0.03, -0.014, 0.016, 0.013, JNull, wheelOf('ap_vs_up', 'ap_vs_down'), vsw);
  mcpButton(b, e, -0.03, -0.044, 0.0095, 0.0075, style.BUTTON, 'V/S', 'ap_vs');
  readout(m, e, 0.035, 0.022, 0.026, 0.0085, screen.MCP_ALT);
  legend(m, e, 0.035, 0.043, 0.008, 0.0032, style.TEXT, sid('ALT'));
  mcpKnob(b, e, 0.035, -0.014, 0.0088, 213, false, wheelOf('ap_alt_up', 'ap_alt_down'));
  mcpButton(b, e, 0.035, -0.044, 0.0095, 0.0075, style.BUTTON, 'HOLD', 'ap_alt');
  var cmds: TStrArray := ['CMD L', 'CMD C', 'CMD R'];
  for var k := 0 to 2 do
  begin
    var st := style.BUTTON;
    if k = 1 then st := style.BUTTON_LIT;
    mcpButton(b, e, 0.1 + k * 0.03, 0.018, 0.0105, 0.009, st, cmds[k], 'ap');
  end;
  legend(m, e, 0.13, 0.04, 0.02, 0.0032, style.TEXT, sid('CMD'));
  // The disengage bar.
  m.rbox(CREAM, e.atH(0.13, -0.022, 0.006), [0.04, 0.005, 0.004], 0.002, e.rot);
  legend(m, e, 0.13, -0.036, 0.022, 0.0028, style.TEXT, sid('DISENGAGE'));
  mcpButton(b, e, 0.2, 0.014, 0.0095, 0.0085, style.BUTTON, 'LOC', 'ap_nav');
  mcpButton(b, e, 0.2, -0.018, 0.0095, 0.0085, style.BUTTON, 'APP', 'ap_apr');
  toggle(m, e, 0.248, -0.005, true);
  legend(m, e, 0.248, 0.024, 0.008, 0.0045, style.TEXT2, sid('F/D'));
  // Display select panels at the strip's ends.
  for var sx in [-1.0, 1.0] do
  begin
    var c := sx * 0.585;
    plate(m, g, c - 0.104, -mh, c + 0.104, mh, 220 + sx);
    var dd := g.sub(0, 0, 0.0043);
    var pages: TStrArray := ['EICAS', 'ENG', 'STAT', 'ELEC/HYD', 'FUEL', 'ECS'];
    for var k := 0 to pages.Length - 1 do
      pbutton(m, dd, c - 0.075 + k * 0.03, 0.012, 0.0105, 0.0095, style.BUTTON, sid(pages[k]));
    pbutton(m, dd, c + 0.075, -0.026, 0.012, 0.009, style.BUTTON, sid('CANC'));
    pbutton(m, dd, c + 0.045, -0.026, 0.012, 0.009, style.BUTTON, sid('RCL'));
    legend(m, dd, c - 0.04, -0.03, 0.04, 0.004, style.TEXT, sid('EICAS'));
    legend(m, dd, c, 0.043, 0.05, 0.0035, style.TEXT, sid('DISPLAY SELECT'));
  end;
end;

// ---------------------------------------------------------------- pedestal

// The forward pedestal's CDU faces (right one; the left mirrors it).
function cduFace(sx: Float): TFace;
begin
  var a := 0.7;
  result := TFace.Make([sx * 0.218, EYE[1] - 0.775, EYE[2] - 0.475], XV, [0, Sin(a), -Cos(a)]);
end;

procedure cdu(m: TMesh; f: TFace; id: Integer; seed: Float);
begin
  var hw := 0.073; var hh := 0.114;
  m.rbox(PANEL_DK, f.atH(0, 0, -0.02), [hw, hh, 0.02], 0.004, f.rot);
  plate(m, f, -hw, -hh, hw, hh, seed);
  var g := f.sub(0, 0, 0.0043);
  // Screen, its line select keys either side, the keypad below.
  var sv := 0.052;
  m.rbox(FRAME, g.atH(0, sv, 0.001), [0.05, 0.044, 0.002], 0.003, g.rot);
  screenQuad(m, mt(mat.DISPLAY, 0, 0, 0).x(id), g.atH(0, sv, 0.0032), g.ax, g.ay, 0.044, 0.038);
  for var k := 0 to 5 do
  begin
    var v := sv + 0.031 - k * 0.0125;
    for var sx in [-1.0, 1.0] do
    begin
      m.rbox(BTN, g.atH(sx * 0.061, v, 0.002), [0.005, 0.0035, 0.0025], 0.001, g.rot);
      rect(m, mt(mat.PLASTIC, 0.6, 0.6, 0.6), g.atH(sx * 0.061, v, 0.0046), g.ax, g.ay, 0.003, 0.0006);
    end;
  end;
  // Function keys: three rows of five.
  var k0: TStrArray := ['INIT', 'REF', 'DEP ARR', 'ALTN', 'VNAV'];
  var k1: TStrArray := ['FIX', 'LEGS', 'HOLD', 'FMC', 'PROG'];
  var k2: TStrArray := ['MENU', 'NAV RAD', 'PREV PAGE', 'NEXT PAGE', 'EXEC'];
  var keys: array of TStrArray := [k0, k1, k2];
  for var r := 0 to 2 do
    for var c := 0 to 4 do
    begin
      var u := -0.052 + c * 0.026;
      var v := 0 - r * 0.017;
      m.rbox(BTN, g.atH(u, v, 0.0025), [0.011, 0.0065, 0.0028], 0.0015, g.rot);
      rect(m, legendMat(style.KEY, sid(keys[r][c]), [0.025, 0.025, 0.027]), g.atH(u, v, 0.0054), g.ax, g.ay, 0.0105, 0.006);
    end;
  // The alphabet and number keys.
  for var r := 0 to 5 do
    for var c := 0 to 4 do
    begin
      var u := -0.03 + c * 0.017;
      var v := -0.056 - r * 0.0105;
      m.rbox(BTN, g.atH(u, v, 0.0025), [0.0065, 0.0042, 0.0028], 0.0015, g.rot);
      rect(m, legendMat(style.KEY, 0, [0.025, 0.025, 0.027]), g.atH(u, v, 0.0054), g.ax, g.ay, 0.006, 0.004);
    end;
  for var r := 0 to 3 do
    for var c := 0 to 2 do
    begin
      var u := -0.062 + c * 0.011;
      var v := -0.056 - r * 0.013;
      m.rbox(mt(mat.PLASTIC, 0.5, 0.48, 0.42), g.atH(u, v, 0.0025), [0.0045, 0.0052, 0.0028], 0.002, g.rot);
    end;
  // Annunciators down the side (EXEC, MSG, OFST...)
  for var k := 0 to 3 do rect(m, legendMat(style.BUTTON, 0, [0.02, 0.02, 0.02]), g.atH(0.066, -0.06 - k * 0.012, 0.0005), g.ax, g.ay, 0.004, 0.0035);
end;

// The pedestal's stations (shared by the fixed part and the levers).
type
  TPedestal = record
    zf, zm, za, ytq, yaft: Float;
  end;

function pedestalAt: TPedestal;
begin
  var f := mainFace;
  var base := f.at(0, -0.43);
  result.zf := base[2] + 0.01;
  result.zm := EYE[2] - 0.33;
  result.za := EYE[2] + 0.86;
  result.ytq := EYE[1] - 0.8;
  result.yaft := EYE[1] - 0.86;
end;

// The pedestal: its forward part (CDUs and the thrust lever quadrant) and
// the aft part with the fuel control switches and the radio panels.
procedure pedestalFixed(m: TMesh; b: TBuilder);
var
  pd: TPedestal;

  // Sides and top as one shape swept from the panel to the aft end.
  function wAt(z: Float): Float;
  begin
    if z < pd.zm - 0.06 then result := 0.3
    else if z < pd.zm then result := 0.3 - ((z - (pd.zm - 0.06)) / 0.06) * 0.07
    else result := 0.23;
  end;

  function topAt(z: Float): Float;
  begin
    if z < pd.zm then result := pd.ytq else result := pd.ytq + (pd.yaft - pd.ytq) * ((z - pd.zm) / (pd.za - pd.zm));
  end;

begin
  pd := pedestalAt;
  var zf := pd.zf; var zm := pd.zm; var za := pd.za; var ytq := pd.ytq; var yaft := pd.yaft;
  // Forward pedestal body.
  var n := 40;
  var rows: TSPRows := [];
  for var i := 0 to n do
  begin
    var z := zf + ((za - zf) * i) / n;
    var w := wAt(z); var t := topAt(z);
    var pts: TVecArray := [v3(-w, FLOOR_Y, z), v3(-w, t - 0.015, z), v3(-w + 0.015, t, z), v3(w - 0.015, t, z), v3(w, t - 0.015, z), v3(w, FLOOR_Y, z)];
    var row: TSPRow := [];
    for var k := 0 to pts.Length - 1 do row.Add(SP(pts[k], z, k * 0.2, 0));
    rows.Add(row);
  end;
  m.grid(PANEL_DK, rows, false, true);
  // The aft end.
  begin
    var w := wAt(za);
    var t := topAt(za);
    m.quad(PANEL_DK, [v3(-w, FLOOR_Y, za), v3(w, FLOOR_Y, za), v3(w, t, za), v3(-w, t, za)]);
  end;

  // The CDUs.
  for var sx in [-1.0, 1.0] do
  begin
    var cf := cduFace(sx);
    // The wedge they sit on.
    m.rbox(PANEL_DK, cf.atH(0, 0, -0.06), [0.08, 0.12, 0.06], 0.004, cf.rot);
    cdu(m, cf, screen.CDU, 300 + sx);
  end;

  // The thrust lever quadrant: a hump between the CDUs with the lever slots.
  var tq0 := zf + 0.03;
  var tq1 := zm + 0.02;
  var qc: TVec := [0, ytq - 0.16, (tq0 + tq1) * 0.5];
  var qr := 0.21;
  var tqh := 0.145;
  m.patch(mt(mat.PLASTIC, 0.27, 0.235, 0.19).pat(pat.PANEL), 16, 8, true, function (a, c: Float): TSP
    begin
      var ang := (a - 0.5) * 1.15;
      var x := (c - 0.5) * 2 * tqh;
      var p := add(qc, [x, Cos(ang) * qr, Sin(ang) * qr]);
      result := SP(p, x, ang, 0);
    end);
  for var sx in [-1.0, 1.0] do
  begin
    var ring: TVecArray := [];
    for var k := 0 to 16 do
    begin
      var a := (k / 16 - 0.5) * 1.15;
      ring.Add(add(qc, [sx * tqh, Cos(a) * qr, Sin(a) * qr]));
    end;
    var r2 := ring.Copy(0, ring.Length);
    r2.Add([sx * tqh, ytq - 0.01, ring[16][2]]);
    r2.Add([sx * tqh, ytq - 0.01, ring[0][2]]);
    m.fan(mt(mat.PLASTIC, 0.27, 0.235, 0.19), [sx * tqh, ytq + 0.02, qc[2]], r2, [sx, 0, 0]);
  end;
  // Slots for the four levers, the speedbrake and the flaps.
  for var x in [-0.075, -0.025, 0.025, 0.075, -0.125, 0.125] do
    m.patch(BTN, 12, 1, true, function (a, c: Float): TSP
      begin
        var ang := (a - 0.5) * 0.95;
        var p := add(qc, [x + (c - 0.5) * 0.008, Cos(ang) * (qr + 0.0006), Sin(ang) * (qr + 0.0006)]);
        result := SP(p, a, c, 0);
      end);
  // Scale marks along the flap gate.
  var angs: TFloatArray := [-0.4, -0.27, -0.14, -0.01, 0.12, 0.25, 0.38];
  var marks: TStrArray := ['UP', '1', '2', '3', '4', '25', '30'];
  for var k := 0 to angs.Length - 1 do
  begin
    var ang := angs[k];
    var p := add(qc, [0.137, Cos(ang) * (qr + 0.001), -Sin(ang) * (qr + 0.001)]);
    var nrm := normalize(sw.math.sub(sw.math.sub(p, qc), [0.137, 0, 0]));
    var ax := XV;
    var ay := cross(nrm, ax);
    rect(m, legendMat(style.TEXT, sid(marks[Min(k, 6)]), [0.27, 0.235, 0.19]), p, ax, neg(ay), 0.006, 0.0035);
  end;

  // Fuel control switches and the stabiliser trim cutouts behind the quadrant.
  var ft0 := TFace.Make([0, topAt(zm + 0.08) + 0.0005, zm + 0.08], XV, [0, 0, -1]);
  var ft := TFace.Make(ft0.o, XV, [0, (yaft - ytq) / (za - zm), -1]);
  plate(m, ft, -0.225, -0.05, 0.225, 0.055, 400);
  var g := ft.sub(0, 0, 0.0043);
  legend(m, g, -0.035, 0.038, 0.05, 0.0045, style.TEXT, sid('FUEL CONTROL'));
  // The four switches are one mouse target: RUN or CUTOFF together.
  var sw := TMesh.Create;
  var nums: TStrArray := ['1', '2', '3', '4'];
  for var k := 0 to 3 do
  begin
    var u := -0.11 + k * 0.05;
    var c := g.at(u, 0);
    sw.lathe(CHROME, c, g.n, [V2(0.009, 0), V2(0.009, 0.004), V2(0.004, 0.006), V2(0.004, 0.018)], 12, false);
    sw.dome(BTN, madd(c, g.n, 0.02, g.ay, 0.006), g.n, 0.011, 0.014, 14, 0);
    legend(m, g, u, -0.032, 0.008, 0.005, style.TEXT, sid(nums[k]));
  end;
  var piece := b.fixed('fuel control switches', G_ENGINE, sw);
  b.pieces[piece].hotspot := hot(madd(g.at(-0.035, 0), g.n, 0.02), 0.055, 'ignition', JNull, JNull);
  word(m, g, -0.035, 0.022, 0.004, 'RUN');
  word(m, g, -0.035, -0.04, 0.004, 'CUTOFF');
  for var k := 0 to 1 do guarded(m, g, 0.09 + k * 0.03, 0, true);
  legend(m, g, 0.105, 0.035, 0.03, 0.004, style.TEXT, sid('STAB TRIM'));
  // The alternate stabiliser trim switch: the wheel over it trims.
  var alt := TMesh.Create;
  toggle(alt, g, 0.175, 0, false);
  piece := b.fixed('alternate stab trim switch', G_ENGINE, alt);
  b.pieces[piece].hotspot := hot(madd(g.at(0.175, 0), g.n, 0.006), 0.02, JNull, JNull, wheelOf('trim_down', 'trim_up'));
  legend(m, g, 0.175, 0.03, 0.02, 0.0035, style.TEXT, sid('ALTN'));

  // The aft electronic panels: radio tuning, audio, the third CDU, weather
  // radar, transponder, the evacuation panel.
  var z0 := zm + 0.17;
  var pa := TFace.Make([0, topAt(z0) + 0.0005, z0], XV, [0, (yaft - ytq) / (za - zm), -1]);
  // Panels are 146 mm wide in three columns; heights in the usual multiples.
  var cols: TFloatArray := [-0.149, 0, 0.149];
  var heights: TVecArray := [V5(0.095, 0.115, 0.085, 0.095, 0.1), V5(0.24, 0.07, 0.095, 0.085, 0), V5(0.095, 0.115, 0.085, 0.095, 0.1)];
  for var ci := 0 to 2 do
  begin
    var cu := cols[ci];
    var v: Float := 0;
    for var k := 0 to heights[ci].Length - 1 do
    begin
      var h := heights[ci][k];
      if h <= 0 then break;
      var v0 := -(v + h); var v1 := -v;
      v := v + h;
      if -v0 > za - z0 + 0 then break;
      plate(m, pa, cu - 0.072, v0, cu + 0.072, v1, 500 + (ci * 10 + k));
      var gg := pa.sub(0, 0, 0.0043);
      var mid := (v0 + v1) * 0.5;
      var key := IntToStr(ci) + ',' + IntToStr(k);
      if key = '1,0' then
      begin
        // The centre CDU, flush with the pedestal.
        var cf := TFace.Create(gg.at(cu, mid), gg.ax, gg.ay);
        cdu(m, cf, screen.CDU_C, 520);
      end else if (key = '0,0') or (key = '2,0') then
      begin
        // Radio tuning panel: two frequency windows, transfer switch, knobs, mode buttons.
        readout(m, gg, cu - 0.034, v1 - 0.022, 0.026, 0.0075, screen.RADIO);
        readout(m, gg, cu + 0.034, v1 - 0.022, 0.026, 0.0075, screen.RADIO);
        pbutton(m, gg, cu, v1 - 0.022, 0.0065, 0.006, style.BUTTON, 0);
        knob(m, gg, cu + 0.052, mid - 0.018, 0.0075, 530 + ci, false);
        var radios: TIntArray := [sid('VHF L'), sid('VHF C'), sid('VHF R'), sid('HF L'), sid('HF R')];
        for var bb := 0 to 4 do
          pbutton(m, gg, cu - 0.06 + bb * 0.02, mid - 0.016, 0.0072, 0.0058, style.BUTTON, radios[bb]);
      end else if (key = '0,1') or (key = '2,1') then
      begin
        // Audio control panel: mic select buttons with their volume knobs.
        for var bb := 0 to 5 do
        begin
          var u := cu - 0.055 + bb * 0.022;
          pbutton(m, gg, u, v1 - 0.02, 0.0075, 0.0065, style.BUTTON, 0);
          m.lathe(CREAM, gg.at(u, mid - 0.005), gg.n, [V2(0.0055, 0), V2(0.0055, 0.008), V2(0.004, 0.0095), V2(0, 0.0095)], 10, false);
          m.lathe(CREAM, gg.at(u, v0 + 0.025), gg.n, [V2(0.0055, 0), V2(0.0055, 0.008), V2(0.004, 0.0095), V2(0, 0.0095)], 10, false);
        end;
        knob(m, gg, cu + 0.05, v0 + 0.012, 0.006, 540 + ci, true);
      end else if key = '1,1' then
      begin
        readout(m, gg, cu - 0.02, mid, 0.022, 0.007, screen.XPDR);
        knob(m, gg, cu + 0.04, mid, 0.0065, 550, true);
        pbutton(m, gg, cu - 0.06, mid, 0.0065, 0.006, style.BUTTON, sid('TEST'));
      end else if key = '1,2' then
      begin
        // Weather radar: mode buttons, tilt and gain knobs.
        for var bb := 0 to 4 do pbutton(m, gg, cu - 0.05 + bb * 0.02, mid + 0.02, 0.0075, 0.0065, style.BUTTON, 0);
        knob(m, gg, cu - 0.03, mid - 0.018, 0.0075, 560, true);
        knob(m, gg, cu + 0.03, mid - 0.018, 0.0075, 561, true);
        legend(m, gg, cu - 0.03, mid + 0.002, 0.01, 0.003, style.TEXT, sid('TILT'));
        legend(m, gg, cu + 0.03, mid + 0.002, 0.01, 0.003, style.TEXT, sid('GAIN'));
      end else if key = '1,3' then
      begin
        // Evacuation command: a red guarded switch, the horn shutoff, its light.
        guarded(m, gg, cu - 0.03, mid, true);
        annunciator(m, gg, cu + 0.015, mid + 0.01, 0.013, 0.007, sid('EVAC'), false);
        rbutton(m, gg, cu + 0.05, mid, 0.006, BTN);
      end else
        populate(m, gg, cu - 0.068, v0 + 0.004, cu + 0.068, v1 - 0.004, 570 + (ci * 10 + k));
    end;
  end;
  // The cabin interphone handset at the very aft end.
  var hz := za - 0.06;
  var hy := topAt(hz) + 0.012;
  m.rbox(mt(mat.PLASTIC, 0.55, 0.53, 0.5), [0, hy, hz], [0.1, 0.012, 0.028], 0.01, Q_ID);
  m.tube(BTN, [v3(0.09, hy, hz), v3(0.12, hy - 0.03, hz + 0.02), v3(0.15, hy - 0.12, hz + 0.01)], lambda (t: Float): Float => 0.003, 6, true);
end;

// ---------------------------------------------------------------- moving controls

procedure levers(b: TBuilder);
begin
  var pd := pedestalAt;
  var zf := pd.zf; var zm := pd.zm; var ytq := pd.ytq;
  var qc: TVec := [0, ytq - 0.16, (zf + 0.03 + zm + 0.02) * 0.5];
  // The four thrust levers: a forward-bent arm, the cream knob, the
  // reverse lever riding on its front; numbered 1 to 4 left to right.
  for var k := 0 to 3 do
  begin
    var x := -0.075 + k * 0.05;
    var m := TMesh.Create;
    var piv: TVec := [x, qc[1], qc[2]];
    var arm: TVecArray := [add(piv, [0, 0.2, 0]), add(piv, [0, 0.3, 0.012]), add(piv, [0, 0.345, -0.005])];
    m.rbox(mt(mat.PLASTIC, 0.03, 0.03, 0.032), add(piv, [0, 0.25, 0.006]), [0.007, 0.06, 0.03], 0.004, qRotX(0.1));
    m.tube(ALU, arm, lambda (t: Float): Float => 0.0055, 8, false);
    var kc := add(piv, [0, 0.352, -0.01]);
    m.lathe(mt(mat.PLASTIC, 0.7, 0.67, 0.58), madd(kc, XV, -0.024), XV, [V2(0, 0), V2(0.016, 0), V2(0.018, 0.004), V2(0.014, 0.012), V2(0.013, 0.024), V2(0.014, 0.036), V2(0.018, 0.044), V2(0.016, 0.048), V2(0, 0.048)], 18, true);
    var piece := b.add('thrust lever', G_ENGINE, m, Anim.hinge(TDrive.Make(Input.Throttle, -0.55).offset(0.28)), piv, XV, -1);
    b.pieces[piece].hotspot := hot(sw.math.sub(kc, piv), 0.018, JNull, JNull, wheelOf('throttle_up', 'throttle_down'));
    var r := TMesh.Create;
    var rp := add(piv, [0, 0.27, -0.03]);
    r.rbox(BTN, add(rp, [0, 0.02, -0.005]), [0.006, 0.03, 0.006], 0.003, Q_ID);
    r.rbox(BTN.pat(pat.KNURL), add(rp, [0, 0.05, -0.012]), [0.012, 0.01, 0.008], 0.004, Q_ID);
    piece := b.add('reverse lever', G_ENGINE, r, Anim.hinge2(TDrive.Make(Input.Throttle, -0.55).offset(0.28), TDrive.Make(Input.Reverser, 0.9)), piv, XV, -1);
    b.pieces[piece].hotspot := hot(sw.math.sub(add(rp, [0, 0.05, -0.012]), piv), 0.014, JNull, 'reversers', JNull);
  end;
  // Speedbrake lever (left of the quadrant) and flap lever (right).
  var s := TMesh.Create;
  var sp: TVec := [-0.125, qc[1], qc[2]];
  s.tube(ALU, [madd(sp, YV, 0.2), add(sp, [0, 0.32, 0])], lambda (t: Float): Float => 0.004, 8, false);
  s.rbox(mt(mat.PLASTIC, 0.72, 0.7, 0.66), add(sp, [0, 0.335, -0.004]), [0.008, 0.032, 0.008], 0.006, qRotX(-0.2));
  var piece := b.add('speedbrake lever', G_ENGINE, s, Anim.hinge(TDrive.Make(Input.Spoiler(-1), 0.75).offset(-0.38)), sp, XV, -1);
  b.pieces[piece].hotspot := hot([0, 0.335, -0.004], 0.02, 'speedbrake', JNull, JNull);
  var fl := TMesh.Create;
  var fp: TVec := [0.125, qc[1], qc[2]];
  fl.tube(ALU, [madd(fp, YV, 0.2), add(fp, [0, 0.31, 0])], lambda (t: Float): Float => 0.0045, 8, false);
  fl.rbox(mt(mat.PLASTIC, 0.72, 0.7, 0.66), add(fp, [0, 0.322, 0]), [0.016, 0.012, 0.022], 0.006, Q_ID);
  piece := b.add('flap lever', G_ENGINE, fl, Anim.hinge(TDrive.Make(Input.FlapLever, 0.78).offset(-0.38)), fp, XV, -1);
  b.pieces[piece].hotspot := hot(scale(YV, 0.322), 0.02, JNull, JNull, wheelOf('flaps_up', 'flaps_down'));

  // The gear lever: a wheel-shaped knob on an arm that moves up and down.
  var f2 := mainFace;
  var gp := f2.atH(0.15, 0, 0.03);
  var g := TMesh.Create;
  g.tube(ALU, [madd(gp, f2.n, -0.02), madd(gp, f2.n, 0.03)], lambda (t: Float): Float => 0.005, 8, false);
  g.lathe(mt(mat.PLASTIC, 0.08, 0.075, 0.07), madd(gp, f2.n, 0.03, XV, -0.014), XV, [V2(0, 0), V2(0.016, 0), V2(0.02, 0.004), V2(0.02, 0.024), V2(0.016, 0.028), V2(0, 0.028)], 20, false);
  piece := b.add('gear lever', G_ENGINE, g, Anim.slide(TDrive.Make(Input.GearHandle, -0.055), f2.ay), gp, XV, -1);
  b.pieces[piece].hotspot := hot(scale(f2.n, 0.03), 0.021, 'gear', JNull, JNull);

  // The parking brake: a red T-handle on the pedestal, behind the
  // speedbrake lever at the quadrant's aft corner, pulled up to set.
  var pb: TVec := [-0.15, ytq, zm + 0.005];
  var p := TMesh.Create;
  p.tube(CHROME, [madd(pb, YV, -0.02), madd(pb, YV, 0.05)], lambda (t: Float): Float => 0.0035, 8, false);
  p.rbox(mt(mat.PLASTIC, 0.55, 0.06, 0.04), madd(pb, YV, 0.055), [0.022, 0.006, 0.007], 0.004, Q_ID);
  piece := b.add('parking brake', G_ENGINE, p, Anim.slide(TDrive.Make(Input.ParkingBrake, 0.025), YV), pb, YV, -1);
  b.pieces[piece].hotspot := hot(scale(YV, 0.055), 0.022, 'parking_brake', JNull, JNull);
end;

procedure columns(b: TBuilder);
begin
  for var sx in [-1.0, 1.0] do
  begin
    var x := sx * Abs(EYE[0]);
    var base: TVec := [x, FLOOR_Y, EYE[2] - 0.62];
    // The column, hinged at the floor.
    var c := TMesh.Create;
    var top: TVec := [x, EYE[1] - 0.58, EYE[2] - 0.5];
    c.lathe(COLUMN, base, YV, [V2(0.065, 0), V2(0.065, 0.02), V2(0.05, 0.04), V2(0.045, 0.06)], 18, false);
    c.tube(COLUMN, [madd(base, YV, 0.05), madd(top, YV, -0.03)], lambda (t: Float): Float => 0.042 - 0.006 * t, 16, false);
    c.lathe(mt(mat.PLASTIC, 0.06, 0.06, 0.06).pat(pat.KNURL), madd(base, YV, 0.06), YV, [V2(0.047, 0), V2(0.047, 0.08), V2(0.044, 0.09)], 18, false);
    c.rbox(COLUMN, top, [0.04, 0.035, 0.045], 0.02, Q_ID);
    var ci := b.add('control column', G_ENGINE, c, Anim.hinge(TDrive.Make(Input.Pitch, 0.09)), base, XV, -1);
    // The yoke: a wheel of two horns on a hub, a clipboard on top.
    var y := TMesh.Create;
    var hub := add(top, [0, 0.03, 0.04]);
    var n := normalize([0, 0.25, 1]);
    var rot := qArc(ZV, n);
    y.rbox(COLUMN, hub, [0.06, 0.05, 0.03], 0.02, rot);
    for var s in [-1.0, 1.0] do
    begin
      var pts: TVecArray := [];
      for var ac in [V2(0.03, -0.035), V2(0.1, -0.05), V2(0.15, -0.035), V2(0.172, 0.01), V2(0.168, 0.06), V2(0.152, 0.095)] do
        pts.Add(add(hub, qRotate(rot, [s * ac[0], ac[1], 0])));
      y.tube(COLUMN, pts, lambda (t: Float): Float => 0.017 + 0.004 * Sin(t * PI), 12, true);
      // Push-to-talk, autopilot disconnect, trim switches on the grips.
      y.dome(mt(mat.PLASTIC, 0.35, 0.03, 0.03), add(hub, qRotate(rot, [s * 0.156, 0.098, 0.012])), qRotate(rot, [0, 1, 0.4]), 0.006, 0.005, 10, 0);
      y.rbox(BTN, add(hub, qRotate(rot, [s * 0.152, 0.06, 0.018])), [0.005, 0.009, 0.004], 0.002, rot);
    end;
    // Checklist holder and the card.
    y.rbox(mt(mat.ALU, 0.55, 0.55, 0.56), add(hub, qRotate(rot, [0, 0.06, 0.03])), [0.04, 0.008, 0.006], 0.003, rot);
    y.rbox(mt(mat.PLASTIC, 0.78, 0.77, 0.72), add(hub, qRotate(rot, [0, 0.1, 0.036])), [0.038, 0.055, 0.0012], 0.001, rot);
    rect(y, legendMat(style.PLACARD, 0, [0.78, 0.77, 0.72]), add(hub, qRotate(rot, [0, 0.1, 0.0375])), qRotate(rot, XV), qRotate(rot, YV), 0.036, 0.053);
    y.disc(mt(mat.ALU, 0.6, 0.6, 0.62), add(hub, qRotate(rot, [0, 0, 0.031])), n, qRotate(rot, YV), 0.016, 18);
    b.add('yoke', G_ENGINE, y, Anim.hinge(TDrive.Make(Input.Roll, -0.8)), hub, n, ci);
    // Rudder pedals with their brake tops.
    for var dx in [-0.1, 0.1] do
    begin
      var p := TMesh.Create;
      var pv: TVec := [x + dx, FLOOR_Y + 0.42, EYE[2] - 1.02];
      var pc: TVec := [x + dx, FLOOR_Y + 0.18, EYE[2] - 0.95];
      p.tube(STEEL, [pv, pc], lambda (t: Float): Float => 0.011, 8, true);
      var tilt := qRotX(-0.35);
      p.rbox(mt(mat.ALU, 0.35, 0.35, 0.36), add(pc, [0, 0, 0.01]), [0.045, 0.085, 0.008], 0.006, tilt);
      p.rbox(RUBBER.pat(pat.KNURL), add(pc, [0, 0, 0.019]), [0.04, 0.075, 0.0025], 0.002, tilt);
      var sd := sgn(dx);
      var piece := b.add('rudder pedal', G_ENGINE, p, Anim.hinge2(TDrive.Make(Input.Yaw, sd * 0.18), TDrive.Make(Input.Brake(Round(sd)), 0.14)), pv, XV, -1);
      var hold := 'brake_right';
      if dx < 0 then hold := 'brake_left';
      b.pieces[piece].hotspot := hot(sw.math.sub(pc, pv), 0.038, JNull, hold, JNull);
    end;
  end;
  // The nose wheel tiller on the captain's side console.
  var t := TMesh.Create;
  var tc: TVec := [-0.93, FLOOR_Y + 0.62, EYE[2] - 0.3];
  t.lathe(mt(mat.PLASTIC, 0.05, 0.045, 0.04), tc, YV, [V2(0.012, 0), V2(0.012, 0.03), V2(0.07, 0.035), V2(0.075, 0.045), V2(0.07, 0.05), V2(0, 0.052)], 24, false);
  t.tube(mt(mat.PLASTIC, 0.05, 0.045, 0.04), [add(tc, [0.05, 0.05, 0]), add(tc, [0.05, 0.09, 0])], lambda (tt: Float): Float => 0.008, 8, true);
  b.add('tiller', G_ENGINE, t, Anim.hinge(TDrive.Make(Input.Steer, -1.8)), tc, YV, -1);
end;

// ---------------------------------------------------------------- overhead panel

procedure breakers(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float); forward;

procedure overhead(o: TMesh; b: TBuilder);
begin
  var m := o;
  // A box hanging from the ceiling from just behind the windshield to over
  // the seats: its forward face sloping, the aft one nearly level.
  var hw := 0.4;
  var z0 := bz(5.22);
  var zk := EYE[2] + 0.18;
  var z1 := EYE[2] + 0.95;
  var y0 := linTop(z0, hw) - 0.06;
  var yk := Min(linTop(zk, hw) - 0.13, y0 + 0.3);
  var y1 := yk + 0.04;
  // Seen from the seats the panels read with their tops aft (+X right,
  // up toward the tail), so they face down and back at the crew.
  var fwd := TFace.Make([0, (y0 + yk) * 0.5, (z0 + zk) * 0.5], XV, [0, yk - y0, zk - z0]);
  var aft := TFace.Make([0, (yk + y1) * 0.5, (zk + z1) * 0.5], XV, [0, y1 - yk, z1 - zk]);
  var lf := Sqrt(Sqr(zk - z0) + Sqr(yk - y0)) * 0.5;
  var la := Sqrt(Sqr(z1 - zk) + Sqr(y1 - yk)) * 0.5;
  // The box: sides up to the ceiling.
  for var sx in [-1.0, 1.0] do
  begin
    var x := sx * (hw + 0.012);
    var pts: TVecArray := [v3(x, y0, z0), v3(x, yk, zk), v3(x, y1, z1)];
    for var k := 0 to 1 do
    begin
      var a := pts[k]; var c := pts[k + 1];
      var ta := linTop(a[2], x) + 0.02; var tc := linTop(c[2], x) + 0.02;
      m.quad(PANEL_DK, [a, c, v3(x, tc, c[2]), v3(x, ta, a[2])]);
    end;
  end;
  m.quad(PANEL_DK, [v3(-hw - 0.012, y1, z1), v3(hw + 0.012, y1, z1), v3(hw + 0.012, linTop(z1, hw) + 0.02, z1), v3(-hw - 0.012, linTop(z1, hw) + 0.02, z1)]);
  m.quad(PANEL_DK, [v3(-hw - 0.012, y0, z0), v3(hw + 0.012, y0, z0), v3(hw + 0.012, linTop(z0, hw) + 0.02, z0), v3(-hw - 0.012, linTop(z0, hw) + 0.02, z0)]);
  m.rbox(PANEL_DK, fwd.atH(0, 0, -0.01), [hw + 0.012, lf, 0.01], 0.004, fwd.rot);
  m.rbox(PANEL_DK, aft.atH(0, 0, -0.01), [hw + 0.012, la, 0.01], 0.004, aft.rot);

  // Forward overhead, in the three columns of the real one, and the lights
  // along its forward edge.
  var cw := 0.255;
  var cus: TFloatArray := [-0.265, 0, 0.265];
  var nums: TStrArray := ['1', '2', '3', '4'];
  for var ci := 0 to 2 do
  begin
    var cu := cus[ci];
    var u0 := cu - cw * 0.5; var u1 := cu + cw * 0.5;
    if ci = 1 then
    begin
      // Fire handles across the top, engine start knobs, fuel jettison, the fuel panel.
      plate(m, fwd, u0, lf - 0.1, u1, lf - 0.005, 600);
      var g := fwd.sub(0, 0, 0.0043);
      for var k := 0 to 3 do
      begin
        var u := u0 + 0.035 + k * 0.0615;
        m.rbox(mt(mat.PLASTIC, 0.04, 0.04, 0.042), g.atH(u, lf - 0.045, 0.012), [0.011, 0.028, 0.012], 0.005, g.rot);
        rect(m, legendMat(style.BUTTON, sid('DISCH'), [0.03, 0.03, 0.03]), g.atH(u, lf - 0.045, 0.0242), g.ax, g.ay, 0.008, 0.02);
        legend(m, g, u, lf - 0.085, 0.014, 0.005, style.TEXT, sid(nums[k]));
      end;
      plate(m, fwd, u0, lf - 0.2, u1, lf - 0.1, 601);
      // The four engine start switches, one mouse target: held, the starters turn.
      var st := TMesh.Create;
      for var k := 0 to 3 do
      begin
        var u := u0 + 0.035 + k * 0.0615;
        st.lathe(BTN, g.at(u, lf - 0.125), g.n, [V2(0.011, 0), V2(0.011, 0.006), V2(0.009, 0.008), V2(0.009, 0.02), V2(0, 0.021)], 14, false);
        legend(m, g, u, lf - 0.108, 0.006, 0.0045, style.TEXT, sid(nums[k]));
        knob(m, g, u, lf - 0.17, 0.0062, 610 + k, true);
      end;
      var piece := b.fixed('engine start switches', G_ENGINE, st);
      b.pieces[piece].hotspot := hot(madd(g.at(u0 + 0.035 + 1.5 * 0.0615, lf - 0.125), g.n, 0.01), 0.06, JNull, 'starter', JNull);
      legend(m, g, cu, lf - 0.145, 0.03, 0.004, style.TEXT, sid('ENG START'));
      // Fuel panel with its flow lines.
      plate(m, fwd, u0, -lf + 0.11, u1, lf - 0.2, 602);
      legend(m, g, cu, (-lf + 0.11 + lf - 0.2) * 0.5, cw * 0.46, (2 * lf - 0.31) * 0.46, style.LINES, 0);
      for var r := 0 to 2 do
        for var k := 0 to 5 do
        begin
          var u := u0 + 0.03 + k * 0.039;
          var v := lf - 0.235 - r * 0.045;
          if v < -lf + 0.13 then continue;
          var st2 := style.BUTTON;
          if (r * 6 + k) mod 7 = 3 then st2 := style.BUTTON_ON;
          var lbl: Integer;
          if r = 0 then lbl := sid('X FEED') else lbl := sid('PUMPS');
          pbutton(m, g, u, v, 0.0105, 0.0095, st2, lbl);
        end;
      plate(m, fwd, u0, -lf + 0.005, u1, -lf + 0.11, 603);
      populate(m, g, u0 + 0.004, -lf + 0.009, u1 - 0.004, -lf + 0.106, 604);
    end else if ci = 0 then
    begin
      // The battery pushbutton is on the left electrical panel.
      var bottom := lf - 0.12;
      panelRun(m, fwd, u0, -lf + 0.005, u1, bottom, 1, 4, 620);
      plate(m, fwd, u0, bottom, u1, lf - 0.005, 632);
      var g := fwd.sub(0, 0, 0.0043);
      var u := u0 + 0.038;
      var v := lf - 0.064;
      legend(m, g, u, v + 0.024, 0.023, 0.005, style.TEXT, sid('BATTERY'));
      var face := g.atH(u, v, 0.008);
      var button := TMesh.Create;
      button.rbox(BTN, madd(face, g.n, -0.004), [0.012, 0.014, 0.004], 0.0015, g.rot);
      var piece := b.add('battery switch', G_ENGINE, button, Anim.slide(TDrive.Make(Input.Master, -0.002), g.n), face, g.n, -1);
      b.pieces[piece].hotspot := hot(ZERO3, 0.014, 'master', JNull, JNull);
      var on := TMesh.Create;
      rect(on, legendMat(style.TEXT, sid('ON'), [0.9, 0.9, 0.9]), madd(face, g.n, -0.001), g.ax, g.ay, 0.008, 0.004);
      b.add('battery ON legend', G_ENGINE, on, Anim.slide(TDrive.Make(Input.Master, 0.002), g.n), face, g.n, piece);
      populate(m, g, u + 0.034, bottom + 0.004, u1 - 0.004, lf - 0.009, 633);
    end else
      panelRun(m, fwd, u0, -lf + 0.005, u1, lf - 0.005, 1, 5, 620 + ci * 31);
  end;
  // Aft overhead: circuit breakers and the less used panels.
  for var ci := 0 to 2 do
  begin
    var cu := cus[ci];
    var u0 := cu - cw * 0.5; var u1 := cu + cw * 0.5;
    if ci = 1 then
      panelRun(m, aft, u0, -la + 0.005, u1, la - 0.005, 1, 4, 700)
    else
    begin
      plate(m, aft, u0, -la + 0.005, u1, la - 0.005, 710 + ci);
      var g := aft.sub(0, 0, 0.0043);
      breakers(m, g, u0 + 0.012, -la + 0.02, u1 - 0.012, la - 0.02, 720 + ci);
    end;
  end;
  // The standby compass hanging from the top of the centre post.
  var cp: TVec := [0, y0 - 0.02, z0 - 0.025];
  m.rbox(BTN, cp, [0.035, 0.028, 0.03], 0.01, Q_ID);
  rect(m, mt(mat.GAUGE, 0.02, 0.02, 0.02).x(17), add(cp, [0, 0, 0.0302]), XV, YV, 0.024, 0.016);
  m.tube(BTN, [madd(cp, YV, 0.02), add(cp, [0, 0.07, -0.01])], lambda (t: Float): Float => 0.006, 8, false);
  // Air outlets, flood lights and speakers beside the overhead.
  for var sx in [-1.0, 1.0] do
  begin
    var dzs: TFloatArray := [0, 0.35, 0.7];
    for var k := 0 to 2 do
    begin
      var z := zk - 0.2 + dzs[k];
      var x := sx * (hw + 0.12);
      var y := linTop(z, x) - 0.012;
      var p: TVec := [x, y, z];
      if k = 1 then
      begin
        m.lathe(mt(mat.PLASTIC, 0.35, 0.33, 0.3), p, NEG_Y, [V2(0.032, 0), V2(0.032, 0.008), V2(0.026, 0.016), V2(0, 0.017)], 18, true);
        m.lathe(CHROME, madd(p, YV, -0.016), NEG_Y, [V2(0.012, 0), V2(0.012, 0.01), V2(0, 0.012)], 12, true);
      end else
        m.lathe(mt(mat.PLASTIC, 0.3, 0.28, 0.26), p, [-sx * 0.3, -1, 0], [V2(0.022, 0), V2(0.022, 0.012), V2(0.018, 0.02), V2(0, 0.02)], 16, false);
    end;
    // A map light and a speaker grille in the ceiling behind the side windows.
    var p := inside([sx * 0.9, linTop(EYE[2] + 0.3, 0.9) - 0.01, EYE[2] + 0.3], 0.012);
    m.rbox(mt(mat.PLASTIC, 0.26, 0.24, 0.22), p, [0.07, 0.008, 0.05], 0.006, Q_ID);
  end;
end;

// Rows of circuit breakers with their labels.
procedure breakers(m: TMesh; f: TFace; u0, v0, u1, v1, seed: Float);
begin
  var pu := 0.0175; var pv := 0.028;
  var nu := Floor((u1 - u0) / pu);
  var nv := Floor((v1 - v0) / pv);
  for var j := 0 to nv - 1 do
  begin
    var v := v1 - (j + 0.6) * pv;
    legend(m, f, (u0 + u1) * 0.5, v + 0.013, (u1 - u0) * 0.48, 0.0026, style.TEXT, 0);
    for var i := 0 to nu - 1 do
    begin
      var u := u0 + (i + 0.5) * pu;
      if hash(seed + (j * 31 + i)) < 0.08 then continue;
      var c := f.at(u, v);
      m.lathe(CB_BLACK, c, f.n, [V2(0.0052, 0), V2(0.0052, 0.0016), V2(0.0038, 0.0022), V2(0.0038, 0.0085), V2(0.0032, 0.0095), V2(0, 0.0095)], 8, false);
      // The white collar shows when a breaker has popped.
      if hash(seed * 3.3 + (j * 31 + i)) < 0.015 then m.lathe(PAINT_WHITE, madd(c, f.n, 0.004), f.n, [V2(0.0039, 0), V2(0.0039, 0.003)], 8, false);
    end;
  end;
end;

// ---------------------------------------------------------------- seats and side consoles

procedure seats(s: TMesh);
begin
  var m := s;
  for var sx in [-1.0, 1.0] do
  begin
    var x := sx * Abs(EYE[0]);
    var zc := EYE[2];
    // Pedestal on the tracks, the pan, the cushion with its sheepskin.
    m.rbox(SEAT_SHELL, [x, FLOOR_Y + 0.13, zc + 0.05], [0.17, 0.12, 0.22], 0.03, Q_ID);
    m.rbox(SEAT_SHELL, [x, FLOOR_Y + 0.3, zc + 0.02], [0.25, 0.05, 0.25], 0.03, Q_ID);
    m.rbox(FLEECE, [x, FLOOR_Y + 0.415, zc - 0.02], [0.24, 0.06, 0.24], 0.05, qRotX(-0.06));
    // The back, leaning back a little, and the headrest.
    var lean := qRotX(0.14);
    var bc: TVec := [x, FLOOR_Y + 0.82, zc + 0.29];
    m.rbox(SEAT_SHELL, add(bc, [0, 0, 0.055]), [0.25, 0.37, 0.04], 0.035, lean);
    m.rbox(FLEECE, bc, [0.235, 0.35, 0.05], 0.045, lean);
    m.rbox(SEAT_SIDE, [x, FLOOR_Y + 1.3, zc + 0.33], [0.14, 0.09, 0.05], 0.04, lean);
    // Armrests, inboard and outboard.
    for var ax in [-1.0, 1.0] do
    begin
      var p: TVec := [x + ax * 0.27, FLOOR_Y + 0.62, zc + 0.02];
      m.rbox(SEAT_SIDE, p, [0.035, 0.035, 0.17], 0.03, Q_ID);
      m.rbox(SEAT_SHELL, add(p, [0, -0.08, 0.14]), [0.025, 0.08, 0.03], 0.015, Q_ID);
    end;
    // The harness: shoulder straps over the back, the lap belts on the cushion.
    for var dx in [-0.09, 0.09] do
    begin
      var a := add(bc, [dx, 0.36, -0.02]);
      var c: TVec := [x + dx * 1.6, FLOOR_Y + 0.47, zc - 0.05];
      m.tube(mt(mat.FABRIC, 0.08, 0.07, 0.05), [a, add(a, [0, -0.02, -0.06]), c], lambda (t: Float): Float => 0.012, 6, true);
    end;
    m.rbox(CHROME, [x, FLOOR_Y + 0.48, zc - 0.1], [0.05, 0.008, 0.04], 0.008, Q_ID);
  end;
end;

procedure sideConsoles(s: TMesh);
begin
  var m := s;
  for var sx in [-1.0, 1.0] do
  begin
    var z0 := EYE[2] - 0.6; var z1 := EYE[2] + 0.55;
    var x0 := sx * 0.82;
    var x1 := sx * 1.14;
    var yt := FLOOR_Y + 0.58;
    var ys := FLOOR_Y + 0.64;
    // The console's top, its inboard face, the wall behind it up to the
    // window sill and the sill out to the lining.
    m.quad(PANEL, [v3(x0, yt, z0), v3(x1, yt, z0), v3(x1, yt, z1), v3(x0, yt, z1)]);
    m.quad(PANEL_DK, [v3(x0, FLOOR_Y, z0), v3(x0, FLOOR_Y, z1), v3(x0, yt, z1), v3(x0, yt, z0)]);
    m.quad(PANEL_DK, [v3(x0, FLOOR_Y, z0), v3(x1, FLOOR_Y, z0), v3(x1, yt, z0), v3(x0, yt, z0)]);
    m.tube(PANEL, [v3(x0, yt - 0.01, z0), v3(x0, yt - 0.01, z1)], lambda (t: Float): Float => 0.012, 8, true);
    var wall := mt(mat.PLASTIC, 0.26, 0.245, 0.225).pat(pat.PANEL);
    m.quad(wall, [v3(x1, yt, z0), v3(x1, ys, z0), v3(x1, ys, z1), v3(x1, yt, z1)]);
    m.patch(wall, 24, 4, sx < 0, function (a, c: Float): TSP
      begin
        var z := z0 - 0.15 + (z1 - z0 + 0.35) * a;
        var xw := linX(z, ys) - 0.004;
        var x := x1 + (sx * xw - x1) * c;
        result := SP([x, ys, z], z, x, 0);
      end);
    m.tube(wall, [v3(x1, ys, z0 - 0.15), v3(x1, ys, z1 + 0.2)], lambda (t: Float): Float => 0.012, 8, true);
    // On it: the oxygen mask box with its doors, the hand mic, the chart
    // holder, a cup holder; the flight deck light controls.
    var f := TFace.Make([x0 + sx * 0.16, yt, EYE[2]], [0, 0, -sx], [sx, 0, 0]);
    if f.n[1] < 0 then f := TFace.Make(f.o, neg(f.ax), f.ay);
    m.rbox(mt(mat.PLASTIC, 0.12, 0.1, 0.085), f.atH(-0.33, 0, 0.04), [0.1, 0.08, 0.04], 0.008, f.rot);
    legendC(m, f, -0.33, 0, 0.05, 0.012, style.RED_PLACARD, sid('PUSH'), [0.12, 0.1, 0.085]);
    rect(m, legendMat(style.BUTTON, sid('TEST'), [0.02, 0.02, 0.02]), f.atH(-0.33, -0.05, 0.0804), f.ax, f.ay, 0.014, 0.008);
    plate(m, f, 0.05, -0.08, 0.25, 0.08, 800 + sx);
    populate(m, f.sub(0, 0, 0.0043), 0.054, -0.076, 0.246, 0.076, 801 + sx);
    m.lathe(BTN, f.at(-0.15, 0.06), f.n, [V2(0.035, 0), V2(0.035, 0.06), V2(0.03, 0.06), V2(0.03, 0.005), V2(0, 0.005)], 18, false);
    m.rbox(BTN, f.atH(-0.1, -0.05, 0.02), [0.025, 0.04, 0.02], 0.012, f.rot);
  end;
end;

// ---------------------------------------------------------------- behind the seats

procedure aftDeck(s: TMesh);
var
  m: TMesh;
  zb: Float;
begin
  m := s;
  zb := bz(D_BACK);
  // The bulkhead at the back with the door to the upper deck.
  var ring := bulkheadRing(zb);
  disk(m, mt(mat.PLASTIC, 0.4, 0.38, 0.34), [0, FLOOR_Y + 1, zb], ring, NEG_Z);
  var door := TFace.Make([0.25, FLOOR_Y + 0.98, zb - 0.004], NEG_X, YV);
  m.rbox(mt(mat.PLASTIC, 0.3, 0.28, 0.25), door.atH(0, 0, 0.01), [0.4, 0.96, 0.012], 0.01, door.rot);
  m.rbox(CHROME, door.atH(0.32, 0, 0.03), [0.012, 0.06, 0.012], 0.008, door.rot);
  m.disc(mt(mat.GLASS, 0, 0, 0), door.atH(0, 0.45, 0.023), door.n, YV, 0.03, 16);
  m.lathe(CHROME, door.atH(0, 0.45, 0.022), door.n, [V2(0.035, 0), V2(0.035, 0.003), V2(0.03, 0.004)], 16, false);

  // Observer seats: the first behind the pedestal, the second against the right wall.
  var obs: TVecArray := [v3(-0.05, FLOOR_Y, EYE[2] + 1.12), v3(0.95, FLOOR_Y, EYE[2] + 1.35)];
  for var k := 0 to 1 do
  begin
    var p := obs[k];
    var q: TQuat := Q_ID;
    if k = 1 then q := qRotY(-0.9);
    m.rbox(SEAT_SHELL, add(p, qRotate(q, [0, 0.22, 0])), [0.12, 0.2, 0.12], 0.02, q);
    m.rbox(SEAT_SIDE, add(p, qRotate(q, [0, 0.46, 0])), [0.22, 0.05, 0.21], 0.04, q);
    m.rbox(SEAT_SIDE, add(p, qRotate(q, [0, 0.85, 0.2])), [0.21, 0.32, 0.05], 0.04, qMul(q, qRotX(0.1)));
    m.rbox(SEAT_SIDE, add(p, qRotate(q, [0, 1.25, 0.24])), [0.12, 0.08, 0.05], 0.035, q);
  end;
  // The circuit breaker panels on the walls behind each pilot.
  for var sx in [-1.0, 1.0] do
  begin
    var za := bz(6.55); var zb2 := EYE[2] + 1.55;
    var y0 := FLOOR_Y + 0.55;
    var y1 := FLOOR_Y + 1.45;
    var zc := (za + zb2) * 0.5;
    var wx: function (y: Float): Float := function (y: Float): Float begin result := Min(linX(za, y), Min(linX(zb2, y), linX(zc, y))) - 0.03; end;
    var lo: TVec := [wx(y0), y0]; var hi: TVec := [wx(y1), y1];
    var up := n2(hi[0] - lo[0], hi[1] - lo[1]);
    var f := TFace.Make([sx * (lo[0] + hi[0]) * 0.5, (y0 + y1) * 0.5, zc], [0, 0, -sx], [sx * up[0], up[1], 0]);
    if f.n[0] * sx > 0 then f := TFace.Make(f.o, neg(f.ax), f.ay);
    var hz := (zb2 - za) * 0.5;
    var hy := Hypot2(hi[0] - lo[0], hi[1] - lo[1]) * 0.5;
    m.rbox(PANEL_DK, f.atH(0, 0, -0.02), [hz, hy, 0.025], 0.006, f.rot);
    for var r := 0 to 2 do
    begin
      var v0 := -hy + (r * hy * 2) / 3; var v1 := -hy + ((r + 1) * hy * 2) / 3;
      plate(m, f, -hz, v0, hz, v1, 900 + sx * 10 + r);
      breakers(m, f.sub(0, 0, 0.0043), -hz + 0.015, v0 + 0.012, hz - 0.015, v1 - 0.012, 910 + sx + r);
    end;
  end;
  // On the bulkhead: a halon extinguisher in its bracket, the crash axe,
  // a portable oxygen bottle, smoke goggles; placards by the door.
  var zf := zb - 0.06;
  var ext: TVec := [-0.55, FLOOR_Y + 0.55, zf];
  m.tube(mt(mat.PAINT, 0.42, 0.03, 0.02), [ext, madd(ext, YV, 0.32)], function (t: Float): Float
    begin
      if t > 0.9 then result := 0.04 else result := 0.055;
    end, 18, true);
  m.lathe(BTN, madd(ext, YV, 0.32), YV, [V2(0.03, 0), V2(0.02, 0.05), V2(0.012, 0.06)], 12, true);
  m.rbox(BTN, add(ext, [0.02, 0.39, 0]), [0.04, 0.008, 0.012], 0.004, Q_ID);
  for var t in [0.08, 0.24] do m.rbox(ALU, add(ext, [0, t, 0.03]), [0.065, 0.012, 0.012], 0.004, Q_ID);
  rect(m, legendMat(style.PLACARD, 0, [0.85, 0.83, 0.75]), add(ext, [0, 0.17, -0.057]), NEG_X, YV, 0.03, 0.05);
  var axe: TVec := [-0.8, FLOOR_Y + 0.9, zf + 0.01];
  m.tube(mt(mat.PAINT, 0.6, 0.45, 0.05), [axe, add(axe, [0, 0.38, 0])], lambda (t: Float): Float => 0.014, 10, true);
  m.rbox(mt(mat.PAINT, 0.45, 0.03, 0.02), add(axe, [0.05, 0.36, 0]), [0.06, 0.035, 0.006], 0.004, Q_ID);
  var ox: TVec := [0.62, FLOOR_Y + 0.5, zf];
  m.tube(mt(mat.PAINT, 0.12, 0.35, 0.12), [ox, madd(ox, YV, 0.36)], function (t: Float): Float
    begin
      if t > 0.92 then result := 0.03 else result := 0.05;
    end, 18, true);
  m.lathe(CHROME, madd(ox, YV, 0.36), YV, [V2(0.022, 0), V2(0.022, 0.03), V2(0, 0.035)], 10, true);
  var ys: TFloatArray := [1.55, 1.45];
  for var k := 0 to 1 do
  begin
    var st := style.TEXT;
    if k = 0 then st := style.RED_PLACARD;
    rect(m, legendMat(st, 0, [0.82, 0.8, 0.74]), [0.25, FLOOR_Y + ys[k], zb - 0.02], NEG_X, YV, 0.09, 0.025);
  end;
  // Door frame trim.
  var dz := zb - 0.004;
  var trims: TVecArrays := [
    VV(v3(-0.17, FLOOR_Y, dz), v3(-0.17, FLOOR_Y + 1.96, dz)),
    VV(v3(0.67, FLOOR_Y, dz), v3(0.67, FLOOR_Y + 1.96, dz)),
    VV(v3(-0.17, FLOOR_Y + 1.96, dz), v3(0.67, FLOOR_Y + 1.96, dz))
  ];
  for var ac in trims do
    m.tube(mt(mat.PLASTIC, 0.22, 0.21, 0.19), [ac[0], ac[1]], lambda (t: Float): Float => 0.02, 8, true);
  // Life vests and flashlights in pouches under the observer seats.
  m.rbox(mt(mat.FABRIC, 0.55, 0.42, 0.05), [-0.05, FLOOR_Y + 0.06, EYE[2] + 1.12], [0.12, 0.05, 0.08], 0.03, Q_ID);
  // Coat hooks and a flashlight on the left wall behind the captain.
  var z := EYE[2] + 0.75;
  var x := -(linX(z, FLOOR_Y + 1.6) - 0.02);
  m.tube(mt(mat.PAINT, 0.4, 0.38, 0.05), [v3(x + 0.03, FLOOR_Y + 1.55, z), v3(x + 0.03, FLOOR_Y + 1.75, z)], lambda (t: Float): Float => 0.02, 12, true);
end;

// ---------------------------------------------------------------- outside

function onSkinW(t, lift: Float): TVec;
begin
  var ws := WSHIELD;
  var a: TVec := [ws[0][0], ws[0][1]];
  var b: TVec := [ws[1][0], ws[1][1]];
  var p: TVec := [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t - 0.085];
  var z := stationAt(p[0], p[1], false);
  var s := sec(z);
  // Outward normal of the section there.
  var lo: Float := 0; var hi: Float := PI;
  for var i := 0 to 23 do
  begin
    var mm := (lo + hi) * 0.5;
    if secPt(s, mm)[1] > p[1] then lo := mm else hi := mm;
  end;
  var n := fuseN(z, (lo + hi) * 0.5);
  result := madd([p[0], p[1], z], n, lift);
end;

// The windshield wipers, parked along the bottom of each windshield.
procedure wipers(m: TMesh);
begin
  var w := TMesh.Create;
  var piv := onSkinW(0.86, 0);
  var n := normalize(sw.math.sub(onSkinW(0.86, 0.1), piv));
  w.lathe(BLACK, piv, n, [V2(0.035, 0), V2(0.035, 0.03), V2(0.025, 0.045), V2(0, 0.05)], 14, false);
  var arm: TVecArray := [];
  for var t in [0.84, 0.6, 0.35, 0.18] do arm.Add(onSkinW(t, 0.045));
  w.tube(BLACK, arm, lambda (t: Float): Float => 0.012 - 0.004 * t, 8, true);
  var blade: TVecArray := [];
  for var t in [0.66, 0.4, 0.14, 0.06] do blade.Add(onSkinW(t, 0.022));
  w.tube(RUBBER, blade, lambda (t: Float): Float => 0.009, 6, true);
  m.append(w.mirrorX);
  m.append(w);
end;

// ---------------------------------------------------------------- what the eye sees

function seesB747(const eye, d: TVec): Boolean;
begin
  var f := mainFace;
  var n := f.n;
  var t := 0.02;
  while t < 4 do
  begin
    var p := madd(eye, d, t);
    if p[1] < FLOOR_Y + 0.01 then exit(true);
    // The panel and the glareshield, the pedestal.
    var top := EYE[1] - 0.17 - 0.2 * Max(EYE[2] - 0.7 - p[2], 0);
    if (dot(sw.math.sub(p, f.o), n) < 0.02) and (p[1] < top) then exit(true);
    if (Abs(p[0]) < 0.3) and (p[2] < EYE[2] + 0.86) and (p[1] < EYE[1] - 0.78) then exit(true);
    // The overhead panel.
    if (Abs(p[0]) < 0.41) and (p[2] > bz(5.22)) and (p[2] < EYE[2] + 0.95) and (p[1] > EYE[1] + 0.42) then exit(true);
    var s := lsec(p[2]);
    if (p[1] >= s.top) or (Abs(p[0]) >= linX(p[2], p[1])) or (p[2] < bz(D_FRONT)) or (p[2] > bz(D_BACK)) then exit(window(p) >= TRIM_W * 0.5);
    t := t + 0.02 + t * 0.012;
  end;
  result := true;
end;

end.
