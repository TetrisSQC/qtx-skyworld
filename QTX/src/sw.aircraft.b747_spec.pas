unit sw.aircraft.b747_spec;

// 1:1 port of NativeJS/src/aircraft/b747_spec.js
// The Boeing 747-400 `Spec` (port of SPEC in src/aircraft/b747/mod.rs): four
// turbofans, 290 t, Mach 0.85 cruise, a 150 kt approach. Numbers are copied
// verbatim from the Rust (its comments give the sources: MTOW 396.9 t, VMO
// 365 kt / MMO 0.92, PW4056 252 kN, inertia after Heffley & Jewell).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.aircraft.spec, sw.airframe, sw.aircraft.b747_model, sw.aircraft.b747_deck;

// Fuselage section at body station z: [top, height of its widest point, bottom] (Spec::fuse).
function b747Fuse(z: Float): TVec;
function B747: TSpec;

implementation

var
  FB747: Variant;

function b747Fuse(z: Float): TVec;
begin
  var s := sec(z);
  result := [s.top, s.mid, s.bot];
end;

function b747WingSect(x: Float): TSect;
begin
  result := wingSect(x);
end;

function seesBody(e, d: Variant): Boolean;
begin
  result := seesB747(TVec(e), TVec(d));
end;

function mkLeg(const at: TVec; travel, k, c, nfMax, steer: Float; brakes: Boolean; sideK, rollK, brakeK, brakeMu, foldVn: Float; const foldKick: TVec; const name: String): Variant;
begin
  var o := NewObj;
  o.at := at; o.wheelR := TYRE_R; o.travel := travel; o.k := k; o.c := c; o.nfMax := nfMax; o.steer := steer;
  o.brakes := brakes; o.sideK := sideK; o.sideMu := 0.8; o.rollK := rollK; o.rollMu := 0.015;
  o.brakeK := brakeK; o.brakeMu := brakeMu; o.foldVn := foldVn; o.foldKick := foldKick; o.name := name;
  result := leg(o);
end;

function mainLeg(x, z: Float; const name: String; kick: Float): Variant;
begin
  result := mkLeg([x, -5.27, z], 0.5, 2.6e6, 4.5e5, 8.0e6, 0, true, 8.0e5, 1.5e4, 4.0e5, 0.5, 5.0, [0.3, 0.0, kick], name);
end;

function contact(const p: TVec; const part: String): Variant; overload;
begin
  result := Arr([p, part]);
end;

function contact(const p: TVec; const part: String; side: Integer): Variant; overload;
begin
  result := Arr([p, part, side]);
end;

