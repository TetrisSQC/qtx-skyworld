unit sw.pose;

// 1:1 port of NativeJS/src/pose.js
// Port of `Plane::pose` (src/plane.rs) and the Input lookup it uses
// (`Plane::input`), working from a plain animation state instead of the Plane.
// Damage (drooping/flapping ailerons) and the overspeed control-surface buzz
// are dropped.
//
// s (a JS object, TPlane.animState) = { aileron, elevator, rudder, flapDeg,
//   gear, steer, propAngle, propRate, compress, wheelRot, throttle, mixture,
//   trim, parkingBrake, canopy, running, ... } (see the JS header).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.aircraft.c172_model;

// The value an Input reads from the state (Rust `Plane::input`).
function inputValue(input: TInput; s: Variant): Float;
// Where every piece is relative to the body this instant: one column-major
// mat4 per piece, parents applied (Rust `Plane::pose`).
function pose(const pieces: TPieceArray; s: Variant): array of TMat4;
// How blurred the propeller is, 0 (blades) .. 1 (disc only), as main.rs.
function propBlur(propRate: Variant): Float;
// Whether a piece is drawn at this blur.
function visible(piece: TPiece; blur: Float): Boolean;

implementation

function M4_ID: TMat4; begin result := [1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0]; end;

function nz(v: Variant; d: Float): Float;
begin
  result := JNum(Coalesce(v, d));
end;

function b01(v: Variant): Float;
begin
  if Truthy(v) then result := 1 else result := 0;
end;

function inputValue(input: TInput; s: Variant): Float;
begin
  var flaps: Float;
  if IsNullish(s.flaps) then flaps := nz(s.flapDeg, 0) / nz(s.maxFlapDeg, 30) else flaps := JNum(s.flaps);
  var arg := JNum(Coalesce(input.arg, 0));
  var id := input.id;
  if id = 'Aileron' then exit(-arg * nz(s.aileron, 0));
  if (id = 'Elevator') or (id = 'Pitch') then exit(nz(s.elevator, 0));
  if (id = 'Rudder') or (id = 'Yaw') then exit(nz(s.rudder, 0));
  if id = 'Roll' then exit(nz(s.aileron, 0));
  if id = 'Flaps' then exit(flaps);
  if id = 'FlapLever' then exit(nz(s.flapLever, flaps)); // the selected notch over the last one
  if id = 'Slats' then exit(nz(s.slats, 0)); // (the C172 has none)
  if id = 'Spoiler' then
  begin
    // the speedbrake and, on the wing going down, the roll spoilers (Plane::input)
    if arg < 0 then exit(nz(s.spoilerL, 0));
    if arg > 0 then exit(nz(s.spoilerR, 0));
    exit(nz(s.spoilers, 0));
  end;
  if id = 'Gear' then exit(nz(s.gear, 1));
  if id = 'GearHandle' then
  begin
    if not IsNullish(s.gearHandle) then exit(JNum(s.gearHandle));
    if nz(s.gear, 1) >= 0.5 then exit(1) else exit(-1);
  end;
  if id = 'Compress' then
  begin
    if IsNullish(s.compress) then exit(0);
    exit(nz(s.compress[arg], 0));
  end;
  if id = 'Wheel' then
  begin
    if IsNullish(s.wheelRot) then exit(0);
    exit(nz(s.wheelRot[arg], 0));
  end;
  if id = 'Steer' then exit(nz(s.steer, 0));
  if id = 'Prop' then exit(FMod(nz(s.propAngle, 0), TAU));
  if id = 'Throttle' then exit(nz(s.throttle, 0));
  if id = 'Trim' then exit(nz(s.trim, 0));
  if (id = 'Master') or (id = 'Ignition') then
  begin
    var v: Variant;
    if id = 'Master' then v := s.master else v := s.ignition;
    if not IsNullish(v) then exit(JNum(v));
    exit(b01(s.running));
  end;
  if id = 'FuelControl' then exit(nz(s.fuelControl, 1)); // (the one fuel control: both levers)
  if id = 'Battery' then exit(nz(s.battery, 1)); // (the one battery master: both switches)
  if id = 'NdRange' then exit(nz(s.ndRange, 2));
  if id = 'Mixture' then exit(nz(s.mixture, 1));
  if id = 'ParkingBrake' then exit(b01(s.parkingBrake));
  if id = 'Brake' then
  begin
    var k := 1;
    if arg < 0 then k := 0;
    var v: Variant := Undefined;
    if not IsNullish(s.brake) then v := s.brake[k];
    if IsNullish(v) then
    begin
      if arg < 0 then v := s.brakeLeft else v := s.brakeRight;
    end;
    exit(nz(v, 0));
  end;
  if id = 'LandingLights' then exit(b01(s.landingLights));
  if id = 'FuelValve' then exit(nz(s.fuelValve, 0));
  if id = 'PropControl' then exit(nz(s.propControl, 1)); // (1 = full fine)
  if id = 'CowlFlaps' then exit(nz(s.cowlFlaps, 0));
  if id = 'Reverser' then exit(nz(s.reverser, 0));
  if id = 'Speedbrake' then exit(nz(s.speedbrake, 0));
  if id = 'Mach' then exit(0); // not animated here
  if id = 'Canopy' then exit(nz(s.canopy, 0));
  result := 0;
end;

function pose(const pieces: TPieceArray; s: Variant): array of TMat4;
begin
  var gear := nz(s.gear, 1);
  // The doors open first, the legs swing, then the doors close again behind them.
  var legs := smoothstep(0.15, 0.85, gear);
  var comp: TFloatArray;
  if IsNullish(s.compress) then comp := [0.0, 0.0, 0.0] else comp := TFloatArray(s.compress);
  var steer := nz(s.steer, 0) * smoothstep(0.9, 1, gear);
  var outp: array of TMat4 := [];
  for var i := 0 to pieces.Length - 1 do
  begin
    var p := pieces[i];
    var a := p.anim;
    var local: TMat4;
    if a.kind = 'fixed' then local := M4_ID
    else if a.kind = 'move' then
    begin
      var t0 := a.turn[0]; var t1 := a.turn[1];
      var ang := t0.eval(inputValue(t0.input, s)) + t1.eval(inputValue(t1.input, s));
      if ang <> 0 then local := m4Hinge(p.pivot, p.axis, ang) else local := M4_ID;
      if (a.slide.gain <> 0) or (a.slide.offset_ <> 0) then
      begin
        var d := a.slide.eval(inputValue(a.slide.input, s));
        local := m4Mul(m4Translation([a.dir[0] * d, a.dir[1] * d, a.dir[2] * d]), local);
      end;
    end else local := kinematics(a, p, legs, steer, comp);
    if p.parent >= 0 then outp.Add(m4Mul(outp[p.parent], local)) else outp.Add(local);
  end;
  result := outp;
end;

function propBlur(propRate: Variant): Float;
begin
  result := Min(Max((nz(propRate, 0) - 30) / 25, 0), 1);
end;

function visible(piece: TPiece; blur: Float): Boolean;
begin
  if piece.vis = Vis_SlowProp then exit(blur < 1);
  if piece.vis = Vis_FastProp then exit(blur > 0);
  if piece.vis = Vis_Chute then exit(false);
  result := true;
end;

end.
