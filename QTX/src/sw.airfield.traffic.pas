unit sw.airfield.traffic;

// 1:1 port of NativeJS/src/airfield/traffic.js
// Life at an airport (port of src/traffic.rs): aircraft at the stands with
// their ground equipment, and others pushing back, taxiing out along the real
// taxiways, holding short, taking off, and arriving down the approach to
// land, roll out, turn off and taxi in to a free stand. The runway in use
// follows the wind. Movement is scripted along the taxi graph, not flown.
//
// Pure (no GPU): it works on a Geo (a JS object from the terrain worker) and
// writes instances in the airfield props' layout (field PV) and lights in the
// airfield lights' layout (LV), both relative to the Geo's centre.
//
// The parked aircraft and the movers stay JS objects (the renderer and the
// tests read them); a mover's `path` is a TTaxiPath.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airfield.models, sw.airfield.geo, sw.airfield.field;

type
  Phase = class
  public
    const Push = 'push'; const TaxiOut = 'taxiOut'; const Roll = 'roll'; const Climb = 'climb';
    const Final = 'final'; const Rollout = 'rollout'; const TaxiIn = 'taxiIn';
  end;

  // xorshift32, as traffic.rs
  TTrafficRng = class
  public
    s: Integer;
    constructor Create(seed: Integer);
    function f: Float;
    function pick(n: Integer): Integer;
  end;

  // A polyline walked by distance (JS Path; TPath is taken by the RTL).
  TTaxiPath = class
  public
    pts: TVecArray;
    cum: TFloatArray;
    constructor Create(const apts: TVecArray);
    function len: Float;
    function at(s: Float): TVec;
    // How sharply the path turns over the next `ahead` metres (0 straight .. 2 reversing).
    function bend(s, ahead: Float): Float;
  end;

  TPushFn = procedure(mesh: Integer; const o, x, y, z, tint: TVec);
  TRelFn = function(const p: TVec; h: Float): TVec;

  TTraffic = class
  public
    parked: Variant;
    // stand taken (parked there or someone on the way to it)
    taken: Variant;
    movers: Variant;
    rng: TTrafficRng;
    t: Float;
    nextDep, nextArr: Float;
    // runway and end in use: [ri, e] or null
    active: Variant;
    // who has the runway: index into `movers`, for this frame (or null)
    lock: Variant;
    nextId: Integer;
    constructor Create(g: Variant; seed: Integer);
    class function biggest(g: Variant): Integer; static;
    class function typeFor(rng: TTrafficRng; size, kind: Integer): Integer; static;
    function busy(g: Variant; activity: Float): Integer;
    procedure step(g: Variant; dt, windFrom, wind: Float; activity: Float; player: Variant);
    procedure depart(g: Variant);
    function mover(ty, body, fin: Integer; const ph: String; path: TTaxiPath; const pos, hdg: TVec; alt, pitch: Float; stand: Integer; refH: Float): Variant;
    class function pushPath(g: Variant; stand: Integer; const pos, dir: TVec; want: Float): TVecArray; static;
    procedure arrive(g: Variant);
    // [the path, where to hold short, where the runway begins] or null
    class function taxiOutPath(g: Variant; const from: TVec; rwy: Variant): Variant; static;
    class function taxiInPath(g: Variant; const from, hdg: TVec; ri, stand, ty: Integer): TTaxiPath; static;
    // Instances and lights relative to g.center into out = {byMesh: Map, lights: []}.
    function draw(g: Variant; const camRel: TVec; &out: Variant): Variant;
    procedure groundCrew(g, p: Variant; const pos, dir: TVec; rel: TRelFn; push: TPushFn);
  end;

function BODY: TVecArray;
function FIN: TVecArray;
// Runway each type of aircraft needs (m).
function RWY_NEED: TFloatArray;
// The windsocks' cloth: pushed through `push(mesh, o, x, y, z, tint)`.
procedure windsocks(g, socks: Variant; windFrom, windKt, t: Float; push: TPushFn);
// a Variant holding a TTaxiPath
function asTaxiPath(v: Variant): TTaxiPath;

implementation

const MAX_LIGHTS = 256;
function D2R: Float; begin result := PI / 180; end;

function BODY: TVecArray;
begin
  result := [v3(0.86, 0.86, 0.86), v3(0.86, 0.86, 0.86), v3(0.86, 0.86, 0.86), v3(0.8, 0.82, 0.84), v3(0.88, 0.86, 0.8), v3(0.1, 0.18, 0.42), v3(0.86, 0.86, 0.86), v3(0.55, 0.58, 0.62)];
end;

function FIN: TVecArray;
begin
  result := [v3(0.08, 0.14, 0.42), v3(0.62, 0.05, 0.06), v3(0.12, 0.42, 0.72), v3(0.06, 0.38, 0.2), v3(0.86, 0.38, 0.04), v3(0.32, 0.1, 0.42),
    v3(0.04, 0.42, 0.44), v3(0.86, 0.66, 0.04), v3(0.42, 0.06, 0.1), v3(0.3, 0.32, 0.36), v3(0.02, 0.02, 0.03), v3(0.86, 0.86, 0.86)];
end;

function RWY_NEED: TFloatArray; begin result := [350, 1200, 1500, 1750, 2400]; end;

function tadd(const a, b: TVec): TVec; begin result := [a[0] + b[0], a[1] + b[1]]; end;
function tsub(const a, b: TVec): TVec; begin result := [a[0] - b[0], a[1] - b[1]]; end;
function tmul(const a: TVec; k: Float): TVec; begin result := [a[0] * k, a[1] * k]; end;
function tdot(const a, b: TVec): Float; begin result := a[0] * b[0] + a[1] * b[1]; end;
function perpDot(const a, b: TVec): Float; begin result := a[0] * b[1] - a[1] * b[0]; end;
function tlen(const a: TVec): Float; begin result := Hypot2(a[0], a[1]); end;
function normz(const a: TVec): TVec;
begin
  var l := tlen(a);
  if l > 1e-9 then result := [a[0] / l, a[1] / l] else result := [0.0, 0.0];
