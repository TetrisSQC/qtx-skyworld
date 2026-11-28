unit sw.damage;

// 1:1 port of NativeJS/src/damage.js
// Progressive damage (port of src/damage.rs): what has been torn off the
// aircraft, and the pieces that tumble away afterwards.
//
// A break is a ragged plane through the body frame (`TTear`). The plane shader
// cuts any piece along it (`tear_d` in render/shaders), so the stump left
// on the aircraft and the part falling away are the same mesh seen from the
// two sides of the same tear, with the same ragged edge.
//
// Frames as in Rust: body +X right, +Y up, -Z forward. Pure (no GPU, no
// world): plane keeps a `TDamage` and asks for parts to be shed; main hands
// the requests to `TSheds`, which flies them and lists what to draw.
//
// Data that travels through the game stays plain JS objects (Variant), as in
// the original: shed requests (`shedReq`), folds (`foldAt`, `NO_FOLD`), the
// flying parts (`TSheds.items`) and draw list entries. Tears inside them are
// TTear instances. JS getters `some`, `torn`, `broken` are methods here.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.airframe, sw.aircraft.spec;

type
  // A break through a piece. mode 1 keeps the side where n·L < d, -1 the other
  // side; ±2 the same with |L.x| in place of L.x (both halves at once). jag: how
  // ragged its edge is (m).
  TTear = class
  public
    n: TVec;
    d: Float;
    mode: Float;
    jag: Float;
    constructor Create(const an: TVec; ad, amode, ajag: Float); overload;
    constructor Create(const an: TVec; ad, amode: Float); overload;
    class function none: TTear; static;
    function some: Boolean;
    // the same break seen from the other side
    function flip: TTear;
    // moved so the kept side grows by `by` metres (spars poking out past torn skin)
    function grow(by: Float): TTear;
    // does the break (without its ragged edge) keep this body-frame point?
    function keeps(const p: TVec): Boolean;
    // [nx, ny, nz, d] for the shader
    function gpu: TVec;
  end;
  TTearArray = array of TTear;

  // Everything that can be wrong with the airframe.
  TDamage = class
  public
    spec: TSpec;
    // span station each wing now ends at (spec.span = whole), left then right
    wing: TFloatArray;
    // the break each wing stump ends in (NONE with a shorter `wing`: a straight cut there)
    wingTear: TTearArray;
    // the tail broken off through the tail cone: the break the stump keeps (NONE: attached)
    tail: TTear;
    // how battered the fuselage is, 0..1
    hull: Float;
    // control surfaces: 1 sound, 0.5 hanging from one hinge, 0 gone
    aileron: TFloatArray;
    flap: TFloatArray;
    // left and right halves of the elevator and of the stabiliser (1 or 0)
    elevator: TFloatArray;
    stab: TFloatArray;
    // how much of the rudder's and the fin's height is left
    rudder: Float;
    fin: Float;
    // 1 both blades, 0.5 one blade snapped, 0 gone
    prop: Float;
    // engine health: below 1 it loses power, at 0 it has seized
    engine: Float;
    // the windscreen: 0 sound, 0.5 cracked (a bird), 1 smashed through
    screen: Float;
    gear: array of Boolean;
    // scrapes and dents, by breakable group
    scuff: TFloatArray;
    // a wing buckled but still hanging on (foldAt), left and right (JS objects)
    fold: array of Variant;
    // a lasting dent (plane _dent): centre (body frame) and radius; the way it was pushed in and its depth (m)
    crumple: TFloatArray;
    crumpleDir: TFloatArray;
    vibe: Float;
    fatigue: Float;
    flutter: Float;
    flapStress: Float;
    constructor Create(aspec: TSpec; gearCount: Integer);
    // a copy (the tears are immutable, so shared)
    function clone: TDamage;
    // Pieces that are no longer there at all.
    function hidden(p: TPiece): Boolean;
    // The breaks that cut a piece as it is drawn on the aircraft.
    function tearsFor(p: TPiece): TTearArray;
    // The break a wing stump ends in (NONE: the whole wing).
    function stump(s: Integer): TTear;
    // How ragged the edges drawn on a piece are.
    function jagFor(p: TPiece): Float;
    // anything cut on the aircraft as drawn (a stump, a tail half, a snapped blade)
    function torn: Boolean;
    // Wing area outboard of span station b on one side (m²).
    function wingLost(b: Float): Float;
    // How much of the ailerons is still on a wing that ends at b.
    function aileronFrac(b: Float): Float;
    // anything broken off at all (the airframe is no longer whole)
    function broken: Boolean;
    // What is wrong, one line each, for the HUD (German, as the rest of the web HUD).
    function report: TStrArray;
  end;

  // xorshift, for the scatter of the parts
  TRng = class
  public
    s: Integer;
    constructor Create(seed: Integer);
    function f: Float;
    function range(a, b: Float): Float;
    function dir: TVec;
  end;

  // Parts that have left the aircraft (see the JS for the item layout).
  TSheds = class
  public
    items: Variant;
    rng: TRng;
    constructor Create(seed: Integer = 1);
    procedure clear;
    // Spawn whatever req tears off; returns how many bodies.
    function spawn(req: Variant; dmg: TDamage; const pieces: TPieceArray; pose: Variant; const pos: TVec; const rot: TQuat; const vel: TVec): Integer;
    // Fly them on. ground(lat, lon) -> {h, water} or null (world.ground).
    procedure update(dt: Float; ground: Variant);
    // What to draw: {piece, model, tears, jag, scuff, seed, char} within maxDist.
    function drawList(const cam: TVec; maxDist: Float = 3000): Variant;
  end;

