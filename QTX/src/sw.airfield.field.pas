unit sw.airfield.field;

// 1:1 port of NativeJS/src/airfield/field.js
// What an airfield is drawn with (port of src/airfield.rs `build`): pavement
// and paint as decals draped over the levelled terrain, the lights, and the
// fixed objects round it (PAPI units, windsocks, floodlight masts, the
// aircraft parked on the stands). Pure: the terrain worker runs it on a Geo
// (sw.airfield.geo buildGeo + sw.airfield.level levelGeo) and hands the
// arrays to the main thread; render/airfield draws them.
//
// The Geo is a JS object (Variant); the result is {verts, idx, lights, props,
// socks} with typed arrays, as in the JS.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.detail.earcut, sw.airfield.geo, sw.airfield.models;

const
  // floats per pavement vertex: pos3, q4, r4, kind, loc2
  AV = 14;
  // floats per light: pos3, intensity, dir3, spread, rgb, kind, fx4
  LV = 16;
  // floats per prop: pos3, mesh, x3, tint r, y3, tint g, z3, tint b
  PV = 16;
  K_RUNWAY = 0; K_TAXI = 1; K_APRON = 2; K_PAINT = 3;

function L_WHITE: TVec;
function L_STROBE: TVec;
function L_GREEN: TVec;
function L_RED: TVec;
function L_BLUE: TVec;
function L_YELLOW: TVec;
function L_FLOOD: TVec;
// Where the paint starts and stops near a threshold (must match render/airfield rwy_marks).
function markLayout(r: Variant): TFloatArray;
// Build an airfield's drawing data from its Geo: opts.parked (share of stands taken, 0.6).
function buildField(g: Variant): Variant; overload;
function buildField(g, opts: Variant): Variant; overload;

implementation

function L_WHITE: TVec; begin result := [255.0, 232, 190]; end;
function L_STROBE: TVec; begin result := [230.0, 238, 255]; end;
function L_GREEN: TVec; begin result := [30.0, 255, 110]; end;
function L_RED: TVec; begin result := [255.0, 28, 20]; end;
function L_BLUE: TVec; begin result := [40.0, 80, 255]; end;
function L_YELLOW: TVec; begin result := [255.0, 180, 40]; end;
function L_FLOOD: TVec; begin result := [255.0, 226, 180]; end;
function STEADY: TVec; begin result := [0.0, 0, 255, 0]; end;
function DAY: TVec; begin result := [0.0, 0, 255, 1]; end;
function LIFT: Float; begin result := 0.06; end;
const CELL = 120;

function fadd(const a, b: TVec): TVec; begin result := [a[0] + b[0], a[1] + b[1]]; end;
function fsub(const a, b: TVec): TVec; begin result := [a[0] - b[0], a[1] - b[1]]; end;
function fmul(const a: TVec; k: Float): TVec; begin result := [a[0] * k, a[1] * k]; end;
function fdot(const a, b: TVec): Float; begin result := a[0] * b[0] + a[1] * b[1]; end;
function flen(const a: TVec): Float; begin result := Hypot2(a[0], a[1]); end;
function fnorm(const a: TVec): TVec;
begin
  var l := flen(a);
  if l > 1e-9 then result := [a[0] / l, a[1] / l] else result := [0.0, 0.0];
end;
function fract(x: Float): Float; begin result := x - MathFloor(x); end;

var
  FGlyphs: Variant;

// Strokes of the runway numerals and letters on a grid 2 wide and 6 tall (a data table).
function GLYPHS: Variant;
begin
  if IsUndef(FGlyphs) then
    asm
      @FGlyphs = {
        0: [[[0.5, 0], [1.5, 0], [2, 0.6], [2, 5.4], [1.5, 6], [0.5, 6], [0, 5.4], [0, 0.6], [0.5, 0]]],
        1: [[[1, 0], [1, 6], [0.35, 5.1]]],
        2: [[[0, 5.3], [0.5, 6], [1.5, 6], [2, 5.3], [2, 3.9], [0, 1.1], [0, 0], [2, 0]]],
        3: [[[0, 6], [2, 6], [0.8, 3.6], [1.5, 3.6], [2, 3], [2, 0.6], [1.5, 0], [0.5, 0], [0, 0.6]]],
        4: [[[1.55, 0], [1.55, 6], [0, 1.9], [2, 1.9]]],
        5: [[[2, 6], [0, 6], [0, 3.5], [1.5, 3.5], [2, 2.9], [2, 0.6], [1.5, 0], [0.5, 0], [0, 0.6]]],
        6: [[[2, 5.4], [1.5, 6], [0.5, 6], [0, 5.4], [0, 0.6], [0.5, 0], [1.5, 0], [2, 0.6], [2, 2.8], [1.5, 3.4], [0, 3.4]]],
        7: [[[0, 6], [2, 6], [0.6, 0]]],
        8: [[[0.5, 3.2], [0, 2.7], [0, 0.6], [0.5, 0], [1.5, 0], [2, 0.6], [2, 2.7], [1.5, 3.2], [0.5, 3.2], [0, 3.7], [0, 5.4], [0.5, 6], [1.5, 6], [2, 5.4], [2, 3.7], [1.5, 3.2]]],
        9: [[[0, 0.6], [0.5, 0], [1.5, 0], [2, 0.6], [2, 5.4], [1.5, 6], [0.5, 6], [0, 5.4], [0, 3.2], [0.5, 2.6], [2, 2.6]]],
        L: [[[0, 6], [0, 0], [2, 0]]],
        C: [[[2, 5.4], [1.5, 6], [0.5, 6], [0, 5.4], [0, 0.6], [0.5, 0], [1.5, 0], [2, 0.6]]],
        R: [[[0, 0], [0, 6], [1.5, 6], [2, 5.4], [2, 3.7], [1.5, 3.1], [0, 3.1]], [[1, 3.1], [2, 0]]],
        H: [[[0, 0], [0, 6]], [[2, 0], [2, 6]], [[0, 3], [2, 3]]],
      };
    end;
  result := FGlyphs;
