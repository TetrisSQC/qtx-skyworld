unit sw.destruct;

// 1:1 port of NativeJS/src/destruct.js
// Things the aircraft (and its explosion) can break (port of part of
// destruct.rs). Trees topple: one the aircraft hits falls the way it was
// pushed, an inverted pendulum that falls faster the further it leans, and
// comes to rest on its crown, bouncing once or twice. A blast shreds the
// trees close to it and fells the rest in a wave spreading out from the
// centre, the nearest scorched.
//
// Buildings come down as rubble (`TRubble`): a building is cut into blocks
// along its own grain, a storey high: blocks of outer wall round the edge,
// floor slabs inside, the roof on top. Short of the energy it takes to bring
// the whole down (`resistance`), only the part round the impact breaks out,
// and what stood on it follows; past it the whole building crumbles in a
// wave spreading from the impact. Rubble heaps up on a coarse height field.
//
// Pure: positions in the planet frame. Falling trees, blocks and the puffs
// and particles handed back stay JS objects (the renderers read them).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.particles;

const
  // most trees kept lying about (the oldest go first)
  MAX_FALLEN = 3600;
  // most blocks kept (the oldest at rest go first)
  MAX_CHUNKS = 5000;

type
  TDestructRng = class
  public
    s: Integer;
    constructor Create(seed: Integer);
    function f: Float;
    function range(a, b: Float): Float;
  end;

  TFallTrees = class
  public
    rng: TDestructRng;
    list: Variant;
    rumble: Float;
    constructor Create(seed: Integer = 1);
    procedure clear;
    // Fell a tree (treesNear ref: pos, height, crownR, k, id, variant) towards push.
    procedure knock(t: Variant; const push: TVec; power: Float; delay: Float = 0; scorch: Float = 0);
    // A blast at `center`: {shredded, felled}.
    function blast(trees: Variant; const center: TVec; radius, gone: Float): Variant;
    // Move on by dt: the puffs of leaves to show {pos, r, land}.
    function update(dt: Float): Variant;
  end;

  TGroundFn = function(const p: TVec): Variant;

  TRubble = class
  public
    rng: TDestructRng;
    chunks: Variant;
    field: Variant;
    fOrg: Variant;
    rumble: Float;
    fx: TFloatArray;
    constructor Create(seed: Integer = 1);
    procedure clear;
    function _fkey(const p: TVec): String;
    // top of the rubble at a point (altitude above the sphere), or -Infinity
    function pile(const p: TVec): Float;
    procedure _raise(const p: TVec; rad, top: Float);
    // Bring a building down: whether the whole came down, or null.
    function collapse(b: Variant; const impact, vel: TVec; energy: Float; need: Float = 0): Variant;
    // Move on by dt: particles to emit [{pos, vel, opts}].
    function update(dt: Float; ground: TGroundFn): Variant;
  end;

// A tree's packed bits (trees) with its tint darkened by fire (0..1).
function scorchBits(k: Integer; scorch: Float): Integer;
// Impact energy (J) that brings a building of this height and volume down as a whole.
function resistance(height, vol: Float): Float;
// Does a planet-frame point lie over a footprint?
function overFootprint(b: Variant; const p: TVec): Boolean;

implementation

constructor TDestructRng.Create(seed: Integer);
begin
  s := ToU32(seed);
  if s = 0 then s := 1;
end;

function TDestructRng.f: Float;
begin
  var x := s;
  x := x xor (x shl 13);
  x := ToU32(x);
  x := x xor Shr32(x, 17);
  x := x xor (x shl 5);
  s := ToU32(x);
  result := Shr32(s, 8) / 16777216;
end;

function TDestructRng.range(a, b: Float): Float;
begin
  result := a + (b - a) * f;
end;

function scorchBits(k: Integer; scorch: Float): Integer;
begin
  if scorch <= 0 then exit(ToU32(k));
  var f := 1 - 0.75 * scorch;
  var r := Round(MathRound((Shr32(k, 16) and 31) * f));
  var g := Round(MathRound((Shr32(k, 21) and 63) * f));
  var b := Round(MathRound((Shr32(k, 27) and 31) * f));
  result := ToU32((k and $ffff) or (r shl 16) or (g shl 21) or (b shl 27));
