unit sw.wake;

// 1:1 port of NativeJS/src/wake.js
// Wake turbulence (port of src/wake.rs): the pair of counter-rotating
// vortices a lifting wing leaves behind it, which sink, drift with the wind,
// spread apart near the ground and decay. Flying into one rolls an aircraft
// hard (the vortex's upwash under one wing, its downwash under the other),
// and that roll comes out of the aircraft's own geometry: the vortices'
// velocity is added to the air wherever the airframe samples it (plane.js
// _turbulence, at the gust probes).
//
// Model, for an aircraft of mass m, speed V and span b in air of density rho:
//  - spacing b0 = pi/4 b (elliptic loading), circulation G0 = m g / (rho V b0);
//  - each vortex's swirl is the Burnham-Hallock profile v = G/2pi * r/(r² + rc²),
//    core radius rc about 5% of b0, growing as it ages;
//  - the pair sinks at G/(2pi b0) until near the ground, where it stops and
//    the two spread apart instead;
//  - G holds for a while, then decays on the time scale T0 = 2pi b0² / G0,
//    sooner in turbulent air (Holzäpfel, J. Aircraft 40(2), 2003, simplified).
//
// The sources are whatever other aircraft the game has (airport traffic,
// live traffic), as {id, pos, vel, span, mass}.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo;

type
  // the steady wind at p, agl metres up
  TWakeWind = function(const p: TVec; agl: Float): TVec;
  // the ground's height under p (m) or null
  TWakeGround = function(const p: TVec): Variant;

  TWakeNode = class
  public
    mid, right: TVec;
    sep, b0, gamma0, born, ground, t0, pend: Float;
  end;

  TWakeTrail = class
  public
    id: Variant;
    nodes: array of TWakeNode;  // oldest first
    last: Float;
  end;

  // A stretch of wake (plain JS object): {a, b, ra, rb, sepA, sepB, gamma, core}.
  TWakeSeg = class(JObject)
    a, b, ra, rb: TVec;
    sepA, sepB, gamma, core: Float;
  end;
  TWakeSegs = array of TWakeSeg;

  TWakes = class
  public
    trails: array of TWakeTrail;
    // the air's turbulence (m/s), set by the caller
    sigma: Float;
    constructor Create;
    // Lay, move and age the wakes. sources: JS array of {id, pos, vel, span, mass}.
    procedure step(dt, t: Float; sources: Variant; wind: TWakeWind; ground: TWakeGround; fallback: Float; const player: TVec);
    // The stretches of wake within reach metres of pos at time t.
    function near(const pos: TVec; reach, t: Float): TWakeSegs;
  end;

// the traffic types' masses (kg), by airfield/models.js TYPES index (airmodels.rs)
function TYPE_MASS: TVec;
// The air's velocity (planet frame, m/s) the wake stretches segs induce at p.
function induced(const segs: TWakeSegs; const p: TVec): TVec;

implementation

const
  // a trail's nodes are laid this often (s)
  EVERY = 0.5;
  // longest a wake lasts (s), and how far from the player it is kept (m)
  LIFE = 240;
  KEEP = 25000;
  // nodes further than NEAR from the player are moved only every COARSE s (nothing samples them)
  NEAR_M = 3000;
  COARSE = 0.25;

function TYPE_MASS: TVec;
begin
  result := [1000.0, 15000.0, 33000.0, 62000.0, 230000.0];
end;

function smooth(a, b, x: Float): Float;
begin
  var t := Min(Max((x - a) / (b - a), 0), 1);
  result := t * t * (3 - 2 * t);
end;

function sqJS(x: Float): Float;
begin
  asm @result = (@x) ** 2; end;
end;

function vlen(const v: TVec): Float;
begin
  result := Hypot3(v[0], v[1], v[2]);
end;

function dist2(const a, b: TVec): Float;
begin
  result := sqJS(a[0] - b[0]) + sqJS(a[1] - b[1]) + sqJS(a[2] - b[2]);
