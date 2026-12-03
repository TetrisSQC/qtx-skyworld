unit sw.aircraft.heli_spec;

// 1:1 port of NativeJS/src/aircraft/heli_spec.js
// The light helicopter (sw.aircraft.heli_model): a fictional two-seat piston
// helicopter of the Robinson R22 class, flown by stepRotor (sw.plane, heli.js)
// instead of the wing. Its figures are that class's published ones, rounded:
// rotor 7.67 m across at 530 rpm, maximum weight 622 kg (about 390 empty),
// 124 hp derated, 100 l of fuel, VNE 102 KIAS, cruise about 95 kt, a hover
// burning some 30 l an hour. No real type: the numbers set the feel.
// The fixed-wing fields it shares with the Robin are there for the systems
// that read every Spec (damage, sound, gauges); the flight model ignores them.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.aircraft.spec, sw.airframe, sw.aircraft.dr400_spec, sw.aircraft.heli_model;

function HELI: TSpec;

implementation

function KT_: Float; begin result := RT(1.0) / 1.94384; end;
function V_NONE: Float; begin result := 1e9; end;

var FHELI: Variant;

function skid(x, z: Float; const name: String): Variant;
begin
  result := leg(O(['at', Arr([x, SKID_Y, z]), 'wheelR', 0.02, 'travel', 0.03, 'k', 40000, 'c', 4000, 'nfMax', 60000, 'steer', 0, 'brakes', true,
    'sideK', 9000, 'sideMu', 0.6, 'rollK', 9000, 'rollMu', 0.45, 'brakeK', 4000, 'brakeMu', 0.6, 'foldVn', 1e9, 'foldKick', Arr([0, 0, 0]), 'name', name]));
end;

// A small "wing" inside the cabin (the gust probes and the damage model ask for one).
function heliWingSect(x: Float): Variant;
begin
  result := O(['le', Arr([x, 0.3, -0.25]), 'c', 0.4, 'cdir', Arr([0, 0, 1]), 'up', Arr([0, 1, 0]), 'tf', 1]);
end;

function heliFuse(z: Variant): Variant;
begin
  result := Arr([0.75, 0.1, -0.6]);
end;

function heliSees(e, d: Variant): Boolean;
begin
  result := seesInside(TVec(e), TVec(d));
end;

function vv(const v: TVec): Variant;
begin
  result := NewArr;
  for var x in v do result.push(x);
end;

function HELI: TSpec;
begin
  if not IsUndef(FHELI) then exit(FHELI);
  var s := ObjAssign(NewObj, DR400);
  s.id := 30;
  s.name := 'LH-2 Leichthubschrauber';
  s.keys := Arr(['heli', 'lh2', 'helicopter']);
  s.blurb := 'Fictional two-seat piston helicopter of the R22 class. Collective on the throttle keys, cyclic on the stick, pedals for the tail rotor; it autorotates with the engine off.';
  var hub := HUB;
  var tailHub := TAIL_HUB;
  s.rotor := Frozen(O([
    'radius', ROTOR_R,
    'rpm', 530,
    // full collective at sea level and governed speed lifts the maximum weight with some to spare
    'thrust', 8200,
    'hub', vv(hub),
    'tail', vv(tailHub),
    'dragArea', 1.05,
    'cyclic', 2.4,
    'pedal', 2600,
    'vne', 102 * KT_ * 1.05]));
  s.span := 0.5;
  asm (@s).wingSect = @heliWingSect; (@s).fuse = @heliFuse; (@s).seesInside = @heliSees; end;
  s.eye := vv(EYE);
  s.hotspots := NewArr;
  s.contacts := Arr([
    Arr([Arr([0, -0.1, -1.45]), Part_Nose]),
    Arr([Arr([0, -0.55, -1.0]), Part_Nose]),
    Arr([Arr([0, -0.62, 0.0]), Part_Belly]),
    Arr([Arr([-0.55, 0.0, -0.4]), Part_Side]),
    Arr([Arr([0.55, 0.0, -0.4]), Part_Side]),
    Arr([Arr([0, 0.95, 0.2]), Part_Roof])]);
  s.tailPts := Arr([Arr([0, 0.4, 1.5]), Arr([0, 0.5, 3.0]), Arr([0, 0.6, 4.85]), Arr([0, 0.06, 4.9])]);
  s.wingSt := Arr([0.2, 0.5, 0.8, 0.95, 1.0]);
  // nose, left and right (the skids), tail, fin top, belly, the rotor's lowest point
  s.hard := Arr([
    Arr([0, -0.1, -1.45]),
    Arr([-SKID_X, SKID_Y, 0]),
    Arr([SKID_X, SKID_Y, 0]),
    Arr([0, 0.6, 4.95]),
    Arr([0, 1.34, 4.84]),
    Arr([0, -0.62, 0]),
    Arr([0, hub[1] - 0.3, -ROTOR_R])]);
  s.gear := Arr([skid(-SKID_X, -0.85, 'LEFT SKID'), skid(SKID_X, -0.85, 'RIGHT SKID'), skid(-SKID_X, 0.85, 'LEFT SKID'), skid(SKID_X, 0.85, 'RIGHT SKID')]);
  // two aboard and half the fuel: about 390 kg empty, 160 kg of people, 36 kg of fuel
  s.mass := 590;
  s.fuelKg := 72;
  // kg/s: about 30 l/h in a hover at light collective, 40 at full
  s.fuelFlow := Arr([0.0058, 0.0085, 0.0085]);
  s.payload := Arr([160, 230, 0.0]);
  s.cg := Arr([0.25, 0.1, 0.4]);
  s.fuelArm := 0.1;
  // pitch, yaw, roll (kg m²)
  s.inertia := Arr([700, 820, 300]);
  s.wingArea := 1.2;
  s.b := 2 * ROTOR_R;
  s.flaps := Arr([0]);
  s.vfe := Arr([V_NONE]);
  s.gearRate := 0;
  s.vne := 102 * KT_ * 1.05;
  s.flutterV := 70;
  s.gLimit := 3.5;
  s.gBreak := 5;
  s.steerMax := 0;
  s.engine := Frozen(ObjAssign(ObjAssign(NewObj, DR400.engine), O(['power', 92000, 'wRated', (530 * 2 * PI) / 60, 'propD', 2 * ROTOR_R, 'staticThrust', 0, 'bladeBreakY', -10])));
  // ---- the game around it
  // starting speed in the air (m/s): an 80 kt cruise; the approach at 60 kt
  s.cruise := 41;
  s.approach := Arr([31, 0]);
  s.camDist := 11;
  s.shadowR := 5.5;
  s.sound := 'piston';
  FHELI := Frozen(s);
  result := FHELI;
end;

end.