end;
function tcross(const a, b: TVec): TVec; begin result := [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; end;
function tclamp(x, lo, hi: Float): Float; begin result := Min(Max(x, lo), hi); end;

function asTaxiPath(v: Variant): TTaxiPath;
begin
  asm @result = @v; end;
end;

{ TTrafficRng }

constructor TTrafficRng.Create(seed: Integer);
begin
  s := ToU32(seed);
  if s = 0 then s := 1;
end;

function TTrafficRng.f: Float;
begin
  var x := s;
  x := x xor (x shl 13);
  x := ToU32(x);
  x := x xor Shr32(x, 17);
  x := x xor (x shl 5);
  s := ToU32(x);
  result := Shr32(s, 8) / 16777216;
end;

function TTrafficRng.pick(n: Integer): Integer;
begin
  result := Min(Floor(f * n), n - 1);
end;

{ TTaxiPath }

constructor TTaxiPath.Create(const apts: TVecArray);
begin
  pts := [];
  for var q in apts do
    if (pts.Length = 0) or (tlen(tsub(q, pts[pts.Length - 1])) >= 0.3) then pts.Add(q);
  if pts.Length = 1 then pts.Add(tadd(pts[0], [0.1, 0.0]));
  cum := [0.0];
  for var i := 1 to pts.Length - 1 do cum.Add(cum[i - 1] + tlen(tsub(pts[i], pts[i - 1])));
end;

function TTaxiPath.len: Float;
begin
  result := cum[cum.Length - 1];
end;

function TTaxiPath.at(s: Float): TVec;
begin
  s := tclamp(s, 0, len);
  var c := cum;
  // the last i with cum[i] <= s
  var lo := 0; var hi := c.Length - 1;
  while lo < hi do
  begin
    var m := Sar32(lo + hi + 1, 1);
    if c[m] <= s then lo := m else hi := m - 1;
  end;
  var i := Min(lo, pts.Length - 2);
  var l := Max(c[i + 1] - c[i], 1e-4);
  var a := pts[i]; var b := pts[i + 1];
  var t := (s - c[i]) / l;
  result := [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
end;

function TTaxiPath.bend(s, ahead: Float): Float;
begin
  var d0 := normz(tsub(at(s + 2), at(s)));
  var worst: Float := 0;
  var k: Float := 8;
  while k <= ahead do
  begin
    var d := normz(tsub(at(s + k + 2), at(s + k)));
    worst := Max(worst, 1 - tdot(d0, d));
    k := k + 8;
  end;
  result := worst;
end;

// Where the aircraft's origin (between its main wheels) is when parked at a stand.
function parkedAt(g: Variant; si, ty: Integer): TVecArray;
begin
  var s := g.stands[si];
  var dir := TVec(s.dir);
  result := [tsub(TVec(s.pos), tmul(dir, JNum(TYPES[ty].nose))), dir];
end;

{ TTraffic }

constructor TTraffic.Create(g: Variant; seed: Integer);
begin
  var r := TTrafficRng.Create(ToI32(seed) or 1);
  rng := r;
  parked := NewArr;
  taken := NewArr;
  for var i := 0 to ArrLen(g.stands) - 1 do taken.push(false);
  var kind := Round(JNum(g.kind));
  var big := biggest(g);
  for var i := 0 to ArrLen(g.stands) - 1 do
  begin
    var s := g.stands[i];
    var fill: Float;
    if Truthy(s.terminal) then fill := 0.78 else if kind = 0 then fill := 0.5 else fill := 0.6;
    if r.f < fill then
    begin
      var ty := Min(typeFor(r, Round(JNum(s.size)), kind), big);
      var p := NewObj;
      p.stand := i;
      p.ty := ty;
      p.body := r.pick(BODY.Length);
      p.fin := r.pick(FIN.Length);
      if ArrLen(parked) < 2 then p.leave := 0 else p.leave := 20 + r.f * 700;
      parked.push(p);
      taken[i] := true;
    end;
  end;
  movers := NewArr;
  t := 0;
  nextDep := 1;
  nextArr := 2 + r.f * 10;
  active := JNull;
  lock := JNull;
  nextId := 1;
end;

class function TTraffic.biggest(g: Variant): Integer;
begin
  var L: Float := 0;
  for var i := 0 to ArrLen(g.runways) - 1 do
    if Truthy(g.runways[i].paved) then L := Max(L, JNum(g.runways[i].len));
  var k := -1;
  var need := RWY_NEED;
  for var i := 0 to need.Length - 1 do if L >= need[i] then k := i;
  result := Max(k, 0);
end;

class function TTraffic.typeFor(rng: TTrafficRng; size, kind: Integer): Integer;
begin
  case size of
    0: result := 0;
    1: if rng.f < 0.5 then result := 1 else result := 0;
    2: if kind = 0 then result := 0 else if rng.f < 0.75 then result := 2 else result := 1;
  else
    result := size;
  end;
end;

function TTraffic.busy(g: Variant; activity: Float): Integer;
begin
  var ks: TFloatArray := [1, 3, 7];
  result := Max(Round(MathRound(ks[Round(JNum(g.kind))] * activity)), 1);
end;

function TPATH_NEW(const pts: TVecArray): TTaxiPath; begin result := TTaxiPath.Create(pts); end;

function phaseOf(m: Variant): String; begin result := JStr(m.phase); end;

procedure TTraffic.step(g: Variant; dt, windFrom, wind: Float; activity: Float; player: Variant);
begin
  if (dt <= 0) or (ArrLen(g.runways) = 0) then exit;
  t := t + dt;
  var want := activeRunway(g, windFrom, wind);
  var same := Truthy(want) and Truthy(active) and SameValue(want[0], active[0]) and SameValue(want[1], active[1]);
  if not (Truthy(want) and Truthy(active)) then same := SameValue(want, active);
  if not same then
  begin
    // a change of runway: wait until it is quiet
    var busyRw := false;
    for var i := 0 to ArrLen(movers) - 1 do
    begin
      var ph := phaseOf(movers[i]);
      if (ph = Phase.Roll) or (ph = Phase.Final) or (ph = Phase.Rollout) then busyRw := true;
    end;
    if (not Truthy(active)) or not busyRw then active := want;
  end;
  if not Truthy(active) then exit;
  var ri := Round(JNum(active[0])); var re := Round(JNum(active[1]));
  var r := g.runways[ri];
  var te := rwEnd(r, re);
  var thr := te[0]; var rdir := te[1];
  var rlen := JNum(r.len);
  // is the runway free? The player rolling or landing on it counts
  var playerOn := false;
  if Truthy(player) then
  begin
    var p := TVec(player[0]); var h := JNum(player[1]);
    var sx := rwLocal(r, p);
    if (h < 40) and (sx[0] > -400) and (sx[0] < rlen + 100) and (Abs(sx[1]) < JNum(r.width) * 0.5 + 25) then playerOn := true
    else
    begin
      var d := tdot(tsub(thr, p), rdir);
      playerOn := (d > 0) and (d < 7000) and (tlen(tsub(p, tsub(thr, tmul(rdir, d)))) < 400) and (h < d * 0.09 + 60);
    end;
  end;
  var li := -1;
  for var i := 0 to ArrLen(movers) - 1 do
  begin
    var m := movers[i];
    var ph := phaseOf(m);
    if (ph = Phase.Roll) or (ph = Phase.Rollout) or ((ph = Phase.Climb) and (JNum(m.alt) < 120))
      or ((ph = Phase.TaxiOut) and (JNum(m.s) > JNum(m.holdS) + 1) and (JNum(m.s) < JNum(m.entryS) + 400)) then
    begin
      li := i;
      break;
    end;
  end;
  if li < 0 then lock := JNull else lock := li;
  var arrivingSoon := false;
  for var i := 0 to ArrLen(movers) - 1 do
  begin
    var m := movers[i];
    if (phaseOf(m) = Phase.Final) and (tdot(tsub(thr, TVec(m.pos)), rdir) < 6500) then arrivingSoon := true;
  end;
  var runwayFree := IsNullish(lock) and (not arrivingSoon) and not playerOn;

  // new traffic
  var moving := ArrLen(movers);
  var cap := busy(g, activity);
  var kind := Round(JNum(g.kind));
  if Truthy(r.paved) or (kind = 0) then
  begin
    var rates: TFloatArray := [1, 1.5, 3];
    var rate := rates[kind];
    if (t > nextDep) and (moving < cap) then
    begin
      nextDep := t + (60 + rng.f * 120) / Max(activity, 0.2) / rate;
      depart(g);
    end;
    if (t > nextArr) and (moving < cap) then
    begin
      nextArr := t + (70 + rng.f * 120) / Max(activity, 0.2) / rate;
      arrive(g);
    end;
  end;

  var n := ArrLen(movers);
  var snapPos: TVecArray := []; var snapLen: TFloatArray := []; var snapGround: array of Boolean := [];
  for var i := 0 to n - 1 do
  begin
    var m := movers[i];
    snapPos.Add(TVec(m.pos));
    snapLen.Add(JNum(TYPES[m.ty].len));
    snapGround.Add(JNum(m.alt) < 1);
  end;
  for var i := 0 to n - 1 do
  begin
    var hasLock := SameValue(lock, i);
    var m := movers[i];
    var ty := TYPES[m.ty];
    var tyLen := JNum(ty.len);
    var path := asTaxiPath(m.path);
    var ph := phaseOf(m);
    if ph = Phase.Push then
    begin
      m.v := 1.2;
      m.s := JNum(m.s) + JNum(m.v) * dt;
      // pushed tail first: the nose points back along the way it is going
      var c := Max(Min(tclamp(tyLen * 0.25, 3, 12), JNum(m.s)), 0.5);
      var a := path.at(JNum(m.s) - c); var b := path.at(JNum(m.s) + c);
      m.pos := tmul(tadd(a, b), 0.5);
      var h := tsub(a, b);
      if tlen(h) > 0.5 then m.hdg := normz(h);
      if JNum(m.s) >= path.len then
      begin
        m.wait := JNum(m.wait) + dt;
        if JNum(m.wait) > 6 then
        begin
          var p := taxiOutPath(g, TVec(m.pos), Arr([ri, re]));
          if Truthy(p) then
          begin
            m.path := p[0]; m.holdS := p[1]; m.entryS := p[2];
            m.s := 0;
            m.wait := 0;
            m.phase := Phase.TaxiOut;
          end else m.gone := true;
        end;
      end;
    end else if (ph = Phase.TaxiOut) or (ph = Phase.TaxiIn) then
    begin
      // taxi speed: slower for the big ones, in turns, and toward a stop
      var vmax: Float := 13;
      if JNum(m.ty) >= 4 then vmax := 11;
      var bnd := path.bend(JNum(m.s), 60);
      vmax := Max(Min(vmax, 13 - bnd * 12), 3.5);
      var stopAt := path.len;
      var ms := JNum(m.s);
      if (ph = Phase.TaxiOut) and (ms < JNum(m.holdS) + 0.5) and not (hasLock or (runwayFree and IsNullish(lock))) then stopAt := JNum(m.holdS);
      if (ph = Phase.TaxiOut) and (ms >= JNum(m.holdS) - 0.5) and IsNullish(lock) and runwayFree then lock := i;
      if ph = Phase.TaxiOut then stopAt := Min(stopAt, JNum(m.entryS));
      var left := stopAt - ms;
      vmax := Min(vmax, Sqrt(2 * Max(left, 0)));
      // keep clear of whoever is ahead on the ground
      var blocked := false;
      var mpos := TVec(m.pos); var mhdg := TVec(m.hdg);
      var tySpan := JNum(ty.span);
      for var j := 0 to n - 1 do
      begin
        if (j = i) or not snapGround[j] then continue;
        var d := tsub(snapPos[j], mpos);
        var ahead := tdot(d, mhdg);
        if (ahead > 0) and (ahead < (snapLen[j] + tyLen) * 0.6 + 25) and (Abs(perpDot(d, mhdg)) < Max(tySpan * 0.6, 14)) then blocked := true;
      end;
      if Truthy(player) then
      begin
        var p := TVec(player[0]); var h := JNum(player[1]);
        var d := tsub(p, mpos);
        var ahead := tdot(d, mhdg);
        if (h < 8) and (ahead > 0) and (ahead < tyLen * 0.6 + 45) and (Abs(perpDot(d, mhdg)) < tySpan * 0.6 + 12) then blocked := true;
      end;
      if blocked and (JNum(m.stuck) < 45) then
      begin
        m.stuck := JNum(m.stuck) + dt;
        vmax := 0;
      end else if not blocked then m.stuck := Max(JNum(m.stuck) - dt, 0);
      var mv := JNum(m.v);
      if mv < vmax then m.v := Min(mv + 0.8 * dt, vmax) else m.v := Max(mv - 2 * dt, vmax);
      m.s := JNum(m.s) + JNum(m.v) * dt;
      // corners are cut by following the middle of a stretch of path
      var c := Min(tclamp(tyLen * 0.25, 3, 12), Max(JNum(m.s), 0.5));
      var a := path.at(JNum(m.s) - c); var b := path.at(JNum(m.s) + c);
      m.pos := tmul(tadd(a, b), 0.5);
      var h := tsub(b, a);
      if tlen(h) > 0.5 then m.hdg := normz(h);
      if (ph = Phase.TaxiOut) and (JNum(m.s) >= JNum(m.entryS) - 0.5) and (JNum(m.v) < 4) then
      begin
        // lined up: the take-off run
        m.phase := Phase.Roll;
        m.pos := path.at(JNum(m.entryS));
        m.hdg := rdir;
        lock := i;
      end;
      if (ph = Phase.TaxiIn) and (JNum(m.s) >= path.len - 0.3) then
      begin
        m.gone := true;
        var pk := NewObj;
        pk.stand := m.stand; pk.ty := m.ty; pk.body := m.body; pk.fin := m.fin;
        pk.leave := t + 300 + rng.f * 900;
        parked.push(pk);
      end;
    end else if ph = Phase.Roll then
    begin
      var vRot := JNum(ty.vRot);
      m.v := JNum(m.v) + JNum(ty.accel) * dt * (1 - JNum(m.v) / (vRot * 1.6));
      m.pos := tadd(TVec(m.pos), tmul(TVec(m.hdg), JNum(m.v) * dt));
      if JNum(m.v) > vRot then m.phase := Phase.Climb;
      m.refH := gH(g, TVec(m.pos));
    end else if ph = Phase.Climb then
    begin
      m.v := Min(JNum(m.v) + 1.2 * dt, JNum(ty.vRot) * 1.45);
      var target: Float := 11;
      if JNum(m.ty) = 0 then target := 8;
      m.pitch := Min(JNum(m.pitch) + 3 * dt, target);
      m.alt := JNum(m.alt) + JNum(m.v) * Sin(JNum(m.pitch) * D2R * 0.62) * dt;
      m.pos := tadd(TVec(m.pos), tmul(TVec(m.hdg), JNum(m.v) * dt));
      if JNum(m.alt) > 90 then m.gear := false;
      if (JNum(m.alt) > 1500) or (tlen(tsub(TVec(m.pos), thr)) > 16000) then m.gone := true;
    end else if ph = Phase.Final then
    begin
      var aim := tadd(thr, tmul(rdir, aimDist(rlen)));
      var d := tdot(tsub(aim, TVec(m.pos)), rdir);
      var glide := Max(d, 0) * Tan(3 * D2R);
      // the flare: round out over the last few metres
      var h: Float;
      if glide < 9 then h := 9 * Pow(glide / 9, 1.7) else h := glide;
      m.alt := Max(h, 0);
      if d > 3000 then m.v := JNum(ty.vApp) * 1.15 else m.v := ty.vApp;
      m.pos := tadd(TVec(m.pos), tmul(TVec(m.hdg), JNum(m.v) * dt));
      if glide < 9 then m.pitch := 2 + (9 - glide) * 0.4 else m.pitch := 2.5;
      if (d < -120) or ((glide < 0.05) and (d < 60)) then
      begin
        m.alt := 0;
        m.phase := Phase.Rollout;
      end;
    end else if ph = Phase.Rollout then
    begin
      m.pitch := Max(JNum(m.pitch) - 2.5 * dt, 0);
      m.v := Max(JNum(m.v) - 2 * dt, 13);
      m.pos := tadd(TVec(m.pos), tmul(TVec(m.hdg), JNum(m.v) * dt));
      var sNow := rwLocal(r, TVec(m.pos))[0];
      var along := sNow;
      if re <> 0 then along := rlen - sNow;
      if (JNum(m.v) <= 14) or (along > rlen - 350) then
      begin
        // turn off at the next exit, and on to a stand
        var p := taxiInPath(g, TVec(m.pos), TVec(m.hdg), ri, Round(JNum(m.stand)), Round(JNum(m.ty)));
        if p <> nil then
        begin
          m.path := p;
          m.s := 0;
          m.phase := Phase.TaxiIn;
        end else if along > rlen - 60 then m.gone := true;
      end;
    end;
    var ph2 := phaseOf(m);
    if (JNum(m.alt) <= 0.01) and (ph2 <> Phase.Climb) and (ph2 <> Phase.Final) then m.refH := gH(g, TVec(m.pos));
    if (not Truthy(m.gone)) and (ph2 = Phase.TaxiIn) and (JNum(m.wait) = 0) then
    begin
      // the runway is free once it is past the hold line on the way in
      if Abs(rwLocal(r, TVec(m.pos))[1]) > holdDist(r) then m.wait := 1;
    end;
  end;
  var goneStands: TIntArray := [];
  var kept := NewArr;
  for var i := 0 to ArrLen(movers) - 1 do
  begin
    var m := movers[i];
    if Truthy(m.gone) and (phaseOf(m) <> Phase.TaxiIn) then goneStands.Add(Round(JNum(m.stand)));
    if not Truthy(m.gone) then kept.push(m);
  end;
  movers := kept;
  for var s in goneStands do
  begin
    if s >= ArrLen(taken) then continue;
    var there := false;
    for var k := 0 to ArrLen(parked) - 1 do if JNum(parked[k].stand) = s then there := true;
    if not there then taken[s] := false;
  end;
end;

procedure TTraffic.depart(g: Variant);
begin
  var cands: TIntArray := [];
  for var k := 0 to ArrLen(parked) - 1 do if JNum(parked[k].leave) < t then cands.Add(k);
  if cands.Length = 0 then exit;
  var k := cands[rng.pick(cands.Length)];
  var p := parked[k];
  parked[k] := parked[ArrLen(parked) - 1];
  parked.pop();
  var pty := Round(JNum(p.ty)); var pstand := Round(JNum(p.stand));
  var pd := parkedAt(g, pstand, pty);
  var pos := pd[0]; var dir := pd[1];
  var ty := TYPES[pty];
  var st := g.stands[pstand];
  // airliners are pushed back out of the gate; light aircraft just taxi
  var path: TTaxiPath;
  if Truthy(st.terminal) or (pty >= 2) then path := TTaxiPath.Create(pushPath(g, pstand, pos, dir, JNum(ty.len) * 0.9 + 10))
  else path := TTaxiPath.Create([pos, pos]);
  movers.push(mover(pty, Round(JNum(p.body)), Round(JNum(p.fin)), Phase.Push, path, pos, dir, 0, 0, pstand, gH(g, pos)));
  // the stand stays taken until it has left (see `step`)
end;

function TTraffic.mover(ty, body, fin: Integer; const ph: String; path: TTaxiPath; const pos, hdg: TVec; alt, pitch: Float; stand: Integer; refH: Float): Variant;
begin
  var id := nextId;
  nextId := ToU32(nextId + 1);
  if nextId = 0 then nextId := 1;
  result := NewObj;
  result.id := id; result.ty := ty; result.body := body; result.fin := fin; result.phase := ph;
  var pv: Variant;
  asm @pv = @path; end;
  result.path := pv;
  result.s := 0;
  if ph = Phase.Final then result.v := TYPES[ty].vApp else result.v := 0;
  result.pos := pos; result.hdg := hdg; result.alt := alt; result.pitch := pitch; result.gear := true;
  result.stand := stand; result.holdS := 0; result.entryS := 0; result.wait := 0; result.stuck := 0; result.refH := refH;
  result.gone := false;
end;

class function TTraffic.pushPath(g: Variant; stand: Integer; const pos, dir: TVec; want: Float): TVecArray;
begin
  var gr := g.graph;
  var st := g.stands[stand];
  var stpos := TVec(st.pos);
  var pts: TVecArray := [pos];
  var total: Float := 0;
  var cur := Round(JNum(st.node)); var prev := -1;
  var heading := tmul(dir, -1);
  for var it := 0 to 39 do
  begin
    var here := TVec(gr.nodes[cur].p);
    var next := -1; var best := -Inf;
    var es := gr.nodes[cur].edges;
    for var q := 0 to ArrLen(es) - 1 do
    begin
      var e := Round(JNum(es[q]));
      if (e = prev) or not IsNullish(gr.edges[e].rwy) then continue;
      var dd := tdot(normz(tsub(TVec(gr.nodes[gOther(gr, e, cur)].p), here)), heading);
      if dd > best then
      begin
        best := dd;
        next := e;
      end;
    end;
    if next < 0 then break;
    var nn := gOther(gr, next, cur);
    var p := TVec(gr.nodes[nn].p);
    heading := normz(tsub(p, here));
    if tlen(tsub(p, stpos)) > tlen(tsub(stpos, pos)) + 1 then
    begin
      var last := pts[pts.Length - 1];
      var seg := tlen(tsub(p, last));
      if total + seg >= want then
      begin
        pts.Add(tadd(last, tmul(tsub(p, last), (want - total) / Max(seg, 1e-3))));
        exit(pts);
      end;
      total := total + seg;
      pts.Add(p);
    end;
    prev := next;
    cur := nn;
  end;
  if pts.Length < 2 then pts.Add(tsub(pos, tmul(dir, want)));
  result := pts;
end;

procedure TTraffic.arrive(g: Variant);
begin
  if not Truthy(active) then exit;
  var ri := Round(JNum(active[0])); var re := Round(JNum(active[1]));
  var r := g.runways[ri];
  if (not Truthy(r.paved)) and (JNum(g.kind) > 0) then exit;
  // a free stand, and an aircraft that fits it
  var free: TIntArray := [];
  for var i := 0 to ArrLen(taken) - 1 do if not Truthy(taken[i]) then free.Add(i);
  if free.Length = 0 then exit;
  var si := free[rng.pick(free.Length)];
  var ty := typeFor(rng, Round(JNum(g.stands[si].size)), Round(JNum(g.kind)));
  // only what the runway can take
  if JNum(r.len) < RWY_NEED[ty] then exit;
  taken[si] := true;
  var te := rwEnd(r, re);
  var thr := te[0]; var dir := te[1];
  var d0: Float := 11000;
  if ty = 0 then d0 := 3500;
  var pos := tsub(thr, tmul(dir, d0));
  var alt := (d0 + aimDist(JNum(r.len))) * Tan(3 * D2R);
  var body := rng.pick(BODY.Length); var fin := rng.pick(FIN.Length);
  movers.push(mover(ty, body, fin, Phase.Final, TTaxiPath.Create([pos, pos]), pos, dir, alt, 2.5, si, gH(g, thr)));
end;

class function TTraffic.taxiOutPath(g: Variant; const from: TVec; rwy: Variant): Variant;
begin
  var gr := g.graph;
  var r0 := Round(JNum(rwy[0])); var r1 := Round(JNum(rwy[1]));
  var r := g.runways[r0];
  var dir := rwEnd(r, r1)[1];
  var startEnd: TVec;
  if r1 = 0 then startEnd := TVec(r.a) else startEnd := TVec(r.b);
  // join the graph ahead of the nose
  var nearN := gNearest(gr, from, true);
  if IsNullish(nearN) then nearN := gNearest(gr, from, false);
  if IsNullish(nearN) then exit(JNull);
  // the runway node nearest its start that a taxiway leads to
  var entry := -1; var ed := Inf;
  for var k := 0 to ArrLen(gr.nodes) - 1 do
  begin
    var nd := gr.nodes[k];
    var onR := false; var onT := false;
    for var q := 0 to ArrLen(nd.edges) - 1 do
    begin
      var rw := gr.edges[nd.edges[q]].rwy;
      if SameValue(rw, r0) then onR := true;
      if IsNullish(rw) then onT := true;
    end;
    if not (onR and onT) then continue;
    var d := tlen(tsub(TVec(nd.p), startEnd));
    if d < ed then
    begin
      ed := d;
      entry := k;
    end;
  end;
  if (entry < 0) or (ed > JNum(r.len) * 0.45) then exit(JNull);
  var nodes := gPath(gr, Round(JNum(nearN)), entry);
  if not Truthy(nodes) then exit(JNull);
  var pts: TVecArray := [from];
  for var q := 0 to ArrLen(nodes) - 1 do pts.Add(TVec(gr.nodes[nodes[q]].p));
  var entryP := TVec(gr.nodes[entry].p);
  // line up, then the whole runway ahead
  var p0 := TTaxiPath.Create(pts);
  var entryS := p0.len;
  var far: TVec;
  if r1 = 0 then far := TVec(r.b) else far := TVec(r.a);
  var all: TVecArray := [];
  for var q in p0.pts do all.Add(q);
  all.Add(tadd(entryP, tmul(dir, 30)));
  all.Add(far);
  var path := TTaxiPath.Create(all);
  // hold where the path first comes within the runway's protected strip
  var dh := holdDist(r);
  var holdS := Max(entryS - dh, 0);
  var s: Float := 0;
  while s < entryS do
  begin
    var ax := rwLocal(r, path.at(s));
    if (Abs(ax[1]) < dh) and (ax[0] > -200) and (ax[0] < JNum(r.len) + 200) then
    begin
      holdS := Max(s - 3, 0);
      break;
    end;
    s := s + 2;
  end;
  var pv: Variant;
  asm @pv = @path; end;
  result := Arr([pv, holdS, entryS]);
end;

class function TTraffic.taxiInPath(g: Variant; const from, hdg: TVec; ri, stand, ty: Integer): TTaxiPath;
begin
  var gr := g.graph;
  var r := g.runways[ri];
  // exits ahead: runway nodes a taxiway leaves from
  var exits := NewArr;
  for var k := 0 to ArrLen(gr.nodes) - 1 do
  begin
    var nd := gr.nodes[k];
    var onR := false; var offR := false;
    for var q := 0 to ArrLen(nd.edges) - 1 do
    begin
      var rw := gr.edges[nd.edges[q]].rwy;
      if SameValue(rw, ri) then onR := true;
      if IsNullish(rw) then offR := true;
    end;
    var ahead := tdot(tsub(TVec(nd.p), from), hdg);
    if onR and offR and (ahead > 25) and (Abs(rwLocal(r, TVec(nd.p))[1]) < JNum(r.width)) then exits.push(Arr([ahead, k]));
  end;
  exits.sort(lambda (a, b: Variant): Float => JNum(a[0]) - JNum(b[0]));
  var st := g.stands[stand];
  if not Truthy(st) then exit(nil);
  for var xi := 0 to Min(ArrLen(exits), 4) - 1 do
  begin
    var k := Round(JNum(exits[xi][1]));
    var nodes := gPath(gr, k, Round(JNum(st.node)));
    if not Truthy(nodes) then continue;
    // leaving by a taxiway, not straight on down the runway
    if ArrLen(nodes) >= 2 then
    begin
      var e := -1;
      var es := gr.nodes[k].edges;
      for var q := 0 to ArrLen(es) - 1 do
        if gOther(gr, Round(JNum(es[q])), k) = JNum(nodes[1]) then begin e := Round(JNum(es[q])); break; end;
      if (e >= 0) and not IsNullish(gr.edges[e].rwy) then continue;
    end;
    var pts: TVecArray := [from];
    for var q := 0 to ArrLen(nodes) - 1 do pts.Add(TVec(gr.nodes[nodes[q]].p));
    // stop with the nose on the stand's mark
    var nose := JNum(TYPES[ty].nose);
    var stpos := TVec(st.pos);
    while (pts.Length > 2) and (tlen(tsub(pts[pts.Length - 1], stpos)) < nose + 2) do pts.Delete(pts.Length - 1);
    pts.Add(tsub(stpos, tmul(TVec(st.dir), nose)));
    exit(TTaxiPath.Create(pts));
  end;
  result := nil;
end;

function TTraffic.draw(g: Variant; const camRel: TVec; &out: Variant): Variant;
begin
  var byMesh := &out.byMesh;
  asm for (const l of (@byMesh).values()) l.length = 0; end;
  var lights := &out.lights;
  lights.length := 0;
  var up := gDir3(g, [0.0, 0.0, 1.0]);
  var center := TVec(g.center);
  var rel: TRelFn := function (const p: TVec; h: Float): TVec
    begin
      var w := gWorld(g, p, h);
      result := [w[0] - center[0], w[1] - center[1], w[2] - center[2]];
    end;
  var dist := function (const o: TVec): Float
    begin
      result := Hypot3(o[0] - camRel[0], o[1] - camRel[1], o[2] - camRel[2]);
    end;
  var push: TPushFn := procedure (mesh: Integer; const o, x, y, z, tint: TVec)
    begin
      var l := byMesh.get(mesh);
      if not Truthy(l) then
      begin
        l := NewArr;
        byMesh.set(mesh, l);
      end;
      l.push(o[0], o[1], o[2], mesh, x[0], x[1], x[2], tint[0], y[0], y[1], y[2], tint[1], z[0], z[1], z[2], tint[2]);
    end;
  var frame := function (const hdg: TVec; pitch: Float): TVecArray
    begin
      var f := gDir3(g, [hdg[0], hdg[1], 0]);
      var sp := Sin(pitch * D2R); var cp := Cos(pitch * D2R);
      var fwd: TVec := [f[0] * cp + up[0] * sp, f[1] * cp + up[1] * sp, f[2] * cp + up[2] * sp];
      var upv: TVec := [up[0] * cp - f[0] * sp, up[1] * cp - f[1] * sp, up[2] * cp - f[2] * sp];
      result := [tcross(fwd, upv), upv, v3(-fwd[0], -fwd[1], -fwd[2])];
    end;
  var bodies := BODY; var fins := FIN;
  var aircraft := procedure (ty, body, fin: Integer; const o: TVec; const axes: TVecArray; gear: Boolean)
    begin
      var base := M_BODY + 3 * ty;
      push(base, o, axes[0], axes[1], axes[2], bodies[body]);
      push(base + 1, o, axes[0], axes[1], axes[2], fins[fin]);
      if gear then push(base + 2, o, axes[0], axes[1], axes[2], [0.5, 0.5, 0.5]);
    end;
  var far := Hypot3(camRel[0], camRel[1], camRel[2]) > 14000;
  if not far then
    for var k := 0 to ArrLen(parked) - 1 do
    begin
      var p := parked[k];
      var pty := Round(JNum(p.ty));
      var pd := parkedAt(g, Round(JNum(p.stand)), pty);
      var pos := pd[0]; var dir := pd[1];
      var o := rel(pos, gH(g, pos));
      var d := dist(o);
      if d > 9000 then continue;
      aircraft(pty, Round(JNum(p.body)), Round(JNum(p.fin)), o, frame(dir, 0), true);
      if (pty >= 2) and (d < 2500) then groundCrew(g, p, pos, dir, rel, push);
    end;
  for var i := 0 to ArrLen(movers) - 1 do
  begin
    var m := movers[i];
    var mty := Round(JNum(m.ty));
    var ty := TYPES[mty];
    var ph := phaseOf(m);
    var mpos := TVec(m.pos); var mhdg := TVec(m.hdg);
    var h: Float;
    if (JNum(m.alt) > 0) or (ph = Phase.Climb) or (ph = Phase.Final) then h := JNum(m.refH) + JNum(m.alt) else h := gH(g, mpos);
    var o := rel(mpos, h);
    var d := dist(o);
    if d > 30000 then continue;
    var axes := frame(mhdg, JNum(m.pitch));
    var x := axes[0]; var y := axes[1]; var z := axes[2];
    aircraft(mty, Round(JNum(m.body)), Round(JNum(m.fin)), o, axes, Truthy(m.gear));
    if (ph = Phase.Push) and (mty >= 2) and (d < 3000) then
    begin
      // the tug pushing it, at the nose
      var nose := tadd(mpos, tmul(mhdg, JNum(ty.nose) + 4.5));
      var ta := frame(tmul(mhdg, -1), 0);
      push(M_PUSHBACK, rel(nose, gH(g, nose)), ta[0], ta[1], ta[2], [1.0, 1, 1]);
    end;
    // lights: navigation, beacon, strobes, landing and taxi lights
    var fwd: TVec := [-z[0], -z[1], -z[2]];
    var l := procedure (const p: TVec; inten: Float; const col, dir: TVec; spread: Float; const fx: TVec)
      begin
        if ArrLen(lights) >= MAX_LIGHTS * LV then exit;
        lights.push(o[0] + x[0] * p[0] + y[0] * p[1] - z[0] * p[2], o[1] + x[1] * p[0] + y[1] * p[1] - z[1] * p[2], o[2] + x[2] * p[0] + y[2] * p[1] - z[2] * p[2], inten,
          dir[0], dir[1], dir[2], spread, col[0] / 255, col[1] / 255, col[2] / 255, 0, fx[0], fx[1], fx[2], fx[3]);
      end;
    var none: TVec := [0.0, 0, 0]; var steady: TVec := [0.0, 0, 255, 1];
    var tip := TVec(ty.tip); var tail := TVec(ty.tail); var lamp := TVec(ty.lamp);
    var cy := JNum(ty.cy); var rf := JNum(ty.rf);
    l([-tip[0], tip[1], -tip[2]], 40, L_RED, none, 0, steady);
    l([tip[0], tip[1], -tip[2]], 40, L_GREEN, none, 0, steady);
    l([0, tail[1] * 0.35, -tail[2]], 25, L_WHITE, none, 0, steady);
    var phs := (i * 37) mod 255;
    l([0, cy + rf + 0.1, 0], 120, L_RED, none, 0, [12.0, phs, 25, 1]);
    l([0, cy - rf - 0.1, 1], 120, L_RED, none, 0, [12.0, (phs + 128) mod 256, 25, 1]);
    var flying := (ph = Phase.Roll) or (ph = Phase.Climb) or (ph = Phase.Final) or (ph = Phase.Rollout);
    if flying then
      for var sx in [-1.0, 1.0] do l([sx * tip[0], tip[1], -tip[2]], 1600, L_STROBE, none, 0, [11.0, (phs + 60) mod 256, 7, 1]);
    if flying and (JNum(m.alt) < 900) then
    begin
      for var sx in [-1.0, 1.0] do l([sx * lamp[0], lamp[1], -lamp[2]], 6000, L_WHITE, fwd, 0.86, [0.0, 0, 255, 1]);
    end else if ((ph = Phase.TaxiOut) or (ph = Phase.TaxiIn)) and (JNum(m.v) > 0.5) then
      l([0, lamp[1] * 0.6, JNum(ty.nose) * 0.7], 900, L_WHITE, fwd, 0.85, [0.0, 0, 255, 0]);
  end;
  result := &out;
end;

procedure TTraffic.groundCrew(g, p: Variant; const pos, dir: TVec; rel: TRelFn; push: TPushFn);
begin
  var ty := TYPES[p.ty];
  var right := rightOf(dir);
  var seed := ToU32(Imul(Round(JNum(p.stand)), ToI32(2654435761)));
  var h := function (k: Integer): Float
    begin
      result := Shr32(seed xor Imul(k, ToI32($9e3779b9)), 8) / 16777216;
    end;
  var u := gDir3(g, [0.0, 0.0, 1.0]);
  var put := procedure (mesh: Integer; const at, face, tint: TVec)
    begin
      var f := gDir3(g, [face[0], face[1], 0]);
      push(mesh, rel(at, gH(g, at)), tcross(f, u), u, [-f[0], -f[1], -f[2]], tint);
    end;
  var white: TVec := [0.85, 0.85, 0.82];
  var yellow: TVec := [0.85, 0.62, 0.05];
  var tlen_ := JNum(ty.len); var nose := JNum(ty.nose); var rf := JNum(ty.rf); var span := JNum(ty.span); var door := JNum(ty.door);
  var pty := Round(JNum(p.ty));
  // belt loader up to the aft hold, on the right side
  var aft := tsub(pos, tmul(dir, (tlen_ - nose) * 0.45));
  put(M_LOADER, tadd(aft, tmul(right, rf + 4.2)), tmul(right, -1), white);
  // a tug and its carts waiting beside it
  var tug := tsub(tadd(aft, tmul(right, rf + 9)), tmul(dir, 3));
  if h(1) < 0.5 then put(M_TUG, tug, dir, white) else put(M_TUG, tug, dir, yellow);
  var carts := 2 + Floor(h(2) * 3);
  for var k := 0 to carts - 1 do put(M_CART, tsub(tug, tmul(dir, 4.6 + 3.6 * k)), dir, white);
  // forward hold too on the big ones
  if pty >= 3 then put(M_LOADER, tadd(tadd(pos, tmul(dir, door - 4)), tmul(right, rf + 4.2)), tmul(right, -1), white);
  // fuel at the right wing, sometimes
  if h(3) < 0.45 then put(M_FUEL, tadd(tadd(pos, tmul(right, span * 0.3)), tmul(dir, 6)), tmul(dir, -1), white);
  // stairs at the front door on stands without a bridge
  if (not Truthy(g.stands[p.stand].terminal)) or (pty < 3) then put(M_STAIRS, tsub(tadd(pos, tmul(dir, door)), tmul(right, rf + 2.8)), right, white);
  // cones at the wing tips and nose
  var cones: TVecArray := [tadd(pos, tmul(dir, nose + 1.5)), tadd(pos, tmul(right, span * 0.5 + 1)), tsub(pos, tmul(right, span * 0.5 + 1))];
  for var c in cones do put(M_CONE, c, dir, [1.0, 1, 1]);
end;

procedure windsocks(g, socks: Variant; windFrom, windKt, t: Float; push: TPushFn);
begin
  var up := gDir3(g, [0.0, 0.0, 1.0]);
  var &to := (windFrom + 180) * D2R;
  var hd := gDir3(g, [Sin(&to), Cos(&to), 0]);
  var side := tcross(hd, up);
  for var k := 0 to ArrLen(socks) - 1 do
  begin
    var o := TVec(socks[k]);
    var wob := Sin(t * (2.3 + k * 0.4)) * 0.05 * Min(windKt / 10, 1.5);
    var droop := (1 - tclamp(windKt / 15, 0, 1)) * 1.25 + wob;
    var f: TVec := [hd[0] * Cos(droop) - up[0] * Sin(droop) + side[0] * wob, hd[1] * Cos(droop) - up[1] * Sin(droop) + side[1] * wob, hd[2] * Cos(droop) - up[2] * Sin(droop) + side[2] * wob];
    var fl := Hypot3(f[0], f[1], f[2]);
    f := [f[0] / fl, f[1] / fl, f[2] / fl];
    var fu := f[0] * up[0] + f[1] * up[1] + f[2] * up[2];
    var u: TVec := [up[0] - f[0] * fu, up[1] - f[1] * fu, up[2] - f[2] * fu];
    var ul := Hypot3(u[0], u[1], u[2]);
    u := [u[0] / ul, u[1] / ul, u[2] / ul];
    push(M_SOCK, o, tcross(f, u), u, [-f[0], -f[1], -f[2]], [1.0, 1, 1]);
  end;
end;

end.