end;

function markLayout(r: Variant): TFloatArray;
begin
  var ks := markScale(r);
  var k0: Float := 0; var k1: Float := 0;
  var cls := JNum(r.cls);
  if cls >= 1 then begin k0 := 6 * ks; k1 := 51 * ks; end;
  var yl: Float;
  if cls >= 1 then yl := k1 + 12 * ks else yl := 6 * ks;
  var yn := yl;
  if hasLetter(r) then yn := yl + 24 * ks;
  result := [k0, k1, yl, yn, yn + 18 * ks, yn + 30 * ks];
end;

type
  TFieldBuilder = class
  public
    g: Variant;
    v: TFloatArray;
    idx: TIntArray;
    lightsA: TFloatArray;
    propsA: TFloatArray;
    socks: Variant;
    cells: Variant;
    boxes: TVecArrays;
    constructor Create(ag: Variant);
    function h(const p: TVec): Float;
    function rel(const p: TVec; lift: Float): TVec;
    function vert(const p: TVec; lift: Float; const q, r: TVec; kind: Integer): Integer;
    procedure quad(a, b, c, d: Integer);
    procedure ribbon(pts: Variant; half: Float; strips: Integer; step, lift: Float; kind: Integer; const r: TVec; qw: Float);
    procedure bar(const a, b: TVec; w: Float; col, pattern: Integer; caps: Boolean);
    function paved(const p: TVec; margin: Float): Boolean; overload;
    function paved(const p: TVec; margin: Float; const skip: TVecArray): Boolean; overload;
    procedure light(const p: TVec; lift, inten: Float; const col: TVec; kind: Integer; const dir: TVec; spread: Float; const fx: TVec);
    procedure prop(mesh: Integer; const p: TVec; lift: Float; const fwd, scale, tint: TVec);
  end;

constructor TFieldBuilder.Create(ag: Variant);
begin
  g := ag;
  v := [];
  idx := [];
  lightsA := [];
  propsA := [];
  socks := NewArr;
  cells := NewMap;
  boxes := [];
end;

function TFieldBuilder.h(const p: TVec): Float;
begin
  result := gH(g, p);
end;

function TFieldBuilder.rel(const p: TVec; lift: Float): TVec;
begin
  result := gRel(g, p, lift);
end;

function TFieldBuilder.vert(const p: TVec; lift: Float; const q, r: TVec; kind: Integer): Integer;
begin
  var w := rel(p, lift);
  v.Add(w[0]); v.Add(w[1]); v.Add(w[2]);
  v.Add(q[0]); v.Add(q[1]); v.Add(q[2]); v.Add(q[3]);
  v.Add(r[0]); v.Add(r[1]); v.Add(r[2]); v.Add(r[3]);
  v.Add(kind); v.Add(p[0]); v.Add(p[1]);
  result := v.Length div AV - 1;
end;

procedure TFieldBuilder.quad(a, b, c, d: Integer);
begin
  idx.Add(a); idx.Add(b); idx.Add(c); idx.Add(a); idx.Add(c); idx.Add(d);
end;

procedure TFieldBuilder.ribbon(pts: Variant; half: Float; strips: Integer; step, lift: Float; kind: Integer; const r: TVec; qw: Float);
begin
  var line: TVecArray := [TVec(pts[0])];
  for var i := 0 to ArrLen(pts) - 2 do
  begin
    var a := TVec(pts[i]); var b := TVec(pts[i + 1]);
    var n := Max(Ceil(flen(fsub(b, a)) / step), 1);
    for var k := 1 to n do
    begin
      var p := fadd(a, fmul(fsub(b, a), k / n));
      if flen(fsub(p, line[line.Length - 1])) >= 0.05 then line.Add(p);
    end;
  end;
  if line.Length < 2 then exit;
  var along: Float := 0;
  var prev := -1;
  for var k := 0 to line.Length - 1 do
  begin
    var d0: TVec := [0.0, 0.0];
    if k > 0 then d0 := fnorm(fsub(line[k], line[k - 1]));
    var d1: TVec := [0.0, 0.0];
    if k + 1 < line.Length then d1 := fnorm(fsub(line[k + 1], line[k]));
    var d := fnorm(fadd(d0, d1));
    var dd := d1;
    if (d1[0] = 0) and (d1[1] = 0) then dd := d0;
    var cosh := Max(fdot(d, dd), 0.5);
    var side := fmul(rightOf(d), 1 / cosh);
    if k > 0 then along := along + flen(fsub(line[k], line[k - 1]));
    var first := v.Length div AV;
    for var s := 0 to strips do
    begin
      var x := ((s / strips) * 2 - 1) * half;
      vert(fadd(line[k], fmul(side, x)), lift, [x, along, half, qw], r, kind);
    end;
    if prev >= 0 then
      for var s := 0 to strips - 1 do quad(prev + s, prev + s + 1, first + s + 1, first + s);
    prev := first;
  end;
