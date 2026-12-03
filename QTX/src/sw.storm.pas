unit sw.storm;

// 1:1 port of NativeJS/src/storm.js
// Thunderstorms up close (port of src/storm.rs): what the storm cells
// (sw.weather `stormCells`) are doing where the aircraft is (rain, cloud, up-
// and downdrafts, gust fronts), their lightning, and the rain falling around
// the camera.
//
// A cell is a flat array of 8 numbers, as Rust's [[f32; 4]; 2]:
//   [cx, cy, cz, radiusKm, age, anvilTopM, overshootM, seedOrLine]
// centre in cloud space (km on the sphere, planet frame, moving with the
// wind like the rest of the cloud field); age 0..1 (a supercell runs on to
// 2); the 8th value's whole part is a squall line's length in km (0 = a lone
// cell), its fraction the turret seed.
//
// Lightning: each mature cell flashes now and then, more often the bigger and
// older it is. Most flashes stay in the cloud; the rest come down to the
// ground (a faint stepped leader, the return stroke and one to four more
// strokes down the same channel). The channels are drawn by render/precip;
// the light they throw goes to the cloud pass and the precip layer as up to
// MAX_FLASHES lit spans. Thunder is handed to listeners (Weather.onLightning).
//
// Port: the weather (`wx` in the JS) is a TStormWx, which TWeather extends.
// Flashes, their segments and the thunder stay plain JS objects (Variant), as
// the renderer reads them.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo;

const
  // Lit spans handed to the shaders at once.
  MAX_FLASHES = 4;
  // Most lightning channel segments drawn in a frame.
  MAX_SEGS = 4096;

type
  // What storm.js needs of the weather.
  TStormWx = class
  public
    // the storm cells handed on last step, flat arrays of 8
    cells: TVecArray;
    // how far the wind has carried the clouds (planet frame, m)
    cloudOff: TVec;
    // how many cumulonimbus storm cells tower out of the layer, 0..1
    storms: Float;
    function steady(const pos: TVec; agl: Float): TVec; virtual; abstract;
    function base: Float; virtual; abstract;
    // what orographic.js reads of the weather too: the wind speed (m/s) and how stable the air is (0..1)
    function windSpeedNow: Float; virtual; abstract;
    function stability: Float; virtual; abstract;
  end;

  // The storm cells' rain, cloud and air at a point.
  TStormLocal = record
    rain, cloud, sigma, draft: Float;
    gust: TVec;
    hail: Float;
  end;

  TStormGround = function(const p: TVec): Float;

  Kind = class
  public
    const Cloud = 'cloud'; const Ground = 'ground';
  end;

  TLightning = class
  public
    flashes: Variant;
    s: Integer;
    // strikes forced by hand: {at (game s), kind, km, bearing (deg)}
    forced: Variant;
    // thunder set off since last taken: {delay, near, far, power, from, pos, kind}
    thunder: Variant;
    constructor Create; overload;
    constructor Create(seed: Integer); overload;
    // xorshift32 -> [0, 1)
    function u: Float;
    function range(a, b: Float): Float;
    function &unit: TVec;
    // A tortuous channel from a to b by midpoint displacement (storm.rs `channel`).
    function channel(const a, b: TVec; levels: Integer; rough, w: Float; level: Integer; t0, t1: Float; fade: Boolean; &out: Variant): TVecArray;
    procedure branches(const pts: TVecArray; const up: TVec; ground: Float; count, level: Integer; t0, t1: Float; &out: Variant);
    function groundFlash(const top, foot: TVec; ground, power: Float; isForced, positive: Boolean): Variant;
    function cloudFlash(const c: TVec; spread, power: Float; isForced: Boolean): Variant;
    // Advance by dt game seconds at game time `time`.
    procedure step(dt, time: Float; wx: TStormWx; const plane, cam: TVec; ground: TStormGround);
    // Queue the flash's thunder: from the nearest bit of channel to the farthest.
    procedure sound(f: Variant; const cam: TVec);
    class function light(f: Variant; dt: Float): TVec; static;
    function active: Boolean;
    // The flashes lighting the scene this frame into out (Float32Array of 8 * MAX_FLASHES); how many.
    function globals(const cam: TVec; dt: Float; &out: Variant): Integer;
    // The channels to draw this frame into out (Float32Array, 8 floats a segment); how many.
    function segments(const cam: TVec; dt: Float; &out: Variant): Integer;
  end;

  // What falls around the camera.
  TRainField = class
  public
    fall: Float;
    off: TVec;
    prevCam: TVec;  // [] = none yet
    rel: TVec;
    constructor Create; overload;
    constructor Create(afall: Float); overload;
    procedure step(dt: Float; const cam, wind: TVec);
  end;

// Lightning needs a tower reaching well above the freezing level (m above sea level).
function LIGHTNING_TOP: Float;
// A squall line's shelf cloud: its leading edge this far ahead of the axis, and its width, x the radius.
function SHELF_F: Float;
function SHELF_W: Float;
// Every drop box size (precip RAIN_BOX) divides this, metres.
function WRAP: Float;
// How fast a typical raindrop / a snowflake falls, m/s.
function FALL: Float;
function FLAKE_FALL: Float;