// How ragged a torn edge is (metres of wander either side of the break).
function JAG: Float;
function NONE: TTear;
// Side sign helper (0: -1, else 1)
function sgn(side: Integer): Float;
// No wing hanging.
function NO_FOLD: Variant;
// A buckled wing (damage.rs Fold).
function foldAt(spec: TSpec; s: Integer; root: Float; tear, outer: TTear; tip: Float; up: Boolean; hold: Float): Variant;
// Where the hanging part is drawn: its rest pose swung about the hinge (column-major 4x4).
function foldMat(f: Variant): TFloatArray;
// An angled break across wing s near span `station`.
function wingBreak(spec: TSpec; s: Integer; station, tz, ty, jag: Float; prev: TTear): TTear;
// The tail broken off through the tail cone at z, slanted by tx, ty.
function tailBreak(spec: TSpec; z, tx, ty, jag: Float): TTear;
// Which breakable group a hard point of the airframe belongs to (see spec.hard).
function hardGroup(hi: Integer): Integer;
// Something has just come off: the flight model asks the game to let it go.
function shedReq(sel: Variant; tear: TTear; const kick: TVec; spin: Float): Variant; overload;
function shedReq(sel: Variant; tear: TTear; const kick: TVec; spin: Float; extra: Variant): Variant; overload;
// A buckled wing drawn (main.rs).
function foldDrawList(dmg: TDamage; const pieces: TPieceArray; poses: Variant; const model: TFloatArray): Variant;
// point through a column-major 4x4
function xform(const m: TFloatArray; const p: TVec): TVec;
function cross3(const a, b: TVec): TVec;
function nrm3(const v: TVec): TVec;
// a Variant holding a TTear
function asTear(v: Variant): TTear;

implementation

var
  FNone: TTear;
  FNoFold: Variant;

function JAG: Float; begin result := 0.14; end;
// (inside TTear the field `jag` hides JAG)
function jagDefault: Float; begin result := JAG; end;

function asTear(v: Variant): TTear;
begin
  asm @result = @v; end;
end;

function FA(v: Variant): TFloatArray;
begin
  asm @result = @v; end;
end;

function nrm3(const v: TVec): TVec;
begin
  var l := Hypot3(v[0], v[1], v[2]);
  if l > 1e-12 then result := [v[0] / l, v[1] / l, v[2] / l] else result := [0.0, 0.0, 0.0];
end;

