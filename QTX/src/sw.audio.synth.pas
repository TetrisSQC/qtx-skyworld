unit sw.audio.synth;

// 1:1 port of NativeJS/src/audio/synth.js
// Procedural sound, synthesised live in stereo: a port of the Rust `audio.rs`
// (the C172 path, the turbofan, and the fighter synthesised in place of its recordings; the rocket is left out).
//
// The aircraft: a four-cylinder engine (each cylinder's exhaust pulse rung
// through the pipe's resonances, so it lopes at idle and roars at full
// power, misfires and knocks when damaged, and pops when the throttle is
// chopped), the propeller's blade-pass buzz that turns raspy as its tips
// near the speed of sound, wind, gear and flap motors, tyres, airframe
// creaks and groans when overstressed, turbulence thumps and rattles, stall
// buffet and flutter. Its sounds fade and dull with the camera's distance;
// from the cockpit they are heard through the cabin: the engine as a boom
// through the firewall, the wind as a muffled roar with a whistle at the
// door seals, creaks and rattles close by, in a small boxy room.
//
// The cockpit warnings: stall horn, terrain / pull-up, nose-dive, too-low and
// sink-rate beepers, the overspeed clacker, the gear-up horn and the
// autopilot disconnect tone.
//
// And the world: explosions and fire, thunder (a crack and a tearing roar
// close by, a long low rumble rolling in from far off, arriving at the speed
// of sound), and rain (a hiss all round; in the cockpit, drops drumming on the
// windshield and roof, turning into a roar at speed).
//
// Additions of the web port (not in audio.rs): the starter cranking (the ring
// gear's whine, swinging with each compression stroke), and switch clicks.
//
// Pure: no Web Audio here (the AudioWorklet, sw.audio.worklet, runs it). One
// sample rate per process: `TSynth` sets the unit's rate when it is made.
// The parameters are JS objects (they cross postMessage): typed through the
// external classes TSynthParams / TWarnParams.

interface

uses
  qtx.sysutils, sw.js, sw.math;

type
  TWarnParams = class external 'Object'
  public
    stall: Float;
    pullUp: Boolean;
    dive: Float;
    tooLow, sink: Boolean;
    overspeed: Float;
    gear, apOff: Boolean;
  end;

  // Everything the sound is made from (set once a frame by sw.audio.audio).
  TSynthParams = class external 'Object'
  public
    live, master, rpm, power, throttle, health, prop, airspeed, vne, gLoad, rough, jolt, buffet, flutter: Float;
    gear, gearMoving, flaps, flapsMoving, rolling, braking, scrape, foliage, cracked, cabin, dist, fire, rain, hail, starter: Float;
    jet, n1, fighter, burner: Float;
    warn: TWarnParams;
  end;

  // xorshift32, as audio.rs `Rng`.
  TSynthRng = class
  public
    s: Integer;
    constructor Create(seed: Integer);
    // -1..1
    function f: Float;
    // 0..1
    function u: Float;
    function range(a, b: Float): Float;
  end;

  // A biquad filter (RBJ cookbook), transposed direct form II.
  TBq = class
  public
    b0, b1, b2, a1, a2, z1, z2: Float;
    procedure coefs(ab0, ab1, ab2, aa0, aa1, aa2: Float);
    function lp(f, q: Float): TBq;
    function hp(f, q: Float): TBq;
    // Band-pass with unity gain at the centre.
    function bp(f, q: Float): TBq;
    // Band-pass scaled so a unit impulse rings at about unit amplitude.
    function ring(f, q: Float): TBq;
    function peak(f, q, db: Float): TBq;
    function run(x: Float): Float;
  end;

  // Smoothed noise for slow random modulation, roughly unit RMS.
  TSlow = class
  public
    a, b: Float;
    function run(n, k: Float): Float;
  end;

  // A one-shot sound: a gliding tone, gliding filtered noise, and pulses
  // (periodic or random) rung through two resonators. Covers thumps, clunks,
  // tyre chirps, creaks, groans, snapping metal and splintering wood.
  TVoice = class
  public
    t, dur, pan: Float;
    bus: Integer;
    tf0, tf1, tamp, tdec, tcur, ph: Float;
    nf0, nf1, nq, namp, ndec: Float;
    nbq: TBq;
    pr0, pr1: Float;
    prand: Boolean;
    pamp, pcur, pph: Float;
    res0, res1: TBq;
    rg0, rg1, strk: Float;
    constructor Create(adur, apan: Float; abus: Integer);
    function tone(f0, f1, amp, adec: Float): TVoice;
    function noise(f0, f1, q, amp, adec: Float): TVoice;
    function pulses(r0, r1: Float; random: Boolean; amp: Float): TVoice;
    function res(fa, fb, qa, qb, ga, gb: Float): TVoice;
    function strike(s: Float): TVoice;
    function delay(d: Float): TVoice;
    function done: Boolean;
    procedure control;
    function sample(rng: TSynthRng): Float;
  end;

  TEngine = class
  public
    cyc, pulse: Float;
    res: array of TBq;
    body, hp, mech, knock, propNz, stNz: TBq;
    tick, accPh, propPh, propBright, wobPh, pulseK, tickK, stPh: Float;
    propGain: TFloatArray;
    ex, prop, mechOut, start: Float;
    constructor Create;
    procedure control(p: TSynthParams);
    procedure sample(p: TSynthParams; rng: TSynthRng);
  end;

  TJet = class
  public
    shaftPh, corePh, sawGain: Float;
    roar: array of TBq;
    hiss: TBq;
    saw: TFloatArray;
    constructor Create;
    procedure control(p: TSynthParams);
    function sample(p: TSynthParams; rng: TSynthRng): Float;
  end;

  TFighter = class
  public
    shaftPh, corePh, core2Ph: Float;
    roar, rumble: array of TBq;
    hiss, tear, crack: TBq;
    crackEnv: Float;
    tearMod: TSlow;
    thumpT: Float;
    lit: Boolean;
    x: Float;
    constructor Create;
    procedure control(p: TSynthParams);
    function sample(p: TSynthParams; rng: TSynthRng): Float;
  end;

  TWind = class
  public
    ext, hiss, cab, seal, howl: array of TBq;
    roar, crack: TBq;
    gust: TSlow;
    gustV: Float;
    // outside (l, r), cabin (l, r)
    &out: TFloatArray;
    constructor Create;
    procedure control(p: TSynthParams);
    procedure sample(p: TSynthParams; rng: TSynthRng);
  end;

  TBody = class
  public
    rumble, rat, scrape: array of TBq;
    buffet, buffetMid, flutterBp, roll, squeal, rustle, motor: TBq;
    buffetMod, rollMod, scrapeMod, rustleMod: TSlow;
    flutterPh, gearPh, flapPh: Float;
    // structure-borne (l, r), outside noises (l, r)
    &out: TFloatArray;
    constructor Create;
    procedure control(p: TSynthParams);
    procedure sample(p: TSynthParams; rng: TSynthRng);
  end;

  TAlarms = class
  public
    t, beepPh, beepF, beepEnv, hornPh, hornEnv, vib, clackPh, gearPh, gearEnv, apPh, apEnv, envK: Float;
    clack: array of TBq;
    constructor Create;
    function sample(w: TWarnParams): Float;
  end;

  TThunder = class
  public
    ct, ca, ck: TFloatArray;
    t: Float;
    next: Integer;
    env, roll, k: Float;
    lp: TFloatArray;
    crack: Float;
    tear: TBq;
    tearEnv, boomPh, pan, gain, dur, envK, rollK, kTarget, kK, tearK: Float;
    constructor Create(adelay, near, far, power, apan: Float; rng: TSynthRng);
    function sample(rng: TSynthRng): Float;
    function done: Boolean;
  end;

  TRainSound = class
  public
    hiss, hiss2, roar, drum, knock: TBq;
    panel: array of TBq;
    outside, inside: Float;
    constructor Create;
    procedure sample(p: TSynthParams; rng: TSynthRng);
  end;

  TSoundWorld = class
  public
    lpBoom, lpBoom2, lpWind: Float;
    // [t, power]
    booms: array of TFloatArray;
    crackle: Float;
    thunder: array of TThunder;
    // the land and the cloud base throwing the thunder back: a long, dark echo (Float32Array)
    echo: Variant;
    echoPos: Integer;
    echoLp: Float;
    taps: TIntArray;
    echoK, l, r: Float;
    constructor Create;
    procedure thunderSample(rng: TSynthRng);
    function sample(fire: Float; rng: TSynthRng): Float;
  end;

  TCabin = class
  public
    // outside: air absorption, two poles per channel
    abs: TFloatArray;
    absK: Float;
    // inside: the engine through the firewall, and the cabin's boom
    engLp: array of TBq;
    engBoom: TBq;
    midLp: TFloatArray;
    midK: Float;
    buf: Variant;
    pos: Integer;
    // [delay, gain, side] per tap
    taps: array of TFloatArray;
    constructor Create;
  end;

  TSynth = class
  public
    rate: Float;
    n: Integer;
    rng: TSynthRng;
    // what the game asked for, and the smoothed values the sound follows
    t, p: TSynthParams;
    events: Variant;
    eng: TEngine;
    jet: TJet;
    fighter: TFighter;
    wind: TWind;
    body: TBody;
    voices: array of TVoice;
    alarms: TAlarms;
    world: TSoundWorld;
    rain: TRainSound;
    // the thunder heard through the cabin's walls
    thunderLp: TFloatArray;
    thunderK: Float;
    cab: TCabin;
    distGain, lim, limK: Float;
    dc: array of TBq;
    smoothK: TFloatArray;
    // sums of squares of parts of the mix, for tests: exh, prop, mech, windX, windI, struct, mid, alarm, pre, starter (or null)
    meter: Variant;
    outL, outR: Float;
    constructor Create(arate: Float = 48000; seed: Integer = $1234567);
    // The parameters to follow (a partial object updates only those).
    // JS set (a keyword here)
    procedure setParams(params: Variant);
    // Jump straight to these parameters, no smoothing (tests).
    procedure jump(params: Variant);
    // A one-off sound: {type, s, ...} (see _event).
    procedure event(e: Variant);
    procedure push(v: TVoice);
    procedure _event(e: Variant);
    // The airframe creaks and groans under load.
    procedure creak(intensity: Float);
    procedure control;
    // Render n stereo samples into L and R (Float32Array), from `off`.
    procedure process(L, R: Variant; n, off: Integer);
    procedure _sample;
  end;