// How high a cell grows, as a share of base..anvil.
function stormTopShare(age: Float): Float;
// How much of a supercell a cell is, 0..1 (its maturity past 1).
function supercell(const c: TFloatArray): Float;
// A cell's squall-line half-length (m, 0 for a lone cell) and its seed.
function lineOf(const c: TFloatArray): TVec;
// The direction the wind aloft blows towards at pos.
function downwind(wx: TStormWx; const pos: TVec): TVec;
function local(wx: TStormWx; const pos: TVec; agl, t: Float): TStormLocal;
// A horizontal bounding circle holding all of cell c: [x, y, z, radius].
function bound(const c: TFloatArray; const cloudOff, windDir: TVec; base: Float): TVec;
// How deep in a storm's shade a point is, 0..1 (storm.rs `shade`).
function shade(wx: TStormWx; const pos: TVec): Float;

implementation

function SOUND_MS: Float; begin result := 343.0; end; // (JS SOUND; the method `sound` hides it)
function LIGHTNING_TOP: Float; begin result := 7500.0; end;
function SHELF_F: Float; begin result := 1.42; end;
function SHELF_W: Float; begin result := 0.5; end;
function WRAP: Float; begin result := 200.0; end;
function FALL: Float; begin result := 7.5; end;
function FLAKE_FALL: Float; begin result := 1.0; end;

function clampS(x, a, b: Float): Float;
begin
  if x < a then result := a else if x > b then result := b else result := x;
end;

function hyp(a, b: Float): Float;
begin
  result := Sqrt(a * a + b * b);
end;

function stormTopShare(age: Float): Float;
begin
  result := 0.3 + 0.7 * smoothstep(0, 0.55, age);
end;

function supercell(const c: TFloatArray): Float;
begin
  result := clampS(c[4] - 1, 0, 1);
end;

function lineOf(const c: TFloatArray): TVec;
begin
  var v := c[7];
  var f := MathFloor(v);
  result := [f * 500, v - f];
end;

function downwind(wx: TStormWx; const pos: TVec): TVec;
begin
  var w := wx.steady(pos, 2000);
  var l := vlength(w);
  if l > 0.1 then result := scale(w, 1 / l) else result := enu(pos)[0];
end;

type
  TCellAt = record
    dw0, cx, cxl, len2, seed, hb, rc, age, htop, sup: Float;
    w, x: TVec;
  end;

function cellAt(wx: TStormWx; const c: TFloatArray; const pos, w: TVec): TCellAt;
begin
  var un := normalize(pos);
  var x := normalizeOrZero(cross(un, w));
  var k := 6371.0;
  var co := wx.cloudOff;
  var dv: TVec := [(un[0] * k + co[0] / 1000 - c[0]) * 1000, (un[1] * k + co[1] / 1000 - c[1]) * 1000, (un[2] * k + co[2] / 1000 - c[2]) * 1000];
  var alt := vlength(pos) - R;
  var age := c[4];
  var base := wx.base;
  var at := c[5] - base;
  var ls := lineOf(c);
  var cxl := dot(dv, x);
  result.dw0 := dot(dv, w);
  result.cx := MathSign(cxl) * Max(Abs(cxl) - ls[0], 0);
  result.cxl := cxl;
  result.len2 := ls[0];
  result.seed := ls[1];
  result.hb := alt - base;
  result.rc := c[3] * 1000;
  result.age := age;
  result.htop := at * stormTopShare(age);
  result.sup := supercell(c);
  result.w := w;
  result.x := x;
end;

// A supercell's rain core: centre downwind and to the left, its radius, x the tower radius.
function shaftAt(sup: Float): TVec;
begin
  result := [0.45 - 0.13 * sup, 0.28 * sup, 0.8 - 0.38 * sup];
end;

function shelfU(const a: TCellAt): Float;
begin
  result := a.rc * (SHELF_F + 0.12 * Sin(a.cxl / 9000 + a.seed * 40) + 0.07 * Sin(a.cxl / 3700 + a.seed * 17)) - a.dw0;
end;

function lineRain(u, rc: Float): TVec;
begin
  var ws := SHELF_W * rc;
  var heavy := 1 - smoothstep(ws + 0.45 * rc, ws + 0.95 * rc, u);
  var tail := 0.35 * (1 - smoothstep(ws + 0.95 * rc, ws + 3.2 * rc, u));
  var on := smoothstep(0.7 * ws, 1.1 * ws, u);
  result := [on * (tail + (1 - tail) * heavy), on * heavy];
end;

function shaftAmount(const a: TCellAt): Float;
begin
  result := smoothstep(1800, 3500, a.htop) * smoothstep(800, 2000, a.rc) * (0.35 + 0.4 * smoothstep(0.45, 0.8, a.age) + 0.25 * smoothstep(3000, 9000, a.rc));
end;

function anvilLid(const a: TCellAt): Float;
begin
  var rc := a.rc;
  var mature := smoothstep(0.5, 0.8, a.age);
  var sup := a.sup;
  var reach: Float := 4.0;
  if a.len2 > 0 then reach := 2.6;
  var an0 := rc * (1 + (reach + (7.8 - reach) * sup) * mature);
  var an1 := rc * (0.9 + 0.35 * mature + 0.35 * sup);
  var an2 := rc * (1.1 + 0.65 * mature + 0.25 * sup);
  var lc := an2 + Max(a.dw0, 0) * (0.42 - 0.14 * sup);
  var den := an1;
  if a.dw0 > 0 then den := an0;
  var rn := hyp(a.dw0 / den, a.cx / lc);
  result := (1 - smoothstep(0.5, 1.05, rn)) * 0.55 * mature;