end;

procedure TFieldBuilder.bar(const a, b: TVec; w: Float; col, pattern: Integer; caps: Boolean);
begin
  var L := flen(fsub(b, a));
  if L < 1e-3 then exit;
  var d := fmul(fsub(b, a), 1 / L);
  var side := fmul(rightOf(d), w * 0.5);
  var ext: Float := 0;
  if caps then ext := w * 0.5;
  var total := L + 2 * ext;
  var n := Max(Ceil(total / 14), 1);
  var prev := -1;
  for var k := 0 to n do
  begin
    var u := (total * k) / n;
    var p := fadd(a, fmul(d, u - ext));
    var i0 := vert(fsub(p, side), LIFT + 0.02, [u, 0, total, w], [col, pattern, 0, 0], K_PAINT);
    vert(fadd(p, side), LIFT + 0.02, [u, w, total, w], [col, pattern, 0, 0], K_PAINT);
    if prev >= 0 then quad(prev, prev + 1, i0 + 1, i0);
    prev := i0;
  end;
end;

function TFieldBuilder.paved(const p: TVec; margin: Float): Boolean;
begin
  result := paved(p, margin, []);
end;

function TFieldBuilder.paved(const p: TVec; margin: Float; const skip: TVecArray): Boolean;
begin
  if not IsNullish(onRunway(g, p, margin)) then exit(true);
  var cx := Floor(p[0] / CELL); var cy := Floor(p[1] / CELL);
  for var dy := -1 to 1 do
    for var dx := -1 to 1 do
    begin
      var l := cells.get(IntToStr(cx + dx) + ',' + IntToStr(cy + dy));
      if not Truthy(l) then continue;
      for var i := 0 to ArrLen(l) - 1 do
      begin
        var a := TVec(l[i][0]); var b := TVec(l[i][1]); var half := JNum(l[i][2]);
        if (skip.Length > 0) and (flen(fsub(skip[0], a)) < 0.01) and (flen(fsub(skip[1], b)) < 0.01) then continue;
        var d := fsub(b, a);
        var t := Max(0, Min(1, fdot(fsub(p, a), d) / Max(fdot(d, d), 1e-6)));
        if flen(fsub(fadd(a, fmul(d, t)), p)) < half + margin then exit(true);
      end;
    end;
  for var i := 0 to ArrLen(g.aprons) - 1 do
  begin
    var bb := boxes[i];
    if (p[0] >= bb[0][0]) and (p[1] >= bb[0][1]) and (p[0] <= bb[1][0]) and (p[1] <= bb[1][1]) and inPoly(p, g.aprons[i]) then exit(true);
  end;
  result := false;
end;

procedure TFieldBuilder.light(const p: TVec; lift, inten: Float; const col: TVec; kind: Integer; const dir: TVec; spread: Float; const fx: TVec);
begin
  var d: TVec := [0.0, 0.0, 0.0];
  if (dir[0] <> 0) or (dir[1] <> 0) or (dir[2] <> 0) then
  begin
    d := gDir3(g, dir);
    var l := Hypot3(d[0], d[1], d[2]);
    d := [d[0] / l, d[1] / l, d[2] / l];
  end;
  var w := rel(p, lift);
  var vals: TFloatArray := [w[0], w[1], w[2], inten, d[0], d[1], d[2], spread, col[0] / 255, col[1] / 255, col[2] / 255, kind, fx[0], fx[1], fx[2], fx[3]];
  for var x in vals do lightsA.Add(x);
end;

procedure TFieldBuilder.prop(mesh: Integer; const p: TVec; lift: Float; const fwd, scale, tint: TVec);
begin
  var f := gDir3(g, [fwd[0], fwd[1], 0]);
  var up := gDir3(g, [0.0, 0.0, 1.0]);
  var right: TVec := [f[1] * up[2] - f[2] * up[1], f[2] * up[0] - f[0] * up[2], f[0] * up[1] - f[1] * up[0]];
  var w := rel(p, lift);
  var vals: TFloatArray := [w[0], w[1], w[2], mesh,
    right[0] * scale[0], right[1] * scale[0], right[2] * scale[0], tint[0],
    up[0] * scale[1], up[1] * scale[1], up[2] * scale[1], tint[1],
    -f[0] * scale[2], -f[1] * scale[2], -f[2] * scale[2], tint[2]];
  for var x in vals do propsA.Add(x);
end;

procedure lights(b: TFieldBuilder; litField: Boolean); forward;
procedure furniture(b: TFieldBuilder); forward;
procedure parked(b: TFieldBuilder; share: Float); forward;

function b01(v: Variant): Float; begin if Truthy(v) then result := 1 else result := 0; end;

function buildField(g: Variant): Variant;
begin
  result := buildField(g, NewObj);
end;