end;

{ TFallTrees }

constructor TFallTrees.Create(seed: Integer = 1);
begin
  rng := TDestructRng.Create(ToI32(seed) or 1);
  list := NewArr;
  rumble := 0;
end;

procedure TFallTrees.clear;
begin
  list.length := 0;
end;

procedure TFallTrees.knock(t: Variant; const push: TVec; power: Float; delay: Float = 0; scorch: Float = 0);
begin
  var rg := rng;
  var en := enu(TVec(t.pos));
  var e := en[0]; var n := en[1];
  var dx := push[0] * e[0] + push[1] * e[1] + push[2] * e[2];
  var dy := push[0] * n[0] + push[1] * n[1] + push[2] * n[2];
  var l := Hypot2(dx, dy);
  var ux: Float := 0; var uy: Float := 0;
  if l > 1e-6 then begin ux := dx / l; uy := dy / l; end;
  dx := ux + rg.range(-0.35, 0.35);
  dy := uy + rg.range(-0.35, 0.35);
  l := Hypot2(dx, dy);
  var dir: TVec;
  if l > 1e-6 then dir := [dx / l, dy / l] else dir := [1.0, 0.0];
  // it comes to rest on its crown, not flat on the trunk
  var rest := PI / 2 - ArcTan((JNum(t.crownR) * 0.55) / Max(JNum(t.height), 1)) + rg.range(-0.05, 0.05);
  var o := NewObj;
  o.pos := t.pos.slice();
  o.k := scorchBits(ToI32(t.k), scorch);
  o.id := ToU32(t.id);
  o.variant := t.variant;
  o.dir := dir;
  o.ang := 0;
  o.vel := 0.2 + power * rg.range(0.6, 1.1);
  o.delay := delay;
  o.rest := rest;
  o.height := t.height;
  o.crownR := t.crownR;
  o.started := false;
  o.landed := false;
  o.done := false;
  list.push(o);
  if ArrLen(list) > MAX_FALLEN then list.splice(0, 600);
end;

function TFallTrees.blast(trees: Variant; const center: TVec; radius, gone: Float): Variant;
begin
  var shredded := NewArr; var felled := NewArr;
  var rg := rng;
  for var i := 0 to ArrLen(trees) - 1 do
  begin
    var t := trees[i];
    var tp := TVec(t.pos);
    var d := Hypot3(tp[0] - center[0], tp[1] - center[1], tp[2] - center[2]);
    if d < gone then
    begin
      shredded.push(t);
      continue;
    end;
    var k := 1 - d / radius;
    if (k <= 0) or (rg.f > Pow(k, 0.6) * 1.15) then continue;
    var push: TVec := [tp[0] - center[0], tp[1] - center[1], tp[2] - center[2]];
    knock(t, push, 0.3 + 1.5 * k, d / 70, Min(Max(k * 1.6 - 0.7, 0), 1));
    felled.push(t);
  end;
  result := NewObj;
  result.shredded := shredded;
  result.felled := felled;
end;

function puff(const pos: TVec; r: Variant; land: Boolean): Variant;
begin
  result := NewObj;
  result.pos := pos;
  result.r := r;
  result.land := land;
end;