end;

function local(wx: TStormWx; const pos: TVec; agl, t: Float): TStormLocal;
begin
  result.rain := 0; result.cloud := 0; result.sigma := 0; result.draft := 0;
  result.gust := [0.0, 0.0, 0.0]; result.hail := 0;
  var cells := wx.cells;
  if cells.Length = 0 then exit;
  var w := downwind(wx, pos);
  var up := normalize(pos);
  for var i := 0 to cells.Length - 1 do
  begin
    var c := cells[i];
    var a := cellAt(wx, c, pos, w);
    var rc := a.rc;
    var line := a.len2 > 0;
    var anvil := anvilLid(a) / 0.55;
    var lim: Float := 3.2;
    if line then lim := 5.0;
    if (hyp(a.dw0, a.cx) > rc * lim) or (a.hb > a.htop + 2000) then
    begin
      if a.hb < a.htop + 2000 then result.sigma := Max(result.sigma, 0.7 * anvil * (1 + 0.5 * a.sup));
      continue;
    end;
    var mature := smoothstep(0.5, 0.8, a.age);
    var size := smoothstep(2200, 8500, rc);
    var amt := shaftAmount(a);
    var sup := a.sup;
    var sh := shaftAt(sup);
    var sa := sh[0]; var sx := sh[1]; var sr := sh[2];
    var rs := hyp(a.dw0 - sa * rc, a.cx - sx * rc) / (sr * rc);
    var u := shelfU(a);
    var ends := 1 - smoothstep(a.len2 - 0.3 * rc, a.len2 + 0.7 * rc, Abs(a.cxl));
    var lrh := lineRain(u, rc);
    var lr := lrh[0]; var lh := lrh[1];
    var heavy, fringe: Float;
    if line then heavy := lr * ends else heavy := 1 - smoothstep(0.35 + 0.27 * sup, 1.0, rs);
    if line then fringe := heavy else fringe := 1 - smoothstep(0.85 + 0.15 * sup, 1.45 - 0.3 * sup, rs);
    amt := Min(amt * (1 + 0.8 * sup), 1);
    var hb := Max(a.hb, 0);
    var hc := Min(hb / Max(a.htop, 1), 1.2);
    var dw := a.dw0 - hb * (0.12 + 0.1 * mature + 0.08 * sup);
    var rtw := (0.92 - 0.12 * sup) * rc * (1.06 - 0.26 * smoothstep(0, 0.88, hc));
    var rr := hyp(dw, a.cx) / rtw;
    var inside: Float := 0;
    if (a.hb >= 0) and (a.hb < a.htop) then inside := 1 - smoothstep(0.85, 1.08, rr);
    result.cloud := Max(result.cloud, inside);
    var rain: Float;
    if a.hb < 0 then rain := amt * Max(heavy, 0.3 * fringe)
    else
    begin
      var coreR := smoothstep(0.3, 0.7, a.age) * (1 - smoothstep(0.4, 1.0, rr)) * (1 - 0.65 * smoothstep(0.35, 0.6, hc));
      var under: Float := 0;
      if a.hb < a.htop then under := 1;
      rain := Max(coreR, amt * heavy * (1 - smoothstep(0, 1500, a.hb))) * under;
    end;
    result.rain := Max(result.rain, rain);
    if (sup > 0) and (a.hb < 0.6 * a.htop) then result.hail := Max(result.hail, sup * (1 - smoothstep(0.3, 0.75, rs)));

    // drafts: the updraft through the core, the downdraft in the rain
    var ru := hyp(dw + 0.25 * rc, a.cx) / (0.6 * rc);
    var core := Exp(-ru * ru);
    var upProf: Float;
    if a.hb < 0 then upProf := 0.15 + 0.35 * smoothstep(-1500, 0, a.hb)
    else upProf := (1 - smoothstep(0.55, 1.05, hc)) * (0.75 + 0.5 * smoothstep(0, 0.5, hc));
    var shaft: Float;
    if line then shaft := lh * ends else shaft := Exp(-Pow(rs / 0.85, 2));
    var dnProf: Float;
    if a.hb < 0 then dnProf := smoothstep(0, 300, agl) else dnProf := 1 - smoothstep(0, 0.5, hc);
    var vigour := 0.35 + 0.65 * Min(a.age, 1);
    result.draft := result.draft + RT(vigour * RT((7 + 13 * size + 12 * sup) * core * upProf) - amt * (5 + 7 * size + 6 * sup) * shaft * dnProf);
    var front: Float := 0;
    if line then front := ends * mature * Exp(-Pow((u - 300) / (0.3 * SHELF_W * rc), 2));
    if line and (a.hb < 300) then result.draft := result.draft + (5 + 4 * size) * front * smoothstep(0, 250, agl);
    // turbulence
    var deep := smoothstep(3000, 10500, a.htop);
    var peak := vigour * (3.4 + 1.6 * deep + 2.2 * size + 3.5 * sup);
    var shear := Min(core * shaft * 4, 1);
    var near := 1 - smoothstep(1, 3, hyp(a.dw0, a.cx) / rc);
    var lowFront: Float;
    if a.hb < 300 then lowFront := front else lowFront := front * (1 - smoothstep(300, 1500, a.hb));
    var wk: Float := 1;
    if line then wk := 0.5 + 0.5 * lh;
    var wet := Min(amt * heavy * wk, 1);
    var ring: Float := 0;
    if (not line) and (a.hb < 0) then
    begin
      var d := hyp(a.dw0 - sa * rc, a.cx - sx * rc);
      ring := amt * RT(d / (0.8 * rc)) * Exp(-Pow(d / (1.3 * rc), 2)) * 1.4 * (1 - smoothstep(150, 900, agl));
    end;
    var calm := (1 - inside) * (1 - 0.6 * wet) * (1 - shear) * (1 - 0.75 * Min(lowFront, 1)) * (1 - 0.6 * Min(ring, 1)) * (1 - 0.22 * near) * (1 - 0.12 * anvil);
    var s := peak * (1 - calm);
    var k := i * 1.731;
    var burst := (Sin(0.21 * t + k) * 0.6 + Sin(0.53 * t + 2.3 * k) * 0.4 + Sin(1.37 * t + 4.1 * k) * 0.25) / 1.25;
    result.sigma := Max(result.sigma, s * (0.7 + 0.45 * smoothstep(-0.2, 0.7, burst)));
    // gust front
    if line and (a.hb < 0) then
    begin
      var lowK := 1 - smoothstep(150, 1000, agl);
      var outw := smoothstep(-200, 600, u) * (1 - smoothstep(SHELF_W * rc + 1.5 * rc, SHELF_W * rc + 3.5 * rc, u));
      var inflow := (1 - smoothstep(-200, 400, u)) * Exp(-Pow(u / (2 * rc), 2));
      var fw := normalizeOrZero(sw.math.sub(a.w, scale(up, dot(a.w, up))));
      var g := ends * mature * lowK * (amt * (10 + 9 * size) * outw - 3 * inflow);
      result.gust := add(result.gust, scale(fw, g));
    end else if (a.hb < 0) and (amt > 0) then
    begin
      var ov := add(scale(a.w, a.dw0 - sa * rc), scale(a.x, a.cx - sx * rc));
      var d := vlength(ov);
      if d > 1 then
      begin
        var rg := (d / (0.8 * rc)) * Exp(-Pow(d / (1.3 * rc), 2)) * 1.6;
        var lowK := 1 - smoothstep(150, 900, agl);
        var dir := scale(sw.math.sub(ov, scale(up, dot(ov, up))), 1 / d);
        result.gust := add(result.gust, scale(dir, amt * (6 + 10 * size) * rg * lowK));
      end;
    end;
  end;
  result.rain := Min(result.rain, 1);