const
  // Parameters are smoothed and filters retuned every this many samples.
  TICK = 64;

function smooth(a, b, x: Float): Float;
// Everything the sound is made from, at rest (a JS object).
function defaultParams: TSynthParams;
function defaultWarn: TWarnParams;

implementation

const
  MAX_VOICES = 32;
  // Which mix a one-shot sound goes into: airframe-borne (heard loud inside, faintly outside), or the aircraft's outside noises.
  STRUCT = 0;
  MID = 1;
  // Teeth on the C172's flywheel ring gear: the starter's whine sits at this many times the crank speed.
  RING_TEETH = 149;
  ROOM = 1024;

var
  RATE: Float = 48000;
  DT: Float;
  TICK_DT: Float;
  BqAl: Float = 0;
  BqC: Float = 1;

procedure setRate(arate: Float);
begin
  RATE := arate;
  DT := 1 / arate;
  TICK_DT := TICK * DT;
end;

function clamp(x, a, b: Float): Float;
begin
  if x < a then result := a else if x > b then result := b else result := x;
end;

function smooth(a, b, x: Float): Float;
begin
  var t := clamp((x - a) / (b - a), 0, 1);
  result := t * t * (3 - 2 * t);
end;

// One-pole coefficient for a cutoff (Hz).
function kf(f: Float): Float; begin result := 1 - Exp(-TAU * f * DT); end;
// Per-tick smoothing coefficient for a time constant (s).
function kt(tau: Float): Float; begin result := 1 - Exp(-TICK_DT / tau); end;
// Per-sample decay factor for a time constant (s).
function decay(tau: Float): Float; begin result := Exp(-DT / tau); end;
function fract(x: Float): Float; begin result := x - MathFloor(x); end;

function mkLp(f, q: Float): TBq; begin result := TBq.Create.lp(f, q); end;
function mkHp(f, q: Float): TBq; begin result := TBq.Create.hp(f, q); end;
function mkBp(f, q: Float): TBq; begin result := TBq.Create.bp(f, q); end;
function mkRing(f, q: Float): TBq; begin result := TBq.Create.ring(f, q); end;

// Firing strength of each cylinder (no two are quite alike: the lope at idle).
function CYL: TFloatArray; begin result := [1.0, 0.84, 1.1, 0.93]; end;

{ TSynthRng }

constructor TSynthRng.Create(seed: Integer);
begin
  s := ToU32(seed);
  if s = 0 then s := 1;
end;

function TSynthRng.f: Float;
begin
  var x := s;
  asm
    @x ^= @x << 13;
    @x ^= @x >>> 17;
    @x ^= @x << 5;
  end;
  s := ToU32(x);
  result := (s / 4294967295) * 2 - 1;
end;

function TSynthRng.u: Float;
begin
  result := f * 0.5 + 0.5;
end;

function TSynthRng.range(a, b: Float): Float;
begin
  result := a + (b - a) * u;
end;

{ TBq }

procedure TBq.coefs(ab0, ab1, ab2, aa0, aa1, aa2: Float);
begin
  var n := 1 / aa0;
  b0 := ab0 * n; b1 := ab1 * n; b2 := ab2 * n; a1 := aa1 * n; a2 := aa2 * n;
end;

procedure bqW(f, q: Float);
begin
  var w := TAU * clamp(f, 5, RATE * 0.45) * DT;
  BqAl := Sin(w) / (2 * Max(q, 0.05));
  BqC := Cos(w);
end;

function TBq.lp(f, q: Float): TBq;
begin
  bqW(f, q);
  var al := BqAl; var c := BqC;
  coefs((1 - c) * 0.5, 1 - c, (1 - c) * 0.5, 1 + al, -2 * c, 1 - al);
  result := Self;
end;

function TBq.hp(f, q: Float): TBq;
begin
  bqW(f, q);
  var al := BqAl; var c := BqC;
  coefs((1 + c) * 0.5, -(1 + c), (1 + c) * 0.5, 1 + al, -2 * c, 1 - al);
  result := Self;
end;

function TBq.bp(f, q: Float): TBq;
begin
  bqW(f, q);
  var al := BqAl; var c := BqC;
  coefs(al, 0, -al, 1 + al, -2 * c, 1 - al);
  result := Self;
end;

function TBq.ring(f, q: Float): TBq;
begin
  bqW(f, q);
  var al := BqAl; var c := BqC;
  coefs(0.5, 0, -0.5, 1 + al, -2 * c, 1 - al);
  result := Self;
end;

function TBq.peak(f, q, db: Float): TBq;
begin
  bqW(f, q);
  var al := BqAl; var c := BqC;
  var a := Pow(10, db / 40);
  coefs(1 + al * a, -2 * c, 1 - al * a, 1 + al / a, -2 * c, 1 - al / a);
  result := Self;
end;

function TBq.run(x: Float): Float;
begin
  var y := b0 * x + z1;
  z1 := b1 * x - a1 * y + z2;
  z2 := b2 * x - a2 * y;
  result := y;
end;

{ TSlow }

function TSlow.run(n, k: Float): Float;
begin
  a := a + RT(n - a) * k;
  b := b + RT(a - b) * k;
  result := b * Min(1.7 / Sqrt(k), 60);
end;

{ TVoice }

constructor TVoice.Create(adur, apan: Float; abus: Integer);
begin
  t := 0; dur := adur; pan := apan; bus := abus;
  tf0 := 50; tf1 := 50; tamp := 0; tdec := 0.1; tcur := 50; ph := 0;
  nf0 := 1000; nf1 := 1000; nq := 1; namp := 0; ndec := 0.1; nbq := TBq.Create;
  pr0 := 0; pr1 := 0; prand := false; pamp := 0; pcur := 0; pph := 0;
  res0 := TBq.Create; res1 := TBq.Create; rg0 := 0; rg1 := 0;
  strk := 0;
end;

function TVoice.tone(f0, f1, amp, adec: Float): TVoice;
begin
  tf0 := f0; tf1 := f1; tamp := amp; tdec := adec; tcur := f0;
  result := Self;
end;

function TVoice.noise(f0, f1, q, amp, adec: Float): TVoice;
begin
  nf0 := f0; nf1 := f1; nq := q; namp := amp; ndec := adec;
  nbq.bp(f0, q);
  result := Self;
end;

function TVoice.pulses(r0, r1: Float; random: Boolean; amp: Float): TVoice;
begin
  pr0 := r0; pr1 := r1; prand := random; pamp := amp; pcur := r0;
  result := Self;
end;

function TVoice.res(fa, fb, qa, qb, ga, gb: Float): TVoice;
begin
  res0.ring(fa, qa);
  res1.ring(fb, qb);
  rg0 := ga; rg1 := gb;
  result := Self;
end;

function TVoice.strike(s: Float): TVoice;
begin
  strk := s;
  result := Self;
end;

function TVoice.delay(d: Float): TVoice;
begin
  t := -d;
  result := Self;
end;

function TVoice.done: Boolean;
begin
  result := t > dur;
end;

procedure TVoice.control;
begin
  if t < 0 then exit;
  var u := Min(t / dur, 1);
  tcur := tf0 * Pow(tf1 / tf0, u);
  if namp > 0 then nbq.bp(nf0 * Pow(nf1 / nf0, u), nq);
  pcur := pr0 + (pr1 - pr0) * u;
end;

