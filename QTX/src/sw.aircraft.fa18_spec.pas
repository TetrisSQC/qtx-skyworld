unit sw.aircraft.fa18_spec;

// 1:1 port of NativeJS/src/aircraft/fa18_spec.js
// The McDonnell Douglas F/A-18C Hornet `Spec` (port of SPEC in
// src/aircraft/fa18/mod.rs): a twin-engine carrier fighter, 15.5 t, two
// F404s with afterburners (Space), fly-by-wire held to 7.5 g, a 135 kt
// approach. Numbers are copied verbatim from the Rust (its comments give the
// sources: NASA's F/A-18 HARV inertias, F404-GE-402 79.2 kN in afterburner).
//
// It is also the base type imported FlightGear fighters and small jets are
// fitted to (fg/fit, as hangar.rs does).
//
// omitted: the model `build` (fa18_model), the paint picture's bytes
// (public/aircraft/fa18_paint.jpg; its placement is `paint` below),
// `groups`, the wingtip missiles (weapons are not ported).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.aircraft.spec, sw.airframe, sw.aircraft.fa18_model, sw.aircraft.fa18_pit;

function FA18: TSpec;

implementation

var
  FFA18: Variant;

function KT: Float; begin result := RT(1.0) / 1.94384; end; // m/s per knot

function faWingSect(x: Float): TSect; begin result := wingSect(x); end;
function faFuse(z: Float): TVec; begin result := fa18Fuse(z); end;
function seesBody(e, d: Variant): Boolean; begin result := seesFa18(TVec(e), TVec(d)); end;

function mkLeg(const at: TVec; wheelR, travel, k, c, nfMax, steer: Float; brakes: Boolean; sideK, rollK, brakeK, brakeMu, foldVn: Float; const foldKick: TVec; const name: String): Variant;
begin
  var o := NewObj;
  o.at := at; o.wheelR := wheelR; o.travel := travel; o.k := k; o.c := c; o.nfMax := nfMax; o.steer := steer;
  o.brakes := brakes; o.sideK := sideK; o.sideMu := 0.8; o.rollK := rollK; o.rollMu := 0.02;
  o.brakeK := brakeK; o.brakeMu := brakeMu; o.foldVn := foldVn; o.foldKick := foldKick; o.name := name;
  result := leg(o);
end;

// carrier gear: built to take a no-flare arrival at 7 m/s and more
function mainLeg(x: Float; const name: String; kick: Float): Variant;
begin
  result := mkLeg([x, -1.95, 0.60], 0.38, 0.35, 5.5e5, 7.0e4, 1.6e6, 0, true, 1.6e5, 2.0e3, 5.0e4, 0.6, 7.5, [0.3, 0.0, kick], name);
end;

function contact(const p: TVec; const part: String): Variant;
begin
  result := Arr([p, part]);
end;