end;

function bound(const c: TFloatArray; const cloudOff, windDir: TVec; base: Float): TVec;
begin
  var rc := c[3] * 1000;
  var age := c[4];
  var mature := smoothstep(0.5, 0.8, age);
  var sup := supercell(c);
  var line := c[7] >= 1;
  var reach: Float := 4.0;
  if line then reach := 2.6;
  var ax := rc * (1 + (reach + (7.8 - reach) * sup) * mature) * 1.22;
  var ay := rc * (0.9 + 0.35 * mature + 0.35 * sup) * 1.22;
  var az := rc * (1.1 + 0.65 * mature + 0.25 * sup) * 1.22;
  var lean := (0.22 + 0.08 * sup) * Max(c[5] - base, 0);
  var up := normalize([c[0] - cloudOff[0] * 0.001, c[1] - cloudOff[1] * 0.001, c[2] - cloudOff[2] * 0.001]);
  var cen := add(scale(up, R), scale(windDir, 0.5 * (ax - ay) + lean * 0.5));
  var bulge := clampS(rc * 0.25, 1000, 3200);
  var rb := Max(Max(0.5 * (ax + ay) + lean * 0.5, az + ax * 0.45), 0.5 * (ax - ay) + lean * 0.5 + rc * 4.2) + bulge + 2500;
  result := [cen[0], cen[1], cen[2], rb];
end;

function shade(wx: TStormWx; const pos: TVec): Float;
begin
  var cells := wx.cells;
  if cells.Length = 0 then exit(0);
  var w := downwind(wx, pos);
  var dark: Float := 0;
  for var c in cells do
  begin
    var a := cellAt(wx, c, pos, w);
    var rad := a.rc;
    var rcv := hyp(a.dw0 - 0.25 * rad, a.cx) / rad;
    var core := (1 - smoothstep(0.7, 1.7, rcv)) * smoothstep(0.3, 0.75, a.age) * smoothstep(1500, 4000, rad);
    dark := Max(Max(dark, core), anvilLid(a));
  end;
  var alt := vlength(pos) - R;
  var b := wx.base;
  result := dark * (1 - smoothstep(b, b + 3000, alt));
end;

// ------------------------------------------------------------------ lightning

// Brightness of one stroke d seconds after it struck: the stroke, then the glow of the current.
function stroke(d, dt: Float): Float;
begin
  if d < 0 then exit(0);
  var e := Max(d - dt, 0);
  result := Exp(-e / 0.035) + 0.22 * Exp(-e / 0.16);
