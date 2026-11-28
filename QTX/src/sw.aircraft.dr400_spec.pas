unit sw.aircraft.dr400_spec;

// 1:1 port of NativeJS/src/aircraft/dr400_spec.js
// The Robin DR 400/180 Régent `Spec` (port of SPEC in src/aircraft/dr400/mod.rs):
// the French four-seat wooden tourer and glider tug, 180 hp, fixed tricycle
// gear, 13.6 m² of cranked Jodel wing, flaps at 15° and 60°. Numbers are
// copied verbatim from the Rust (VFE 170 km/h, VNE 308 km/h, 190 l of fuel).
//
// The geometry is laid out in the model's design frame, DZ ahead of the body
// frame (body z = design z + DZ); the shape functions come from
// sw.aircraft.dr400_model and are shifted here as the Rust Spec does.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.aircraft.spec, sw.airframe, sw.aircraft.dr400_model;

// Right wing section at span station xs, body frame (airframe Sect).
function dr400WingSect(xs: Float): TSect;
// Fuselage section at body station z: [top, height of its widest point, bottom] (Spec::fuse).
function dr400Fuse(z: Float): TVec;
function DR400: TSpec;

implementation

function KT_: Float; begin result := RT(1.0) / 1.94384; end; // m/s per knot
function V_NONE: Float; begin result := 1e9; end;

var
  FHotspots: Variant;
  FDR400: Variant;

function dr400WingSect(xs: Float): TSect;
begin
  var k := wingSect(xs);
  result := sect([k.le[0], k.le[1], k.le[2] + DZ], k.c, k.cdir, k.up, k.tf);
end;

function dr400Fuse(z: Float): TVec;
begin
  var s := sec(z - DZ);
  result := [s.top, s.mid, s.bot];
end;

// (Fixed gear: it never folds, so no fold speed or kick.)
function mkLeg(const at: TVec; r, travel, k, steer: Float; const name: String): Variant;
begin
  var o := NewObj;
  o.at := at; o.wheelR := r; o.travel := travel; o.k := k; o.c := k * 0.1; o.nfMax := 110000;
  o.steer := steer; o.brakes := true; o.sideK := 5000; o.sideMu := 0.9; o.rollK := 80; o.rollMu := 0.025;
  o.brakeK := 2400; o.brakeMu := 0.55; o.foldVn := 1e9; o.foldKick := v3(0, 0, 0); o.name := name;
  result := leg(o);
end;

function contact(const p: TVec; const part: String): Variant;
begin
  result := Arr([p, part]);
end;

// The mouse targets that never move: the trim wheel on the floor between the seats.
function HOTSPOTS: Variant;
begin
  if IsUndef(FHotspots) then
  begin
    var h := NewObj;
    h.at := v3(0.0, FLOOR_Y + 0.15, -0.66 + DZ);
    h.r := 0.018;
    h.click := JNull;
    h.hold := JNull;
    h.wheel := Arr(['trim_down', 'trim_up']);
    FHotspots := Frozen(Arr([h]));
  end;
  result := FHotspots;
end;

function seesBody(e, d: Variant): Boolean;
begin
  result := seesDr400(TVec(e), TVec(d));
end;

