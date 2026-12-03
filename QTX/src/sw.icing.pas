unit sw.icing;

// 1:1 port of NativeJS/src/icing.js
// Ice (port of src/icing.rs): on the leading edges and the windshield in
// cloud or rain below freezing, over the pitot tube without its heat, and in
// a piston engine's carburettor in damp air at part throttle. The rates are
// the textbook's rough ones (light about 0.5 mm a minute, severe over 2), the
// effects the usual rules of thumb: a thin rough layer costs a quarter of the
// wing's best lift and doubles its drag. Estimates for a game, not icing data.
//
//   plane.iceEnv = { oatC, wet, humidity };          // the air, each step (weather.js applyTo)
//   plane.ice.step(dt, env, heat, tas, piston, throttle, airborne);

interface

uses
  qtx.sysutils, sw.js, sw.math;

type
  // The air round the aircraft as icing goes (plain JS object).
  TIceEnv = class(JObject)
    oatC: Float;
    wet: Float;
    humidity: Float;
  end;

  TIce = class
  public
    // on the leading edges (mm)
    wingMm: Float;
    // the pitot tube iced over, 0..1
    pitot: Float;
    // the carburettor iced up, 0..1
    carb: Float;
    // the windshield frosted, 0..1
    screen: Float;
    constructor Create;
    procedure reset;
    // How fast ice builds on a leading edge (mm a minute): most from -15 to 0 °C, faster with speed (v m/s).
    class function rate(env: TIceEnv; v: Float): Float;
    // One step. heat: {pitot, antiIce (wing, engine and windshield: a jet's
    // bleed air), carb}; v: true airspeed (m/s); piston: it has a carburettor;
    // throttle 0..1; airborne.
    procedure step(dt: Float; env: TIceEnv; heat: Variant; v: Float; piston: Boolean; throttle: Float; airborne: Boolean);
    // share of the leading edges' worst ice, 0..1
    function frac: Float;
    // what the ice takes off the stall angle of attack (rad)
    function stallLoss: Float;
    // what it multiplies the lift by
    function liftK: Float;
    // the drag it adds (coefficient)
    function dragAdd: Float;
    // its weight (kg) on a wing of this area (m²): a band along the leading edge
    function mass(wingArea: Float): Float;
    // what a piston engine keeps of its power, and with the carb heat pulled
    function engineK(carbHeat: Boolean): Float;
    function pitotBlocked: Boolean;
    // worth a caution
    function any: Boolean;
    // the caution's words (German, as the HUD speaks), or ''
    function note: String;
  end;

// The air's temperature (°C) at height h (m), from the freezing level (m) and the standard lapse.
function oatAt(h, freezing: Float): Float;
// The air round the aircraft as icing goes: oatC; wet = visible moisture
// (cloud or rain) 0..1; humidity 0..1. In the cloud layer (base..top, cover)
// and in rain (icing.rs via frame.rs). humidity: null/undefined for the default.
function iceEnv(h, freezing, base, top, cover, rain: Float; humidity: Variant): TIceEnv; overload;
function iceEnv(h, freezing, base, top, cover, rain: Float): TIceEnv; overload;

implementation

function smooth(a, b, x: Float): Float;
begin
  var t := Min(Max((x - a) / (b - a), 0), 1);
  result := t * t * (3 - 2 * t);
end;

function oatAt(h, freezing: Float): Float;
begin
  result := (freezing - h) * 0.0065;
end;

function iceEnv(h, freezing, base, top, cover, rain: Float; humidity: Variant): TIceEnv;
begin
  var layer := smooth(base - 120, base + 60, h) * (1 - smooth(top - 60, top + 120, h));
  var wet := Min(layer * Pow(Max(cover, 0), 1.5) + Max(rain, 0), 1);
  result := new TIceEnv;
  result.oatC := oatAt(h, freezing);
  result.wet := wet;
  if IsNullish(humidity) then result.humidity := 0.45 + 0.5 * wet
  else result.humidity := humidity;
end;

function iceEnv(h, freezing, base, top, cover, rain: Float): TIceEnv;
begin
  result := iceEnv(h, freezing, base, top, cover, rain, JNull);