function buildField(g, opts: Variant): Variant;
begin
  var b := TFieldBuilder.Create(g);
  var kind := Round(JNum(g.kind));
  for var ti := 0 to ArrLen(g.taxiways) - 1 do
  begin
    var pts := g.taxiways[ti][0]; var w := JNum(g.taxiways[ti][1]);
    for var i := 0 to ArrLen(pts) - 2 do
    begin
      var s0 := TVec(pts[i]); var s1 := TVec(pts[i + 1]);
      var lo: TVec := [Min(s0[0], s1[0]) - w, Min(s0[1], s1[1]) - w];
      var hi: TVec := [Max(s0[0], s1[0]) + w, Max(s0[1], s1[1]) + w];
      for var cy := Floor(lo[1] / CELL) to Floor(hi[1] / CELL) do
        for var cx := Floor(lo[0] / CELL) to Floor(hi[0] / CELL) do
        begin
          var k := IntToStr(cx) + ',' + IntToStr(cy);
          var l := b.cells.get(k);
          if not Truthy(l) then
          begin
            l := NewArr;
            b.cells.set(k, l);
          end;
          l.push(Arr([s0, s1, w * 0.5]));
        end;
    end;
  end;
  for var ai := 0 to ArrLen(g.aprons) - 1 do
  begin
    var lo: TVec := [Inf, Inf]; var hi: TVec := [-Inf, -Inf];
    var r0 := g.aprons[ai][0];
    for var k := 0 to ArrLen(r0) - 1 do
    begin
      var p := TVec(r0[k]);
      lo := [Min(lo[0], p[0]), Min(lo[1], p[1])];
      hi := [Max(hi[0], p[0]), Max(hi[1], p[1])];
    end;
    var bx: TVecArray := [lo, hi];
    b.boxes.Add(bx);
  end;
  var concreteField := false; var anyPavedR := false; var anyLit := false;
  for var ri := 0 to ArrLen(g.runways) - 1 do
  begin
    var r := g.runways[ri];
    if Truthy(r.paved) and Truthy(r.concrete) then concreteField := true;
    if Truthy(r.paved) then anyPavedR := true;
    if Truthy(r.lighted) then anyLit := true;
  end;
  var concreteApron := concreteField or (kind = 2);
  var litField := (kind >= 1) or anyLit;
  var flood: Float := 0;
  if kind >= 1 then flood := 1;
  var cf: Float := 0;
  if concreteField then cf := 1;
  var ca: Float := 0;
  if concreteApron then ca := 1;

  // ---- aprons: slabs laid along each apron's longest side
  if anyPavedR then
    for var ai := 0 to ArrLen(g.aprons) - 1 do
    begin
      var a := g.aprons[ai];
      var r0 := a[0]; var nr := ArrLen(r0);
      var best: Float := 0; var axis: TVec := [1.0, 0.0];
      for var i := 0 to nr - 1 do
      begin
        var d := fsub(TVec(r0[(i + 1) mod nr]), TVec(r0[i]));
        if flen(d) > best then
        begin
          best := flen(d);
          axis := fmul(d, 1 / best);
        end;
      end;
      var side := rightOf(axis);
      var flat: TFloatArray := []; var holes: TIntArray := []; var pts: TVecArray := [];
      for var k := 0 to ArrLen(a) - 1 do
      begin
        if k > 0 then holes.Add(pts.Length);
        var ring := a[k];
        for var q := 0 to ArrLen(ring) - 1 do
        begin
          var p := TVec(ring[q]);
          flat.Add(p[0]); flat.Add(p[1]);
          pts.Add(p);
        end;
      end;
      var tris: TIntArray;
      var okE := true;
      try
        tris := earcut(flat, holes, 2);
      except
        okE := false;
      end;
      if not okE then continue;
      var seed := fract(ai * 0.377);
      var stack := NewArr;
      var i := 0;
      while i + 2 < tris.Length do
      begin
        stack.push(Arr([pts[tris[i]], pts[tris[i + 1]], pts[tris[i + 2]]]));
        i := i + 3;
      end;
      var guard := 0;
      while ArrLen(stack) > 0 do
      begin
        var t := stack.pop();
        guard := guard + 1;
        var t0 := TVec(t[0]); var t1 := TVec(t[1]); var t2 := TVec(t[2]);
        var l: TFloatArray := [flen(fsub(t1, t0)), flen(fsub(t2, t1)), flen(fsub(t0, t2))];
        var k: Integer;
        if (l[0] >= l[1]) and (l[0] >= l[2]) then k := 0 else if l[1] >= l[2] then k := 1 else k := 2;
        if (l[k] > 36) and (guard < 60000) then
        begin
          var p := TVec(t[k]); var q := TVec(t[(k + 1) mod 3]); var o := TVec(t[(k + 2) mod 3]);
          var mid := fmul(fadd(p, q), 0.5);
          stack.push(Arr([p, mid, o]));
          stack.push(Arr([mid, q, o]));
          continue;
        end;
        for var j := 0 to 2 do
        begin
          var p := TVec(t[j]);
          b.idx.Add(b.vert(p, LIFT - 0.03, [fdot(p, axis), fdot(p, side), flood, seed], [ca, 0, 0, 0], K_APRON));
        end;
      end;
    end;
  // ---- taxiways, then runways over them, then the paint over both
  if anyPavedR then
  begin
    for var ti := 0 to ArrLen(g.taxiways) - 1 do
      b.ribbon(g.taxiways[ti][0], JNum(g.taxiways[ti][1]) * 0.5, 2, 12, LIFT - 0.02, K_TAXI, [cf, 0, 0, fract(ti * 0.137)], 0);
    // rounded joins where taxiways meet or end
    var tw := taxiWidth(kind);
    var gr := g.graph;
    for var ni := 0 to ArrLen(gr.nodes) - 1 do
    begin
      var nd := gr.nodes[ni];
      var ndp := TVec(nd.p);
      var ne := ArrLen(nd.edges);
      var taxi := 0;
      for var k := 0 to ne - 1 do if IsNullish(gr.edges[nd.edges[k]].rwy) then taxi := taxi + 1;
      if (taxi = 0) or ((taxi = 2) and (ne = 2)) or not IsNullish(onRunway(g, ndp, tw * 0.3)) then continue;
      var rk: Float := 0.5;
      if ne >= 3 then rk := 0.62;
      var rad := tw * rk;
      var c := b.vert(ndp, LIFT - 0.025, [0, 0, rad, 0], [cf, 1, 0, 0], K_TAXI);
      var n := 16;
      for var k := 0 to n do
      begin
        var a := (k / n) * PI * 2;
        var i := b.vert(fadd(ndp, [Cos(a) * rad, Sin(a) * rad]), LIFT - 0.025, [rad, 0, rad, 0], [cf, 1, 0, 0], K_TAXI);
        if k > 0 then
        begin
          b.idx.Add(c); b.idx.Add(i - 1); b.idx.Add(i);
        end;
      end;
    end;
  end;
  for var ri := 0 to ArrLen(g.runways) - 1 do
  begin
    var r := g.runways[ri];
    if not Truthy(r.paved) then continue;
    var lk: Float := 0;
    if hasLetter(r) then lk := 8;
    var flags := JNum(r.cls) + b01(r.concrete) * 4 + lk;
    b.ribbon(Arr([r.a, r.b]), JNum(r.width) * 0.5, 4, 10, LIFT, K_RUNWAY, [JNum(r.thr[0]), JNum(r.thr[1]), flags, fract(ri * 0.31 + 0.1)], JNum(r.len));
  end;
  if anyPavedR then
    // yellow centrelines, stopping at the runway edge
    for var ti := 0 to ArrLen(g.taxiways) - 1 do
    begin
      var pts := g.taxiways[ti][0];
      var hasRun := false; var run: TVec := [];
      var last := TVec(pts[0]);
      for var i := 0 to ArrLen(pts) - 2 do
      begin
        var a := TVec(pts[i]); var c := TVec(pts[i + 1]);
        var n := Max(Ceil(flen(fsub(c, a)) / 4), 1);
        for var k := 0 to n do
        begin
          var p := fadd(a, fmul(fsub(c, a), k / n));
          var on := IsNullish(onRunway(g, p, 1));
          if (not hasRun) and on then
          begin
            hasRun := true;
            run := p;
          end else if hasRun and not on then
          begin
            b.bar(run, last, 0.16, 1, 0, false);
            hasRun := false;
          end else if hasRun and on and (flen(fsub(p, run)) > 24) then
          begin
            b.bar(run, p, 0.16, 1, 0, true);
            run := p;
          end;
          last := p;
        end;
      end;
      if hasRun then b.bar(run, last, 0.16, 1, 0, true);
    end;
  // runway numbers and letters
  var glyphs := GLYPHS;
  for var ri := 0 to ArrLen(g.runways) - 1 do
  begin
    var r := g.runways[ri];
    if not Truthy(r.paved) then continue;
    var ks := markScale(r);
    var lay := markLayout(r);
    for var e := 0 to 1 do
    begin
      var te := rwEnd(r, e);
      var thr := te[0]; var dir := te[1];
      var right := rightOf(dir);
      var id := JStr(OrElse(r.ident[e], ''));
      var digits: TStrArray := [];
      for var ci := 1 to id.Length do if (id[ci] >= '0') and (id[ci] <= '9') then digits.Add(id[ci]);
      var lc := '';
      if id.Length > 1 then lc := id[id.Length];
      var letter := '';
      if (lc <> '') and ((lc = 'L') or (lc = 'R') or (lc = 'C')) then letter := lc;
      var u := 3 * ks;
      var draw := procedure (const chars: TStrArray; base: Float)
        begin
          var total := chars.Length * 2 * u + (chars.Length - 1) * 1.5 * u;
          for var k := 0 to chars.Length - 1 do
          begin
            var x0 := -total * 0.5 + k * 3.5 * u;
            var strokes := glyphs[chars[k]];
            if not Truthy(strokes) then continue;
            for var si := 0 to ArrLen(strokes) - 1 do
            begin
              var stroke := strokes[si];
              for var s := 0 to ArrLen(stroke) - 2 do
              begin
                var q0 := TVec(stroke[s]); var q1 := TVec(stroke[s + 1]);
                var P0 := fadd(fadd(thr, fmul(dir, base + q0[1] * u)), fmul(right, x0 + q0[0] * u));
                var P1 := fadd(fadd(thr, fmul(dir, base + q1[1] * u)), fmul(right, x0 + q1[0] * u));
                b.bar(P0, P1, 0.5 * u, 0, 0, true);
              end;
            end;
          end;
        end;
      if letter <> '' then draw([letter], lay[2]);
      if digits.Length > 0 then draw(digits, lay[3]);
    end;
  end;
  // holding positions: two solid and two broken yellow lines on black
  for var hi := 0 to ArrLen(g.holds) - 1 do
  begin
    var h := g.holds[hi];
    var hp := TVec(h.p);
    var side := fmul(rightOf(TVec(h.dir)), JNum(h.half));
    b.bar(fsub(hp, side), fadd(hp, side), 3.3, 3, 0, false);
    b.bar(fsub(hp, side), fadd(hp, side), 2.1, 1, 1, false);
  end;
  if anyPavedR then
    for var si := 0 to ArrLen(g.stands) - 1 do
    begin
      var s := g.stands[si];
      if not Truthy(s.terminal) then continue;
      var sp := TVec(s.pos);
      var side := fmul(rightOf(TVec(s.dir)), 3);
      b.bar(fsub(sp, side), fadd(sp, side), 0.3, 1, 0, false);
    end;
  // helipads: a circle and an H
  for var hi := 0 to ArrLen(g.helipads) - 1 do
  begin
    var c := TVec(g.helipads[hi][0]); var rad := JNum(g.helipads[hi][1]);
    var r := Min(rad, 12) * 0.8;
    for var k := 0 to 23 do
    begin
      var a0 := (k / 24) * PI * 2; var a1 := ((k + 1) / 24) * PI * 2;
      b.bar(fadd(c, [Cos(a0) * r, Sin(a0) * r]), fadd(c, [Cos(a1) * r, Sin(a1) * r]), 0.4, 0, 0, true);
    end;
    var u := r * 0.16;
    var hs := glyphs.H;
    for var si := 0 to ArrLen(hs) - 1 do
    begin
      var q0 := TVec(hs[si][0]); var q1 := TVec(hs[si][1]);
      var P0 := fadd(c, [(q0[0] - 1) * u * 1.6, (q0[1] - 3) * u]);
      var P1 := fadd(c, [(q1[0] - 1) * u * 1.6, (q1[1] - 3) * u]);
      b.bar(P0, P1, 0.5 * u, 0, 0, true);
    end;
  end;
  lights(b, litField);
  furniture(b);
  parked(b, JNum(Coalesce(opts.parked, 0.6)));
  result := NewObj;
  result.verts := F32(Variant(b.v));
  result.idx := U32(Variant(b.idx));
  result.lights := F32(Variant(b.lightsA));
  result.props := F32(Variant(b.propsA));
  result.socks := b.socks;