function TVoice.sample(rng: TSynthRng): Float;
begin
  var tt := t;
  t := t + DT;
  if tt < 0 then exit(0);
  var att := Min(tt / 0.0015, 1);
  var y: Float := 0;
  if tamp > 0 then
  begin
    ph := fract(ph + tcur * DT);
    y := y + Sin(TAU * ph) * tamp * att * Exp(-tt / tdec);
  end;
  if namp > 0 then y := y + nbq.run(rng.f) * namp * att * Exp(-tt / ndec);
  if rg0 > 0 then
  begin
    var x: Float := 0;
    if tt < DT then x := strk;
    if (pamp > 0) and (tt < dur) then
    begin
      var fire: Boolean;
      if prand then fire := rng.u < pcur * DT
      else
      begin
        pph := pph + pcur * DT;
        fire := pph >= 1;
        pph := fract(pph);
      end;
      if fire then x := x + pamp * Sin((PI * tt) / dur) * rng.range(0.5, 1);
    end;
    y := y + RT(res0.run(x) * rg0 + res1.run(x) * rg1);
  end;
  result := y;
end;

{ TEngine }

constructor TEngine.Create;
begin
  // 0..1 through the four-stroke cycle (two turns of the crank)
  cyc := 0;
  pulse := 0;
  // The exhaust stack's resonances, and the bark of the open pipe.
  res := [mkBp(95, 1.4), mkBp(230, 2.2), mkBp(520, 3.0), mkBp(1350, 2.0)];
  body := mkLp(2400, 0.7);
  hp := mkHp(28, 0.7);
  tick := 0;
  mech := mkBp(3200, 1.3);
  knock := mkRing(1750, 9.0);
  accPh := 0;
  propPh := 0;
  propGain := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
  propBright := 0;
  propNz := mkBp(1100, 0.7);
  wobPh := 0;
  pulseK := decay(0.0018);
  tickK := decay(0.004);
  // (web port) the starter: its gears' whine and its brushes
  stPh := 0;
  stNz := mkBp(2600, 1.5);
  ex := 0; prop := 0; mechOut := 0; start := 0;
end;

procedure TEngine.control(p: TSynthParams);
begin
  // Tip speed: 0.95 m radius. Near Mach 0.8 the blades rasp.
  var mach := (((p.rpm * TAU) / 60) * 0.95) / 340;
  propBright := smooth(0.42, 0.8, mach);
  var e := 2.1 - 1.3 * propBright;
  for var h := 0 to 6 do propGain[h] := Pow(h + 1, -e);
end;

procedure TEngine.sample(p: TSynthParams; rng: TSynthRng);
begin
  var crank := p.rpm / 60;
  var before := Trunc(cyc * 4);
  cyc := cyc + crank * 0.5 * DT;
  if cyc >= 1 then cyc := cyc - 1;
  var after := Trunc(cyc * 4);
  var firing := p.health > 0;
  var kin: Float := 0;
  if (after <> before) and (crank > 1) then
  begin
    var k := after and 3;
    // A windmilling engine still pushes air through: faint compression chuffs.
    var load: Float := 0.1;
    if firing then load := 0.3 + 0.7 * p.power;
    var miss: Float := 0;
    if firing then miss := 0.003 + 0.35 * (1 - p.health);
    // Fewer, fuller pulses at low revs: the idle's distinct thud.
    var a := load * CYL[k] * (1 + 0.1 * rng.f) * (1 + 1.5 * Max(1 - crank / 40, 0));
    if rng.u < miss then a := a * 0.12;
    // Throttle chopped at high revs: unburnt mixture pops in the exhaust.
    var dec_ := Max(p.power - p.throttle, 0);
    if firing and (dec_ > 0.12) and (crank > 25) and (rng.u < dec_ * 0.3) then a := a * rng.range(2.5, 4.5);
    pulse := pulse + a;
    tick := 1;
    if firing and (rng.u < (1 - p.health) * 0.6) then kin := rng.range(0.5, 1);
  end;
  var x := pulse * rng.range(0.6, 1.4);
  pulse := pulse * pulseK;
  var e := res[0].run(x) * 1.0 + res[1].run(x) * 0.75 + res[2].run(x) * 0.5 + res[3].run(x) * 0.3 * (0.4 + p.power) + body.run(x) * 0.35;
  e := hp.run(e) * 0.55;

  // Valve train clatter and the accessory drive's whine.
  tick := tick * tickK;
  var rev := Min(crank / 45, 1.3);
  var m := mech.run(rng.f) * (0.2 + tick) * rev * 0.1;
  accPh := fract(accPh + crank * 16 * DT);
  m := m + Sin(TAU * accPh) * 0.01 * rev;
  m := m + knock.run(kin) * 0.2;

  // Propeller: two blades, so its tone sits at twice the crank speed.
  propPh := fract(propPh + crank * 2 * DT);
  var tone: Float := 0;
  var ph := propPh;
  for var h := 1 to 7 do tone := tone + propGain[h - 1] * Sin(TAU * h * ph + h * 1.3);
  var blade := 0.5 + 0.5 * Cos(TAU * ph);
  var whop := propNz.run(rng.f) * blade * blade;
  var load: Float := 0.15;
  if firing then load := 0.3 + 0.7 * p.power;
  var level := Min(Pow(crank / 40, 2), 1.6) * load;
  // An out-of-balance propeller beats once a turn.
  wobPh := fract(wobPh + crank * DT);
  var wob := 1 + clamp(1 - p.prop, 0, 1) * 1.4 * Sin(TAU * wobPh);
  prop := (tone * 0.1 + whop * (0.28 + 0.6 * propBright)) * level * wob;
  ex := e;
  mechOut := m;

  // (web port) The starter cranking: its pinion meshing with the ring gear
  // whines at the teeth's rate, dragged down and labouring on each
  // compression stroke (two a turn); it is thrown out as the engine catches.
  start := 0;
  if p.starter > 0.001 then
  begin
    var comp := 0.5 - 0.5 * Cos(TAU * fract(cyc * 4));
    stPh := fract(stPh + crank * RING_TEETH * (1 - 0.15 * comp) * DT);
    var s := Sin(TAU * stPh) + 0.35 * Sin(2 * TAU * stPh + 0.6) + 0.15 * Sin(3 * TAU * stPh);
    var engaged := p.starter * (1 - smooth(450, 900, p.rpm));
    start := (s * 0.05 + stNz.run(rng.f) * 0.05) * (0.55 + 0.7 * comp) * engaged;
  end;
end;

{ TJet }

constructor TJet.Create;
begin
  shaftPh := 0;
  corePh := 0;
  roar := [mkLp(240, 0.7), mkBp(650, 0.7)];
  hiss := mkBp(3000, 0.9);
  // Each harmonic of the buzz-saw starts at its own phase (no two blades are alike).
  saw := [];
  for var h := 0 to 19 do saw.Add(fract(h * 2.399) * TAU);
  sawGain := 0;
end;

procedure TJet.control(p: TSynthParams);
begin
  sawGain := smooth(0.8, 0.97, p.n1);
  hiss.bp(1200 + 3400 * p.n1, 0.9);
end;

function TJet.sample(p: TSynthParams; rng: TSynthRng): Float;
begin
  var n1 := Max(p.n1, 0);
  // 3600 rpm at 100% N1.
  shaftPh := fract(shaftPh + n1 * 60 * DT);
  var fan := TAU * fract(shaftPh * 38);
  var tone := Sin(fan) * 0.6 + Sin(2 * fan + 0.7) * 0.25;
  corePh := fract(corePh + (4200 + 3600 * n1) * DT);
  var whine := Sin(TAU * corePh);
  var sw: Float := 0;
  if sawGain > 0 then
    for var h := 0 to 19 do
    begin
      var k := h + 4;
      sw := sw + Sin(TAU * fract(shaftPh * k) + saw[h]) / Sqrt(k);
    end;
  var nz := rng.f;
  var thrust := Max(p.power, 0);
  var r := roar[0].run(nz) * 1.3 + roar[1].run(nz) * 0.8;
  var hs := hiss.run(nz);
  var run: Float := 0.25;
  if p.health > 0 then run := 1;
  result := (tone * (0.03 + 0.1 * n1) + whine * 0.012 * n1 + sw * 0.018 * sawGain + hs * (0.05 + 0.25 * n1) + r * (0.1 + 1.6 * Pow(thrust, 1.3))) * run * smooth(0.02, 0.2, n1);
end;

{ TFighter }

constructor TFighter.Create;
begin
  shaftPh := 0;
  corePh := 0;
  core2Ph := 0;
  roar := [mkLp(300, 0.7), mkBp(850, 0.6)];
  hiss := mkBp(4000, 0.8);
  rumble := [mkLp(70, 0.9), mkLp(160, 0.7)];
  tear := mkBp(1400, 0.5);
  crack := mkBp(2200, 1.2);
  crackEnv := 0;
  tearMod := TSlow.Create;
  thumpT := -1;
  lit := false;
  x := 0;
end;

procedure TFighter.control(p: TSynthParams);
begin
  var n1 := Max(p.n1, 0);
  // 0 at flight idle .. 1 flat out
  x := clamp((n1 - 0.6) / 0.4, 0, 1);
  hiss.bp(2500 + 4500 * n1, 0.8);
  roar[1].bp(600 + 500 * x, 0.6);
  var l := p.burner > 0.5;
  if l and (not lit) and (p.live > 0.5) and (p.health > 0) then thumpT := 0;
  lit := l;
end;

