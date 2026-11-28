unit sw.crash;

// 1:1 port of NativeJS/src/crash.js
// Crashes (port of the core of src/crash.rs): the airframe breaks into
// tumbling parts; ruptured fuel may go up in a fireball and burn on in the
// wreck, while a crash without fire leaves a cold wreck, and into the water
// there is no fire: a splash, and the pieces sink.
//
// The parts are sw.damage TSheds items (the same pieces of the model, cut
// along their breaks, flown as rigid bodies). Fire and smoke are particles.
// omitted: see the JS header.
//
// The pending blasts, the fires and the wreck items stay JS objects.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.airframe, sw.aircraft.spec, sw.damage, sw.particles, sw.plane;

type
  TCrashRng = class
  public
    s: Integer;
    constructor Create(seed: Integer);
    function f: Float;
    function range(a, b: Float): Float;
    function dir: TVec;
  end;

  TCrashSite = class
  public
    rng: TCrashRng;
    parts: TParticles;
    wind: TVec;
    size: Float;
    heavy: Boolean;
    up: TVec;
    site: TVec;
    power: Float;
    water: Boolean;
    ignited: Boolean;
    items: Variant;
    t: Float;
    fires: Variant;
    pending: Variant;
    // plane: the aircraft as it hit; imp: its crash result {cause, pos, vel, water};
    // groundH: the ground's height there; pieces, poses: the model's pieces and
    // their poses now; sheds and parts to fill; windW: the wind (planet frame).
    constructor Create(plane: TPlane; imp: Variant; groundH: Float; const pieces: TPieceArray; poses: Variant;
      sheds: TSheds; aparts: TParticles; seed: Integer; const windW: TVec);
    // A burst of burning fuel: a fireball rolling up into black smoke, sparks and dust.
    procedure explode(const at: TVec; apower: Float);
    // Earth and dust thrown up where it hit.
    procedure dust(const at: TVec; apower: Float);
    // Into the water: a great splash, spray falling back.
    procedure splash(const at: TVec; apower: Float);
    // Move the fire on by dt.
    procedure update(dt: Float);
    // Flames over a burning spot (strength k, spread r m) and the smoke rising from them.
    procedure flames(const at: TVec; k, r, dt: Float; acc: Variant);
    // How strongly it is burning (for the sound): 0..1
    function fire: Float;
  end;

// The chance the fuel catches (crash.rs crash_ignition_chance).
function ignitionChance(fuel, energyPerKg, steep: Float; tankHit: Boolean): Float;
// The wind as a planet-frame velocity: from (deg), speed (m/s), where.
function windVector(const pos: TVec; fromDeg, speed: Float): TVec;

implementation

constructor TCrashRng.Create(seed: Integer);
begin
  s := ToU32(seed);
  if s = 0 then s := 1;
end;

function TCrashRng.f: Float;
begin
  var x := s;
  x := x xor (x shl 13);
  x := ToU32(x);
  x := x xor Shr32(x, 17);
  x := x xor (x shl 5);
  s := ToU32(x);
  result := Shr32(s, 8) / 16777216;
end;

function TCrashRng.range(a, b: Float): Float;
begin
  result := a + (b - a) * f;
end;

function TCrashRng.dir: TVec;
begin
  while true do
  begin
    var a := range(-1, 1); var b := range(-1, 1); var c := range(-1, 1);
    var v: TVec := [a, b, c];
    var l := v[0] * v[0] + v[1] * v[1] + v[2] * v[2];
    if (l > 0.01) and (l <= 1) then exit(scale(v, 1 / Sqrt(l)));
  end;
end;

function ignitionChance(fuel, energyPerKg, steep: Float; tankHit: Boolean): Float;
begin
  fuel := Min(Max(fuel, 0), 1);
  if fuel <= 0.02 then exit(0);
  if tankHit then exit(0.95 * fuel);
  var x := Min(Max((energyPerKg - 250) / 1750, 0), 1);
  result := x * x * (3 - 2 * x) * fuel * (0.45 + 0.55 * Min(Max(steep, 0), 1));
end;

function opts(kind: Integer; life, s0, s1, drag, buoy, heat, alpha: Float; col: Variant; seed: Float): Variant;
begin
  result := NewObj;
  result.kind := kind; result.life := life; result.s0 := s0; result.s1 := s1; result.drag := drag;
  result.buoy := buoy; result.heat := heat; result.alpha := alpha; result.seed := seed;
  if not IsUndef(col) then result.col := col;
end;

function selAll(g: Integer): Variant; begin result := NewObj; result.groupAll := g; end;
function selG(g: Integer): Variant; begin result := NewObj; result.group := g; end;