end;

function PROFILE: TFloatArray; begin result := [1.6, 1.45, 1.35, 1.25, 0.9, 0.42, 0.18, 0.1]; end;

constructor TLightning.Create;
begin
  flashes := NewArr;
  s := ToU32($9e3779b9);
  forced := NewArr;
  thunder := NewArr;
end;

constructor TLightning.Create(seed: Integer);
begin
  flashes := NewArr;
  s := ToU32(seed);
  if s = 0 then s := 1;
  forced := NewArr;
  thunder := NewArr;
end;

function TLightning.u: Float;
begin
  var x := s;
  x := x xor (x shl 13);
  x := x xor Shr32(x, 17);
  x := x xor (x shl 5);
  s := ToU32(x);
  result := s / 4294967296;
end;

function TLightning.range(a, b: Float): Float;
begin
  result := a + (b - a) * u;
end;

function TLightning.&unit: TVec;
begin
  while true do
  begin
    var a := u * 2 - 1; var b := u * 2 - 1; var c := u * 2 - 1;
    var v: TVec := [a, b, c];
    var l := dot(v, v);
    if (l > 1e-4) and (l <= 1) then exit(scale(v, 1 / Sqrt(l)));
  end;
end;

function seg(const a, b: TVec; w: Float; level: Integer; t, f: Float): Variant;
begin
  result := NewObj;
  result.a := a; result.b := b; result.w := w; result.level := level; result.t := t; result.f := f;
end;

function TLightning.channel(const a, b: TVec; levels: Integer; rough, w: Float; level: Integer; t0, t1: Float; fade: Boolean; &out: Variant): TVecArray;
begin
  var pts: TVecArray := [a, b];
  var axis := normalizeOrZero(sw.math.sub(b, a));
  var prof := PROFILE;
  for var l := 0 to levels - 1 do
  begin
    var next: TVecArray := [];
    var k := rough * prof[Min(l, 7)];
    for var i := 0 to pts.Length - 2 do
    begin
      var p := pts[i]; var q := pts[i + 1];
      var len := distance(p, q);
      var off := &unit;
      off := sw.math.sub(off, scale(axis, dot(off, axis) * 0.7));
      var m := range(0.3, 0.7);
      next.Add(p);
      next.Add(add(add(p, scale(sw.math.sub(q, p), m)), scale(off, len * k)));
    end;
    next.Add(pts[pts.Length - 1]);
    pts := next;
  end;
  var n := pts.Length - 1;
  for var i := 0 to n - 1 do
  begin
    var t := t0 + (t1 - t0) * RT(i / n);
    var f: Float := 1;
    if fade then f := 1 - 0.85 * Pow((i + 0.5) / n, 0.8);
    &out.push(seg(pts[i], pts[i + 1], w, level, t, f));
  end;
  result := pts;
end;

procedure TLightning.branches(const pts: TVecArray; const up: TVec; ground: Float; count, level: Integer; t0, t1: Float; &out: Variant);
begin
  var n := pts.Length;
  if n < 4 then exit;
  for var c := 0 to count - 1 do
  begin
    var k := Floor((Pow(u, 1.3) * 0.8 + 0.02) * (n - 2));
    var p := pts[k];
    var dir := normalizeOrZero(sw.math.sub(pts[Min(k + 1, n - 1)], p));
    var h := Max(vlength(p) - R - ground, 50);
    var len := (h * range(0.25, 0.6)) / (1 + level);
    var side := &unit;
    var d := normalizeOrZero(sw.math.sub(add(scale(dir, 0.6), scale(normalizeOrZero(sw.math.sub(side, scale(up, dot(side, up)))), 0.8)), scale(up, 0.35)));
    if (level = 1) and (u < 0.3) then d := normalizeOrZero(add(d, scale(up, 0.3)));
    var tb := t0 + (t1 - t0) * RT(k / n);
    var w: Float := 0.25;
    var lv := 4;
    if level = 1 then begin w := 0.45; lv := 5; end;
    var bp := channel(p, add(p, scale(d, len)), lv, 0.2, w, level, tb, Min(tb + 0.5 * (t1 - tb), t1), true, &out);
    if (level = 1) and (u < 0.35) then branches(bp, up, ground, 1, 2, tb, t1, &out);
  end;
end;

function flash(const kind: String; leader, endT: Float; strokes, spans, segs: Variant; power: Float; const foot: TVec): Variant;
begin
  result := NewObj;
  result.kind := kind;
  result.age := 0;
  result.leader := leader;
  result.&end := endT;
  result.strokes := strokes;
  result.spans := spans;
  result.segs := segs;
  result.power := power;
  result.vis := 1;
  result.foot := foot;
end;

