unit sw.audio.params;

// 1:1 port of NativeJS/src/audio/params.js
// What the sound is told each frame: the aircraft and the camera turned into
// synth parameters, the one-off events (bumps, touchdowns, gear clunks, the
// crash) picked out of the frame-to-frame changes, and the cockpit warnings.
// main.rs `update_audio` and `warnings`. Pure (no Web Audio).
// JS `update(dt, o)` takes a JS object o; here the frame is a TAudioFrame
// (o.world is the ground lookup `ground(lat, lon) -> {h} | null`, a JS function or null).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.plane, sw.audio.synth;

type
  TAudioFrame = class
  public
    plane: TPlane;
    // the eye position (planet frame), [] = none
    cam: TVec;
    cockpit, paused, menu: Boolean;
    // JS agl (undefined: NaN)
    agl: Float;
    // the crash result or null
    crash: Variant;
    controls: TControls;
    // the ground lookup for the terrain warning's look ahead (JS world.ground), or null
    ground: Variant;
    scrape, rain, hail, master: Float;
    constructor Create;
  end;

  // Follows the aircraft from frame to frame: the synth's parameters, and the
  // events between this frame and the last.
  TListener = class
  public
    gSlow, lastBump: Float;
    // JS wasGround null: wasKnown false
    wasGround, wasKnown: Boolean;
    prevVs: Float;
    // JS prevGear / prevFlaps null: NaN
    prevGear, prevFlaps: Float;
    held: TFloatArray;
    crashed: Boolean;
    real: Float;
    plane: TPlane;
    constructor Create;
    // dt: real seconds since the last frame. Returns {params, events} (a JS object).
    function update(dt: Float; fr: TAudioFrame): Variant;
  end;

// The cockpit warnings (main.rs `warnings`): stall, terrain ahead, nose
// dive, too low, sink rate, overspeed and gear up. `ground` (optional) gives
// the ground ahead; `agl` the height above the ground under the aircraft;
// `held` the times each latched warning last tripped (updated), `now` seconds.
function warnings(plane: TPlane; agl: Float; ground: Variant; now: Float; var held: TFloatArray; crashed: Boolean): TWarnParams;

implementation

function unitV(const a: TVec): TVec;
begin
  var l := Hypot3(a[0], a[1], a[2]);
  if l = 0 then l := 1;
  result := [a[0] / l, a[1] / l, a[2] / l];
end;

function lenV(const a: TVec): Float;
begin
  result := Hypot3(a[0], a[1], a[2]);
end;

function dotV(const a, b: TVec): Float;
begin
  result := a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
end;

constructor TAudioFrame.Create;
begin
  plane := nil;
  cam := [];
  agl := NaN;
  crash := JNull;
  controls := nil;
  ground := JNull;
  scrape := 0;
  rain := 0;
  hail := 0;
  master := 1;
end;

