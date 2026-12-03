unit sw.plane;

// 1:1 port of NativeJS/src/plane.js
// The aircraft's systems and the six-degree-of-freedom flight model (port of
// src/plane.rs, plus src/systems.rs and weather::Air), driven by the type's
// Spec (aircraft/spec): lift, drag and stall from its wing and flaps; a
// piston engine turning a propeller (revs and thrust follow the airspeed,
// power falls with altitude, torque and slipstream yaw it); indicated (not
// true) airspeed; adverse yaw, stall buffet and wing drop, ground effect, and
// the turbulence the weather stirs up. Gear contact, brakes and nosewheel
// steering; fuel, electrics, starting and stopping the engine.
//
// Frames and units as in Rust: planet frame float64, body frame +X right, +Y
// up, -Z forward; `rot` maps body -> planet. vec3 [x,y,z], quat [x,y,z,w].
//
// Damage (sw.damage, plane.rs): wings, the tail, ailerons, flaps, the
// stabiliser halves, fin and rudder break off along ragged planes, from
// blows against the ground, over-G, flutter past the never-exceed speed and
// flaps out too fast; what is left flies on with the lift, control and drag
// that remain, and the parts that went are requested in `shed` (main lets
// them fall, sw.damage TSheds). omitted: see the JS header.
//
// Port notes: JS private members `_x` keep their names. Locals that would
// hide a field or method of TPlane (case-insensitive) are renamed: mass ->
// massKg, mach -> machN, alpha -> al, thrust -> thr, prop -> propE, vfe ->
// vfeL, cranking -> crankingL, leg -> lg, hold -> holdK. `world` is the JS
// object with ground / groundNormal / building / treesNear (Variant).
// JS getters/static members are methods / class functions.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.aircraft.spec, sw.damage, sw.airframe, sw.icing, sw.gust, sw.wake;

type
  // What the air around the aircraft does beyond the mean wind (weather::Air). Default: calm.
  TAir = class
  public
    // RMS turbulence, m/s: vertical, horizontal
    sigmaW, sigmaH: Float;
    // turbulence length scales, m
    lenW, lenH: Float;
    // steady vertical air motion (m/s, + up) and a storm's gust front (planet frame)
    draft: Float;
    gust: TVec;
    // the rain and hail where it was sampled (sw.weather air)
    rain, hail: Float;
    constructor Create; overload;
    // from a JS object with any of the fields (Air({...}) in the JS)
    constructor Create(o: Variant); overload;
  end;

  // Positions of the fuel selector (172RG: BOTH is Center). Values match Rust's `as u8`.
  FuelSelector = class
  public
    const Center = 0; const Right = 1; const Off = 2; const Left = 3;
    class function turn(sel: Integer; clockwise: Boolean): Integer; static;
  end;

  TElec = class
  public
    master: Boolean;
    charge, volts, amps: Float;
  end;

  TFail = class
  public
    engine, alternator, battery, vacuum, pitot, staticPort, fuelLeak: Boolean;
  end;

  // The electrical system and failures (port of systems.rs).
  TSystems = class
  public
    elec: TElec;
    fail: TFail;
    constructor Create;
    function powered: Boolean;
    procedure update(dt: Float; charging, starter, lights: Boolean);
  end;

  // The pilot's inputs (Rust `Controls`).
  TControls = class
  public
    // +1 nose up / +1 roll right / +1 nose right (also steers the nose wheel)
    pitch, roll, yaw: Float;
    // Throttle lever RATE, -1..1 (the lever moves 0.6/s per unit).
    throttle: Float;
    // an absolute throttle position 0..1 (Rust `throttle_set`), or null
    throttleSet: Variant;
    // both brakes fully
    brake: Boolean;
    // independent toe-brake pressure 0..1
    brakeLeft, brakeRight: Float;
    // the game's over-boost (arcade; nothing a real 172 has)
    boost: Boolean;
    reverse: Boolean;
    // the starter held
    starter: Boolean;
    constructor Create;
  end;

  // Small seeded PRNG (stands in for crash::Rng's xorshift64).
  TPlaneRng = class
  public
    s: Integer;
    constructor Create(seed: Integer);
    function f: Float;
    function range(a, b: Float): Float;
  end;

  // A point of the airframe that can meet the ground (plane.rs contacts).
  TContactPt = record
    r: TVec;
    part: String;
    side: Integer;
    st: Float;
  end;
  TContactPts = array of TContactPt;

  TPlaneSnap = record
    pos, vel: TVec; rot: TQuat; head, sf, stick: TVec;
    throttle, flaps, slats, gear, canopy, fuel, power, propRate, gLoad, alpha, trim: Float;
    compress, wheelRot, wheelSpin: TFloatArray;
  end;

  TPlane = class
  public
    spec: TSpec;
    pos, vel: TVec;
    // the air's own motion (planet frame, m/s); the wing feels vel - wind - gust
    wind: TVec;
    // how rough the air is (caller sets from the weather; default calm)
    air: TAir;
    // turbulent part of the air's motion (planet frame), and rotational gusts (body, rad/s)
    gust, gustRot: TVec;
    // the turbulence the aircraft flies through (sw.gust), and where on the airframe it is felt
    gusts: TGustField;
    probes: TVecArray;
    // other aircraft's wake vortices near the aircraft (sw.wake TWakes.near), set by the caller
    wake: TWakeSegs;
    _burst: Float;
    // pilot's head sway (body frame, m)
    head, _headV: TVec;
    // specific force (accelerometer), body frame m/s²
    sf: TVec;
    // shaft power as a fraction of rated
    power: Float;
    _charge: Float;
    fuel: Float;
    // kg/s
    fuelFlow: Float;
    ignition: Boolean;
    mixture: Float;
    running, starterOn, cranking, parkingBrake: Boolean;
    toeBrake: TFloatArray;
    // ice (sw.icing): what has built up, the air as icing goes (caller sets, weather applyTo), and the heat against it
    ice: TIce;
    iceEnv: TIceEnv;
    pitotHeat, antiIce, carbHeat: Boolean;
    // a pushback tug (ground.js): the speed (m/s, backwards) it holds, or null
    tow: Variant;
    // the 747 navigation display's range setting (null: the default)
    ndRange: Variant;
    // helicopter (stepRotor) state: low rotor rpm and retreating blade stall noted
    _lowRpm, _rbs: Boolean;
    landingLights: Boolean;
    fuelSelector: Integer;
    engineHours: Float;
    // propeller (RPM) control 0..1
    propeller: Float;
    _propCoarse: Float;
    cowlFlaps: Float;
    _autoStart: Float;
    sys: TSystems;
    payload: Float;
    n1, burner, reverser, _drop: Float;
    rot: TQuat;
    omega: TVec;
    throttle: Float;
    // accumulated propeller angle (rad)
    prop: Float;
    onGround, stalled: Boolean;
    alpha, gLoad: Float;
    // smoothed control inputs: [pitch, yaw, roll]
    stick: TVec;
    // flap extension 0..1 of full travel, and the selected lever notch
    flaps: Float;
    flapSet: Integer;
    slats, speedbrake, spoilers: Float;
    gear: Float;
    gearDown: Boolean;
    canopy: Float;
    canopyOpen: Boolean;
    // per gear leg: oleo compression (m), wheel angle (rad), wheel rate (rad/s)
    compress, wheelRot, wheelSpin: TFloatArray;
    // propeller speed, rad/s
    propRate: Float;
    // the angle of attack the auto-trim holds (rad)
    trim: Float;
    // what is broken (sw.damage)
    dmg: TDamage;
    // parts that have just come off (shedReq objects), for the caller to let fall
    shed: Variant;
    // buffet / vibration level this step (for camera shake, sound)
    vibe: Float;
    // one line per thing that just broke (caller drains)
    notes: TStrArray;
    // seconds flown
    t: Float;
    // held still (waiting for the ground under it)
    hold: Boolean;
    // resting or sliding on the airframe rather than the wheels
    onHull: Boolean;
    _cool: TFloatArray;
    // what the ground does to each hanging wing this step (N m about its hinge)
    _foldTq: TFloatArray;
    // trees near the aircraft (world.treesNear, refreshed every 12 steps), and those it went into
    _nearTrees: Variant;
    _struck: Variant;
    _scan: Integer;
    // trees knocked down during the last step, for the caller to take out of the forest
    treeHits: Variant;
    _sink: Float;
    // set once the step returned a crash
    cause: String;
    _rng: TPlaneRng;

    constructor Create(aspec: TSpec);
    // In the air at `alt` m, heading `heading` rad, `speed` m/s: trimmed for level flight.
    class function spawn(aspec: TSpec; lat, lon, alt, heading, speed: Float): TPlane; static;
    // Standing on its wheels, engine idling, brakes off: ready to taxi.
    class function spawnGround(aspec: TSpec; lat, lon, h, heading: Float; pitch: Float = 0): TPlane; static;
    procedure release; overload;
    procedure release(h: Float); overload;
    function wheelHeight: Float;
    function standHeight: Float;
    function forward: TVec;
    function up: TVec;
    function right: TVec;
    function steerAngle: Float;
    function mass: Float;
    function cg: Float;
    function cgExcess: Float;
    function fuelFrac: Float;
    // Seconds the fuel lasts at the present burn, or null.
    function endurance: Variant;
    procedure coldAndDark;
    procedure startEngine;
    procedure stopEngine;
    function stallAlpha: Float;
    function flapDeg: Float;
    function flapNotchDeg: Float;
    function _brakePressure(c: TControls; side: Float): Float;
    procedure toggleGear;
    procedure toggleCanopy;
    procedure setFlaps(delta: Integer);
    procedure toggleParkingBrake;
    function vfe: Float;
    function airspeed: TVec;
    function height: Float;
    function eas: Float;
    function ias: Float;
    function mach: Float;
    function overspeed: Float;
    function _excess(iasV, machV: Float): Float;
    procedure configure(notch: Integer; gearDownV: Boolean; descent: Float = 0);
    class function engineTorque(pe: Variant; open, rho: Float; boost: Boolean; health: Float): Float; static;
    class function friction(pe: Variant; w: Float): Float; static;
    class function propLoad(pe: Variant; w, v, rho, k: Float): TVec; static;
    class function propEquilibrium(pe: Variant; throttleV, v, rho: Float): Float; static;
    function thrust(throttleV, v, h: Float): Float;
    procedure _settleEngine(v, h: Float);
    class function n1Target(fe: Variant; throttleV: Float): Float; static;
    class function fanThrust(fe: Variant; n1V, v, h: Float): Float; static;
    procedure toggleSpeedbrake;
    function _waveCd(machV: Float): Float;
    function stallIasAt(flapsV: Float): Float;
    function _alphaLevel(v, rho, flapCl: Float): Float;
    function _dragLevel(v, h, flapsV, gearV: Float): Float;
    function _throttleFor(v, h, flapsV, gearV, descent: Float): Float;
    function _gauss: Float;
    procedure _turbulence(dt, v: Float; const upw: TVec);
    procedure _note(const s: String);
    procedure _kick(const w: TVec);
    function _trees(world: Variant): Variant;
    procedure _propStrike(const why: String);
    // A bird struck the airframe; returns the energy (J).
    function birdStrike(s: Variant; birdMass: Float; const name: String): Float;
    procedure _engineHit(amount: Float; const why: String);
    procedure _loseGear(gi: Integer; const why: String);
    procedure _shed(req: Variant);
    procedure _scuff(group: Integer; amount: Float);
    function _scale: Float;
    function _sta(f: Float): Float;
    class function _lr(side: Integer): String; static;
    procedure _breakWing(side: Integer; station: Float; const why: String);
    procedure _snapWing(side: Integer; station, rough: Float; const why: String; foldP: Float = 0; upB: Boolean = true);
    function _wingKgM: Float;
    function _foldK: Float;
    procedure _releaseFold(side: Integer; const why: String);
    procedure _releaseFolds;
    procedure _swingFolds(dt: Float; const acc, upw, vb: TVec; rho: Float);
    procedure _dent(const r, pv, upw: TVec; closing: Float);
    procedure _recordCrumple(const center, direction: TVec; radius, depth: Float);
    function _crumpleOffset(const p: TVec): TVec;
    procedure _crackScreen(const why: String);
    procedure _snapTail(z: Float; const why: String);
    function _tailZ: Float;
    procedure _loseAileron(side: Integer; hanging: Boolean; const why: String);
    procedure _loseFlap(side: Integer; const why: String);
    procedure _loseElevator(side: Integer; withStab: Boolean; const why: String);
    procedure _loseTailTop(rudder, fin: Float; const why: String);
    procedure _flutterLoss;
    function _contacts: TContactPts;
    function _impact(const cause_: String; const p: TVec; water: Boolean = false): Variant;
    // Advance one physics step: null, or { crash: true, cause, pos, vel, water }.
    function step(dt: Float; c: TControls; world: Variant): Variant;
    function _snapshot: TPlaneSnap;
    procedure _restore(const s: TPlaneSnap);
    function _isFinite: Boolean;
    function _stepInner(dt: Float; c: TControls; world: Variant): Variant;
    // The value an animation input (airframe::Input) has this instant.
    function input(const kind: String; arg: Integer = 0): Float;
    // Everything the mesh's pose function needs (JS object).
    function animState: Variant;
  end;

// Sea-level air density (kg/m³).
function RHO0: Float;
// [temperature K, pressure Pa] at geometric altitude h (m), USSA 1976.
function atmosphere(h: Float): TVec;
// Air density (kg/m³) at geometric altitude h (m).
function density(h: Float): Float;
// Static pressure as a fraction of sea level's.
function pressureRatio(h: Float): Float;
// Speed of sound (m/s).
function soundSpeed(h: Float): Float;
// Calibrated airspeed (m/s) from true airspeed v (m/s) at altitude h (m), compressible pitot.
function casFrom(v, h: Float): Float;
// The intact airframe's lift and drag coefficients: [cl, cd].
function liftDrag(spec: TSpec; alpha, beta, flapCl, stall, flaps, gear, spoilers, ge: Float): TVec;
// How far into the stall at this angle of attack (0..1), past stallA.
function stallAmount(stallA, alpha: Float): Float;

implementation

// (TPlane.probes hides sw.gust PROBES inside the class)
const NPROBES = PROBES;

function NEG_Z: TVec; begin result := [0.0, 0.0, -1.0]; end;

function finite3(const v: TVec): Boolean;
begin
  result := IsFiniteJS(v[0]) and IsFiniteJS(v[1]) and IsFiniteJS(v[2]);
end;

function allFinite(const v: TFloatArray): Boolean;
begin
  for var x in v do if not IsFiniteJS(x) then exit(false);
  result := true;
end;

function clampLen(const v: TVec; maxL: Float): TVec;
begin
  var l := vlength(v);
  if l > maxL then result := scale(v, maxL / l) else result := v;
end;

function mulc(const a, b: TVec): TVec; begin result := [a[0] * b[0], a[1] * b[1], a[2] * b[2]]; end;
function divc(const a, b: TVec): TVec; begin result := [a[0] / b[0], a[1] / b[1], a[2] / b[2]]; end;
function expc(const a: TVec): TVec; begin result := [Exp(a[0]), Exp(a[1]), Exp(a[2])]; end;
// sqrt(max(1 - e², 0)) per component
function keepc(const e: TVec): TVec;
begin
  result := [];
  for var x in e do result.Add(Sqrt(Max(1 - x * x, 0)));
end;

// ------------------------------------------------------------------ atmosphere

function RHO0: Float; begin result := 1.225; end;

function atmosphere(h: Float): TVec;
begin
  var G0 := 9.80665; var R_AIR := 287.05287; var EARTH_RADIUS := 6356766.0; var P0 := 101325.0; var T0 := 288.15;
  // US Standard Atmosphere 1976: layer tops (geopotential m) and lapse rates (K/m).
  var tops: TFloatArray := [11000.0, 20000.0, 32000.0, 47000.0, 51000.0, 71000.0, 84852.0];
  var lapses: TFloatArray := [-0.0065, 0.0, 0.001, 0.0028, 0.0, -0.0028, -0.002];
  h := Max(h, -500);
  var z := (EARTH_RADIUS * h) / (EARTH_RADIUS + h);
  var baseZ: Float := 0; var baseT := T0; var baseP := P0;
  for var i := 0 to tops.Length - 1 do
  begin
    var topZ := tops[i]; var lapse := lapses[i];
    var layerZ := Min(z, topZ);
    var dz := layerZ - baseZ;
    var t := baseT + lapse * dz;
    var p: Float;
    if Abs(lapse) < 1e-12 then p := baseP * Exp((-G0 * dz) / (R_AIR * baseT))
    else p := baseP * Pow(t / baseT, -G0 / (R_AIR * lapse));
    if z <= topZ then exit([t, p]);
    baseT := baseT + lapse * (topZ - baseZ);
    baseP := p;
    baseZ := topZ;
  end;
  var dz := z - baseZ;
  result := [baseT, baseP * Exp((-G0 * dz) / (R_AIR * baseT))];
end;

function density(h: Float): Float;
begin
  var tp := atmosphere(h);
  result := tp[1] / (287.05287 * tp[0]);
end;

function pressureRatio(h: Float): Float;
begin
  result := atmosphere(h)[1] / 101325.0;
end;

function soundSpeed(h: Float): Float;
begin
  result := Sqrt(RT(1.4) * 287.05287 * atmosphere(h)[0]);