function TLightning.groundFlash(const top, foot: TVec; ground, power: Float; isForced, positive: Boolean): Variant;
begin
  var up := normalize(foot);
  var segs := NewArr;
  var h := distance(top, foot);
  var pts := channel(top, foot, 7, 0.17, 1.0, 0, 0, 1, false, segs);
  var nb := 2 + Floor(u * 3.5);
  branches(pts, up, ground, nb, 1, 0, 1, segs);
  var side := &unit;
  var hk: Float := 0.35;
  if positive then hk := 1.3;
  var root := add(add(top, scale(normalizeOrZero(sw.math.sub(side, scale(up, dot(side, up)))), h * hk)), scale(up, h * 0.08));
  var lv := 5;
  if positive then lv := 6;
  channel(top, root, lv, 0.22, 0.7, 1, 0, 0, true, segs);
  if positive then
  begin
    var ld := range(0.03, 0.05);
    var sp := Arr([Arr([top, foot]), Arr([top, foot]), Arr([top, foot])]);
    exit(flash(Kind.Ground, ld, 1.2, Arr([Arr([0, 1]), Arr([0.14, 0.4]), Arr([0.38, 0.25])]), sp, segs, power, foot));
  end;
  var strokes := NewArr;
  strokes.push(Arr([0, 1]));
  var n: Integer;
  if isForced then n := 4 else n := 1 + Floor(Pow(u, 0.8) * 4);
  var t: Float := 0;
  for var i := 1 to n - 1 do
  begin
    if isForced then t := t + 0.075 else t := t + range(0.035, 0.12);
    if isForced then strokes.push(Arr([t, 0.7])) else strokes.push(Arr([t, range(0.35, 0.85)]));
  end;
  var spans := NewArr;
  for var i := 0 to ArrLen(strokes) - 1 do spans.push(Arr([top, foot]));
  var ld: Float;
  if isForced then ld := 0.03 else ld := range(0.02, 0.035);
  result := flash(Kind.Ground, ld, t + 0.5, strokes, spans, segs, power, foot);
end;

function TLightning.cloudFlash(const c: TVec; spread, power: Float; isForced: Boolean): Variant;
begin
  var up := normalize(c);
  var flat := function (const v: TVec): TVec
    begin
      result := normalizeOrZero(sw.math.sub(v, scale(up, dot(v, up) * 0.75)));
    end;
  var n: Integer;
  if isForced then n := 5 else n := 3 + Floor(u * 6);
  var strokes := NewArr;
  var spans: TVecArrays := [];
  var t: Float := 0;
  for var k := 0 to n - 1 do
  begin
    if isForced and (k = 0) then strokes.push(Arr([t, 1])) else strokes.push(Arr([t, range(0.25, 1)]));
    var o := scale(flat(&unit), spread * range(0, 0.6));
    var d := scale(flat(&unit), spread * range(0.3, 0.9));
    var span: TVecArray := [sw.math.sub(add(c, o), d), add(add(c, o), d)];
    spans.Add(span);
    t := t + range(0.04, 0.16);
  end;
  var segs := NewArr;
  var pts := channel(spans[0][0], spans[0][1], 6, 0.2, 0.7, 0, 0, 0, false, segs);
  var nb := 2 + Floor(u * 4);
  for var i := 0 to nb - 1 do
  begin
    var p := pts[Floor(u * (pts.Length - 1))];
    var d := scale(flat(&unit), spread * range(0.2, 0.6));
    channel(p, add(p, d), 4, 0.22, 0.4, 1, 0, 0, true, segs);
  end;
  var sv := NewArr;
  for var sp in spans do sv.push(Arr([sp[0], sp[1]]));
  result := flash(Kind.Cloud, 0, t + 0.3, strokes, sv, segs, power, c);
end;

