unit sw.birds;

// 1:1 port of NativeJS/src/birds.js
// Birds (port of birds.rs): flocks of five species around the aircraft, by
// place, season and hour, flying as each kind does, diving out of the
// aircraft's way, and now and then striking it. Pure: render/birds draws
// them, main turns strikes into thuds, feathers and damage (TPlane.birdStrike).
//
// The models (public/birds.bin.gz): per species a body, two wing segments a
// side hinged at the shoulder and the wrist, and a one-piece model for far
// away. Each wing segment is its own instance, turned about its hinge here.
//
// The species (flight figures rounded from Bruderer & Boldt 2001, Ibis
// 143:178-204; Bruderer et al. 2010, Ibis 152:272-291; Pennycuick 1990,
// J. Exp. Biol. 150:171-185):
// - herring gull: coasts, lakes; slow flaps and long glides, low;
// - carrion crow: anywhere on land, low, in ones and small groups;
// - common starling: fast, whirring wings; murmurations at dusk in autumn and winter;
// - common buzzard: soaring in thermals on sunny days, wings in a shallow V;
// - greylag goose: V formations a few hundred metres up when migrating.
//
// Real birds see an aircraft coming and dive out of its way (most strikes are
// birds that did not), so these do too, if they are alert.
//
// Flocks and birds are JS objects (the renderer and the tests read them):
// flock {kind, murmuration, migrating, steady, c, v, heading, turn, aglGoal,
// ground, climbing, anchor, birds, age, seed}; bird {p, v, slot, phase,
// flapping, bout, bank, flee, fleeV, alert, noticed, prevRel, alive}.
// env: {place(p) -> Place|null, ground(p) -> m|null, thermal(p, agl) -> m/s,
// wind(p, agl) -> planet m/s}. plane: {pos, vel, rot, shape (TBirdShape), flying}.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.aircraft.spec;

const
  GULL = 0; CROW = 1; STARLING = 2; BUZZARD = 3; GOOSE = 4;
  // Flocks further than this from the camera are dropped (m).
  GONE = 5500;

type
  TBirdInts = array of Integer;

  // span, mass (kg), speed (m/s), flapHz, amp (rad), glide share, dihedral
  // (rad), flock [min, max], agl band [lo, hi] (m), far (m), accel (m/s2)
  TBirdSpecies = class
  public
    name, de: String;
    span, mass, speed, flapHz, amp, glide, dihedral: Float;
    flock: TBirdInts;
    agl: TVec;
    far, accel: Float;
  end;

  // An aircraft's shape for the strike test, body frame (+X right, +Y up, -Z
  // forward): the fuselage as balls along its length, the wings, fin and
  // stabiliser as thin panels, the engine pods (or propeller) as balls.
  // balls: [{c, r, part, side?}], panels: [{p: [4 corners], h, part, side}].
  // part: 'nose' | 'fuse' | 'engine' | 'wing' | 'fin' | 'stab'.
  TBirdShape = class
  public
    balls: Variant;
    panels: Variant;
    constructor Create;
    class function &of(spec: TSpec): TBirdShape;
    // Where a bird (radius r) going from a to b (body frame) first meets the
    // aircraft: {t, at, part, side} or null.
    function hit(const a, b: TVec; rad: Float): Variant;
  end;

  TBirdRng = class
  public
    s: Integer;
    constructor Create(seed: Integer);
    function f: Float;
    function range(a, b: Float): Float;
    function int(a, b: Integer): Integer;
  end;

  // A body frame, camera-relative: origin and axes (scaled); near: moving wings.
  TBirdFrame = class
  public
    o, x, y, z: TVec;
    near: Boolean;
  end;

  TBirdVisible = function(const rel: TVec; radius: Float): Boolean;
  TBirdOut = procedure(mesh: Integer; const o, x, y, z: TVec);

  TBirds = class
  public
    flocks: Variant;
    rng: TBirdRng;
    nextSpawn: Float;
    time: Float;
    lastCam: Variant;
    settled: Float;
    // flocks asked for (tests, the console): [{kind, km, brg (deg, NaN = on the aircraft's path), agl}]
    forced: Variant;
    constructor Create(seed: Integer = $9e3779b9);
    function count: Integer;
    function nearest(const p: TVec): Float;
    // A flock of `kind` at c (any height: put at the height it wants over `ground`).
    function spawn(kind: Integer; c: TVec; place: Variant; murm: Boolean; ground: Float; birdsLeft: Integer): Variant;
    // Advance by dt around the camera; returns the strikes [{speed, kind, at (body), part, side, pos}].
    function step(dt: Float; const cam: TVec; const level: String; plane, env: Variant): Variant;
    procedure trySpawn(const cam: TVec; maxFlocks, maxBirds: Integer; plane, env: Variant);
    // The instances of the birds in view, camera-relative (see birds.js).
    procedure instances(const cam: TVec; px: Float; visible: TBirdVisible; reach, pivots: Variant; &out: TBirdOut);
  end;

function SPECIES: array of TBirdSpecies;
function KINDS: TBirdInts;
// The pieces of each species, in mesh order (render/birds).
function PIECES: array of String;
function meshId(kind, piece: Integer): Integer;
// How many flocks and birds at most, by quality.
function caps(const level: String): TBirdInts;
// Geese on the move: true in autumn, false in spring, null otherwise (northern seasons).
function migrating(p: Variant): Variant;
// Starlings gather over their roosts at dusk from October to mid-March.
function murmurationTime(p: Variant): Boolean;
// [weights per species (unnormalised), whether starlings would murmur]
function weights(p: Variant): Variant;
// The heading (deg from north) migrating geese keep.
function migrationHeading(p: Variant; autumn: Boolean): Float;
// A goose's place in the V: [right, forward, up] of the leader.
function vSlot(i: Integer; span: Float; longLeft: Boolean): TVec;
// Flapping: the hand follows the arm a little behind. [shoulder, wrist] (rad, tip up).
function flap(phase: Float; sp: TBirdSpecies): TVec;
function wingAngles(b: Variant; sp: TBirdSpecies; soaring: Boolean): TVec;
// How hard a strike is for the thud (0.3..2).
function thud(s: Variant): Float;
// Raise a placed flock to `agl` above its ground.
procedure liftFlock(fl: Variant; agl: Float);
procedure stepFlock(fl: Variant; dt, t: Float; plane, env: Variant; rng: TBirdRng; strikes: Variant);
function asBirdShape(v: Variant): TBirdShape;

