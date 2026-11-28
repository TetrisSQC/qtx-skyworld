unit sw.detail.earcut;

// 1:1 port of NativeJS/src/detail/earcut.js
// Polygon triangulation for building footprints and roofs: a port of the
// earcut algorithm (as the Rust version's earcutr crate): ear clipping on a
// doubly linked ring, holes bridged in, then local self-intersections cured
// and the ring split when plain clipping gets stuck.

interface

uses
  qtx.sysutils, sw.js, sw.math;

// data: flat [x0, y0, x1, y1, ...]; holeIndices: vertex index where each hole
// starts. Returns triangle vertex indices.
function earcut(const data: TFloatArray): TIntArray; overload;
function earcut(const data: TFloatArray; const holeIndices: TIntArray; dim: Integer = 2): TIntArray; overload;

implementation

type
  TENode = class
  public
    i: Integer;
    x, y: Float;
    prev, next: TENode;
    steiner: Boolean;
    constructor Create(ai: Integer; ax, ay: Float);
  end;

  TENodeArray = array of TENode;

constructor TENode.Create(ai: Integer; ax, ay: Float);
begin
  i := ai; x := ax; y := ay;
end;

function node(i: Integer; x, y: Float): TENode;
begin
  result := TENode.Create(i, x, y);
end;

function area(p, q, r: TENode): Float;
begin
  result := (q.y - p.y) * (r.x - q.x) - (q.x - p.x) * (r.y - q.y);
end;

function equals(p1, p2: TENode): Boolean;
begin
  result := (p1.x = p2.x) and (p1.y = p2.y);
end;

function sgn(v: Float): Integer;
begin
  if v > 0 then result := 1
  else if v < 0 then result := -1
  else result := 0;
end;

function onSegment(p, q, r: TENode): Boolean;
begin
  result := (q.x <= Max(p.x, r.x)) and (q.x >= Min(p.x, r.x)) and (q.y <= Max(p.y, r.y)) and (q.y >= Min(p.y, r.y));
end;

function intersects(p1, q1, p2, q2: TENode): Boolean;
begin
  var o1 := sgn(area(p1, q1, p2)); var o2 := sgn(area(p1, q1, q2));
  var o3 := sgn(area(p2, q2, p1)); var o4 := sgn(area(p2, q2, q1));
  if (o1 <> o2) and (o3 <> o4) then exit(true);
  if (o1 = 0) and onSegment(p1, p2, q1) then exit(true);
  if (o2 = 0) and onSegment(p1, q2, q1) then exit(true);
  if (o3 = 0) and onSegment(p2, p1, q2) then exit(true);
  if (o4 = 0) and onSegment(p2, q1, q2) then exit(true);
  result := false;
end;

function locallyInside(a, b: TENode): Boolean;
begin
  if area(a.prev, a, a.next) < 0 then
    result := (area(a, b, a.next) >= 0) and (area(a, a.prev, b) >= 0)
  else
    result := (area(a, b, a.prev) < 0) or (area(a, a.next, b) < 0);
end;

function pointInTriangle(ax, ay, bx, by, cx, cy, px, py: Float): Boolean;
begin
  result := ((cx - px) * (ay - py) >= (ax - px) * (cy - py))
        and ((ax - px) * (by - py) >= (bx - px) * (ay - py))
        and ((bx - px) * (cy - py) >= (cx - px) * (by - py));
end;

function sectorContainsSector(m, p: TENode): Boolean;
begin
  result := (area(m.prev, m, p.prev) < 0) and (area(p.next, m, m.next) < 0);
end;

procedure removeNode(p: TENode);
begin
  p.next.prev := p.prev;
  p.prev.next := p.next;
end;

function insertNode(i: Integer; x, y: Float; last: TENode): TENode;
begin
  var p := node(i, x, y);
  if last = nil then
  begin
    p.prev := p;
    p.next := p;
  end else
  begin
    p.next := last.next;
    p.prev := last;
    last.next.prev := p;
    last.next := p;
  end;
  result := p;
end;

function signedArea(const data: TFloatArray; start, &end, dim: Integer): Float;
begin
  var sum: Float := 0;
  var j := &end - dim;
  var i := start;
  while i < &end do
  begin
    sum := sum + (data[j] - data[i]) * (data[i + 1] + data[j + 1]);
    j := i;
    i := i + dim;
  end;
  result := sum;
end;

function linkedList(const data: TFloatArray; start, &end, dim: Integer; clockwise: Boolean): TENode;
begin
  var last: TENode := nil;
  if clockwise = (signedArea(data, start, &end, dim) > 0) then
  begin
    var i := start;
    while i < &end do
    begin
      last := insertNode(i, data[i], data[i + 1], last);
      i := i + dim;
    end;
  end else
  begin
    var i := &end - dim;
    while i >= start do
    begin
      last := insertNode(i, data[i], data[i + 1], last);
      i := i - dim;
    end;
  end;
  if (last <> nil) and equals(last, last.next) then
  begin
    removeNode(last);
    last := last.next;
  end;
  result := last;