procedure TLightning.step(dt, time: Float; wx: TStormWx; const plane, cam: TVec; ground: TStormGround);
begin
  if not (dt > 0) then exit;
  for var i := 0 to ArrLen(flashes) - 1 do flashes[i].age := JNum(flashes[i].age) + dt;
  flashes := flashes.filter(lambda (f: Variant): Boolean => JNum(f.age) < JNum(f.&end));
  var base := wx.base;
  var i := 0;
  while i < ArrLen(forced) do
  begin
    var fs := forced[i];
    if time + 0.04 < JNum(fs.at) then
    begin
      i := i + 1;
      continue;
    end;
    forced.splice(i, 1);
    var en := enu(plane);
    var e := en[0]; var n := en[1]; var up := en[2];
    var b := (JNum(fs.bearing) * PI) / 180;
    var dir := add(scale(e, Sin(b)), scale(n, Cos(b)));
    var a := (JNum(fs.km) * 1000) / R;
    var un := normalize(add(scale(up, Cos(a)), scale(dir, Sin(a))));
    var g: Float := 0;
    if Assigned(ground) then g := ground(scale(un, R));
    g := Max(g, 0);
    var f: Variant;
    if JStr(fs.kind) = Kind.Ground then
    begin
      var side := &unit;
      var top := add(scale(un, R + base + 3200), scale(sw.math.sub(side, scale(un, dot(side, un))), 500));
      f := groundFlash(top, scale(un, R + g), g, 1.2, true, false);
    end else f := cloudFlash(scale(un, R + base + 4500), 3500, 1.0, true);
    f.age := time - JNum(fs.at);
    sound(f, cam);
    flashes.push(f);
  end;
  var cells := wx.cells;
  if cells.Length = 0 then exit;
  var w := downwind(wx, cam);
  for var c in cells do
  begin
    var rc := c[3] * 1000;
    var age := c[4];
    var tall := smoothstep(LIGHTNING_TOP - 800, LIGHTNING_TOP + 800, c[5] - (c[5] - base) * (1 - stormTopShare(age)));
    var strength := tall * smoothstep(0.5, 0.9, age) * (0.12 + 0.88 * smoothstep(2200, 8500, rc)) * (0.5 + 0.5 * Max(wx.storms, 0.6));
    var len2 := lineOf(c)[0];
    var sup := supercell(c);
    var rate := ((strength * 10) / 60) * (1 + (0.7 * len2) / rc) * (1 + 5 * sup);
    if (rate <= 0) or (ArrLen(flashes) >= 12) or (u >= rate * dt) then continue;
    var cen := sw.math.sub(scale([c[0], c[1], c[2]], 1000), wx.cloudOff);
    var un := normalize(cen);
    var x := normalizeOrZero(cross(un, w));
    var at := c[5] - base;
    var htop := at * stormTopShare(age);
    var power := range(0.6, 1.3) * (0.6 + 0.4 * strength);
    var sh := shaftAt(sup);
    var sa := sh[0]; var sx := sh[1]; var sr := sh[2];
    var f: Variant;
    if u < 0.3 - 0.08 * sup then
    begin
      var isOut := u < 0.08 + 0.25 * sup;
      var far := isOut and (sup > 0);
      var along, across: Float;
      if far then begin along := range(1.6, 5.5) * rc; across := range(-1, 1) * rc; end
      else if isOut then begin along := range(1.4, 2.6) * rc; across := range(-0.8, 0.8) * rc; end
      else if len2 > 0 then begin along := (SHELF_F - SHELF_W - range(0.1, 1)) * rc; across := 0; end
      else
      begin
        along := sa * rc + range(-0.9, 0.9) * rc * sr;
        across := sx * rc + range(-0.9, 0.9) * rc * 0.94 * sr;
      end;
      across := across + range(-len2, len2);
      var footDir := normalize(add(add(scale(un, R), scale(w, along)), scale(x, across)));
      var g: Float := 0;
      if Assigned(ground) then g := ground(scale(footDir, R));
      g := Max(g, 0);
      var hstart: Float;
      if far then hstart := at - range(1200, 2200)
      else if isOut then hstart := at - 2500
      else hstart := Min(range(2000, 4500), htop * 0.6);
      var lean := hstart * 0.15;
      var ak: Float := 0.4;
      if far then ak := 0.85;
      var top := scale(normalize(add(add(scale(un, R), scale(w, along * ak + lean)), scale(x, across * 0.4))), R + base + hstart);
      var pk: Float := 1.0;
      if far then pk := 2.5 else if isOut then pk := 2.0;
      f := groundFlash(top, scale(footDir, R + g), g, power * pk, false, far);
    end else
    begin
      var anvil := (age > 0.7) and (u < 0.3);
      var crawl := anvil and (sup > 0) and (u < 0.7 * sup);
      var along, h: Float;
      if crawl then begin along := range(1.5, 7.5) * rc; h := at - range(2600, 4200); end
      else if anvil then begin along := range(1, 3.5) * rc; h := at - range(800, 2500); end
      else begin along := range(-0.4, 0.5) * rc; h := htop * range(0.35 - 0.15 * sup, 0.8); end;
      var ck: Float := 0;
      if crawl then ck := 1;
      var a1 := range(-0.5, 0.5) * rc * (1 + 2 * ck);
      var across := a1 + range(-len2, len2);
      var p := scale(normalize(add(add(scale(un, R), scale(w, along + h * (0.15 + 0.1 * sup))), scale(x, across))), R + base + h);
      var spread: Float;
      if crawl then spread := range(7000, 16000) else spread := clampS(0.5 * rc, 1500, 4500);
      var pk: Float := 0.8;
      if crawl then pk := 1.2;
      f := cloudFlash(p, spread, power * pk, false);
      if crawl then f.vis := 2.6;
    end;
    f.age := -JNum(f.leader);
    sound(f, cam);
    flashes.push(f);
  end;
end;

procedure TLightning.sound(f: Variant; const cam: TVec);
begin
  var near := Inf; var far: Float := 0;
  var at: TVec := [];
  for var i := 0 to ArrLen(f.segs) - 1 do
  begin
    var s := f.segs[i];
    if JNum(s.level) <> 0 then continue;
    var d := distance(TVec(s.a), cam);
    if d < near then
    begin
      near := d;
      at := TVec(s.a);
    end;
    far := Max(far, d);
  end;
  if (at.Length = 0) or (near > 40000) then exit;
  var pk: Float := 0.55;
  if JStr(f.kind) = Kind.Ground then pk := 1;
  var power := JNum(f.power) * pk;
  var th := NewObj;
  th.delay := near / SOUND_MS + Max(-JNum(f.age), 0);
  th.near := near;
  th.far := far;
  th.power := power;
  th.from := normalizeOrZero(sw.math.sub(at, cam));
  th.pos := f.foot;
  th.kind := f.kind;
  thunder.push(th);
end;

class function TLightning.light(f: Variant; dt: Float): TVec;
begin
  var b: Float := 0; var last := 0;
  var age := JNum(f.age);
  for var k := 0 to ArrLen(f.strokes) - 1 do
  begin
    var ts := JNum(f.strokes[k][0]); var amp := JNum(f.strokes[k][1]);
    if age >= ts then last := k;
    b := b + amp * stroke(age - ts, dt);
  end;
  result := [b * JNum(f.power), last];
