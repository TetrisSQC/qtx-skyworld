unit sw.aircraft.a350_spec;

// 1:1 port of NativeJS/src/aircraft/a350_spec.js
// The Airbus A350-941 `Spec` (port of SPEC in src/aircraft/a350/mod.rs): the
// A350-900 with Rolls-Royce Trent XWB-84 engines, weight variant WV000, the
// long-range twin-aisle airliner, 220 t, Mach 0.85 cruise, a 140 kt approach.
// Numbers are copied verbatim from the Rust; its comments give the sources
// (Airbus's A350 Aircraft Characteristics rev. 16; EASA TCDS A.151 and
// E.111: MTOW 268 t, MLW 205 t, 374.5 kN take-off thrust; ICAO emissions
// databank 01P18RR124 for the fuel flows), and docs/a350-airframe.md the
// estimates (CG range, inertia, drag polar, lift curve, flap effect, spool
// rates, oleos and brakes).
//
// The Rust flies it on the surface-element rig (aero.rs `RIG`) under an
// Airbus normal law (`LAW`); neither is ported. Here it flies on the shared
// handling model like the 747, with the Spec's own lift curve and polar (what
// the rig was fitted to) and `fbwG` holding the side-stick to 2.5 g. CONF
// 1+F (the flaps out with lever 1 on the ground, back in at 210 kt) is not
// modelled: lever 1 is CONF 1, slats only, as in the air.
//
// omitted: the model `build` (sw.aircraft.a350_model), liveries and stills
// (sw.aircraft.liveries), `hole`, `groups`, `rig`, `law`.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.aircraft.spec, sw.airframe, sw.aircraft.a350_model, sw.aircraft.a350_deck;

function A350: TSpec;

implementation

var
  FA350: Variant;

function a350WingSect(x: Float): TSect;
begin
  result := wingSect(x);
end;

function a350FuseV(z: Float): TVec;
begin
  result := a350Fuse(z);
end;

function seesA350(e, d: Variant): Boolean;
begin
  result := seesInside(TVec(e), TVec(d));
end;

// The tyres meet the ground with the oleos fully extended 25 cm below it:
// they settle that far under the aircraft's weight at rest (an estimate).
function GROUND_Y: Float; begin result := -0.25 - CG_H; end;
// Radii of the 1050x395R16 and 1400x530R23 tyres (m).
function NOSE_R: Float; begin result := 0.525; end;
function MAIN_R: Float; begin result := 0.7; end;
// The nose axle 4.63 m behind the radome's tip; the main bogies' middles
// 33.295 m, 5.30 m either side (the AC).
function NOSE_AXLE_Z: Float; begin result := bz(4.63); end;
function MAIN_AXLE_Z: Float; begin result := bz(33.295); end;
function MAIN_X: Float; begin result := 5.3; end;

// The legs' springs, dampers, tyres and brakes (mod.rs `main_leg`; estimates).
function mainLeg(x: Float; const name: String; kick: Float): Variant;
begin
  var o := NewObj;
  o.at := v3(x, GROUND_Y, MAIN_AXLE_Z); o.wheelR := MAIN_R; o.travel := 0.55; o.k := 3.96e6; o.c := 6.9e5; o.nfMax := 9.0e6;
  o.steer := 0; o.brakes := true;
  o.sideK := 1.3e6; o.sideMu := 0.8; o.rollK := 2.4e4; o.rollMu := 0.012; o.brakeK := 6.5e5; o.brakeMu := 0.5;
  o.foldVn := 5.0; o.foldKick := v3(0.3, 0.0, kick); o.name := name;
  result := leg(o);
end;

function contact(const p: TVec; const part: String): Variant; overload;
begin
  result := Arr([p, part]);
end;

function contact(const p: TVec; const part: String; side: Integer): Variant; overload;
begin
  result := Arr([p, part, side]);
end;