implementation

var
  gSpecies: array of TBirdSpecies;

function mkSpecies(const name, de: String; span, mass, speed, flapHz, amp, glide, dihedral: Float; f0, f1: Integer; a0, a1, far, accel: Float): TBirdSpecies;
begin
  result := TBirdSpecies.Create;
  result.name := name; result.de := de;
  result.span := span; result.mass := mass; result.speed := speed; result.flapHz := flapHz;
  result.amp := amp; result.glide := glide; result.dihedral := dihedral;
  result.flock := [f0, f1];
  result.agl := [a0, a1];
  result.far := far; result.accel := accel;
end;

function SPECIES: array of TBirdSpecies;
begin
  if gSpecies.Length = 0 then
  begin
    gSpecies.Add(mkSpecies('gull', 'Möwe', 1.44, 1.0, 11.5, 2.9, 0.55, 0.45, 0.06, 2, 10, 15, 120, 1800, 5));
    gSpecies.Add(mkSpecies('crow', 'Krähe', 0.98, 0.5, 12.5, 3.6, 0.65, 0.12, 0.04, 1, 8, 10, 90, 1400, 6));
    gSpecies.Add(mkSpecies('starling', 'Star', 0.4, 0.08, 17, 11, 0.7, 0.25, 0, 15, 60, 10, 80, 900, 12));
    gSpecies.Add(mkSpecies('buzzard', 'Bussard', 1.2, 0.8, 10, 3, 0.5, 0.92, 0.14, 1, 3, 80, 900, 1800, 4));
    gSpecies.Add(mkSpecies('goose', 'Gans', 1.64, 3.3, 17, 3, 0.45, 0.03, 0.03, 9, 35, 300, 1200, 2600, 4));
  end;
  result := gSpecies;
end;

function KINDS: TBirdInts;
begin
  result := [GULL, CROW, STARLING, BUZZARD, GOOSE];
end;

function PIECES: array of String;
begin
  result := ['body', 'left inner', 'left outer', 'right inner', 'right outer', 'far'];
end;

function meshId(kind, piece: Integer): Integer;
begin
  result := kind * 6 + piece;
end;

function caps(const level: String): TBirdInts;
begin
  if level = 'off' then result := [0, 0]
  else if level = 'low' then result := [3, 60]
  else if level = 'medium' then result := [6, 250]
  else result := [10, 800];
end;

// ---------------------------------------------------------------- where and when
// A place: {lat (deg), doy (0 = 1 Jan), hour (local solar), sun (sine of its
// elevation), water (share around, 0..1), convection (0..1), rain (0..1)}

function northDoy(p: Variant): Float;
begin
  if JNum(p.lat) < 0 then result := FMod(FMod(JNum(p.doy) + 182.5, 365) + 365, 365)
  else result := JNum(p.doy);
end;

function migrating(p: Variant): Variant;
begin
  var d := northDoy(p);
  if (d >= 262) and (d <= 333) then exit(true);
  if (d >= 45) and (d <= 104) then exit(false);
  result := JNull;
end;

function murmurationTime(p: Variant): Boolean;
begin
  var d := northDoy(p);
  result := ((d >= 273) or (d <= 74)) and (JNum(p.hour) > 13) and (JNum(p.sun) >= -0.05) and (JNum(p.sun) < 0.14);
end;

function weights(p: Variant): Variant;
begin
  if JNum(p.sun) < -0.06 then exit(Arr([Arr([0, 0, 0, 0, 0]), false]));
  var water := JNum(p.water);
  var land := 1 - water;
  var tropics := Abs(JNum(p.lat)) < 23;
  var hour := JNum(p.hour);
  var day := (hour >= 10) and (hour < 17);
  var murm := murmurationTime(p) and not tropics;
  var w: TVec := [];
  w.Add(0.15 * land + (2 * Min(water, 0.6)) / 0.6);
  if water > 0.85 then w.Add(0) else w.Add(land);
  var a: Float := 0.45; if murm then a := 2.5;
  var tk: Float := 1; if tropics then tk := 0.1;
  w.Add(a * Max(land, 0.3) * tk);
  if day then w.Add(1.4 * JNum(p.convection) * land) else w.Add(0);
  if (not IsNullish(migrating(p))) and not tropics then w.Add(1.2) else w.Add((0.12 * Min(water, 0.5)) / 0.5);
  var wet := 1 - 0.85 * Min(Max(JNum(p.rain), 0), 1);
  var ws: TVec := [];
  for var x in w do ws.Add(x * wet);
  result := Arr([ws, murm]);
end;

function migrationHeading(p: Variant; autumn: Boolean): Float;
begin
  if JNum(p.lat) >= 0 then
  begin
    if autumn then exit(215) else exit(35);
  end;
  if autumn then result := 20 else result := 200;
end;

// ---------------------------------------------------------------- helpers

constructor TBirdRng.Create(seed: Integer);
begin
  s := ToU32(seed);
  if s = 0 then s := 1;
end;

function TBirdRng.f: Float;
begin
  s := ToU32(s + $6d2b79f5);
  var t := s;
  t := Imul(t xor Shr32(t, 15), t or 1);
  t := t xor (t + Imul(t xor Shr32(t, 7), t or 61));
  result := ToU32(t xor Shr32(t, 14)) / 4294967296;
end;

function TBirdRng.range(a, b: Float): Float;
begin
  result := a + (b - a) * f;
end;

function TBirdRng.int(a, b: Integer): Integer;
begin
  result := a + (Floor((b - a + 1) * f) mod (b - a + 1));