constructor TCrashSite.Create(plane: TPlane; imp: Variant; groundH: Float; const pieces: TPieceArray; poses: Variant;
  sheds: TSheds; aparts: TParticles; seed: Integer; const windW: TVec);
begin
  rng := TCrashRng.Create(ToI32(seed) or 1);
  var rg := rng;
  var spec := plane.spec;
  parts := aparts;
  wind := windW;
  size := Max(JNum(spec.span) / 5.5, 1);
  heavy := size > 2;
  up := normalize(TVec(imp.pos));
  site := scale(up, R + groundH);
  var ivel := TVec(imp.vel);
  var speed := vlength(ivel);
  power := Min(Max(speed / 65, 0.7), 2.2);
  water := Truthy(imp.water);
  var vn := dot(ivel, up);
  var slide := sw.math.sub(ivel, scale(up, vn));
  var fuel: Float := 0;
  if JNum(spec.fuelKg) > 0 then fuel := Min(Max(plane.fuel / JNum(spec.fuelKg), 0), 1);
  var steep := Min(Max(-vn / Max(speed, 1), 0), 1);
  var tankHit := JStr(imp.cause) = 'wing';
  ignited := (not water) and (fuel > 0.02) and (rg.f < ignitionChance(fuel, 0.5 * speed * speed, steep, tankHit));
  var firePower := power * (0.35 + 0.65 * fuel);
  // velocity after the hit: most of the downward part is lost, the rest carries on
  var carry: TVec;
  if water then carry := add(scale(slide, 0.7), scale(up, Abs(vn) * 0.04 + 1))
  else if not heavy then carry := add(scale(slide, 0.55), scale(up, Abs(vn) * 0.25 + 4))
  else carry := scale(ivel, 0.95);
  var dmg := plane.dmg;
  var k := JNum(spec.span) / 5.5;

  // ---- the parts: each group as it was, but the wings go to pieces too
  var reqs := NewArr;
  var cr := NewObj;
  cr.site := site; cr.carry := carry; cr.power := power; cr.speed := speed; cr.heavy := heavy;
  cr.omega := qRotate(plane.rot, plane.omega); cr.water := water; cr.burn := ignited;
  var mkExtra := function (tear2: TTear; own2: Boolean): Variant
    begin
      result := NewObj;
      result.rigid := true;
      result.crash := cr;
      if tear2 <> nil then
      begin
        result.tear2 := tear2;
        result.own2 := own2;
      end;
    end;
  var whole := procedure (sel: Variant)
    begin
      reqs.push(shedReq(sel, NONE, [0.0, 0.0, 0.0], 0, mkExtra(nil, false)));
    end;
  for var s := 0 to 1 do
  begin
    var gi := G_RWING;
    if s = 0 then gi := G_LWING;
    var en := dmg.wing[s];
    // (into the water a wing more often stays whole)
    var cuts: Integer;
    var pk: Float;
    if water then pk := 0.6 - 0.2 * (power - 0.7) else pk := 0.2;
    if (en < 2.2 * k) or (rg.f < pk) then cuts := 0
    else if (not water) and (en > 3.6 * k) and (rg.f < 0.25 + 0.3 * (power - 0.7)) then cuts := 2
    else cuts := 1;
    if cuts = 0 then
    begin
      whole(selAll(gi));
      continue;
    end;
    // from the outer end inward, each break inside the one beyond it
    var st := en; var prev := dmg.stump(s);
    var breaks: TTearArray := [];
    for var c := 0 to cuts - 1 do
    begin
      var n := cuts - 1 - c;
      var room := st - (0.9 + 0.8 * n) * k;
      if room < 0.8 * k then break;
      st := rg.range((0.8 + 0.8 * n) * k, room);
      var tz := rg.range(-0.7, 0.7) * k;
      var ty := rg.range(-0.25, 0.25);
      var jg := rg.range(0.06, 0.32) * Sqrt(k);
      var t := wingBreak(spec, s, st, tz, ty, jg, prev);
      breaks.Add(t);
      prev := t;
    end;
    var outer := dmg.stump(s);
    for var t in breaks do
    begin
      reqs.push(shedReq(selAll(gi), t.flip, [0.0, 0.0, 0.0], 0, mkExtra(outer, true)));
      outer := t;
    end;
    reqs.push(shedReq(selAll(gi), outer, [0.0, 0.0, 0.0], 0, mkExtra(NONE, true)));
  end;
  // an airliner's fuselage breaks into sections: behind the wing, and on a hard hit ahead of it too
  var fuseDone := false;
  if heavy and not dmg.tail.some then
  begin
    var lo := Inf; var hi := -Inf;
    for var p in pieces do
      if p.group = G_FUSE then
      begin
        var i := 2;
        while i < p.mesh.pos.Length do
        begin
          lo := Min(lo, p.mesh.pos[i]);
          hi := Max(hi, p.mesh.pos[i]);
          i := i + 3;
        end;
      end;
    if hi > lo then
    begin
      var len := hi - lo;
      var zs: TFloatArray := [lo + len * rg.range(0.56, 0.7)];
      if rg.f < 0.3 + 0.35 * (power - 0.7) then zs.Insert(0, lo + len * rg.range(0.22, 0.34));
      var cutsT: TTearArray := [];
      for var z in zs do
      begin
        var tx := rg.range(-0.3, 0.3);
        var ty := rg.range(-0.35, 0.35);
        var jg := rg.range(0.1, 0.35) * Sqrt(size);
        cutsT.Add(tailBreak(spec, z, tx, ty, jg));
      end;
      reqs.push(shedReq(selG(G_FUSE), cutsT[0], [0.0, 0.0, 0.0], 0, mkExtra(NONE, true)));
      for var i := 0 to cutsT.Length - 1 do
      begin
        var nx := NONE;
        if i + 1 < cutsT.Length then nx := cutsT[i + 1];
        reqs.push(shedReq(selG(G_FUSE), cutsT[i].flip, [0.0, 0.0, 0.0], 0, mkExtra(nx, true)));
      end;
      fuseDone := true;
    end;
  end;
  if not fuseDone then whole(selG(G_FUSE));
  whole(selG(G_TAIL));
  whole(selG(G_ENGINE));
  whole(selG(G_PROP));
  // (the gear of a heavy one is torn off and buried in the rest)
  if not heavy then whole(selG(G_GEAR));
  for var ri := 0 to ArrLen(reqs) - 1 do
  begin
    var before := ArrLen(sheds.items);
    sheds.spawn(reqs[ri], dmg, pieces, poses, plane.pos, plane.rot, plane.vel);
    for var i := before to ArrLen(sheds.items) - 1 do sheds.items[i].wreck := true;
  end;
  items := sheds.items.filter(lambda (it: Variant): Boolean => Truthy(it.wreck) and (JNum(it.age) = 0));

  // ---- what goes up
  t := 0;
  fires := NewArr;
  pending := NewArr;
  if ignited then
  begin
    var b0 := NewObj; b0.at := 0; b0.pos := add(site, scale(up, 2.5)); b0.power := firePower;
    pending.push(b0);
    if heavy then
    begin
      // an airliner's tanks do not all go at once
      var b1 := NewObj; b1.at := rg.range(0.35, 0.9); b1.pos := JNull; b1.power := firePower * 0.55;
      pending.push(b1);
      var b2 := NewObj; b2.at := rg.range(1.3, 2.6); b2.pos := JNull; b2.power := firePower * 0.4;
      pending.push(b2);
    end;
    // what is left in the tanks burns on where it hit (the smoke column)
    var fi := NewObj;
    fi.pos := add(site, scale(up, 0.3));
    if heavy then fi.life := 85 else fi.life := 70;
    var hk: Float := 1;
    if heavy then hk := Pow(size, 0.8);
    fi.size := 1.25 * firePower * hk;
    fi.acc := 0;
    fires.push(fi);
  end;
  if water then splash(add(site, scale(up, 0.5)), power)
  else dust(site, power);
