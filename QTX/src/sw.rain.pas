unit sw.rain;

// 1:1 port of NativeJS/src/rain.js
// Rain on the windows (port of src/rain.rs): how wet the glass is, and how far
// the water on it has moved. The drops are drawn by render/precip (its glass
// pass, after plane.wgsl rain_water); this is the state they are drawn from.
// Three kinds of water move differently, each with its own running phase (so
// a change of speed never makes the pattern jump): beads that land and sit,
// drops that run down under gravity while the airflow is too weak to hold
// them, and drops and streaks the airflow drives back over the glass.

interface

uses
  qtx.sysutils, sw.js, sw.math;

type
  TGlass = class
  public
    wet, beads, slide, flow: Float;
    rain, kt: Float;
    // Glass that has been out in `rain` long enough to settle (dry at 0).
    constructor Create(arain: Float = 0);
    function settled(arain, akt: Float): Float;
    // Advance by dt s in `rain` (0..1) at `kt` knots indicated airspeed.
    procedure step(dt, arain, akt: Float);
    // The phases for the glass draw: [beads, slide, flow].
    function phases: TVec;
  end;

// How strongly the airflow drags a drop along, 0..1 (kt indicated).
function mobility(kt: Float): Float;
// How fast the airflow drives the drops over the glass, m/s.
function flowSpeed(kt: Float): Float;

implementation

function smooth(a, b, x: Float): Float;
begin
  var t := Min(Max((x - a) / (b - a), 0), 1);
  result := t * t * (3 - 2 * t);
end;

function mobility(kt: Float): Float;
begin
  result := smooth(8, 40, kt);
end;

function flowSpeed(kt: Float): Float;
begin
  result := Min(mobility(kt) * 0.25 * Pow(kt / 60, 2), 6);
end;

function rates(rain, kt: Float): TVec;
begin
  var gain := rain * 0.045;
  var loss := RT(1) / 300 + 0.012 * mobility(kt) + 0.22 * smooth(70, 220, kt);
  result := [gain, loss];
end;

constructor TGlass.Create(arain: Float = 0);
begin
  wet := 0;
  beads := 0;
  slide := 0;
  flow := 0;
  wet := settled(arain, 0);
end;

function TGlass.settled(arain, akt: Float): Float;
begin
  var gl := rates(arain, akt);
  if gl[0] <= 0 then result := 0 else result := gl[0] / (gl[0] + gl[1]);
end;

procedure TGlass.step(dt, arain, akt: Float);
begin
  if not (dt > 0) then exit;
  arain := Min(Max(arain, 0), 1);
  if IsNaNJS(akt) then akt := 0;  // (kt || 0)
  akt := Max(akt, 0);
  var gl := rates(arain, akt);
  var gain := gl[0]; var loss := gl[1];
  var w := wet;
  wet := Min(Max(w + dt * (gain * (1 - w) - loss * w), 0), 1);
  if (wet < 1e-3) and (arain = 0) then wet := 0;
  var mob := mobility(akt);
  beads := RemEuclid(beads + dt * (0.015 + 0.1 * arain), 4096);
  slide := RemEuclid(slide + dt * 0.035 * (1 - mob), 4096);
  flow := RemEuclid(flow + dt * flowSpeed(akt), 4096);
  rain := arain;
  kt := akt;
end;

function TGlass.phases: TVec;
begin
  result := [beads, slide, flow];
end;

end.