function TFighter.sample(p: TSynthParams; rng: TSynthRng): Float;
begin
  var n1 := Max(p.n1, 0);
  var xx := x;
  // 13,200 rpm at 100% N1; the fan's first stage has 16 blades.
  shaftPh := fract(shaftPh + n1 * 220 * DT);
  var fan := Sin(TAU * fract(shaftPh * 16)) * 0.6 + Sin(TAU * fract(shaftPh * 32) + 0.9) * 0.25;
  // the compressor's whine, high and thin at idle
  corePh := fract(corePh + (2600 + 4400 * n1) * DT);
  core2Ph := fract(core2Ph + (2600 + 4400 * n1) * 1.502 * DT);
  var whine := Sin(TAU * corePh) + 0.5 * Sin(TAU * core2Ph);
  var nz := rng.f;
  var r := roar[0].run(nz) * 1.4 + roar[1].run(nz) * 0.9;
  var hs := hiss.run(nz);
  var run: Float := 0.2;
  if p.health > 0 then run := 1;
  run := run * smooth(0.02, 0.3, n1);
  var y := fan * (0.012 + 0.03 * n1) + whine * 0.04 * (1 - smooth(0.3, 0.95, xx)) * n1 + hs * (0.015 + 0.1 * xx) + r * (0.035 + 0.75 * Pow(xx, 1.6));
  var ab := Max(p.burner, 0);
  if ab > 0.002 then
  begin
    // The afterburners: a rumble felt more than heard, a tearing roar that
    // swells and fades, and the crackle of the shock cells over it.
    var rum := rumble[0].run(nz) * 3.2 + rumble[1].run(nz) * 1.6;
    var sw := 0.75 + 0.35 * tearMod.run(rng.f, 0.0008);
    var tr := tear.run(nz) * sw;
    if rng.u < 220 * DT * ab then crackEnv := rng.range(0.5, 1.6);
    crackEnv := crackEnv * 0.985;
    var ck := crack.run(nz * crackEnv);
    y := y + (rum * 1.0 + tr * 1.2 + ck * 0.9) * ab;
  end;
  if thumpT >= 0 then
  begin
    // the light-off: a low thump dying into the roar it started
    var t := thumpT;
    y := y + (Sin(TAU * (38 * t - 20 * t * t)) * 2.4 + nz * 1.2) * Exp(-t / 0.22);
    if t < 1.2 then thumpT := t + DT else thumpT := -1;
  end;
  result := y * run * 0.4;
end;

{ TWind }

constructor TWind.Create;
begin
  ext := [TBq.Create, TBq.Create, TBq.Create, TBq.Create];
  hiss := [mkHp(4500, 0.7), mkHp(4500, 0.7)];
  roar := mkBp(180, 0.8);
  cab := [TBq.Create, TBq.Create];
  seal := [TBq.Create, TBq.Create];
  crack := mkHp(2500, 0.7);
  howl := [TBq.Create, TBq.Create];
  gust := TSlow.Create;
  gustV := 0;
  &out := [0.0, 0.0, 0.0, 0.0];
end;

procedure TWind.control(p: TSynthParams);
begin
  var v := p.airspeed;
  var fc := 220 + 28 * v;
  for var b in ext do b.lp(fc, 0.6);
  var c := Min(280 + 6 * v, 900);
  for var b in cab do b.lp(c, 0.7);
  seal[0].bp(1850 + 9 * v, 9);
  seal[1].bp(2900 + 11 * v, 12);
  howl[0].bp(520 + 8 * v, 16);
  howl[1].bp(780 + 10 * v, 20);
end;

procedure TWind.sample(p: TSynthParams; rng: TSynthRng);
begin
  var v := p.airspeed;
  var nc := rng.f; var nl := rng.f; var nr := rng.f;
  var l := nc * 0.6 + nl * 0.4; var r := nc * 0.6 + nr * 0.4;
  // Gusts swell and fade the rush.
  gustV := gust.run(rng.f, 0.0004);
  var g := 1 + gustV * (0.06 + 0.25 * smooth(0.2, 3, p.rough));
  var q := Min(Pow(v / 60, 2), 2.6) * Max(g, 0.2);
  var a := ext[0].run(l);
  var extL := ext[1].run(a) * q * 0.48;
  a := ext[2].run(r);
  var extR := ext[3].run(a) * q * 0.48;
  var hs := Min(Pow(v / 80, 3), 3) * 0.09;
  extL := extL + hiss[0].run(nl) * hs;
  extR := extR + hiss[1].run(nr) * hs;
  // Gear legs and flaps hanging in the airflow.
  var rr := roar.run(nc) * (p.gear * 0.8 + p.flaps * 0.6) * Min(Pow(v / 50, 2), 2.5) * 0.5;
  extL := extL + rr;
  extR := extR + rr;
  // Inside: a muffled roar, a whistle at the door seals, and in through a cracked windshield.
  a := cab[0].run(nc);
  var cb := cab[1].run(a) * q * 0.4;
  var s := Pow(smooth(25, 95, v), 2) * Max(g, 0);
  var sl := (seal[0].run(nl) * 0.7 + seal[1].run(nr) * 0.45) * s * (1 + 4 * p.cracked);
  var ck := crack.run(nr) * q * 0.12 * p.cracked;
  // Past the never-exceed speed the airframe howls.
  var vne: Float := 83.9;
  if p.vne > 0 then vne := p.vne;
  var over := Pow(smooth(0.85 * vne, vne + 15, v), 2);
  var hw := (howl[0].run(nl) + howl[1].run(nr) * 0.7) * over * 2;
  &out[0] := extL + hw * 0.5;
  &out[1] := extR + hw * 0.5;
  &out[2] := cb + sl + ck + hw;
  &out[3] := cb + sl * 0.8 + ck + hw * 0.9;
end;

{ TBody }

constructor TBody.Create;
begin
  rumble := [mkLp(65, 0.8), mkLp(65, 0.8)];
  buffet := mkLp(45, 0.9);
  buffetMid := mkBp(160, 1.2);
  buffetMod := TSlow.Create;
  flutterPh := 0;
  flutterBp := mkBp(420, 1.5);
  rat := [mkRing(2300, 7), mkRing(1150, 6)];
  roll := TBq.Create;
  rollMod := TSlow.Create;
  squeal := mkBp(2450, 30);
  scrape := [mkBp(1200, 1.5), mkBp(3600, 4)];
  scrapeMod := TSlow.Create;
  rustle := mkHp(1600, 0.7);
  rustleMod := TSlow.Create;
  gearPh := 0;
  flapPh := 0;
  motor := mkBp(900, 3);
  &out := [0.0, 0.0, 0.0, 0.0];
end;

procedure TBody.control(p: TSynthParams);
begin
  roll.lp(70 + 5 * p.rolling, 0.8);
end;

procedure TBody.sample(p: TSynthParams; rng: TSynthRng);
begin
  var sl: Float := 0; var sr: Float := 0; var ml: Float := 0; var mr: Float := 0;
  // Rough air: a low rumble through the airframe, and things rattling in the panel and doors.
  var rough := smooth(0.25, 3, p.rough) * smooth(10, 50, p.airspeed) + Min(p.jolt, 2) * 0.5;
  if rough > 0.001 then
  begin
    sl := sl + rumble[0].run(rng.f) * rough * 0.9;
    sr := sr + rumble[1].run(rng.f) * rough * 0.9;
  end;
  var rate := rough * 25 + p.buffet * 40 + Min(p.flutter, 1) * 60 + smooth(2, 20, p.rolling) * 6;
  var c0: Float := 0; var c1: Float := 0;
  if rng.u < rate * DT then c0 := rng.range(0.2, 1);
  c0 := rat[0].run(c0) * 0.05;
  if rng.u < rate * DT then c1 := rng.range(0.2, 1);
  c1 := rat[1].run(c1) * 0.05;
  sl := sl + RT(c0 + c1 * 0.4);
  sr := sr + RT(c1 + c0 * 0.4);
  // Stall buffet: the wing shaking in its own wake.
  if p.buffet > 0.001 then
  begin
    var m := Max(0.5 + 0.5 * buffetMod.run(rng.f, 0.004), 0);
    var b := (buffet.run(rng.f) * 2.5 + buffetMid.run(rng.f) * 0.5) * p.buffet * m;
    sl := sl + b;
    sr := sr + b;
  end;
  // Flutter: a control surface buzzing on its hinges.
  if p.flutter > 0.001 then
  begin
    flutterPh := fract(flutterPh + 21 * DT);
    var saw := 1 - flutterPh;
    var f := (flutterBp.run(rng.f) * saw * saw * saw * 3 + Sin(TAU * flutterPh) * 0.4) * Min(p.flutter, 1.5) * 0.7;
    ml := ml + f;
    mr := mr + f;
  end;
  // Tyres on the runway, brakes, belly scraping, branches.
  if p.rolling > 0.3 then
  begin
    var m := 1 + 0.4 * rollMod.run(rng.f, 0.002);
    var r := roll.run(rng.f) * Min(p.rolling / 30, 1.2) * 0.5 * m;
    ml := ml + r;
    mr := mr + r;
    var sq := squeal.run(rng.f) * p.braking * smooth(3, 25, p.rolling) * 1.2;
    ml := ml + sq;
    mr := mr + sq;
  end;
  if p.scrape > 0.001 then
  begin
    var m := Max(0.6 + 0.5 * scrapeMod.run(rng.f, 0.02), 0);
    var s := (scrape[0].run(rng.f) * 1.4 + scrape[1].run(rng.f) * 1.0) * p.scrape * m;
    ml := ml + s;
    mr := mr + s;
  end;
  if p.foliage > 0.001 then
  begin
    var m := Max(rustleMod.run(rng.f, 0.03), 0);
    var s := rustle.run(rng.f) * p.foliage * m * 0.25;
    ml := ml + s;
    mr := mr + s;
  end;
  // The gear's hydraulic pump and the flaps' electric motor.
  if p.gearMoving > 0.001 then
  begin
    gearPh := fract(gearPh + 370 * DT);
    var w := (Sin(TAU * gearPh) + 0.5 * Sin(2 * TAU * gearPh)) * 0.03 + motor.run(rng.f) * 0.08;
    sl := sl + w * p.gearMoving;
    sr := sr + w * p.gearMoving;
  end;
  if p.flapsMoving > 0.001 then
  begin
    flapPh := fract(flapPh + 610 * (1 + 0.01 * rng.f) * DT);
    var w := (Sin(TAU * flapPh) + 0.3 * Sin(3 * TAU * flapPh)) * 0.025 * p.flapsMoving;
    sl := sl + w * 0.6;
    sr := sr + w;
  end;
  &out[0] := sl; &out[1] := sr; &out[2] := ml; &out[3] := mr;