end;

function casFrom(v, h: Float): Float;
begin
  if (not IsFiniteJS(v)) or (v <= 0) then exit(0);
  var m := v / soundSpeed(h);
  var qcP: Float;
  if m < 1 then qcP := Pow(1 + 0.2 * m * m, 3.5) - 1
  else qcP := (166.921580093 * Pow(m, 7)) / Pow(7 * m * m - 1, 2.5) - 1;
  var qcP0 := Max(qcP * pressureRatio(h), 0);
  var a0 := soundSpeed(0);
  var k27 := RT(2) / 7;
  if qcP0 <= 0.8929291587 then exit(a0 * Sqrt(Max(5 * (Pow(qcP0 + 1, k27) - 1), 0)));
  var target := qcP0 + 1;
  var mc := Max(Sqrt(5 * (Pow(target, k27) - 1)), 1);
  for var i := 0 to 4 do
  begin
    var d := 7 * mc * mc - 1;
    var f := (166.921580093 * Pow(mc, 7)) / Pow(d, 2.5);
    var df := f * (7 / mc - (35 * mc) / d);
    if Abs(df) > 1e-12 then mc := Max(mc - (f - target) / df, 1);
  end;
  result := a0 * mc;
end;

function liftDrag(spec: TSpec; alpha, beta, flapCl, stall, flaps, gear, spoilers, ge: Float): TVec;
begin
  var cl0: Float := spec.cl0; var clA: Float := spec.clA; var spCl: Float := spec.spoilerCl;
  var cl := ((cl0 + flapCl + clA * alpha) * (1 - stall) + Sin(2 * alpha) * 0.95 * stall) * (1 + 0.12 * (1 - ge)) - spCl * spoilers;
  var cd0: Float := spec.cd0; var kInd: Float := spec.kInd;
  var cf0: Float := spec.cdFlap[0]; var cf1: Float := spec.cdFlap[1];
  var cdGear: Float := spec.cdGear; var spCd: Float := spec.spoilerCd;
  var sa := Sin(alpha);
  var cd := cd0 + kInd * cl * cl * ge + stall * 1.2 * Pow(sa, 2) + 0.6 * beta * beta + cf0 * flaps + cf1 * flaps * flaps + cdGear * gear + spCd * spoilers;
  result := [cl, cd];
end;

function stallAmount(stallA, alpha: Float): Float;
begin
  result := smoothstep(stallA, stallA + 0.13, Abs(alpha));
end;

// ------------------------------------------------------------------ weather / systems

constructor TAir.Create;
begin
  sigmaW := 0; sigmaH := 0; lenW := 300; lenH := 300; draft := 0;
  gust := [0.0, 0.0, 0.0];
  rain := 0; hail := 0;
end;

constructor TAir.Create(o: Variant);
begin
  sigmaW := JNum(Coalesce(o.sigmaW, 0));
  sigmaH := JNum(Coalesce(o.sigmaH, 0));
  lenW := JNum(Coalesce(o.lenW, 300));
  lenH := JNum(Coalesce(o.lenH, 300));
  draft := JNum(Coalesce(o.draft, 0));
  if IsNullish(o.gust) then gust := [0.0, 0.0, 0.0] else gust := TVec(o.gust);
  rain := JNum(Coalesce(o.rain, 0));
  hail := JNum(Coalesce(o.hail, 0));
end;

class function FuelSelector.turn(sel: Integer; clockwise: Boolean): Integer;
begin
  if clockwise then
  begin
    if sel = Center then exit(Right);
    if sel = Right then exit(Off);
    if sel = Off then exit(Left);
    exit(Center);
  end;
  if sel = Off then exit(Right);
  if sel = Left then exit(Off);
  if sel = Center then exit(Left);
  result := Center;
end;

function BATTERY_AH: Float; begin result := 24.0; end;
function ALTERNATOR_A: Float; begin result := 60.0; end;

constructor TSystems.Create;
begin
  elec := TElec.Create;
  elec.master := true; elec.charge := 0.95; elec.volts := 28.0; elec.amps := 0.0;
  fail := TFail.Create;
end;

function TSystems.powered: Boolean;
begin
  result := elec.master and (elec.volts > 18.0);
end;

procedure TSystems.update(dt: Float; charging, starter, lights: Boolean);
begin
  var e := elec;
  if fail.battery then e.charge := 0;
  if not e.master then
  begin
    e.volts := 0;
    e.amps := 0;
    exit;
  end;
  var load: Float := 5;
  if lights then load := load + 4;
  if starter then load := load + 120;
  if charging and not fail.alternator then
  begin
    var spare := Max(ALTERNATOR_A - load, 0);
    var into: Float := 0;
    if (e.charge > 0) or not fail.battery then into := Min(spare, 30 * Max(1 - e.charge, 0.05));
    var short := Max(load - ALTERNATOR_A, 0);
    e.amps := into - short;
    e.volts := 28;
  end else
  begin
    e.amps := -load;
    var bv: Float := 0;
    if e.charge > 0 then bv := 23 + 2 * e.charge;
    e.volts := Max(bv - 0.025 * load, 0);
  end;
  e.charge := clamp(e.charge + (e.amps * dt) / 3600 / BATTERY_AH, 0, 1);
  if fail.battery then e.charge := 0;
end;

constructor TControls.Create;
begin
  pitch := 0; roll := 0; yaw := 0; throttle := 0;
  throttleSet := JNull;
  brake := false; brakeLeft := 0; brakeRight := 0;
  boost := false; reverse := false; starter := false;
end;

constructor TPlaneRng.Create(seed: Integer);
begin
  s := ToU32(seed);
  if s = 0 then s := ToU32($9e3779b9);
end;

function TPlaneRng.f: Float;
begin
  var x := s;
  x := x xor (x shl 13);
  x := x xor Shr32(x, 17);
  x := x xor (x shl 5);
  s := ToU32(x);
  result := s / 4294967296;
end;

function TPlaneRng.range(a, b: Float): Float;
begin
  result := a + (b - a) * f;
end;

// ------------------------------------------------------------------ the aircraft

// (inside TPlane the field fuelSelector hides the class FuelSelector)
function FS_CENTER: Integer; begin result := FuelSelector.Center; end;
function FS_OFF: Integer; begin result := FuelSelector.Off; end;

function zeros(n: Integer): TFloatArray;
begin
  result := [];
  for var i := 0 to n - 1 do result.Add(0);
end;

constructor TPlane.Create(aspec: TSpec);
begin
  spec := aspec;
  pos := [0.0, 0.0, 0.0];
  vel := [0.0, 0.0, 0.0];
  wind := [0.0, 0.0, 0.0];
  air := TAir.Create;
  gust := [0.0, 0.0, 0.0];
  gustRot := [0.0, 0.0, 0.0];
  gusts := TGustField.Create($5eed, JNum(spec.wingArea) / Max(JNum(spec.b), 1));
  probes := gustProbes(spec);
  wake := [];
  _burst := 0;
  head := [0.0, 0.0, 0.0];
  _headV := [0.0, 0.0, 0.0];
  sf := [0.0, 9.81, 0.0];
  power := 0.7;
  _charge := 0;
  fuel := JNum(spec.fuelKg) * 0.5;
  fuelFlow := 0;
  ignition := true;
  mixture := 1.0;
  running := true;
  starterOn := false;
  cranking := false;
  parkingBrake := false;
  toeBrake := [0.0, 0.0];
  ice := TIce.Create;
  iceEnv := new TIceEnv;
  iceEnv.oatC := 15;
  iceEnv.wet := 0;
  iceEnv.humidity := 0.5;
  pitotHeat := false;
  antiIce := false;
  carbHeat := false;
  tow := JNull;
  ndRange := Undefined;
  _lowRpm := false;
  _rbs := false;
  landingLights := true;
  fuelSelector := FS_CENTER;
  engineHours := 1834.6;
  propeller := 1.0;
  _propCoarse := 0;
  cowlFlaps := 1.0;
  _autoStart := 0;
  sys := TSystems.Create;
  payload := JNum(spec.payload[0]);
  n1 := 0;
  burner := 0;
  reverser := 0;
  _drop := 0;
  rot := [0.0, 0.0, 0.0, 1.0];
  omega := [0.0, 0.0, 0.0];
  throttle := 0;
  prop := 0;
  onGround := false;
  stalled := false;
  alpha := 0;
  gLoad := 1;
  stick := [0.0, 0.0, 0.0];
  flaps := 0;
  flapSet := 0;
  slats := 0;
  speedbrake := 0;
  spoilers := 0;
  if fixedGear(spec) then gear := 1 else gear := 0;
  gearDown := fixedGear(spec);
  canopy := 0;
  canopyOpen := false;
  compress := zeros(MAX_GEAR);
  wheelRot := zeros(MAX_GEAR);
  wheelSpin := zeros(MAX_GEAR);
  propRate := 0;
  trim := 0;
  dmg := TDamage.Create(spec, MAX_GEAR);
  shed := NewArr;
  vibe := 0;
  notes := [];
  t := 0;
  hold := false;
  onHull := false;
  _cool := [0.0, 0.0, 0.0, 0.0];
  _foldTq := [0.0, 0.0];
  _nearTrees := NewArr;
  _struck := NewMap;
  _scan := 0;
  treeHits := NewArr;
  _sink := 0;
  cause := '';
  _rng := TPlaneRng.Create(1);
end;

class function TPlane.spawn(aspec: TSpec; lat, lon, alt, heading, speed: Float): TPlane;
begin
  var p := TPlane.Create(aspec);
  var ps := llaToPos(lat, lon, alt);
  var en := enu(ps);
  var e := en[0]; var n := en[1]; var u := en[2];
  var f := add(scale(n, Cos(heading)), scale(e, Sin(heading)));
  p.pos := ps;
  p.vel := scale(f, speed);
  var seed: Integer;
  var ax := Abs(ps[0]) * 1000;
  asm @seed = Math.floor(@ax) | 1; end;
  p._rng := TPlaneRng.Create(seed);
  var gseed: Float;
  var az := Abs(ps[2]) * 1000;
  asm @gseed = Math.floor(@ax) ^ Math.floor(@az); end;
  p.gusts := TGustField.Create(gseed, JNum(aspec.wingArea) / Max(JNum(aspec.b), 1));
  var rho := density(alt);
  p.trim := p._alphaLevel(speed, rho, 0);
  if speed > 20 then p.throttle := p._throttleFor(speed, alt, 0, 0, 0) else p.throttle := 0;
  p._charge := p.throttle;
  p._settleEngine(speed, alt);
  p.rot := qMul(qFromCols(cross(f, u), u, scale(f, -1)), qRotX(p.trim));
  // a helicopter: level, the rotor at its governed speed, about the collective of level flight
  if Truthy(aspec.rotor) then
  begin
    p.trim := 0;
    p.rot := qFromCols(cross(f, u), u, scale(f, -1));
    p.propRate := (JNum(aspec.rotor.rpm) * TAU) / 60;
    p.throttle := 0.6;
  end;
  result := p;
end;

function minLegY(spec: TSpec): Float;
begin
  result := 0;
  for var i := 0 to ArrLen(spec.gear) - 1 do result := Min(result, JNum(spec.gear[i].at[1]));
end;

class function TPlane.spawnGround(aspec: TSpec; lat, lon, h, heading: Float; pitch: Float = 0): TPlane;
begin
  var sag := -minLegY(aspec);
  var p := TPlane.spawn(aspec, lat, lon, h + sag, heading, 0);
  var en := enu(p.pos);
  var e := en[0]; var n := en[1]; var u := en[2];
  var f := add(scale(n, Cos(heading)), scale(e, Sin(heading)));
  p.rot := qMul(qFromCols(cross(f, u), u, scale(f, -1)), qRotX(pitch));
  p.vel := [0.0, 0.0, 0.0];
  p.gear := 1;
  p.gearDown := true;
  p.throttle := 0;
  p._charge := 0;
  p.power := 0;
  p.propRate := 65.0;
  var eng := aspec.engine;
  if JStr(eng.kind) = EngineKind_Fan then
  begin
    p.n1 := JNum(eng.idle);
    p.propRate := (JNum(eng.idle) * JNum(eng.n1Rpm) * TAU) / 60;
  end;
  // Takeoff trim: 0.08 rad, or less on a wing that lifts a lot already
  // (no more than the angle for 1 g at 1.25 times the stall: 1.25² less lift).
  var cl0: Float := aspec.cl0; var clA: Float := aspec.clA;
  var clMax := cl0 + clA * JNum(aspec.stallAlpha);
  p.trim := Min(0.08, Max((clMax / 1.5625 - cl0) / clA, 0));
  p.onGround := true;
  p.release;
  // a helicopter standing with its engine running: the rotor turning, the collective down
  if Truthy(aspec.rotor) then
  begin
    p.propRate := (JNum(aspec.rotor.rpm) * TAU) / 60;
    p.throttle := 0.15;
  end;
  result := p;
end;

procedure TPlane.release;
begin
  hold := false;
  t := Max(t, 2.0);
end;

procedure TPlane.release(h: Float);
begin
  pos := scale(normalize(pos), R + h + standHeight);
  release;
end;

function TPlane.wheelHeight: Float;
begin
  result := -minLegY(spec);
end;

function TPlane.standHeight: Float;
begin
  result := wheelHeight * dot(up, normalize(pos));
end;

function TPlane.forward: TVec; begin result := qRotate(rot, NEG_Z); end;
function TPlane.up: TVec; begin result := qRotate(rot, [0.0, 1.0, 0.0]); end;
function TPlane.right: TVec; begin result := qRotate(rot, [1.0, 0.0, 0.0]); end;

function TPlane.steerAngle: Float;
begin
  var fadeV: Float := 1;
  var sfd := JNum(spec.steerFade);
  if sfd > 0 then fadeV := 0.2 + 0.8 * (1 - smoothstep(3, sfd, vlength(vel)));
  result := stick[1] * JNum(spec.steerMax) * fadeV * gear;
end;

function TPlane.mass: Float;
begin
  var im: Float := 0;
  if ice <> nil then im := ice.mass(JNum(spec.wingArea));
  result := JNum(spec.mass) + fuel - 0.5 * JNum(spec.fuelKg) + payload - JNum(spec.payload[0]) + im;
end;

function TPlane.cg: Float;
begin
  var s := spec;
  var moment := (fuel - 0.5 * JNum(s.fuelKg)) * JNum(s.fuelArm) + (payload - JNum(s.payload[0])) * JNum(s.payload[2]);
  result := JNum(s.cg[0]) + moment / mass / JNum(s.mac);
end;

function TPlane.cgExcess: Float;
begin
  var c := cg;
  var lo: Float := spec.cg[1]; var hi: Float := spec.cg[2];
  if c < lo then result := c - lo else if c > hi then result := c - hi else result := 0;
end;

function TPlane.fuelFrac: Float;
begin
  if JNum(spec.fuelKg) > 0 then result := fuel / JNum(spec.fuelKg) else result := 0;
end;

function TPlane.endurance: Variant;
begin
  if fuelFlow > 1e-6 then result := fuel / fuelFlow else result := JNull;
end;

procedure TPlane.coldAndDark;
begin
  if Truthy(spec.rotor) then propRate := 0;
  ignition := false;
  mixture := 0;
  running := false;
  starterOn := false;
  _autoStart := 0;
  throttle := 0;
  _charge := 0;
  power := 0;
  propRate := 0;
  n1 := 0;
  fuelFlow := 0;
  sys.elec.master := false;
end;

procedure TPlane.startEngine;
begin
  mixture := 1;
  ignition := true;
  sys.elec.master := true;
  throttle := Min(throttle, 0.1);
  if isJet(spec) then
  begin
    // A jet: the starter turns each core up, then the fuel controls light it.
    starterOn := true;
    _autoStart := 120.0;
  end else
    _autoStart := 8.0;
end;

procedure TPlane.stopEngine;
begin
  // (a jet: the fuel controls to CUTOFF)
  if isJet(spec) then ignition := false else mixture := 0;
  _autoStart := 0;
  starterOn := false;
end;

function TPlane.stallAlpha: Float;
begin
  result := JNum(spec.stallAlpha) - JNum(spec.stallFlap) * flaps + JNum(spec.stallSlat) * slats - ice.stallLoss;
end;

function TPlane.flapDeg: Float;
begin
  var n := ArrLen(spec.flaps);
  if n > 0 then result := flaps * JNum(spec.flaps[n - 1]) else result := 0;
end;

function TPlane.flapNotchDeg: Float;
begin
  result := JNum(Coalesce(spec.flaps[flapSet], 0));
end;

function TPlane._brakePressure(c: TControls; side: Float): Float;
begin
  if c.brake or parkingBrake then exit(1);
  if side < 0 then result := clamp(c.brakeLeft, 0, 1) else result := clamp(c.brakeRight, 0, 1);
end;

procedure TPlane.toggleGear;
begin
  // The squat switch blocks retraction on the ground.
  if (not (gearDown and onGround)) and not fixedGear(spec) then gearDown := not gearDown;
end;

procedure TPlane.toggleCanopy;
begin
  canopyOpen := not canopyOpen;
end;

procedure TPlane.setFlaps(delta: Integer);
begin
  flapSet := Round(clamp(flapSet + delta, 0, maxNotch(spec)));
end;

procedure TPlane.toggleParkingBrake;
begin
  parkingBrake := not parkingBrake;
end;

