unit sw.aircraft.spec;

// 1:1 port of NativeJS/src/aircraft/spec.js
// The shared aircraft description the flight model reads (port of the
// physics-relevant parts of src/aircraft/mod.rs). Specs are plain JS objects
// (TSpec = Variant); vectors inside them are [x, y, z] arrays. Body frame:
// +X right, +Y up, -Z forward, origin at the reference centre of gravity.

interface

uses
  qtx.sysutils, sw.js, sw.math;

type
  TSpec = Variant;

const
  // The most landing gear legs any type has.
  MAX_GEAR = 6;
  // Knots per m/s.
  KT = 1.94384;

  // What a contact point on the airframe belongs to (Rust `Part`).
  Part_Nose  = 'Nose';
  Part_Prop  = 'Prop';
  Part_Pod   = 'Pod';
  Part_Fold  = 'Fold';   // a buckled wing hanging on by its skin (damage foldAt)
  Part_Belly = 'Belly';
  Part_Side  = 'Side';
  Part_Roof  = 'Roof';
  Part_Tail  = 'Tail';
  Part_Fin   = 'Fin';
  Part_Stab  = 'Stab';
  Part_Wing  = 'Wing';

  // Engine kinds.
  EngineKind_Piston = 'piston';
  EngineKind_Fan    = 'fan';
  EngineKind_Rocket = 'rocket';

// JS `Part` / `EngineKind` objects (for code that iterates or passes them).
function Part: Variant;
function EngineKind: Variant;

// One landing gear leg (Rust `Leg`), copied (JS froze it).
function leg(o: Variant): Variant;

function fixedGear(s: TSpec): Boolean;
function isJet(s: TSpec): Boolean;
function isRocket(s: TSpec): Boolean;
function flapFrac(s: TSpec; notch: Integer): Float;
function maxNotch(s: TSpec): Integer;
function wingPt(spec: TSpec; side: Integer; station, xc, skin: Float): TVec;
// Every point of the intact airframe that can meet the ground:
// [{ r:[x,y,z], part, side, st }].
function airframeContacts(s: TSpec): Variant;

implementation

var
  FPart: Variant;
  FEngineKind: Variant;
  contactCache: Variant;

function Part: Variant;
begin
  if IsUndef(FPart) then
  begin
    FPart := NewObj;
    for var n in ['Nose', 'Prop', 'Pod', 'Fold', 'Belly', 'Side', 'Roof', 'Tail', 'Fin', 'Stab', 'Wing'] do
      FPart[n] := n;
  end;
  result := FPart;
end;

function EngineKind: Variant;
begin
  if IsUndef(FEngineKind) then
  begin
    FEngineKind := NewObj;
    FEngineKind.Piston := EngineKind_Piston;
    FEngineKind.Fan := EngineKind_Fan;
    FEngineKind.Rocket := EngineKind_Rocket;
  end;
  result := FEngineKind;
end;

function leg(o: Variant): Variant;
begin
  asm @result = Object.freeze({ ...(@o), at: Object.freeze([...(@o).at]), foldKick: Object.freeze([...(@o).foldKick]) }); end;
end;

function fixedGear(s: TSpec): Boolean;
begin
  result := (s.gearRate = 0) and (JStr(s.engine.kind) <> EngineKind_Rocket);
end;

function isJet(s: TSpec): Boolean;
begin
  result := JStr(s.engine.kind) = EngineKind_Fan;
end;

function isRocket(s: TSpec): Boolean;
begin
  result := JStr(s.engine.kind) = EngineKind_Rocket;
end;

function flapFrac(s: TSpec; notch: Integer): Float;
begin
  var n := ArrLen(s.flaps);
  var full: Float := 1;
  if n > 0 then full := s.flaps[n - 1];
  var d := s.flaps[notch];
  if IsUndef(d) then result := 1
  else result := Float(d) / Max(full, 1e-6);
end;

function maxNotch(s: TSpec): Integer;
begin
  result := Max(ArrLen(s.flaps), 1) - 1;
end;

function wingPt(spec: TSpec; side: Integer; station, xc, skin: Float): TVec;
begin
  var k := spec.wingSect(Min(Max(station, 0), Float(spec.span)));
  var c: Float := k.c;
  var tf: Float := k.tf;
  var half := 0.06 * c * tf * Max(1 - Sqr(2 * xc - 0.6), 0.15);
  var p: TVec;
  p.SetLength(3);
  for var i := 0 to 2 do
    p[i] := Float(k.le[i]) + Float(k.cdir[i]) * RT(c * xc) + Float(k.up[i]) * (half * skin + 0.02 * c);
  var sx: Float := 1;
  if side = 0 then sx := -1;
  result := [p[0] * sx, p[1], p[2]];
end;

function airframeContacts(s: TSpec): Variant;
var
  list: array of Variant;
  span, k: Float;
  side: Integer;

  // aside < 0: no side (JS leaves it undefined)
  procedure push(r: Variant; part: String; aside: Integer; st: Variant);
  begin
    var o := NewObj;
    o.r := r;
    o.part := part;
    if aside >= 0 then o.side := aside;
    if not IsUndef(st) then o.st := st;
    list.Add(o);
  end;

  procedure at(st: Float; tip: Boolean);
  begin
    push(wingPt(s, side, st, 0.35, 1), Part_Wing, side, st);
    push(wingPt(s, side, st, 0.35, -1), Part_Wing, side, st);
    push(wingPt(s, side, st, 0, 0), Part_Wing, side, st);
    if tip then push(wingPt(s, side, st, 0.92, 0), Part_Wing, side, st);
  end;

begin
  if IsUndef(contactCache) then contactCache := NewWeakMap;
  var cached := contactCache.get(s);
  if Truthy(cached) then exit(cached);

  span := s.span;
  k := span / 5.5;
  if not isJet(s) then
  begin
    push(s.hard[0], Part_Prop, -1, Undefined);
    push(s.hard[6], Part_Prop, -1, Undefined);
  end;
  for var i := 0 to ArrLen(s.contacts) - 1 do
  begin
    var c := s.contacts[i];
    push(c[0], JStr(c[1]), Integer(Coalesce(c[2], 0)), Undefined);
  end;
  for var i := 0 to ArrLen(s.tailPts) - 1 do
    push(s.tailPts[i], Part_Tail, -1, Undefined);
  var tl := s.tail;
  push(tl.finTip, Part_Fin, -1, Undefined);
  push(vlerp(TVec(tl.finBase), TVec(tl.finTip), 0.52), Part_Fin, -1, Undefined);
  for side := 0 to 1 do
  begin
    var sx: Float := 1;
    if side = 0 then sx := -1;
    var st := TVec(tl.stabTip);
    var tip: TVec := [st[0] * sx, st[1], st[2]];
    push(tip, Part_Stab, side, Undefined);
  end;
  for side := 0 to 1 do
  begin
    var b := span;
    for var i := 0 to ArrLen(s.wingSt) - 1 do
    begin
      var st := Float(s.wingSt[i]) * span;
      if st < b - 0.3 * k then at(st, false);
    end;
    if b > 0.4 * k then at(b - 0.08 * k, true);
  end;
  result := list;
  contactCache.set(s, result);
end;

end.