end;

constructor TIce.Create;
begin
  wingMm := 0;
  pitot := 0;
  carb := 0;
  screen := 0;
end;

procedure TIce.reset;
begin
  screen := 0;
  carb := 0;
  pitot := 0;
  wingMm := 0;
end;

class function TIce.rate(env: TIceEnv; v: Float): Float;
begin
  var cold := smooth(1, -2, env.oatC) * smooth(-25, -12, env.oatC);
  result := 2 * env.wet * cold * Min(Max(v / 60, 0.25), 1.6);
end;

procedure TIce.step(dt: Float; env: TIceEnv; heat: Variant; v: Float; piston: Boolean; throttle: Float; airborne: Boolean);
begin
  var mn := dt / 60;
  var rateV: Float := 0;
  if airborne then rateV := TIce.rate(env, v);
  if Truthy(heat.antiIce) then
  begin
    wingMm := Max(wingMm - 2 * mn, 0);
    screen := Max(screen - dt / 15, 0);
  end
  else
  begin
    wingMm := wingMm + rateV * mn;
    screen := Min(screen + rateV * mn * 0.25, 1);
  end;
  // above freezing it melts; in clear dry air below it slowly goes
  if env.oatC > 0 then
  begin
    var melt := (0.4 + 0.5 * env.oatC) * mn;
    wingMm := Max(wingMm - melt, 0);
    screen := Max(screen - melt * 0.3, 0);
  end
  else if env.wet < 0.05 then
  begin
    wingMm := Max(wingMm - 0.04 * mn, 0);
    screen := Max(screen - 0.01 * mn, 0);
  end;
  wingMm := Min(wingMm, 40);
  // the pitot ices over in a minute or so without its heat
  if Truthy(heat.pitot) or (env.oatC > 2) then pitot := Max(pitot - dt / 12, 0)
  else if airborne and (env.wet > 0.2) and (env.oatC < 0.5) then pitot := Min(pitot + RT(dt / 50) * env.wet, 1);
  // carburettor ice: the venturi cools damp air by up to 30 °C, worst at part throttle
  if piston then
  begin
    if Truthy(heat.carb) then carb := Max(carb - dt / 25, 0)
    else
    begin
      var band := smooth(-12, -5, env.oatC) * smooth(30, 18, env.oatC);
      var damp := smooth(0.5, 0.95, Max(env.humidity, env.wet));
      var part := Min(Max(1.15 - throttle, 0.15), 1);
      carb := Min(carb + RT(dt / 240) * band * damp * part, 1);
    end;
  end
  else carb := 0;
end;

function TIce.frac: Float;
begin
  result := Min(Max(wingMm / 20, 0), 1);
end;

function TIce.stallLoss: Float;
begin
  result := 0.09 * Sqrt(frac);
end;

function TIce.liftK: Float;
begin
  result := 1 - 0.12 * frac;
end;

function TIce.dragAdd: Float;
begin
  result := 0.035 * Sqrt(frac);
end;

function TIce.mass(wingArea: Float): Float;
begin
  result := wingArea * 0.2 * RT(wingMm / 1000) * 900;
end;

function TIce.engineK(carbHeat: Boolean): Float;
begin
  var k: Float := 1;
  if carbHeat then k := 0.92;
  result := (1 - Pow(carb, 1.5)) * k;
end;

function TIce.pitotBlocked: Boolean;
begin
  result := pitot > 0.8;
end;

function TIce.any: Boolean;
begin
  result := (wingMm > 1) or (pitot > 0.3) or (carb > 0.25);
end;

function TIce.note: String;
begin
  if not any then
  begin
    result := '';
    exit;
  end;
  var parts: TStrArray := [];
  if wingMm > 1 then parts.Add(Fixed(wingMm, 0) + ' mm an den Flügeln');
  if pitot > 0.3 then parts.Add('Pitotrohr vereist');
  if carb > 0.25 then parts.Add('Vergaservereisung');
  result := 'EIS: ' + parts.Join(', ');
end;

end.