end;

{ TAlarms }

constructor TAlarms.Create;
begin
  t := 0;
  beepPh := 0; beepF := 1000; beepEnv := 0;
  hornPh := 0; hornEnv := 0; vib := 0;
  clackPh := 0; clack := [mkRing(2400, 22), mkRing(950, 14)];
  gearPh := 0; gearEnv := 0;
  apPh := 0; apEnv := 0;
  envK := kf(80);
end;

function TAlarms.sample(w: TWarnParams): Float;
begin
  t := FMod(t + DT, 240);
  var tt := t;
  // One beeper, the most urgent warning wins.
  var f: Float;
  var &on: Boolean;
  if w.pullUp then
  begin
    var c := FMod(tt, 0.24);
    if c < 0.09 then
    begin
      f := 1450;
      &on := true;
    end
    else
    begin
      f := 1050;
      &on := (c >= 0.12) and (c < 0.21);
    end;
  end
  else if w.dive > 0 then
  begin
    var rate := 3 + 5 * Min(w.dive, 1);
    f := 1250 + 250 * Min(w.dive, 1);
    &on := fract(tt * rate) < 0.5;
  end
  else if w.tooLow then
  begin
    var c := FMod(tt, 0.6);
    f := 900;
    &on := (c < 0.13) or ((c >= 0.2) and (c < 0.33));
  end
  else if w.sink then
  begin
    f := 760;
    &on := FMod(tt, 0.8) < 0.25;
  end
  else
  begin
    f := beepF;
    &on := false;
  end;
  beepF := f;
  var target: Float := 0;
  if &on then target := 1;
  beepEnv := beepEnv + RT(target - beepEnv) * envK;
  var &out: Float := 0;
  if beepEnv > 1e-4 then
  begin
    beepPh := fract(beepPh + f * DT);
    var x := TAU * beepPh;
    &out := &out + (Sin(x) + 0.3 * Sin(3 * x)) * beepEnv * 0.5;
  end;
  // Stall horn: a reedy note that comes in a few knots above the stall.
  var hornT: Float := 0;
  if w.stall > 0.02 then hornT := 0.45 + 0.55 * Min(w.stall, 1);
  hornEnv := hornEnv + RT(hornT - hornEnv) * envK * 0.5;
  if hornEnv > 1e-4 then
  begin
    vib := fract(vib + 5.5 * DT);
    hornPh := fract(hornPh + 1150 * (1 + 0.012 * Sin(TAU * vib)) * DT);
    var x := TAU * hornPh;
    &out := &out + (Sin(x) + 0.5 * Sin(2 * x) + 0.33 * Sin(3 * x) + 0.2 * Sin(4 * x)) * hornEnv * 0.32;
  end;
  // Overspeed clacker.
  var xk: Float := 0;
  if w.overspeed > 0 then
  begin
    clackPh := clackPh + 13 * DT;
    if clackPh >= 1 then
    begin
      clackPh := clackPh - 1;
      xk := 0.6 + 0.4 * Min(w.overspeed, 1);
    end;
  end;
  &out := &out + RT(clack[0].run(xk) + clack[1].run(xk) * 0.6) * 0.9;
  // Gear-up horn: on and off, twice a second.
  var g := w.gear and (FMod(tt, 0.5) < 0.3);
  var gT: Float := 0;
  if g then gT := 1;
  gearEnv := gearEnv + RT(gT - gearEnv) * envK;
  if gearEnv > 1e-4 then
  begin
    gearPh := fract(gearPh + 480 * DT);
    var y := TAU * gearPh;
    &out := &out + (Sin(y) + 0.33 * Sin(3 * y) + 0.2 * Sin(5 * y)) * gearEnv * 0.3;
  end;
  // Autopilot disconnect: three falling notes over and over, while it sounds.
  var aT: Float := 0;
  if w.apOff then aT := 1;
  apEnv := apEnv + RT(aT - apEnv) * envK;
  if apEnv > 1e-4 then
  begin
    var fas: TFloatArray := [1320, 1100, 880];
    var fa := fas[Trunc(tt * 9) mod 3];
    apPh := fract(apPh + fa * DT);
    var y := TAU * apPh;
    &out := &out + (Sin(y) + 0.25 * Sin(2 * y)) * apEnv * 0.28;
  end;
  result := &out;
end;

{ TThunder }

function bright(d: Float): Float;
begin
  result := kf(9000 / (1 + d / 350));
end;

constructor TThunder.Create(adelay, near, far, power, apan: Float; rng: TSynthRng);
begin
  near := Max(near, 30);
  far := Max(far, near + 50);
  var span := (far - near) / 343;
  var n := Trunc(Min(25 + span * 14, 300));
  var claps := NewArr;
  claps.push(Arr([0, 1.6, bright(near)]));
  for var i := 0 to n - 1 do
  begin
    var d := near + (far - near) * Pow(rng.u, 1.6);
    var u := rng.u;
    claps.push(Arr([(d - near) / 343, Pow(near / d, 0.7) * (0.2 + 1.5 * u * u * u), bright(d)]));
  end;
  claps.sort(lambda (a, b: Variant): Float => JNum(a[0]) - JNum(b[0]));
  ct := []; ca := []; ck := [];
  for var i := 0 to ArrLen(claps) - 1 do
  begin
    ct.Add(JNum(claps[i][0]));
    ca.Add(JNum(claps[i][1]));
    ck.Add(JNum(claps[i][2]));
  end;
  var close := 1 - smooth(400, 3500, near);
  // seconds since the first sound arrived (negative: still on its way)
  t := -adelay;
  next := 0;
  env := 0;
  roll := 0;
  k := bright(near);
  lp := [0.0, 0.0, 0.0, 0.0];
  crack := close * Min(power, 2);
  tear := mkHp(1800, 0.7);
  tearEnv := 0;
  boomPh := 0;
  pan := clamp(apan, -1, 1) * 0.7;
  // Not the physical fall-off: far thunder is all lows, which the ear
  // barely weighs, so it is held up enough to rumble under the engine.
  gain := Min(power, 2) * Min(Pow(4000 / (near + 1500), 0.45), 1.6);
  dur := span + 6 + near / 2500;
  envK := decay(0.13);
  rollK := kf(0.6);
  kTarget := kf(110);
  kK := kf(0.8);
  tearK := decay(0.012);
end;

function TThunder.sample(rng: TSynthRng): Float;
begin
  var tt := t;
  t := t + DT;
  if tt < 0 then exit(0);
  while (next < ct.Length) and (ct[next] <= tt) do
  begin
    var a := ca[next]; var kk := ck[next];
    env := env + a;
    // Brighter claps brighten the sound for a moment.
    k := Max(k, kk * (0.4 + 0.6 * Min(a / 1.6, 1)));
    next := next + 1;
  end;
  env := env * envK;
  roll := roll + RT(env - roll) * rollK;
  k := k + RT(kTarget - k) * kK;
  var x := rng.f * (env + roll * 2);
  var kk := k;
  lp[0] := lp[0] + RT(x - lp[0]) * kk;
  lp[1] := lp[1] + RT(lp[0] - lp[1]) * kk;
  lp[2] := lp[2] + RT(lp[1] - lp[2]) * kk;
  lp[3] := lp[3] + RT(lp[2] - lp[3]) * kk;
  // The low-passed noise loses level as it darkens: give some back.
  var y := lp[3] * Min(1 + 0.15 / Sqrt(kk), 14);
  // A deep boom under the first claps.
  boomPh := fract(boomPh + (38 + 25 * Exp(-tt * 3)) * DT);
  y := y + Sin(TAU * boomPh) * Min(env, 2) * 0.35 * Exp(-tt * 0.8);
  if crack > 0 then
  begin
    // The shock: a sharp N-wave, then the channel's segments tearing in a quick burst of cracks.
    if tt < 0.0025 then y := y + crack * 1.8
    else if tt < 0.005 then y := y - crack * 1.8;
    if (tt < 0.7) and (rng.u < 900 * Exp(-tt * 5) * DT) then tearEnv := tearEnv + crack * rng.range(0.3, 1);
    tearEnv := tearEnv * tearK;
    y := y + tear.run(rng.f * tearEnv) * 2.2;
  end;
  result := y * gain;
