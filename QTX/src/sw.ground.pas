unit sw.ground;

// 1:1 port of NativeJS/src/ground.js
// Ground services for the aircraft being flown (port of src/ground.rs): a
// pushback tug at the nose wheel (it pushes, the pilot picks which way the
// tail goes), a jet bridge that drives up to the front door at a terminal
// stand (stairs elsewhere), and fuel, baggage and boarding round it while it
// stands. The vehicles are the airport traffic's own models (airfield/
// models.js), drawn by the airfield layer (setGround). G opens the panel.
//
// `push` stays a JS object ({steer, gone, stopped, from, air}), like the JS.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.aircraft.spec, sw.plane, sw.airfield.models;

type
  // findGate(door planet-frame, left unit) -> a gate (planet frame) or null
  TFindGate = function(const door, left: TVec): Variant;
  // the ground's height (m) under lat, lon (radians), or NaN/undefined
  TGroundH = function(lat, lon: Float): Variant;

  TGroundServices = class
  public
    push: Variant;
    bridgeOn: Boolean;
    // 0 parked .. 1 at the door
    bridge: Float;
    // the gate the bridge swings from (planet frame)
    gate: Variant;
    fuelTo, boardTo: Variant;
    stairs, baggage: Boolean;
    constructor Create;
    procedure reset;
    function busy: Boolean;
    class function big(spec: TSpec): Boolean;
    // the front left door, body frame: behind the flight deck, at the sill
    class function door(spec: TSpec): TVec;
    // Once a frame (ground_step): the tug, the bridge, the fuel and the boarding move on.
    // Returns a message to show, or null. Sets plane.tow (the tug's speed).
    function step(dt: Float; p: TPlane): Variant;
    // the nose wheel steering while the tug pushes, or null
    function steer: Variant;
    // What the panel asks for (ground.rs ground_page): push, left, right,
    // straight, stop, bridge, stairs, f50, f75, f100, board, deboard, bags.
    function act(const a: String; p: TPlane; findGate: TFindGate): Variant;
    // The tug, the bridge and the vehicles (ground_instances), camera-relative,
    // in the airfield props' layout: out.byMesh mesh -> floats.
    function draw(p: TPlane; const cam: TVec; groundH: TGroundH; outp: Variant): Variant;
  end;

implementation

const
  // how fast a tug pushes (m/s), and how far before it stops by itself (m)
  PUSH_MAX = 90;

function PUSH_V: Float; begin result := 1.4; end;