end;

function upAt(const p: TVec): TVec; begin result := normalize(p); end;
function altOf(const p: TVec): Float; begin result := vlength(p) - R; end;

function clampLen(const v: TVec; lo, hi: Float): TVec;
begin
  var l := vlength(v);
  if l < 1e-9 then exit(v);
  var k := Min(Max(l, lo), hi) / l;
  result := scale(v, k);
end;

function clampMax(const v: TVec; hi: Float): TVec;
begin
  var l := vlength(v);
  if l > hi then result := scale(v, hi / l) else result := v;
end;

function dist(const a, b: TVec): Float;
begin
  result := Hypot3(a[0] - b[0], a[1] - b[1], a[2] - b[2]);
end;

// east, north and up as one: e*x + n*y + u*z
function enuv(const e, n, u: TVec; x, y, z: Float): TVec;
begin
  result := [e[0] * x + n[0] * y + u[0] * z, e[1] * x + n[1] * y + u[1] * z, e[2] * x + n[2] * y + u[2] * z];
end;

function bearingVec(const p: TVec; deg: Float): TVec;
begin
  var en := enu(p);
  var a := (deg * PI) / 180;
  result := add(scale(en[0], Sin(a)), scale(en[1], Cos(a)));
end;

function ground0(const p: TVec): TVec;
begin
  result := scale(normalize(p), R);
end;

function sgn(x: Float): Float;
begin
  if x > 0 then result := 1 else if x < 0 then result := -1 else result := x;
end;

function asBirdShape(v: Variant): TBirdShape;
begin
  asm @result = @v; end;
end;

// ---------------------------------------------------------------- the strike test

constructor TBirdShape.Create;
begin
  balls := NewArr;
  panels := NewArr;
end;

function ball(const c: TVec; rad: Float; const part: String): Variant;
begin
  result := NewObj;
  result.c := c; result.r := rad; result.part := part;
end;

function panel(const p: TVecArray; h: Float; const part: String; side: Integer): Variant;
begin
  result := NewObj;
  var pa := NewArr;
  for var q in p do pa.push(q);
  result.p := pa; result.h := h; result.part := part; result.side := side;
end;

class function TBirdShape.&of(spec: TSpec): TBirdShape;
begin
  var sh := TBirdShape.Create;
  var nose := JNum(spec.hard[0][2]); var tail := JNum(spec.hard[3][2]);
  var len := tail - nose;
  var z := nose;
  while z < tail do
  begin
    var fs: TVec;
    if Truthy(spec.fuse) then fs := TVec(spec.fuse(z)) else fs := [0.6, 0.0, -0.6];
    var top := fs[0]; var bottom := fs[2];
    var rr := Max((top - bottom) * 0.5, 0.15);
    // the front fifth (or the first 6 m) is the nose and the windscreen
    var part := 'fuse';
    if z < nose + Min(0.2 * len, 6) then part := 'nose';
    sh.balls.push(ball([0, (top + bottom) * 0.5, z], rr, part));
    z := z + Max(rr * 0.7, 0.1);
  end;
  var NS := 8;
  var span := JNum(spec.span);
  for var si := 0 to 1 do
    for var i := 0 to NS - 1 do
    begin
      var a := (span * i) / NS; var b := (span * (i + 1)) / NS;
      var k := spec.wingSect(a);
      var h := Max(0.06 * JNum(k.c) * JNum(k.tf), 0.03);
      sh.panels.push(panel([wingPt(spec, si, a, 0, 0), wingPt(spec, si, b, 0, 0), wingPt(spec, si, b, 1, 0), wingPt(spec, si, a, 1, 0)], h, 'wing', si));
    end;
  var tl := spec.tail;
  var fb := TVec(tl.finBase); var ft := TVec(tl.finTip);
  var fc := 0.1 * len;
  var back2 := fc * 0.5;
  var lerpz := function (const p: TVec; k: Float): TVec
    begin
      result := [p[0], p[1], p[2] + back2 * k];
    end;
  sh.panels.push(panel([lerpz(fb, -1), lerpz(ft, -0.6), lerpz(ft, 0.6), lerpz(fb, 1)], 0.04 * fc, 'fin', 0));
  var st := TVec(tl.stabTip);
  var sc := 0.07 * len;
  for var sd := 0 to 1 do
  begin
    var side := 2 * sd - 1;
    var tip: TVec := [st[0] * side, st[1], st[2]];
    var root: TVec := [0, st[1], st[2]];
    var bz := sc * 0.5;
    sh.panels.push(panel([v3(root[0], root[1], root[2] - bz), v3(tip[0], tip[1], tip[2] - bz * 0.6), v3(tip[0], tip[1], tip[2] + bz * 0.6), v3(root[0], root[1], root[2] + bz)], 0.04 * sc, 'stab', sd));
  end;
  var pod := TVec(spec.hard[6]);
  var pr := Max(0.03 * span * 2, 0.3);
  var b1 := ball([pod[0], pod[1] + pr * 0.8, pod[2]], pr, 'engine');
  if pod[0] < 0 then b1.side := 0 else b1.side := 1;
  sh.balls.push(b1);
  if Abs(pod[0]) > 0.5 then
  begin
    var b2 := ball([-pod[0], pod[1] + pr * 0.8, pod[2]], pr, 'engine');
    if pod[0] < 0 then b2.side := 1 else b2.side := 0;
    sh.balls.push(b2);
  end;
  result := sh;
end;