function TPlane.vfe: Float;
begin
  var s := spec;
  var n := ArrLen(s.flaps);
  var k := n - 1;
  for var i := 0 to n - 1 do
    if flapFrac(s, i) >= flaps - 0.01 then
    begin
      k := i;
      break;
    end;
  result := JNum(Coalesce(s.vfe[k], 1e9));
end;

function TPlane.airspeed: TVec;
begin
  result := sw.math.sub(sw.math.sub(vel, wind), gust);
end;

function TPlane.height: Float;
begin
  result := posToLla(pos)[2];
end;

function TPlane.eas: Float;
begin
  result := vlength(airspeed) * Sqrt(density(height) / RHO0);
end;

function TPlane.ias: Float;
begin
  result := casFrom(vlength(airspeed), height);
end;

function TPlane.mach: Float;
begin
  result := vlength(airspeed) / soundSpeed(height);
end;

function TPlane.overspeed: Float;
begin
  result := _excess(ias, mach);
end;

function TPlane._excess(iasV, machV: Float): Float;
begin
  var e := iasV - JNum(spec.vne);
  var mmo := JNum(spec.mmo);
  if mmo > 0 then result := Max(e, (machV - mmo) * 300) else result := e;
end;

procedure TPlane.configure(notch: Integer; gearDownV: Boolean; descent: Float = 0);
begin
  var s := spec;
  flapSet := Min(notch, maxNotch(s));
  flaps := flapFrac(s, flapSet);
  if (JNum(s.slatsAt) > 0) and (flapSet >= JNum(s.slatsAt)) then slats := 1 else slats := 0;
  gearDown := gearDownV or fixedGear(s);
  if gearDown then gear := 1 else gear := 0;
  var h := height;
  var rho := density(h);
  var v := vlength(airspeed);
  var flapCl := JNum(s.flapCl) * flaps;
  var aOld := trim;
  trim := _alphaLevel(v, rho, flapCl);
  var upv := normalize(pos);
  var fp := normalize(sw.math.sub(airspeed, scale(upv, descent)));
  vel := addScaled(wind, fp, v);
  var rgt := right;
  rot := qMul(qAxisAngle(rgt, trim - aOld - ArcSin(descent / v)), rot);
  throttle := _throttleFor(v, h, flaps, gear, descent);
  _charge := throttle;
  _settleEngine(v, h);
end;

// ---------------------------------------------------------------- engine

class function TPlane.engineTorque(pe: Variant; open, rho: Float; boost: Boolean; health: Float): Float;
begin
  var sigma := rho / RHO0;
  var alt := Max((sigma - 0.12) / 0.88, 0);
  var bk: Float := 1;
  if boost then bk := 1.35;
  var wR := JNum(pe.wRated);
  result := (JNum(pe.power) / wR + friction(pe, wR)) * alt * (0.11 + 0.89 * clamp(open, 0, 1)) * health * bk;
end;

class function TPlane.friction(pe: Variant; w: Float): Float;
begin
  result := JNum(pe.fric0) + JNum(pe.fric1) * Pow(w / JNum(pe.wRated), 2);
end;

class function TPlane.propLoad(pe: Variant; w, v, rho, k: Float): TVec;
begin
  var n := w / TAU;
  var propD := JNum(pe.propD);
  var vd := Max(v, 0) / propD;
  var tq := JNum(pe.ct0) * rho * Pow(propD, 4) * (n * n - Pow(vd / JNum(pe.jT), 2));
  var q := ((JNum(pe.cp0) * rho * Pow(propD, 5)) / TAU) * (n * n - Pow(vd / JNum(pe.jP), 2));
  tq := Max(tq, RT(-0.28) * 0.5 * rho * v * v);
  result := [tq * k, q * k];
end;

class function TPlane.propEquilibrium(pe: Variant; throttleV, v, rho: Float): Float;
begin
  var lo: Float := 0; var hi := 2 * JNum(pe.wRated);
  for var i := 0 to 49 do
  begin
    var w := 0.5 * (lo + hi);
    if engineTorque(pe, throttleV, rho, false, 1) - friction(pe, w) > propLoad(pe, w, v, rho, 1)[1] then lo := w
    else hi := w;
  end;
  result := 0.5 * (lo + hi);
end;

function TPlane.thrust(throttleV, v, h: Float): Float;
begin
  var pe := spec.engine;
  var kind := JStr(pe.kind);
  if kind = EngineKind_Fan then exit(fanThrust(pe, n1Target(pe, throttleV), v, h));
  if kind <> EngineKind_Piston then exit(0);
  var rho := density(h);
  result := propLoad(pe, propEquilibrium(pe, throttleV, v, rho), v, rho, 1)[0];
end;

procedure TPlane._settleEngine(v, h: Float);
begin
  var pe := spec.engine;
  var kind := JStr(pe.kind);
  if kind = EngineKind_Piston then propRate := propEquilibrium(pe, throttle, v, density(h))
  else if kind = EngineKind_Fan then
  begin
    n1 := n1Target(pe, throttle);
    propRate := (n1 * JNum(pe.n1Rpm) * TAU) / 60;
  end;
end;

class function TPlane.n1Target(fe: Variant; throttleV: Float): Float;
begin
  var idle := JNum(fe.idle);
  result := idle + (1 - idle) * clamp(throttleV, 0, 1);
end;

class function TPlane.fanThrust(fe: Variant; n1V, v, h: Float): Float;
begin
  var idle := JNum(fe.idle); var idleT := JNum(fe.idleThrust);
  var x := Max((n1V - idle) / (1 - idle), 0);
  var frac: Float;
  if n1V >= idle then frac := idleT + (1 - idleT) * Pow(x, 1.7) else frac := idleT * Pow(n1V / idle, 2);
  var m := v / soundSpeed(h);
  var sigma := density(h) / RHO0;
  result := JNum(fe.n) * JNum(fe.thrust) * frac * Pow(sigma, 0.8) * Max(1 - JNum(fe.machLapse[0]) * m + JNum(fe.machLapse[1]) * m * m, 0.05);
end;

procedure TPlane.toggleSpeedbrake;
begin
  if JNum(spec.spoilerCd) > 0 then
  begin
    if speedbrake > 0 then speedbrake := 0 else speedbrake := 0.5;
  end;
end;

// ---------------------------------------------------------------- trim

function TPlane._waveCd(machV: Float): Float;
begin
  var s := spec;
  var cdWave := JNum(s.cdWave); var mcrit := JNum(s.mcrit);
  if cdWave > 0 then exit(cdWave * smoothstep(mcrit, mcrit + 0.25, machV));
  if (mcrit > 0) and (machV > mcrit) then exit(20 * Pow(machV - mcrit, 4));
  result := 0;
end;

function TPlane.stallIasAt(flapsV: Float): Float;
begin
  var s := spec;
  var notch := 0;
  for var k := 0 to ArrLen(s.flaps) - 1 do
    if flapFrac(s, k) >= flapsV - 0.01 then
    begin
      notch := k;
      break;
    end;
  var sl: Float := 0;
  if (JNum(s.slatsAt) > 0) and (notch >= JNum(s.slatsAt)) then sl := 1;
  var al := JNum(s.stallAlpha) - JNum(s.stallFlap) * flapsV + JNum(s.stallSlat) * sl;
  var clMax := Max(JNum(s.cl0) + JNum(s.flapCl) * flapsV + JNum(s.clA) * al, 0.1);
  result := Sqrt((2 * mass * 9.81) / (RHO0 * JNum(s.wingArea) * clMax));
end;

function TPlane._alphaLevel(v, rho, flapCl: Float): Float;
begin
  var s := spec;
  var q := 0.5 * rho * v * v;
  result := clamp(((mass * 9.81) / Max(q * JNum(s.wingArea), 1) - JNum(s.cl0) - flapCl) / JNum(s.clA), -0.05, JNum(s.alphaTrim));
end;

function TPlane._dragLevel(v, h, flapsV, gearV: Float): Float;
begin
  var s := spec;
  var qs := 0.5 * density(h) * v * v * JNum(s.wingArea);
  var cl := (mass * 9.81) / Max(qs, 1);
  result := qs * (JNum(s.cd0) + JNum(s.kInd) * cl * cl + JNum(s.cdFlap[0]) * flapsV + JNum(s.cdFlap[1]) * flapsV * flapsV + JNum(s.cdGear) * gearV + _waveCd(v / soundSpeed(h)));
end;

function TPlane._throttleFor(v, h, flapsV, gearV, descent: Float): Float;
begin
  var need := _dragLevel(v, h, flapsV, gearV) - mass * 9.81 * RT(descent / Max(v, 1));
  var lo: Float := 0; var hi: Float := 1;
  for var i := 0 to 29 do
  begin
    var tt := 0.5 * (lo + hi);
    if thrust(tt, v, h) < need then lo := tt else hi := tt;
  end;
  result := 0.5 * (lo + hi);
end;

function TPlane._gauss: Float;
begin
  var r := _rng;
  var a := r.range(-1, 1);
  var b := r.range(-1, 1);
  var c := r.range(-1, 1);
  result := a + b + c;
end;

procedure TPlane._turbulence(dt, v: Float; const upw: TVec);
begin
  var ai := air;
  var vt := Max(v, 12);
  // Bursts: a slow random level (patches a kilometre or two long) scales the
  // eddies up and down, lognormal with the mean variance unchanged: quiet
  // stretches, then a run of hard jolts. Rougher air is patchier.
  var eb := Exp((-vt * dt) / 1200);
  var nb := _gauss;
  _burst := _burst * eb + Sqrt(1 - eb * eb) * nb;
  var a := 0.3 + 0.2 * smoothstep(1, 5, ai.sigmaW);
  var m := Min(Exp(a * _burst - a * a), 3);
  var gf := gusts;
  gf.setAir(ai.sigmaH * m, ai.lenH, ai.sigmaW * m, ai.lenW);
  // the field drifts with the air (the mean wind, not its gusts)
  gf.advance(dt, wind, Max(ai.sigmaH, ai.sigmaW));
  var calm := gf.calm;
  var wk := wake;
  if calm and (wk.Length = 0) then
  begin
    gust := [0.0, 0.0, 0.0];
    gustRot := [0.0, 0.0, 0.0];
    exit;
  end;
  var pr := probes;
  var inv := qConj(rot);
  // the eddies, and any other aircraft's wake vortices
  var g: TVecArray := [];
  for var r in pr do
  begin
    var at := add(pos, qRotate(rot, r));
    var u: TVec;
    if calm then u := [0.0, 0.0, 0.0] else u := gf.at(at, upw);
    if wk.Length > 0 then g.Add(add(u, induced(wk, at))) else g.Add(u);
  end;
  // the wing's probes: the CG and the stations along each half
  var wing := NPROBES - 2;
  var mean: TVec := [0.0, 0.0, 0.0];
  for var i := 0 to wing - 1 do mean := add(mean, g[i]);
  gust := scale(mean, 1 / wing);
  var d: TVecArray := [];
  for var u in g do d.Add(qRotate(inv, sw.math.sub(u, gust)));
  // u(r) - u0 = w_air x r: across the span (x) the vertical gust gives
  // w_z = du_y/dx (fitted along the whole wing, as its lift spreads the
  // gust's push); along the fuselage (z) the vertical gust gives
  // w_x = -du_y/dz and the side gust w_y = du_x/dz.
  var sxy: Float := 0;
  var sxx: Float := 0;
  for var i := 0 to wing - 1 do
  begin
    sxy := sxy + pr[i][0] * d[i][1];
    sxx := sxx + pr[i][0] * pr[i][0];
  end;
  var nose := wing;
  var tail := wing + 1;
  var dz := pr[tail][2] - pr[nose][2];
  var wz := sxy / Max(sxx, 1e-6);
  var wx := -(d[tail][1] - d[nose][1]) / dz;
  var wy := (d[tail][0] - d[nose][0]) / dz;
  gustRot := scale([wx, wy, wz], smoothstep(5, 25, v));
end;

// ---------------------------------------------------------------- reduced damage

procedure TPlane._note(const s: String);
begin
  notes.Add(s);
end;

procedure TPlane._kick(const w: TVec);
begin
  omega := addScaled(omega, w, CbrtF(1100 / JNum(spec.mass)));
end;

function TPlane._trees(world: Variant): Variant;
begin
  var sp := spec;
  if _scan = 0 then
  begin
    _nearTrees := OrElse(world.treesNear(pos, 30 + JNum(sp.b) * 0.5 + vlength(vel) * 0.2), NewArr);
    var keep := NewSet;
    for var i := 0 to ArrLen(_nearTrees) - 1 do keep.add(_nearTrees[i].key);
    var ks := NewArr;
    asm @ks = Array.from((@Self)._struck.keys()); end;
    for var i := 0 to ArrLen(ks) - 1 do
      if not Truthy(keep.has(ks[i])) then _struck.delete(ks[i]);
  end;
  _scan := (_scan + 1) mod 12;
  var v := vlength(vel);
  var ti := 0;
  while ti < ArrLen(_nearTrees) do
  begin
    var tr := _nearTrees[ti];
    var tpos := TVec(tr.pos);
    var tu := normalize(tpos);
    var theight := JNum(tr.height); var tcb := JNum(tr.crownBase);
    var cc := (tcb + theight) * 0.5; var ch := Max((theight - tcb) * 0.5, 0.5);
    // 0 miss, 1 through the foliage, 2 into the trunk or the heart of the crown
    var worst := 0; var at := 5; var core: TVec := []; var hasCore := false;
    for var hi := 0 to ArrLen(sp.hard) - 1 do
    begin
      var r := TVec(sp.hard[hi]);
      var d := sw.math.sub(add(pos, qRotate(rot, r)), tpos);
      var hgt := dot(d, tu);
      if (hgt < -1) or (hgt > theight + 1) then continue;
      var flat := sw.math.sub(d, scale(tu, hgt));
      var rad := vlength(flat);
      var trunk := (rad < JNum(tr.trunkR) + 0.35) and (hgt < cc);
      if trunk and ((hi = 0) or (hi = 5) or (hi = 6)) then
      begin
        core := scale(flat, 1 / Max(rad, 1e-3));
        hasCore := true;
      end;
      var e := Hypot2(rad / Max(JNum(tr.crownR), 0.5), (hgt - cc) / ch);
      var level := 0;
      if trunk or (e < 0.45) then level := 2 else if e < 1 then level := 1;
      if level > worst then
      begin
        worst := level;
        at := hi;
      end;
    end;
    var before := Round(JNum(OrElse(_struck.get(tr.key), 0)));
    if worst <= before then
    begin
      // a trunk still standing stays solid against the fuselage
      if (before = 2) and hasCore then
      begin
        var vn := dot(vel, core);
        if vn < 0 then vel := sw.math.sub(vel, scale(core, vn));
      end;
      ti := ti + 1;
      continue;
    end;
    // energy the trunk soaks up before it snaps, against the share of the aircraft's that goes into it
    var ke := 0.5 * mass * v * v;
    var snapE := 3e5 * Pow(JNum(tr.trunkR) / 0.25, 3) * clamp(theight / 15, 0.6, 1.4);
    var share: Float := 0.03;
    if worst = 2 then
    begin
      if (at = 1) or (at = 2) then share := 0.6 else if (at = 3) or (at = 4) then share := 0.4 else share := 1;
    end;
    var snaps := ke * share > snapE;
    if snaps then
    begin
      _nearTrees.splice(ti, 1);
      ti := ti - 1;
      _struck.delete(tr.key);
      // breaking it costs what it took to break
      var v2 := Max(v * v - (2 * snapE) / mass, 0.36 * v * v);
      vel := scale(vel, Sqrt(v2 / Max(v * v, 1e-6)));
      treeHits.push(tr);
    end else _struck.set(tr.key, worst);
    ti := ti + 1;
    var side := 1;
    if at = 1 then side := 0;
    var sg: Float := 1;
    if side = 0 then sg := -1;
    var r := _rng.f;
    var holdK: Float := 1.7;
    if snaps then holdK := 1;
    if worst = 2 then
    begin
      if (at = 1) or (at = 2) then
      begin
        // a trunk through the outer wing shears it off
        var fr: Float := 0.78;
        if v > 45 then fr := 0.64;
        _breakWing(side, _sta(fr), 'BAUM');
        if snaps then vel := scale(vel, 0.9) else vel := scale(vel, 0.72);
        _kick([0.2 * holdK, -sg * 0.7 * holdK, -sg * 1.5 * holdK]);
      end else if (at = 3) or (at = 4) then
      begin
        _loseTailTop(0.4, 0.45, 'BAUM');
        var es := 1;
        if r < 0.5 then es := 0;
        _loseElevator(es, true, 'BAUM');
        if snaps then vel := scale(vel, 0.92) else vel := scale(vel, 0.8);
        _kick([-0.8 * holdK, 0.6 * holdK, 0.4 * holdK]);
      end else if v < 18 then
      begin
        // rolling slowly into a trunk crumples the nose and stops it dead
        _propStrike('BAUM');
        if snaps then vel := scale(vel, 0.4) else vel := scale(vel, 0.1);
        omega := scale(omega, 0.3);
      end else exit(_impact('tree', tpos));
      continue;
    end;
    // clipped the canopy: it costs speed, throws the aircraft about, and what went through comes out worse
    if not snaps then vel := scale(vel, 1 - 0.08 * CbrtF(1100 / JNum(sp.mass)));
    var kk := Sin(_scan * 2.4);
    _kick([0.25 * kk * Sqrt(holdK), 0.5 * kk * Sqrt(holdK), 0.9 * Cos(_scan * 1.7) * Sqrt(holdK)]);
    var hard := v / 45;
    if (at = 1) or (at = 2) then
    begin
      if side = 0 then _scuff(G_LWING, 0.35) else _scuff(G_RWING, 0.35);
      if r < 0.12 * hard then _breakWing(side, _sta(0.91), 'BAUM')
      else if r < 0.4 * hard then _loseAileron(side, r > 0.2 * hard, 'BAUM');
    end else if (at = 0) or (at = 6) then
    begin
      _scuff(G_ENGINE, 0.4);
      if r < 0.3 * hard then _propStrike('BAUM')
      else if r < 0.6 * hard then _engineHit(0.15, 'BAUM');
    end else if (at = 3) or (at = 4) then
    begin
      _scuff(G_TAIL, 0.35);
      if r < 0.3 * hard then _loseTailTop(0.5, 1, 'BAUM')
      else if r < 0.5 * hard then _loseElevator(_scan mod 2, false, 'BAUM');
    end;
  end;
  result := JNull;