end;

function TCrashSite.fire: Float;
begin
  var fv: Float := 0;
  for var i := 0 to ArrLen(fires) - 1 do fv := Max(fv, Min(JNum(fires[i].life) / 15, 1));
  for var i := 0 to ArrLen(items) - 1 do
  begin
    var s := items[i];
    if JNum(s.burn) > 0 then fv := Max(fv, Min(JNum(s.burn) / 10, 1) * 0.6);
  end;
  result := fv;
end;

function bigOf(c: TCrashSite): Float;
begin
  if c.heavy then result := Pow(c.size, 0.6) else result := 1;
end;

procedure TCrashSite.explode(const at: TVec; apower: Float);
begin
  var rg := rng; var PS := parts; var big := bigOf(Self);
  var nf := Round(MathRound(40 * Min(apower, 1.6) * Min(big, 2.5)));
  for var i := 0 to nf - 1 do
  begin
    var d := add(rg.dir, scale(up, 0.7));
    var dp := rg.dir; var dr := rg.range(0, 2.5) * big;
    var pos := add(at, scale(dp, dr));
    var v1 := rg.range(4, 16) * apower * Sqrt(big);
    var v2 := rg.range(2, 8);
    var vel := add(scale(d, v1), scale(up, v2));
    var life := rg.range(0.8, 2.0); var s0 := rg.range(1.2, 2.5) * big; var s1 := rg.range(3, 6) * apower * big;
    var heat := rg.range(0.85, 1); var seed := rg.f;
    PS.emit(pos, vel, opts(K_FIRE, life, s0, s1, 1.6, 6, heat, 1, Undefined, seed));
  end;
  var i := 0;
  while i < nf * 0.6 do
  begin
    var d := add(rg.dir, scale(up, 1.2));
    var dp := rg.dir; var dr := rg.range(0, 3) * big;
    var pos := add(at, scale(dp, dr));
    var v1 := rg.range(2, 9) * apower;
    var vel := add(scale(d, v1), scale(up, 4));
    var life := rg.range(5, 12); var s0 := rg.range(2, 4) * big; var s1 := rg.range(7, 13) * apower * big;
    var seed := rg.f;
    PS.emit(pos, vel, opts(K_SMOKE, life, s0, s1, 0.6, 2.2, 1, 0.45, Arr([0.05, 0.045, 0.04]), seed));
    i := i + 1;
  end;
  for var q := 0 to 49 do
  begin
    var d := add(rg.dir, scale(up, 0.9));
    var v1 := rg.range(10, 40) * apower;
    var vel := scale(d, v1);
    var life := rg.range(0.6, 2.2);
    var seed := rg.f;
    PS.emit(at, vel, opts(K_SPARK, life, 0.12, 0.05, 0.4, 0, 1, 1, Undefined, seed));
  end;