// Where along a to b (0..1) the segment first comes within h of a triangle
// (a thin slab), and the point: [t, q] or null.
function segmentSlab(const a, b: TVec; const tri: TVecArray; h: Float): Variant;
begin
  var n := cross(sw.math.sub(tri[1], tri[0]), sw.math.sub(tri[2], tri[0]));
  if dot(n, n) < 1e-12 then exit(JNull);
  n := normalize(n);
  var da := dot(sw.math.sub(a, tri[0]), n); var db := dot(sw.math.sub(b, tri[0]), n);
  if ((da > h) and (db > h)) or ((da < -h) and (db < -h)) then exit(JNull);
  var t: Float := 0;
  if not ((Abs(da) <= h) or (Abs(da - db) < 1e-12)) then t := Min(Max((da - h * sgn(da)) / (da - db), 0), 1);
  var q := add(a, scale(sw.math.sub(b, a), t));
  var qp := sw.math.sub(q, scale(n, dot(sw.math.sub(q, tri[0]), n)));
  for var k := 0 to 2 do
  begin
    var e0 := tri[k]; var e1 := tri[(k + 1) mod 3];
    var outv := normalizeOrZero(cross(sw.math.sub(e1, e0), n));
    if dot(sw.math.sub(qp, e0), outv) > h then exit(JNull);
  end;
  result := Arr([t, q]);
end;

function TBirdShape.hit(const a, b: TVec; rad: Float): Variant;
begin
  var best: Variant := JNull;
  var keep := procedure (t: Float; const q: TVec; part, side: Variant)
    begin
      if (not Truthy(best)) or (t < JNum(best.t)) then
      begin
        best := NewObj;
        best.t := t; best.at := q; best.part := part; best.side := Coalesce(side, 0);
      end;
    end;
  var d := sw.math.sub(b, a);
  var dd := Max(dot(d, d), 1e-12);
  for var i := 0 to ArrLen(balls) - 1 do
  begin
    var bl := balls[i];
    var bc := TVec(bl.c);
    var t := Min(Max(dot(sw.math.sub(bc, a), d) / dd, 0), 1);
    var q := add(a, scale(d, t));
    if dist(q, bc) < JNum(bl.r) + rad then keep(t, q, bl.part, bl.side);
  end;
  for var i := 0 to ArrLen(panels) - 1 do
  begin
    var pn := panels[i];
    var p0 := TVec(pn.p[0]); var p1 := TVec(pn.p[1]); var p2 := TVec(pn.p[2]); var p3 := TVec(pn.p[3]);
    for var ti := 0 to 1 do
    begin
      var tri: TVecArray;
      if ti = 0 then tri := [p0, p1, p2] else tri := [p0, p2, p3];
      var hh := segmentSlab(a, b, tri, JNum(pn.h) + rad);
      if Truthy(hh) then keep(JNum(hh[0]), TVec(hh[1]), pn.part, pn.side);
    end;
  end;
  result := best;
end;

// ---------------------------------------------------------------- the flight

const
  // Flocks are kept between these distances from the camera (m).
  SPAWN_NEAR = 1300;
  SPAWN_FAR = 3500;
  SPAWN_EVERY = 1.5;
  // How far ahead (s) a bird sees the aircraft coming, and how near it must come before it dives (m).
  SEE_AHEAD = 4;
  SEE_NEAR = 40;

function GRAVB: Float; begin result := 9.81; end;

function vSlot(i: Integer; span: Float; longLeft: Boolean): TVec;
begin
  if i = 0 then exit([0.0, 0.0, 0.0]);
  var long := (i mod 3) <> 0;
  var rank: Integer;
  if long then rank := i - (i div 3) else rank := i div 3;
  var left := long = longLeft;
  var stp := 1.4 * span;
  var half := (30 * PI) / 180;
  var side: Float := 1;
  if left then side := -1;
  result := [side * rank * stp * Sin(half), -rank * stp * Cos(half), 0.15 * rank];
end;

// A starling's place in a murmuration: a loose ball folded and turned, with waves through it.
function murmurSlot(const s: TVec; t, seed: Float; const e, n, u: TVec): TVec;
begin
  var a := t * 0.35 + seed * 7;
  var sx := s[0] * (1 + 0.6 * Sin(a * 0.8));
  var sy := s[1] * (0.5 + 0.4 * Cos(a * 0.6 + 1));
  var sz := s[2] * 1.6 + 25 * Sin(s[0] * 0.03 + a);
  var yaw := a * 0.4;
  var x := sx * Cos(yaw) - sy * Sin(yaw);
  var y := sx * Sin(yaw) + sy * Cos(yaw);
  var wave := 12 * Sin(x * 0.04 - t * 1.6);
  result := enuv(e, n, u, x, y, sz + wave);
end;

function flap(phase: Float; sp: TBirdSpecies): TVec;
begin
  result := [sp.amp * Sin(phase) + 0.1, 0.55 * sp.amp * Sin(phase - 0.8)];
end;

function wingAngles(b: Variant; sp: TBirdSpecies; soaring: Boolean): TVec;
begin
  if JNum(b.flee) > 0 then exit([0.45, -0.9]);
  if (not Truthy(b.flapping)) or soaring then exit([sp.dihedral, 0.04]);
  result := flap(JNum(b.phase), sp);
end;

function thud(s: Variant): Float;
begin
  var e := 0.5 * SPECIES[Round(JNum(s.kind))].mass * JNum(s.speed) * JNum(s.speed);
  result := Min(0.3 + Sqrt(e / 1500), 2);
end;

{ TBirds }

constructor TBirds.Create(seed: Integer = $9e3779b9);
begin
  flocks := NewArr;
  rng := TBirdRng.Create(seed);
  nextSpawn := 0.5;
  time := 0;
  lastCam := JNull;
  settled := 0;
  forced := NewArr;
end;

function TBirds.count: Integer;
begin
  result := 0;
  for var i := 0 to ArrLen(flocks) - 1 do result := result + ArrLen(flocks[i].birds);
end;

function TBirds.nearest(const p: TVec): Float;
begin
  var m := Inf;
  for var i := 0 to ArrLen(flocks) - 1 do
  begin
    var bs := flocks[i].birds;
    for var j := 0 to ArrLen(bs) - 1 do m := Min(m, dist(TVec(bs[j].p), p));
  end;
  result := m;
end;