end;

function d3z(const d: TVec; z: Float = 0): TVec; begin result := [d[0], d[1], z]; end;

procedure lights(b: TFieldBuilder; litField: Boolean);
begin
  var g := b.g;
  var kind := Round(JNum(g.kind));
  for var ri := 0 to ArrLen(g.runways) - 1 do
  begin
    var r := g.runways[ri];
    if not Truthy(r.lighted) then continue;
    var rdir := TVec(r.dir); var ra := TVec(r.a); var rb := TVec(r.b);
    var rlen := JNum(r.len); var cls := JNum(r.cls);
    var right := rightOf(rdir);
    var half := JNum(r.width) * 0.5;
    // edge lights every 60 m; over the last 600 m yellow toward that end
    var n := Max(Round(MathRound(rlen / 60)), 2);
    var caution: Float := 0;
    if cls >= 1 then caution := Min(600, rlen * 0.33);
    for var k := 0 to n do
    begin
      var s := (rlen * k) / n;
      for var sx in [-1.0, 1.0] do
      begin
        var p := fadd(fadd(ra, fmul(rdir, s)), fmul(right, sx * (half + 2)));
        if (s < caution) or (rlen - s < caution) then
        begin
          var towardB := rlen - s < caution;
          var dk: Float := -1;
          if towardB then dk := 1;
          var d := fmul(rdir, dk);
          b.light(p, 0.45, 26, L_YELLOW, 0, d3z(fmul(d, -1)), -0.2, DAY);
          b.light(p, 0.45, 26, L_WHITE, 0, d3z(d), -0.2, DAY);
        end else b.light(p, 0.45, 26, L_WHITE, 0, [0.0, 0.0, 0.0], 0, DAY);
      end;
    end;
    for var e := 0 to 1 do
    begin
      var te := rwEnd(r, e);
      var thr := te[0]; var dir := te[1];
      var rt := rightOf(dir);
      var en := ra;
      if e = 1 then en := rb;
      // green across the threshold for arrivals, red across the end
      var nt := Max(6, Min(18, Floor(JNum(r.width) / 3)));
      for var k := 0 to nt - 1 do
      begin
        var x := ((k / (nt - 1)) * 2 - 1) * half;
        b.light(fsub(fadd(thr, fmul(rt, x)), dir), 0.25, 36, L_GREEN, 0, [-dir[0], -dir[1], 0.06], 0.1, DAY);
        b.light(fsub(fadd(en, fmul(rt, x)), fmul(dir, 2)), 0.25, 30, L_RED, 0, [dir[0], dir[1], 0.06], 0.1, DAY);
      end;
      if not Truthy(r.paved) then continue;
      // PAPI: four units left of the runway beside the aiming point
      var ap: Float;
      if rlen >= 2400 then ap := 400 else if rlen >= 1200 then ap := 300 else ap := Max(rlen * 0.22, 120);
      for var k := 0 to 3 do
      begin
        var p := fsub(fadd(thr, fmul(dir, ap)), fmul(rt, half + 15 + 9 * k));
        var angle := ((3.5 - 0.333 * k) * PI) / 180;
        b.light(p, 0.65, 150, L_WHITE, 1, [-dir[0], -dir[1], 0], angle, DAY);
        b.prop(M_PAPI, p, 0, fmul(dir, -1), [1.0, 1, 1], [1.0, 1, 1]);
      end;
      var thrH := b.h(thr);
      var lift := function (const p: TVec; d: Float): Float
        begin
          result := Max(thrH + 0.4 - 0.004 * d - b.h(p), 0.5);
        end;
      if cls >= 2 then
      begin
        // approach lights out to 420 m, a wide bar at 300 m, the rabbit from 900 m
        for var k := 1 to 14 do
        begin
          var d := 30 * k;
          var c := fsub(thr, fmul(dir, d));
          for var x in [-1.5, 0, 1.5] do b.light(fadd(c, fmul(rt, x)), lift(c, d), 70, L_WHITE, 0, [-dir[0], -dir[1], 0.1], 0.2, DAY);
          if k = 10 then
            for var x in [-13.5, -10.5, -7.5, -4.5, 4.5, 7.5, 10.5, 13.5] do b.light(fadd(c, fmul(rt, x)), lift(c, d), 70, L_WHITE, 0, [-dir[0], -dir[1], 0.1], 0.2, DAY);
        end;
        for var k := 0 to 7 do
        begin
          var d := 480 + 60 * k;
          var c := fsub(thr, fmul(dir, d));
          b.light(c, lift(c, d), 900, L_STROBE, 0, [-dir[0], -dir[1], 0.1], 0.3, [5.0, 255 - k * 28, 12, 1]);
        end;
        // touchdown zone: bars of three either side of the centreline
        if kind = 2 then
          for var k := 1 to Floor(Min(900, rlen * 0.4) / 60) do
            for var sx in [-1.0, 1.0] do
              for var j := 0 to 2 do
                b.light(fadd(fadd(thr, fmul(dir, 60 * k)), fmul(rt, sx * (9.5 + 1.5 * j))), 0.08, 14, L_WHITE, 0, [-dir[0], -dir[1], 0.12], 0.15, STEADY);
      end else
        // runway end identifier lights: a pair of strobes at the threshold
        for var sx in [-1.0, 1.0] do b.light(fadd(thr, fmul(rt, sx * (half + 12))), 0.8, 500, L_STROBE, 0, [-dir[0], -dir[1], 0.1], 0, [8.0, 0, 10, 1]);
    end;
    // centreline lights on the big runways
    if (cls >= 2) and (rlen >= 2300) then
    begin
      var n2 := Floor(rlen / 30);
      for var k := 1 to n2 - 1 do
      begin
        var s := k * 30;
        var p := fadd(ra, fmul(rdir, s));
        var togo: TFloatArray := [rlen - s, s];
        var sgns: TFloatArray := [1, -1];
        for var q := 0 to 1 do
        begin
          var toGo := togo[q]; var sg := sgns[q];
          var col := L_WHITE;
          if (toGo < 300) or ((toGo < 900) and (k mod 2 = 0)) then col := L_RED;
          b.light(p, 0.07, 12, col, 0, [rdir[0] * -sg, rdir[1] * -sg, 0.1], 0, STEADY);
        end;
      end;
    end;
  end;
  if litField then
    // taxiways: blue along the edges, green down the middle at the big airports
    for var ti := 0 to ArrLen(g.taxiways) - 1 do
    begin
      var pts := g.taxiways[ti][0]; var w := JNum(g.taxiways[ti][1]);
      var carry: Float := 20;
      for var i := 0 to ArrLen(pts) - 2 do
      begin
        var s0 := TVec(pts[i]); var s1 := TVec(pts[i + 1]);
        var L := flen(fsub(s1, s0));
        if L < 0.1 then continue;
        var d := fmul(fsub(s1, s0), 1 / L);
        var t := carry;
        while t < L do
        begin
          var c := fadd(s0, fmul(d, t));
          for var sx in [-1.0, 1.0] do
          begin
            var p := fadd(c, fmul(rightOf(d), sx * (w * 0.5 + 1.2)));
            if not b.paved(p, -0.8, [s0, s1]) then b.light(p, 0.35, 5, L_BLUE, 0, [0.0, 0.0, 0.0], 0, STEADY);
          end;
          if (kind = 2) and IsNullish(onRunway(g, c, 2)) then b.light(c, 0.06, 2.2, L_GREEN, 0, [0.0, 0.0, 0.0], 0, STEADY);
          t := t + 45;
        end;
        carry := t - L;
      end;
    end;
  if kind >= 1 then
    for var hi := 0 to ArrLen(g.holds) - 1 do
    begin
      var h := g.holds[hi];
      var hp := TVec(h.p); var hd := TVec(h.dir); var hh := JNum(h.half);
      var sxs: TFloatArray := [-1, 1];
      var phs: TFloatArray := [0, 128];
      for var q := 0 to 1 do
      begin
        var p := fadd(hp, fmul(rightOf(hd), sxs[q] * (hh + 2.5)));
        b.light(p, 0.6, 30, L_YELLOW, 0, [-hd[0], -hd[1], 0.15], 0.2, [10.0, phs[q], 115, 1]);
      end;
    end;
  // the beacon: green and white, turn about
  var anyLit := false;
  for var ri := 0 to ArrLen(g.runways) - 1 do if Truthy(g.runways[ri].lighted) then anyLit := true;
  if anyLit then
  begin
    var at: TVec := [0.0, 0.0];
    var most := 0;
    for var ai := 0 to ArrLen(g.aprons) - 1 do
    begin
      var r0 := g.aprons[ai][0];
      if ArrLen(r0) > most then
      begin
        most := ArrLen(r0);
        at := ringCentroid(r0);
      end;
    end;
    b.light(at, 26, 2500, L_STROBE, 0, [0.0, 0.0, 0.0], 0, [50.0, 0, 10, 0]);
    b.light(at, 26, 2500, L_GREEN, 0, [0.0, 0.0, 0.0], 0, [50.0, 128, 10, 0]);
  end;