function warnings(plane: TPlane; agl: Float; ground: Variant; now: Float; var held: TFloatArray; crashed: Boolean): TWarnParams;
begin
  var w := defaultWarn;
  result := w;
  if crashed or (not Assigned(plane)) or plane.onGround or not (agl >= 3) then exit;
  var up := unitV(plane.pos);
  var vs := dotV(plane.vel, up);
  var air := plane.ias;
  var fwd := plane.forward;
  var pitch := (ArcSin(Max(-1, Min(1, dotV(fwd, up)))) * 180) / PI;
  if air > 8 then
  begin
    var sa := plane.stallAlpha;
    w.stall := smooth(sa - 0.07, sa - 0.01, Abs(plane.alpha));
  end;
  var over := plane.overspeed;
  if over > 0 then w.overspeed := Max(0.1, Min(over / 13, 1));
  // Going down nose first, steeply and fast.
  if vs < -10 then
  begin
    w.dive := smooth(-20, -55, pitch);
    if (pitch < -22) or (vs < -40) then w.dive := Max(w.dive, 0.2);
  end;
  // What is along the flight path in the next few seconds (the ground; the web port has no building lookup).
  var tti := Inf;
  if Truthy(ground) and (lenV(plane.vel) > 15) and (agl < 1500) then
  begin
    var ts: TFloatArray := [0.5, 1, 1.5, 2, 2.5, 3, 4, 5, 6, 7, 8, 10, 12];
    for var t in ts do
    begin
      var q: TVec := [plane.pos[0] + plane.vel[0] * t, plane.pos[1] + plane.vel[1] * t, plane.pos[2] + plane.vel[2] * t];
      var lla := posToLla(q);
      var g := CallFn(ground, lla[0], lla[1]);
      if not Truthy(g) then continue;
      if lla[2] < JNum(g.h) + 3 then
      begin
        tti := t;
        break;
      end;
    end;
  end;
  // A gentle descent with the gear down is a landing, not a warning.
  var landing := (plane.gear >= 1) and (vs > -5);
  var closing := Inf;
  if vs < -1 then closing := agl / -vs;
  var powered := true;
  if Assigned(plane.sys) then powered := plane.sys.powered;
  var specId: Variant := JNull;
  if Truthy(plane.spec) then specId := plane.spec.id;
  var trip: array of Boolean := [
    (not landing) and ((tti <= 5) or (closing < 5)),
    (not landing) and ((tti <= 10) or ((agl < 46) and (vs < -1.5) and (plane.gear < 1))),
    (not landing) and (agl < 600) and (vs < -12),
    powered and (plane.gear < 1) and (((agl < 150) and (plane.throttle < 0.35)) or (SameValue(specId, 0) and (plane.flapDeg > 20)))];
  for var i := 0 to 3 do
    if trip[i] then held[i] := now;
  w.pullUp := now - held[0] < 0.6;
  w.tooLow := now - held[1] < 0.6;
  w.sink := now - held[2] < 0.6;
  w.gear := now - held[3] < 0.6;
end;

{ TListener }

constructor TListener.Create;
begin
  gSlow := 1;
  lastBump := -10;
  wasGround := false;
  wasKnown := false;
  prevVs := 0;
  prevGear := NaN;
  prevFlaps := NaN;
  held := [-10.0, -10.0, -10.0, -10.0];
  crashed := false;
  real := 0;
  plane := nil;
end;