function TFallTrees.update(dt: Float): Variant;
begin
  var puffs := NewArr;
  rumble := rumble * Exp(-dt * 2);
  for var i := 0 to ArrLen(list) - 1 do
  begin
    var t := list[i];
    if Truthy(t.done) then continue;
    if JNum(t.delay) > 0 then
    begin
      t.delay := JNum(t.delay) - dt;
      continue;
    end;
    var tp := TVec(t.pos);
    var pl := Hypot3(tp[0], tp[1], tp[2]);
    var up: TVec := [tp[0] / pl, tp[1] / pl, tp[2] / pl];
    var height := JNum(t.height); var crownR := JNum(t.crownR);
    if not Truthy(t.started) then
    begin
      t.started := true;
      var h := height * 0.6;
      puffs.push(puff([tp[0] + up[0] * h, tp[1] + up[1] * h, tp[2] + up[2] * h], t.crownR, false));
    end;
    t.vel := JNum(t.vel) + ((RT(1.7) * 9.81) / Max(height * 0.55, 1.5)) * Sin(Max(JNum(t.ang), 0.04)) * dt;
    t.ang := JNum(t.ang) + JNum(t.vel) * dt;
    if JNum(t.ang) >= JNum(t.rest) then
    begin
      t.ang := t.rest;
      if not Truthy(t.landed) then
      begin
        t.landed := true;
        var en := enu(tp);
        var e := en[0]; var n := en[1];
        var s := height * 0.7;
        var d0 := JNum(t.dir[0]); var d1 := JNum(t.dir[1]);
        var tip: TVec := [];
        for var q := 0 to 2 do tip.Add(tp[q] + (e[q] * d0 + n[q] * d1) * s + up[q] * crownR * 0.5);
        puffs.push(puff(tip, t.crownR, true));
        rumble := rumble + 0.15;
      end;
      // the crown gives, so it bounces once or twice before settling
      if JNum(t.vel) > 0.5 then t.vel := -JNum(t.vel) * 0.22
      else
      begin
        t.vel := 0;
        t.done := true;
      end;
    end;
  end;
  result := puffs;
end;

// ---------------------------------------------------------------- buildings

function resistance(height, vol: Float): Float;
begin
  var per: Float;
  if height < 4.5 then per := 5e2 else if height < 12 then per := 6e3 else per := 3e4;
  result := Max(vol, 30) * per;
end;

// inside a ring of [x, y] points (even-odd)
function inRing(r: Variant; x, y: Float): Boolean;
begin
  var c := false;
  var n := ArrLen(r);
  var j := n - 1;
  for var i := 0 to n - 1 do
  begin
    var xi := JNum(r[i][0]); var yi := JNum(r[i][1]); var xj := JNum(r[j][0]); var yj := JNum(r[j][1]);
    if ((yi > y) <> (yj > y)) and (x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) then c := not c;
    j := i;
  end;
  result := c;
end;

function ringArea(r: Variant): Float;
begin
  var n := ArrLen(r);
  var s: Float := 0;
  for var i := 0 to n - 1 do
  begin
    var p := r[i]; var q := r[(i + 1) mod n];
    s := s + JNum(p[0]) * JNum(q[1]) - JNum(q[0]) * JNum(p[1]);
  end;
  result := Abs(s) * 0.5;
end;

// linear colour from sRGB bytes
function lin(c: Variant): TVec;
begin
  result := [];
  for var i := 0 to ArrLen(c) - 1 do result.Add(Pow(JNum(c[i]) / 255, 2.2));
end;

function CELL: Float; begin result := 1.5; end;
function RUBBLE_C: TVec; begin result := [0.32, 0.3, 0.28]; end;
function GRAV: Float; begin result := 9.81; end;

{ TRubble }

constructor TRubble.Create(seed: Integer = 1);
begin
  rng := TDestructRng.Create(ToI32(seed) or 1);
  chunks := NewArr;
  field := NewMap;
  fOrg := JNull;
  rumble := 0;
  fx := [0.0, 0.0];
end;

procedure TRubble.clear;
begin
  chunks.length := 0;
  field.clear();
  fOrg := JNull;
end;

function TRubble._fkey(const p: TVec): String;
begin
  var d := sw.math.sub(p, TVec(fOrg.o));
  result := IntToStr(Floor(dot(d, TVec(fOrg.e)) / CELL)) + ',' + IntToStr(Floor(dot(d, TVec(fOrg.n)) / CELL));
end;

function TRubble.pile(const p: TVec): Float;
begin
  if not Truthy(fOrg) then exit(-Inf);
  result := JNum(Coalesce(field.get(_fkey(p)), -Inf));
end;