function cross3(const a, b: TVec): TVec;
begin
  result := [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
end;

{ TTear }

constructor TTear.Create(const an: TVec; ad, amode, ajag: Float);
begin
  n := an;
  d := ad;
  mode := amode;
  jag := ajag;
end;

constructor TTear.Create(const an: TVec; ad, amode: Float);
begin
  // (not Create(an, ad, amode, JAG): a constructor called inside one makes a new object)
  n := an;
  d := ad;
  mode := amode;
  jag := jagDefault;
end;

class function TTear.none: TTear;
begin
  result := TTear.Create([0.0, 0.0, 0.0], 0, 0, 0);
end;

function TTear.some: Boolean;
begin
  result := mode <> 0;
end;

function TTear.flip: TTear;
begin
  result := TTear.Create(n, d, -mode, jag);
end;

function TTear.grow(by: Float): TTear;
begin
  if mode = 0 then exit(Self);
  result := TTear.Create(n, d + by * MathSign(mode), mode, jag);
end;

function TTear.keeps(const p: TVec): Boolean;
begin
  if mode = 0 then exit(true);
  var x: Float;
  if Abs(mode) > 1.5 then x := Abs(p[0]) else x := p[0];
  var v := x * n[0] + p[1] * n[1] + p[2] * n[2] - d;
  result := (v < 0) = (mode > 0);
end;

function TTear.gpu: TVec;
begin
  result := [n[0], n[1], n[2], d];
end;

function NONE: TTear;
begin
  if FNone = nil then FNone := TTear.none;
  result := FNone;
end;

function sgn(side: Integer): Float;
begin
  if side = 0 then result := -1 else result := 1;
end;

function NO_FOLD: Variant;
begin
  if IsUndef(FNoFold) then
  begin
    var o := NewObj;
    o.on := false;
    FNoFold := Frozen(o);
  end;
  result := FNoFold;
end;

// The break through one or both halves of a tail surface that lives at |x| > d.
function halves(const h: TFloatArray; d: Float): TTear;
begin
  var l := h[0] < 0.5; var r := h[1] < 0.5;
  if l and r then exit(TTear.Create([1.0, 0.0, 0.0], d, 2));
  if l then exit(TTear.Create([-1.0, 0.0, 0.0], d, 1));
  if r then exit(TTear.Create([1.0, 0.0, 0.0], d, 1));
  result := NONE;
end;

function roleArg(p: TPiece): Integer;
begin
  result := Round(JNum(p.role.arg));
end;

function isStructure(p: TPiece): Boolean;
begin
  result := (p.role.id = 'WingStructure') or (p.role.id = 'TailStructure');
end;

{ TDamage }

constructor TDamage.Create(aspec: TSpec; gearCount: Integer);
begin
  spec := aspec;
  var span := JNum(spec.span);
  wing := [span, span];
  wingTear := [NONE, NONE];
  tail := NONE;
  hull := 0;
  aileron := [1.0, 1.0];
  flap := [1.0, 1.0];
  elevator := [1.0, 1.0];
  stab := [1.0, 1.0];
  rudder := 1;
  fin := 1;
  prop := 1;
  engine := 1;
  screen := 0;
  gear := [];
  for var i := 0 to gearCount - 1 do gear.Add(true);
  scuff := [];
  for var i := 0 to N_GROUPS - 1 do scuff.Add(0);
  fold := [NO_FOLD, NO_FOLD];
  crumple := [0.0, 0.0, 0.0, 0.0];
  crumpleDir := [0.0, 0.0, 0.0, 0.0];
  vibe := 0;
  fatigue := 0;
  flutter := 0;
  flapStress := 0;
end;

function TDamage.clone: TDamage;
begin
  result := TDamage.Create(spec, 0);
  result.wing := wing.Copy(0, wing.Length);
  result.wingTear := wingTear.Copy(0, wingTear.Length);
  result.tail := tail;
  result.hull := hull;
  result.aileron := aileron.Copy(0, aileron.Length);
  result.flap := flap.Copy(0, flap.Length);
  result.elevator := elevator.Copy(0, elevator.Length);
  result.stab := stab.Copy(0, stab.Length);
  result.rudder := rudder;
  result.fin := fin;
  result.prop := prop;
  result.engine := engine;
  result.screen := screen;
  result.gear := gear.Copy(0, gear.Length);
  result.scuff := scuff.Copy(0, scuff.Length);
  result.fold := [];
  for var f in fold do
    if Truthy(f.on) then result.fold.Add(ObjAssign(NewObj, f)) else result.fold.Add(f);
  result.crumple := crumple.Copy(0, crumple.Length);
  result.crumpleDir := crumpleDir.Copy(0, crumpleDir.Length);
  result.vibe := vibe;
  result.fatigue := fatigue;
  result.flutter := flutter;
  result.flapStress := flapStress;
end;

function TDamage.hidden(p: TPiece): Boolean;
begin
  if tail.some and (p.group = G_TAIL) and (p.role.id <> 'TailCone') then exit(true);
  var id := p.role.id;
  if id = 'Aileron' then result := aileron[roleArg(p)] <= 0
  else if id = 'Flap' then result := flap[roleArg(p)] <= 0
  else if id = 'Rudder' then result := rudder <= 0
  else if id = 'Prop' then result := prop <= 0
  else if id = 'Gear' then result := not gear[roleArg(p)]
  // internal structure only shows once the skin over it is torn
  else if id = 'WingStructure' then result := wing[roleArg(p)] >= JNum(spec.span)
  else if id = 'TailStructure' then result := (stab[0] > 0.5) and (stab[1] > 0.5) and (fin >= 1)
  else result := false;
end;

function TDamage.tearsFor(p: TPiece): TTearArray;
begin
  var t: TTearArray := [NONE, NONE];
  var tl := spec.tail;
  // spars poke out a little past the torn skin
  var stick: Float := 0;
  if isStructure(p) then stick := (0.12 * JNum(spec.span)) / 5.5;
  var id := p.role.id;
  if (p.group = G_LWING) or (p.group = G_RWING) then
  begin
    var side := 0;
    if p.group = G_RWING then side := 1;
    t[0] := stump(side).grow(stick);
    if (id = 'Rudder') and (rudder < 1) then t[1] := TTear.Create([0.0, 1.0, 0.0], JNum(tl.rudderY0) + JNum(tl.rudderH) * rudder, 1);
  end else if (p.group = G_TAIL) and tail.some then
  begin
    if id = 'TailCone' then t[0] := tail;
  end else if p.group = G_TAIL then
  begin
    if id = 'Elevator' then
      t[0] := halves(elevator, JNum(tl.elevRoot))
    else if (id = 'Stab') or (id = 'TailStructure') then
    begin
      t[0] := halves(stab, JNum(tl.stabRoot) + stick);
      if fin < 1 then t[1] := TTear.Create([0.0, 1.0, 0.0], JNum(tl.finY0) + JNum(tl.finH) * fin + stick, 1);
    end else if id = 'Rudder' then
    begin
      if rudder < 1 then t[0] := TTear.Create([0.0, 1.0, 0.0], JNum(tl.rudderY0) + JNum(tl.rudderH) * rudder, 1);
    end;
  end else if (id = 'Prop') and (not IsUndef(spec.engine.bladeBreakY)) and (prop > 0) and (prop < 1) then
    t[0] := TTear.Create([0.0, 1.0, 0.0], JNum(spec.engine.bladeBreakY), 1);
  result := t;
end;

function TDamage.stump(s: Integer): TTear;
begin
  if wingTear[s].some then exit(wingTear[s]);
  if wing[s] < JNum(spec.span) then exit(TTear.Create([sgn(s), 0.0, 0.0], wing[s], 1));
  result := NONE;
end;

function TDamage.jagFor(p: TPiece): Float;
begin
  if (p.group = G_LWING) or (p.group = G_RWING) then
  begin
    var side := 0;
    if p.group = G_RWING then side := 1;
    result := stump(side).jag;
    if result = 0 then result := JAG;
    exit;
  end;
  if (p.group = G_TAIL) and tail.some then exit(tail.jag);
  result := JAG;
end;

function TDamage.torn: Boolean;
begin
  result := broken or ((prop > 0) and (prop < 1));
end;

function TDamage.wingLost(b: Float): Float;
begin
  var span := JNum(spec.span);
  b := Min(Max(b, 0), span);
  var n := 16;
  var sum: Float := 0;
  for var k := 0 to n - 1 do sum := sum + JNum(spec.wingSect(b + ((span - b) * (k + 0.5)) / n).c);
  result := (sum * (span - b)) / n;
end;

function TDamage.aileronFrac(b: Float): Float;
begin
  var a0 := JNum(spec.aileron[0]); var a1 := JNum(spec.aileron[1]);
  result := Min(Max((b - a0) / (a1 - a0), 0), 1);
end;

function anyBelow1(const a: TFloatArray): Boolean;
begin
  for var x in a do if x < 1 then exit(true);
  result := false;
end;

function TDamage.broken: Boolean;
begin
  var span := JNum(spec.span);
  result := (wing[0] < span) or (wing[1] < span) or tail.some or anyBelow1(aileron) or anyBelow1(flap)
    or anyBelow1(elevator) or anyBelow1(stab) or (rudder < 1) or (fin < 1);
  if result then exit;
  for var f in fold do if Truthy(f.on) then exit(true);
end;

function TDamage.report: TStrArray;
begin
  var r: TStrArray := [];
  var sp := spec;
  var span := JNum(sp.span);
  for var s := 0 to 1 do
  begin
    var lr := 'R';
    if s = 0 then lr := 'L';
    if Truthy(fold[s].on) then r.Add(lr + ' FLÄCHE GEKNICKT, HÄNGT')
    else if wing[s] < span then r.Add(lr + ' FLÄCHE −' + Fixed(span - wing[s], 1) + ' m');
    if wing[s] < JNum(sp.tank[1]) then r.Add(lr + ' TANK AUFGERISSEN');
    if aileron[s] <= 0 then r.Add(lr + ' QUERRUDER WEG')
    else if aileron[s] < 1 then r.Add(lr + ' QUERRUDER HÄNGT');
    if flap[s] <= 0 then r.Add(lr + ' KLAPPE WEG');
    if stab[s] < 0.5 then r.Add(lr + ' HÖHENFLOSSE WEG')
    else if elevator[s] < 0.5 then r.Add(lr + ' HÖHENRUDER WEG');
  end;
  if tail.some then r.Add('HECK ABGEBROCHEN')
  else
  begin
    if fin < 1 then r.Add('SEITENFLOSSE ' + JStr(MathRound(fin * 100)) + ' %');
    if rudder <= 0 then r.Add('SEITENRUDER WEG')
    else if rudder < 1 then r.Add('SEITENRUDER ' + JStr(MathRound(rudder * 100)) + ' %');
  end;
  if screen >= 1 then r.Add('SCHEIBE DURCHSCHLAGEN')
  else if screen > 0 then r.Add('SCHEIBE GESPRUNGEN');
  if hull > 0.5 then r.Add('RUMPF ZERKNAUTSCHT')
  else if hull > 0.15 then r.Add('RUMPF VERBEULT');
  result := r;
end;

// ---------------------------------------------------------------- folds and breaks

function foldAt(spec: TSpec; s: Integer; root: Float; tear, outer: TTear; tip: Float; up: Boolean; hold: Float): Variant;
begin
  var skin: Float := -1;
  if up then skin := 1;
  var q := wingPt(spec, s, root, 0.4, skin);
  var n := tear.n;
  var x := (tear.d - n[1] * q[1] - n[2] * q[2]) / n[0];
  result := NewObj;
  result.on := true;
  result.pivot := [x, q[1], q[2]];
  result.axis := nrm3(cross3(n, [0.0, 1.0, 0.0]));
  result.ang := 0;
  if up then result.rate := 0.6 else result.rate := -0.6;
  result.tear := tear;
  result.outer := outer;
  result.root := root;
  result.tip := tip;
  result.stress := 0;
  result.hold := hold;
end;

function foldMat(f: Variant): TFloatArray;
begin
  var ax := TVec(f.axis);
  var x := ax[0]; var y := ax[1]; var z := ax[2];
  var ang := JNum(f.ang);
  var c := Cos(ang); var s := Sin(ang); var t := 1 - c;
  var R: TFloatArray := [t * x * x + c, t * x * y + s * z, t * x * z - s * y, t * x * y - s * z, t * y * y + c, t * y * z + s * x, t * x * z + s * y, t * y * z - s * x, t * z * z + c];
  var p := TVec(f.pivot);
  var rp: TVec := [R[0] * p[0] + R[3] * p[1] + R[6] * p[2], R[1] * p[0] + R[4] * p[1] + R[7] * p[2], R[2] * p[0] + R[5] * p[1] + R[8] * p[2]];
  result := [R[0], R[1], R[2], 0, R[3], R[4], R[5], 0, R[6], R[7], R[8], 0, p[0] - rp[0], p[1] - rp[1], p[2] - rp[2], 1];
end;

function wingBreak(spec: TSpec; s: Integer; station, tz, ty, jag: Float; prev: TTear): TTear;
begin
  var sg := sgn(s);
  var span := JNum(spec.span);
  var k := spec.wingSect(Min(Max(station, 0), span));
  var mid := wingPt(spec, 1, station, 0.45, 0);
  var sc := span / 5.5;
  var make := function (tz: Float): TTear
    begin
      var n := nrm3([sg, ty, tz]);
      var p: TVec := [sg * station, mid[1], mid[2]];
      result := TTear.Create(n, n[0] * p[0] + n[1] * p[1] + n[2] * p[2], 1, jag);
    end;
  var le2 := JNum(k.le[2]); var kc := JNum(k.c);
  for var i := 0 to 4 do
  begin
    var t := make(tz);
    // where it crosses the leading and trailing edges must still be on the wing
    var zs: TFloatArray := [le2 - 0.05 * sc, le2 + kc + 0.05 * sc];
    var fits := true;
    for var z in zs do
    begin
      var x := (t.d - t.n[1] * mid[1] - t.n[2] * z) / t.n[0];
      if not prev.keeps([x + sg * 0.2 * sc, mid[1], z]) then begin fits := false; break; end;
    end;
    if fits then exit(t);
    tz := tz * 0.5;
  end;
  result := make(0);
end;

function tailBreak(spec: TSpec; z, tx, ty, jag: Float): TTear;
begin
  var n := nrm3([tx, ty, 1]);
  var p: TVec := [0, JNum(spec.fuse(z)[1]), z];
  result := TTear.Create(n, n[0] * p[0] + n[1] * p[1] + n[2] * p[2], 1, jag);
end;

function hardGroup(hi: Integer): Integer;
begin
  if (hi = 0) or (hi = 6) then exit(G_ENGINE);
  if hi = 1 then exit(G_LWING);
  if hi = 2 then exit(G_RWING);
  if (hi = 3) or (hi = 4) then exit(G_TAIL);
  result := G_FUSE;
end;

function shedReq(sel: Variant; tear: TTear; const kick: TVec; spin: Float): Variant;
begin
  result := shedReq(sel, tear, kick, spin, NewObj);
end;

function shedReq(sel: Variant; tear: TTear; const kick: TVec; spin: Float; extra: Variant): Variant;
begin
  result := NewObj;
  result.sel := sel;
  result.tear := tear;
  result.tear2 := NONE;
  result.own2 := false;
  result.kick := kick;
  result.spin := spin;
  result.rigid := false;
  ObjAssign(result, extra);
end;

// ---------------------------------------------------------------- the parts on their way down

constructor TRng.Create(seed: Integer);
begin
  s := ToU32(seed);
  if s = 0 then s := 1;
end;

function TRng.f: Float;
begin
  var x := s;
  x := x xor (x shl 13);
  x := ToU32(x);
  x := x xor Shr32(x, 17);
  x := x xor (x shl 5);
  s := ToU32(x);
  result := Shr32(s, 8) / 16777216;
end;

function TRng.range(a, b: Float): Float;
begin
  result := a + (b - a) * f;
end;

function TRng.dir: TVec;
begin
  while true do
  begin
    var v: TVec := [range(-1, 1), range(-1, 1), range(-1, 1)];
    var l := v[0] * v[0] + v[1] * v[1] + v[2] * v[2];
    if (l > 0.01) and (l <= 1) then exit(scale(v, 1 / Sqrt(l)));
  end;
end;

function selects(sel: Variant; p: TPiece): Boolean;
begin
  if not IsUndef(sel.group) then exit((p.group = JNum(sel.group)) and not isStructure(p));
  if not IsUndef(sel.groupAll) then exit(p.group = JNum(sel.groupAll));
  if not IsUndef(sel.role) then exit((p.role.id = JStr(sel.role)) and (IsUndef(sel.arg) or SameValue(p.role.arg, sel.arg)));
  if Truthy(sel.roles) then exit(Truthy(sel.roles.includes(p.role.id)));
  result := false;
end;

// Air density (kg/m³) at a height, roughly (enough for tumbling debris).
function density(h: Float): Float;
begin
  result := 1.225 * Exp(-Max(h, 0) / 8500);
end;

// rotation of a quaternion [x, y, z, w] as a column-major 3x3
function qMat(const q: TQuat): TFloatArray;
begin
  var x := q[0]; var y := q[1]; var z := q[2]; var w := q[3];
  result := [
    1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w),
    2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w),
    2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y)];