function B747: TSpec;
begin
  if not IsUndef(FB747) then exit(FB747);
  var KT_ := KT;
  var s := NewObj;
  s.id := 1;
  s.name := 'Boeing 747-400';
  s.keys := Arr(['747', 'b747', '747-400', 'jumbo']);
  s.blurb := 'Four-engine wide-body airliner, 290 t. Heavy and slow to answer the controls; Mach 0.85 cruise, 150 kt approach. / speedbrake, Z reversers.';

  // ---- geometry the flight and damage models need
  s.span := SPAN;
  asm (@s).wingSect = @b747WingSect; (@s).fuse = @b747Fuse; (@s).seesInside = @seesBody; end;
  s.aileron := V2(IB_AIL[0], OB_AIL[1]);
  s.tank := TANK;
  var tail := NewObj;
  tail.finY0 := by(FIN_ROOT_H);
  tail.finH := FIN_H;
  tail.rudderY0 := by(FIN_ROOT_H) + 0.9;
  tail.rudderH := 8.75;
  tail.stabRoot := 1.5;
  tail.elevRoot := 1.1;
  tail.breakZ := V2(bz(55.8), bz(60.0));
  tail.finBase := v3(0.0, by(FIN_ROOT_H), bz(61.0));
  tail.finTip := v3(0.0, by(FIN_ROOT_H + FIN_H), bz(69.0));
  tail.stabTip := v3(STAB_SPAN - 0.1, by(7.65 + 0.1228 * (STAB_SPAN - 3.4)), bz(68.7));
  s.tail := tail;
  s.eye := EYE;
  s.hotspots := NewArr;
  s.contacts := Arr([
    contact([0.0, 0.3, -31.62], Part_Nose),
    contact([0.0, -2.0, -29.0], Part_Nose),
    contact([0.0, 3.6, -27.0], Part_Nose),
    contact([-1.9, -0.3, -28.5], Part_Nose),
    contact([1.9, -0.3, -28.5], Part_Nose),
    contact([0.0, -3.0, -20.0], Part_Belly),
    contact([0.0, -3.1, -8.0], Part_Belly),
    contact([0.0, -3.12, 0.0], Part_Belly),
    contact([0.0, -2.95, 10.0], Part_Belly),
    contact([-3.25, 0.7, -20.0], Part_Side),
    contact([3.25, 0.7, -20.0], Part_Side),
    contact([-3.25, 0.7, 0.0], Part_Side),
    contact([3.25, 0.7, 0.0], Part_Side),
    contact([-3.2, 0.9, 13.0], Part_Side),
    contact([3.2, 0.9, 13.0], Part_Side),
    contact([0.0, 5.05, -20.0], Part_Roof),
    contact([0.0, 4.2, 0.0], Part_Roof),
    contact([0.0, 4.2, 15.0], Part_Roof),
    contact([-11.68, -3.78, -6.9], Part_Pod, 0),
    contact([11.68, -3.78, -6.9], Part_Pod, 1),
    contact([-21.0, -2.86, 2.3], Part_Pod, 0),
    contact([21.0, -2.86, 2.3], Part_Pod, 1)
  ]);
  var tailPts: TVecArray := [v3(0.0, -2.77, 14.0), v3(0.0, -0.8, 24.0), v3(0.0, 1.14, 33.0), v3(0.0, 3.8, 38.3)];
  s.tailPts := tailPts;
  var wingSt: TFloatArray := [3.6 / SPAN, 9.0 / SPAN, 15.0 / SPAN, 21.0 / SPAN, 27.0 / SPAN];
  s.wingSt := wingSt;
  // nose, left tip, right tip, tail, fin top, belly, lowest point of an engine
  var hard: TVecArray := [v3(0.0, 0.3, -31.65), v3(-32.0, 1.4, 16.3), v3(32.0, 1.4, 16.3), v3(0.0, 3.8, 38.3),
                          v3(0.0, 14.36, 37.5), v3(0.0, -3.12, 0.0), v3(11.68, -3.78, -6.5)];
  s.hard := hard;
  s.gear := Arr([
    mkLeg([0.0, -5.15, -23.85], 0.4, 1.5e6, 2.6e5, 4.0e6, 1.0, false, 3.0e5, 1.0e4, 0.0, 0.0, 3.8, [-0.4, 0.0, 0.0], 'NOSE GEAR'),
    mainLeg(-5.5, 0.22, 'LEFT WING GEAR', 0.3),
    mainLeg(5.5, 0.22, 'RIGHT WING GEAR', -0.3),
    mainLeg(-1.92, 3.29, 'LEFT BODY GEAR', 0.2),
    mainLeg(1.92, 3.29, 'RIGHT BODY GEAR', -0.2)
  ]);
  var hull := NewObj;
  hull.k := 1.6e7; hull.c := 2.4e6; hull.nfMax := 3.2e7; hull.drag := 8.0e5;
  s.hull := hull;

  // ---- mass and aerodynamics
  // A mid-weight: about 290 t (maximum takeoff weight is 396.9 t, landing 285.8 t).
  s.mass := 290000.0;
  // 216,840 l of Jet A; four engines: about 600 kg/h each idling, 10 t/h each at take-off thrust.
  s.fuelKg := 174000.0;
  s.fuelFlow := v3(0.65, 11.0, 12.0);
  s.payload := v3(40000.0, 110000.0, 0.5);
  s.mac := 8.32;
  s.cg := v3(0.24, 0.11, 0.33);
  s.fuelArm := 1.0;
  // pitch, yaw, roll (kg m²; Heffley & Jewell, the 747 at 288 t)
  s.inertia := v3(44.9e6, 67.4e6, 24.7e6);
  s.wingArea := 541.2;
  s.b := 64.4;
  s.cl0 := 0.22;
  s.clA := 5.5;
  s.cd0 := 0.0175;
  s.kInd := 0.052;
  s.cdGear := 0.012;
  s.cdFlap := V2(0.03, 0.045);
  s.flapCl := 0.85;
  s.stallAlpha := 0.2;
  s.stallFlap := 0.055;
  s.stallSlat := 0.035;
  s.alphaTrim := 0.2;
  s.mcrit := 0.78;
  s.cdWave := 0.0;
  s.spoilerCd := 0.06;
  s.spoilerCl := 0.45;
  s.chute := JNull;
  s.flaps := V7(0.0, 1.0, 5.0, 10.0, 20.0, 25.0, 30.0);
  s.vfe := V7(1e9, 280.0 * KT_, 260.0 * KT_, 240.0 * KT_, 230.0 * KT_, 205.0 * KT_, 180.0 * KT_);
  s.flapRate := RT(1.0) / 40.0;
  s.slatsAt := 1;
  s.gearRate := RT(1.0) / 16.0;
  // VMO 365 kt, MMO 0.92.
  s.vne := 365.0 * KT_;
  s.mmo := 0.92;
  s.flutterV := 420.0 * KT_;
  s.inletMach := 0.0;
  s.dryMach := 0.0;
  // Limit load 2.5 g, ultimate 3.75 g.
  s.gLimit := 2.6;
  s.gBreak := 3.8;
  s.fbwG := 0.0;
  s.steerMax := 1.0;
  s.steerFade := 12.0;
  // Four PW4056s, 252 kN (56,750 lbf) each.
  var e := NewObj;
  e.kind := EngineKind_Fan;
  e.n := 4;
  e.thrust := 252000.0;
  e.idle := 0.25;
  e.idleThrust := 0.035;
  e.n1Rpm := 3600.0;
  e.spoolUp := 0.6;
  e.spoolDown := 0.5;
  e.reverse := 0.35;
  e.reverserTime := 2.0;
  e.boost := 1.08;
  e.machLapse := V2(0.78, 0.38);
  e.nozzleZ := 0.0;
  s.engine := Frozen(e);
  var h := NewObj;
  h.qRef := 11000.0; h.aMax := 1.6; h.dampV := 68.0; h.adMin := 0.3; h.adMax := 1.6;
  h.pitchK := 3.0; h.pitchKLost := 1.0; h.pitchCtl := 0.25; h.alphaCtl := 0.2; h.pitchD := 5.5;
  h.rollCtl := 0.6; h.rollD := 2.75; h.rollBeta := 0.25; h.rollClean := 0.5;
  h.yawCtl := 0.18; h.yawBeta := 1.2; h.yawD := 2.5; h.dihedral := 0.08; h.adverse := 0.1;
  h.stallPitch := 0.3; h.stallDrop := 0.5; h.stallYaw := 0.8;
  s.handling := Frozen(h);

  // ---- the game around it
  s.cruise := 128.6;
  s.approach := V2(80.0, 6);
  s.camDist := 85.0;
  s.shadowR := 38.0;
  s.sound := 'jet';
  FB747 := Frozen(s);
  result := FB747;
end;

end.
