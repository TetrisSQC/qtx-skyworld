unit sw.gauges;

// 1:1 port of NativeJS/src/gauges.js
// What the instruments show, as against what the aircraft is doing (port of
// src/gauges.rs). Each instrument has its own workings, and with them its own
// lag and errors:
//
// - the vertical speed indicator reads a leak across a calibrated orifice,
//   so it trails the climb or descent by several seconds;
// - the attitude indicator is a vacuum-driven gyro held level by pendulous
//   vanes that erect it toward the apparent vertical a few degrees a minute.
//   After a long turn it is a little out; with the engine stopped the
//   suction goes, the rotor runs down over minutes and the horizon wanders off;
// - the heading indicator is a free gyro: it drifts and has to be set to the
//   compass now and then (`syncDg`, key K);
// - the wet compass card hangs on a pivot in fluid: in a bank or while the
//   speed changes it tilts and the steep dip of the Earth's field pulls it
//   off (the turning and acceleration errors), and it swings before settling;
// - the turn coordinator's gyro is canted, so it also shows roll rate; the
//   ball is pushed about by the sideways force;
// - fuel gauges slosh, temperatures take minutes to come up, pressures and
//   the alternator follow the revs.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.plane;

type
  TGauges = class
  public
    asi, alt, vsi: Float;
    // the attitude gyro's idea of "up" (planet frame), its rotor speed (0..1)
    gyroUp: TVec;
    spin: Float;
    // heading indicator: offset from true heading (deg), and its drift (deg/s)
    dgOff, dgDrift: Float;
    // compass card: shown heading (deg) and its swing rate
    card, cardV: Float;
    tc, ball, ballV: Float;
    fuel: TFloatArray;
    oilT, cht, oilP, egt, mp, rpm, suction, amps: Float;
    seed: Integer;
    t: Float;
    // a blocked pitot tube: [airspeed, altitude] it was blocked at; a blocked static port: the altitude it holds
    pitotHold: Variant;
    staticHold: Variant;
    // Everything reading true and settled (a fresh start).
    constructor Create(p: TPlane; aseed: Float = 1);
    // Set the heading indicator to the compass (what a pilot does every so often).
    procedure syncDg(p: TPlane);
    // Advance by `dt` of game time.
    procedure update(dt: Float; p: TPlane);
    function cylinderHeadF: Float;
    // The instrument readings as the aircraft shader takes them: {rows: [5][4], card}.
    function readings(p: TPlane): Variant;
  end;

// Small deterministic noise (a few octaves of sines), -1..1.
function wobble(t, s: Float): Float;
function wrap(a: Float): Float;

implementation

function DEG: Float; begin result := 180 / PI; end;

function clampG(x, a, b: Float): Float;
begin
  if x < a then result := a else if x > b then result := b else result := x;
end;

function wobble(t, s: Float): Float;
begin
  result := clampG(Sin(t * 1.7 + s) * 0.5 + Sin(t * 3.1 + s * 2.3) * 0.3 + Sin(t * 7.3 + s * 5.1) * 0.2, -1, 1);
end;

function lag(v, &to, tau, dt: Float): Float;
begin
  result := v + (&to - v) * (1 - Exp(-dt / Max(tau, 1e-3)));
end;

function wrap(a: Float): Float;
begin
  result := RemEuclid(a + 180, 360) - 180;
end;

function smooth(a, b, x: Float): Float;
begin
  var t := clampG((x - a) / (b - a), 0, 1);
  result := t * t * (3 - 2 * t);
end;

type
  TTruth = record
    iasKt, altFt, vsFpm, hdg, rpm, mp, oilT, cht, oilP, egt, suction: Float;
  end;

// What the instruments are trying to show at this instant.
function truth(p: TPlane): TTruth;
begin
  var h := posToLla(p.pos)[2];
  var en := enu(p.pos);
  var e := en[0]; var n := en[1]; var u := en[2];
  var f := p.forward;
  var rpm := (p.propRate * 60) / TAU;
  var running := smooth(250, 600, rpm);
  var thr := p.throttle;
  var eng := clampG(p.dmg.engine, 0, 1);
  var c172 := JNum(p.spec.id) = 0;
  // Manifold pressure: the outside air's, less what the throttle plate holds
  // back while the engine draws; stopped, it reads the outside air.
  var amb := 29.92 * pressureRatio(h);
  var mp := amb - amb * Max(0.62 - 0.6 * thr, 0) * running;
  var ias := p.ias;
  result.iasKt := ias * 1.94384;
  result.altFt := h * 3.28084;
  result.vsFpm := dot(p.vel, u) * 196.85;
  result.hdg := RemEuclid(ArcTan2(dot(f, e), dot(f, n)) * DEG, 360);
  result.rpm := rpm;
  result.mp := mp;
  var cowl1: Float := 0; var cowl2: Float := 0;
  if c172 then
  begin
    cowl1 := 20 * (1 - p.cowlFlaps);
    cowl2 := 60 * (1 - p.cowlFlaps);
  end;
  result.oilT := 120 + (55 + 25 * thr + 90 * (1 - eng) + cowl1) * running;
  // Cylinder heads answer combustion and cooling airflow faster than the oil.
  var runK: Float := 0;
  if p.running then runK := 1;
  result.cht := 60 + (220 + 110 * Min(p.power, 1.2) - 35 * Min(ias / 55, 1.5) + 45 * Max(0.7 - p.mixture, 0) + cowl2) * runK;
  result.oilP := (22 + 58 * smooth(500, 2300, rpm)) * Sqrt(eng) * running;
  result.egt := (0.45 + 0.3 * thr) * running;
  // The engine-driven vacuum pump: about 5 in. Hg from a fast idle up.
  if p.sys.fail.vacuum then result.suction := 0
  else result.suction := 5.2 * Sqrt(smooth(250, 1000, rpm)) * (0.4 + 0.6 * eng);