procedure TRubble._raise(const p: TVec; rad, top: Float);
begin
  var d := sw.math.sub(p, TVec(fOrg.o));
  var kx := Floor(dot(d, TVec(fOrg.e)) / CELL); var ky := Floor(dot(d, TVec(fOrg.n)) / CELL);
  var n := Ceil(rad / CELL); var r2 := Pow(rad / CELL + 0.5, 2);
  for var dy := -n to n do
    for var dx := -n to n do
    begin
      if dx * dx + dy * dy > r2 then continue;
      var k := IntToStr(kx + dx) + ',' + IntToStr(ky + dy);
      field.set(k, Max(JNum(Coalesce(field.get(k), -Inf)), top));
    end;
end;

function TRubble.collapse(b: Variant; const impact, vel: TVec; energy: Float; need: Float = 0): Variant;
begin
  var rg := rng;
  if ArrLen(b.ring) < 3 then exit(JNull);
  var n0 := ArrLen(b.ring);
  var acc: TVec := [0.0, 0.0, 0.0];
  for var i := 0 to n0 - 1 do acc := add(acc, TVec(b.ring[i]));
  var c0 := scale(acc, 1 / n0);
  var up := normalize(c0);
  var en := enu(c0);
  var e := en[0]; var nn := en[1];
  var base := JNum(b.base);
  var height := Max(JNum(b.top) - base, 2.5);
  // the footprint's middle at its base
  var centre := scale(up, R + base);
  if (not Truthy(fOrg)) or (vlength(sw.math.sub(TVec(fOrg.o), centre)) > 4000) then
  begin
    field.clear();
    fOrg := NewObj;
    fOrg.o := centre; fOrg.e := e; fOrg.n := nn;
  end;
  var to2 := function (p: Variant): Variant
    begin
      var d := sw.math.sub(TVec(p), centre);
      result := Arr([dot(d, e), dot(d, nn)]);
    end;
  var ring := NewArr;
  for var i := 0 to n0 - 1 do ring.push(to2(b.ring[i]));
  if energy < need * resistance(height, Max(ringArea(ring), 4) * height) then exit(JNull);
  // rubble already lying on its roof comes down with it
  for var i := 0 to ArrLen(chunks) - 1 do
  begin
    var c := chunks[i];
    if JNum(c.state) = 2 then
    begin
      var q := to2(c.pos);
      if (dot(sw.math.sub(TVec(c.pos), centre), up) > 1) and inRing(ring, JNum(q[0]), JNum(q[1])) then c.state := 1;
    end;
  end;
  // cut along its own grain: its longest wall
  var nr := ArrLen(ring);
  var ax: TVec := [1.0, 0.0]; var best: Float := 0;
  for var i := 0 to nr - 1 do
  begin
    var d: TVec := [JNum(ring[(i + 1) mod nr][0]) - JNum(ring[i][0]), JNum(ring[(i + 1) mod nr][1]) - JNum(ring[i][1])];
    var l := Hypot2(d[0], d[1]);
    if l > best then
    begin
      best := l;
      ax := [d[0] / l, d[1] / l];
    end;
  end;
  var bx: TVec := [-ax[1], ax[0]];
  var area := Max(ringArea(ring), 4);
  var vol := area * height;
  var per: Float := 0;
  for var i := 0 to nr - 1 do
    per := per + Hypot2(JNum(ring[(i + 1) mod nr][0]) - JNum(ring[i][0]), JNum(ring[(i + 1) mod nr][1]) - JNum(ring[i][1]));
  // a storey or a few per block; small buildings in smaller pieces, a bounded count
  var storey := function (cs: Float): Float
    begin
      if cs < 2.6 then result := Max(cs * 1.4, 1.8) else result := 3.4 * Max(MathRound(cs / 3.4), 1);
    end;
  var budget: Float := 600;
  if height >= 28 then budget := 1400;
  var count := function (cs: Float): Float
    begin
      result := Max(MathRound(height / storey(cs)), 1) * (area / (cs * cs) + per / cs + 1);
    end;
  var cs := Min(Max(CbrtF(vol / (budget * 0.7)), 1.5), 12);
  while (cs < 14) and (count(cs) > budget) do cs := cs * 1.08;
  var nz := Round(Max(MathRound(height / storey(cs)), 1));
  var lh := height / nz;
  // the grid over the footprint, in the grain's frame
  var lo: TVec := [Inf, Inf]; var hi: TVec := [-Inf, -Inf];
  for var i := 0 to nr - 1 do
  begin
    var px := JNum(ring[i][0]); var py := JNum(ring[i][1]);
    var q: TVec := [px * ax[0] + py * ax[1], px * bx[0] + py * bx[1]];
    lo := [Min(lo[0], q[0]), Min(lo[1], q[1])];
    hi := [Max(hi[0], q[0]), Max(hi[1], q[1])];
  end;
  var ni := Max(Ceil((hi[0] - lo[0]) / cs), 1); var nj := Max(Ceil((hi[1] - lo[1]) / cs), 1);
  var csi := (hi[0] - lo[0]) / ni; var csj := (hi[1] - lo[1]) / nj;
  var at2 := function (i, j: Integer): TVec
    begin
      var a := lo[0] + (i + 0.5) * csi; var bb := lo[1] + (j + 0.5) * csj;
      result := [a * ax[0] + bb * bx[0], a * ax[1] + bb * bx[1]];
    end;
  var inside: array of Boolean := [];
  var anyIn := false;
  for var j := 0 to nj - 1 do
    for var i := 0 to ni - 1 do
    begin
      var q := at2(i, j);
      var isI := inRing(ring, q[0], q[1]);
      inside.Add(isI);
      if isI then anyIn := true;
    end;
  // (a footprint too thin for a cell's middle to fall inside it: one row along the grain)
  if not anyIn then for var i := 0 to ni - 1 do inside[(nj div 2) * ni + i] := true;
  var isIn := function (i, j: Integer): Boolean
    begin
      result := (i >= 0) and (j >= 0) and (i < ni) and (j < nj) and inside[j * ni + i];
    end;
  var a3 := add(scale(e, ax[0]), scale(nn, ax[1]));
  var rot := qFromCols(a3, up, cross(a3, up));
  var wall: TVec; var roof: TVec;
  if Truthy(b.wall) then wall := lin(b.wall) else wall := lin(Arr([180, 175, 165]));
  if Truthy(b.roof) then roof := lin(b.roof) else roof := lin(Arr([120, 110, 100]));
  // what hit it, against what brings it down
  var speed := vlength(vel);
  var sev: Float := 0;
  if IsFiniteJS(energy) then sev := energy / resistance(height, vol);
  var whole := sev >= 1;
  var hole := 4 + speed * 0.05;
  var reach: Float;
  if whole then reach := Inf else reach := hole * 0.9 * (1 + 3 * sev);
  var dirv: TVec := [0.0, 0.0, 0.0];
  if speed > 0.1 then dirv := scale(vel, 1 / speed);
  var at3 := function (i, j: Integer; z: Float): TVec
    begin
      var q := at2(i, j);
      result := add(add(centre, add(scale(e, q[0]), scale(nn, q[1]))), scale(up, z));
    end;
  var made := NewArr;
  var columns := NewMap;
  var push := procedure (c: Variant; i, j, k: Integer)
    begin
      c.key := IntToStr(i) + ',' + IntToStr(j);
      c.k := k;
      made.push(c);
      var l := columns.get(c.key);
      if not Truthy(l) then
      begin
        l := NewArr;
        columns.set(c.key, l);
      end;
      l.push(c);
    end;
  var tint := function (const base: TVec; a, bb: Float): TVec
    begin
      result := [];
      for var x in base do result.Add(x * rg.range(a, bb));
    end;
  var chunk := function (const pos, half, col: TVec; mat: Integer): Variant
    begin
      result := NewObj;
      result.pos := pos; result.half := half; result.col := col; result.mat := mat;
    end;
  var tw := Min(Max(cs * 0.08, 0.25), 0.5);
  for var j := 0 to nj - 1 do
    for var i := 0 to ni - 1 do
    begin
      if not isIn(i, j) then continue;
      var edge := (not isIn(i + 1, j)) or (not isIn(i - 1, j)) or (not isIn(i, j + 1)) or (not isIn(i, j - 1));
      for var k := 0 to nz - 1 do
      begin
        var z := (k + 0.5) * lh;
        if edge then
        begin
          // a panel of outer wall, a storey high, along the side that is open
          var si := 0;
          if not isIn(i + 1, j) then si := 1 else if not isIn(i - 1, j) then si := -1;
          var sj := 0;
          if si = 0 then
          begin
            if not isIn(i, j + 1) then sj := 1 else sj := -1;
          end;
          var off: TVec;
          if si <> 0 then off := [si * (csi - tw) * 0.5, 0] else off := [0, sj * (csj - tw) * 0.5];
          var q := at2(i, j);
          var p2: TVec := [q[0] + off[0] * ax[0] + off[1] * bx[0], q[1] + off[0] * ax[1] + off[1] * bx[1]];
          var pos := add(add(centre, add(scale(e, p2[0]), scale(nn, p2[1]))), scale(up, z));
          var half: TVec;
          if si <> 0 then half := [tw * 0.5, lh * 0.5, csj * 0.5] else half := [csi * 0.5, lh * 0.5, tw * 0.5];
          push(chunk(pos, half, tint(wall, 0.85, 1.05), 2), i, j, k);
          // and the floor behind it
          var fc := RUBBLE_C;
          if k = nz - 1 then fc := roof;
          var fpos := at3(i, j, (k + 1) * lh - tw * 0.5);
          push(chunk(fpos, [csi * 0.5, tw * 0.5, csj * 0.5], tint(fc, 0.8, 1.05), 1), i, j, k);
        end else
        begin
          // a floor slab at the top of the storey (the roof on the last)
          var fc := RUBBLE_C;
          if k = nz - 1 then fc := roof;
          var fpos := at3(i, j, (k + 1) * lh - tw * 0.5);
          push(chunk(fpos, [csi * 0.5, tw * 0.5, csj * 0.5], tint(fc, 0.8, 1.05), 1), i, j, k);
        end;
      end;
    end;
  // which go, and when: within reach of the impact, in a wave from it; and what stood on them
  var wave := 14 + speed * 0.1;
  var wk: Float := 0;
  if whole then wk := 0.15;
  for var mi := 0 to ArrLen(made) - 1 do
  begin
    var c := made[mi];
    c.rot := rot;
    c.up := up;
    c.vel := Arr([0, 0, 0]);
    c.omega := Arr([0, 0, 0]);
    c.state := 0;
    c.delay := Inf;
    c.bounces := 0;
    var d := vlength(sw.math.sub(TVec(c.pos), impact));
    c.d := d;
    if d < reach then c.delay := d / wave + rg.range(0, 0.25) + wk;
  end;
  var cols: Variant;
  asm @cols = Array.from((@columns).values()); end;
  for var ci := 0 to ArrLen(cols) - 1 do
  begin
    var l := cols[ci];
    l.sort(lambda (a, bb: Variant): Float => JNum(a.k) - JNum(bb.k));
    var t := Inf;
    for var q := 0 to ArrLen(l) - 1 do
    begin
      var c := l[q];
      // a block goes no later than the one under it (plus a little)
      if t < Inf then c.delay := Min(JNum(c.delay), t + 0.12 + rg.range(0, 0.1));
      t := Min(t, JNum(c.delay));
    end;
  end;
  for var mi := 0 to ArrLen(made) - 1 do
  begin
    var c := made[mi];
    if not IsFiniteJS(c.delay) then continue;
    // near the hole the pieces are flung on the way the aircraft went
    var k := Max(0, 1 - JNum(c.d) / Max(hole * 2, 1));
    var rel := sw.math.sub(TVec(c.pos), centre);
    var outward := normalize(sw.math.sub(rel, scale(up, dot(rel, up))));
    var v1 := scale(vel, 0.35 * k);
    var v2 := scale(outward, rg.range(0.3, 2.5));
    var v3_ := scale(dirv, rg.range(0, 3) * k);
    c.vel := add(add(v1, v2), v3_);
    var o1 := rg.range(-1, 1); var o2 := rg.range(-1, 1); var o3 := rg.range(-1, 1);
    c.omega := scale([o1, o2, o3], 0.4 + 2 * k);
  end;
  for var mi := 0 to ArrLen(made) - 1 do chunks.push(made[mi]);
  if ArrLen(chunks) > MAX_CHUNKS then
  begin
    var drop := ArrLen(chunks) - MAX_CHUNKS;
    var kept := NewArr;
    for var i := 0 to ArrLen(chunks) - 1 do
    begin
      var c := chunks[i];
      if (drop > 0) and (JNum(c.state) = 2) then
      begin
        drop := drop - 1;
        continue;
      end;
      kept.push(c);
    end;
    chunks := kept;
  end;
  if whole then rumble := rumble + 1 else rumble := rumble + 0.4;
  result := whole;
