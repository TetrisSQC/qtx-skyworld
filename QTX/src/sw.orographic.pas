unit sw.orographic;

// 1:1 port of NativeJS/src/orographic.js
// What the ground's shape does to the wind (port of src/orographic.rs): ridge
// lift where the wind blows up a slope and sink where it pours down the far
// side, lee waves standing downwind of mountains in stable air, and the rotor
// turbulence under them.
//
// The terrain is read along the wind's line through the aircraft (from
// UPWIND upwind to DOWNWIND past it), every second or so. Then:
//  - slope flow: the wind follows the ground, w = U dh/ds at the surface,
//    fading with height above it over a scale set by the size of the slope;
//  - lee waves (linear theory, trapped waves): every bit of upwind slope
//    forces the air, and in stable air the response downwind is a train of
//    waves of length lambda = 2 pi U / N, decaying slowly downstream. A ridge about
//    a quarter wavelength wide excites them best. They need wind across the
//    ridge (from about 7 m/s), stable air, and fade out above the tropopause;
//  - rotor: under strong waves, below the ridge tops downwind of them,
//    violent turbulence.
//
// References: Durran, "Mountain waves and downslope winds" (AMS Meteor.
// Monogr. 23, 1990); Scorer, QJRMS 75 (1949); FAA AC 00-6B ch. 16.
//
// The weather it reads: steady(pos, agl) (the wind vector), windSpeed and
// stability() (0 convective .. 1 stable). Web2 has no wind profile aloft of
// Rust's kind, so the wind at a height is the steady wind's power law.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.storm, sw.plane;

type
  // The ground's height (m) under lat, lon (radians), or null where the world has none yet.
  TOroGround = function(lat, lon: Float): Variant;

  // {w, slope, wave, rotor} (plain JS object).
  TOro = class(JObject)
    w: Float;
    slope: Float;
    wave: Float;
    rotor: Float;
  end;

  TOrography = class
  public
    // heights (m) at s = -UPWIND .. DOWNWIND along the wind (0 at the aircraft); null where the world has no ground yet
    heights: Variant;
    at0: TVec;
    // where the wind blows to along the line (unit, planet frame)
    toDir: TVec;  // JS `to` (reserved)
    read: Variant; // null or the time read
    constructor Create;
    // Read the ground along the wind line through pos if it is time to.
    procedure update(wx: TStormWx; const pos: TVec; t: Float; ground: TOroGround);
    // The ground's effect at pos (near where it was read), agl metres above the ground.
    function at(wx: TStormWx; const pos: TVec; agl: Float): TOro;
  end;

// Fold the ground's effect into the air (frame.rs): the rotor's eddies into the turbulence, the vertical motion into the draft.
function applyOro(air: TAir; oro: TOro): TAir;

implementation

const
  UPWIND = 50000;
  DOWNWIND = 1000;
  STEP = 200;
  // re-read the ground after this long (s) or this far (m)
  EVERY = 1;
  MOVED = 250;

function smooth(a, b, x: Float): Float;
begin
  var t := Min(Max((x - a) / (b - a), 0), 1);
  result := t * t * (3 - 2 * t);
end;

function oro4(w, slope, wave, rotor: Float): TOro;
begin
  result := new TOro;
  result.w := w;
  result.slope := slope;
  result.wave := wave;
  result.rotor := rotor;
end;

// the wind's speed (m/s) agl metres above the ground (weather.js steady's profile)
function windAt(wx: TStormWx; agl: Float): Float;
begin
  result := wx.windSpeedNow * Min(Pow(Max(agl, 2) / 10, RT(1) / 7), 2);
end;

constructor TOrography.Create;
begin
  heights := NewArr;
  at0 := [0.0, 0.0, 0.0];
  toDir := [0.0, 0.0, 0.0];
  read := JNull;
end;

procedure TOrography.update(wx: TStormWx; const pos: TVec; t: Float; ground: TOroGround);
begin
  var d := Hypot3(pos[0] - at0[0], pos[1] - at0[1], pos[2] - at0[2]);
  if not IsNullish(read) then
  begin
    var rd: Float := read;
    if (t - rd < EVERY) and (t >= rd) and (d < MOVED) then exit;
  end;
  read := t;
  at0 := [pos[0], pos[1], pos[2]];
  // along the wind a kilometre or so above the ground (what crosses the ridges)
  var r := Hypot3(pos[0], pos[1], pos[2]);
  var up: TVec := [pos[0] / r, pos[1] / r, pos[2] / r];
  var w := wx.steady(pos, 1000);
  var wu := w[0] * up[0] + w[1] * up[1] + w[2] * up[2];
  w := [w[0] - up[0] * wu, w[1] - up[1] * wu, w[2] - up[2] * wu];
  var wl := Hypot3(w[0], w[1], w[2]);
  heights := NewArr;
  if wl < 0.5 then exit;
  toDir := [w[0] / wl, w[1] / wl, w[2] / wl];
  var n := Floor((UPWIND + DOWNWIND) / STEP) + 1;
  for var i := 0 to n - 1 do
  begin
    var s: Float := -UPWIND + i * STEP;
    // along the great circle through the aircraft in the wind's direction
    var a := s / r;
    var c := Cos(a);
    var sn := Sin(a);
    var p: TVec := [];
    for var kk := 0 to 2 do p.Add((up[kk] * c + toDir[kk] * sn) * r);
    var lla := posToLla(p);
    var h := ground(lla[0], lla[1]);
    if IsFiniteJS(h) then heights.push(h) else heights.push(JNull);
  end;
