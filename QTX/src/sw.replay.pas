unit sw.replay;

// 1:1 port of NativeJS/src/replay.js
// The flight replay (port of src/replay.rs): the last half hour of flying is
// kept, twenty samples a second, and can be watched again at a few speeds,
// scrubbed back and forth, and flown on from any moment.
//
// Samples stay JS objects: {t, rot, onGround, gearDown, flapSet, pos, vel,
// omega, stick, throttle, flaps, gear, speedbrake, canopy, burner, n1, prop, propRate}.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.plane;

type
  TRecorder = class
  public
    buf: Variant;  // JS array of samples
    next: Float;
    constructor Create;
    procedure push(t: Float; p: TPlane);
    procedure clear;
    // [first, last] time kept, or null
    function span: Variant;
    // the moment t, between the samples either side
    function at(t: Float): Variant;
    // fly on from t: what came after is gone
    procedure cut(t: Float);
  end;

  // Watching it (replay.rs Playback): where, how fast, paused, and the moment to go back to on leaving.
  TPlayback = class
  public
    t, speed: Float;
    paused: Boolean;
    resume: Variant;
    constructor Create(rec: TRecorder; aresume: Variant);
    procedure step(rec: TRecorder; dt: Float; plane: TPlane);
  end;

// what is kept of a moment: enough to pose the aircraft and move the camera
function sampleOf(t: Float; p: TPlane): Variant;
procedure applySample(s: Variant; p: TPlane);

implementation

const
  RATE = 20;
  KEEP_S = 1800;

function cp3(const v: TVec): Variant;
begin
  result := Arr([v[0], v[1], v[2]]);
end;

function sampleOf(t: Float; p: TPlane): Variant;
begin
  result := O(['t', t, 'rot', Arr([p.rot[0], p.rot[1], p.rot[2], p.rot[3]]), 'onGround', p.onGround, 'gearDown', p.gearDown, 'flapSet', p.flapSet]);
  result.pos := cp3(p.pos);
  result.vel := cp3(p.vel);
  result.omega := cp3(p.omega);
  result.stick := cp3(p.stick);
  result.throttle := p.throttle;
  result.flaps := p.flaps;
  result.gear := p.gear;
  result.speedbrake := p.speedbrake;
  result.canopy := p.canopy;
  result.burner := p.burner;
  result.n1 := p.n1;
  result.prop := p.prop;
  result.propRate := p.propRate;
end;

function vecOf(v: Variant): TVec;
begin
  result := [];
  for var i := 0 to ArrLen(v) - 1 do result.Add(Float(v[i]));
end;

procedure applySample(s: Variant; p: TPlane);
begin
  p.pos := vecOf(s.pos);
  p.vel := vecOf(s.vel);
  p.omega := vecOf(s.omega);
  p.stick := vecOf(s.stick);
  p.throttle := s.throttle;
  p.flaps := s.flaps;
  p.gear := s.gear;
  p.speedbrake := s.speedbrake;
  p.canopy := s.canopy;
  p.burner := s.burner;
  p.n1 := s.n1;
  p.prop := s.prop;
  p.propRate := s.propRate;
  p.rot := vecOf(s.rot);
  p.onGround := s.onGround;
  p.gearDown := s.gearDown;
  p.flapSet := s.flapSet;
end;

