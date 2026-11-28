unit sw.particles;

// 1:1 port of NativeJS/src/particles.js
// Fire, smoke, sparks, dust and spray: the particles themselves (pure, for
// sw.crash and the tests); render/particles draws them. A particle is a JS
// object {pos, vel, age, life, s0, s1, kind, drag, buoy, alpha, col, heat, seed}.

interface

uses
  qtx.sysutils, sw.js, sw.math;

const
  K_FIRE = 0; K_SMOKE = 1; K_SPARK = 2; K_DUST = 3; K_MIST = 4;

type
  // The particles themselves: pure, so the crash can be tested without a GPU.
  TParticles = class
  public
    max: Integer;
    list: Variant;
    constructor Create(amax: Integer = 4000);
    procedure clear;
    // pos, vel: planet frame. o: {kind, life, s0, s1, drag, buoy, alpha, col, heat, seed}
    procedure emit(const pos, vel: TVec; o: Variant);
    // wind: planet-frame air velocity the smoke drifts with (m/s)
    procedure update(dt: Float); overload;
    procedure update(dt: Float; const wind: TVec); overload;
  end;

implementation

constructor TParticles.Create(amax: Integer = 4000);
begin
  max := amax;
  list := NewArr;
end;

procedure TParticles.clear;
begin
  list.length := 0;
end;

procedure TParticles.emit(const pos, vel: TVec; o: Variant);
begin
  if ArrLen(list) >= max then list.splice(0, ArrLen(list) - max + 1);
  var p := NewObj;
  p.pos := pos.Copy(0, pos.Length);
  p.vel := vel.Copy(0, vel.Length);
  p.age := 0;
  p.life := o.life;
  p.s0 := o.s0;
  p.s1 := o.s1;
  p.kind := o.kind;
  p.drag := Coalesce(o.drag, 0.5);
  p.buoy := Coalesce(o.buoy, 0);
  p.alpha := Coalesce(o.alpha, 1);
  if IsNullish(o.col) then p.col := Arr([0.1, 0.1, 0.1]) else p.col := o.col;
  p.heat := Coalesce(o.heat, 1);
  if IsNullish(o.seed) then p.seed := Rand else p.seed := o.seed;
  list.push(p);
end;

procedure TParticles.update(dt: Float);
begin
  update(dt, [0.0, 0.0, 0.0]);
end;

procedure TParticles.update(dt: Float; const wind: TVec);
begin
  var L := list;
  var n := 0;
  for var pi_ := 0 to ArrLen(L) - 1 do
  begin
    var p := L[pi_];
    p.age := JNum(p.age) + dt;
    if JNum(p.age) >= JNum(p.life) then continue;
    var pos := TVec(p.pos); var vel := TVec(p.vel);
    var r := Hypot3(pos[0], pos[1], pos[2]);
    var up: TVec := [pos[0] / r, pos[1] / r, pos[2] / r];
    // gravity for what is heavy (sparks, grit, water), buoyancy for hot gas
    var kind := Round(JNum(p.kind));
    var g: Float := 0;
    if (kind = K_SPARK) or (kind = K_MIST) then g := -9.81;
    var buoy := JNum(p.buoy);
    var k := Exp(-JNum(p.drag) * dt);
    for var i := 0 to 2 do
    begin
      vel[i] := vel[i] + (up[i] * (g + buoy)) * dt;
      // dragged toward the wind's speed
      vel[i] := wind[i] + (vel[i] - wind[i]) * k;
      pos[i] := pos[i] + vel[i] * dt;
    end;
    L[n] := p;
    n := n + 1;
  end;
  L.length := n;
end;

end.