end;

function newNode(const mid, right: TVec; b0, gamma0, born, ground: Float): TWakeNode;
begin
  result := TWakeNode.Create;
  result.mid := mid;
  result.right := right;
  result.sep := b0;
  result.b0 := b0;
  result.gamma0 := gamma0;
  result.born := born;
  result.ground := ground;
  result.t0 := (2 * PI * b0 * b0) / Max(gamma0, 1e-3);
  result.pend := 0;
end;

// circulation at t, with the air's turbulence sigma (m/s) hastening the decay
function gammaAt(n: TWakeNode; t, sigma: Float): Float;
begin
  var hold := (n.t0 * 4) / (1 + 1.5 * sigma);
  result := n.gamma0 * Exp(-Max(t - n.born - hold, 0) / n.t0);
end;

constructor TWakes.Create;
begin
  trails := [];
  sigma := 0;
end;

procedure TWakes.step(dt, t: Float; sources: Variant; wind: TWakeWind; ground: TWakeGround; fallback: Float; const player: TVec);
begin
  for var si := 0 to ArrLen(sources) - 1 do
  begin
    var s := sources[si];
    var svel := TVec(s.vel);
    var spos := TVec(s.pos);
    var v := vlen(svel);
    if (v < 20) or not (Float(s.span) > 0) or not (Float(s.mass) > 0) then continue;
    var tr: TWakeTrail := nil;
    for var x in trails do
      if SameValue(x.id, s.id) then
      begin
        tr := x;
        break;
      end;
    if tr = nil then
    begin
      tr := TWakeTrail.Create;
      tr.id := s.id;
      tr.nodes := [];
      tr.last := -Inf;
      trails.Add(tr);
    end;
    if (t - tr.last < EVERY) and (t >= tr.last) then continue;
    tr.last := t;
    var rr := vlen(spos);
    var up: TVec := [spos[0] / rr, spos[1] / rr, spos[2] / rr];
    var f: TVec := [svel[0] / v, svel[1] / v, svel[2] / v];
    var right: TVec := [f[1] * up[2] - f[2] * up[1], f[2] * up[0] - f[0] * up[2], f[0] * up[1] - f[1] * up[0]];
    var rl := vlen(right);
    if rl > 1e-9 then right := [right[0] / rl, right[1] / rl, right[2] / rl] else right := [0.0, 0.0, 0.0];
    var alt := rr - R;
    var rho := 1.225 * Exp(-Max(alt, 0) / 8500);
    var b0 := (PI / 4) * Float(s.span);
    var g0 := (Float(s.mass) * 9.81) / (rho * v * b0);
    var gh := ground(spos);
    var gnd: Float := fallback;
    if IsFiniteJS(gh) then gnd := gh;
    tr.nodes.Add(newNode([spos[0], spos[1], spos[2]], right, b0, g0, t, gnd));
  end;
  var sg := sigma;
  for var tr in trails do
  begin
    var kept: array of TWakeNode := [];
    for var n in tr.nodes do
    begin
      n.pend := n.pend + dt;
      // far from the player and moved not long ago: it waits
      if (n.pend < COARSE) and (dist2(n.mid, player) >= NEAR_M * NEAR_M) then
      begin
        kept.Add(n);
        continue;
      end;
      var ddt := n.pend;
      n.pend := 0;
      var g := gammaAt(n, t, sg);
      var rr := vlen(n.mid);
      var up: TVec := [n.mid[0] / rr, n.mid[1] / rr, n.mid[2] / rr];
      var h := rr - R - n.ground;
      var w := g / (2 * PI * n.sep);
      // near the ground the pair stops sinking and spreads apart
      var gn := 1 - smooth(0.5 * n.b0, 1.5 * n.b0, h);
      var wv := wind(n.mid, Max(h, 2));
      for var kk := 0 to 2 do n.mid[kk] := n.mid[kk] + (wv[kk] - up[kk] * w * (1 - gn)) * ddt;
      n.sep := n.sep + w * gn * 2 * ddt;
      if (t - n.born < LIFE) and (g > 0.05 * n.gamma0) and (dist2(n.mid, player) < KEEP * KEEP) then kept.Add(n);
    end;
    tr.nodes := kept;
  end;
  var keptT: array of TWakeTrail := [];
  for var tr in trails do
    if (tr.nodes.Length > 0) or (t - tr.last < 5) then keptT.Add(tr);
  trails := keptT;