end;

procedure TCrashSite.dust(const at: TVec; apower: Float);
begin
  var rg := rng; var big := bigOf(Self);
  var i := 0;
  while i < 25 * Min(big, 2.5) do
  begin
    var d := add(rg.dir, scale(up, 1.0));
    var dp := rg.dir; var dr := rg.range(0, 3) * big;
    var pos := add(at, scale(dp, dr));
    var vel := scale(d, rg.range(3, 12) * apower);
    var life := rg.range(3, 8); var s0 := rg.range(1, 2) * big; var s1 := rg.range(4, 9) * big;
    var seed := rg.f;
    var o := opts(K_DUST, life, s0, s1, 1.2, 0.3, 1, 0.35, Arr([0.42, 0.37, 0.3]), seed);
    o.heat := Undefined;
    parts.emit(pos, vel, o);
    i := i + 1;
  end;
end;

procedure TCrashSite.splash(const at: TVec; apower: Float);
begin
  var rg := rng; var big := bigOf(Self);
  var i := 0;
  while i < 120 * Min(big, 2.5) do
  begin
    var d := add(scale(rg.dir, 0.6), scale(up, 1.2));
    var dp := rg.dir; var dr := rg.range(0, 4) * big;
    var pos := add(at, scale(dp, dr));
    var vel := scale(d, rg.range(5, 24) * apower);
    var life := rg.range(1.2, 3.5); var s0 := rg.range(0.8, 2) * big; var s1 := rg.range(3, 8) * big;
    var seed := rg.f;
    var o := opts(K_MIST, life, s0, s1, 0.5, 0, 1, 0.8, Arr([0.85, 0.88, 0.9]), seed);
    o.heat := Undefined;
    o.buoy := Undefined;
    parts.emit(pos, vel, o);
    i := i + 1;
  end;
end;