end;

procedure furniture(b: TFieldBuilder);
begin
  var g := b.g;
  // windsocks beside the touchdown end of the main runways
  for var ri := 0 to Min(ArrLen(g.runways), 2) - 1 do
  begin
    var r := g.runways[ri];
    for var e := 0 to 1 do
    begin
      var te := rwEnd(r, e);
      var thr := te[0]; var dir := te[1];
      var found := false; var spot: TVec := [];
      for var sx in [1.0, -1.0] do
      begin
        var p := fadd(fadd(thr, fmul(dir, Min(JNum(r.len) * 0.12, 260))), fmul(rightOf(dir), sx * (JNum(r.width) * 0.5 + 45)));
        if not b.paved(p, 12) then
        begin
          found := true;
          spot := p;
          break;
        end;
      end;
      if found and (ArrLen(b.socks) < 4) then
      begin
        b.prop(M_SOCK_POLE, spot, 0, [0.0, 1.0], [1.0, 1, 1], [1.0, 1, 1]);
        b.socks.push(b.rel(spot, 6));
        if Truthy(r.lighted) then b.light(spot, 6.8, 8, L_FLOOD, 0, [0.0, 0.0, 0.0], 0, STEADY);
      end;
    end;
  end;
  // floodlight masts round the larger aprons
  if JNum(g.kind) >= 1 then
  begin
    var n := 0;
    var masts: TVecArray := [];
    for var ai := 0 to ArrLen(g.aprons) - 1 do
    begin
      var r0 := g.aprons[ai][0];
      if Abs(ringArea(r0)) < 12000 then continue;
      var c := ringCentroid(r0);
      var since: Float := 60;
      var nr := ArrLen(r0);
      for var i := 0 to nr - 1 do
      begin
        var p := TVec(r0[i]); var q := TVec(r0[(i + 1) mod nr]);
        var L := flen(fsub(q, p));
        var t := Max(150 - since, 0);
        while (t < L) and (n < 70) do
        begin
          var at := fadd(p, fmul(fsub(q, p), t / L));
          var inward := fnorm(fsub(c, at));
          var spot := fsub(at, fmul(inward, 3));
          var close := false;
          for var m in masts do if flen(fsub(m, spot)) < 100 then begin close := true; break; end;
          if (not b.paved(spot, 6)) and not close then
          begin
            b.prop(M_MAST, spot, 0, inward, [1.0, 1, 1], [1.0, 1, 1]);
            b.light(fadd(spot, fmul(inward, 0.5)), 22, 420, L_FLOOD, 2, [inward[0], inward[1], -0.9], -0.3, STEADY);
            masts.Add(spot);
            n := n + 1;
          end;
          t := t + 150;
        end;
        since := FMod(since + L, 150);
      end;
    end;
  end;