end;

function TWakes.near(const pos: TVec; reach, t: Float): TWakeSegs;
begin
  var outp: TWakeSegs := [];
  var far := sqJS(reach + 401);
  for var tr in trails do
  begin
    var ns := tr.nodes;
    for var i := 0 to ns.Length - 2 do
    begin
      var a := ns[i];
      var b := ns[i + 1];
      var da := dist2(a.mid, pos);
      var db := dist2(b.mid, pos);
      if Min(da, db) > far then continue;
      var span := Sqrt(dist2(a.mid, b.mid));
      if span > 400 then continue;
      if Sqrt(Min(da, db)) > reach + span then continue;
      var g := 0.5 * (gammaAt(a, t, sigma) + gammaAt(b, t, sigma));
      var age := t - 0.5 * (a.born + b.born);
      var core := Max(0.05 * a.b0, 0.4) * (1 + (0.3 * age) / a.t0);
      var sg := new TWakeSeg;
      sg.a := a.mid;
      sg.b := b.mid;
      sg.ra := a.right;
      sg.rb := b.right;
      sg.sepA := a.sep;
      sg.sepB := b.sep;
      sg.gamma := g;
      sg.core := core;
      outp.Add(sg);
    end;
  end;
  result := outp;
end;

function induced(const segs: TWakeSegs; const p: TVec): TVec;
begin
  var v: TVec := [0.0, 0.0, 0.0];
  var sides: TVec := [1.0, -1.0];
  for var s in segs do
  begin
    // the right vortex points aft (newer node to older), the left forward: downwash between them, upwash outside
    for var side in sides do
    begin
      var la: TVec := [];
      var lb: TVec := [];
      for var kk := 0 to 2 do
      begin
        la.Add(s.a[kk] + s.ra[kk] * side * 0.5 * s.sepA);
        lb.Add(s.b[kk] + s.rb[kk] * side * 0.5 * s.sepB);
      end;
      var ax: TVec := [lb[0] - la[0], lb[1] - la[1], lb[2] - la[2]];
      var l2 := ax[0] * ax[0] + ax[1] * ax[1] + ax[2] * ax[2];
      if l2 < 1e-6 then continue;
      var u := ((p[0] - la[0]) * ax[0] + (p[1] - la[1]) * ax[1] + (p[2] - la[2]) * ax[2]) / l2;
      // each point belongs to one stretch (the next takes over at its end)
      if not ((u >= 0) and (u < 1)) then continue;
      var l := Sqrt(l2);
      var d: TVec := [(-ax[0] / l) * side, (-ax[1] / l) * side, (-ax[2] / l) * side];
      var rv: TVec := [p[0] - RT(la[0] + ax[0] * u), p[1] - RT(la[1] + ax[1] * u), p[2] - RT(la[2] + ax[2] * u)];
      var r2 := rv[0] * rv[0] + rv[1] * rv[1] + rv[2] * rv[2];
      if r2 > 250000 then continue;
      var k := s.gamma / (2 * PI) / (r2 + s.core * s.core);
      v[0] := v[0] + (d[1] * rv[2] - d[2] * rv[1]) * k;
      v[1] := v[1] + (d[2] * rv[0] - d[0] * rv[2]) * k;
      v[2] := v[2] + (d[0] * rv[1] - d[1] * rv[0]) * k;
    end;
  end;
  result := v;
end;

end.