function DR400: TSpec;
begin
  if not IsUndef(FDR400) then exit(FDR400);
  var s := NewObj;
  s.id := 8;
  s.name := 'Robin DR 400/180';
  s.keys := Arr(['dr400', 'robin', 'regent']);
  s.blurb := 'French four-seat wooden tourer and glider tug, 180 hp, fixed gear. Light on the controls; 60° flaps for steep, short landings.';

  // ---- geometry the flight and damage models need
  s.span := SPAN;
  asm (@s).wingSect = @dr400WingSect; (@s).fuse = @dr400Fuse; (@s).seesInside = @seesBody; end;
  s.aileron := AILERON;
  s.tank := TANK;
  var tail := NewObj;
  tail.finY0 := 0.06;
  tail.finH := 0.97;
  tail.rudderY0 := 0.0;
  tail.rudderH := 1.0;
  tail.stabRoot := 0.8;
  tail.elevRoot := 0.8;
  tail.breakZ := V2(1.3 + DZ, 2.5 + DZ);
  tail.finBase := v3(0.0, 0.06, 3.85 + DZ);
  tail.finTip := v3(0.0, 1.03, 4.05 + DZ);
  tail.stabTip := v3(1.6, 0.06, 3.95 + DZ);
  s.tail := tail;
  s.eye := v3(EYE[0], EYE[1], EYE[2] + DZ);
  s.hotspots := HOTSPOTS;
  // (Body frame: the design frame's z + 0.55.)
  s.contacts := Arr([
    contact([0.0, -0.05, -2.11], Part_Nose),
    contact([0.0, -0.55, -1.55], Part_Nose),
    contact([0.0, 0.28, -1.05], Part_Nose),
    contact([-0.48, -0.15, -1.25], Part_Nose),
    contact([0.48, -0.15, -1.25], Part_Nose),
    contact([0.0, -0.74, -0.45], Part_Belly),
    contact([0.0, -0.74, 0.55], Part_Belly),
    contact([0.0, -0.68, 1.55], Part_Belly),
    contact([-0.55, -0.2, -0.35], Part_Side),
    contact([0.55, -0.2, -0.35], Part_Side),
    contact([-0.55, -0.2, 1.05], Part_Side),
    contact([0.55, -0.2, 1.05], Part_Side),
    contact([0.0, 0.58, 0.35], Part_Roof),
    contact([0.0, 0.3, 1.6], Part_Roof)
  ]);
  var tailPts: TVecArray := [v3(0.0, -0.5, 2.35), v3(0.0, -0.2, 3.55), v3(0.0, 0.04, 4.9), v3(0.0, 0.17, 2.95)];
  s.tailPts := tailPts;
  var wingSt: TFloatArray := [0.45 / SPAN, 1.3 / SPAN, 2.2 / SPAN, 3.2 / SPAN, 4.1 / SPAN];
  s.wingSt := wingSt;
  // nose, left tip, right tip, tail, fin top, belly, lowest point of the propeller
  var hard: TVecArray := [v3(0.0, -0.05, -2.11), v3(-4.36, -0.06, 0.0), v3(4.36, -0.06, 0.0), v3(0.0, 0.04, 4.9),
                          v3(0.0, 1.03, 4.6), v3(0.0, -0.74, 0.55), v3(0.0, -0.965, NOSE_AXLE[2] + DZ)];
  s.hard := hard;
  s.gear := Arr([
    mkLeg([0.0, -1.2, NOSE_AXLE[2] + DZ], NOSE_R, 0.1, 45000, 1.0, 'NOSE GEAR'),
    mkLeg([-1.3, -1.2, MAIN_AXLE[2] + DZ], MAIN_R, 0.08, 120000, 0.0, 'LEFT MAIN GEAR'),
    mkLeg([1.3, -1.2, MAIN_AXLE[2] + DZ], MAIN_R, 0.08, 120000, 0.0, 'RIGHT MAIN GEAR')
  ]);
  var hull := NewObj;
  hull.k := 50000; hull.c := 7500; hull.nfMax := 100000; hull.drag := 2600;
  s.hull := hull;

  // ---- mass and aerodynamics
  // Two aboard and half the fuel: about 600 kg empty, 160 kg of people, 68 kg of fuel.
  s.mass := 900.0;
  // 190 l of avgas usable: 110 l in the main tank behind the firewall, 40 l in each wing.
  s.fuelKg := 137.0;
  // The same O-360 as the Cessna: about 2 US gal/h idling, 14 at full power.
  s.fuelFlow := v3(0.0015, 0.0105, 0.0135);
  // Two up front included; the back seats and the baggage behind them are aft.
  s.payload := v3(160.0, 400.0, 0.75);
  // The centre section's chord; CG 14-33% of it. The main tank is well
  // ahead of the CG, so the fuel burnt moves it aft.
  s.mac := 1.71;
  s.cg := v3(0.25, 0.14, 0.33);
  s.fuelArm := -0.45;
  // pitch, yaw, roll (kg m²): smaller and lighter than the Cessna's
  s.inertia := v3(1150.0, 1750.0, 950.0);
  s.wingArea := 13.6;
  s.b := 8.72;
  // Aspect ratio 5.6: less lift slope and more induced drag than the Cessna;
  // a clean wooden airframe with the wheels in fairings.
  s.cl0 := 0.3;
  s.clA := 5.0;
  s.cd0 := 0.0225;
  s.kInd := 0.073;
  // (Fixed gear: always out, its drag always on.)
  s.cdGear := 0.006;
  // Plain flaps: 60° is mostly drag, the steep approach the type is known for.
  s.cdFlap := V2(0.03, 0.07);
  s.flapCl := 0.55;
  s.stallAlpha := 0.27;
  s.stallFlap := 0.03;
  s.stallSlat := 0.0;
  s.alphaTrim := 0.24;
  s.mcrit := 0.0;
  s.cdWave := 0.0;
  s.spoilerCd := 0.0;
  s.spoilerCl := 0.0;
  s.chute := JNull;
  s.flaps := v3(0.0, 15.0, 60.0);
  // VFE 170 km/h for both notches.
  s.vfe := v3(V_NONE, 92.0 * KT_, 92.0 * KT_);
  s.flapRate := RT(1.0) / 3.0;
  s.slatsAt := 0;
  // Fixed gear: it never moves (spec fixedGear).
  s.gearRate := 0.0;
  // VNE 308 km/h; flutter past about 185 kt.
  s.vne := 85.6;
  s.mmo := 0.0;
  s.flutterV := 95.0;
  s.inletMach := 0.0;
  s.dryMach := 0.0;
  // Normal category: +3.8 g limit; the spar lets go a good way past it.
  s.gLimit := 3.9;
  s.gBreak := 5.8;
  s.fbwG := 0.0;
  s.steerMax := 0.45;
  s.steerFade := 0.0;
  // 180 hp at 2700 rpm turning a 72 in two-blade fixed-pitch propeller,
  // pitched for the cruise (the 76EM8 of the /180): about 2350 rpm static,
  // 2700 flat out and level.
  var e := NewObj;
  e.kind := EngineKind_Piston;
  e.power := 134000.0;
  e.wRated := (RT(2700.0) * TAU) / 60.0;
  e.propD := 1.83;
  e.ct0 := 0.109;
  e.cp0 := 0.072;
  e.jT := 1.25;
  e.jP := 1.97;
  e.propI := 2.6;
  e.staticThrust := 2400.0;
  e.fric0 := 15.0;
  e.fric1 := 35.0;
  e.bladeBreakY := PROP_HUB[1] + 0.4;
  s.engine := Frozen(e);
  // The Cessna's, quicker in roll (shorter span, a stick, light ailerons).
  var h := NewObj;
  h.qRef := 2200.0; h.aMax := 2.6; h.dampV := 68.0; h.adMin := 0.3; h.adMax := 2.6;
  h.pitchK := 7.5; h.pitchKLost := 2.0; h.pitchCtl := 0.65; h.alphaCtl := 0.27; h.pitchD := 3.0;
  h.rollCtl := 5.2; h.rollD := 4.0; h.rollBeta := 0.9; h.rollClean := 1.0;
  h.yawCtl := 1.4; h.yawBeta := 4.2; h.yawD := 2.3; h.dihedral := 0.45; h.adverse := 0.3;
  h.stallPitch := 0.9; h.stallDrop := 1.5; h.stallYaw := 2.4;
  s.handling := Frozen(h);

  // ---- the game around it
  // starting speed in the air (m/s): about 120 kt cruise; a 65 kt final with full flaps
  s.cruise := 62.0;
  s.approach := V2(34.0, 2);
  s.camDist := 13.0;
  s.shadowR := 5.2;
  s.sound := 'piston';
  FDR400 := Frozen(s);
  result := FDR400;
end;

end.