end;

function TThunder.done: Boolean;
begin
  result := t > dur;
end;

{ TRainSound }

constructor TRainSound.Create;
begin
  hiss := mkHp(1500, 0.6);
  hiss2 := mkLp(9000, 0.6);
  roar := mkBp(900, 0.5);
  panel := [mkRing(2300, 6), mkRing(4100, 5)];
  drum := mkRing(420, 3);
  knock := mkRing(3100, 4);
  outside := 0;
  inside := 0;
end;

procedure TRainSound.sample(p: TSynthParams; rng: TSynthRng);
begin
  outside := 0;
  inside := 0;
  var r := p.rain;
  if r < 0.002 then exit;
  var v := Max(p.airspeed, 0);
  var n := rng.f;
  var hs := hiss2.run(hiss.run(n));
  // Hail: hard stones clattering on the ground and the airframe, sparse
  // sharp knocks over the hiss (louder and denser in the cabin, on the skin).
  var hl := clamp(p.hail, 0, 1);
  var kn: Float := 0;
  if (hl > 0.002) and (rng.u < Min(hl * (90 + 25 * v) * DT, 1)) then
  begin
    kn := rng.range(0.4, 1);
    if rng.u < 0.15 then kn := kn * 2.5 else kn := kn * 1;
  end;
  var clack := knock.run(kn * (1 - p.cabin)) * 0.5 * Sqrt(hl);
  outside := hs * 0.09 * Sqrt(r) + clack;
  if p.cabin < 0.001 then exit;
  // Drops striking: a few hundred a second at rest, thousands at speed.
  var rate := r * (250 + 60 * v);
  var hit: Float := 0;
  if rng.u < Min(rate * DT, 1) then
  begin
    hit := rng.range(0.2, 1);
    if rng.u < 0.1 then hit := hit * 2 else hit := hit * 1;
  end;
  hit := hit + kn * 3 * p.cabin;
  var tick := panel[0].run(hit) * 0.16 + panel[1].run(hit) * 0.1 + drum.run(hit) * 0.12;
  var rr := roar.run(n) * r * 0.05 * smooth(15, 90, v);
  inside := tick * Sqrt(r) + rr + hs * 0.05 * r;
end;

{ TSoundWorld }

constructor TSoundWorld.Create;
begin
  lpBoom := 0;
  lpBoom2 := 0;
  lpWind := 0;
  booms := [];
  crackle := 0;
  thunder := [];
  echo := F32(Trunc(RATE * 2));
  echoPos := 0;
  echoLp := 0;
  taps := [];
  var ds: TFloatArray := [0.43, 0.97, 1.71];
  for var d in ds do taps.Add(Trunc(d * RATE));
  echoK := kf(500);
  l := 0;
  r := 0;
end;

procedure TSoundWorld.thunderSample(rng: TSynthRng);
begin
  l := 0;
  r := 0;
  if (thunder.Length = 0) and (Abs(echoLp) < 1e-5) then exit;
  var ll: Float := 0; var rr: Float := 0;
  var i := 0;
  while i < thunder.Length do
  begin
    var th := thunder[i];
    var y := th.sample(rng);
    ll := ll + y * Sqrt((1 - th.pan) * 0.5);
    rr := rr + y * Sqrt((1 + th.pan) * 0.5);
    if th.done then
    begin
      thunder[i] := thunder[thunder.Length - 1];
      thunder.SetLength(thunder.Length - 1);
    end
    else i := i + 1;
  end;
  // Echoes off the ground and the cloud base, 0.4..1.7 s later, darker.
  var n := Integer(echo.length); var e0 := echo; var pos := echoPos;
  var e := JNum(e0[(pos + n - taps[0]) mod n]) * 0.3 + JNum(e0[(pos + n - taps[1]) mod n]) * 0.22 + JNum(e0[(pos + n - taps[2]) mod n]) * 0.2;
  echoLp := echoLp + RT((ll + rr) * 0.5 + e * 0.45 - echoLp) * echoK;
  e0[pos] := echoLp;
  echoPos := (pos + 1) mod n;
  l := ll + e;
  r := rr + e;
end;

function TSoundWorld.sample(fire: Float; rng: TSynthRng): Float;
begin
  var &out: Float := 0;
  // A sub thump, a long low roar, and a crack at the front.
  var i := 0;
  while i < booms.Length do
  begin
    var b := booms[i];
    var t := b[0]; var p := b[1];
    var nz := rng.f;
    var cutoff := 0.004 + 0.07 * Exp(-t * 2.2);
    lpBoom := lpBoom + RT(nz - lpBoom) * cutoff;
    lpBoom2 := lpBoom2 + RT(lpBoom - lpBoom2) * 0.2;
    var roar := lpBoom2 * 9 * Exp(-t * 1.1);
    var thump := Sin(TAU * (30 * t + RT(22 * (1 - Exp(-t * 6))) / 6)) * Exp(-t * 3.5) * 1.3;
    var crack := nz * Exp(-t * 38) * 0.9;
    &out := &out + (roar + thump + crack) * Min(p, 2) * 0.55;
    b[0] := b[0] + DT;
    if t > 6 then
    begin
      booms[i] := booms[booms.Length - 1];
      booms.SetLength(booms.Length - 1);
    end
    else i := i + 1;
  end;
  // Fire: a soft roar and random pops.
  if fire > 0.01 then
  begin
    var w := rng.f;
    lpWind := lpWind + RT(w - lpWind) * 0.02;
    if rng.u > 0.99965 then crackle := 1;
    crackle := crackle * 0.995;
    &out := &out + (rng.f * crackle * 0.25 + lpWind * 0.5) * fire;
  end;
  result := &out;
end;

{ TCabin }

constructor TCabin.Create;
begin
  abs := [0.0, 0.0, 0.0, 0.0];
  absK := 1;
  engLp := [mkLp(650, 0.7), mkLp(900, 0.6)];
  engBoom := TBq.Create.peak(105, 1.3, 5);
  midLp := [0.0, 0.0];
  midK := kf(1800);
  buf := F32(ROOM);
  pos := 0;
  // A small, boxy room: a few early reflections (delays at 44.1 kHz, scaled to the rate).
  var TAPDEF: TFloatArray := [97, 0.22, -0.7, 131, 0.2, 0.7, 241, 0.15, -0.4, 283, 0.14, 0.5, 389, 0.1, -0.2, 433, 0.09, 0.3];
  taps := [];
  for var i := 0 to 5 do taps.Add([Min(MathRound((TAPDEF[3 * i] * RATE) / 44100), ROOM - 1), TAPDEF[3 * i + 1], TAPDEF[3 * i + 2]]);
end;

// ---------------------------------------------------------------- the parameters
function defaultParams: TSynthParams;
begin
  asm
    @result = {
      live: 0, master: 0, rpm: 0, power: 0, throttle: 0, health: 0, prop: 1, airspeed: 0, vne: 0, gLoad: 1,
      rough: 0, jolt: 0, buffet: 0, flutter: 0, gear: 1, gearMoving: 0, flaps: 0, flapsMoving: 0, rolling: 0, braking: 0,
      scrape: 0, foliage: 0, cracked: 0, cabin: 0, dist: 16, fire: 0, rain: 0, hail: 0, starter: 0, jet: 0, n1: 0,
      fighter: 0, burner: 0, warn: @defaultWarn(),
    };
  end;
end;

function defaultWarn: TWarnParams;
begin
  asm @result = { stall: 0, pullUp: false, dive: 0, tooLow: false, sink: false, overspeed: 0, gear: false, apOff: false }; end;
end;

// Smoothing time constants (s) of the parameters the sound follows.
var gSmoothNames: TStrArray;
function SMOOTH_NAMES: TStrArray;
begin
  if gSmoothNames.Length = 0 then
    gSmoothNames := ['live', 'master', 'rpm', 'power', 'throttle', 'health', 'prop', 'airspeed', 'gLoad', 'rough', 'jolt', 'buffet', 'flutter', 'gear',
      'gearMoving', 'flaps', 'flapsMoving', 'rolling', 'braking', 'scrape', 'foliage', 'cracked', 'cabin', 'dist', 'fire', 'rain', 'hail', 'starter', 'n1', 'burner'];
  result := gSmoothNames;