function slerp(const a, b: TVec; k: Float): TVec;
begin
  var d := a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
  var bb: TVec;
  if d < 0 then bb := [-b[0], -b[1], -b[2], -b[3]] else bb := b;
  d := Abs(d);
  var wa := 1 - k;
  var wb := k;
  if d < 0.9995 then
  begin
    var th := ArcCos(d);
    var st := Sin(th);
    wa := Sin((1 - k) * th) / st;
    wb := Sin(k * th) / st;
  end;
  var q: TVec := [];
  for var i := 0 to 3 do q.Add(a[i] * wa + bb[i] * wb);
  var l := hypot4(q[0], q[1], q[2], q[3]);
  result := [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
end;

const
  VEC_KEYS: array [0..3] of String = ['pos', 'vel', 'omega', 'stick'];
  NUM_KEYS: array [0..8] of String = ['throttle', 'flaps', 'gear', 'speedbrake', 'canopy', 'burner', 'n1', 'prop', 'propRate'];

function lerpSample(a, b: Variant; k: Float): Variant;
begin
  var src := a;
  if not (k < 0.5) then src := b;
  var s := ObjAssign(NewObj, src);
  var at: Float := a.t;
  var bt: Float := b.t;
  s.t := at + (bt - at) * k;
  var sr := slerp(vecOf(a.rot), vecOf(b.rot), k);
  s.rot := Arr([sr[0], sr[1], sr[2], sr[3]]);
  for var key in VEC_KEYS do
  begin
    var av := a[key];
    var bv := b[key];
    var r := NewArr;
    for var i := 0 to 2 do
    begin
      var x: Float := av[i];
      var y: Float := bv[i];
      r.push(x + (y - x) * k);
    end;
    s[key] := r;
  end;
  for var key in NUM_KEYS do
  begin
    var x: Float := a[key];
    var y: Float := b[key];
    s[key] := x + (y - x) * k;
  end;
  result := s;
end;

constructor TRecorder.Create;
begin
  buf := NewArr;
  next := 0;
end;

procedure TRecorder.push(t: Float; p: TPlane);
begin
  if t < next then exit;
  var n := ArrLen(buf);
  if n > 0 then
  begin
    var b := buf[n - 1];
    // (a jump, or the clock run back: a new recording)
    var bp := b.pos;
    if (Hypot3(Float(bp[0]) - p.pos[0], Float(bp[1]) - p.pos[1], Float(bp[2]) - p.pos[2]) > 2000) or (t < Float(b.t)) then buf := NewArr;
  end;
  next := t + RT(1) / RATE;
  buf.push(sampleOf(t, p));
  var drop := 0;
  while (drop < ArrLen(buf)) and (Float(buf[drop].t) < t - KEEP_S) do drop := drop + 1;
  if drop > 200 then buf.splice(0, drop);
end;

procedure TRecorder.clear;
begin
  buf := NewArr;
  next := 0;
end;

function TRecorder.span: Variant;
begin
  var n := ArrLen(buf);
  if n < 2 then
  begin
    result := JNull;
    exit;
  end;
  var last: Float := buf[n - 1].t;
  result := Arr([Max(Float(buf[0].t), last - KEEP_S), last]);
end;

function TRecorder.at(t: Float): Variant;
begin
  var B := buf;
  var n := ArrLen(B);
  if n = 0 then
  begin
    result := JNull;
    exit;
  end;
  var lo := 0;
  var hi := n;
  while lo < hi do
  begin
    var mid := (lo + hi) shr 1;
    if Float(B[mid].t) <= t then lo := mid + 1
    else hi := mid;
  end;
  if lo = 0 then
  begin
    result := B[0];
    exit;
  end;
  if lo >= n then
  begin
    result := B[n - 1];
    exit;
  end;
  var a := B[lo - 1];
  var bb := B[lo];
  var at_: Float := a.t;
  var bt: Float := bb.t;
  result := lerpSample(a, bb, Min(Max((t - at_) / Max(bt - at_, 1e-6), 0), 1));
end;

procedure TRecorder.cut(t: Float);
begin
  while (ArrLen(buf) > 0) and (Float(buf[ArrLen(buf) - 1].t) > t) do buf.pop();
  next := 0;
end;

constructor TPlayback.Create(rec: TRecorder; aresume: Variant);
begin
  var sp := rec.span;
  var a: Float := sp[0];
  var b: Float := sp[1];
  t := Max(a, b - 120);
  speed := 1;
  paused := false;
  resume := aresume;
end;

procedure TPlayback.step(rec: TRecorder; dt: Float; plane: TPlane);
begin
  if not paused then t := t + dt * speed;
  var sp := rec.span;
  if not Truthy(sp) then sp := Arr([t, t]);
  if t >= Float(sp[1]) then
  begin
    t := sp[1];
    paused := true;
  end;
  t := Max(t, Float(sp[0]));
  var s := rec.at(t);
  if Truthy(s) then applySample(s, plane);
end;

end.