end;

function filterPoints(start: TENode; &end: TENode = nil): TENode;
begin
  if start = nil then exit(start);
  if &end = nil then &end := start;
  var p := start;
  var again: Boolean;
  repeat
    again := false;
    if (not p.steiner) and (equals(p, p.next) or (area(p.prev, p, p.next) = 0)) then
    begin
      removeNode(p);
      p := p.prev;
      &end := p;
      if p = p.next then break;
      again := true;
    end else
      p := p.next;
  until not (again or (p <> &end));
  result := &end;
end;

function splitPolygon(a, b: TENode): TENode;
begin
  var a2 := node(a.i, a.x, a.y);
  var b2 := node(b.i, b.x, b.y);
  var an := a.next; var bp := b.prev;
  a.next := b;
  b.prev := a;
  a2.next := an;
  an.prev := a2;
  b2.next := a2;
  a2.prev := b2;
  bp.next := b2;
  b2.prev := bp;
  result := b2;
end;

function intersectsPolygon(a, b: TENode): Boolean;
begin
  var p := a;
  repeat
    if (p.i <> a.i) and (p.next.i <> a.i) and (p.i <> b.i) and (p.next.i <> b.i) and intersects(p, p.next, a, b) then exit(true);
    p := p.next;
  until p = a;
  result := false;
end;

function middleInside(a, b: TENode): Boolean;
begin
  var p := a;
  var inside := false;
  var px := (a.x + b.x) / 2; var py := (a.y + b.y) / 2;
  repeat
    if ((p.y > py) <> (p.next.y > py)) and (p.next.y <> p.y) and (px < ((p.next.x - p.x) * (py - p.y)) / (p.next.y - p.y) + p.x) then
      inside := not inside;
    p := p.next;
  until p = a;
  result := inside;
end;

function isValidDiagonal(a, b: TENode): Boolean;
begin
  result := (a.next.i <> b.i) and (a.prev.i <> b.i) and (not intersectsPolygon(a, b)) and
    ((locallyInside(a, b) and locallyInside(b, a) and middleInside(a, b) and ((area(a.prev, a, b.prev) <> 0) or (area(a, b.prev, b) <> 0))) or
     (equals(a, b) and (area(a.prev, a, a.next) > 0) and (area(b.prev, b, b.next) > 0)));
end;

function isEar(ear: TENode): Boolean;
begin
  var a := ear.prev; var b := ear; var c := ear.next;
  if area(a, b, c) >= 0 then exit(false); // reflex
  var ax := a.x; var bx := b.x; var cx := c.x; var ay := a.y; var by := b.y; var cy := c.y;
  var x0 := Min(ax, Min(bx, cx)); var y0 := Min(ay, Min(by, cy));
  var x1 := Max(ax, Max(bx, cx)); var y1 := Max(ay, Max(by, cy));
  var p := c.next;
  while p <> a do
  begin
    if (p.x >= x0) and (p.x <= x1) and (p.y >= y0) and (p.y <= y1) and pointInTriangle(ax, ay, bx, by, cx, cy, p.x, p.y) and (area(p.prev, p, p.next) >= 0) then
      exit(false);
    p := p.next;
  end;
  result := true;
end;

procedure earcutLinked(ear: TENode; var tris: TIntArray; dim, pass: Integer); forward;

function cureLocalIntersections(start: TENode; var tris: TIntArray; dim: Integer): TENode;
begin
  var p := start;
  repeat
    var a := p.prev; var b := p.next.next;
    if (not equals(a, b)) and intersects(a, p, p.next, b) and locallyInside(a, b) and locallyInside(b, a) then
    begin
      tris.Add(a.i div dim);
      tris.Add(p.i div dim);
      tris.Add(b.i div dim);
      removeNode(p);
      removeNode(p.next);
      p := b;
      start := b;
    end;
    p := p.next;
  until p = start;
  result := filterPoints(p);
end;

procedure splitEarcut(start: TENode; var tris: TIntArray; dim: Integer);
begin
  var a := start;
  repeat
    var b := a.next.next;
    while b <> a.prev do
    begin
      if (a.i <> b.i) and isValidDiagonal(a, b) then
      begin
        var c := splitPolygon(a, b);
        a := filterPoints(a, a.next);
        c := filterPoints(c, c.next);
        earcutLinked(a, tris, dim, 0);
        earcutLinked(c, tris, dim, 0);
        exit;
      end;
      b := b.next;
    end;
    a := a.next;
  until a = start;