end;

function selRole(const role: String): Variant;
begin
  result := NewObj;
  result.role := role;
end;

function selRoleArg(const role: String; arg: Integer): Variant;
begin
  result := NewObj;
  result.role := role;
  result.arg := arg;
end;

function selGroup(g: Integer): Variant;
begin
  result := NewObj;
  result.group := g;
end;

function selGroupAll(g: Integer): Variant;
begin
  result := NewObj;
  result.groupAll := g;
end;

procedure TPlane._propStrike(const why: String);
begin
  if (JStr(spec.engine.kind) <> EngineKind_Piston) or (dmg.prop <= 0) then exit;
  var spinning := propRate > 40;
  if dmg.prop > 0.75 then
  begin
    _shed(shedReq(selRole('Prop'), TTear.Create([0.0, 1.0, 0.0], JNum(spec.engine.bladeBreakY), -1), [2.0, 4.0, -3.0], 30));
    dmg.prop := 0.5;
    _note('PROPELLER BLADE BROKEN (' + why + ')');
  end;
  if spinning and (dmg.engine > 0) then
  begin
    dmg.engine := 0;
    _note('ENGINE SEIZED');
  end;
end;

function TPlane.birdStrike(s: Variant; birdMass: Float; const name: String): Float;
begin
  var speed := JNum(s.speed);
  var E := 0.5 * birdMass * speed * speed;
  var dm := dmg;
  var big := _scale > 2.5;
  var r := _rng;
  var why := 'VOGELSCHLAG, ' + Variant(name).toUpperCase();
  if E < 150 then exit(E);
  var part := JStr(s.part);
  if part = 'nose' then
  begin
    var holdE: Float := 2500;
    if big then holdE := 25000;
    if (E > 3 * holdE) and (dm.screen < 1) then
    begin
      dm.screen := 1;
      dm.hull := Min(dm.hull + 0.1, 1);
      _note('WINDSCHUTZSCHEIBE DURCHSCHLAGEN (' + why + ')');
    end else if (E > holdE) and (dm.screen < 0.5) then
    begin
      dm.screen := 0.5;
      _note('WINDSCHUTZSCHEIBE GESPRUNGEN (' + why + ')');
    end else _note(why);
    _scuff(G_ENGINE, Min(E / 20000, 0.3));
  end else if part = 'engine' then
  begin
    if isJet(spec) then
    begin
      // ingested: blades bent or shed, the engine runs rough or fails
      if E > 1500 then _engineHit(Min(E / 30000, 1) * r.range(0.6, 1.4), why)
      else _note(why);
    end else if (E > 6000) and (r.f < 0.5) then _propStrike(why)
    else if E > 3000 then _engineHit(0.15, why)
    else _note(why);
  end else
  begin
    // a dent in the leading edge
    var side := Round(JNum(OrElse(s.side, 0)));
    var g := G_TAIL;
    if part = 'wing' then
    begin
      if side = 0 then g := G_LWING else g := G_RWING;
    end;
    _scuff(g, Min(E / 15000, 0.4));
    var lim: Float := 8000;
    if big then lim := 40000;
    if (part = 'wing') and (E > lim) and (dm.flap[side] > 0) and (r.f < 0.3) then _loseFlap(side, why)
    else _note(why);
  end;
  result := E;
end;

procedure TPlane._engineHit(amount: Float; const why: String);
begin
  if dmg.engine <= 0 then exit;
  var was := dmg.engine;
  dmg.engine := Max(dmg.engine - amount, 0);
  if was >= 1 then _note('ENGINE DAMAGED, LOSING OIL (' + why + ')');
end;

procedure TPlane._loseGear(gi: Integer; const why: String);
begin
  if not dmg.gear[gi] then exit;
  _shed(shedReq(selRoleArg('Gear', gi), NONE, [0.0, -1.0, 2.0], 6 / _scale));
  dmg.gear[gi] := false;
  _note(JStr(spec.gear[gi].name) + ' TORN OFF (' + why + ')');
end;

// ---------------------------------------------------------------- breaking things (plane.rs)

procedure TPlane._shed(req: Variant);
begin
  req.before := dmg.clone;
  shed.push(req);
end;

procedure TPlane._scuff(group: Integer; amount: Float);
begin
  dmg.scuff[group] := Min(dmg.scuff[group] + amount, 1);
end;

function TPlane._scale: Float;
begin
  result := JNum(spec.span) / 5.5;
end;

function TPlane._sta(f: Float): Float;
begin
  result := JNum(spec.span) * f;
end;

class function TPlane._lr(side: Integer): String;
begin
  if side = 0 then result := 'LINKE' else result := 'RECHTE';
end;

procedure TPlane._breakWing(side: Integer; station: Float; const why: String);
begin
  _snapWing(side, station, 0.5, why);
end;

procedure TPlane._snapWing(side: Integer; station, rough: Float; const why: String; foldP: Float = 0; upB: Boolean = true);
begin
  // a wing already hanging lets go before it breaks again
  if Truthy(dmg.fold[side].on) then _releaseFold(side, '');
  var k := _scale;
  station := Max(station, 0.3 * k);
  var dm := dmg;
  if station >= dm.wing[side] - 0.05 * k then exit;
  var sp := spec;
  var sg: Float := 1;
  if side = 0 then sg := -1;
  var r := _rng;
  var tz := r.range(-1, 1) * (0.12 + 0.6 * rough) * k;
  var ty := r.range(-1, 1) * (0.04 + 0.22 * rough);
  var jag := (0.04 + 0.26 * rough) * r.range(0.6, 1.25) * Sqrt(k);
  var prev := dm.stump(side);
  var tear := wingBreak(sp, side, station, tz, ty, jag, prev);
  var tip := dm.wing[side];
  var lost := tip - station;
  var tank1 := JNum(sp.tank[1]);
  var tank := (station < tank1) and (tip >= tank1);
  var folds := r.f < foldP;
  var holdN := r.range(500, 2600) * _foldK;
  // (the part that leaves is cut as the wing was before this break)
  var before := dm.clone;
  dm.wing[side] := station;
  dm.wingTear[side] := tear;
  if side = 0 then _scuff(G_LWING, 0.5) else _scuff(G_RWING, 0.5);
  // (on the ground the blow itself does the shoving)
  var gk: Float := 1;
  if onHull or onGround then gk := 0.3;
  var sgk := sg * gk; var lo := lost / k;
  if folds and (lost > 0.7 * k) then
  begin
    dm.fold[side] := foldAt(sp, side, station, tear, prev, tip, upB, holdN);
    // still attached: less of a shove than losing it
    _kick([0.15, -sgk * 0.3 * lo, -sgk * (0.4 + 0.4 * lo)]);
    _note(_lr(side) + ' TRAGFLÄCHE GEKNICKT (' + why + ')');
  end else
  begin
    var g := G_RWING;
    if side = 0 then g := G_LWING;
    var ex := NewObj;
    ex.tear2 := prev; ex.own2 := true; ex.rigid := true;
    var rq := shedReq(selGroupAll(g), tear.flip, [sg * 2.5, 1.5, 2], 5 / k, ex);
    rq.before := before;
    shed.push(rq);
    if station < JNum(sp.aileron[0]) + 0.05 * JNum(sp.span) then dm.aileron[side] := 0;
    // shoved: it rolls toward the stump and yaws into the drag of the break
    _kick([0.3, -sgk * 0.6 * lo, -sgk * (0.8 + 0.9 * lo)]);
    _note(_lr(side) + ' TRAGFLÄCHE ABGERISSEN (' + why + ')');
  end;
  if tank then _note(_lr(side) + ' TANK AUFGERISSEN');
end;

function TPlane._wingKgM: Float;
begin
  result := (24 * RT(0.15 * JNum(spec.mass))) / 170 * RT(5.5 / JNum(spec.span));
end;

function TPlane._foldK: Float;
begin
  var k := _scale;
  result := (_wingKgM / 24) * k * k;
end;

procedure TPlane._releaseFold(side: Integer; const why: String);
begin
  var dm := dmg;
  var f := dm.fold[side];
  if not Truthy(f.on) then exit;
  dm.fold[side] := NO_FOLD;
  var m := foldMat(f);
  var froot := JNum(f.root); var ftip := JNum(f.tip); var frate := JNum(f.rate);
  var cm := xform(m, wingPt(spec, side, (froot + ftip) * 0.5, 0.4, 0));
  var swing := scale(cross(TVec(f.axis), sw.math.sub(cm, TVec(f.pivot))), frate);
  var g := G_RWING;
  if side = 0 then g := G_LWING;
  var ex := NewObj;
  ex.tear2 := f.outer; ex.own2 := true; ex.rigid := true; ex.pre := m;
  _shed(shedReq(selGroupAll(g), asTear(f.tear).flip, add(swing, [0.0, 0.5, 1.5]), (2 + Abs(frate)) / _scale, ex));
  if froot < JNum(spec.aileron[0]) + 0.05 * JNum(spec.span) then dm.aileron[side] := 0;
  if why <> '' then _note(_lr(side) + ' TRAGFLÄCHE LOSGERISSEN (' + why + ')');
end;

procedure TPlane._releaseFolds;
begin
  for var s := 0 to 1 do _releaseFold(s, '');
end;

procedure TPlane._swingFolds(dt: Float; const acc, upw, vb: TVec; rho: Float);
begin
  var sp := spec; var dm := dmg;
  var wk := _foldK; var kgM := _wingKgM;
  for var s := 0 to 1 do
  begin
    var f := dm.fold[s];
    if not Truthy(f.on) then continue;
    var froot := JNum(f.root); var ftip := JNum(f.tip);
    var len := Max(ftip - froot, 0.3);
    var m := kgM * len;
    var inertia := (m * len * len) / 3 + 2 * wk;
    var fm := foldMat(f);
    var ax := TVec(f.axis);
    var cm := xform(fm, wingPt(sp, s, (froot + ftip) * 0.5, 0.4, 0));
    var arm := sw.math.sub(cm, TVec(f.pivot));
    // weight, and the shove of the aircraft's own acceleration, as the part feels them
    var felt := qRotate(qConj(rot), addScaled(acc, upw, 9.81));
    var tG := dot(cross(arm, scale(felt, -m)), ax);
    // the air on it: a plate across its swung upper skin
    var np: TVec := [fm[4], fm[5], fm[6]];
    var area := dm.wingLost(froot) - dm.wingLost(ftip);
    var frate := JNum(f.rate);
    var rel := sw.math.sub(scale(add(vb, cross(omega, cm)), -1), scale(cross(ax, arm), frate));
    var vr := vlength(rel);
    var tA: Float := 0;
    if vr > 0.5 then
    begin
      var aN := ArcSin(clamp(dot(rel, np) / vr, -1, 1));
      var cn := clamp(JNum(sp.clA) * aN + JNum(sp.cl0) * Max(1 - Abs(aN) * 2, 0), -1.2, 1.2);
      var fa := scale(np, 0.5 * rho * vr * vr * area * cn);
      tA := dot(cross(arm, fa), ax);
      // the aircraft feels it through the hinge
      vel := addScaled(vel, qRotate(rot, fa), dt / mass);
      omega := add(omega, scale(divc(cross(cm, fa), TVec(sp.inertia)), dt));
    end;
    // the crumpled skin still springs back a little, and damps the swing
    var w := frate;
    var fang := JNum(f.ang);
    var tS := -350 * wk * fang - 220 * wk * w - 0.5 * rho * 1.2 * 1.4 * w * Abs(w) * Pow(len, 4) / 4 * Sqrt(kgM / 24);
    var tC := _foldTq[s];
    frate := frate + ((tG + tA + tS + tC) / inertia) * dt;
    fang := fang + frate * dt;
    var stress := JNum(f.stress);
    // folded right over (or down against the strut), it stops hard
    if (fang > 2.7) or (fang < -1.75) then
    begin
      fang := clamp(fang, -1.75, 2.7);
      stress := stress + Min(Abs(frate) * 0.04, 0.3);
      frate := frate * -0.2;
    end;
    f.rate := frate;
    f.ang := fang;
    // how hard the skin is worked: steady load past what it holds, every big
    // swing, and crumpled skin in a fast airflow flutters itself apart
    var load := Abs(tG + tA + tC);
    var flog := 0.5 * Pow((0.5 * rho * dot(vb, vb)) / 600, 1.5);
    var fhold := JNum(f.hold);
    // (tearing takes a moment, however hard it is pulled: at least a fifth of a second)
    var over := Min((Max(load - fhold, 0) / fhold) * 4, 5);
    stress := stress + (over + Max(Abs(frate) - 4, 0) * 0.1 + 0.01 + flog) * dt;
    f.stress := stress;
    dm.vibe := dm.vibe + Min(Abs(frate) * 0.05, 1);
    if stress >= 1 then
    begin
      if onHull or onGround then _releaseFold(s, 'BODEN') else _releaseFold(s, 'LUFTSTROM');
    end;
  end;
end;

procedure TPlane._dent(const r, pv, upw: TVec; closing: Float);
begin
  var ls := Max(_scale, 0.3);
  var depth := (closing * closing * ls) / (2 * 30 * 9.81);
  var radius := Min((0.35 + 0.04 * closing) * ls, 0.9 * ls);
  var slide := sw.math.sub(pv, scale(upw, dot(pv, upw)));
  var force := sw.math.sub(upw, scale(normalizeOrZero(slide), 0.4));
  _recordCrumple(r, qRotate(qConj(rot), force), radius, Min(depth, radius * 0.25));
end;

procedure TPlane._recordCrumple(const center, direction: TVec; radius, depth: Float);
begin
  var dm := dmg;
  var oldR := dm.crumple[3]; var oldD := dm.crumpleDir[3];
  var oldC: TVec := [dm.crumple[0], dm.crumple[1], dm.crumple[2]];
  var dir := normalizeOrZero(direction);
  if (oldR > 0) and (vlength(sw.math.sub(center, oldC)) < (oldR + radius) * 0.5) then
  begin
    var combined := Min(oldD + depth, Max(radius, oldR) * 0.25);
    var wOld := Max(oldD, 0.01);
    var c := scale(add(scale(oldC, wOld), scale(center, depth)), 1 / (wOld + depth));
    var od: TVec := [dm.crumpleDir[0], dm.crumpleDir[1], dm.crumpleDir[2]];
    var d := normalizeOrZero(add(scale(od, oldD), scale(dir, depth)));
    dm.crumple := [c[0], c[1], c[2], Max(oldR, radius)];
    dm.crumpleDir := [d[0], d[1], d[2], combined];
  end else if depth >= oldD then
  begin
    dm.crumple := [center[0], center[1], center[2], radius];
    dm.crumpleDir := [dir[0], dir[1], dir[2], Min(depth, radius * 0.25)];
  end;
end;

function TPlane._crumpleOffset(const p: TVec): TVec;
begin
  var x := dmg.crumple[0]; var y := dmg.crumple[1]; var z := dmg.crumple[2]; var radius := dmg.crumple[3];
  var depth := dmg.crumpleDir[3];
  if (radius <= 0.001) or (depth <= 0.001) then exit(p);
  var tt := clamp(1 - Hypot3(p[0] - x, p[1] - y, p[2] - z) / radius, 0, 1);
  var k := depth * tt * tt * (3 - 2 * tt);
  var d := dmg.crumpleDir;
  result := [p[0] + d[0] * k, p[1] + d[1] * k, p[2] + d[2] * k];
end;

procedure TPlane._crackScreen(const why: String);
begin
  if dmg.screen > 0 then exit;
  dmg.screen := 0.5;
  _note('WINDSCHUTZSCHEIBE GESPRUNGEN (' + why + ')');
end;

procedure TPlane._snapTail(z: Float; const why: String);
begin
  var dm := dmg;
  if dm.tail.some then exit;
  var k := _scale;
  var r := _rng;
  var tx := r.range(-0.35, 0.35);
  var ty := r.range(-0.45, 0.45);
  var jg := r.range(0.06, 0.24) * Sqrt(k);
  var tear := tailBreak(spec, z, tx, ty, jg);
  var ex := NewObj;
  ex.rigid := true;
  var kx := r.range(-1, 1);
  _shed(shedReq(selGroup(G_TAIL), tear.flip, [kx, 1.5, 3], 4 / k, ex));
  dm.tail := tear;
  dm.stab := [0.0, 0.0];
  dm.elevator := [0.0, 0.0];
  dm.fin := 0;
  dm.rudder := 0;
  dm.hull := Min(dm.hull + 0.2, 1);
  _kick([0.8, 0.0, 0.0]);
  _note('HECK ABGEBROCHEN (' + why + ')');