end;
function SMOOTH_TAUS: TFloatArray;
begin
  result := [0.12, 0.05, 0.04, 0.05, 0.05, 0.1, 0.1, 0.08, 0.05, 0.3, 0.04, 0.06, 0.06, 0.05,
    0.08, 0.05, 0.06, 0.05, 0.08, 0.06, 0.08, 0.2, 0.05, 0.08, 0.3, 0.6, 0.6, 0.03, 0.12, 0.1];
end;

{ TSynth }

constructor TSynth.Create(arate: Float = 48000; seed: Integer = $1234567);
begin
  setRate(arate);
  rate := arate;
  n := 0;
  rng := TSynthRng.Create(seed);
  t := defaultParams;
  p := defaultParams;
  events := NewArr;
  eng := TEngine.Create;
  jet := TJet.Create;
  fighter := TFighter.Create;
  wind := TWind.Create;
  body := TBody.Create;
  voices := [];
  alarms := TAlarms.Create;
  world := TSoundWorld.Create;
  rain := TRainSound.Create;
  thunderLp := [0.0, 0.0];
  thunderK := kf(700);
  cab := TCabin.Create;
  distGain := 1;
  lim := 0;
  limK := decay(0.15);
  dc := [mkHp(18, 0.7), mkHp(18, 0.7)];
  smoothK := [];
  for var tau in SMOOTH_TAUS do smoothK.Add(kt(tau));
  meter := JNull;
  outL := 0;
  outR := 0;
end;

procedure TSynth.setParams(params: Variant);
begin
  var tt := t;
  asm
    for (const k in @params) {
      if (k === 'warn') Object.assign((@tt).warn, (@params).warn);
      else if (k in @tt) (@tt)[k] = (@params)[k];
    }
  end;
end;

procedure TSynth.jump(params: Variant);
begin
  setParams(params);
  var tt := t; var pp := p; var names := SMOOTH_NAMES;
  asm
    for (const k of @names) (@pp)[k] = (@tt)[k];
    Object.assign((@pp).warn, (@tt).warn);
  end;
end;

procedure TSynth.event(e: Variant);
begin
  if ArrLen(events) < 64 then events.push(e);
end;

procedure TSynth.push(v: TVoice);
begin
  if voices.Length >= MAX_VOICES then
  begin
    // The one furthest through goes.
    var i := 0;
    for var j := 1 to voices.Length - 1 do
      if voices[j].t / voices[j].dur > voices[i].t / voices[i].dur then i := j;
    voices[i] := voices[voices.Length - 1];
    voices.SetLength(voices.Length - 1);
  end;
  voices.Add(v);
end;

function numOr(v: Variant; d: Float): Float;
begin
  if IsFiniteJS(v) then result := JNum(v) else result := d;
end;

procedure TSynth._event(e: Variant);
begin
  var r := rng;
  var s0 := numOr(e.s, 1);
  var ty := JStr(e.&type);
  if ty = 'boom' then world.booms.Add([0, s0])
  else if ty = 'snap' then
  begin
    var s := Min(s0, 2);
    var pn := r.range(-0.6, 0.6);
    var fa := r.range(500, 900); var fb := r.range(1300, 2600);
    push(TVoice.Create(0.45, pn, MID).strike(0.9 * s).res(fa, fb, 35, 45, 0.35, 0.25).pulses(300, 30, true, 0.35 * s).noise(2800, 1100, 0.8, 1.6 * s, 0.1).tone(55, 38, 0.7 * s, 0.12));
  end
  else if ty = 'bump' then
  begin
    var s := Min(s0, 3);
    var pn := r.range(-0.3, 0.3);
    var tf := r.range(50, 70);
    var v := TVoice.Create(0.3, pn, STRUCT).tone(tf, 40, 0.35 * s, 0.07).noise(260, 180, 1, 0.9 * s, 0.03).pulses(70, 10, true, 0.6 * Min(s, 1.5));
    var fa := r.range(1900, 2600); var fb := r.range(3000, 3800);
    push(v.res(fa, fb, 7, 8, 0.05, 0.035));
  end
  else if ty = 'touch' then
  begin
    var s := clamp(s0 / 2.5, 0.15, 2);
    var k1 := r.range(0.01, 0.06);
    var ks: TFloatArray := [0, k1];
    var pns: TFloatArray := [-0.4, 0.4];
    for var i := 0 to 1 do
    begin
      var f0 := r.range(2200, 2700);
      push(TVoice.Create(0.28, pns[i], MID).delay(ks[i]).noise(f0, f0 * 0.6, 3.5, 2.5 * s, 0.08).tone(62, 42, 0.45 * s, 0.09));
    end;
  end
  else if ty = 'clunk' then
  begin
    var s := s0;
    var pn := r.range(-0.2, 0.2);
    var v := TVoice.Create(0.2, pn, STRUCT).tone(88, 70, 0.4 * s, 0.05).noise(900, 700, 1.2, 1.0 * s, 0.012).strike(0.5 * s);
    var fa := r.range(600, 700); var fb := r.range(1350, 1500);
    push(v.res(fa, fb, 10, 12, 0.08, 0.05));
  end
  else if ty = 'crunch' then
  begin
    var s := Min(s0, 2);
    var pn := r.range(-0.5, 0.5);
    var v := TVoice.Create(0.6, pn, MID).pulses(160, 15, true, 0.9 * s);
    var fa := r.range(800, 1100); var fb := r.range(2200, 3000);
    push(v.res(fa, fb, 3, 4, 0.4, 0.25).noise(4200, 3000, 0.7, 0.8 * s, 0.25).tone(70, 45, 0.5 * s, 0.06));
  end
  else if ty = 'splash' then
  begin
    var s := Min(s0, 2);
    var pn := r.range(-0.3, 0.3);
    // The slap: a dull thump with a burst of torn water.
    var tf := r.range(42, 55);
    var slap := TVoice.Create(1.4, pn, MID).tone(tf, 28, 0.9 * s, 0.2).noise(1100, 240, 0.6, 2.4 * s, 0.3);
    // The sheet thrown up roaring as it breaks into spray.
    var sheet := TVoice.Create(2.6, -pn, MID).noise(2400, 650, 0.5, 1.3 * s, 0.8);
    // Then it rains back down: a hiss and a patter of drops.
    var dl := r.range(0.7, 1.1) * Sqrt(s);
    var rn := TVoice.Create(3.6, pn * 0.5, MID).delay(dl).noise(5200, 2600, 0.6, 0.55 * s, 1.6).pulses(900, 60, true, 0.5 * s);
    var fa := r.range(2600, 3400); var fb := r.range(5000, 6500);
    rn.res(fa, fb, 2.5, 3, 0.12, 0.08);
    push(slap);
    push(sheet);
    push(rn);
  end
  else if ty = 'click' then
  begin
    // (web port) a switch, knob or lever in the cockpit: a hard plastic tick close by.
    var s := clamp(s0, 0.1, 2);
    var kind := 'switch';
    if Truthy(e.kind) then kind := JStr(e.kind);
    var pn: Float;
    if IsNullish(e.pan) then pn := r.range(-0.3, 0.3) else pn := JNum(e.pan);
    pn := clamp(pn, -1, 1);
    var v: TVoice;
    if kind = 'knob' then
    begin
      v := TVoice.Create(0.05, pn, STRUCT).strike(0.5 * s);
      var fa := r.range(1700, 2000); var fb := r.range(3300, 3700);
      v.res(fa, fb, 14, 16, 0.22, 0.12).noise(4500, 3500, 1.5, 0.25 * s, 0.003);
    end
    else if kind = 'lever' then
    begin
      v := TVoice.Create(0.09, pn, STRUCT).strike(0.6 * s);
      var fa := r.range(850, 1000); var fb := r.range(2000, 2300);
      v.res(fa, fb, 10, 12, 0.25, 0.12).tone(140, 110, 0.12 * s, 0.02).noise(2500, 1800, 1.2, 0.3 * s, 0.006);
    end
    else
    begin
      v := TVoice.Create(0.06, pn, STRUCT).strike(0.9 * s);
      var fa := r.range(2700, 3100); var fb := r.range(5000, 5600);
      v.res(fa, fb, 18, 22, 0.3, 0.16).noise(5500, 4500, 1.5, 0.45 * s, 0.003);
    end;
    push(v);
  end
  else if ty = 'thunder' then
  begin
    if world.thunder.Length >= 12 then world.thunder.Delete(0);
    var near := numOr(e.near, 3000);
    var dl: Float;
    if IsNullish(e.delay) then dl := near / 343 else dl := JNum(e.delay);
    world.thunder.Add(TThunder.Create(Max(dl, 0), near, numOr(e.far, near + 4000), numOr(e.power, 1), numOr(e.pan, 0), r));
  end;
end;

