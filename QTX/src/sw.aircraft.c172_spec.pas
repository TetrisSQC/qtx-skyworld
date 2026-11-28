unit sw.aircraft.c172_spec;

// 1:1 port of NativeJS/src/aircraft/c172_spec.js
// The Cessna 172RG Cutlass `Spec` (port of SPEC in src/aircraft/c172/mod.rs):
// a four-seat, high-wing single with retractable gear (180 hp, about 1100 kg,
// 16.2 m² of strut-braced wing). Numbers are copied verbatim from the Rust.
// The spec is a plain JS object (TSpec = Variant), as in the original.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.aircraft.spec, sw.airframe;

function SPAN: Float;
function NOSE_Z: Float;
function TAIL_Z: Float;
function FIREWALL_Z: Float;
function NOSE_R: Float;
function MAIN_R: Float;

function FLAP: TVec;
function AILERON: TVec;
// The span the fuel tank in each wing fills.
function TANK: TVec;
function PROP_HUB: TVec;
function EYE: TVec;

// Right wing section at span station xs (airframe Sect).
function wingSect(xs: Float): TSect;
// Fuselage cross-section keys: station z, half width, top, waist height, bottom, squareness upper / lower.
function FUSE_KEYS: TVecArray;

type
  // Fuselage section at station z.
  TFuseSec = record
    w, top, mid, bot, nt, nb: Float;
  end;

function sec(z: Float): TFuseSec;
// Fuselage section at station z: [top, height of its widest point, bottom] (Spec::fuse).
function fuse(z: Float): TVec;
// The mouse targets that never move (cabin.rs HOTSPOTS that `moving_piece` maps to no piece).
function HOTSPOTS: Variant;
function C172: TSpec;

implementation

function SPAN: Float; begin result := 5.5; end;
function NOSE_Z: Float; begin result := -3.17; end;
function TAIL_Z: Float; begin result := 4.62; end;
function FIREWALL_Z: Float; begin result := -2.05; end;
function NOSE_R: Float; begin result := 0.165; end;
function MAIN_R: Float; begin result := 0.19; end;
function KT_: Float; begin result := RT(1.0) / 1.94384; end; // m/s per knot
function V_NONE: Float; begin result := 1e9; end;
// The panel face (c172_model PANEL_Z).
function PANEL_Z: Float; begin result := -1.3; end;

var
  FKeys: TVecArray;
  FHotspots: Variant;
  FC172: Variant;

function FLAP: TVec; begin result := [0.62, 3.05]; end;
function AILERON: TVec; begin result := [3.07, 5.13]; end;
function TANK: TVec; begin result := [0.62, 2.55]; end;
function PROP_HUB: TVec; begin result := [0.0, -0.03, -3.3]; end;
function EYE: TVec; begin result := [-0.27, 0.46, -0.52]; end;

function wingSect(xs: Float): TSect;
begin
  var le, c: Float;
  if xs <= 2.55 then
  begin
    le := -0.97;
    c := 1.65;
  end else
  begin
    var t := (xs - 2.55) / (SPAN - 2.55);
    c := 1.65 - 0.5 * t;
    le := 0.68 - c;
  end;
  var tf := 1.0;
  var y := 0.7 + 0.0302 * xs;
  if xs > 5.3 then
  begin
    // Rounded, slightly drooped tip.
    var u := Min((xs - 5.3) / (SPAN - 5.3), 1);
    var k := 1 - Sqrt(Max(1 - u * u, 0));
    le := le + c * 0.3 * k;
    c := c - c * 0.3 * k;
    tf := Sqrt(Max(1 - u * u, 0));
  end;
  if xs > 5.0 then y := y - 0.05 * Sqr((xs - 5.0) / 0.5);
  var incl := ((1.5 - (3.0 * xs) / SPAN) * PI) / 180;
  var dih := 0.0302;
  var up: TVec := [-dih, Cos(incl), Sin(incl)];
  var ul := Hypot3(up[0], up[1], up[2]);
  result := sect([xs, y, le], c, [0.0, -Sin(incl), Cos(incl)], [up[0] / ul, up[1] / ul, up[2] / ul], tf);
end;