function vadd(const a, b: TVec): TVec; begin result := [a[0] + b[0], a[1] + b[1], a[2] + b[2]]; end;
function vsub(const a, b: TVec): TVec; begin result := [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; end;
function sc(const a: TVec; k: Float): TVec; begin result := [a[0] * k, a[1] * k, a[2] * k]; end;
function vdot(const a, b: TVec): Float; begin result := a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; end;
function vcross(const a, b: TVec): TVec; begin result := [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; end;
function vlen(const a: TVec): Float; begin result := Hypot3(a[0], a[1], a[2]); end;
function vnorm(const a: TVec): TVec;
begin
  var l := vlen(a);
  if l > 1e-12 then result := sc(a, 1 / l) else result := [0.0, 0.0, 0.0];
end;
function qrot(const q, v: TVec): TVec;
begin
  var x := q[0]; var y := q[1]; var z := q[2]; var w := q[3];
  var tx := 2 * (y * v[2] - z * v[1]);
  var ty := 2 * (z * v[0] - x * v[2]);
  var tz := 2 * (x * v[1] - y * v[0]);
  result := [v[0] + w * tx + RT(y * tz - z * ty), v[1] + w * ty + RT(z * tx - x * tz), v[2] + w * tz + RT(x * ty - y * tx)];
end;

// spec.hard?.[i]?.[2] ?? d
function hardZ(spec: TSpec; i: Integer; d: Float): Float;
begin
  var h := spec.hard;
  if IsNullish(h) or IsNullish(h[i]) or IsNullish(h[i][2]) then result := d else result := h[i][2];
end;

// spec.hole?.fus (or undefined)
function holeFus(spec: TSpec): Variant;
begin
  if IsNullish(spec.hole) then result := Undefined else result := spec.hole.fus;
end;

constructor TGroundServices.Create;
begin
  reset;
end;

procedure TGroundServices.reset;
begin
  push := JNull;
  bridgeOn := false;
  bridge := 0;
  gate := JNull;
  fuelTo := JNull;
  boardTo := JNull;
  stairs := false;
  baggage := false;
end;

function TGroundServices.busy: Boolean;
begin
  result := Truthy(push) or (bridge > 0) or (not IsNullish(fuelTo)) or (not IsNullish(boardTo)) or stairs or baggage;
end;

class function TGroundServices.big(spec: TSpec): Boolean;
begin
  result := JNum(spec.mass) > 20000;
end;

class function TGroundServices.door(spec: TSpec): TVec;
begin
  var bg := TGroundServices.big(spec);
  var f := holeFus(spec);
  var hw, hh, cy: Float;
  if Truthy(f) then
  begin
    hw := f[0];
    hh := f[1];
    cy := f[2];
  end
  else if bg then
  begin
    hw := 3.2;
    hh := 3.3;
    cy := 2.6;
  end
  else
  begin
    hw := 0.6;
    hh := 0.6;
    cy := 0.6;
  end;
  var nose := hardZ(spec, 0, -4);
  var tail := hardZ(spec, 3, 4);
  result := [-hw, cy - hh * 0.35, nose + (tail - nose) * 0.12];
end;

function TGroundServices.step(dt: Float; p: TPlane): Variant;
begin
  var msg: Variant := JNull;
  var spec := p.spec;
  if Truthy(push) then
  begin
    var ps := push;
    var gone := vlen(vsub(p.pos, TVec(ps.from)));
    ps.gone := gone;
    // the brakes set, far enough, or off the ground for good: the tug lets go
    if p.onGround then ps.air := 0 else ps.air := JNum(OrElse(ps.air, 0)) + dt;
    var air: Float := ps.air;
    if p.parkingBrake or (gone > PUSH_MAX) or (air > 1.5) then ps.stopped := true;
    if Truthy(ps.stopped) then p.tow := JNull else p.tow := PUSH_V;
    if Truthy(ps.stopped) and (vlen(p.vel) < 0.2) and ((gone > 0.5) or (air > 1.5) or p.parkingBrake) then
    begin
      push := JNull;
      p.tow := JNull;
      msg := 'Pushback beendet: Parkbremse setzen, der Schlepper koppelt ab.';
    end;
  end
  else p.tow := JNull;
  // the bridge drives over about twenty seconds
  var want: Float := 0;
  if bridgeOn then want := 1;
  var st := dt / 20;
  if bridge < want then bridge := Min(bridge + st, want) else bridge := Max(bridge - st, want);
  if (bridge <= 0) and not bridgeOn then gate := JNull;
  // a moving aircraft leaves the stand: everything stops
  if (vlen(p.vel) > 2) and not Truthy(push) then
  begin
    bridgeOn := false;
    boardTo := JNull;
    fuelTo := JNull;
    baggage := false;
    stairs := false;
  end;
  // a fuel truck pumps about 600 l a minute into an airliner, a bowser 60 into a light aircraft
  if not IsNullish(fuelTo) then
  begin
    var rate: Float := 0.8;
    if TGroundServices.big(spec) then rate := 8;
    var tgt := Min(JNum(fuelTo), JNum(spec.fuelKg));
    p.fuel := Min(p.fuel + rate * dt, tgt);
    if p.fuel >= tgt - 0.01 then
    begin
      fuelTo := JNull;
      msg := 'Betankung abgeschlossen.';
    end;
  end;
  // passengers and bags, a couple a second
  if not IsNullish(boardTo) then
  begin
    var rate := Max(JNum(spec.payload[1]) / 600, 2);
    var tgt := JNum(boardTo);
    if p.payload < tgt then p.payload := Min(p.payload + rate * dt, tgt) else p.payload := Max(p.payload - rate * dt, tgt);
    if Abs(p.payload - tgt) < 0.01 then
    begin
      boardTo := JNull;
      msg := 'Boarding abgeschlossen.';
    end;
  end;
  result := msg;
end;

function TGroundServices.steer: Variant;
begin
  if Truthy(push) and not Truthy(push.stopped) then result := push.steer else result := JNull;
end;

function TGroundServices.act(const a: String; p: TPlane; findGate: TFindGate): Variant;
begin
  var spec := p.spec;
  var stopped := p.onGround and (vlen(p.vel) < 0.5);
  if a = 'push' then
  begin
    if (not stopped) or Truthy(push) then
    begin
      if stopped then result := JNull else result := 'Erst anhalten.';
      exit;
    end;
    p.parkingBrake := false;
    bridgeOn := false;
    stairs := false;
    push := O(['steer', 0, 'gone', 0, 'stopped', false, 'from', Arr([p.pos[0], p.pos[1], p.pos[2]])]);
    result := 'Pushback: Bremsen gelöst, der Schlepper schiebt.';
    exit;
  end;
  if (a = 'left') or (a = 'right') or (a = 'straight') then
  begin
    if Truthy(push) then
    begin
      if a = 'left' then push.steer := -1 else if a = 'right' then push.steer := 1 else push.steer := 0;
    end;
    result := JNull;
    exit;
  end;
  if a = 'stop' then
  begin
    if Truthy(push) then push.stopped := true;
    result := JNull;
    exit;
  end;
  if not stopped then
  begin
    result := 'Erst anhalten: die Bodendienste kommen zum stehenden Flugzeug.';
    exit;
  end;
  result := JNull;
  if a = 'bridge' then
  begin
    bridgeOn := not bridgeOn;
    if bridgeOn and not Truthy(gate) then
    begin
      var dr := qrot(p.rot, TGroundServices.door(spec));
      gate := JNull;
      if Assigned(findGate) then gate := Coalesce(findGate(vadd(p.pos, dr), vnorm(qrot(p.rot, [-1.0, 0.0, 0.0]))), JNull);
      if not Truthy(gate) then
      begin
        bridgeOn := false;
        stairs := true;
        result := 'Keine Fluggastbrücke reicht an diese Position: Treppe statt dessen.';
      end;
    end;
  end
  else if a = 'stairs' then stairs := not stairs
  else if (a = 'f50') or (a = 'f75') or (a = 'f100') then
  begin
    var k: Float := 1;
    if a = 'f50' then k := 0.5 else if a = 'f75' then k := 0.75;
    fuelTo := JNum(spec.fuelKg) * k;
  end
  else if a = 'board' then boardTo := JNum(spec.payload[1]) * 0.85
  else if a = 'deboard' then boardTo := Min(JNum(spec.payload[0]), JNum(spec.payload[1])) * 0.1
  else if a = 'bags' then baggage := not baggage;
end;

procedure pushInst(outp: Variant; mesh: Integer; const at, face, s, tint: TVec; const cam: TVec);
begin
  var l := outp.byMesh.get(mesh);
  if not Truthy(l) then
  begin
    l := NewArr;
    outp.byMesh.set(mesh, l);
  end;
  var u := vnorm(at);
  var ff := vnorm(vsub(face, sc(u, vdot(face, u))));
  var x := sc(vcross(ff, u), s[0]);
  var y := sc(u, s[1]);
  var z := sc(ff, -s[2]);
  var org := vsub(at, cam);
  l.push(org[0], org[1], org[2], mesh, x[0], x[1], x[2], tint[0], y[0], y[1], y[2], tint[1], z[0], z[1], z[2], tint[2]);
end;

function TGroundServices.draw(p: TPlane; const cam: TVec; groundH: TGroundH; outp: Variant): Variant;
var
  pp: TPlane;
  gfn: TGroundH;

  function onGroundPt(const b: TVec): TVec;
  begin
    var w := vadd(pp.pos, qrot(pp.rot, b));
    var lla := posToLla(w);
    var gh := gfn(lla[0], lla[1]);
    var hh: Float;
    if IsFiniteJS(gh) then hh := gh else hh := lla[2] - 1.5;
    result := llaToPos(lla[0], lla[1], hh);
  end;

begin
  pp := p;
  gfn := groundH;
  asm for (const l of (@outp).byMesh.values()) l.length = 0; (@outp).lights.length = 0; end;
  if (not p.onGround) or not busy then exit(outp);
  var spec := p.spec;
  var up := vnorm(p.pos);
  var f0 := qrot(p.rot, [0.0, 0.0, -1.0]);
  var fwd := vnorm(vsub(f0, sc(up, vdot(f0, up))));
  var right := vcross(fwd, up);
  var white: TVec := [0.85, 0.85, 0.82];
  var one: TVec := [1.0, 1.0, 1.0];
  var bg := TGroundServices.big(spec);
  var nose := hardZ(spec, 0, -4);
  var tail := hardZ(spec, 3, 4);
  var half: Float := spec.span;
  if Truthy(push) then
  begin
    var m := M_TUG;
    if bg then m := M_PUSHBACK;
    pushInst(outp, m, onGroundPt([0.0, 0.0, nose - 3.2]), sc(fwd, -1), one, one, cam);
  end;
  if not IsNullish(fuelTo) then pushInst(outp, M_FUEL, vadd(onGroundPt([half * 0.45 + 2.5, 0.0, nose * 0.2]), sc(fwd, 3)), sc(fwd, -1), one, white, cam);
  if baggage or not IsNullish(boardTo) then
  begin
    var f := holeFus(spec);
    var hw: Float;
    if Truthy(f) and not IsNullish(f[0]) then hw := f[0] else if bg then hw := 3.2 else hw := 0.6;
    var at := onGroundPt([hw + 4, 0.0, tail * 0.45]);
    pushInst(outp, M_LOADER, at, sc(right, -1), one, white, cam);
    var tug := vadd(vadd(at, sc(right, 5)), sc(fwd, -3));
    pushInst(outp, M_TUG, tug, fwd, one, white, cam);
    for var k := 0 to 2 do pushInst(outp, M_CART, vsub(tug, sc(fwd, 4.6 + 3.6 * k)), fwd, one, white, cam);
  end;
  if stairs then
  begin
    var d := TGroundServices.door(spec);
    pushInst(outp, M_STAIRS, onGroundPt([d[0] - 2.8, 0.0, d[2]]), right, one, white, cam);
  end;
  if Truthy(gate) and (bridge > 0) then
  begin
    var db := TGroundServices.door(spec);
    var dr := onGroundPt(db);
    var sill := vlen(vsub(vadd(p.pos, qrot(p.rot, db)), dr));
    var gt := TVec(gate);
    var run := vsub(dr, gt);
    var L := vlen(run);
    var parked := Max(L * 0.55, 8);
    var reach := parked + (L - 2.6 - parked) * bridge;
    var dir := sc(run, 1 / Max(L, 1));
    var g1 := gt;
    var lift1 := vadd(g1, sc(vnorm(g1), sill - 0.2));
    pushInst(outp, M_BRIDGE, lift1, dir, [1.0, 1.0, reach], one, cam);
    var g2 := vadd(gt, sc(dir, reach));
    var lift2 := vadd(g2, sc(vnorm(g2), sill - 0.2));
    pushInst(outp, M_BRIDGE_HEAD, lift2, right, one, one, cam);
  end;
  result := outp;
end;

end.