function TBirds.spawn(kind: Integer; c: TVec; place: Variant; murm: Boolean; ground: Float; birdsLeft: Integer): Variant;
begin
  var sp := SPECIES[kind];
  var rg := rng;
  var lo, hi: Float;
  if murm then begin lo := 60; hi := 180; end else begin lo := sp.agl[0]; hi := sp.agl[1]; end;
  var season := migrating(place);
  var onTheMove := (kind = GOOSE) and (not IsNullish(season)) and (rg.f < 0.8);
  if (kind = GOOSE) and not onTheMove then begin lo := 40; hi := 250; end;
  var aglGoal: Float;
  if kind = BUZZARD then aglGoal := rg.range(120, 300) else aglGoal := rg.range(lo, (lo + hi) * 0.5);
  var cnt: Integer;
  if murm then cnt := rg.int(200, 600) else cnt := rg.int(sp.flock[0], sp.flock[1]);
  var n := Min(cnt, birdsLeft);
  if n <= 0 then exit(JNull);
  var heading: Float;
  if onTheMove then heading := (migrationHeading(place, season = true) * PI) / 180 + rg.range(-0.3, 0.3)
  else heading := rg.range(0, 2 * PI);
  c := scale(normalize(c), R + ground + aglGoal);
  var en := enu(c);
  var e := en[0]; var nn := en[1]; var u := en[2];
  var fwd := add(scale(e, Sin(heading)), scale(nn, Cos(heading)));
  var v: TVec;
  if (kind = BUZZARD) or murm then v := [0.0, 0.0, 0.0] else v := scale(fwd, sp.speed);
  var longLeft := rg.f < 0.5;
  var birds := NewArr;
  for var i := 0 to n - 1 do
  begin
    var slot: TVec;
    if (kind = GOOSE) and onTheMove then slot := vSlot(i, sp.span, longLeft)
    else if kind = BUZZARD then
    begin
      var s0 := rg.range(-30, 30); var s1 := rg.range(-30, 30); var s2 := rg.range(-15, 15);
      slot := [s0, s1, s2];
    end else
    begin
      var rad: Float;
      if murm then rad := 90 else rad := 4 + 3 * Sqrt(n);
      var s0 := rg.range(-rad, rad); var s1 := rg.range(-rad, rad); var s2 := rg.range(-0.35, 0.35) * rad;
      slot := [s0, s1, s2];
    end;
    var b := NewObj;
    b.p := add(c, enuv(e, nn, u, slot[0], slot[1], slot[2]));
    if vlength(v) > 0 then b.v := v.Copy(0, v.Length) else b.v := scale(fwd, sp.speed);
    b.slot := slot;
    b.phase := rg.range(0, 2 * PI);
    b.flapping := rg.f > sp.glide;
    b.bout := rg.range(0, 2);
    b.bank := 0;
    b.flee := 0;
    b.fleeV := Arr([0, 0, 0]);
    b.alert := rg.range(0.55, 1);
    b.noticed := false;
    b.prevRel := JNull;
    b.alive := true;
    birds.push(b);
  end;
  var fl := NewObj;
  fl.kind := kind; fl.murmuration := murm; fl.migrating := onTheMove; fl.steady := onTheMove;
  fl.c := c; fl.v := v; fl.heading := heading; fl.turn := 0; fl.aglGoal := aglGoal; fl.ground := ground;
  fl.climbing := true; fl.anchor := c.Copy(0, c.Length); fl.birds := birds; fl.age := 0; fl.seed := rg.f;
  result := fl;
end;

function TBirds.step(dt: Float; const cam: TVec; const level: String; plane, env: Variant): Variant;
begin
  var strikes := NewArr;
  if dt <= 0 then exit(strikes);
  time := time + dt;
  // the camera jumped (a new start): start afresh there
  if Truthy(lastCam) and (dist(TVec(lastCam), cam) > 1000) then
  begin
    flocks.length := 0;
    settled := 0;
  end;
  lastCam := cam.Copy(0, cam.Length);
  settled := settled + dt;
  var cp := caps(level);
  var maxFlocks := cp[0]; var maxBirds := cp[1];
  var kept := NewArr;
  for var i := 0 to ArrLen(flocks) - 1 do
  begin
    var fl := flocks[i];
    if (maxFlocks > 0) and (dist(TVec(fl.c), cam) < GONE) and (ArrLen(fl.birds) > 0) then kept.push(fl);
  end;
  flocks := kept;
  nextSpawn := nextSpawn - dt;
  if nextSpawn <= 0 then
  begin
    nextSpawn := SPAWN_EVERY;
    trySpawn(cam, maxFlocks, maxBirds, plane, env);
  end;
  for var i := 0 to ArrLen(flocks) - 1 do stepFlock(flocks[i], dt, time, plane, env, rng, strikes);
  result := strikes;
end;

function findThermal(const c: TVec; agl: Float; env: Variant): Variant;
begin
  var best: Float := 0.4;
  var at: Variant := JNull;
  for var k := 0 to 11 do
  begin
    var d: Float := 1100;
    if k mod 2 = 0 then d := 600;
    var p := add(c, scale(bearingVec(c, k * 30), d));
    var w := JNum(env.thermal(p, agl));
    if w > best then
    begin
      best := w;
      at := p;
    end;
  end;
  result := at;
end;