function FUSE_KEYS: TVecArray;
begin
  if FKeys.Length = 0 then
    FKeys := [
      V7(-3.17, 0.215, 0.175, -0.035, -0.245, 2.0, 2.0),
      V7(-3.14, 0.3, 0.215, -0.04, -0.33, 2.2, 2.2),
      V7(-3.08, 0.385, 0.245, -0.05, -0.44, 2.4, 2.4),
      V7(-2.98, 0.445, 0.268, -0.06, -0.54, 2.6, 2.7),
      V7(-2.75, 0.505, 0.292, -0.07, -0.61, 2.8, 3.0),
      V7(-2.4, 0.538, 0.31, -0.075, -0.65, 3.0, 3.2),
      V7(-2.05, 0.556, 0.322, -0.075, -0.68, 3.2, 3.4),
      V7(-1.72, 0.57, 0.335, -0.065, -0.705, 3.4, 3.6),
      V7(-1.35, 0.58, 0.5, -0.05, -0.72, 3.7, 3.6),
      V7(-0.97, 0.585, 0.655, -0.04, -0.73, 4.2, 3.6),
      V7(-0.6, 0.585, 0.64, -0.04, -0.73, 4.4, 3.6),
      V7(0.5, 0.585, 0.64, -0.04, -0.73, 4.4, 3.6),
      V7(0.85, 0.565, 0.625, -0.045, -0.725, 4.0, 3.5),
      V7(1.3, 0.52, 0.56, -0.05, -0.715, 3.4, 3.2),
      V7(1.8, 0.45, 0.48, -0.045, -0.62, 3.0, 2.9),
      V7(2.4, 0.36, 0.405, -0.02, -0.45, 2.6, 2.6),
      V7(3.2, 0.245, 0.335, 0.04, -0.22, 2.4, 2.4),
      V7(4.0, 0.135, 0.3, 0.1, -0.04, 2.2, 2.2),
      V7(4.45, 0.065, 0.28, 0.15, 0.06, 2.0, 2.0),
      V7(4.62, 0.02, 0.262, 0.17, 0.12, 2.0, 2.0)
    ];
  result := FKeys;
end;

// Monotone cubic through the keys (no overshoot between stations).
function pchip(col: Integer; z: Float): Float;
var
  k: TVecArray;
  n: Integer;

  function h(i: Integer): Float;
  begin
    result := k[i + 1][0] - k[i][0];
  end;

  function d(i: Integer): Float;
  begin
    result := (k[i + 1][col] - k[i][col]) / h(i);
  end;

  function slope(i: Integer): Float;
  begin
    if (i = 0) or (i = n - 1) then
    begin
      if i = 0 then exit(d(0)) else exit(d(n - 2));
    end;
    var a := d(i - 1); var b := d(i);
    if a * b <= 0 then exit(0);
    var w1 := 2 * h(i) + h(i - 1); var w2 := h(i) + 2 * h(i - 1);
    result := (w1 + w2) / (w1 / a + w2 / b);
  end;

begin
  k := FUSE_KEYS;
  n := k.Length;
  if z <= k[0][0] then exit(k[0][col]);
  if z >= k[n - 1][0] then exit(k[n - 1][col]);
  var i := n - 2;
  for var j := 0 to n - 2 do
    if z < k[j + 1][0] then
    begin
      i := j;
      break;
    end;
  var t := (z - k[i][0]) / h(i);
  var y0 := k[i][col]; var y1 := k[i + 1][col];
  var m0 := slope(i) * h(i); var m1 := slope(i + 1) * h(i);
  var t2 := t * t; var t3 := t2 * t;
  result := (2 * t3 - 3 * t2 + 1) * y0 + (t3 - 2 * t2 + t) * m0 + (-2 * t3 + 3 * t2) * y1 + (t3 - t2) * m1;
end;

function sec(z: Float): TFuseSec;
begin
  result.w := pchip(1, z);
  result.top := pchip(2, z);
  result.mid := pchip(3, z);
  result.bot := pchip(4, z);
  result.nt := pchip(5, z);
  result.nb := pchip(6, z);
end;

function fuse(z: Float): TVec;
begin
  var s := sec(z);
  result := [s.top, s.mid, s.bot];
end;

function mkLeg(const at: TVec; r, travel, steer, foldVn: Float; const foldKick: TVec; const name: String): Variant;
begin
  var o := NewObj;
  o.at := at; o.wheelR := r; o.travel := travel; o.k := 70000; o.c := 7000; o.nfMax := 120000;
  o.steer := steer; o.brakes := at[0] <> 0; o.sideK := 5000; o.sideMu := 0.9; o.rollK := 80;
  o.rollMu := 0.025; o.brakeK := 2500; o.brakeMu := 0.55; o.foldVn := foldVn; o.foldKick := foldKick;
  o.name := name;
  result := leg(o);
end;

function hotspot(const at: TVec; r: Float; click, hold, wheel: Variant): Variant;
begin
  result := NewObj;
  result.at := at;
  result.r := r;
  result.click := click;
  result.hold := hold;
  result.wheel := wheel;
end;