function TListener.update(dt: Float; fr: TAudioFrame): Variant;
begin
  real := real + dt;
  var params := defaultParams;
  var events := NewArr;
  var p := fr.plane;
  params.master := fr.master;
  if fr.menu then
  begin
    params.rain := 0;
    params.hail := 0;
  end
  else
  begin
    params.rain := fr.rain;
    params.hail := fr.hail;
  end;
  result := O(['params', params, 'events', events]);
  if (not Assigned(p)) or fr.menu then
  begin
    crashed := false;
    wasKnown := false;
    exit;
  end;
  if p <> plane then
  begin
    // a fresh aircraft (respawn): nothing carries over
    plane := p;
    wasKnown := false;
    prevGear := NaN;
    prevFlaps := NaN;
    crashed := false;
    gSlow := p.gLoad;
  end;
  var cr := Truthy(fr.crash);
  var live := (not cr) and (not fr.paused) and (dt > 0);
  var up := unitV(p.pos);
  var vs := dotV(p.vel, up);
  var air := lenV(p.airspeed);
  // The crash itself: a boom (into the water, a splash), as loud as the camera is near.
  if cr and not crashed then
  begin
    var d: Float := 20;
    if fr.cam.Length > 0 then d := lenV([fr.cam[0] - p.pos[0], fr.cam[1] - p.pos[1], fr.cam[2] - p.pos[2]]);
    var near := 1 / (1 + Pow(d / 250, 2));
    var e := Min(lenV(p.vel) / 40, 1.5) + 0.3;
    var ty := 'boom';
    if Truthy(fr.crash.water) then ty := 'splash';
    events.push(O(['type', ty, 's', e * (0.35 + 0.65 * near)]));
  end;
  crashed := cr;
  // Jolts: quick changes in load stand out from a slow-following copy.
  var dg := p.gLoad - gSlow;
  gSlow := gSlow + dg * Min(dt * 8, 1);
  var jolt: Float := 0;
  if live and not p.onGround then jolt := Abs(dg);
  if live and wasKnown then
  begin
    if (jolt > 0.35) and (real - lastBump > 0.15) then
    begin
      lastBump := real;
      events.push(O(['type', 'bump', 's', (jolt - 0.2) * 1.5]));
    end;
    if p.onGround and not wasGround then events.push(O(['type', 'touch', 's', Max(-prevVs, 0.5)]));
    var pg := prevGear;
    if Abs(p.gear - pg) < 0.1 then
    begin
      if (p.gear >= 1) and (pg < 1) then events.push(O(['type', 'clunk', 's', 1]))
      else if (p.gear <= 0) and (pg > 0) then events.push(O(['type', 'clunk', 's', 0.8]))
      else if ((pg >= 1) or (pg <= 0)) and (p.gear > 0) and (p.gear < 1) then events.push(O(['type', 'clunk', 's', 0.4]));
    end;
  end;
  var gearMoving := live and (not IsNaNJS(prevGear)) and (p.gear > 0) and (p.gear < 1) and (p.gear <> prevGear);
  var flapsMoving := live and (not IsNaNJS(prevFlaps)) and (p.flaps <> prevFlaps);
  wasGround := p.onGround;
  wasKnown := true;
  prevVs := vs;
  prevGear := p.gear;
  prevFlaps := p.flaps;

  var warn: TWarnParams;
  if live then warn := warnings(p, fr.agl, fr.ground, real, held, cr) else warn := defaultWarn;
  var sa := p.stallAlpha;
  var ground := lenV([p.vel[0] - up[0] * vs, p.vel[1] - up[1] * vs, p.vel[2] - up[2] * vs]);
  var c := fr.controls;
  var brake := p.parkingBrake;
  if Assigned(c) then brake := c.brake or (c.brakeLeft > 0) or (c.brakeRight > 0) or p.parkingBrake;
  var spec := p.spec;
  var b := function (v: Boolean): Float begin if v then result := 1 else result := 0; end;
  params.live := b(live);
  params.rpm := (Max(p.propRate, 0) * 60) / (2 * PI);
  params.jet := b(Truthy(spec) and Truthy(spec.engine) and (JStr(spec.engine.kind) = 'fan'));
  params.n1 := p.n1;
  // a fighter's afterburning engines (audio.rs Sound::Fighter), and how far they are lit
  params.fighter := b(Truthy(spec) and (JStr(spec.sound) = 'fighter'));
  params.burner := p.burner;
  params.power := p.power;
  params.throttle := p.throttle;
  // (Not running, the engine only pushes air through: no firing pulses.)
  if p.running then
  begin
    if Assigned(p.dmg) then params.health := JNum(Coalesce(Variant(p.dmg).engine, 1)) else params.health := 1;
  end
  else params.health := 0;
  if Assigned(p.dmg) then params.prop := JNum(Coalesce(Variant(p.dmg).prop, 1)) else params.prop := 1;
  params.airspeed := air;
  if Truthy(spec) then params.vne := JNum(Coalesce(spec.vne, 0)) else params.vne := 0;
  params.gLoad := p.gLoad;
  if Assigned(p.air) then params.rough := p.air.sigmaW else params.rough := 0;
  params.jolt := jolt;
  if p.onGround then params.buffet := 0 else params.buffet := smooth(sa - 0.07, sa + 0.03, Abs(p.alpha)) * smooth(10, 35, air);
  params.flutter := 0;
  params.gear := p.gear;
  params.gearMoving := b(gearMoving);
  params.flaps := p.flaps;
  params.flapsMoving := b(flapsMoving);
  if p.onGround then params.rolling := ground else params.rolling := 0;
  params.braking := b(brake and p.onGround);
  params.scrape := fr.scrape;
  params.foliage := 0;
  params.cracked := 0;
  params.cabin := b(fr.cockpit and not cr);
  if fr.cam.Length > 0 then params.dist := lenV([fr.cam[0] - p.pos[0], fr.cam[1] - p.pos[1], fr.cam[2] - p.pos[2]]) else params.dist := 16;
  params.fire := 0;
  params.starter := b(live and p.cranking and not p.running);
  params.warn := warn;
end;

end.