end;

function emitOf(const pos, vel: TVec; opts: Variant): Variant;
begin
  result := NewObj;
  result.pos := pos;
  result.vel := vel;
  result.opts := opts;
end;

function TRubble.update(dt: Float; ground: TGroundFn): Variant;
begin
  var rg := rng;
  var emit := NewArr;
  rumble := rumble * Exp(-dt * 1.5);
  fx[0] := Min(fx[0] + dt * 30, 30);
  fx[1] := Min(fx[1] + dt * 40, 40);
  for var ci := 0 to ArrLen(chunks) - 1 do
  begin
    var c := chunks[ci];
    var state := Round(JNum(c.state));
    if state = 2 then continue;
    var cup := TVec(c.up);
    var half := TVec(c.half);
    if state = 0 then
    begin
      if not IsFiniteJS(c.delay) then continue;
      c.delay := JNum(c.delay) - dt;
      if JNum(c.delay) > 0 then continue;
      c.state := 1;
      // dust blown out of the storey as it gives
      if (JNum(c.mat) = 2) and (fx[0] >= 1) then
      begin
        fx[0] := fx[0] - 1;
        var rel := sw.math.sub(TVec(c.pos), TVec(fOrg.o));
        var outv := normalize(sw.math.sub(rel, scale(cup, dot(rel, cup))));
        var s := Max(half[0], half[1]) * 1.2;
        var a1 := rg.range(3, 9); var a2 := rg.range(-0.5, 1.5);
        var vel := add(scale(outv, a1), scale(cup, a2));
        var o := NewObj;
        o.kind := K_DUST; o.life := rg.range(6, 11); o.s0 := s; o.s1 := s * rg.range(3, 5); o.drag := 0.9; o.buoy := 0.25;
        o.col := Arr([0.42, 0.4, 0.37]); o.alpha := rg.range(0.18, 0.3); o.seed := rg.f;
        emit.push(emitOf(TVec(c.pos), vel, o));
        // and a little glass
        for var g := 0 to 1 do
        begin
          var b1 := rg.range(2, 8); var b2 := rg.range(0, 3);
          var gv := add(scale(outv, b1), scale(cup, b2));
          var go := NewObj;
          go.kind := K_SPARK; go.life := rg.range(1, 2.5); go.s0 := 0.12; go.s1 := 0.08; go.drag := 0.3;
          go.col := Arr([0.6, 0.7, 0.75]); go.alpha := 0.8; go.heat := 0; go.seed := rg.f;
          emit.push(emitOf(TVec(c.pos), gv, go));
        end;
      end;
    end;
    // falling: gravity, a little air, tumbling
    var cv := add(TVec(c.vel), scale(cup, -GRAV * dt));
    cv := scale(cv, Exp(-0.05 * dt));
    c.vel := cv;
    c.pos := add(TVec(c.pos), scale(cv, dt));
    c.rot := qNormalize(qMul(qScaledAxis(scale(TVec(c.omega), dt)), TVec(c.rot)));
    // its lowest point: half its extent along up
    var crot := TVec(c.rot);
    var axs: TVecArray := [qRotate(crot, [1.0, 0.0, 0.0]), qRotate(crot, [0.0, 1.0, 0.0]), qRotate(crot, [0.0, 0.0, 1.0])];
    var sup := Abs(dot(axs[0], cup)) * half[0] + Abs(dot(axs[1], cup)) * half[1] + Abs(dot(axs[2], cup)) * half[2];
    var alt := vlength(TVec(c.pos)) - R;
    var g := ground(TVec(c.pos));
    var floor := Max(JNum(Coalesce(g, -Inf)), pile(TVec(c.pos)));
    if (not IsFiniteJS(floor)) or (alt - sup > floor) then continue;
    // on the ground or the heap: it stops sinking, bounces a little, comes to rest
    c.pos := add(TVec(c.pos), scale(cup, floor - (alt - sup)));
    var vv := TVec(c.vel);
    var vn := dot(vv, cup);
    var vt := sw.math.sub(vv, scale(cup, vn));
    var hard := -vn;
    c.vel := add(scale(vt, 0.45), scale(cup, Max(-vn * 0.15, 0)));
    c.omega := scale(TVec(c.omega), 0.5);
    c.bounces := JNum(c.bounces) + 1;
    if (hard > 3) and (fx[1] >= 1) then
    begin
      fx[1] := fx[1] - 1;
      var s := Max(half[0], half[2]);
      var u1 := rg.range(0.3, 1.5);
      var j1 := rg.range(-1.5, 1.5); var j2 := rg.range(-1.5, 1.5); var j3 := rg.range(-1.5, 1.5);
      var dv := add(scale(cup, u1), [j1, j2, j3]);
      var o := NewObj;
      o.kind := K_DUST; o.life := rg.range(4, 8); o.s0 := s * 0.8; o.s1 := s * rg.range(2.2, 3.6); o.drag := 1.4; o.buoy := 0.5;
      o.col := Arr([0.45, 0.42, 0.38]); o.alpha := rg.range(0.2, 0.35); o.seed := rg.f;
      emit.push(emitOf(TVec(c.pos), dv, o));
      rumble := rumble + 0.02 * Min(hard / 10, 1);
    end;
    if (JNum(c.bounces) >= 3) or (vlength(TVec(c.vel)) < 1.2) then
    begin
      c.state := 2;
      c.vel := Arr([0, 0, 0]);
      c.omega := Arr([0, 0, 0]);
      // it falls over flat, its thinnest side down, and adds to the heap
      var m: Integer;
      if (half[0] <= half[1]) and (half[0] <= half[2]) then m := 0 else if half[1] <= half[2] then m := 1 else m := 2;
      var A := axs[m];
      var s: Float := 1;
      if dot(A, cup) < 0 then s := -1;
      var axis := cross(A, scale(cup, s));
      var sn := vlength(axis);
      if sn > 1e-6 then c.rot := qNormalize(qMul(qScaledAxis(scale(axis, ArcTan2(sn, Abs(dot(A, cup))) / sn)), TVec(c.rot)));
      var th := half[m];
      c.pos := add(TVec(c.pos), scale(cup, floor + th - (vlength(TVec(c.pos)) - R)));
      var others := Inf;
      for var q := 0 to 2 do if q <> m then others := Min(others, half[q]);
      var lie := half[0] + half[1] + half[2] - th - others;
      _raise(TVec(c.pos), lie * 0.45, floor + 2 * th);
    end;
  end;
  result := emit;
end;

function overFootprint(b: Variant; const p: TVec): Boolean;
begin
  var c := TVec(b.ring[0]);
  var en := enu(c);
  var e := en[0]; var n := en[1];
  var to2 := function (q: TVec): Variant
    begin
      var d := sw.math.sub(q, c);
      result := Arr([dot(d, e), dot(d, n)]);
    end;
  var q := to2(p);
  var ring := NewArr;
  for var i := 0 to ArrLen(b.ring) - 1 do ring.push(to2(TVec(b.ring[i])));
  result := inRing(ring, JNum(q[0]), JNum(q[1]));
end;

end.