function wheelPair(const a, b: String): Variant;
begin
  result := Arr([a, b]);
end;

function HOTSPOTS: Variant;
begin
  if IsUndef(FHotspots) then
    FHotspots := Frozen(Arr([
      // The trim wheel: rolled forward, nose down.
      hotspot([0.0, -0.4, PANEL_Z + 0.05], 0.03, JNull, JNull, wheelPair('trim_down', 'trim_up')),
      // The two course deviation indicators: the wheel turns the OBS / tunes the ADF.
      hotspot([-0.075, 0.09, PANEL_Z], 0.042, JNull, JNull, wheelPair('obs_right', 'obs_left')),
      hotspot([-0.075, -0.005, PANEL_Z], 0.042, JNull, JNull, wheelPair('adf_next', 'adf_prev')),
      // Heading indicator: a click sets it to the compass; altimeter: to the QNH.
      hotspot([-0.27, -0.005, PANEL_Z], 0.042, 'heading_sync', JNull, JNull),
      hotspot([-0.175, 0.09, PANEL_Z], 0.042, 'baro_qnh', JNull, JNull),
      // Scroll the navigation receiver to tune a nearby station.
      hotspot([0.07, 0.01, PANEL_Z], 0.07, JNull, JNull, wheelPair('nav_next', 'nav_prev'))
    ]));
  result := FHotspots;
end;

function contact(const p: TVec; const part: String): Variant;
begin
  result := Arr([p, part]);
end;