procedure TBirds.trySpawn(const cam: TVec; maxFlocks, maxBirds: Integer; plane, env: Variant);
begin
  var used := count;
  if (ArrLen(forced) > 0) and (settled > 2) then
  begin
    var fo := forced[0];
    var kind := Round(JNum(fo.kind));
    var km := JNum(fo.km);
    var pvel := TVec(plane.vel); var ppos := TVec(plane.pos);
    var onPath := IsNaNJS(fo.brg) and (vlength(pvel) > 1);
    var c: TVec;
    if onPath then c := add(ppos, scale(normalize(pvel), km * 1000))
    else c := add(ground0(cam), scale(bearingVec(cam, JNum(fo.brg)), km * 1000));
    var g := env.ground(c); var place := env.place(c);
    if (not IsNullish(g)) and Truthy(place) then
    begin
      var murm := (kind = STARLING) and murmurationTime(place);
      var fl := spawn(kind, c, place, murm, JNum(g), 800);
      if Truthy(fl) then
      begin
        var agl: Float;
        if not IsNullish(fo.agl) then agl := JNum(fo.agl)
        else if onPath then agl := altOf(c) - JNum(g)
        else agl := altOf(ppos) - JNum(g);
        liftFlock(fl, agl);
        // flying the aircraft's way, so it catches them up slowly
        var en := enu(TVec(fl.c));
        var e := en[0]; var n := en[1];
        if (vlength(pvel) > 1) and (JNum(fl.kind) <> BUZZARD) and not Truthy(fl.murmuration) then
        begin
          var hd := ArcTan2(dot(pvel, e), dot(pvel, n));
          fl.heading := hd;
          fl.turn := 0;
          fl.steady := true;
          var v := scale(add(scale(e, Sin(hd)), scale(n, Cos(hd))), SPECIES[Round(JNum(fl.kind))].speed);
          for var i := 0 to ArrLen(fl.birds) - 1 do fl.birds[i].v := v.Copy(0, v.Length);
        end;
        flocks.push(fl);
      end;
      forced.shift();
    end;
    exit;
  end;
  if (ArrLen(flocks) >= maxFlocks) or (used >= maxBirds) then exit;
  var rg := rng;
  var d := rg.range(SPAWN_NEAR, SPAWN_FAR);
  var c := add(ground0(cam), scale(bearingVec(cam, rg.range(0, 360)), d));
  var g := env.ground(c); var place := env.place(c);
  if IsNullish(g) or not Truthy(place) then exit;
  var wm := weights(place);
  var w := TVec(wm[0]); var murm0 := Truthy(wm[1]);
  var total: Float := 0;
  for var x in w do total := total + x;
  if (total < 0.05) or (rg.f > Min(total / 2, 1)) then exit;
  var pick := rg.f * total;
  var kind := CROW;
  for var k in KINDS do
  begin
    if pick < w[k] then
    begin
      kind := k;
      break;
    end;
    pick := pick - w[k];
  end;
  var anyMurm := false;
  for var i := 0 to ArrLen(flocks) - 1 do if Truthy(flocks[i].murmuration) then anyMurm := true;
  var murm := murm0 and (kind = STARLING) and not anyMurm;
  if kind = BUZZARD then
  begin
    var th := findThermal(c, 150, env);
    if not IsNullish(th) then c := TVec(th);
  end;
  var fl := spawn(kind, c, place, murm, JNum(g), maxBirds - used);
  if Truthy(fl) then flocks.push(fl);
end;

procedure liftFlock(fl: Variant; agl: Float);
begin
  var dz := agl - JNum(fl.aglGoal);
  fl.aglGoal := agl;
  var u := upAt(TVec(fl.c));
  var c := add(TVec(fl.c), scale(u, dz));
  fl.c := c;
  fl.anchor := c.Copy(0, c.Length);
  for var i := 0 to ArrLen(fl.birds) - 1 do fl.birds[i].p := add(TVec(fl.birds[i].p), scale(u, dz));
end;