end;

// Aircraft standing on some of the stands (the Rust traffic.rs parks and moves them; here they stand).
procedure parked(b: TFieldBuilder; share: Float);
begin
  if not (share > 0) then exit;
  var g := b.g;
  var LIVERY: TVecArray := [v3(0.75, 0.08, 0.08), v3(0.08, 0.2, 0.55), v3(0.1, 0.45, 0.25), v3(0.85, 0.55, 0.05), v3(0.2, 0.2, 0.22), v3(0.55, 0.1, 0.45), v3(0.05, 0.5, 0.65)];
  var types := TYPES;
  var gidx := ToI32(g.idx);
  for var i := 0 to ArrLen(g.stands) - 1 do
  begin
    var s := g.stands[i];
    var h := ToU32(Imul(i + 1, ToI32(2654435761)) xor Imul(gidx, 40503)) / 4294967296;
    if h > share then continue;
    var t := Min(Round(JNum(s.size)), ArrLen(types) - 1);
    var ty := types[t];
    var sdir := TVec(s.dir);
    var origin := fsub(TVec(s.pos), fmul(sdir, JNum(ty.nose)));
    var liv := LIVERY[Floor(h * 977) mod LIVERY.Length];
    var white: TVec := [0.85, 0.85, 0.85];
    b.prop(3 * t, origin, 0, sdir, [1.0, 1, 1], white);
    b.prop(3 * t + 1, origin, 0, sdir, [1.0, 1, 1], liv);
    b.prop(3 * t + 2, origin, 0, sdir, [1.0, 1, 1], white);
  end;
end;

end.