end;

function TLightning.active: Boolean;
begin
  result := ArrLen(flashes) > 0;
end;

function TLightning.globals(const cam: TVec; dt: Float; &out: Variant): Integer;
begin
  var lit := NewArr;
  for var i := 0 to ArrLen(flashes) - 1 do
  begin
    var f := flashes[i];
    var bk := light(f, dt);
    var b := bk[0]; var k := Round(bk[1]);
    if b < 0.004 then continue;
    var sp := f.spans[Min(k, ArrLen(f.spans) - 1)];
    var a := TVec(sp[0]); var e := TVec(sp[1]);
    var d := distance(scale(add(a, e), 0.5), cam);
    var g := 0;
    if JStr(f.kind) = Kind.Ground then g := 1;
    lit.push(Arr([b / (1 + Pow(d / 20000, 2)), a, e, b, g]));
  end;
  lit.sort(lambda (x, y: Variant): Float => JNum(y[0]) - JNum(x[0]));
  var n := Min(ArrLen(lit), MAX_FLASHES);
  &out.fill(0);
  for var i := 0 to n - 1 do
  begin
    var a := TVec(lit[i][1]); var e := TVec(lit[i][2]); var b := JNum(lit[i][3]); var g := JNum(lit[i][4]);
    &out.set(Arr([a[0] - cam[0], a[1] - cam[1], a[2] - cam[2], b, e[0] - cam[0], e[1] - cam[1], e[2] - cam[2], g]), i * 8);
  end;
  result := n;
end;

function TLightning.segments(const cam: TVec; dt: Float; &out: Variant): Integer;
begin
  var n := 0;
  var mx := Min(MAX_SEGS, Floor(JNum(&out.length) / 8));
  for var fi := 0 to ArrLen(flashes) - 1 do
  begin
    var f := flashes[fi];
    var main: Float := 0; var side: Float := 0;
    var age := JNum(f.age);
    for var k := 0 to ArrLen(f.strokes) - 1 do
    begin
      var ts := JNum(f.strokes[k][0]); var amp := JNum(f.strokes[k][1]);
      var s := amp * stroke(age - ts, dt);
      main := main + s;
      if k = 0 then side := side + s * 1 else side := side + s * 0.08;
    end;
    var leader := JNum(f.leader);
    var hasLead := (age < 0) and (leader > 0);
    var lead: Float := 0;
    if hasLead then lead := (age + leader) / leader;
    var kindK: Float;
    if JStr(f.kind) = Kind.Ground then kindK := 1 else kindK := 0.3 * JNum(f.vis);
    var pw := Min(JNum(f.power), 1.5);
    for var si := 0 to ArrLen(f.segs) - 1 do
    begin
      var s := f.segs[si];
      var b: Float;
      var st := JNum(s.t); var lv := JNum(s.level);
      if hasLead then
      begin
        if st <= lead then b := 0.05 * (0.3 + 0.7 * clampS((st - lead + 0.15) / 0.15, 0, 1)) else b := 0;
      end else if lv = 0 then b := main
      else if lv = 1 then b := side * 0.55
      else b := side * 0.35;
      b := b * RT(pw * kindK * JNum(s.f));  // (JS b *= pw * kind * s.f)
      if (b < 0.002) or (n >= mx) then continue;
      var o := n * 8;
      var sa := TVec(s.a); var sb := TVec(s.b);
      &out[o] := sa[0] - cam[0];
      &out[o + 1] := sa[1] - cam[1];
      &out[o + 2] := sa[2] - cam[2];
      &out[o + 3] := s.w;
      &out[o + 4] := sb[0] - cam[0];
      &out[o + 5] := sb[1] - cam[1];
      &out[o + 6] := sb[2] - cam[2];
      &out[o + 7] := b;
      n := n + 1;
    end;
  end;
  result := n;
end;

// ---------------------------------------------------------------- rain field

constructor TRainField.Create;
begin
  fall := FALL;
  off := [0.0, 0.0, 0.0];
  prevCam := [];
  rel := [0.0, 0.0, 0.0];
end;

constructor TRainField.Create(afall: Float);
begin
  fall := afall;
  off := [0.0, 0.0, 0.0];
  prevCam := [];
  rel := [0.0, 0.0, 0.0];
end;

procedure TRainField.step(dt: Float; const cam, wind: TVec);
begin
  var vCam: TVec := [0.0, 0.0, 0.0];
  if (prevCam.Length > 0) and (dt > 0) then
  begin
    var v := scale(sw.math.sub(cam, prevCam), 1 / dt);
    if vlength(v) < 500 then vCam := v;
  end;
  prevCam := [cam[0], cam[1], cam[2]];
  if not (dt > 0) then exit;
  var en := enu(cam);
  var e := en[0]; var n := en[1]; var u := en[2];
  var rl := sw.math.sub(sw.math.sub(wind, scale(u, fall)), vCam);
  var k := Min(dt * 20, 1);
  rel := add(rel, scale(sw.math.sub(rl, rel), k));
  var d := scale(rel, dt);
  off := [RemEuclid(off[0] + dot(d, e), WRAP), RemEuclid(off[1] + dot(d, n), WRAP), RemEuclid(off[2] + dot(d, u), WRAP)];
end;

end.