end;

function mat4Mul(const a, b: TFloatArray): TFloatArray;
begin
  result := [];
  for var c := 0 to 3 do
    for var r := 0 to 3 do
      result.Add(a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3]);
end;

function xform(const m: TFloatArray; const p: TVec): TVec;
begin
  result := [m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12], m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13], m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14]];
end;

constructor TSheds.Create(seed: Integer = 1);
begin
  items := NewArr;
  rng := TRng.Create(seed);
end;

procedure TSheds.clear;
begin
  items.length := 0;
end;

type
  TPicked = class
  public
    i: Integer;
    local: TFloatArray;
    tears: TTearArray;
    c, lo, hi: TVec;
    n: Integer;
  end;
  TPickedArray = array of TPicked;

  TBody = class
  public
    c, lo, hi, ext, jitter, omega: TVec;
    seed: Float;
  end;

function TSheds.spawn(req: Variant; dmg: TDamage; const pieces: TPieceArray; pose: Variant; const pos: TVec; const rot: TQuat; const vel: TVec): Integer;
begin
  var picked: TPickedArray := [];
  var rtear := asTear(req.tear);
  for var i := 0 to pieces.Length - 1 do
  begin
    var p := pieces[i];
    // (glass, and the spinning propeller's blurred disc, never fall)
    if p.glass or (p.vis = 'FastProp') or (p.vis = 'Chute') then continue;
    var structure := isStructure(p);
    if not selects(req.sel, p) then continue;
    // structure counts as there whenever its skin is being torn
    if dmg.hidden(p) and not (structure and not IsUndef(req.sel.groupAll)) then continue;
    var stick: Float := 0;
    if structure then stick := (0.12 * JNum(dmg.spec.span)) / 5.5;
    var second: TTear;
    if Truthy(req.own2) then second := asTear(req.tear2).grow(stick) else second := dmg.tearsFor(p)[0];
    var tears: TTearArray := [rtear.grow(stick), second];
    // (a wing let go after hanging: from where it hung, not its usual pose)
    var local: TFloatArray;
    if Truthy(req.pre) then local := mat4Mul(FA(req.pre), FA(pose[i])) else local := FA(pose[i]);
    var c: TVec := [0.0, 0.0, 0.0];
    var n := 0;
    var lo: TVec := [1e9, 1e9, 1e9]; var hi: TVec := [-1e9, -1e9, -1e9];
    var PP := p.mesh.pos;
    var k := 0;
    while k + 2 < PP.Length do
    begin
      var q: TVec := [PP[k], PP[k + 1], PP[k + 2]];
      k := k + 3;
      if (not tears[0].keeps(q)) or (not tears[1].keeps(q)) then continue;
      var w := xform(local, q);
      c := add(c, w);
      n := n + 1;
      for var a := 0 to 2 do
      begin
        lo[a] := Min(lo[a], w[a]);
        hi[a] := Max(hi[a], w[a]);
      end;
    end;
    if n < 3 then continue;
    var pk := TPicked.Create;
    pk.i := i; pk.local := local; pk.tears := tears; pk.c := scale(c, 1 / n); pk.lo := lo; pk.hi := hi; pk.n := n;
    picked.Add(pk);
  end;
  if picked.Length = 0 then exit(0);
  var spin := JNum(req.spin);
  var body := function (const c, lo, hi: TVec): TBody
    begin
      result := TBody.Create;
      result.c := c; result.lo := lo; result.hi := hi;
      result.ext := sw.math.sub(hi, lo);
      result.jitter := scale(rng.dir, 1.5);
      result.omega := scale(rng.dir, spin * rng.range(0.6, 1.3));
      result.seed := rng.f;
    end;
  var groupsB: array of TBody := [];
  var groupsP: array of TPickedArray := [];
  if Truthy(req.rigid) then
  begin
    var n := 0;
    for var pk in picked do n := n + pk.n;
    var acc: TVec := [0.0, 0.0, 0.0];
    for var pk in picked do acc := add(acc, scale(pk.c, pk.n));
    var c := scale(acc, 1 / n);
    var lo: TVec := [1e9, 1e9, 1e9]; var hi: TVec := [-1e9, -1e9, -1e9];
    for var pk in picked do
      for var j := 0 to 2 do
      begin
        lo[j] := Min(lo[j], pk.lo[j]);
        hi[j] := Max(hi[j], pk.hi[j]);
      end;
    groupsB.Add(body(c, lo, hi));
    groupsP.Add(picked);
  end else
    for var pk in picked do
    begin
      groupsB.Add(body(pk.c, pk.lo, pk.hi));
      var one: TPickedArray := [pk];
      groupsP.Add(one);
    end;
  var cr := req.crash;
  for var gi := 0 to groupsB.Length - 1 do
  begin
    var b := groupsB[gi]; var parts := groupsP[gi];
    var span := Max(b.ext[0], Max(b.ext[1], b.ext[2]));
    var wpos := add(pos, qRotate(rot, b.c));
    var vk: Float := 0.97;
    if Truthy(req.clean) then vk := 1;
    var v := add(scale(vel, vk), qRotate(rot, add(TVec(req.kick), b.jitter)));
    var omega := qRotate(rot, b.omega);
    if Truthy(cr) then
    begin
      // broken up on impact (crash.rs Crash::new): what is left of the
      // aircraft's speed carries the pieces on, thrown out from the impact
      var up := normalize(wpos);
      var outv := normalize(sw.math.sub(wpos, TVec(cr.site)));
      var carry := TVec(cr.carry);
      var power := JNum(cr.power); var speed := JNum(cr.speed);
      if Truthy(cr.heavy) then
      begin
        // (a heavy section goes on the way the aircraft was going and turns as it was turning)
        outv := sw.math.sub(outv, scale(up, dot(outv, up) * 0.7));
        var rr := sw.math.sub(wpos, pos);
        var cro := TVec(cr.omega);
        var t1 := scale(carry, rng.range(0.88, 1));
        var t2 := scale(cross3(cro, rr), 0.5);
        var t3 := scale(outv, rng.range(0.5, 3) * power);
        var t4 := scale(rng.dir, speed * 0.02);
        v := add(add(add(t1, t2), t3), t4);
        var o1 := scale(cro, 0.7);
        var o2 := scale(rng.dir, rng.range(0.05, 0.4));
        omega := add(o1, o2);
      end else
      begin
        outv := add(outv, scale(up, 0.6));
        wpos := add(wpos, scale(up, 0.5));
        var t1 := scale(carry, rng.range(0.5, 1.1));
        var t2 := scale(outv, rng.range(6, 22) * power);
        var t3 := scale(rng.dir, speed * 0.12);
        v := add(add(t1, t2), t3);
        omega := scale(rng.dir, rng.range(2, 11));
      end;
      if Truthy(cr.water) then
      begin
        var t1 := scale(carry, rng.range(0.6, 1));
        v := add(t1, scale(rng.dir, 2));
      end;
    end;
    var item := NewObj;
    var plist := NewArr;
    for var k in parts do
    begin
      var po := NewObj;
      po.piece := k.i;
      po.local := k.local;
      po.tears := k.tears;
      var jg := Max(k.tears[0].jag, k.tears[1].jag);
      if jg = 0 then jg := JAG;
      po.jag := jg;
      plist.push(po);
    end;
    item.parts := plist;
    item.origin := b.c;
    // the box it fills about `origin`, for its contact with the ground
    item.lo := sw.math.sub(b.lo, b.c);
    item.hi := sw.math.sub(b.hi, b.c);
    item.pos := wpos;
    item.vel := v;
    item.rot := rot.Copy(0, rot.Length);
    item.omega := omega;
    // how long it burns on (s) and how charred it is (crash)
    var g0 := pieces[parts[0].i].group;
    if Truthy(cr) and Truthy(cr.burn) then
    begin
      if Truthy(cr.heavy) or (g0 = G_FUSE) then item.burn := rng.range(45, 85) else item.burn := rng.range(12, 45);
      item.char := 0.15;
    end else
    begin
      item.burn := 0;
      item.char := 0;
    end;
    item.group := g0;
    item.radius := Min(Max(span * 0.5, 0.1), (3 * JNum(dmg.spec.span)) / 5.5);
    item.span := span;
    item.scuff := Max(dmg.scuff[g0], 0.4);
    item.seed := b.seed;
    item.age := 0;
    item.bounces := 0;
    item.resting := false;
    item.sunk := false;
    items.push(item);
  end;
  while ArrLen(items) > 200 do items.shift();
  result := groupsB.Length;