end;

function TPlane._tailZ: Float;
begin
  result := _rng.range(JNum(spec.tail.breakZ[0]), JNum(spec.tail.breakZ[1]));
end;

procedure TPlane._loseAileron(side: Integer; hanging: Boolean; const why: String);
begin
  var dm := dmg;
  if (dm.aileron[side] <= 0) or (hanging and (dm.aileron[side] < 1)) then exit;
  if hanging then
  begin
    dm.aileron[side] := 0.5;
    _note(_lr(side) + ' QUERRUDER-SCHARNIER GEBROCHEN (' + why + ')');
    exit;
  end;
  _shed(shedReq(selRoleArg('Aileron', side), NONE, [0.0, 1.0, 3.0], 9 / _scale));
  dm.aileron[side] := 0;
  _note(_lr(side) + 'S QUERRUDER ABGERISSEN (' + why + ')');
end;

procedure TPlane._loseFlap(side: Integer; const why: String);
begin
  var dm := dmg;
  if dm.flap[side] <= 0 then exit;
  _shed(shedReq(selRoleArg('Flap', side), NONE, [0.0, -1.0, 4.0], 8 / _scale));
  dm.flap[side] := 0;
  if side = 0 then _kick([0.0, 0.0, -0.4]) else _kick([0.0, 0.0, 0.4]);
  _note(_lr(side) + ' KLAPPE ABGERISSEN (' + why + ')');
end;

procedure TPlane._loseElevator(side: Integer; withStab: Boolean; const why: String);
begin
  var dm := dmg; var tl := spec.tail;
  var sg: Float := 1;
  if side = 0 then sg := -1;
  if withStab and (dm.stab[side] > 0.5) then
  begin
    var sel := NewObj;
    sel.roles := Arr(['Stab', 'Elevator']);
    _shed(shedReq(sel, TTear.Create([sg, 0.0, 0.0], JNum(tl.stabRoot), -1), [sg * 2, 0.5, 2], 6 / _scale));
    dm.stab[side] := 0;
    dm.elevator[side] := 0;
    _kick([-0.5, 0, sg * 0.3]);
    _note(_lr(side) + ' HÖHENFLOSSE ABGERISSEN (' + why + ')');
  end else if dm.elevator[side] > 0.5 then
  begin
    _shed(shedReq(selRole('Elevator'), TTear.Create([sg, 0.0, 0.0], JNum(tl.elevRoot), -1), [sg, 1, 3], 9 / _scale));
    dm.elevator[side] := 0;
    _note(_lr(side) + 'S HÖHENRUDER ABGERISSEN (' + why + ')');
  end;
end;

procedure TPlane._loseTailTop(rudder, fin: Float; const why: String);
begin
  var dm := dmg; var tl := spec.tail;
  rudder := Min(rudder, dm.rudder);
  fin := Min(fin, dm.fin);
  var spin := 1 / _scale;
  if rudder < dm.rudder - 0.01 then
  begin
    if rudder <= 0 then
    begin
      _shed(shedReq(selRole('Rudder'), NONE, [1.0, 1.0, 3.0], 7 * spin));
      _note('SEITENRUDER ABGERISSEN (' + why + ')');
    end else
    begin
      _shed(shedReq(selRole('Rudder'), TTear.Create([0.0, 1.0, 0.0], JNum(tl.rudderY0) + JNum(tl.rudderH) * rudder, -1), [1.0, 1.5, 3.0], 8 * spin));
      _note('SEITENRUDER BESCHÄDIGT (' + why + ')');
    end;
    dm.rudder := rudder;
  end;
  if fin < dm.fin - 0.01 then
  begin
    _shed(shedReq(selRole('Stab'), TTear.Create([0.0, 1.0, 0.0], JNum(tl.finY0) + JNum(tl.finH) * fin, -1), [1.0, 2.0, 2.0], 6 * spin));
    dm.fin := fin;
    _note('SEITENFLOSSE GEBROCHEN (' + why + ')');
  end;
end;

procedure TPlane._flutterLoss;
begin
  var dm := dmg;
  var r := _rng.f;
  var s := Min(Floor(r * 2), 1);
  if dm.aileron[s] > 0 then _loseAileron(s, r > 0.6, 'FLATTERN')
  else if dm.aileron[1 - s] > 0 then _loseAileron(1 - s, false, 'FLATTERN')
  else if dm.rudder > 0.5 then _loseTailTop(0.45, 1, 'FLATTERN')
  else if dm.elevator[s] > 0.5 then _loseElevator(s, false, 'FLATTERN')
  else if dm.elevator[1 - s] > 0.5 then _loseElevator(1 - s, false, 'FLATTERN')
  else _breakWing(s, _sta(0.78), 'FLATTERN');
end;

function cpt(const r: TVec; const part: String; side: Integer; st: Float): TContactPt;
begin
  result.r := r; result.part := part; result.side := side; result.st := st;
end;