procedure stepFlock(fl: Variant; dt, t: Float; plane, env: Variant; rng: TBirdRng; strikes: Variant);
begin
  var kind := Round(JNum(fl.kind));
  var sp := SPECIES[kind];
  fl.age := JNum(fl.age) + dt;
  var en := enu(TVec(fl.c));
  var e := en[0]; var n := en[1]; var u := en[2];
  var g := env.ground(fl.c);
  if not IsNullish(g) then fl.ground := g;
  var ground := JNum(fl.ground);
  var agl := altOf(TVec(fl.c)) - ground;
  var wind := TVec(env.wind(fl.c, Max(agl, 5)));
  var climb: Float;
  var murmur := Truthy(fl.murmuration);
  if kind = BUZZARD then
  begin
    var lift := JNum(env.thermal(fl.c, agl));
    if Truthy(fl.climbing) and ((lift < 0.3) or (agl > 900)) then
    begin
      fl.climbing := false;
      fl.heading := rng.range(0, 2 * PI);
    end else if (not Truthy(fl.climbing)) and (lift > 0.8) and (agl < 800) then fl.climbing := true;
    if Truthy(fl.climbing) then
    begin
      fl.v := wind;
      climb := Max(lift - 0.9, -0.5);
    end else
    begin
      var hd := JNum(fl.heading);
      fl.v := add(scale(add(scale(e, Sin(hd)), scale(n, Cos(hd))), 12), wind);
      if agl < 120 then climb := 0.5 else climb := -1;
      var p: Variant := JNull;
      if agl < 120 then p := findThermal(TVec(fl.c), agl, env);
      if Truthy(p) then
      begin
        var d := sw.math.sub(TVec(p), TVec(fl.c));
        fl.heading := ArcTan2(dot(d, e), dot(d, n));
      end;
    end;
  end else if murmur then
  begin
    var a := t * 0.11 + JNum(fl.seed) * 10;
    var goal := add(TVec(fl.anchor), enuv(e, n, u, 180 * Sin(a), 120 * Sin(a * 1.7), 0));
    var &to := sw.math.sub(goal, TVec(fl.c));
    var flat := sw.math.sub(&to, scale(u, dot(&to, u)));
    fl.v := add(clampMax(flat, 14), scale(wind, 0.3));
    climb := Min(Max(JNum(fl.aglGoal) + 40 * Sin(t * 0.23 + JNum(fl.seed)) - agl, -4), 4) * 0.4;
  end else
  begin
    var wander: Float := 0.25;
    if Truthy(fl.steady) then wander := 0.02;
    fl.turn := Min(Max(JNum(fl.turn) + rng.range(-1, 1) * wander * dt, -wander), wander) * (1 - 0.2 * dt);
    fl.heading := JNum(fl.heading) + JNum(fl.turn) * dt;
    if (not Truthy(fl.steady)) and (rng.f < dt / 25) then fl.aglGoal := rng.range(sp.agl[0], (sp.agl[0] + sp.agl[1]) * 0.5);
    var hd := JNum(fl.heading);
    fl.v := add(scale(add(scale(e, Sin(hd)), scale(n, Cos(hd))), sp.speed), wind);
    climb := Min(Max((JNum(fl.aglGoal) - agl) * 0.25, -3), 3);
  end;
  if agl < 8 then climb := Max(climb, 3);
  var fv := TVec(fl.v);
  fl.c := add(TVec(fl.c), scale(add(fv, scale(u, climb)), dt));
  var fc := TVec(fl.c);
  var hd := JNum(fl.heading);
  var fwdH := add(scale(e, Sin(hd)), scale(n, Cos(hd)));
  var rightH := cross(fwdH, u);
  var formation := (kind = GOOSE) and Truthy(fl.migrating);
  var speed := sp.speed;
  var flying := Truthy(plane.flying);
  var ppos := TVec(plane.pos); var pvel := TVec(plane.vel);
  var toPlane := qConj(TVec(plane.rot));
  var birds := fl.birds;
  var nb := ArrLen(birds);
  var climbing := Truthy(fl.climbing);
  for var i := 0 to nb - 1 do
  begin
    var b := birds[i];
    if not Truthy(b.alive) then continue;
    var slot := TVec(b.slot);
    var target: TVec;
    if (kind = BUZZARD) and climbing then
    begin
      // each its own circle, 25-55 m across, over the thermal
      var rr := 25 + 30 * RT((slot[0] + 30) / 60);
      var sg: Float := -1;
      if slot[1] > 0 then sg := 1;
      var w := (speed / rr) * sg;
      var a := t * w + slot[1];
      target := add(fc, add(scale(add(scale(e, Cos(a)), scale(n, Sin(a))), rr), scale(u, slot[2])));
    end else
    begin
      var s: TVec;
      if formation then s := add(add(scale(rightH, slot[0]), scale(fwdH, slot[1])), scale(u, slot[2]))
      else if murmur then s := murmurSlot(slot, t, JNum(fl.seed), e, n, u)
      else
      begin
        var w := Sin(t * 0.3 + slot[0] * 0.1);
        s := enuv(e, n, u, slot[0] + 3 * w, slot[1] + 3 * Cos(t * 0.27 + slot[1]), slot[2]);
      end;
      target := add(fc, s);
    end;
    var tg := altOf(target) - ground;
    if tg < 4 then target := add(target, scale(u, 4 - tg));
    var bp := TVec(b.p); var bv := TVec(b.v);
    var want := add(add(scale(sw.math.sub(target, bp), 0.6), fv), scale(u, climb));
    if altOf(bp) - ground < 3 then want := add(want, scale(u, 4));
    // keep a little apart from one neighbour
    var j := (i + 1 + Floor(t * 3)) mod nb;
    if (j <> i) and (kind <> BUZZARD) then
    begin
      var d := sw.math.sub(bp, TVec(birds[j].p));
      var dl := vlength(d);
      var gk: Float := 2.5;
      if murmur then gk := 1.5;
      var gap := sp.span * gk;
      if (dl < gap) and (dl > 1e-3) then want := add(want, scale(d, ((gap - dl) * 3) / dl));
    end;
    // the aircraft: dive away if it is coming close
    if flying then
    begin
      var rv0 := sw.math.sub(bp, ppos);
      var rv := sw.math.sub(pvel, bv);
      var rl := Max(vlength(rv0), 1e-3);
      var closing := dot(rv0, rv) / rl;
      var tca := Max(dot(rv0, rv) / Max(dot(rv, rv), 1e-6), 0);
      var miss := vlength(sw.math.sub(rv0, scale(rv, tca)));
      var threat := (rl < SEE_NEAR) or ((closing > 0) and (tca < SEE_AHEAD) and (miss < 25));
      if threat and not Truthy(b.noticed) then
      begin
        // one chance per approach: it dives, or never sees it coming
        b.noticed := true;
        if rng.f < JNum(b.alert) then
        begin
          var rvn := normalizeOrZero(rv);
          var away := normalizeOrZero(sw.math.sub(rv0, scale(rvn, dot(rv0, rvn))));
          var above := dot(away, u) > 0.3;
          var uk: Float := -1;
          if above then uk := 0.2;
          b.fleeV := scale(normalizeOrZero(add(scale(away, 0.8), scale(u, uk))), speed * 1.3);
          b.flee := 1.8;
        end;
      end else if (not threat) and (rl > 300) then b.noticed := false;
    end;
    if JNum(b.flee) > 0 then
    begin
      b.flee := JNum(b.flee) - dt;
      want := add(TVec(b.fleeV), wind);
    end;
    var fleeing := JNum(b.flee) > 0;
    // steer: limited acceleration, about the cruising airspeed
    var air := clampLen(sw.math.sub(want, wind), speed * 0.6, speed * 1.5);
    var goal := add(air, wind);
    var fk: Float := 1;
    if fleeing then fk := 2;
    var dv := clampMax(sw.math.sub(goal, bv), sp.accel * dt * fk);
    var v0 := bv;
    bv := add(bv, dv);
    b.v := bv;
    var p0 := bp;
    bp := add(bp, scale(bv, dt));
    b.p := bp;
    // bank into the turn
    var fwd := normalizeOrZero(sw.math.sub(bv, wind));
    var lat := dot(sw.math.sub(bv, v0), cross(fwd, upAt(bp))) / dt;
    var goalBank := Min(Max(ArcTan(lat / GRAVB), -1), 1);
    b.bank := JNum(b.bank) + (goalBank - JNum(b.bank)) * Min(dt * 4, 1);
    // bouts of flapping and gliding, more flapping to climb
    b.bout := JNum(b.bout) - dt;
    if JNum(b.bout) <= 0 then
    begin
      var climbingB := (dot(sw.math.sub(bv, v0), upAt(bp)) > 0) or (climb > 1);
      var flapping: Boolean;
      if kind = BUZZARD then flapping := (not Truthy(fl.climbing)) and (rng.f < 0.15)
      else flapping := climbingB or (rng.f > sp.glide);
      b.flapping := flapping;
      if flapping then b.bout := rng.range(1, 4)
      else b.bout := (rng.range(1, 4) * sp.glide) / Max(1 - sp.glide, 0.1);
    end;
    if Truthy(b.flapping) or (JNum(b.flee) > 0) then b.phase := FMod(JNum(b.phase) + 2 * PI * sp.flapHz * dt, 2 * PI);
    // struck by the aircraft?
    if flying and Truthy(plane.shape) and (dist(bp, ppos) < 200) then
    begin
      var rel := qRotate(toPlane, sw.math.sub(bp, ppos));
      var prev: TVec;
      if IsNullish(b.prevRel) then prev := qRotate(toPlane, sw.math.sub(p0, ppos)) else prev := TVec(b.prevRel);
      var h := asBirdShape(plane.shape).hit(prev, rel, sp.span * 0.2);
      if Truthy(h) then
      begin
        b.alive := false;
        var st := NewObj;
        st.speed := vlength(sw.math.sub(pvel, bv)); st.kind := kind; st.at := h.at; st.part := h.part; st.side := h.side;
        st.pos := bp.Copy(0, bp.Length);
        strikes.push(st);
      end;
      b.prevRel := rel;
    end else b.prevRel := JNull;
  end;
  var alive := NewArr;
  for var i := 0 to nb - 1 do if Truthy(birds[i].alive) then alive.push(birds[i]);
  fl.birds := alive;
