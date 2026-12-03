unit sw.canopy.physics;

// 1:1 port of NativeJS/src/canopy/physics.js (WGSL_CONSTS is the generated sw.canopy.consts)
// How water behaves on a canopy (the canopy weather system's physics, shared
// by the tests and the GPU: drops.js builds its WGSL from these constants).
//
// The glass is seen as three panes, chosen per pixel by the way the glass
// faces in the body frame (x right, y up, -z forward), the same split the
// glass shader has always made: the front (windshield), the sides and the
// top. Each pane is a square of PERIOD metres that wraps round (a torus), and
// the water on it is simulated in those coordinates: u, v along the pane's
// axes, in metres.
//
// A drop sits on the glass as a flattened cap. What moves it is the apparent
// gravity along the pane (gravity less the aircraft's own acceleration: a
// pull-up presses the water down) and the drag of the airflow over the glass
// (slowed in the boundary layer). What holds it is the contact line: a force
// that grows with the drop's size (its rim) while gravity and drag grow with
// its volume and area. So small drops stay put, big ones run first, and at
// speed everything is blown back; once moving, a drop's speed is limited by
// the friction of its contact line (overdamped).

interface

uses
  qtx.sysutils, sw.js, sw.math;

const
  VMAX = 12;
  FALL = 7;
  K_SPAWN = 300;

// a pane's side (m): the water pattern repeats this far apart
function PERIOD: Float;
// air density (kg/m³), a drop's drag coefficient
function RHO: Float;
function CD: Float;
// what the contact line holds (N per m of drop radius)
function PIN: Float;
// the friction of a moving contact line (N s/m², per m of radius)
function MOB: Float;
function TRAIL: Float;
function EVAP: Float;
function RMIN: Float;
function CATCH: Float;
function LOOK: Float;

// The three panes (JS objects): {name, n, u, v, bl, both?}.
function FACES: Variant;
function capVolume(r: Float): Float;
function capRadius(vol: Float): Float;
// What each pane feels, from the body frame: per face {g: [u, v] m/s², air: [u, v] m/s}.
function faceForces(const gBody, accBody, airBody: TVec): Variant;
// The force on a drop of radius r (m): apparent gravity g and airflow air along the pane ([u, v]).
function dropForce(r: Float; const g, air: TVec): TVec;
// How fast a drop runs (m/s, [u, v]); pin scales its hold.
function dropVelocity(r: Float; const g, air: TVec; pinK: Float = 1): TVec;
// How hard the rain hits a pane (m/s).
function impactSpeed(face: Variant; const airBody, downBody: TVec): Float;
// Drops a pane gets per second in `rain` (0..1), hit at `impact` m/s, at a quality's density.
function spawnRate(rain, impact: Float; density: Float = 1): Float;
// A new drop's radius on the glass (m) from a random h (0..1).
function impactRadius(h, rain, speed: Float): Float;

implementation

function PERIOD: Float; begin result := 1.2; end;
function RHO: Float; begin result := 1.2; end;
function CD: Float; begin result := 0.6; end;
function PIN: Float; begin result := 0.036; end;
function MOB: Float; begin result := 0.25; end;
function TRAIL: Float; begin result := 0.0006; end;
function EVAP: Float; begin result := 1e-6; end;
function RMIN: Float; begin result := 1e-4; end;
function CATCH: Float; begin result := 1.5; end;
function LOOK: Float; begin result := 4.5; end;

var FFaces: Variant;

function FACES: Variant;
begin
  if not Truthy(FFaces) then
    asm
      @FFaces = [
        { name: 'front', n: [0, 0.6, -0.8], u: [1, 0, 0], v: [0, 0.8, 0.6], bl: 1.0 },
        { name: 'side', n: [1, 0, 0], u: [0, 0, 1], v: [0, 1, 0], bl: 0.6, both: true },
        { name: 'top', n: [0, 1, 0], u: [1, 0, 0], v: [0, 0, 1], bl: 0.7 },
      ];
    end;
  result := FFaces;
end;

function vdot(const a: TVec; b: Variant): Float;
begin
  result := a[0] * Float(b[0]) + a[1] * Float(b[1]) + a[2] * Float(b[2]);
end;

// a vector's part along a pane, in its (u, v)
function along(face: Variant; const a: TVec): TVec;
begin
  var n := face.n;
  var k := vdot(a, n);
  var t: TVec := [a[0] - Float(n[0]) * k, a[1] - Float(n[1]) * k, a[2] - Float(n[2]) * k];
  result := [vdot(t, face.u), vdot(t, face.v)];
end;

function capVolume(r: Float): Float;
begin
  result := 1.0472 * r * r * r;
end;

function capRadius(vol: Float): Float;
begin
  result := CbrtF(Max(vol, 0) / 1.0472);
end;

function faceForces(const gBody, accBody, airBody: TVec): Variant;
begin
  var app: TVec := [gBody[0] - accBody[0], gBody[1] - accBody[1], gBody[2] - accBody[2]];
  var fs := FACES;
  result := NewArr;
  for var i := 0 to 2 do
  begin
    var f := fs[i];
    var a := along(f, airBody);
    var bl: Float := f.bl;
    var g := along(f, app);
    result.push(O(['g', Arr([g[0], g[1]]), 'air', Arr([a[0] * bl, a[1] * bl])]));
  end;
end;

function dropForce(r: Float; const g, air: TVec): TVec;
begin
  var m := 1000 * capVolume(r);
  var u := Hypot2(air[0], air[1]);
  var fd := 0.5 * RHO * CD * u * u * RT(1.5708 * r * r);
  var k: Float := 0;
  if u > 1e-4 then k := fd / u;
  result := [m * g[0] + air[0] * k, m * g[1] + air[1] * k];
end;

function dropVelocity(r: Float; const g, air: TVec; pinK: Float = 1): TVec;
begin
  var f := dropForce(r, g, air);
  var fl := Hypot2(f[0], f[1]);
  var hold := PIN * r * pinK;
  if fl <= hold then exit([0.0, 0.0]);
  var s := Min((fl - hold) / RT(MOB * r), VMAX);
  result := [(f[0] / fl) * s, (f[1] / fl) * s];
end;

function impactSpeed(face: Variant; const airBody, downBody: TVec): Float;
begin
  var rr: TVec := [airBody[0] + downBody[0] * FALL, airBody[1] + downBody[1] * FALL, airBody[2] + downBody[2] * FALL];
  var k := vdot(rr, face.n);
  if Truthy(face.both) then result := Abs(k) + 0.3 else result := Max(-k, 0) + 0.3;
end;

function spawnRate(rain, impact: Float; density: Float = 1): Float;
begin
  result := rain * K_SPAWN * impact * density * PERIOD * PERIOD;
end;

function impactRadius(h, rain, speed: Float): Float;
begin
  result := (0.4 + 2.0 * h * h) * 1e-3 * (0.7 + 0.6 * rain) / (1 + speed / 200);
end;

end.