function A350: TSpec;
begin
  if not IsUndef(FA350) then exit(FA350);
  var KT_ := RT(1.0) / 1.94384; // m/s per knot (the JS module's own KT)
  var s := NewObj;
  s.id := 12;
  s.name := 'Airbus A350-900';
  s.keys := Arr(['a350', 'a359', 'a350-900', 'airbus']);
  s.blurb := 'Long-range twin-aisle airliner, 220 t. Mach 0.85 cruise at 35-43,000 ft; fly-by-wire, slats and flaps 1/2/3/FULL, about 140 kt approach. / speedbrake, Z reversers, canopy key: door 1L.';
  // The house scheme's paint pictures: six views side by side.
  var paint := NewObj;
  paint.url := 'aircraft/a350_paint.jpg'; paint.views := 6; paint.span := 66.0; paint.length := 68.4;
  paint.centre := V2(RT(30.93) - 33.4, 8.6 - CG_H); paint.relief := 1.0; paint.sheen := 0.0;
  s.paint := Frozen(paint);

  // ---- geometry the flight and damage models need
  s.span := W_X1;
  asm (@s).wingSect = @a350WingSect; (@s).fuse = @a350FuseV; end;
  s.aileron := V2(20.1, 29.0);
  s.tank := V2(3.0, 27.0);
  var tail := NewObj;
  tail.finY0 := by(7.84);
  tail.finH := RT(17.26) - 7.84;
  tail.rudderY0 := by(8.1);
  tail.rudderH := RT(16.95) - 8.1;
  tail.stabRoot := 1.3;
  tail.elevRoot := 1.3;
  tail.breakZ := V2(bz(55.0), bz(58.0));
  tail.finBase := v3(0.0, by(7.84), bz(58.4));
  tail.finTip := v3(0.0, by(17.26), bz(65.1));
  tail.stabTip := v3(9.395, by(7.75), bz(65.6));
  s.tail := tail;
  s.eye := EYE;
  s.hotspots := NewArr;
  // the flight deck's own see-through test (body frame)
  asm (@s).seesInside = @seesA350; end;
  s.contacts := Arr([
    contact(v3(0.0, by(4.02), bz(0.0)), Part_Nose),
    contact(v3(0.0, by(3.13), bz(1.0)), Part_Nose),
    contact(v3(0.0, by(6.06), bz(2.0)), Part_Nose),
    contact(v3(-1.38, by(4.35), bz(2.0)), Part_Nose),
    contact(v3(1.38, by(4.35), bz(2.0)), Part_Nose),
    contact(v3(0.0, by(2.44), bz(5.0)), Part_Belly),
    contact(v3(0.0, by(2.4), bz(15.0)), Part_Belly),
    contact(v3(0.0, by(1.96), bz(31.0)), Part_Belly),
    contact(v3(0.0, by(2.4), bz(44.0)), Part_Belly),
    contact(v3(-2.98, by(5.39), bz(10.0)), Part_Side),
    contact(v3(2.98, by(5.39), bz(10.0)), Part_Side),
    contact(v3(-2.98, by(5.39), bz(30.0)), Part_Side),
    contact(v3(2.98, by(5.39), bz(30.0)), Part_Side),
    contact(v3(-2.91, by(5.6), bz(50.0)), Part_Side),
    contact(v3(2.91, by(5.6), bz(50.0)), Part_Side),
    contact(v3(0.0, by(8.49), bz(10.0)), Part_Roof),
    contact(v3(0.0, by(8.49), bz(30.0)), Part_Roof),
    contact(v3(0.0, by(8.49), bz(50.0)), Part_Roof),
    // the nacelles: under their intakes, and under their bypass exits
    contact(v3(-10.5, by(0.76), bz(23.0)), Part_Pod, 0),
    contact(v3(10.5, by(0.76), bz(23.0)), Part_Pod, 1),
    contact(v3(-10.5, by(1.1), bz(27.9)), Part_Pod, 0),
    contact(v3(10.5, by(1.1), bz(27.9)), Part_Pod, 1)
  ]);
  // under the tail cone, back to the APU's exhaust
  var tailPts: TVecArray := [v3(0.0, by(2.45), bz(46.0)), v3(0.0, by(2.87), bz(50.0)), v3(0.0, by(3.72), bz(54.0)), v3(0.0, by(4.66), bz(58.0)), v3(0.0, by(6.14), bz(64.0))];
  s.tailPts := tailPts;
  var wx := W_X1;
  var wingSt: TFloatArray := [4.0 / wx, 10.0 / wx, 16.0 / wx, 22.0 / wx, 28.5 / wx];
  s.wingSt := wingSt;
  // nose, left tip, right tip, tail, fin top, belly, lowest point of an engine
  var hard: TVecArray := [
    v3(0.0, by(4.02), bz(0.0)),
    v3(-32.375, by(9.45), bz(46.0)),
    v3(32.375, by(9.45), bz(46.0)),
    v3(0.0, by(6.7), bz(65.26)),
    v3(0.0, by(17.26), bz(65.0)),
    v3(0.0, by(1.96), bz(31.0)),
    v3(10.5, by(0.76), bz(24.4))];
  s.hard := hard;
  // twin 1050x395R16 at 12.2 bar (estimates, as the main legs')
  var nl := NewObj;
  nl.at := v3(0.0, GROUND_Y, NOSE_AXLE_Z); nl.wheelR := NOSE_R; nl.travel := 0.45; nl.k := 7.1e5; nl.c := 1.24e5; nl.nfMax := 1.6e6;
  nl.steer := 1.0; nl.brakes := false;
  nl.sideK := 3.2e5; nl.sideMu := 0.8; nl.rollK := 1.0e4; nl.rollMu := 0.013; nl.brakeK := 0.0; nl.brakeMu := 0.0;
  nl.foldVn := 4.0; nl.foldKick := v3(-0.4, 0.0, 0.0); nl.name := 'NOSE GEAR';
  s.gear := Arr([leg(nl), mainLeg(-MAIN_X, 'LEFT MAIN GEAR', 0.3), mainLeg(MAIN_X, 'RIGHT MAIN GEAR', -0.3)]);
  // The airframe sliding on the ground: the 747's scaled by mass (an estimate).
  var hull := NewObj;
  hull.k := 1.2e7; hull.c := 1.8e6; hull.nfMax := 2.4e7; hull.drag := 6.0e5;
  s.hull := hull;

  // ---- mass, balance and aerodynamics (docs/a350-airframe.md)
  s.mass := 220262.0;
  s.fuelKg := 110523.0;
  s.fuelFlow := v3(0.582, 7.1, 7.67);
  s.payload := v3(25000.0, 52000.0, 0.5);
  s.mac := 9.1;
  s.cg := v3(0.27, 0.18, 0.4);
  s.fuelArm := 0.3;
  // pitch, yaw, roll: estimates at about 215 t
  s.inertia := v3(3.05e7, 4.6e7, 1.8e7);
  s.wingArea := 442.0;
  s.b := 64.75;
  s.cl0 := 0.26;
  s.clA := 5.2;
  s.cd0 := 0.016;
  s.kInd := 0.0395;
  s.cdGear := 0.015;
  s.cdFlap := V2(0.025, 0.04);
  s.flapCl := 0.69;
  s.stallAlpha := 0.229;
  s.stallFlap := 0.0;
  s.stallSlat := 0.042;
  s.alphaTrim := 0.22;
  s.mcrit := 0.8;
  s.cdWave := 0.0;
  s.spoilerCd := 0.06;
  s.spoilerCl := 0.45;
  s.chute := JNull;
  // The flap lever: 0, 1 (CONF 1, slats only), 2, 3, FULL.
  s.flaps := V5(0.0, 0.0, 19.0, 25.0, 35.0);
  s.vfe := V5(1e9, 255.0 * KT_, 212.0 * KT_, 195.0 * KT_, 186.0 * KT_);
  s.flapRate := RT(1.0) / 25.0;
  s.slatsAt := 1;
  s.gearRate := RT(1.0) / 10.0;
  // VMO 340 KCAS, MMO 0.89.
  s.vne := 340.0 * KT_;
  s.mmo := 0.89;
  s.flutterV := 450.0 * KT_;
  s.inletMach := 0.0;
  s.dryMach := 0.0;
  // Limit load 2.5 g, ultimate 3.75 g (CS 25.337).
  s.gLimit := 2.6;
  s.gBreak := 3.8;
  // Fly-by-wire normal law: the side-stick asks for no more than 2.5 g clean.
  s.fbwG := 2.5;
  s.steerMax := 1.2;
  s.steerFade := 12.0;
  // Two Trent XWB-84s, 374.5 kN (84,200 lbf) each.
  var e := NewObj;
  e.kind := EngineKind_Fan;
  e.n := 2;
  e.thrust := 374500.0;
  e.idle := 0.21;
  e.idleThrust := 0.035;
  e.n1Rpm := 2700.0;
  e.spoolUp := 0.55;
  e.spoolDown := 0.5;
  e.reverse := 0.3;
  e.reverserTime := 2.5;
  e.boost := 1.08;
  e.machLapse := V2(0.74, 0.3);
  e.nozzleZ := bz(29.3);
  s.engine := Frozen(e);
  var h := NewObj;
  h.qRef := 11000.0; h.aMax := 1.6; h.dampV := 68.0; h.adMin := 0.3; h.adMax := 1.6;
  h.pitchK := 3.0; h.pitchKLost := 1.0; h.pitchCtl := 0.28; h.alphaCtl := 0.2; h.pitchD := 5.5;
  h.rollCtl := 0.65; h.rollD := 2.75; h.rollBeta := 0.25; h.rollClean := 0.8;
  h.yawCtl := 0.18; h.yawBeta := 1.2; h.yawD := 2.5; h.dihedral := 0.08; h.adverse := 0.05;
  h.stallPitch := 0.3; h.stallDrop := 0.5; h.stallYaw := 0.8;
  s.handling := Frozen(h);

  // ---- the game around it
  s.cruise := 128.6;
  // Vapp at `mass` with FULL: 140 kt at 207 t (the AC), 144 kt at 220 t.
  s.approach := V2(74.0, 4);
  s.camDist := 85.0;
  s.shadowR := 38.0;
  // (The 747's turbofans' voice for now.)
  s.sound := 'jet';
  FA350 := Frozen(s);
  result := FA350;
end;

end.