procedure TSynth.creak(intensity: Float);
begin
  var r := rng;
  var pn := r.range(-0.8, 0.8);
  var v: TVoice;
  if r.u < 0.6 then
  begin
    var f0 := r.range(40, 180);
    var dur := r.range(0.12, 0.6);
    var f1 := f0 * r.range(0.6, 1.6);
    v := TVoice.Create(dur, pn, STRUCT).pulses(f0, f1, false, intensity);
    var fa := r.range(450, 1500); var fb := r.range(1600, 2600); var qa := r.range(10, 15);
    v.res(fa, fb, qa, 12, 0.09, 0.04);
  end
  else
  begin
    var f0 := r.range(12, 35);
    var fr := r.range(150, 420);
    var dur := r.range(0.4, 1.2);
    var f1 := f0 * r.range(0.7, 1.4);
    v := TVoice.Create(dur, pn, STRUCT).pulses(f0, f1, false, intensity * 1.3);
    v.res(fr, fr * 2.4, 7, 9, 0.16, 0.07);
  end;
  push(v);
end;

procedure TSynth.control;
begin
  var ev := events;
  events := NewArr;
  for var i := 0 to ArrLen(ev) - 1 do _event(ev[i]);
  var tt := t; var pp := p; var names := SMOOTH_NAMES; var ks := smoothK;
  asm
    for (let i = 0; i < (@names).length; i++) {
      const k = (@names)[i];
      (@pp)[k] += ((@tt)[k] - (@pp)[k]) * (@ks)[i];
    }
  end;
  p.vne := t.vne;
  p.jet := t.jet;
  p.fighter := t.fighter;
  if t.health <= 0 then p.health := 0;
  var dw := defaultWarn;
  if p.live < 0.01 then ObjAssign(Variant(p.warn), Variant(dw)) else ObjAssign(Variant(p.warn), Variant(t.warn));

  if (p.jet > 0.5) and (p.fighter > 0.5) then fighter.control(p)
  else if p.jet > 0.5 then jet.control(p)
  else eng.control(p);
  wind.control(p);
  body.control(p);
  for var v in voices do v.control;
  // Distance: about -6 dB per doubling past the chase camera's usual spot, and the air soaks up the highs.
  var d := Max(p.dist, 1);
  distGain := Min(24 / (d + 8), 1.25);
  cab.absK := kf(20000 / (1 + d / 70));

  // Creaks: more the harder the airframe is worked.
  if p.live > 0.5 then
  begin
    var v := p.airspeed;
    var vne: Float := 83.9;
    if p.vne > 0 then vne := p.vne;
    var over := smooth(0.82 * vne, vne + 15, v);
    var g := smooth(2.8, 5.5, Abs(p.gLoad)) + smooth(-0.5, -2.5, p.gLoad);
    var rough := smooth(0.5, 4, p.rough) * smooth(20, 60, v);
    var stress := over * 2.5 + g * 2.5 + rough * 0.5 + Min(p.jolt, 2) * 2 + p.buffet * 0.8 + Min(p.flutter, 1) * 2;
    if rng.u < stress * 1.6 * TICK_DT then
    begin
      var k := rng.range(0.5, 1);
      creak(Min(0.3 + 0.35 * stress, 1.2) * k);
    end;
  end;
end;

procedure TSynth.process(L, R: Variant; n, off: Integer);
begin
  if RATE <> rate then setRate(rate);
  for var i := 0 to n - 1 do
  begin
    if Self.n mod TICK = 0 then control;
    Self.n := (Self.n + 1) mod $40000000;
    _sample;
    L[off + i] := outL;
    R[off + i] := outR;
  end;
end;

procedure TSynth._sample;
begin
  var pp := p; var r0 := rng;
  var ex: Float := 0; var prop: Float := 0; var mech: Float := 0; var start: Float := 0;
  var isJet := pp.jet > 0.5;
  if (pp.live > 0.001) and (pp.rpm > 1) then
  begin
    if isJet and (pp.fighter > 0.5) then ex := fighter.sample(pp, r0)
    else if isJet then ex := jet.sample(pp, r0)
    else
    begin
      eng.sample(pp, r0);
      ex := eng.ex; prop := eng.prop; mech := eng.mechOut; start := eng.start;
    end;
  end;
  wind.sample(pp, r0);
  var w := wind.&out;
  body.sample(pp, r0);
  var b := body.&out;
  var sl := b[0]; var sr := b[1]; var ml := b[2]; var mr := b[3];
  var i := 0;
  while i < voices.Length do
  begin
    var v := voices[i];
    var y := v.sample(r0);
    var l := y * Sqrt((1 - v.pan) * 0.5); var r := y * Sqrt((1 + v.pan) * 0.5);
    if v.bus = STRUCT then
    begin
      sl := sl + l;
      sr := sr + r;
    end
    else
    begin
      ml := ml + l;
      mr := mr + r;
    end;
    if v.done then
    begin
      voices[i] := voices[voices.Length - 1];
      voices.SetLength(voices.Length - 1);
    end
    else i := i + 1;
  end;

  // Outside: everything, fading and dulling with distance; the airframe's creaks barely carry.
  var c := cab;
  var dg := distGain;
  var wg := Min(Sqrt(dg), 1);
  var jk: Float := 1;
  if isJet then jk := 3.2;
  var en := (ex + prop * 1.1 + mech * 0.6 + start * 0.8) * jk;
  var el := (en + ml + sl * 0.3) * dg + w[0] * wg;
  var er := (en + mr + sr * 0.3) * dg + w[1] * wg;
  var k := c.absK; var a := c.abs;
  a[0] := a[0] + RT(el - a[0]) * k;
  a[1] := a[1] + RT(a[0] - a[1]) * k;
  a[2] := a[2] + RT(er - a[2]) * k;
  a[3] := a[3] + RT(a[2] - a[3]) * k;
  el := a[1];
  er := a[3];

  // Inside: the engine through the firewall with the cabin booming along,
  // the propeller's beat strong, the outside noises dulled, the airframe right there.
  var il: Float := 0; var ir: Float := 0;
  if pp.cabin > 0.001 then
  begin
    // (An airliner's flight deck is far ahead of its engines, and well insulated.)
    // (A fighter's engines are right behind the seat: more of them comes through the airframe.)
    var ik: Float := 1;
    if isJet then
      if pp.fighter > 0.5 then ik := 1.3 else ik := 0.18;
    var ie := (ex * 1.0 + prop * 1.5 + mech * 0.3) * ik;
    ie := c.engLp[0].run(ie);
    ie := c.engLp[1].run(ie);
    // (the starter is bolted to the engine just ahead of the firewall: its whine comes through)
    ie := c.engBoom.run(ie) * 0.75 + ex * 0.03 + start * 0.5;
    c.midLp[0] := c.midLp[0] + RT(ml - c.midLp[0]) * c.midK;
    c.midLp[1] := c.midLp[1] + RT(mr - c.midLp[1]) * c.midK;
    il := ie + w[2] + c.midLp[0] * 0.8 + sl;
    ir := ie + w[3] + c.midLp[1] * 0.8 + sr;
    var m := (il + ir) * 0.5;
    c.buf[c.pos] := m;
    for var tp in c.taps do
    begin
      var e := JNum(c.buf[(c.pos + ROOM - Integer(tp[0])) mod ROOM]) * tp[1];
      il := il + e * (1 - tp[2]) * 0.5;
      ir := ir + e * (1 + tp[2]) * 0.5;
    end;
    c.pos := (c.pos + 1) mod ROOM;
  end;
  var x := pp.cabin;
  var l := (el * (1 - x) + il * x) * pp.live;
  var r := (er * (1 - x) + ir * x) * pp.live;

  // The world, and the warnings (louder in the cockpit, where the speaker is).
  var wd := world.sample(pp.fire, r0);
  l := l + wd;
  r := r + wd;
  // Thunder: in the cockpit heard through the airframe, muffled.
  world.thunderSample(r0);
  var tl := world.l; var tr := world.r;
  var kc := thunderK;
  thunderLp[0] := thunderLp[0] + RT(tl - thunderLp[0]) * kc;
  thunderLp[1] := thunderLp[1] + RT(tr - thunderLp[1]) * kc;
  l := l + RT(tl * (1 - x) + thunderLp[0] * x * 0.9);
  r := r + RT(tr * (1 - x) + thunderLp[1] * x * 0.9);
  // Rain: all round outside; on the glass and roof inside.
  rain.sample(pp, r0);
  var ro := rain.outside; var ri := rain.inside;
  var rn := ro * (1 - x) + ri * x;
  l := l + rn;
  r := r + RT(rn * 0.9 + ro * 0.1 * (1 - x));
  var alarm := alarms.sample(pp.warn) * (0.55 + 0.45 * x) * 0.32;
  l := l + alarm;
  r := r + alarm;

  if Truthy(meter) then
  begin
    var vals: TFloatArray := [ex, prop, mech, w[0], w[2], sl, ml, alarm, l, start];
    for var j := 0 to vals.Length - 1 do meter[j] := JNum(meter[j]) + vals[j] * vals[j];
  end;
  // Master: a gentle limiter, then a soft clip.
  l := dc[0].run(l) * pp.master * 0.8;
  r := dc[1].run(r) * pp.master * 0.8;
  var pk := Max(Abs(l), Abs(r));
  if pk > lim then lim := pk else lim := lim * limK;
  var g: Float := 1;
  if lim > 0.8 then g := 0.8 / lim;
  outL := TanhF(l * g);
  outR := TanhF(r * g);
end;

end.
