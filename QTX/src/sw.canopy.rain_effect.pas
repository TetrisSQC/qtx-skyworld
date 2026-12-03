unit sw.canopy.rain_effect;

// 1:1 port of NativeJS/src/canopy/rain_effect.js
// Rain on the canopy (CanopyRainEffect): how many drops the rain puts on each
// pane this frame, how big, and how wet the glass is as a whole (the thin
// film that dims the view a little; sw.rain TGlass). When the rain stops no
// new drops come, but those on the glass stay until they run off or dry.
//
// One of the canopy system's effects: each has update(dt, env, cfg, out) and
// writes its share of the frame's uniform `out` (sw.canopy.system). Ice, fog
// on the inside, snow and wipers can be added the same way.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.rain, sw.canopy.physics, sw.canopy.config;

type
  // what the canopy system tells its effects each frame, in the body frame (JS env)
  TCanopyEnv = class(JObject)
    rain, kt: Float;
    airBody, gBody, downBody, accBody: TVec;
    tempC: Float;
  end;

  // the frame's share an effect writes (JS frame): drops per pane, the rain
  TCanopyFrame = class
  public
    spawn: TVec;
    rain: Float;
  end;

  TCanopyEffect = class
  public
    name: String;
    procedure reset; virtual;
    procedure update(dt: Float; env: TCanopyEnv; cfg: Variant; outp: TCanopyFrame); virtual; abstract;
  end;

  TCanopyRainEffect = class(TCanopyEffect)
  public
    glass: TGlass;
    // drops owed to each pane (the fraction carried over)
    owed: TVec;
    // the rain on the glass now, 0..1
    rain: Float;
    // seconds since rain last fell on the glass
    dry: Float;
    constructor Create;
    // Forget the water (a new flight).
    procedure reset; override;
    // cfg: sw.canopy.config settings plus the quality's `density`. Writes the
    // drops to put down per pane into out.spawn and their size's rain into out.rain.
    procedure update(dt: Float; env: TCanopyEnv; cfg: Variant; outp: TCanopyFrame); override;
    // the glass's film of water, 0..1
    function wet: Float;
  end;

implementation

const
  // most drops put down on one pane in a frame (a long frame should not empty the pool)
  MAX_SPAWN = 2048;

procedure TCanopyEffect.reset;
begin
end;

constructor TCanopyRainEffect.Create;
begin
  name := 'rain';
  glass := TGlass.Create(0);
  owed := [0.0, 0.0, 0.0];
  rain := 0;
  dry := 1e9;
end;

procedure TCanopyRainEffect.reset;
begin
  glass := TGlass.Create(0);
  owed := [0.0, 0.0, 0.0];
  dry := 1e9;
end;

procedure TCanopyRainEffect.update(dt: Float; env: TCanopyEnv; cfg: Variant; outp: TCanopyFrame);
begin
  var rn := canopyRain(cfg, env.rain);
  rain := rn;
  glass.step(dt, rn, env.kt);
  if rn > 0.005 then dry := 0 else dry := dry + dt;
  var fs := FACES;
  for var k := 0 to 2 do
  begin
    var rate: Float := 0;
    if rn > 0.005 then rate := spawnRate(rn, impactSpeed(fs[k], env.airBody, env.downBody), JNum(cfg.density));
    owed[k] := Min(owed[k] + rate * dt, MAX_SPAWN);
    var n := MathFloor(owed[k]);
    owed[k] := owed[k] - n;
    outp.spawn[k] := n;
  end;
  outp.rain := rn;
end;

function TCanopyRainEffect.wet: Float;
begin
  result := glass.wet;
end;

end.