function C172: TSpec;
begin
  if not IsUndef(FC172) then exit(FC172);
  var s := NewObj;
  s.id := 0;
  s.name := 'Cessna 172RG';
  s.keys := Arr(['c172', '172', 'cessna']);
  s.blurb := 'Four-seat single, 180 hp, retractable gear. Forgiving and slow: 125 kt flat out.';

  // ---- geometry the flight and damage models need
  s.span := SPAN;
  asm (@s).wingSect = @wingSect; (@s).fuse = @fuse; end;
  s.aileron := AILERON;
  s.tank := TANK;
  var tail := NewObj;
  tail.finY0 := 0.27;
  tail.finH := 1.53;
  tail.rudderY0 := 0.22;
  tail.rudderH := 1.57;
  tail.stabRoot := 0.34;
  tail.elevRoot := 0.12;
  tail.breakZ := V2(1.4, 2.7);
  tail.finBase := v3(0.0, 0.27, 4.35);
  tail.finTip := v3(0.0, 1.8, 4.1);
  tail.stabTip := v3(1.65, 0.11, 4.15);
  s.tail := tail;
  s.eye := EYE;
  s.hotspots := HOTSPOTS;
  s.contacts := Arr([
    contact([0.0, -0.035, -3.17], Part_Nose),
    contact([0.0, -0.6, -2.6], Part_Nose),
    contact([0.0, 0.31, -2.45], Part_Nose),
    contact([-0.5, -0.1, -2.6], Part_Nose),
    contact([0.5, -0.1, -2.6], Part_Nose),
    contact([0.0, -0.72, -1.5], Part_Belly),
    contact([0.0, -0.73, 0.0], Part_Belly),
    contact([0.0, -0.7, 0.9], Part_Belly),
    contact([-0.58, 0.05, -1.2], Part_Side),
    contact([0.58, 0.05, -1.2], Part_Side),
    contact([-0.58, 0.05, 0.4], Part_Side),
    contact([0.58, 0.05, 0.4], Part_Side),
    contact([0.0, 0.52, -1.35], Part_Roof),
    contact([0.0, 0.5, 1.6], Part_Roof)
  ]);
  var tailPts: TVecArray := [v3(0.0, -0.45, 2.4), v3(0.0, -0.12, 3.6), v3(0.0, 0.19, 4.62), v3(0.0, 0.34, 3.2)];
  s.tailPts := tailPts;
  var wingSt: TFloatArray := [0.45 / SPAN, 1.5 / SPAN, 2.6 / SPAN, 3.7 / SPAN, 4.7 / SPAN];
  s.wingSt := wingSt;
  // nose, left tip, right tip, tail, fin top, belly, lowest point of the propeller
  var hard: TVecArray := [v3(0.0, -0.03, -3.62), v3(-5.5, 0.82, -0.2), v3(5.5, 0.82, -0.2), v3(0.0, 0.19, 4.62),
                          v3(0.0, 1.83, 4.1), v3(0.0, -0.73, 0.0), v3(0.0, -1.0, -3.3)];
  s.hard := hard;
  s.gear := Arr([
    mkLeg([0.0, -1.5, -2.87], NOSE_R, 0.12, 1.0, 4.5, [-0.6, 0.0, 0.0], 'NOSE GEAR'),
    mkLeg([-1.25, -1.5, 0.3], MAIN_R, 0.1, 0.0, 6.5, [0.4, 0.0, 0.5], 'LEFT MAIN GEAR'),
    mkLeg([1.25, -1.5, 0.3], MAIN_R, 0.1, 0.0, 6.5, [0.4, 0.0, -0.5], 'RIGHT MAIN GEAR')
  ]);
  var hull := NewObj;
  hull.k := 60000; hull.c := 9000; hull.nfMax := 120000; hull.drag := 3000;
  s.hull := hull;

  // ---- mass and aerodynamics
  // Two aboard and most of the fuel (maximum takeoff weight is 1157 kg).
  s.mass := 1100.0;
  // 62 US gal usable of avgas; about 2 gal/h idling and 14 at full power
  s.fuelKg := 169.0;
  s.fuelFlow := v3(0.0015, 0.0105, 0.0135);
  // Two up front included; the rear seats and the baggage are well aft.
  s.payload := v3(160.0, 420.0, 0.95);
  s.mac := 1.49;
  s.cg := v3(0.27, 0.16, 0.37);
  s.fuelArm := 0.2;
  // pitch, yaw, roll (kg m²)
  s.inertia := v3(1825.0, 2667.0, 1285.0);
  s.wingArea := 16.2;
  s.b := 11.0;
  s.cl0 := 0.25;
  s.clA := 5.0;
  s.cd0 := 0.034;
  s.kInd := 0.055;
  s.cdGear := 0.009;
  s.cdFlap := V2(0.026, 0.0);
  s.flapCl := 0.35;
  s.stallAlpha := 0.27;
  s.stallFlap := 0.0;
  s.stallSlat := 0.0;
  s.alphaTrim := 0.24;
  s.mcrit := 0.0;
  s.cdWave := 0.0;
  s.spoilerCd := 0.0;
  s.spoilerCl := 0.0;
  s.chute := JNull;
  s.flaps := V4(0.0, 10.0, 20.0, 30.0);
  // 110 kt for the first notch, 85 kt beyond.
  s.vfe := V4(V_NONE, 110.0 * KT_, 85.0 * KT_, 85.0 * KT_);
  s.flapRate := RT(1.0) / 7.0;
  s.slatsAt := 0;
  s.gearRate := RT(1.0) / 6.0;
  // 163 kt indicated; flutter sets in past 185.
  s.vne := 83.9;
  s.mmo := 0.0;
  s.flutterV := 95.0;
  s.inletMach := 0.0;
  s.dryMach := 0.0;
  // Limit load is 4.4 g; hold more than that and the spar fatigues, 6.6 g snaps it outright.
  s.gLimit := 4.6;
  s.gBreak := 6.6;
  s.fbwG := 0.0;
  s.steerMax := 0.45;
  s.steerFade := 0.0;
  // 180 hp at 2700 rpm turning a 76 in fixed-pitch propeller.
  var e := NewObj;
  e.kind := EngineKind_Piston;
  e.power := 134000.0;
  e.wRated := (RT(2700.0) * TAU) / 60.0;
  e.propD := 1.93;
  e.ct0 := 0.096;
  e.cp0 := 0.059;
  e.jT := 1.05;
  e.jP := 1.5;
  e.propI := 3.0;
  e.staticThrust := 2500.0;
  e.fric0 := 15.0;
  e.fric1 := 35.0;
  e.bladeBreakY := PROP_HUB[1] + 0.42;
  s.engine := Frozen(e);
  var h := NewObj;
  h.qRef := 2200.0; h.aMax := 2.6; h.dampV := 68.0; h.adMin := 0.3; h.adMax := 2.6;
  h.pitchK := 7.0; h.pitchKLost := 2.0; h.pitchCtl := 0.6; h.alphaCtl := 0.26; h.pitchD := 3.2;
  h.rollCtl := 4.0; h.rollD := 4.0; h.rollBeta := 0.8; h.rollClean := 1.0;
  h.yawCtl := 1.3; h.yawBeta := 4.5; h.yawD := 2.4; h.dihedral := 0.3; h.adverse := 0.35;
  h.stallPitch := 0.9; h.stallDrop := 1.8; h.stallYaw := 2.5;
  s.handling := Frozen(h);

  // ---- the game around it
  // starting speed in the air (m/s), and on a final approach with that flap notch
  s.cruise := 55.0;
  s.approach := V2(36.0, 2);
  s.camDist := 16.0;
  s.shadowR := 6.2;
  s.sound := 'piston';
  FC172 := Frozen(s);
  result := FC172;
end;

end.