function lerp3(const a, b: TVec; t: Float): TVec;
begin
  result := [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
end;

function TPlane._contacts: TContactPts;
begin
  var s := spec; var d := dmg;
  var out: TContactPts := [];
  var k := _scale;
  if (d.prop > 0) and not isJet(s) then
  begin
    out.Add(cpt(TVec(s.hard[0]), Part_Prop, 0, 0));
    out.Add(cpt(TVec(s.hard[6]), Part_Prop, 0, 0));
  end;
  for var i := 0 to ArrLen(s.contacts) - 1 do
  begin
    var cv := s.contacts[i];
    var r := TVec(cv[0]); var part := JStr(cv[1]);
    var side := Round(JNum(Coalesce(cv[2], 0)));
    // an engine pod goes with the wing it hangs from
    if (part = Part_Pod) and ((Abs(r[0]) > d.wing[side] - 0.3) or Truthy(d.fold[side].on)) then continue;
    out.Add(cpt(r, part, side, 0));
  end;
  var tl := s.tail;
  if d.tail.some then
  begin
    // the stump of the tail cone, a little ahead of the break
    var z := d.tail.d / Max(d.tail.n[2], 0.5) - 0.15 * k;
    var fz := s.fuse(z);
    out.Add(cpt([0, JNum(fz[2]), z], Part_Belly, 0, 0));
    out.Add(cpt([0, JNum(fz[0]), z], Part_Roof, 0, 0));
  end else
  begin
    for var i := 0 to ArrLen(s.tailPts) - 1 do out.Add(cpt(TVec(s.tailPts[i]), Part_Tail, 0, 0));
    if d.fin > 0.05 then
    begin
      out.Add(cpt(lerp3(TVec(tl.finBase), TVec(tl.finTip), d.fin), Part_Fin, 0, 0));
      out.Add(cpt(lerp3(TVec(tl.finBase), TVec(tl.finTip), 0.52 * d.fin), Part_Fin, 0, 0));
    end;
    var stip := TVec(tl.stabTip);
    for var side := 0 to 1 do
      if d.stab[side] > 0.5 then
      begin
        var sx: Float := 1;
        if side = 0 then sx := -1;
        out.Add(cpt([stip[0] * sx, stip[1], stip[2]], Part_Stab, side, 0));
      end;
  end;
  var span := JNum(s.span);
  for var side := 0 to 1 do
  begin
    var b := d.wing[side];
    var at := procedure (st: Float; tip: Boolean)
      begin
        out.Add(cpt(wingPt(s, side, st, 0.35, 1), Part_Wing, side, st));
        out.Add(cpt(wingPt(s, side, st, 0.35, -1), Part_Wing, side, st));
        out.Add(cpt(wingPt(s, side, st, 0, 0), Part_Wing, side, st));
        if tip then out.Add(cpt(wingPt(s, side, st, 0.92, 0), Part_Wing, side, st));
      end;
    for var wi := 0 to ArrLen(s.wingSt) - 1 do
    begin
      var st := JNum(s.wingSt[wi]) * span;
      if st < b - 0.3 * k then at(st, false);
    end;
    if b > 0.4 * k then at(b - 0.08 * k, true);
    // a buckled wing: its tip and middle, where it hangs now
    var f := d.fold[side];
    if Truthy(f.on) then
    begin
      var m := foldMat(f);
      var froot := JNum(f.root); var ftip := JNum(f.tip);
      var sts: TFloatArray := [ftip - 0.08 * k, ftip - 0.08 * k, (froot + ftip) * 0.5, (froot + ftip) * 0.5];
      var sks: TFloatArray := [1, -1, -1, 1];
      for var q := 0 to 3 do out.Add(cpt(xform(m, wingPt(s, side, sts[q], 0.4, sks[q])), Part_Fold, side, 0));
    end;
  end;
  result := out;
end;

function TPlane._impact(const cause_: String; const p: TVec; water: Boolean = false): Variant;
begin
  // anything still hanging off goes too
  _releaseFolds;
  cause := cause_;
  result := NewObj;
  result.crash := true;
  result.cause := cause_;
  result.pos := p;
  result.vel := vel;
  result.water := water;
end;

// ---------------------------------------------------------------- step

// ---------------------------------------------------------------- the helicopter (heli.js)
// A helicopter (port of src/plane/heli.rs): the collective (the throttle
// lever) sets the main rotor's thrust, the cyclic (the stick) tilts the disc
// and with it the fuselage, the pedals work the tail rotor against the main
// rotor's torque. The rotor turns at its governed speed while the engine runs
// and is kept up by the air in an autorotation when it stops (collective
// down). Thrust grows with translational lift past about 15 kt and in ground
// effect within a rotor diameter of the ground; it stands on skids. A
// handling model tuned to a light piston helicopter's published figures, not
// blade element theory. (heli.js and plane.js import each other: in Pascal
// stepRotor is part of sw.plane.)
//
// spec.rotor = { radius (m), rpm, thrust (N at sea level, full collective,
// governed speed), hub, tail (body frame), dragArea (m²), cyclic (rad/s² at
// full stick), pedal (N m), vne (m/s, true) }; the skids are spec.gear's legs.

function heliSmooth(a, b, x: Float): Float;
begin
  var t := Min(Max((x - a) / (b - a), 0), 1);
  result := t * t * (3 - 2 * t);
end;

function heliClamp(x, a, b: Float): Float;
begin
  result := Min(Max(x, a), b);
end;

// [ground - height, water, ground] at q, or null
function heliHeight(world: Variant; const q: TVec): Variant;
begin
  var lla := posToLla(q);
  var gg := world.ground(lla[0], lla[1]);
  if Truthy(gg) then result := Arr([Float(gg.h) - lla[2], Truthy(gg.water), gg.h]) else result := JNull;
end;

// One step of a helicopter (heli.rs step_rotor). Returns an impact (p._impact) when it crashes, else null.
function stepRotor(p: TPlane; dt: Float; c: TControls; world, rs: Variant): Variant;
begin
  var spec := p.spec;
  p.dmg.vibe := 0;
  // the collective: the lever stays where it is put
  if not IsNullish(c.throttleSet) then p.throttle := heliClamp(JNum(c.throttleSet), 0, 1)
  else p.throttle := heliClamp(p.throttle + c.throttle * dt * 0.45, 0, 1);
  var target: TVec := [c.pitch, c.yaw, c.roll];
  p.stick := add(p.stick, scale(sw.math.sub(target, p.stick), Min(dt * 6, 1)));
  var lla := posToLla(p.pos);
  var h := lla[2];
  var upw := normalize(p.pos);
  var rho := density(h);
  var ground := world.ground(lla[0], lla[1]);
  var massKg := p.mass;
  var I := TVec(spec.inertia);
  var radius: Float := rs.radius;
  var w0 := (JNum(rs.rpm) * 2 * PI) / 60;
  // an air start comes with the rotor turning
  if (not p.onGround) and p.running and (p.propRate < 1) then p.propRate := w0;
  // the engine: it fires with the magnetos, fuel and the starter (or the rotor turning it)
  var cranking := (c.starter or (p._autoStart > 0)) and p.sys.powered;
  p.cranking := cranking;
  var turning := (p.propRate > 0.15 * w0) or cranking;
  p.running := p.ignition and (p.fuel > 0) and (p.mixture > 0.08) and turning and (p.dmg.engine > 0) and not p.sys.fail.engine;
  // (the starter stays on until the engine has the rotor turning on its own)
  if p._autoStart > 0 then
  begin
    if p.running and (p.propRate > 0.3 * w0) then p._autoStart := 0 else p._autoStart := p._autoStart - dt;
  end;
  // the rotor's speed: the governor holds it with the engine running; without,
  // the air through the disc keeps it turning in a descent with the collective down
  var airV := sw.math.sub(p.vel, p.wind);
  var vz := dot(airV, upw);
  var w := p.propRate;
  var load := p.throttle;
  var drive: Float := 0;
  if p.running then drive := (w0 * 1.02 - w) * 0.9;
  var windmill: Float := 0;
  if not p.running then windmill := Max(-vz, 0) * 0.55 * (1 - load) - 2 * load;
  var drag := 0.012 * w * (0.4 + load) * RT(rho / RHO0);
  var crk: Float := 0;
  if cranking and not p.running then crk := 3;
  p.propRate := heliClamp(w + (drive + windmill - drag + crk) * dt, 0, w0 * 1.15);
  p.prop := p.prop + p.propRate * dt;
  var rpmK := p.propRate / w0;
  if p.running and (rpmK < 0.9) and (not p.onGround) and not p._lowRpm then
  begin
    p._note('LOW ROTOR RPM');
    p._lowRpm := true;
  end
  else if rpmK > 0.95 then p._lowRpm := false;
  // fuel: about 40 kg an hour in a hover, at full collective a bit more
  var ff0: Float := spec.fuelFlow[0];
  var ff1: Float := spec.fuelFlow[1];
  if p.running then p.fuelFlow := ff0 + (ff1 - ff0) * load else p.fuelFlow := 0;
  p.fuel := Max(p.fuel - p.fuelFlow * dt, 0);
  p.power := load * rpmK;
  p.sys.update(dt, p.running and (rpmK > 0.8), cranking, true);

  // the main rotor's thrust, along the disc tilted by the cyclic
  var gh: Float;
  if Truthy(ground) then gh := ground.h else gh := h - 1000;
  var agl := h - gh;
  var horiz := vlength(sw.math.sub(airV, scale(upw, vz)));
  var tl := 1 + 0.16 * heliSmooth(6, 14, horiz) - 0.1 * heliSmooth(45, 70, horiz);
  var ge := 1 + 0.14 * (1 - heliClamp(agl / (2 * radius), 0, 1));
  var inflow := heliClamp(1 - 0.045 * vz, 0.6, 1.35);
  var rthrust: Float := rs.thrust;
  var thrust := rthrust * Max(load * 1.08 - 0.04, 0) * rpmK * rpmK * RT(rho / RHO0) * tl * ge * inflow;
  // (forward stick tips the disc forward, toward -z; right stick to the right, +x)
  var disc := qMul(qAxisAngle([1.0, 0.0, 0.0], p.stick[0] * 0.1), qAxisAngle([0.0, 0.0, 1.0], -p.stick[2] * 0.09));
  var discUp := qRotate(disc, [0.0, 1.0, 0.0]);
  var inv := qConj(p.rot);
  var forceB := scale(discUp, thrust);
  // the fuselage's drag through the air
  var vb := qRotate(inv, airV);
  var v := vlength(vb);
  forceB := sw.math.sub(forceB, scale(vb, 0.5 * rho * v * JNum(rs.dragArea)));
  // the tail rotor against the torque: the pedals set its thrust
  var rk: Float := 0.15;
  if p.running then rk := 1;
  var torque := rthrust * radius * 0.11 * load * rpmK * rk;
  var pedal := -p.stick[1] * JNum(rs.pedal) * rpmK * rpmK;
  var torqueB: TVec := [0.0, 0.0, 0.0];
  // (the main rotor turns anticlockwise seen from above: the fuselage swings nose right without left pedal)
  torqueB[1] := torqueB[1] + RT(-torque + torque * 0.9 + pedal);
  // the cyclic tilts the disc and the fuselage hangs under it, damped by the rotor
  var auth := rpmK * rpmK * (0.5 + 0.5 * heliClamp(thrust / (massKg * 9.81), 0, 1.5));
  var cyc: Float := rs.cyclic;
  torqueB[0] := torqueB[0] + I[0] * (p.stick[0] * cyc * auth - p.omega[0] * 2.2);
  torqueB[2] := torqueB[2] + I[2] * (-p.stick[2] * cyc * 1.1 * auth - p.omega[2] * 2.6);
  // (moving sideways, the tail swings the nose round into the way it is going)
  var side: Float := 0;
  if v > 15 then side := (vb[0] / v) * 0.8 * Min(v / 40, 1.5);
  torqueB[1] := torqueB[1] + I[1] * (-p.omega[1] * 1.6 - side);
  // a light stability augmentation: tipped over, it eases back toward level
  var upB := qRotate(inv, upw);
  torqueB[0] := torqueB[0] + I[0] * RT(upB[2] * 0.6);
  torqueB[2] := torqueB[2] + I[2] * RT(-upB[0] * 0.5);
  var g: Float := 9.81;
  var forceW := add(sw.math.sub(qRotate(p.rot, forceB), scale(upw, massKg * g)), scale(p.gust, massKg * 0.05));
  // the skids: four points with a spring and damper and the friction of steel on
  // the ground; too hard, too far over, or the blades in the ground: a crash
  p.onGround := false;
  if Truthy(ground) and (h - gh < radius * 2 + 10) and (p.t > 1.5) then
  begin
    // the blade tips and the tail rotor
    for var k := 0 to 7 do
    begin
      var a := (2 * PI * k) / 8;
      var tip := add(TVec(rs.hub), qRotate(disc, [Cos(a) * radius, 0.0, Sin(a) * radius]));
      var q := add(p.pos, qRotate(p.rot, tip));
      var hh := heliHeight(world, q);
      if Truthy(hh) and (Float(hh[0]) > 0) and (rpmK > 0.2) then
      begin
        p._note('ROTOR STRIKE');
        exit(p._impact('rotor strike', q, Truthy(hh[1])));
      end;
    end;
    var qt := add(p.pos, qRotate(p.rot, TVec(rs.tail)));
    var ht := heliHeight(world, qt);
    if Truthy(ht) and (Float(ht[0]) > 0) and (rpmK > 0.2) then
    begin
      p._note('TAIL ROTOR STRIKE');
      exit(p._impact('tail rotor strike', qt, Truthy(ht[1])));
    end;
    var ks := (massKg * 9.81) / 4 / 0.05;
    var cs := massKg * 2;
    for var li := 0 to ArrLen(spec.gear) - 1 do
    begin
      var rb := TVec(spec.gear[li].at);
      var ql := add(p.pos, qRotate(p.rot, rb));
      var hl := heliHeight(world, ql);
      if (not Truthy(hl)) or (Float(hl[0]) <= 0) then continue;
      var pen: Float := hl[0];
      var water := Truthy(hl[1]);
      var pv := add(p.vel, qRotate(p.rot, cross(p.omega, rb)));
      var vn := dot(pv, upw);
      if (vn < -3.8) or water or (upB[1] < 0.72) then
      begin
        var why := 'hard landing';
        if water then why := 'water' else if upB[1] < 0.72 then why := 'rolled over';
        exit(p._impact(why, ql, water));
      end;
      p.onGround := true;
      var nf := Max(pen * ks - vn * cs, 0);
      var tang := sw.math.sub(pv, scale(upw, vn));
      var mu: Float := 0.45;
      if p.parkingBrake or c.brake then mu := 0.7;
      var f := sw.math.sub(scale(upw, nf), scale(normalizeOrZero(tang), Min(mu * nf, vlength(tang) * cs)));
      forceW := add(forceW, f);
      var tb := cross(rb, qRotate(inv, f));
      torqueB[0] := torqueB[0] + tb[0];
      torqueB[1] := torqueB[1] + tb[1];
      torqueB[2] := torqueB[2] + tb[2];
    end;
  end;
  // settled on the skids, it stays put
  if p.onGround and (p.throttle < 0.3) then p.omega := scale(p.omega, 0.9);
  // the motion
  var acc := scale(forceW, 1 / massKg);
  p.sf := qRotate(inv, add(acc, scale(upw, g)));
  p.gLoad := p.sf[1] / 9.81;
  p.vel := add(p.vel, scale(acc, dt));
  p.pos := add(p.pos, scale(p.vel, dt));
  var Iw: TVec := [I[0] * p.omega[0], I[1] * p.omega[1], I[2] * p.omega[2]];
  var gyro := cross(p.omega, Iw);
  p.omega := add(p.omega, [((torqueB[0] - gyro[0]) / I[0]) * dt, ((torqueB[1] - gyro[1]) / I[1]) * dt, ((torqueB[2] - gyro[2]) / I[2]) * dt]);
  var om := vlength(p.omega);
  if om > 3 then p.omega := scale(p.omega, 3 / om);
  p.rot := qNormalize(qMul(p.rot, qScaledAxis(scale(p.omega, dt))));
  p.alpha := ArcTan2(-vb[1], -Min(vb[2], -0.1));
  p.dmg.vibe := p.dmg.vibe + RT(Abs(1 - rpmK) * 0.6 + heliSmooth(60, 75, horiz) * 0.5);
  if (horiz > JNum(rs.vne) * 1.15) and not p.onGround then
  begin
    if not p._rbs then p._note('RETREATING BLADE STALL');
    p._rbs := true;
    p.omega := add(p.omega, [0.0, 0.0, 0.4 * dt]);
  end
  else p._rbs := false;
  result := JNull;
end;

function TPlane.step(dt: Float; c: TControls; world: Variant): Variant;
begin
  if (not IsFiniteJS(dt)) or (dt <= 0) then exit(JNull);
  var snap := _snapshot;
  var from := pos;
  var imp := _stepInner(dt, c, world);
  if not _isFinite then
  begin
    _restore(snap);
    exit(JNull);
  end;
  // what stands in the air (wind turbines): world.obstacle(from, to, radius) -> where it hit, or null
  if (not (Truthy(imp) and Truthy(imp.crash))) and (not hold) and Truthy(world.obstacle) then
  begin
    var hp := world.obstacle(from, pos, Max(JNum(spec.b) * 0.35, 1.5));
    if Truthy(hp) then exit(_impact('turbine', TVec(hp)));
  end;
  result := imp;
end;

function TPlane._snapshot: TPlaneSnap;
begin
  result.pos := pos; result.vel := vel; result.rot := rot; result.head := head; result.sf := sf; result.stick := stick;
  result.throttle := throttle; result.flaps := flaps; result.slats := slats; result.gear := gear; result.canopy := canopy;
  result.fuel := fuel; result.power := power; result.propRate := propRate; result.gLoad := gLoad; result.alpha := alpha;
  result.trim := trim;
  result.compress := compress.Copy(0, compress.Length);
  result.wheelRot := wheelRot.Copy(0, wheelRot.Length);
  result.wheelSpin := wheelSpin.Copy(0, wheelSpin.Length);
end;

procedure TPlane._restore(const s: TPlaneSnap);
begin
  pos := s.pos; vel := s.vel; rot := s.rot; head := s.head; sf := s.sf; stick := s.stick;
  throttle := s.throttle; flaps := s.flaps; slats := s.slats; gear := s.gear; canopy := s.canopy;
  fuel := s.fuel; power := s.power; propRate := s.propRate; gLoad := s.gLoad; alpha := s.alpha; trim := s.trim;
  compress := s.compress; wheelRot := s.wheelRot; wheelSpin := s.wheelSpin;
  omega := [0.0, 0.0, 0.0];
  _headV := [0.0, 0.0, 0.0];
end;

function TPlane._isFinite: Boolean;
begin
  var sc: TFloatArray := [throttle, flaps, slats, gear, canopy, fuel, power, propRate, gLoad, alpha, trim];
  result := finite3(pos) and finite3(vel) and finite3(omega) and finite3(head) and finite3(_headV) and finite3(sf) and finite3(stick)
    and allFinite(rot) and allFinite(sc) and allFinite(compress) and allFinite(wheelRot) and allFinite(wheelSpin);
end;

type
  THit = record
    ok: Boolean;
    pen: Float;
    water: Boolean;
    nrm: TVec;
    building: Boolean;
  end;

function TPlane._stepInner(dt: Float; c: TControls; world: Variant): Variant;
begin
  var sp := spec;
  var hd := sp.handling;
  var pe := sp.engine;
  var peKind := JStr(pe.kind);
  var massKg := mass;
  t := t + dt;
  if hold then
  begin
    vel := [0.0, 0.0, 0.0];
    omega := [0.0, 0.0, 0.0];
    var idle: Float := 0;
    if running then idle := 65;
    propRate := propRate + (idle - propRate) * Min(dt * 2, 1);
    prop := prop + dt * propRate;
    exit(JNull);
  end;
  dmg.vibe := 0;
  for var i := 0 to 3 do _cool[i] := _cool[i] - dt;
  // a helicopter flies on its rotor (heli.js), not the wing
  if Truthy(sp.rotor) then
  begin
    _turbulence(dt, vlength(sw.math.sub(vel, wind)), normalize(pos));
    exit(stepRotor(Self, dt, c, world, sp.rotor));
  end;
  if not IsNullish(c.throttleSet) then throttle := clamp(JNum(c.throttleSet), 0, 1)
  else throttle := clamp(throttle + c.throttle * dt * 0.6, 0, 1);
  // ice on the wings, the pitot and in the carburettor
  var heat := O(['pitot', pitotHeat, 'antiIce', antiIce, 'carb', carbHeat]);
  ice.step(dt, iceEnv, heat, vlength(airspeed), peKind = EngineKind_Piston, throttle, not onGround);
  // Control surfaces do not snap.
  var tgtStick: TVec := [c.pitch, c.yaw, c.roll];
  stick := addScaled(stick, sw.math.sub(tgtStick, stick), Min(dt * 7, 1));
  // Flaps on an electric motor, gear on a pump (the C172's need the bus);
  // the squat switch keeps the gear down while there is weight on the wheels.
  var actuatorPower := (JNum(sp.id) <> 0) or sys.powered;
  var flapTarget := flapFrac(sp, flapSet);
  var flapRate := JNum(sp.flapRate);
  if actuatorPower then flaps := flaps + clamp(flapTarget - flaps, -flapRate * dt, flapRate * dt);
  toeBrake := [_brakePressure(c, -1), _brakePressure(c, 1)];
  if running then engineHours := engineHours + dt / 3600;
  var slatTarget: Float := 0;
  if (JNum(sp.slatsAt) > 0) and (flapSet >= JNum(sp.slatsAt)) then slatTarget := 1;
  slats := slats + clamp(slatTarget - slats, -dt * 0.12, dt * 0.12);
  if (not gearDown) and onGround then gearDown := true;
  var gearRate := JNum(sp.gearRate);
  if gearRate <= 0 then
  begin
    gear := 1;
    gearDown := true;
  end;
  if actuatorPower then
  begin
    if gearDown then gear := clamp(gear + gearRate * dt, 0, 1) else gear := clamp(gear + -gearRate * dt, 0, 1);
  end;
  if canopyOpen then canopy := clamp(canopy + 0.5 * dt, 0, 1) else canopy := clamp(canopy + -0.5 * dt, 0, 1);

  var lla := posToLla(pos);
  var lat := lla[0]; var lon := lla[1]; var h := lla[2];
  var upw := normalize(pos);
  var rho := density(h);
  var ground: Variant := JNull;
  if Truthy(world) and Truthy(world.ground) then ground := world.ground(lat, lon);
  var hasGround := Truthy(ground);
  var groundH: Float := 0;
  if hasGround then groundH := JNum(ground.h);
  var vAir := vlength(sw.math.sub(vel, wind));
  _turbulence(dt, vAir, upw);
  var rotInv := qConj(rot);
  var vb := qRotate(rotInv, airspeed);
  var v := vlength(vb);
  var machN := v / soundSpeed(h);
  var forceB: TVec := [0.0, 0.0, 0.0];
  var wdot: TVec := [0.0, 0.0, 0.0];
  var q := 0.5 * rho * v * v;

  // Spoilers (none on the 172; kept for the shape of the model).
  var spCd := JNum(sp.spoilerCd);
  var groundSpoil := onGround and (throttle < 0.08) and (vlength(vel) > 15) and (spCd > 0);
  var spTarget := speedbrake;
  if groundSpoil then spTarget := 1;
  spoilers := spoilers + clamp(spTarget - spoilers, -dt * 0.8, dt * 0.8);

  // What is left to fly with.
  var dm := dmg;
  var lost: TVec := [dm.wingLost(dm.wing[0]), dm.wingLost(dm.wing[1])];
  var wingArea := JNum(sp.wingArea);
  var area := Max(wingArea - lost[0] - lost[1], wingArea * 0.25);
  var ail: TVec := [dm.aileron[0] * dm.aileronFrac(dm.wing[0]), dm.aileron[1] * dm.aileronFrac(dm.wing[1])];
  // (a hanging aileron does nothing for you)
  var rollAuth: Float := 0;
  for var x in ail do
    if (x < 0.99) and (x > 0) then rollAuth := rollAuth + 0 else rollAuth := rollAuth + x;
  rollAuth := rollAuth * 0.5;
  var flapEff := (dm.flap[0] + dm.flap[1]) * 0.5;
  var el := (dm.elevator[0] * dm.stab[0] + dm.elevator[1] * dm.stab[1]) * 0.5;
  var st := (dm.stab[0] + dm.stab[1]) * 0.5;
  var finK := dm.fin * 0.6 + dm.rudder * 0.4;
  var rud := dm.rudder;
  var kScale := _scale;
  var span := JNum(sp.span);
  var inert := TVec(sp.inertia);

  var qRef := JNum(hd.qRef);
  if v > 0.5 then
  begin
    var vh := scale(vb, 1 / v);
    var al := ArcTan2(-vb[1], -vb[2]);
    var beta := ArcSin(clamp(vb[0] / v, -1, 1));
    alpha := al;
    var flapCl := JNum(sp.flapCl) * flaps * flapEff;
    var stallA := stallAlpha;
    var stall := stallAmount(stallA, al);
    stalled := (stall > 0.5) and (v > 8);
    // Ground effect: within a span of the ground, less induced drag and a little more lift.
    var ge: Float := 1;
    if hasGround and ((not onGround) or (v > 5)) then
    begin
      var r := 16 * RT(Max(h - groundH - 0.5, 0.2) / JNum(sp.b));
      ge := (r * r) / (1 + r * r);
    end;
    var lc := liftDrag(sp, al, beta, flapCl, stall, flaps, gear, spoilers, ge);
    var cl := lc[0]; var cd := lc[1];
    // ice spoils the leading edges: less lift, more drag
    cl := cl * ice.liftK;
    cd := cd + ice.dragAdd;
    // ragged stumps and missing fairings all drag
    var rag := (span - dm.wing[0] + RT(span - dm.wing[1])) / kScale;
    var scr: Float := 0;
    if dm.screen >= 1 then scr := 0.008;
    cd := cd + RT(0.03 * canopy + scr + _waveCd(machN) + 0.02 * rag + 0.03 * (1 - st) + 0.01 * (1 - rud));
    // Buffet before the stall.
    dm.vibe := dm.vibe + smoothstep(stallA - 0.07, stallA + 0.03, Abs(al)) * (1 - 0.5 * stall) * 0.9 * Min(q / (qRef * 0.7), 1);
    var mmo := JNum(sp.mmo);
    if JNum(sp.mcrit) > 0 then dm.vibe := dm.vibe + smoothstep(mmo - 0.02, mmo + 0.05, machN) * 0.8;
    var liftDir := normalizeOrZero(cross([1.0, 0.0, 0.0], vh));
    forceB := add(forceB, add(sw.math.sub(scale(liftDir, q * area * cl), scale(vh, q * area * cd)), [-0.9 * beta * q * wingArea, 0, 0]));

    // Angular accelerations scaled by dynamic pressure; damping grows with airspeed.
    var a := clamp(q / qRef, 0, JNum(hd.aMax));
    var ad := clamp((a * JNum(hd.dampV)) / Max(v, 20), JNum(hd.adMin), JNum(hd.adMax));
    var om := sw.math.sub(omega, gustRot);
    // Auto-trim: while the pilot works the stick, the trim winds to the 1 g angle of attack.
    var level := Max(dot(up, upw), 0);
    var cl0 := JNum(sp.cl0); var clA := JNum(sp.clA);
    var alpha1g := clamp(((massKg * 9.81 * level) / Max(q * area, 1) - cl0 - flapCl + JNum(sp.spoilerCl) * spoilers) / clA, -0.05, JNum(sp.alphaTrim));
    // (without an elevator the trim stays where it was)
    if (el > 0.05) and (Abs(stick[0]) > 0.06) then trim := trim + (alpha1g - trim) * Min(dt * 0.5, 1);
    // Balance: aft CG lighter and quicker, forward CG stiff and heavy.
    var shift := cg - JNum(sp.cg[0]);
    var margin := 0.15 - shift;
    var cgStiff := clamp(0.4 + (0.6 * margin) / 0.15, 0.15, 1.8);
    var cgAuth := clamp(1 + 1.5 * shift, 0.5, 1.4);
    var cgSens := Min(1 / cgStiff, 2.5);
    var alphaCmd := trim + stick[0] * JNum(hd.alphaCtl) * el * cgAuth * cgSens;
    var fbwG := JNum(sp.fbwG);
    if fbwG > 0 then
    begin
      var alphaFor := function (g: Float): Float
        begin
          result := ((g * massKg * 9.81) / Max(q * area, 1) - cl0 - flapCl) / clA;
        end;
      alphaCmd := clamp(alphaCmd, alphaFor(-0.4 * fbwG), alphaFor(fbwG));
    end;
    // pitch stiffness comes from the tailplane; without one the nose wanders off
    var stiff := (JNum(hd.pitchK) * st - JNum(Coalesce(hd.pitchKLost, 2)) * (1 - st)) * cgStiff;
    // (with the air coming from behind, nothing turns it to an angle of attack)
    var ahead := smoothstep(-0.1, 0.4, -vh[2]);
    wdot[0] := a * (stiff * (alphaCmd - al) * ahead + stick[0] * JNum(hd.pitchCtl) * el * cgAuth) - JNum(hd.pitchD) * ad * (0.3 + 0.7 * st) * om[0];
    // Roll damping fades in a stall and past it turns round.
    var rollDamp := Max(1 - 1.5 * stall, -0.35);
    var rollClean := JNum(hd.rollClean);
    var clean := rollClean + (1 - rollClean) * smoothstep(0, 0.1, flaps);
    var rollCtl := JNum(hd.rollCtl);
    wdot[2] := a * (-rollCtl * clean * stick[2] * rollAuth - JNum(hd.rollBeta) * beta * ahead) - JNum(hd.rollD) * ad * rollDamp * om[2];
    var yawCtl := JNum(hd.yawCtl);
    wdot[1] := a * (-yawCtl * stick[1] * rud - JNum(hd.yawBeta) * beta * ahead * finK) - JNum(hd.yawD) * ad * (0.25 + 0.75 * finK) * om[1];
    // Dihedral.
    wdot[2] := wdot[2] - a * JNum(hd.dihedral) * dot(right, upw) * Max(dot(up, upw), 0);
    // Adverse yaw.
    wdot[1] := wdot[1] + a * JNum(hd.adverse) * stick[2] * rollAuth * clamp(cl, 0, 1.6);
    // A stalled wing drops the nose, and one wing goes first.
    var flow := smoothstep(0.02, 0.1, a);
    wdot[0] := wdot[0] - stall * flow * JNum(hd.stallPitch) * MathSign(al);
    var gs := _gauss;
    _drop := clamp(_drop + (gs * 1.2 - _drop * 0.4) * dt, -1, 1);
    wdot[2] := wdot[2] + stall * flow * Max(a, 0.25) * (JNum(hd.stallDrop) * _drop + JNum(hd.stallYaw) * om[1]);
    // A wing that ends short of the tip lifts less than its opposite: it
    // drops, and the drag of its ragged end pulls the nose round.
    var arm0 := (dm.wing[0] + span) * 0.5; var arm1 := (dm.wing[1] + span) * 0.5;
    wdot[2] := wdot[2] + ((lost[0] * arm0 - lost[1] * arm1) * q * (Max(cl, 0.05) + 0.1) * 0.6) / inert[2];
    wdot[1] := wdot[1] - ((lost[1] * arm1 - lost[0] * arm0) * q * 0.06) / inert[1];
    // one flap gone with the other out: the lift is lopsided
    wdot[2] := wdot[2] + ((dm.flap[1] - dm.flap[0]) * flaps * q * wingArea * 0.275 * 1.8 * kScale * 0.35) / inert[2];
    // a hanging aileron droops (lifting that wing) and flaps about
    for var s2 := 0 to 1 do
      if (dm.aileron[s2] > 0) and (dm.aileron[s2] < 1) then
      begin
        var sgn2: Float := 1;
        if s2 = 0 then sgn2 := -1;
        wdot[2] := wdot[2] + sgn2 * a * (0.45 + 0.35 * Sin(t * 23 + s2)) * rollCtl / 4;
        dm.vibe := dm.vibe + 0.12 * a;
      end;
  end;

  // The engine. A damaged one loses power and fails; a snapped blade shakes it.
  if (dm.engine < 1) and (dm.engine > 0) then
  begin
    dm.engine := Max(dm.engine - dt * (0.002 + 0.01 * (1 - dm.engine)), 0);
    if dm.engine <= 0 then _note('ENGINE FAILED');
  end;
  var eng := Pow(dm.engine, 0.6);
  _charge := _charge + (throttle - _charge) * Min(dt * 4, 1);
  var ff := sp.fuelFlow;
  var ff0 := JNum(ff[0]); var ff1 := JNum(ff[1]); var ff2 := JNum(ff[2]);
  if peKind = EngineKind_Piston then
  begin
    var propK: Float := 0;
    if dm.prop > 0.75 then propK := 1 else if dm.prop > 0.25 then propK := 0.45;
    var w := Max(propRate, 0);
    var vAx := Max(-vb[2], 0);
    var propE := ObjAssign(NewObj, pe);
    if (JNum(sp.id) = 0) and running and (propeller < 0.999) then
    begin
      // Coarsening the blades increases their load, governing the selected RPM.
      var tgt := ((1800 + 900 * propeller) * TAU) / 60;
      _propCoarse := clamp(_propCoarse + (w - tgt) * dt * 0.08, 0, 2);
    end else _propCoarse := Max(_propCoarse - dt * 2, 0);
    propE.cp0 := JNum(propE.cp0) * (1 + _propCoarse);
    propE.ct0 := JNum(propE.ct0) * (1 + 0.3 * _propCoarse);
    propE.jT := JNum(propE.jT) * (1 + 0.2 * _propCoarse);
    propE.jP := JNum(propE.jP) * (1 + 0.2 * _propCoarse);
    var pl := propLoad(propE, w, vAx, rho, propK);
    var thr := pl[0]; var qProp := pl[1];
    // It fires with the mags on, fuel, a mixture that burns and the crank turning.
    var crankingL := (c.starter or (_autoStart > 0)) and sys.powered;
    cranking := crankingL;
    running := ignition and (fuelSelector <> FS_OFF) and (fuel > 0) and (mixture > 0.08) and (w > 8) and (eng > 0) and not sys.fail.engine;
    var mix := smoothstep(0.08, 0.45, mixture);
    var qEng: Float := 0;
    if running then qEng := engineTorque(pe, _charge, rho, c.boost, eng) * mix * ice.engineK(carbHeat);
    if crankingL then qEng := qEng + 120 * Max(1 - w / 25, 0);
    if _autoStart > 0 then
    begin
      if running and (w > 50) then _autoStart := 0 else _autoStart := _autoStart - dt;
    end;
    var drive := qEng - qProp;
    if propK <= 0 then
      propRate := propRate + (0 - propRate) * Min(dt * 2, 1)
    else if (w > 1) or (drive > 40) then
    begin
      // Compression drag of an engine that is not firing.
      var comp: Float := 0;
      if not running then comp := 40 * clamp(1 - w / 90, 0, 1);
      propRate := Max(w + ((drive - friction(pe, w) - comp) / JNum(pe.propI)) * dt, 0);
    end else
      propRate := 0;
    power := Max(((qEng - friction(pe, w)) * w) / JNum(pe.power), 0);
    if running then
    begin
      var bst: Float := 0;
      if c.boost then bst := ff2 - ff1;
      fuelFlow := (ff0 + (ff1 - ff0) * Min(power, 1) + bst) * (0.7 + 0.3 * mixture);
    end else fuelFlow := 0;
    if dm.prop <= 0.25 then thr := 0;
    forceB := addScaled(forceB, NEG_Z, thr);
    // Torque rolls it left, the slipstream and P-factor yaw it left at low speed.
    if v > 2 then
    begin
      var slow := Max(1 - v / 60, 0);
      var tk := Max(thr, 0) / JNum(pe.staticThrust);
      wdot[1] := wdot[1] + tk * slow * (0.22 + 0.25 * Max(alpha, 0));
      var gk: Float := 1;
      if onGround then gk := 0.3;
      wdot[2] := wdot[2] + tk * slow * 0.12 * gk;
      // Taxiing slowly, the propwash adds to the rudder's authority.
      var propD := JNum(pe.propD);
      var disc := (PI / 4) * propD * propD;
      if onGround and (disc > 0.01) then
      begin
        var qWash := Max(thr, 0) / disc;
        var fade := 1 - smoothstep(10, 30, v);
        wdot[1] := wdot[1] + fade * Min((0.45 * qWash) / qRef, 1) * (-JNum(hd.yawCtl) * stick[1]);
      end;
    end;
    if (dm.prop > 0.25) and (dm.prop < 0.75) then
    begin
      var spin := propRate / 250;
      dm.vibe := dm.vibe + spin * 1.4;
      if dm.engine > 0 then dm.engine := Max(dm.engine - dt * 0.06 * spin, 0);
    end;
  end else if peKind = EngineKind_Fan then
  begin
    var fe := pe;
    var idle := JNum(fe.idle);
    // Reversers: only with weight on the wheels and the thrust levers
    // closed; deployed, the fans spool up to reverse thrust.
    var revWant := c.reverse and onGround and (throttle < 0.05);
    var rate := dt / JNum(fe.reverserTime);
    if revWant then reverser := clamp(reverser + rate, 0, 1) else reverser := clamp(reverser + -rate, 0, 1);
    var reversing := revWant and (reverser > 0.95);
    // Starting: the starter turns the core up; past light-off, with the fuel
    // controls at RUN, it lights and runs itself up to idle.
    var canRun := ignition and (fuel > 0) and (eng > 0) and not sys.fail.engine;
    if not canRun then running := false
    else if (not running) and (n1 > 0.4 * idle) then running := true;
    if _autoStart > 0 then
    begin
      _autoStart := _autoStart - dt;
      starterOn := true;
    end;
    if running and (n1 > 0.95 * idle) then
    begin
      starterOn := false;
      _autoStart := 0;
    end;
    cranking := (not running) and (starterOn or c.starter) and sys.powered;
    var tgtN1: Float;
    if reversing then tgtN1 := 0.84 else tgtN1 := n1Target(fe, throttle);
    tgtN1 := Min(tgtN1, idle + (1 - idle) * eng);
    if not running then
    begin
      // Not burning: windmilling in the airflow, or turned by the starter.
      if (starterOn or c.starter) and sys.powered then tgtN1 := 0.5 * idle
      else tgtN1 := Min(0.02 + v / 900, idle * 0.8);
    end;
    var kr: Float;
    if tgtN1 > n1 then kr := JNum(fe.spoolUp) * (0.3 + 0.7 * n1) else kr := JNum(fe.spoolDown);
    n1 := n1 + (tgtN1 - n1) * Min(dt * kr, 1);
    propRate := (n1 * JNum(fe.n1Rpm) * TAU) / 60;
    var fboost := JNum(fe.boost);
    var bk: Float := 1;
    if c.boost then bk := fboost;
    var thr := fanThrust(fe, n1, Max(v, 0), h) * bk;
    // An afterburner (not an airliner's take-off bump) lights a moment after it is asked for.
    var lit := c.boost and (fboost > 1.2) and (dm.engine > 0) and (n1 > idle * 0.9);
    var litV: Float := 0; var litK: Float := 8;
    if lit then begin litV := 1; litK := 5; end;
    burner := burner + (litV - burner) * Min(dt * litK, 1);
    power := thr / (JNum(fe.n) * JNum(fe.thrust));
    // The burn follows the thrust made: idle to full rated thrust, then the afterburners.
    var dry := clamp(power / bk, 0, 1.2);
    if running then fuelFlow := ff0 + (ff1 - ff0) * dry + (ff2 - ff1) * burner else fuelFlow := 0;
    thr := thr * (1 - reverser * (1 + JNum(fe.reverse)));
    forceB := addScaled(forceB, NEG_Z, thr);
  end; // omitted: Engine::Rocket
  prop := prop + dt * propRate;
  fuel := Max(fuel - fuelFlow * dt, 0);
  if sys.fail.fuelLeak then fuel := Max(fuel - ff1 * 0.4 * dt, 0);
  // The electrics: the alternator charging above ~900 rpm, the starter drawing.
  var charging: Boolean;
  if peKind = EngineKind_Fan then charging := running and (n1 > 0.8 * JNum(pe.idle))
  else charging := running and (propRate > 95);
  var crankingNow := (not running) and (c.starter or (_autoStart > 0) or starterOn);
  sys.update(dt, charging, crankingNow, true);

  // a pushback tug holds the speed it is set to, backwards (body +z is aft)
  if not IsNullish(tow) then
  begin
    var vzb := qRotate(qConj(rot), vel)[2];
    forceB := add(forceB, [0.0, 0.0, clamp(massKg * 1.5 * (JNum(tow) - vzb), -0.25 * massKg * 9.81, 0.25 * massKg * 9.81)]);
  end;
  // Ground contact.
  var forceW := addScaled(qRotate(rot, forceB), upw, -massKg * 9.81);
  var torqueB: TVec := [0.0, 0.0, 0.0];
  onGround := false;
  var reach := 60 + 2 * JNum(sp.b);
  // Nothing is solid for the first moments after a spawn.
  var close := (t > 1.5) and hasGround and (h - groundH < reach);
  var skidding := false;
  // trees: foliage scrapes and tears things off, a trunk through the nose is the end
  if (t > 1.5) and hasGround and (h - groundH < 60) and Truthy(world.treesNear) then
  begin
    var imp := _trees(world);
    if Truthy(imp) then exit(imp);
  end;
  var nGear := ArrLen(sp.gear);
  if close then
  begin
    var hit := function (const p: TVec): THit
      begin
        var pl := posToLla(p);
        var la := pl[0]; var lo := pl[1]; var ph := pl[2];
        result.ok := false;
        var g := world.ground(la, lo);
        if not Truthy(g) then exit;
        result.ok := true;
        // a building: its roof is the ground, its walls a wall
        var b: Variant := JNull;
        if Truthy(world.building) then b := world.building(la, lo);
        if Truthy(b) and (ph < JNum(b.top)) and (ph > JNum(b.base) - 3) then
        begin
          result.pen := JNum(b.top) - ph;
          result.water := false;
          result.nrm := upw;
          result.building := true;
          exit;
        end;
        result.building := false;
        result.pen := JNum(g.h) - ph;
        result.water := Truthy(g.water);
        if (result.pen > 0) and (not Truthy(g.water)) and Truthy(world.groundNormal) then result.nrm := TVec(world.groundNormal(la, lo))
        else result.nrm := upw;
      end;
    // Every point of the airframe that can touch the ground.
    var ks := _scale;
    var upRight := dot(up, upw) > 0;
    for var pt in _contacts do
    begin
      var part := pt.part;
      // (a dent moves the skin in: what is crushed no longer sticks out)
      var r: TVec;
      if part = Part_Fold then r := pt.r else r := _crumpleOffset(pt.r);
      if (part = Part_Prop) and (dm.prop <= 0) then continue;
      var p := add(pos, qRotate(rot, r));
      var hr := hit(p);
      if not hr.ok then continue;
      var pen := hr.pen;
      var water := hr.water; var nrm := hr.nrm;
      if hr.building and (pen > 1) then
      begin
        // into the side of a building: all of the speed goes into it
        var spd := vlength(vel);
        if part = Part_Wing then
        begin
          if (pt.st < _sta(0.33)) and (spd > 28) then exit(_impact('building', p));
          if _cool[pt.side] <= 0 then
          begin
            var r1 := _rng.range(0.1, 0.6);
            var r2 := _rng.f;
            var into := (r1 + Min(spd / 30, 2) * r2) * ks;
            var rough := _rng.range(0, 0.5);
            var fp: Float := 0.1;
            if spd < 25 then fp := 0.35;
            var upB := _rng.f < 0.5;
            _snapWing(pt.side, pt.st - into, rough, 'GEBÄUDE', fp, upB);
            _cool[pt.side] := 0.25;
            vel := scale(vel, 0.85);
          end;
        end else if part = Part_Fold then _releaseFold(pt.side, 'GEBÄUDE')
        else if part = Part_Fin then _loseTailTop(0, 0.3, 'GEBÄUDE')
        else if part = Part_Stab then _loseElevator(pt.side, true, 'GEBÄUDE')
        else if (part = Part_Tail) and (spd > 12) then _snapTail(_tailZ, 'GEBÄUDE')
        else if spd > 18 then exit(_impact('building', p))
        else if _cool[3] <= 0 then
        begin
          // taxiing into a wall: crumpled, stopped and pushed back off it
          _cool[3] := 0.5;
          if (part = Part_Prop) or (part = Part_Nose) then _propStrike('GEBÄUDE');
          vel := scale(vel, -0.15);
          omega := scale(omega, 0.3);
        end;
        continue;
      end;
      if water then pen := pen - _sink;
      if pen <= 0 then continue;
      var pv := add(vel, qRotate(rot, cross(omega, r)));
      if part = Part_Fold then
      begin
        var fd := dm.fold[pt.side];
        pv := add(pv, qRotate(rot, scale(cross(TVec(fd.axis), sw.math.sub(r, TVec(fd.pivot))), JNum(fd.rate))));
      end;
      var penN := pen * Max(dot(nrm, upw), 0.1);
      var vn := dot(pv, nrm);
      var closing := Max(-vn, 0);
      var spd := vlength(pv);
      var noseOn := (part = Part_Nose) or (part = Part_Prop);
      var body := (part = Part_Belly) or (part = Part_Side) or (part = Part_Roof);
      if water and (noseOn or body) and ((closing > 9) or ((spd > 42) and (closing > 4))) then exit(_impact('water', p, true));
      if noseOn then
      begin
        if (dm.prop > 0.25) and ((part = Part_Prop) or (propRate > 30)) and ((propRate > 5) or (spd > 3)) then
        begin
          if water then _propStrike('WATER') else _propStrike('GROUND');
        end;
        // Nose first into the ground: the engine is driven back into the cabin.
        if (closing > 15) or ((spd > 50) and (closing > 7.5)) then exit(_impact('nose', p, water));
        if (closing > 6) and (_cool[3] <= 0) then
        begin
          _cool[3] := 0.3;
          _engineHit(0.15 + (closing - 6) * 0.05, 'NOSE IMPACT');
          _crackScreen('BUG AUFGESCHLAGEN');
          dm.hull := Min(dm.hull + (closing - 6) * 0.04, 1);
          _dent(r, pv, upw, closing);
          if closing > 8.5 then _loseGear(0, 'NOSE IMPACT');
        end;
      end else if body then
      begin
        var lim: Float := 12;
        if part = Part_Belly then lim := 15;
        if (closing > lim) or ((spd > 55) and (closing > lim * 0.55)) then exit(_impact('cabin', p, water));
        if (closing > 4.5) and (_cool[3] <= 0) then
        begin
          _cool[3] := 0.3;
          dm.hull := Min(dm.hull + (closing - 4.5) * 0.05, 1);
          _dent(r, pv, upw, closing);
          dm.vibe := dm.vibe + 3;
          if (closing > 6.5) or (part <> Part_Belly) then
          begin
            if part = Part_Roof then _crackScreen('ÜBERSCHLAGEN') else _crackScreen('HARTER AUFSCHLAG');
          end;
          if (part = Part_Belly) and (closing > 7) then
            for var gi := 0 to nGear - 1 do
              if gear > 0.5 then _loseGear(gi, 'HARD IMPACT');
        end;
      end else if part = Part_Tail then
      begin
        // A tail slammed down (or dug in sliding fast) snaps off the cone.
        if (closing > 7.5) or ((closing > 4) and (spd > 25)) then
        begin
          if water then _snapTail(_tailZ, 'WASSER') else _snapTail(_tailZ, 'BODEN');
          continue;
        end;
      end else if part = Part_Fin then
      begin
        // scraped along the ground upside down, the fin wears away
        if (_cool[2] <= 0) and ((closing > 2.5) or ((spd > 7) and (pen > 0.04))) then
        begin
          _cool[2] := 0.35;
          var finL := Max(dm.fin - _rng.range(0.2, 0.5), 0);
          _loseTailTop(Min(Max(dm.rudder - 0.4, 0), finL + 0.1), finL, 'BODEN');
          continue;
        end;
      end else if part = Part_Stab then
      begin
        if (closing > 3) or ((spd > 12) and (pen > 0.06)) then
        begin
          _loseElevator(pt.side, true, 'BODEN');
          continue;
        end;
      end else if part = Part_Pod then
      begin
        // An engine pod dug in hard enough tears open its tanks' wing; a
        // lighter scrape damages the engine.
        if (closing > 14) and not water then exit(_impact('engine', p, water));
        if ((closing > 0.5) or (spd > 5)) and (_cool[3] <= 0) then
        begin
          _cool[3] := 0.3;
          if water then _engineHit(Min(closing / 6, 1) * 0.25, 'POD STRIKE WATER')
          else _engineHit(Min(closing / 6, 1) * 0.25, 'POD STRIKE');
        end;
      end else if part = Part_Wing then
      begin
        // A wing struck into the ground breaks in from where it hit, the
        // further the harder; scraped along fast it tears too.
        var hard := closing / 4 + spd / 45;
        if (_cool[pt.side] <= 0) and ((closing > 3.5) or ((spd > 14) and (pen > 0.1)) or ((closing > 2) and (spd > 25))) then
        begin
          // (one blow takes a couple of metres at most: breaking the outer part soaks up the rest)
          var r1 := _rng.range(0.05, 0.5);
          var r2: Float := 0;
          var hc := clamp(hard - 1, 0, 3);
          r2 := _rng.range(0.2, 0.6);
          var into := (r1 + hc * r2) * ks;
          var station := Max(pt.st - into, 0.3 * ks);
          // through the tank fast: the fuel goes up
          if (station < JNum(sp.tank[1])) and (spd > 32) and (closing > 8) and not water then exit(_impact('wing', p, water));
          var rough := _rng.range(0.35, 1);
          var fp: Float;
          if water then fp := 0.2 else if spd < 30 then fp := 0.5 else fp := 0.25;
          if water then _snapWing(pt.side, station, rough, 'WASSER', fp, upRight)
          else _snapWing(pt.side, station, rough, 'BODEN', fp, upRight);
          _cool[pt.side] := 0.3;
          vel := scale(vel, 0.94);
          continue;
        end;
      end;
      // Then it skids: a spring out of the surface, friction along it.
      var hl := sp.hull;
      if water then pos := addScaled(pos, nrm, penN * 0.3) else pos := addScaled(pos, nrm, penN);
      var kk: Float; var cc: Float; var mu: Float;
      if water then begin kk := JNum(hl.k) * 0.42; cc := JNum(hl.c) * 0.67; mu := 0.9; end
      else begin kk := JNum(hl.k); cc := JNum(hl.c); mu := 0.45; end;
      var nf := clamp(penN * kk - vn * cc, 0, JNum(hl.nfMax));
      var tang := sw.math.sub(pv, scale(nrm, vn));
      var tl := vlength(tang);
      var f := sw.math.sub(scale(nrm, nf), scale(normalizeOrZero(tang), Min(mu * nf, tl * JNum(hl.drag))));
      forceW := add(forceW, f);
      var fb_ := qRotate(rotInv, f);
      torqueB := add(torqueB, cross(r, fb_));
      // (a hanging wing on the ground is pushed about its hinge)
      if part = Part_Fold then
      begin
        var fd := dm.fold[pt.side];
        _foldTq[pt.side] := _foldTq[pt.side] + dot(cross(sw.math.sub(r, TVec(fd.pivot)), fb_), TVec(fd.axis));
      end;
      skidding := true;
      if water then
      begin
        _sink := Min(_sink + dt * 0.03, (1.6 * span) / 5.5);
        continue;
      end;
      dm.vibe := dm.vibe + tl * 0.03;
    end;
    var touching: array of Boolean := [];
    for var gi := 0 to MAX_GEAR - 1 do touching.Add(false);
    for var gi := 0 to nGear - 1 do
    begin
      var lg := sp.gear[gi];
      // Only gear that is down and locked carries the aircraft.
      if gear < 0.999 then break;
      if not dm.gear[gi] then continue;
      var r := TVec(lg.at);
      var p := add(pos, qRotate(rot, r));
      var hr := hit(p);
      if (not hr.ok) or (hr.pen <= 0) then continue;
      var pen := hr.pen; var water := hr.water; var nrm := hr.nrm;
      var penN := pen * Max(dot(nrm, upw), 0.1);
      var pv := add(vel, qRotate(rot, cross(omega, r)));
      var vn := dot(pv, nrm);
      var travel := JNum(lg.travel); var foldVn := JNum(lg.foldVn);
      // Wheels do nothing in water, and a leg driven in far too hard just goes.
      if water or (penN > travel * 4 + 0.8) then
      begin
        if not water then _loseGear(gi, 'HARD LANDING');
        continue;
      end;
      if vn < -(foldVn + 4.5) then
      begin
        _loseGear(gi, 'HARD LANDING');
        continue;
      end;
      // Too hard a landing and the leg folds.
      if vn < -foldVn then
      begin
        _loseGear(gi, 'HARD LANDING');
        _kick(TVec(lg.foldKick));
        continue;
      end;
      onGround := true;
      touching[gi] := true;
      compress[gi] := Min(penN, travel);
      var nf := clamp(penN * JNum(lg.k) - vn * JNum(lg.c), 0, JNum(lg.nfMax));
      var fw := forward;
      var fwd := normalizeOrZero(sw.math.sub(fw, scale(nrm, dot(fw, nrm))));
      // The nose wheel steers with the rudder pedals.
      var steer := JNum(lg.steer);
      if steer <> 0 then fwd := qRotate(qAxisAngle(nrm, -steerAngle * steer), fwd);
      var side := cross(fwd, nrm);
      var vl := dot(pv, fwd); var vs := dot(pv, side);
      var sideMu := JNum(lg.sideMu);
      var fSide := clamp(-vs * JNum(lg.sideK), -sideMu * nf, sideMu * nf);
      var brake: Float := 0;
      if Truthy(lg.brakes) then brake := _brakePressure(c, JNum(lg.at[0]));
      var rollMu := JNum(lg.rollMu); var rollK := JNum(lg.rollK);
      var mu := rollMu + (JNum(lg.brakeMu) - rollMu) * brake;
      var drag := rollK + (JNum(lg.brakeK) - rollK) * brake;
      var fLong := clamp(-vl * drag, -mu * nf, mu * nf);
      var f := add(add(scale(nrm, nf), scale(side, fSide)), scale(fwd, fLong));
      forceW := add(forceW, f);
      torqueB := add(torqueB, cross(r, qRotate(rotInv, f)));
      wheelSpin[gi] := vl / JNum(lg.wheelR);
    end;
    for var gi := 0 to nGear - 1 do
      if not touching[gi] then compress[gi] := compress[gi] * Max(1 - dt * 12, 0);
  end else
  begin
    for var gi := 0 to compress.Length - 1 do compress[gi] := 0;
  end;
  // Wheels spin down in the air; brakes stop the mains at once.
  for var gi := 0 to nGear - 1 do
  begin
    var lg := sp.gear[gi];
    if not onGround then
    begin
      var k: Float := 0.25;
      if Truthy(lg.brakes) and (JNum(lg.steer) = 0) then k := 0.25 + 7.75 * _brakePressure(c, JNum(lg.at[0]));
      wheelSpin[gi] := wheelSpin[gi] * Max(1 - dt * k, 0);
    end;
    wheelRot[gi] := FMod(wheelRot[gi] + wheelSpin[gi] * dt, TAU);
  end;

  onHull := skidding;
  var acc := scale(forceW, 1 / massKg);
  if Truthy(dm.fold[0].on) or Truthy(dm.fold[1].on) then _swingFolds(dt, acc, upw, vb, rho);
  _foldTq := [0.0, 0.0];
  gLoad := dot(addScaled(acc, upw, 9.81), up) / 9.81;
  // The pilot's head on its neck: a stiff, damped spring, about 3 cm per g.
  sf := qRotate(rotInv, addScaled(acc, upw, 9.81));
  var fb := sw.math.sub(sf, [0.0, 9.81, 0.0]);
  var w0 := 11; var zeta := 0.55;
  _headV := addScaled(_headV, sw.math.sub(sw.math.sub(scale(head, -w0 * w0), scale(_headV, 2 * zeta * w0)), scale(fb, 0.35)), dt);
  if onGround then
  begin
    // Rolling over the pavement's joints: a few millimetres of shake.
    var s := smoothstep(0.5, 35, vlength(vel)) * 0.375 * Sqrt(dt);
    var k1 := _rng.range(-1, 1); var k2 := _rng.range(-1, 1); var k3 := _rng.range(-1, 1);
    _headV := add(_headV, scale([k1 * 0.35, k2, k3 * 0.2], s));
  end;
  head := clampLen(addScaled(head, _headV, dt), 0.09);
  // Rough air rattles the cabin.
  dm.vibe := dm.vibe + Max(air.sigmaW - 0.6, 0) * 0.07 * smoothstep(10, 40, v);
  vel := addScaled(vel, acc, dt);
  // Euler's equations: omega' = wdot + (torque - omega x I omega) / I
  var gyro := cross(omega, mulc(inert, omega));
  omega := addScaled(omega, add(wdot, divc(sw.math.sub(torqueB, gyro), inert)), dt);
  omega := clampLen(omega, 6);
  pos := addScaled(pos, vel, dt);
  rot := qNormalize(qMul(rot, qScaledAxis(scale(omega, dt))));

  // Airframe limits: past the limit load the spar fatigues; at the ultimate load it snaps.
  if (not onGround) and not skidding then
  begin
    var g := Abs(gLoad);
    dm.fatigue := Max(dm.fatigue + (Max(g - JNum(sp.gLimit), 0) * 1.5 - 0.3) * dt, -1.5);
    if dm.fatigue < 0 then dm.fatigue := Min(dm.fatigue + dt, 0);
    if ((g > JNum(sp.gBreak)) and (dm.fatigue >= 0)) or (dm.fatigue > 2.2) then
    begin
      var bs := 1;
      if _rng.f < 0.5 then bs := 0;
      _breakWing(bs, _sta(0.64), 'ÜBERLAST');
      // the load comes off the rest of the structure for a moment
      dm.fatigue := -1.5;
    end;
  end;
  // Too fast: the control surfaces flutter themselves off; flaps out too fast tear away.
  var vc := casFrom(v, h);
  var excess := _excess(vc, machN);
  var over := Max(excess - (JNum(sp.flutterV) - JNum(sp.vne)), 0);
  dm.flutter := Max(dm.flutter + (over * 0.035 - 0.25) * dt, 0);
  dm.vibe := dm.vibe + smoothstep(5, 30, excess) * 0.6;
  if dm.flutter > 1 then
  begin
    _flutterLoss;
    dm.flutter := 0.35;
  end;
  var vfeL := vfe;
  if (flaps > 0.25 * flapFrac(sp, 1)) and (vc > vfeL) then
  begin
    dm.flapStress := dm.flapStress + dt * (vc - vfeL) * 0.06 * Max(flaps, 0.3);
    if dm.flapStress > 1 then
    begin
      var s2 := 1;
      if _rng.f < 0.5 then s2 := 0;
      if dm.flap[s2] <= 0 then s2 := 1 - s2;
      _loseFlap(s2, 'ÜBERGESCHWINDIGKEIT');
      dm.flapStress := 0.3;
    end;
  end else dm.flapStress := Max(dm.flapStress - dt * 0.3, 0);
  vibe := dm.vibe;
  result := JNull;
end;

// ---------------------------------------------------------------- animation

function TPlane.input(const kind: String; arg: Integer = 0): Float;
begin
  var s := stick;
  if kind = 'Aileron' then exit(-arg * s[2]);
  if (kind = 'Elevator') or (kind = 'Pitch') then exit(s[0]);
  if (kind = 'Rudder') or (kind = 'Yaw') then exit(s[1]);
  if kind = 'Roll' then exit(s[2]);
  if kind = 'Flaps' then exit(flaps);
  if kind = 'FlapLever' then exit(flapSet / Max(maxNotch(spec), 1));
  if kind = 'Slats' then exit(slats);
  if kind = 'Spoiler' then
  begin
    var k: Float := 0;
    if JNum(spec.spoilerCd) > 0 then k := 0.55;
    exit(Min(spoilers + Max(arg * s[2], 0) * k, 1));
  end;
  if kind = 'Gear' then exit(gear);
  if kind = 'GearHandle' then begin if gearDown then exit(1) else exit(-1); end;
  if kind = 'Compress' then exit(compress[arg]);
  if kind = 'Wheel' then exit(wheelRot[arg]);
  if kind = 'Steer' then exit(steerAngle);
  if kind = 'Prop' then exit(FMod(prop, TAU));
  if kind = 'Throttle' then exit(throttle);
  if kind = 'Trim' then exit(trim);
  if (kind = 'Master') or (kind = 'Battery') then begin if sys.elec.master then exit(1) else exit(0); end;
  if kind = 'Ignition' then
  begin
    if starterOn or cranking then exit(1.5);
    if ignition then exit(1) else exit(0);
  end;
  if kind = 'FuelControl' then begin if ignition then exit(1) else exit(0); end;
  if kind = 'Mixture' then exit(mixture);
  if kind = 'ParkingBrake' then begin if parkingBrake then exit(1) else exit(0); end;
  if kind = 'Brake' then begin if arg < 0 then exit(toeBrake[0]) else exit(toeBrake[1]); end;
  if kind = 'LandingLights' then begin if landingLights then exit(1) else exit(0); end;
  if kind = 'FuelValve' then exit(fuelSelector);
  if kind = 'PropControl' then exit(propeller);
  if kind = 'CowlFlaps' then exit(cowlFlaps);
  if kind = 'Reverser' then exit(reverser);
  if kind = 'Mach' then exit(mach);
  if kind = 'Canopy' then exit(canopy);
  if kind = 'Speedbrake' then exit(speedbrake);
  result := 0;
end;

function b01(b: Boolean): Integer; begin if b then result := 1 else result := 0; end;

function TPlane.animState: Variant;
begin
  var n := ArrLen(spec.gear);
  result := NewObj;
  result.aileron := stick[2];
  result.elevator := stick[0];
  result.rudder := stick[1];
  result.flaps := flaps;
  result.flapDeg := flapDeg;
  result.gear := gear;
  result.steer := steerAngle;
  result.propAngle := FMod(prop, TAU);
  result.propRate := propRate;
  result.compress := compress.Copy(0, n);
  result.wheelRot := wheelRot.Copy(0, n);
  result.throttle := throttle;
  result.mixture := mixture;
  result.trim := trim;
  result.parkingBrake := b01(parkingBrake);
  result.canopy := canopy;
  result.running := running;
  if gearDown then result.gearHandle := 1 else result.gearHandle := -1;
  result.flapLever := flapSet / Max(maxNotch(spec), 1);
  result.master := b01(sys.elec.master);
  result.ignition := input('Ignition');
  result.brakeLeft := toeBrake[0];
  result.brakeRight := toeBrake[1];
  result.propControl := propeller;
  result.fuelValve := fuelSelector;
  result.landingLights := b01(landingLights);
  result.cowlFlaps := cowlFlaps;
  result.slats := slats;
  result.spoilers := spoilers;
  result.spoilerL := input('Spoiler', -1);
  result.spoilerR := input('Spoiler', 1);
  result.reverser := reverser;
  result.speedbrake := speedbrake;
  result.fuelControl := b01(ignition);
  result.battery := b01(sys.elec.master);
  // (the A350's EFIS range selector, main.js nd_range_up / nd_range_down)
  result.ndRange := Coalesce(ndRange, 2);
end;

end.