end;

function TOrography.at(wx: TStormWx; const pos: TVec; agl: Float): TOro;
var
  hs: Variant;
  n: Integer;

  function h(i: Integer): Variant;
  begin
    if (i < 0) or (i >= n) then result := JNull else result := hs[i];
  end;

begin
  hs := heights;
  n := ArrLen(hs);
  if n < 8 then
  begin
    result := oro4(0, 0, 0, 0);
    exit;
  end;
  var alt := posToLla(pos)[2];
  // where the aircraft is along the line now (it moves between reads)
  var s0 := (pos[0] - at0[0]) * toDir[0] + (pos[1] - at0[1]) * toDir[1] + (pos[2] - at0[2]) * toDir[2];
  var i0 := (UPWIND + s0) / STEP;
  var here := Integer(Min(Max(MathRound(i0), 0), n - 1));
  // the slope under the aircraft, over ±2 steps, and the size of the hill (the relief within ±1.5 km)
  var a2 := h(here - 2);
  var b2 := h(here + 2);
  var slope: Float := 0;
  if (not IsNullish(a2)) and (not IsNullish(b2)) then slope := (Float(b2) - Float(a2)) / (4 * STEP);
  var span := Floor(1500 / STEP);
  var lo := Inf;
  var hi := -Inf;
  for var i := here - span to here + span do
  begin
    var v := h(i);
    if not IsNullish(v) then
    begin
      lo := Min(lo, Float(v));
      hi := Max(hi, Float(v));
    end;
  end;
  var relief: Float := 0;
  if hi >= lo then relief := hi - lo;
  var gHere: Float := Coalesce(h(here), alt - agl);
  var uLow := windAt(wx, 150);
  var depth := Max(0.6 * relief, 80);
  var wSlope := uLow * Min(Max(slope, -0.6), 0.6) * Exp(-Max(agl, 0) / depth);

  // lee waves: the ridge tops upwind, the wind across them and the air's stability
  var known := 0;
  var top := -Inf;
  for var i := 0 to here do
  begin
    var v := h(i);
    if not IsNullish(v) then
    begin
      known := known + 1;
      top := Max(top, Float(v));
    end;
  end;
  if known < 4 then
  begin
    result := oro4(wSlope, wSlope, 0, 0);
    exit;
  end;
  var uC := windAt(wx, Max(top + 1000 - gHere, 10));
  var stab := wx.stability;
  // Brunt-Väisälä frequency: ~0.01/s in a standard atmosphere, more in a stable one
  var nbv := 0.007 + 0.009 * stab;
  var lam := Min(Max((TAU * uC) / nbv, 3000), 25000);
  var k := TAU / lam;
  var drive := smooth(6, 12, uC) * (0.35 + 0.65 * stab);
  var ws: Float := 0;
  var wc: Float := 0;
  if drive > 0 then
  begin
    for var i := 1 to here do
    begin
      var av := h(i - 1);
      var bv := h(i);
      if IsNullish(av) or IsNullish(bv) then continue;
      var xi := (i0 - (i - 0.5)) * STEP;
      if xi <= 0 then continue;
      var decay := Exp(-xi / (5 * lam)) * (1 - smooth(0.7 * UPWIND, UPWIND, xi));
      var f := (Float(bv) - Float(av)) * decay;
      ws := ws + f * Sin(k * xi);
      wc := wc + f * Cos(k * xi);
    end;
  end;
  var ampScale := uC * 0.4 * k * drive;
  var wWave := ws * ampScale;
  var amp := Hypot2(ws, wc) * ampScale;
  // (the linear response saturates: waves stronger than this break)
  var cap := Min(0.6 * uC, 12);
  if amp > cap then
  begin
    wWave := wWave * RT(cap / amp);
    amp := cap;
  end;
  // strongest from the ridge tops up through the middle troposphere, weak in the valleys, gone above the tropopause
  var above := alt - top;
  var env := smooth(-0.6 * Max(relief, 300), 600, above) * (1 - smooth(10000, 15000, alt));
  wWave := wWave * (0.3 + 0.7 * env);
  // rotor: under strong waves, below about the ridge tops
  var lowK := 1 - smooth(-200, 400, above);
  var rotor := 0.35 * smooth(1.5, 5, amp) * amp * lowK;
  result := oro4(wSlope + wWave, wSlope, wWave, rotor);
end;

function applyOro(air: TAir; oro: TOro): TAir;
begin
  if oro.rotor > 0 then
  begin
    air.sigmaW := Hypot2(air.sigmaW, oro.rotor);
    air.sigmaH := Hypot2(air.sigmaH, oro.rotor);
    // (a rotor's eddies are a few hundred metres across)
    var k := Min(oro.rotor / 2, 1);
    air.lenW := air.lenW + (Min(air.lenW, 250) - air.lenW) * k;
    air.lenH := air.lenH + (Min(air.lenH, 250) - air.lenH) * k;
  end;
  air.draft := air.draft + oro.w;
  result := air;
end;

end.