function FA18: TSpec;
begin
  if not IsUndef(FFA18) then exit(FFA18);
  var KT_ := KT;
  var s := NewObj;
  s.id := 2;
  s.name := 'F/A-18C Hornet';
  s.keys := Arr(['fa18', 'f18', 'fa-18', 'f/a-18', 'hornet']);
  s.blurb := 'Twin-engine carrier fighter, 15.5 t. Fly-by-wire holds it to 7.5 g; Space for afterburner, / speedbrake. 135 kt approach.';
  // the paint picture's placement (aircraft::Paint): views, span, length, centre, relief, sheen
  var paint := NewObj;
  paint.url := PAINT_URL; paint.views := 3; paint.span := 13.2; paint.length := 19.8;
  paint.centre := V2(0.4, 1.0); paint.relief := 1.0; paint.sheen := 0.0;
  s.paint := Frozen(paint);

  // ---- geometry the flight and damage models need
  s.span := W_X1;
  asm (@s).wingSect = @faWingSect; (@s).fuse = @faFuse; end;
  s.aileron := V2(3.5, 5.6);
  s.tank := V2(1.0, 4.2);
  var tail := NewObj;
  tail.finY0 := 0.25; tail.finH := 2.6; tail.rudderY0 := 0.25; tail.rudderH := 1.55;
  tail.stabRoot := 0.9; tail.elevRoot := 0.9; tail.breakZ := V2(5.0, 6.2);
  tail.finBase := v3(0.95, 0.25, 4.6); tail.finTip := v3(1.89, 2.83, 6.1); tail.stabTip := v3(3.25, -0.2, 7.6);
  s.tail := tail;
  s.eye := EYE;
  s.hotspots := NewArr;
  asm (@s).seesInside = @seesBody; end;
  s.contacts := Arr([
    contact([0.0, -0.03, -8.9], Part_Nose), contact([0.0, -0.40, -7.7], Part_Nose), contact([0.0, 0.28, -7.7], Part_Nose),
    contact([0.0, -0.62, -5.4], Part_Belly), contact([0.0, -0.66, -3.5], Part_Belly), contact([0.0, -0.74, 0.5], Part_Belly),
    contact([0.0, -0.73, 2.5], Part_Belly), contact([-1.06, -0.70, 0.0], Part_Belly), contact([1.06, -0.70, 0.0], Part_Belly),
    contact([-1.36, -0.30, -1.0], Part_Side), contact([1.36, -0.30, -1.0], Part_Side), contact([-0.62, 0.0, -4.5], Part_Side),
    contact([0.62, 0.0, -4.5], Part_Side), contact([-1.08, -0.10, 3.5], Part_Side), contact([1.08, -0.10, 3.5], Part_Side),
    contact([0.0, 1.22, -4.5], Part_Roof), contact([0.0, 0.85, -2.5], Part_Roof), contact([0.0, 0.66, 1.0], Part_Roof)
  ]);
  var tailPts: TVecArray := [v3(0.0, -0.64, 5.2), v3(0.0, -0.52, 6.7), v3(-0.52, -0.48, 8.0), v3(0.52, -0.48, 8.0)];
  s.tailPts := tailPts;
  var wingSt: TFloatArray := [1.6 / W_X1, 2.6 / W_X1, 3.6 / W_X1, 4.6 / W_X1, 5.4 / W_X1];
  s.wingSt := wingSt;
  // nose, left tip, right tip, tail, fin top, belly, belly aft
  var hard: TVecArray := [v3(0.0, -0.03, -8.9), v3(-5.9, -0.2, 1.3), v3(5.9, -0.2, 1.3), v3(0.0, -0.05, 8.0),
                          v3(1.89, 2.83, 6.1), v3(0.0, -0.74, 0.5), v3(0.0, -0.74, 2.0)];
  s.hard := hard;
  s.gear := Arr([
    mkLeg([0.0, -1.95, -4.80], 0.28, 0.30, 2.5e5, 3.0e4, 6.0e5, 1.0, false, 6.0e4, 1.0e3, 0.0, 0.0, 7.0, [-0.2, 0.0, 0.0], 'NOSE GEAR'),
    mainLeg(-1.57, 'LEFT MAIN GEAR', 0.2),
    mainLeg(1.57, 'RIGHT MAIN GEAR', -0.2)
  ]);
  var hull := NewObj;
  hull.k := 1.2e6; hull.c := 1.6e5; hull.nfMax := 2.5e6; hull.drag := 5.0e4;
  s.hull := hull;
  // (Rust `hole`, kept for completeness; nothing reads it here)
  var hole := NewObj;
  hole.fus := V4(1.1, 0.72, -0.05, 0.4);
  hole.wing := V4(0.12, -W_ANH, 0.10, 0.04);
  hole.stab := v3(-0.15, 0.06, 3.3);
  hole.fin := V4(0.25, 2.6, 0.06, 0.025);
  s.hole := hole;

  // ---- mass and aerodynamics
  // About 15.5 t: full internal fuel and a pair of Sidewinders (empty 10.4 t, maximum 23.4 t).
  s.mass := 15500.0;
  // 4,900 kg inside; two F404s: about 0.2 kg/s idling, 2.4 at military power, 12 in full afterburner
  s.fuelKg := 4900.0;
  s.fuelFlow := v3(0.2, 2.4, 12.0);
  // (Its pilot is all the payload there is.)
  s.payload := v3(100.0, 100.0, 0.0);
  s.mac := 3.51;
  s.cg := v3(0.22, 0.16, 0.30);
  s.fuelArm := 0.4;
  // pitch, yaw, roll (NASA's F/A-18 HARV simulation data)
  s.inertia := v3(165.7e3, 205.1e3, 31.2e3);
  s.wingArea := 37.16;
  s.b := 11.43;
  // A low aspect ratio wing helped by the leading-edge extensions' vortices.
  s.cl0 := 0.05; s.clA := 4.6; s.cd0 := 0.028; s.kInd := 0.12; s.cdGear := 0.02;
  s.cdFlap := V2(0.03, 0.04);
  s.flapCl := 0.5; s.stallAlpha := 0.42; s.stallFlap := 0.04; s.stallSlat := 0.06; s.alphaTrim := 0.38;
  s.mcrit := 0.85; s.cdWave := 0.032; s.spoilerCd := 0.045; s.spoilerCl := 0.0;
  s.chute := JNull;
  // Flaps: up, half, full.
  s.flaps := v3(0.0, 30.0, 45.0);
  s.vfe := v3(1e9, 250.0 * KT_, 230.0 * KT_);
  s.flapRate := 0.3;
  s.slatsAt := 1;
  s.gearRate := RT(1.0) / 5.0;
  // 750 kt, Mach 1.8.
  s.vne := 750.0 * KT_;
  s.mmo := 1.8;
  s.flutterV := 820.0 * KT_;
  s.inletMach := 0.0; s.dryMach := 0.0;
  s.gLimit := 9.0; s.gBreak := 12.5; s.fbwG := 7.5;
  s.steerMax := 0.9; s.steerFade := 15.0;
  // Two F404-GE-402s: 79.2 kN each in afterburner (Space); the dry figure is a
  // little under the book 48.9 kN so it does not supercruise down low.
  var e := NewObj;
  e.kind := EngineKind_Fan; e.n := 2; e.thrust := 44000.0; e.idle := 0.62; e.idleThrust := 0.06;
  e.n1Rpm := 13200.0; e.spoolUp := 1.0; e.spoolDown := 0.8; e.reverse := 0.0; e.reverserTime := 1.0;
  e.boost := 1.8; e.machLapse := V2(0.25, 0.45); e.nozzleZ := 8.0;
  s.engine := Frozen(e);
  var h := NewObj;
  h.qRef := 8000.0; h.aMax := 3.5; h.dampV := 68.0; h.adMin := 0.3; h.adMax := 3.5;
  h.pitchK := 6.0; h.pitchKLost := 2.0; h.pitchCtl := 0.15; h.alphaCtl := 0.32; h.pitchD := 5.0;
  h.rollCtl := 5.5; h.rollD := 3.0; h.rollBeta := 0.3; h.rollClean := 1.0;
  h.yawCtl := 0.8; h.yawBeta := 3.0; h.yawD := 2.5; h.dihedral := 0.05; h.adverse := 0.1;
  h.stallPitch := 0.4; h.stallDrop := 0.6; h.stallYaw := 1.0;
  s.handling := Frozen(h);

  // ---- the game around it
  s.cruise := 180.0;
  s.approach := V2(70.0, 2);
  s.camDist := 26.0;
  s.shadowR := 11.0;
  s.sound := 'fighter';
  FFA18 := Frozen(s);
  result := FFA18;
end;

end.