end;

constructor TGauges.Create(p: TPlane; aseed: Float = 1);
begin
  var tr := truth(p);
  var s := FMod(Abs(Floor(aseed)), 1000) * 0.001;
  asi := tr.iasKt;
  alt := tr.altFt;
  vsi := tr.vsFpm;
  gyroUp := normalize(p.pos);
  if tr.rpm > 300 then spin := 1 else spin := 0;
  dgOff := 0;
  // A gyro that wanders up to about 3 degrees in 15 minutes.
  dgDrift := ((s - 0.5) * 2 * 3) / 900;
  card := tr.hdg;
  cardV := 0;
  tc := 0;
  ball := 0;
  ballV := 0;
  fuel := [21.0, 19.5];
  oilT := tr.oilT;
  cht := tr.cht;
  oilP := tr.oilP;
  egt := tr.egt;
  mp := tr.mp;
  rpm := tr.rpm;
  suction := tr.suction;
  amps := 0;
  var sd: Integer;
  asm @sd = Math.floor(@aseed) | 1; end;
  seed := sd;
  t := 0;
  pitotHold := JNull;
  staticHold := JNull;
end;

procedure TGauges.syncDg(p: TPlane);
begin
  dgOff := wrap(card - truth(p).hdg);
end;

procedure TGauges.update(dt: Float; p: TPlane);
begin
  if not (dt > 0) then exit;
  t := t + dt;
  var tt := t;
  var tr := truth(p);
  var lat := posToLla(p.pos)[0];
  var en := enu(p.pos);
  var e := en[0]; var n := en[1]; var u := en[2];
  var sfW := qRotate(p.rot, p.sf);
  var g := Max(vlength(sfW), 0.5);
  var fail := p.sys.fail;

  // Pitot-static: the airspeed needle and altimeter a touch behind, the VSI
  // well behind. A blocked static port holds the altimeter where it was and
  // stills the VSI; a blocked pitot (drain blocked too) traps the air in it,
  // so the airspeed reads what it was plus the change in altitude.
  var ias := tr.iasKt; var altV := tr.altFt; var vs := tr.vsFpm;
  if fail.staticPort then
  begin
    if IsNullish(staticHold) then staticHold := alt;
    altV := JNum(staticHold);
    vs := 0;
  end else staticHold := JNull;
  // (an iced-over pitot tube, sw.icing, reads like a blocked one)
  if fail.pitot or ((p.ice <> nil) and p.ice.pitotBlocked) then
  begin
    if IsNullish(pitotHold) then pitotHold := Arr([asi, altV]);
    var a0 := JNum(pitotHold[0]); var h0 := JNum(pitotHold[1]);
    ias := Max(a0 + (altV - h0) / 100, 0);
  end else pitotHold := JNull;
  asi := lag(asi, ias, 0.25, dt);
  alt := lag(alt, altV, 0.35, dt);
  vsi := lag(vsi, vs, 2.6, dt);

  // Vacuum system and the attitude gyro.
  suction := lag(suction, tr.suction, 0.8, dt);
  var wantSpin := clampG(suction / 3.8, 0, 1);
  var tauS: Float := 200;
  if wantSpin > spin then tauS := 40;
  spin := lag(spin, wantSpin, tauS, dt);
  // The erecting vanes pull the gyro toward the apparent vertical (about
  // 3 degrees a minute at full speed); they only work with air through them.
  var appar := scale(sfW, 1 / g);
  var erect := (3 / DEG / 60) * smooth(0.5, 0.9, spin) * dt;
  var err := cross(gyroUp, appar);
  var el := vlength(err);
  if el > 1e-9 then
  begin
    var a := Min(ArcSin(Min(el, 1)), erect);
    gyroUp := qRotate(qAxisAngle(scale(err, 1 / el), a), gyroUp);
  end;
  // A slow rotor is no longer rigid: it precesses away, faster the slower it turns.
  var loose := (1 - smooth(0.25, 0.75, spin)) * 0.25 * dt;
  if loose > 0 then
  begin
    var s := seed * 1e-3;
    var wob := add(scale(e, wobble(tt * 0.13, s)), scale(n, wobble(tt * 0.11, s + 4)));
    gyroUp := normalize(add(gyroUp, scale(wob, loose)));
  end;
  // Keep it near the local vertical as the planet curves under it.
  if clampG(dot(gyroUp, u), -1, 1) > 0.9999995 then gyroUp := u;

  // Heading indicator: a free gyro wandering off, worse as the suction fails.
  dgOff := wrap(dgOff + (dgDrift + (1 - spin) * 0.15 * wobble(tt * 0.05, 7)) * dt);

  // The compass card hangs square to the apparent gravity and points along
  // the field's component in its own plane; it reads true here (no
  // variation in this world) with the dip of a dipole field.
  var dip := ArcTan(2 * Tan(lat));
  var b := sw.math.sub(scale(n, Cos(dip)), scale(u, Sin(dip)));
  var cn := appar;
  var bpRaw := sw.math.sub(b, scale(cn, dot(b, cn)));
  var bl := vlength(bpRaw);
  var f := p.forward;
  var fp := sw.math.sub(f, scale(cn, dot(f, cn)));
  if (bl > 1e-12) and (vlength(fp) > 1e-3) then
  begin
    var bp := scale(bpRaw, 1 / bl);
    var ee := cross(bp, cn);
    var reading := ArcTan2(dot(fp, ee), dot(fp, bp)) * DEG;
    // A damped pendulum in fluid: it swings and overshoots a little.
    var w0 := 2.2; var zeta := 0.32;
    cardV := cardV + (w0 * w0 * wrap(reading - card) - 2 * zeta * w0 * cardV) * dt;
    card := RemEuclid(card + cardV * dt, 360);
  end;

  // Turn coordinator: a gyro canted 30 degrees, so it feels the roll rate
  // as well; electric, so it keeps going without suction (but not without power).
  var yawR := -p.omega[1];
  var rollR := -p.omega[2];
  var rate := ((yawR * 0.866 + rollR * 0.5) * DEG) / 0.866;
  if p.sys.powered then tc := lag(tc, rate, 0.12, dt) else tc := lag(tc, 0, 20, dt);
  // The ball rolls to where the apparent gravity is, damped by its fluid.
  var ballTo := ArcTan2(-p.sf[0], Max(p.sf[1], 0.5)) / 0.14;
  var bw0 := 9.0; var bzeta := 0.65;
  ballV := ballV + (bw0 * bw0 * (ballTo - ball) - 2 * bzeta * bw0 * ballV) * dt;
  ball := clampG(ball + ballV * dt, -1.15, 1.15);
  if Abs(ball) >= 1.15 then ballV := 0;

  // Fuel: what is left, sloshing about under the sideways and vertical loads.
  // (Electric gauges: without power they drop to empty.) US gallons a tank (avgas, 0.72 kg/l).
  var side := -p.sf[0] / 9.81;
  var vert := p.sf[1] / 9.81 - 1;
  var gal: Float := 0;
  if p.sys.powered then gal := p.fuel / 0.72 / 3.785 / 2;
  var sigmaW := p.air.sigmaW;
  var slosh := function (s, k: Float): Float
    begin
      result := s * (1 + 0.22 * side * k - 0.08 * vert) + (0.25 * wobble(tt * 0.9, k * 3) * Min(sigmaW, 3)) / 3;
    end;
  fuel[0] := lag(fuel[0], slosh(gal * 1.02, -1), 1.4, dt);
  fuel[1] := lag(fuel[1], slosh(gal * 0.98, 1), 1.4, dt);

  // Engine: oil takes minutes, EGT seconds; pressure and revs follow at
  // once (the tach needle quivers a little).
  oilT := lag(oilT, tr.oilT, 140, dt);
  cht := lag(cht, tr.cht, 45, dt);
  oilP := lag(oilP, tr.oilP, 0.6, dt);
  egt := lag(egt, tr.egt, 3, dt);
  mp := lag(mp, tr.mp, 0.25, dt);
  rpm := lag(rpm, tr.rpm, 0.12, dt);
  // The ammeter: the battery's current, charging or not.
  amps := lag(amps, clampG(p.sys.elec.amps, -60, 60), 1.5, dt);
end;

function TGauges.cylinderHeadF: Float;
begin
  result := cht;
end;

function TGauges.readings(p: TPlane): Variant;
begin
  var tr := truth(p);
  var f := p.forward;
  var r := p.right;
  var up := p.up;
  var gu := gyroUp;
  var pitch := ArcSin(clampG(dot(f, gu), -1, 1)) * DEG;
  var bank := ArcTan2(-dot(r, gu), dot(up, gu)) * DEG;
  var jitter := wobble(t * 23, 1.3) * 6 * smooth(300, 800, rpm);
  result := NewObj;
  result.rows := Arr([
    Arr([asi, alt, vsi, RemEuclid(tr.hdg + dgOff, 360)]),
    Arr([pitch, bank, tc, clampG(ball, -1, 1)]),
    Arr([Max(rpm + jitter, 0), mp, Max(fuel[0], 0), Max(fuel[1], 0)]),
    Arr([oilT, oilP, egt, amps]),
    Arr([suction, 0, 0, 0])
  ]);
  result.card := card;
end;

end.