end;

procedure earcutLinked(ear: TENode; var tris: TIntArray; dim, pass: Integer);
begin
  if ear = nil then exit;
  var stop := ear;
  var guard := 0;
  while (ear.prev <> ear.next) and (guard < 1000000) do
  begin
    Inc(guard);
    var prev := ear.prev; var next := ear.next;
    if isEar(ear) then
    begin
      tris.Add(prev.i div dim);
      tris.Add(ear.i div dim);
      tris.Add(next.i div dim);
      removeNode(ear);
      ear := next.next;
      stop := next.next;
      continue;
    end;
    ear := next;
    if ear = stop then
    begin
      if pass = 0 then earcutLinked(filterPoints(ear), tris, dim, 1)
      else if pass = 1 then
      begin
        ear := cureLocalIntersections(filterPoints(ear), tris, dim);
        earcutLinked(ear, tris, dim, 2);
      end
      else if pass = 2 then splitEarcut(ear, tris, dim);
      break;
    end;
  end;
end;

function getLeftmost(start: TENode): TENode;
begin
  var p := start; var l := start;
  repeat
    if (p.x < l.x) or ((p.x = l.x) and (p.y < l.y)) then l := p;
    p := p.next;
  until p = start;
  result := l;
end;

function findHoleBridge(hole, outer: TENode): TENode;
begin
  var p := outer;
  var hx := hole.x; var hy := hole.y;
  var qx := -Inf;
  var m: TENode := nil;
  repeat
    if (hy <= p.y) and (hy >= p.next.y) and (p.next.y <> p.y) then
    begin
      var x := p.x + ((hy - p.y) * (p.next.x - p.x)) / (p.next.y - p.y);
      if (x <= hx) and (x > qx) then
      begin
        qx := x;
        if p.x < p.next.x then m := p else m := p.next;
        if x = hx then exit(m);
      end;
    end;
    p := p.next;
  until p = outer;
  if m = nil then exit(nil);
  var stop := m; var mx := m.x; var my := m.y;
  var tanMin := Inf;
  p := m;
  repeat
    var ax, cx: Float;
    if hy < my then begin ax := hx; cx := qx; end else begin ax := qx; cx := hx; end;
    if (hx >= p.x) and (p.x >= mx) and (hx <> p.x) and pointInTriangle(ax, hy, mx, my, cx, hy, p.x, p.y) then
    begin
      var tan := Abs(hy - p.y) / (hx - p.x);
      if locallyInside(p, hole) and ((tan < tanMin) or ((tan = tanMin) and ((p.x > m.x) or ((p.x = m.x) and sectorContainsSector(m, p))))) then
      begin
        m := p;
        tanMin := tan;
      end;
    end;
    p := p.next;
  until p = stop;
  result := m;
end;

function eliminateHole(hole, outer: TENode): TENode;
begin
  var bridge := findHoleBridge(hole, outer);
  if bridge = nil then exit(outer);
  var bridgeReverse := splitPolygon(bridge, hole);
  filterPoints(bridgeReverse, bridgeReverse.next);
  result := filterPoints(bridge, bridge.next);
end;

function eliminateHoles(const data: TFloatArray; const holeIndices: TIntArray; outer: TENode; dim: Integer): TENode;
begin
  var queue: TENodeArray;
  for var i := 0 to holeIndices.Length - 1 do
  begin
    var start := holeIndices[i] * dim;
    var &end: Integer;
    if i < holeIndices.Length - 1 then &end := holeIndices[i + 1] * dim else &end := data.Length;
    var list := linkedList(data, start, &end, dim, false);
    if list = nil then continue;
    if list = list.next then list.steiner := true;
    queue.Add(getLeftmost(list));
  end;
  queue.Sort(function (a, b: TENode): Integer
    begin
      var d := a.x - b.x;
      if d = 0 then d := a.y - b.y;
      result := sgn(d);
    end);
  for var h in queue do outer := eliminateHole(h, outer);
  result := outer;
end;

function earcut(const data: TFloatArray): TIntArray;
begin
  var none: TIntArray;
  result := earcut(data, none, 2);
end;

function earcut(const data: TFloatArray; const holeIndices: TIntArray; dim: Integer = 2): TIntArray;
begin
  var hasHoles := holeIndices.Length > 0;
  var outerLen: Integer;
  if hasHoles then outerLen := holeIndices[0] * dim else outerLen := data.Length;
  var outer := linkedList(data, 0, outerLen, dim, true);
  var tris: TIntArray;
  if (outer = nil) or (outer.next = outer.prev) then exit(tris);
  if hasHoles then outer := eliminateHoles(data, holeIndices, outer, dim);
  earcutLinked(outer, tris, dim, 0);
  result := tris;
end;

end.