end;

procedure TSheds.update(dt: Float; ground: Variant);
begin
  for var si := 0 to ArrLen(items) - 1 do
  begin
    var s := items[si];
    s.age := JNum(s.age) + dt;
    if Truthy(s.resting) or Truthy(s.sunk) then continue;
    var spos := TVec(s.pos);
    var upw := normalize(spos);
    // torn panels tumble: a lot of drag, more when they turn flat to the
    // airflow, and a sideways skitter as they do
    var omg := TVec(s.omega);
    var age := JNum(s.age); var seed := JNum(s.seed);
    var wl := vlength(omg);
    var flat := 0.5 + 0.5 * Sin(age * wl * 0.7 + seed * 6);
    var alt := vlength(spos) - 6371008.8;
    var drag := (0.12 + 0.9 * flat) * Sqrt(JNum(s.span)) * 0.7 * Min(density(alt) / density(20000), 1);
    var vel := add(TVec(s.vel), scale(upw, -9.81 * dt));
    vel := scale(vel, Exp(-dt * drag));
    var sk := qRotate(TVec(s.rot), [Sin(age * 3.1 + seed * 9), 0, Cos(age * 2.3)]);
    vel := add(vel, scale(sk, flat * 2.5 * dt));
    s.vel := vel;
    spos := add(spos, scale(vel, dt));
    s.pos := spos;
    var w := scale(omg, dt);
    if dot(w, w) > 1e-12 then s.rot := qNormalize(qMul(qScaledAxis(w), TVec(s.rot)));
    s.omega := scale(omg, Exp(-dt * 0.12));
    var lla := posToLla(spos);
    var h := lla[2];
    var g := CallFn(ground, lla[0], lla[1]);
    if not Truthy(g) then continue;
    // the lowest corner of its box (or a ball, for a part without one)
    var lowY := -JNum(s.radius) * 0.3;
    if Truthy(s.lo) then
    begin
      lowY := Inf;
      var slo := TVec(s.lo); var shi := TVec(s.hi);
      for var c := 0 to 7 do
      begin
        var q: TVec := [0.0, 0.0, 0.0];
        if (c and 1) <> 0 then q[0] := shi[0] else q[0] := slo[0];
        if (c and 2) <> 0 then q[1] := shi[1] else q[1] := slo[1];
        if (c and 4) <> 0 then q[2] := shi[2] else q[2] := slo[2];
        lowY := Min(lowY, dot(qRotate(TVec(s.rot), q), upw));
      end;
      // (thin skin: the box's corner is a little proud of the metal)
      lowY := lowY * 0.85;
    end;
    var gh := JNum(g.h);
    if h + lowY < gh then
    begin
      if Truthy(g.water) then
      begin
        s.sunk := true;
        continue;
      end;
      s.pos := add(TVec(s.pos), scale(upw, gh - lowY - h));
      var sv := TVec(s.vel);
      var vn := dot(sv, upw);
      var tang := sw.math.sub(sv, scale(upw, vn));
      if (vn < -3) and (JNum(s.bounces) < 3) then
      begin
        // a hard landing on the ground: it bounces a little, tumbles less
        s.bounces := JNum(s.bounces) + 1;
        s.vel := sw.math.sub(scale(tang, 0.6), scale(upw, vn * 0.25));
        s.omega := scale(TVec(s.omega), 0.55);
        s.hit := Max(JNum(OrElse(s.hit, 0)), -vn);
      end else
      begin
        // sliding: friction along the ground, and the tumbling dies away
        var tl := vlength(tang);
        var fk: Float := 1.5;
        if Truthy(s.lo) then fk := 1;
        var slow := Max(tl - RT(0.6) * 9.81 * dt * fk, 0);
        if tl > 1e-6 then tang := scale(tang, slow / tl) else tang := [0.0, 0.0, 0.0];
        s.vel := tang;
        s.slide := slow;
        s.omega := scale(TVec(s.omega), Exp(-dt * 4));
        if (slow < 0.4) and (vlength(TVec(s.omega)) < 0.4) then
        begin
          s.resting := true;
          s.vel := [0.0, 0.0, 0.0];
          s.omega := [0.0, 0.0, 0.0];
          s.slide := 0;
        end;
      end;
    end else s.slide := 0;
  end;
  // (a crash's wreckage stays; a part shed in flight is gone after five minutes)
  items := items.filter(lambda (s: Variant): Boolean => (not Truthy(s.sunk)) and ((JNum(s.age) < 300) or Truthy(s.wreck)));