procedure TCrashSite.update(dt: Float);
begin
  if dt <= 0 then exit;
  t := t + dt;
  var rg := rng; var PS := parts;
  var due := pending.filter(lambda (b: Variant): Boolean => JNum(b.at) <= t);
  pending := pending.filter(lambda (b: Variant): Boolean => JNum(b.at) > t);
  for var bi := 0 to ArrLen(due) - 1 do
  begin
    var b := due[bi];
    // (a later burst goes up where a piece of wing has got to)
    var at: TVec;
    if Truthy(b.pos) then at := TVec(b.pos)
    else
    begin
      var w := items.filter(lambda (s: Variant): Boolean => (JNum(s.group) = G_LWING) or (JNum(s.group) = G_RWING));
      var s: Variant;
      if ArrLen(w) > 0 then s := w[Floor(rg.f * ArrLen(w))] else s := items[0];
      if Truthy(s) then at := TVec(s.pos) else at := site;
    end;
    explode(at, JNum(b.power));
  end;
  // the fire where it hit, dying down at the end
  for var fi := 0 to ArrLen(fires) - 1 do
  begin
    var f := fires[fi];
    if JNum(f.life) <= 0 then continue;
    f.life := JNum(f.life) - dt;
    var k := Min(JNum(f.life) / 15, 1) * JNum(f.size);
    flames(TVec(f.pos), k, 2.5 * JNum(f.size), dt, f);
  end;
  // the pieces: burning on, charring; sparks and dust as they slide
  for var si := 0 to ArrLen(items) - 1 do
  begin
    var s := items[si];
    if JNum(s.burn) > 0 then
    begin
      s.burn := JNum(s.burn) - dt;
      s.char := Min(JNum(OrElse(s.char, 0)) + dt * 0.04, 0.95);
      var rr := Max(JNum(s.span) * 0.25, 0.6);
      flames(TVec(s.pos), Min(JNum(s.burn) / 10, 1) * Min(rr / 1.5, 2.2), rr, dt, s);
    end;
    if (JNum(OrElse(s.slide, 0)) > 3) and not water then
    begin
      s.sparkAcc := JNum(OrElse(s.sparkAcc, 0)) + dt * Min(JNum(s.slide), 40) * 2;
      while JNum(s.sparkAcc) > 1 do
      begin
        s.sparkAcc := JNum(s.sparkAcc) - 1;
        var at := sw.math.sub(TVec(s.pos), scale(up, Max(JNum(s.span) * 0.15, 0.2)));
        var vd := rg.dir;
        var vel := add(scale(TVec(s.vel), 0.6), add(scale(vd, 4), scale(up, 3)));
        var life := rg.range(0.3, 0.9);
        var seed := rg.f;
        PS.emit(at, vel, opts(K_SPARK, life, 0.08, 0.03, 0.6, 0, 1, 0.8, Undefined, seed));
        if rg.f < 0.4 then
        begin
          var vel2 := add(scale(TVec(s.vel), 0.3), scale(up, 1));
          var life2 := rg.range(2, 5);
          var seed2 := rg.f;
          var o := opts(K_DUST, life2, 0.8, 4, 1.5, 0.2, 1, 0.45, Arr([0.4, 0.36, 0.3]), seed2);
          o.heat := Undefined;
          PS.emit(at, vel2, o);
        end;
      end;
    end;
  end;
end;

procedure TCrashSite.flames(const at: TVec; k, r, dt: Float; acc: Variant);
begin
  if k <= 0.02 then exit;
  var rn := rng; var PS := parts;
  acc.fAcc := JNum(OrElse(acc.fAcc, 0)) + dt * 12 * k;
  acc.sAcc := JNum(OrElse(acc.sAcc, 0)) + dt * 2.5 * k;
  while JNum(acc.fAcc) > 1 do
  begin
    acc.fAcc := JNum(acc.fAcc) - 1;
    var od := rn.dir; var orr := rn.range(0, r);
    var o := scale(od, orr);
    var p := add(at, sw.math.sub(o, scale(up, dot(o, up) * 0.8)));
    var v1 := rn.range(1.5, 4) * Sqrt(k + 0.2);
    var vd := rn.dir;
    var vel := add(scale(up, v1), scale(vd, 0.6));
    var life := rn.range(0.5, 1.1);
    var s0 := rn.range(0.4, 1.0) * Sqrt(k + 0.3);
    var s1 := rn.range(1.0, 2.2) * Sqrt(k + 0.3);
    var heat := rn.range(0.6, 0.95);
    var seed := rn.f;
    PS.emit(p, vel, opts(K_FIRE, life, s0, s1, 0.8, 3, heat, 1, Undefined, seed));
  end;
  while JNum(acc.sAcc) > 1 do
  begin
    acc.sAcc := JNum(acc.sAcc) - 1;
    var pd := rn.dir;
    var pos := add(at, add(scale(up, 1.5 * Sqrt(k + 0.3)), scale(pd, r * 0.5)));
    var v1 := rn.range(2, 4);
    var vd := rn.dir;
    var vel := add(scale(up, v1), scale(vd, 0.5));
    var life := rn.range(10, 20);
    var s0 := rn.range(1, 2) * Sqrt(k + 0.3);
    var s1 := rn.range(6, 12) * Sqrt(k + 0.3);
    var seed := rn.f;
    PS.emit(pos, vel, opts(K_SMOKE, life, s0, s1, 0.35, 0.9, 0.5, 0.4, Arr([0.06, 0.055, 0.05]), seed));
  end;
end;

function windVector(const pos: TVec; fromDeg, speed: Float): TVec;
begin
  var en := enu(pos);
  var e := en[0]; var n := en[1];
  var &to := ((fromDeg + 180) * PI) / 180;
  result := add(scale(e, Sin(&to) * speed), scale(n, Cos(&to) * speed));
end;

end.