end;

function anyOrthoB(const v: TVec): TVec;
begin
  var a: TVec;
  if Abs(v[0]) < 0.9 then a := [1.0, 0.0, 0.0] else a := [0.0, 1.0, 0.0];
  result := normalize(cross(v, a));
end;

// The body's frame (camera-relative): origin and axes x right, y up, z back,
// scaled so it never draws under about three pixels; near: close enough for
// moving wings.
function birdFrame(b: Variant; const rel: TVec; d: Float; sp: TBirdSpecies; px, reach: Float): TBirdFrame;
begin
  var bp := TVec(b.p); var bv := TVec(b.v);
  var up0 := upAt(bp);
  var fwd: TVec;
  if dot(bv, bv) > 1e-6 then fwd := normalize(bv) else fwd := anyOrthoB(up0);
  var right := cross(fwd, up0);
  if dot(right, right) > 1e-9 then right := normalize(right) else right := anyOrthoB(up0);
  var up := cross(right, fwd);
  var q := qAxisAngle(fwd, JNum(b.bank));
  right := qRotate(q, right);
  up := qRotate(q, up);
  var s := Min(Max((3 * px * d) / (2 * Max(reach, 0.05)), 1), 8);
  result := TBirdFrame.Create;
  result.o := rel; result.x := scale(right, s); result.y := scale(up, s); result.z := scale(fwd, -s);
  result.near := d < 320 * sp.span;
end;

function mpB(const X, Y, Z, p: TVec): TVec;
begin
  result := [X[0] * p[0] + Y[0] * p[1] + Z[0] * p[2], X[1] * p[0] + Y[1] * p[1] + Z[1] * p[2], X[2] * p[0] + Y[2] * p[1] + Z[2] * p[2]];
end;

// A frame turned by a about its own backward axis (z) through pivot (model coordinates).
function hinge(fr: TBirdFrame; const pivot: TVec; a: Float): TBirdFrame;
begin
  var c := Cos(a); var s := Sin(a);
  // rotated axes: x' = x c + y s, y' = -x s + y c (rotation about z)
  var x := add(scale(fr.x, c), scale(fr.y, s));
  var y := add(scale(fr.x, -s), scale(fr.y, c));
  // the pivot stays put: o' = o + M p - M' p
  result := TBirdFrame.Create;
  result.o := add(fr.o, sw.math.sub(mpB(fr.x, fr.y, fr.z, pivot), mpB(x, y, fr.z, pivot)));
  result.x := x; result.y := y; result.z := fr.z; result.near := fr.near;
end;

procedure TBirds.instances(const cam: TVec; px: Float; visible: TBirdVisible; reach, pivots: Variant; &out: TBirdOut);
begin
  for var fi := 0 to ArrLen(flocks) - 1 do
  begin
    var fl := flocks[fi];
    var kind := Round(JNum(fl.kind));
    var sp := SPECIES[kind];
    var far := sp.far;
    if Truthy(fl.murmuration) then far := 3000;
    if dist(TVec(fl.c), cam) > far + 400 then continue;
    var bs := fl.birds;
    for var bi := 0 to ArrLen(bs) - 1 do
    begin
      var b := bs[bi];
      var rel := sw.math.sub(TVec(b.p), cam);
      var d := vlength(rel);
      if (d > far) or not visible(rel, sp.span) then continue;
      var fr := birdFrame(b, rel, d, sp, px, JNum(reach[kind]));
      if not fr.near then
      begin
        &out(meshId(kind, 5), fr.o, fr.x, fr.y, fr.z);
        continue;
      end;
      &out(meshId(kind, 0), fr.o, fr.x, fr.y, fr.z);
      var ang := wingAngles(b, sp, (kind = BUZZARD) and Truthy(fl.climbing));
      var piv := pivots[kind];
      // left wing up is a turn about the backward axis (+Z) by minus the angle
      for var sd := 0 to 1 do
      begin
        var side := sd * 2;
        var sign: Float := -1;
        if sd = 1 then sign := 1;
        var inner := hinge(fr, TVec(piv[side]), sign * ang[0]);
        var outer := hinge(inner, TVec(piv[side + 1]), sign * ang[1]);
        &out(meshId(kind, 1 + side), inner.o, inner.x, inner.y, inner.z);
        &out(meshId(kind, 2 + side), outer.o, outer.x, outer.y, outer.z);
      end;
    end;
  end;
end;

end.