end;

function TSheds.drawList(const cam: TVec; maxDist: Float = 3000): Variant;
begin
  var out := NewArr;
  for var si := 0 to ArrLen(items) - 1 do
  begin
    var s := items[si];
    var o := sw.math.sub(TVec(s.pos), cam);
    if dot(o, o) > maxDist * maxDist then continue;
    // T(o) R(rot) T(-origin)
    var R := qMat(TVec(s.rot));
    var t := sw.math.sub(o, qRotate(TVec(s.rot), TVec(s.origin)));
    var frame: TFloatArray := [R[0], R[1], R[2], 0, R[3], R[4], R[5], 0, R[6], R[7], R[8], 0, t[0], t[1], t[2], 1];
    for var pj := 0 to ArrLen(s.parts) - 1 do
    begin
      var p := s.parts[pj];
      var e := NewObj;
      e.piece := p.piece;
      e.model := mat4Mul(frame, FA(p.local));
      e.tears := p.tears;
      e.jag := p.jag;
      e.scuff := s.scuff;
      e.seed := s.seed;
      e.char := OrElse(s.char, 0);
      out.push(e);
    end;
  end;
  result := out;
end;

function foldDrawList(dmg: TDamage; const pieces: TPieceArray; poses: Variant; const model: TFloatArray): Variant;
begin
  var out := NewArr;
  for var side := 0 to 1 do
  begin
    var f := dmg.fold[side];
    if not Truthy(f.on) then continue;
    var g := G_RWING;
    if side = 0 then g := G_LWING;
    var swing := mat4Mul(model, foldMat(f));
    var ftear := asTear(f.tear); var fouter := asTear(f.outer);
    for var i := 0 to pieces.Length - 1 do
    begin
      var p := pieces[i];
      var structure := isStructure(p);
      if (p.group <> g) or p.glass or (dmg.hidden(p) and not structure) then continue;
      var stick: Float := 0;
      if structure then stick := (0.12 * JNum(dmg.spec.span)) / 5.5;
      var e := NewObj;
      e.piece := i;
      e.model := mat4Mul(swing, FA(poses[i]));
      var tears: TTearArray := [ftear.flip.grow(stick), fouter.grow(stick)];
      e.tears := tears;
      e.jag := Max(ftear.jag, 0.03);
      e.scuff := Max(dmg.scuff[g], 0.5);
      e.seed := 0.37 + side * 0.2;
      e.char := 0;
      out.push(e);
    end;
  end;
  result := out;
end;

end.
