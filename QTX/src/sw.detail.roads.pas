unit sw.detail.roads;

// 1:1 port of NativeJS/src/detail/roads.js
// Roads (port of src/roads.rs): ribbons laid over the terrain from the OSM
// `transportation` layer, sized by class, with procedural lanes and markings
// (shaders ROADS), junction aprons, bridge decks with real height (in the
// building mesh), street lights and traffic signals, the lane graph the
// traffic drives on (sw.detail.cars) and the cars parked along town streets.
//
// Ported: carriageway table, left-hand traffic, clipping, duplicate-road
// removal, junction finding (stop lines, zebra crossings, signals), junction
// aprons, auto-bridges over water, grade smoothing, bridge decks with
// parapets, soffit and piers (followed across tile borders when the
// neighbouring vector tiles are handed in), lamp posts, signals, lane graph,
// parked cars. Left out: snow on tracks, craters / scorch marks, the 3D tiles
// coverage pass, the tree mask (sw.detail.trees keeps off the roads itself).
//
// Road lines (vt.roads) are typed by TRoadLine; the lane graph (net, its paths) stays JS
// objects, as the worker posts them. nbr: a JS Map 'z/x/y' -> {vt, elev: TElevTile}.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.mvt, sw.detail.buildings, sw.terrain.tilebuild;

const
  // street furniture surface kind (col.a): lamp heads and signal faces (shaders kind 4)
  K_STREET = 200;
  // floats per road vertex: pos3, q4 (across, along, half width, distance to junction), kind
  RV = 8;

type
  TRoadLine = class external 'Object'
  public
    pts: TVecArray;
    cls, brunnel, sub: Integer;
    layer: Float;
    oneway, ramp: Boolean;
  end;

  // a lane graph path (JS object)
  TRoadPath = class external 'Object'
  public
    pts, cum: Variant;
    len: Float;
    cls: Integer;
    oneway: Boolean;
    lanes: Integer;
    laneW, parkOff, speed: Float;
    hidden: Boolean;
    nodes: TFloatArray;
    edge: TIntArray;
    junctions: Variant;
    keepClear: Variant;
  end;

  // Carriageway configuration of a road line.
  TRoadCfg = class
  public
    drive: Float;
    lanes: Integer;
    walk, parking: Boolean;
    speed: Float;
    cars: Boolean;
  end;

  TJunc = class
  public
    legs, best, worst: Integer;
    half: Float;
  end;
  // a junction along a road: where, and what meets there
  TJuncAt = class
  public
    p: TVec;
    j: TJunc;
  end;
  TJuncList = array of TJuncAt;

// The roads without the stretches that lie on an airfield's pavement. rwys: JS [{a, b, half}].
function offPavement(vt: Variant; unitM: Float; rwys: Variant): Variant;
function cfg(l: TRoadLine; urban: Boolean): TRoadCfg;
// Countries that drive on the left, as rough boxes (degrees).
function drivesLeft(lat, lon: Float): Boolean;
// Clip a polyline to the tile square [0, ext]^2; the pieces inside.
function clip(const pts: TVecArray; ext: Float): array of TVecArray;
// Identity of a road node that is the same from both sides of a tile border (a safe JS integer).
function nodeKey(id: TTileId; const p: TVec; ext: Float): Float;
// The same node, searched with a little slack.
function nearKeys(k: Float): TFloatArray;
// Remove terrain noise and cap grades; both passes constrained by distance. cum: array-like.
function gradeProfile(const ground: TFloatArray; cum: Variant; maxGrade: Float): TFloatArray;
function junctions(vt: Variant; urban: Boolean; um: Float): array of TJuncList;
function redundant(vt: Variant; urban: Boolean; um: Float): array of Boolean;
// Spacing, mounting height, pole inset from the ribbon edge and arm length.
function lampSpec(cls: Integer): TFloatArray;
// Build a tile's roads: {verts, idx, radius, net: {paths, left, totalLen}, lamps, signals}
function buildRoads(cx: TCtx; vt: Variant; mesh: TMesh; built: Variant; nbr: Variant): Variant;
// Position and direction of travel (unit) at a distance along a path (pts Float32Array xyz).
procedure samplePath(p: TRoadPath; s: Float; var &out: TFloatArray);
// A car colour in roughly the proportions seen on real roads.
function paint(h: Float): TFloatArray;
// A body type: mostly ordinary cars, the odd van, pickup, sports car, bus or lorry.
function carModel(h: Float; bigRoad: Boolean): Integer;
// Cars parked along the kerbs of built-up streets: Float32Array, 10 per car.
function parkCars(cx: TCtx; net: Variant; hoods: THoods; built: Variant): Variant;
function packNet(net: Variant): Variant;

implementation

const
  // level ids of the building mesh (sw.detail.buildings)
  MAIN = 0; DET = 1; FAR = 3;
  MAX_LAMPS = 900; MAX_SIGNALS = 320;

function clamp(x, a, b: Float): Float;
begin
  result := Max(a, Min(b, x));
end;

function v2add(const a, b: TVec): TVec; begin result := [a[0] + b[0], a[1] + b[1]]; end;
function v2mul(const a: TVec; s: Float): TVec; begin result := [a[0] * s, a[1] * s]; end;
function v2dot(const a, b: TVec): Float; begin result := a[0] * b[0] + a[1] * b[1]; end;
function v2perpDot(const a, b: TVec): Float; begin result := a[0] * b[1] - a[1] * b[0]; end;
function v2norm(const a: TVec): TVec;
begin
  var l := Hypot2(a[0], a[1]);
  if l > 0 then result := [a[0] / l, a[1] / l] else result := [0.0, 0.0];
end;

function vecV(v: Variant): TVec;
begin
  asm @result = @v; end;
end;

function ringsV(v: Variant): array of TVecArray;
begin
  asm @result = @v; end;
end;

function lineAt(vt: Variant; i: Integer): TRoadLine;
begin
  asm @result = (@vt).roads[@i]; end;
end;

function roadCount(vt: Variant): Integer;
begin
  result := ArrLen(vt.roads);
end;

// ---------------------------------------------------------------- off the pavement
type
  TPaveLine = class
  public
    pts: TVecArray;
    half: Float;
    runway: Boolean;
  end;
  TPavePoly = class
  public
    rings: array of TVecArray;
    runway: Boolean;
  end;

function offPavement(vt: Variant; unitM: Float; rwys: Variant): Variant;
var
  lines: array of TPaveLine;
  polys: array of TPavePoly;
  strips: array of TPaveLine;

  function segNear(const p, a, b: TVec; r: Float): Boolean;
  begin
    var dx := b[0] - a[0]; var dy := b[1] - a[1];
    var t := Max(0, Min(1, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / Max(dx * dx + dy * dy, 1e-9)));
    result := Hypot2(p[0] - a[0] - dx * t, p[1] - a[1] - dy * t) < r;
  end;

  function nearLine(const p: TVec; l: TPaveLine): Boolean;
  begin
    for var i := 0 to l.pts.Length - 2 do if segNear(p, l.pts[i], l.pts[i + 1], l.half) then exit(true);
    result := false;
  end;

  function inPoly(const p: TVec; const rings: array of TVecArray): Boolean;
  begin
    if not pointInRing(p, rings[0]) then exit(false);
    for var i := 1 to rings.Length - 1 do if pointInRing(p, rings[i]) then exit(false);
    result := true;
  end;

  function onRunway(const p: TVec): Boolean;
  begin
    for var l in strips do if nearLine(p, l) then exit(true);
    for var l in lines do if l.runway and nearLine(p, l) then exit(true);
    for var q in polys do if q.runway and inPoly(p, q.rings) then exit(true);
    result := false;
  end;

  function onPave(const p: TVec): Boolean;
  begin
    for var l in lines do if nearLine(p, l) then exit(true);
    for var q in polys do if inPoly(p, q.rings) then exit(true);
    result := false;
  end;

begin
  var step := 6 / unitM;
  lines := [];
  var al := vt.aeroLines;
  if Truthy(al) then
    for var i := 0 to ArrLen(al) - 1 do
    begin
      var l := TPaveLine.Create;
      l.pts := ringOf(al[i].pts);
      l.half := (JNum(al[i].width) * 0.5 + 8) / unitM;
      l.runway := Truthy(al[i].runway);
      lines.Add(l);
    end;
  polys := [];
  var ap := vt.aeroPolys;
  if Truthy(ap) then
    for var i := 0 to ArrLen(ap) - 1 do
    begin
      var k := Round(JNum(ap[i][0]));
      if (k = AP_APRON) or (k = AP_RUNWAY) or (k = AP_TAXIWAY) or (k = AP_HELIPAD) then
      begin
        var q := TPavePoly.Create;
        q.rings := ringsV(ap[i][1]);
        q.runway := k = AP_RUNWAY;
        polys.Add(q);
      end;
    end;
  strips := [];
  if Truthy(rwys) then
    for var i := 0 to ArrLen(rwys) - 1 do
    begin
      var l := TPaveLine.Create;
      l.pts := [vecV(rwys[i].a), vecV(rwys[i].b)];
      l.half := JNum(rwys[i].half) + 3 / unitM;
      l.runway := true;
      strips.Add(l);
    end;
  if (lines.Length = 0) and (polys.Length = 0) and (strips.Length = 0) then exit(vt.roads);
  var &out := NewArr;
  for var ri := 0 to roadCount(vt) - 1 do
  begin
    var r := lineAt(vt, ri);
    if r.brunnel <> 0 then
    begin
      &out.push(r);
      continue;
    end;
    var rp := r.pts;
    // crosses a runway?
    var crosses := false;
    for var i := 0 to rp.Length - 1 do
    begin
      var b := rp[i];
      var a := b;
      if i > 0 then a := rp[i - 1];
      var n := 1;
      if i > 0 then n := Max(1, Ceil(Hypot2(b[0] - a[0], b[1] - a[1]) / step));
      var k := 0;
      if i > 0 then k := 1;
      while k <= n do
      begin
        var t: Float := 0;
        if i > 0 then t := k / n;
        if onRunway([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]) then
        begin
          crosses := true;
          break;
        end;
        k := k + 1;
      end;
      if crosses then break;
    end;
    if crosses then continue;
    // walk the line in short steps; keep the runs that stay off the pavement
    var run: TVecArray := []; var cut := false; var prev: TVec := [];
    for var i := 0 to rp.Length - 1 do
    begin
      var b := rp[i];
      var a := b;
      if i > 0 then a := rp[i - 1];
      var n := 1;
      if i > 0 then n := Max(1, Ceil(Hypot2(b[0] - a[0], b[1] - a[1]) / step));
      var k := 0;
      if i > 0 then k := 1;
      while k <= n do
      begin
        var t: Float := 0;
        if i > 0 then t := k / n;
        var p: TVec := [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
        if onPave(p) then
        begin
          // (up to the last point before the pavement)
          if (prev.Length > 0) and (run.Length > 0) then
          begin
            var lastP := run[run.Length - 1];
            var same: Boolean;
            asm @same = (@lastP) === (@prev); end;
            if not same then run.Add(prev);
          end;
          cut := true;
          prev := [];
          if run.Length >= 2 then
          begin
            var rr := run;
            asm (@out).push(Object.assign({}, @r, { pts: @rr })); end;
          end;
          run := [];
        end
        else
        begin
          if (k = n) or cut then
          begin
            // (the line's own corners, and the first point back off the pavement)
            run.Add(p);
            cut := false;
          end;
          prev := p;
        end;
        k := k + 1;
      end;
    end;
    if run.Length >= 2 then
    begin
      var rr := run;
      asm (@out).push(Object.assign({}, @r, { pts: @rr })); end;
    end;
  end;
  result := &out;
end;

// ---------------------------------------------------------------- configuration
function mkCfg(drive: Float; lanes: Integer; speed: Float): TRoadCfg;
begin
  result := TRoadCfg.Create;
  result.drive := drive;
  result.lanes := lanes;
  result.walk := false;
  result.parking := false;
  result.speed := speed;
  result.cars := true;
end;

function cfg(l: TRoadLine; urban: Boolean): TRoadCfg;
begin
  var plain := l.brunnel = 0;
  var town: Float := 0;
  if urban then town := 4.4;
  case l.cls of
    RC_MOTORWAY:
      begin
        if l.ramp then exit(mkCfg(5.5, 1, 16));
        if l.oneway then exit(mkCfg(13, 3, 29)) else exit(mkCfg(24, 6, 29));
      end;
    RC_TRUNK:
      begin
        if l.ramp then exit(mkCfg(5.5, 1, 16));
        if l.oneway then exit(mkCfg(8.6, 2, 22)) else exit(mkCfg(15, 4, 20));
      end;
    RC_PRIMARY:
      begin
        if l.oneway then result := mkCfg(10.2, 3, 15) else result := mkCfg(13.6, 4, 15);
        result.walk := urban and plain;
      end;
    RC_SECONDARY:
      begin
        result := mkCfg(7 + town, 2, 13);
        result.walk := urban and plain;
        result.parking := urban and plain;
      end;
    RC_TERTIARY:
      begin
        if l.oneway then result := mkCfg(4 + town, 1, 11) else result := mkCfg(6.6 + town, 2, 11);
        result.walk := urban and plain;
        result.parking := urban and plain;
      end;
    RC_MINOR:
      begin
        if l.oneway then result := mkCfg(3.6 + town, 1, 8) else result := mkCfg(5.6 + town, 2, 8.5);
        result.walk := urban and plain;
        result.parking := urban and plain;
      end;
    RC_SERVICE:
      begin
        if l.sub = 1 then result := mkCfg(2.8, 1, 4) else result := mkCfg(3.6, 1, 4);
        result.cars := l.sub = 0;
      end;
    RC_TRACK:
      begin
        result := mkCfg(2.8, 0, 0);
        result.cars := false;
      end;
    RC_PATH:
      begin
        if l.sub = 1 then result := mkCfg(4, 0, 0) else result := mkCfg(1.7, 0, 0);
        result.cars := false;
      end;
  else
    begin
      result := mkCfg(3.2, 0, 0);
      result.cars := false;
    end;
  end;
end;

function drivesLeft(lat, lon: Float): Boolean;
  function b(la0, la1, lo0, lo1: Float): Boolean;
  begin
    result := (lat >= la0) and (lat <= la1) and (lon >= lo0) and (lon <= lo1);
  end;
begin
  result := b(49.8, 61, -11, 2) or b(30, 46, 129, 146) or b(-48, -9, 110, 180) or (b(6, 36, 68, 92) and (lat < 30)) or b(-35, -8, 11, 41)
    or (b(-11, 20, 95, 120) and not ((lat > 8) and (lon > 102) and (lon < 110))) or b(-5, 5, 33, 42);
end;

function clip(const pts: TVecArray; ext: Float): array of TVecArray;
begin
  result := [];
  var cur: TVecArray := [];
  var k := 0;
  while k + 1 < pts.Length do
  begin
    var a := pts[k]; var b := pts[k + 1];
    k := k + 1;
    var d: TVec := [b[0] - a[0], b[1] - a[1]];
    var t0: Float := 0; var t1: Float := 1; var ok := true;
    var ps: TFloatArray := [-d[0], d[0], -d[1], d[1]];
    var qs: TFloatArray := [a[0], ext - a[0], a[1], ext - a[1]];
    for var e := 0 to 3 do
    begin
      var p := ps[e]; var q := qs[e];
      if p = 0 then
      begin
        if q < 0 then ok := false;
      end
      else
      begin
        var r := q / p;
        if p < 0 then t0 := Max(t0, r) else t1 := Min(t1, r);
      end;
    end;
    if not ok or (t0 >= t1) then
    begin
      if cur.Length > 1 then result.Add(cur);
      cur := [];
      continue;
    end;
    var p0: TVec := [a[0] + d[0] * t0, a[1] + d[1] * t0]; var p1: TVec := [a[0] + d[0] * t1, a[1] + d[1] * t1];
    if cur.Length = 0 then cur.Add(p0);
    cur.Add(p1);
    if t1 < 1 then
    begin
      result.Add(cur);
      cur := [];
    end;
  end;
  if cur.Length > 1 then result.Add(cur);
end;

function edgeOf(const p: TVec; ext: Float): Integer;
begin
  if p[0] <= 0.01 then exit(1);
  if p[0] >= ext - 0.01 then exit(2);
  if p[1] <= 0.01 then exit(3);
  if p[1] >= ext - 0.01 then exit(4);
  result := 0;
end;

function nodeKey(id: TTileId; const p: TVec; ext: Float): Float;
begin
  var gx := MathRound(id.x * 4096 + (p[0] / ext) * 4096);
  var gy := MathRound(id.y * 4096 + (p[1] / ext) * 4096);
  result := gx * 134217728 + gy;
end;

function nearKeys(k: Float): TFloatArray;
begin
  var x := MathFloor(k / 134217728); var y := k - x * 134217728;
  result := [];
  for var dy := -1 to 1 do
    for var dx := -1 to 1 do result.Add((x + dx) * 134217728 + RT(y + dy));
end;

function bboxOf(const pts: TVecArray): TFloatArray;
begin
  result := [Inf, Inf, -Inf, -Inf];
  for var p in pts do
  begin
    if p[0] < result[0] then result[0] := p[0];
    if p[1] < result[1] then result[1] := p[1];
    if p[0] > result[2] then result[2] := p[0];
    if p[1] > result[3] then result[3] := p[1];
  end;
end;

function segDist(const p, a, b: TVec): Float;
begin
  var dx := b[0] - a[0]; var dy := b[1] - a[1];
  var t := clamp(((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / Max(dx * dx + dy * dy, 1e-9), 0, 1);
  result := Hypot2(a[0] + dx * t - p[0], a[1] + dy * t - p[1]);
end;

function nearPolyline(const pts: TVecArray; const p: TVec; r: Float): Boolean;
begin
  for var k := 0 to pts.Length - 2 do if segDist(p, pts[k], pts[k + 1]) < r then exit(true);
  result := false;
end;

function bridgePieces(vt: Variant): Variant;
begin
  result := NewArr;
  for var i := 0 to roadCount(vt) - 1 do
  begin
    var r := lineAt(vt, i);
    if (r.brunnel = 1) and (r.cls <= RC_RAIL) and (r.cls <> RC_PATH) then
      for var pc in clip(r.pts, JNum(vt.extent)) do result.push(pc);
  end;
end;

// Water (not the sea) and a bank round it, as a RASTER^2 mask; or null where the tile has none.
function waterMask(vt: Variant; um: Float): Variant;
begin
  var rings := NewArr;
  for var i := 0 to ArrLen(vt.water) - 1 do
  begin
    var w := vt.water[i];
    if JNum(w[0]) <> 1 then
      for var k := 0 to ArrLen(w[1]) - 1 do
        if ArrLen(w[1][k]) >= 3 then rings.push(w[1][k]);
  end;
  if ArrLen(rings) = 0 then exit(null);
  var ext := JNum(vt.extent);
  var m := U8(RASTER * RASTER);
  mvtRaster(m, RASTER, ext, rings, 1);
  // grow by the bank (8 m) with two running-max passes
  var r := Max(1, Round(MathRound(8 / RT(um * ext / RASTER))));
  var tmp := U8(RASTER * RASTER);
  for var y := 0 to RASTER - 1 do
  begin
    var o := y * RASTER;
    var last := -1000000000;
    for var x := 0 to RASTER - 1 do
    begin
      if JNum(m[o + x]) <> 0 then last := x;
      if x - last <= r then tmp[o + x] := 1;
    end;
    last := 1000000000;
    for var x := RASTER - 1 downto 0 do
    begin
      if JNum(m[o + x]) <> 0 then last := x;
      if last - x <= r then tmp[o + x] := 1;
    end;
  end;
  var &out := U8(RASTER * RASTER);
  for var x := 0 to RASTER - 1 do
  begin
    var last := -1000000000;
    for var y := 0 to RASTER - 1 do
    begin
      if JNum(tmp[y * RASTER + x]) <> 0 then last := y;
      if y - last <= r then &out[y * RASTER + x] := 1;
    end;
    last := 1000000000;
    for var y := RASTER - 1 downto 0 do
    begin
      if JNum(tmp[y * RASTER + x]) <> 0 then last := y;
      if last - y <= r then &out[y * RASTER + x] := 1;
    end;
  end;
  result := &out;
end;

type
  TSpan = class
  public
    pts: TVecArray;
    bridge: Boolean;
  end;

function span(const pts: TVecArray; bridge: Boolean): TSpan;
begin
  result := TSpan.Create;
  result.pts := pts;
  result.bridge := bridge;
end;

// Split a clipped road into water-crossing spans, sampled every ~7 m.
function waterSpans(const piece: TVecArray; wm: Variant; ext, um: Float): array of TSpan;
var
  k: Float;

  function wet(const p: TVec): Boolean;
  begin
    var x := MathFloor(p[0] * k); var y := MathFloor(p[1] * k);
    result := (x >= 0) and (y >= 0) and (x < RASTER) and (y < RASTER) and (JNum(wm[y * RASTER + x]) = 1);
  end;

begin
  if (piece.Length < 2) or not Truthy(wm) then exit([span(piece, false)]);
  k := RASTER / ext;
  // quick out: nothing of it near water
  var any := false;
  var i := 0;
  while (i + 1 < piece.Length) and not any do
  begin
    var a := piece[i]; var b := piece[i + 1];
    var n := Max(1, Ceil((Hypot2(b[0] - a[0], b[1] - a[1]) * um) / 7));
    for var j := 0 to n do
      if wet([a[0] + ((b[0] - a[0]) * j) / n, a[1] + ((b[1] - a[1]) * j) / n]) then
      begin
        any := true;
        break;
      end;
    i := i + 1;
  end;
  if not any then exit([span(piece, false)]);
  var &out: array of TSpan := [];
  var run: TVecArray := [piece[0]];
  // -1: not yet known
  var runBridge := -1;
  for i := 0 to piece.Length - 2 do
  begin
    var a := piece[i]; var b := piece[i + 1];
    var segLen := Hypot2(b[0] - a[0], b[1] - a[1]);
    var steps := Max(1, Ceil((segLen * um) / 7));
    for var j := 0 to steps - 1 do
    begin
      var t0 := j / steps; var t1 := (j + 1) / steps;
      var p0: TVec := [a[0] + (b[0] - a[0]) * t0, a[1] + (b[1] - a[1]) * t0];
      var p1: TVec := [a[0] + (b[0] - a[0]) * t1, a[1] + (b[1] - a[1]) * t1];
      var tm := (t0 + t1) * 0.5;
      var bridge := 0;
      if wet([a[0] + (b[0] - a[0]) * tm, a[1] + (b[1] - a[1]) * tm]) then bridge := 1;
      if runBridge >= 0 then
      begin
        if runBridge <> bridge then
        begin
          if run.Length > 1 then &out.Add(span(run, runBridge = 1));
          run := [p0];
          runBridge := bridge;
        end;
      end
      else runBridge := bridge;
      var l := run[run.Length - 1];
      var dx := l[0] - p1[0]; var dy := l[1] - p1[1];
      if dx * dx + dy * dy > 1e-8 then run.Add(p1);
    end;
  end;
  if run.Length > 1 then &out.Add(span(run, runBridge = 1));
  // short dry gaps and short wet blips are not worth a bridge
  if &out.Length > 0 then result := &out else result := [span(piece, false)];
end;

function gradeProfile(const ground: TFloatArray; cum: Variant; maxGrade: Float): TFloatArray;
begin
  var z := ground.Copy(0, ground.Length);
  if z.Length < 3 then exit(z);
  var s := z.Copy(0, z.Length);
  for var i := 1 to z.Length - 2 do s[i] := (z[i - 1] + 2 * z[i] + z[i + 1]) * 0.25;
  z := s;
  for var i := 1 to z.Length - 1 do
  begin
    var rise := maxGrade * (JNum(cum[i]) - JNum(cum[i - 1]));
    z[i] := clamp(z[i], z[i - 1] - rise, z[i - 1] + rise);
  end;
  for var i := z.Length - 2 downto 0 do
  begin
    var rise := maxGrade * (JNum(cum[i + 1]) - JNum(cum[i]));
    z[i] := clamp(z[i], z[i + 1] - rise, z[i + 1] + rise);
  end;
  result := z;
end;

// Follow a bridge onward from one of its ends to where it lands: [extra length (m), ground height].
function bridgeEnd(cx: TCtx; nbr, own: Variant; const start: TVec; skip: Integer): TFloatArray;
begin
  var ext := cx.ext;
  var tz := cx.id.z; var tx := cx.id.x; var ty := cx.id.y;
  var moved := false;
  var pieces := own;
  var elev: TElevTile := nil;
  var p := start; var sk := skip; var extra: Float := 0; var hopped := false;
  for var it := 0 to 23 do
  begin
    var e := edgeOf(p, ext);
    if (e <> 0) and not hopped then
    begin
      var n := 1 shl tz;
      var dx, dy: Integer; var q: TVec;
      case e of
        1: begin dx := -1; dy := 0; q := [p[0] + ext, p[1]]; end;
        2: begin dx := 1; dy := 0; q := [p[0] - ext, p[1]]; end;
        3: begin dx := 0; dy := -1; q := [p[0], p[1] + ext]; end;
      else begin dx := 0; dy := 1; q := [p[0], p[1] - ext]; end;
      end;
      var x := (((tx + dx) mod n) + n) mod n; var y := ty + dy;
      var nb: Variant := null;
      if Truthy(nbr) then nb := nbr.get(IntToStr(tz) + '/' + IntToStr(x) + '/' + IntToStr(y));
      if not Truthy(nb) or (y < 0) or (y >= n) then break;
      tx := x;
      ty := y;
      moved := true;
      if not Truthy(nb.bridges) then nb.bridges := bridgePieces(nb.vt);
      pieces := nb.bridges;
      asm @elev = (@nb).elev || null; end;
      p := q;
      sk := -1;
      hopped := true;
      continue;
    end;
    var nextK := -1; var rev := false;
    for var k := 0 to ArrLen(pieces) - 1 do
    begin
      if k = sk then continue;
      var pc := ringOf(pieces[k]);
      var a := pc[0];
      if (Abs(a[0] - p[0]) < 3) and (Abs(a[1] - p[1]) < 3) then
      begin
        nextK := k;
        rev := false;
        break;
      end;
      a := pc[pc.Length - 1];
      if (Abs(a[0] - p[0]) < 3) and (Abs(a[1] - p[1]) < 3) then
      begin
        nextK := k;
        rev := true;
        break;
      end;
    end;
    if nextK < 0 then break;
    var pc := ringOf(pieces[nextK]);
    for var i := 0 to pc.Length - 2 do extra := extra + Hypot2(pc[i + 1][0] - pc[i][0], pc[i + 1][1] - pc[i][1]) * cx.unitM;
    if rev then p := pc[0] else p := pc[pc.Length - 1];
    sk := nextK;
    hopped := false;
  end;
  var g: Float;
  if not moved then g := cx.ground(p)
  else if Assigned(elev) then g := elev.sample(p[0] / ext, p[1] / ext)
  else g := cx.ground([clamp(p[0], 0, ext), clamp(p[1], 0, ext)]);
  result := [extra, Max(g, 0)];
end;

// Busy enough for traffic lights?
function signalled(j: TJunc; urban: Boolean): Boolean;
begin
  result := urban and (((j.best <= RC_SECONDARY) and (j.worst <= RC_TERTIARY)) or ((j.best <= RC_PRIMARY) and (j.worst <= RC_MINOR)));
end;

// Does a road of this class give way here?
function stops(j: TJunc; cls: Integer; urban: Boolean): Boolean;
begin
  result := (j.legs >= 3) and ((cls >= j.worst) or signalled(j, urban));
end;

function halfOf(l: TRoadLine; urban: Boolean): Float;
begin
  var c := cfg(l, urban);
  var w: Float := 0;
  if c.walk then w := 1.9;
  result := c.drive * 0.5 + w;
end;

type
  THit = class
  public
    p: TVec;
    other, legs, cls: Integer;
    half: Float;
  end;

function hit(const p: TVec; other, legs, cls: Integer; half: Float): THit;
begin
  result := THit.Create;
  result.p := p;
  result.other := other;
  result.legs := legs;
  result.cls := cls;
  result.half := half;
end;

function junctions(vt: Variant; urban: Boolean; um: Float): array of TJuncList;
var
  tol: Float;

  function atEnd(l: TRoadLine; const p: TVec): Boolean;
  begin
    var a := l.pts[0]; var b := l.pts[l.pts.Length - 1];
    result := (Hypot2(a[0] - p[0], a[1] - p[1]) < tol * 3) or (Hypot2(b[0] - p[0], b[1] - p[1]) < tol * 3);
  end;

begin
  var ext := JNum(vt.extent);
  tol := 0.7 / um;
  var nr := roadCount(vt);
  var idx: TIntArray := [];
  for var i := 0 to nr - 1 do
  begin
    var l := lineAt(vt, i);
    if (l.cls <= RC_MINOR) and not l.ramp and (l.brunnel = 0) and (l.pts.Length >= 2) then idx.Add(i);
  end;
  var bb: array of TFloatArray := [];
  for var i in idx do bb.Add(bboxOf(lineAt(vt, i).pts));
  var hits: array of array of THit := [];
  for var i := 0 to nr - 1 do hits.Add([]);
  for var x := 0 to idx.Length - 1 do
  begin
    var ba := bb[x];
    for var y := x + 1 to idx.Length - 1 do
    begin
      var bq := bb[y];
      if (ba[0] > bq[2] + tol) or (bq[0] > ba[2] + tol) or (ba[1] > bq[3] + tol) or (bq[1] > ba[3] + tol) then continue;
      var la := lineAt(vt, idx[x]); var lb := lineAt(vt, idx[y]);
      if la.layer <> lb.layer then continue;
      for var i := 0 to la.pts.Length - 2 do
      begin
        var a := la.pts[i]; var r: TVec := [la.pts[i + 1][0] - a[0], la.pts[i + 1][1] - a[1]];
        if (Min(a[0], a[0] + r[0]) > bq[2] + tol) or (Max(a[0], a[0] + r[0]) < bq[0] - tol) or (Min(a[1], a[1] + r[1]) > bq[3] + tol) or (Max(a[1], a[1] + r[1]) < bq[1] - tol) then continue;
        var lr := Hypot2(r[0], r[1]);
        if lr < 1e-4 then continue;
        for var j := 0 to lb.pts.Length - 2 do
        begin
          var c := lb.pts[j]; var q: TVec := [lb.pts[j + 1][0] - c[0], lb.pts[j + 1][1] - c[1]];
          var lq := Hypot2(q[0], q[1]);
          var den := v2perpDot(r, q);
          if (lq < 1e-4) or (Abs(den) < 0.05 * lr * lq) then continue;
          var ca: TVec := [c[0] - a[0], c[1] - a[1]];
          var t := v2perpDot(ca, q) / den; var u := v2perpDot(ca, r) / den;
          if (t < -tol / lr) or (t > 1 + tol / lr) or (u < -tol / lq) or (u > 1 + tol / lq) then continue;
          var tc := clamp(t, 0, 1);
          var p: TVec := [a[0] + r[0] * tc, a[1] + r[1] * tc];
          if (p[0] < 0) or (p[1] < 0) or (p[0] > ext) or (p[1] > ext) then continue;
          var ea := 2; if atEnd(lb, p) then ea := 1;
          var eb := 2; if atEnd(la, p) then eb := 1;
          hits[idx[x]].Add(hit(p, idx[y], ea, lb.cls, halfOf(lb, urban)));
          hits[idx[y]].Add(hit(p, idx[x], eb, la.cls, halfOf(la, urban)));
        end;
      end;
    end;
  end;
  result := [];
  for var li := 0 to nr - 1 do
  begin
    var h := hits[li];
    var l := lineAt(vt, li);
    var &out: TJuncList := [];
    var used: array of Boolean := [];
    for var i := 0 to h.Length - 1 do used.Add(false);
    for var i := 0 to h.Length - 1 do
    begin
      if used[i] then continue;
      var p := h[i].p;
      var j := TJunc.Create;
      if atEnd(l, p) then j.legs := 1 else j.legs := 2;
      j.best := l.cls;
      j.worst := l.cls;
      j.half := halfOf(l, urban);
      var seen: TIntArray := [];
      for var k := i to h.Length - 1 do
        if not used[k] and (Hypot2(h[k].p[0] - p[0], h[k].p[1] - p[1]) < 4 / um) then
        begin
          used[k] := true;
          if seen.IndexOf(h[k].other) < 0 then
          begin
            seen.Add(h[k].other);
            j.legs := Min(255, j.legs + h[k].legs);
            j.best := Min(j.best, h[k].cls);
            j.worst := Max(j.worst, h[k].cls);
            j.half := Max(j.half, h[k].half);
          end;
        end;
      var ja := TJuncAt.Create;
      ja.p := p;
      ja.j := j;
      &out.Add(ja);
    end;
    result.Add(&out);
  end;
end;

function redundant(vt: Variant; urban: Boolean; um: Float): array of Boolean;
  function ground(l: TRoadLine): Boolean;
  begin
    result := (l.brunnel = 0) and (l.layer = 0) and (l.cls <= RC_SERVICE) and (l.pts.Length >= 2);
  end;
begin
  var n := roadCount(vt);
  var skip: array of Boolean := [];
  var hw: TFloatArray := []; var bb: array of TFloatArray := [];
  for var i := 0 to n - 1 do
  begin
    skip.Add(false);
    var l := lineAt(vt, i);
    hw.Add((cfg(l, urban).drive * 0.5) / um);
    bb.Add(bboxOf(l.pts));
  end;
  var step := 3 / um;
  for var i := 0 to n - 1 do
  begin
    var li := lineAt(vt, i);
    if not ground(li) then continue;
    var rivals: TIntArray := [];
    for var j := 0 to n - 1 do
    begin
      var lj := lineAt(vt, j);
      if (j = i) or not ground(lj) or (lj.layer <> li.layer) or not ((lj.cls < li.cls) or ((lj.cls = li.cls) and (j < i))) then continue;
      if (bb[i][0] > bb[j][2] + hw[j]) or (bb[j][0] - hw[j] > bb[i][2]) or (bb[i][1] > bb[j][3] + hw[j]) or (bb[j][1] - hw[j] > bb[i][3]) then continue;
      rivals.Add(j);
    end;
    if rivals.Length = 0 then continue;
    var total := 0; var covered := 0;
    for var k := 0 to li.pts.Length - 2 do
    begin
      var a := li.pts[k]; var b := li.pts[k + 1];
      var m := Max(1, Ceil(Hypot2(b[0] - a[0], b[1] - a[1]) / step));
      for var s := 0 to m - 1 do
      begin
        var t := (s + 0.5) / m;
        var p: TVec := [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
        total := total + 1;
        for var j in rivals do
          if nearPolyline(lineAt(vt, j).pts, p, hw[j] * 0.6) then
          begin
            covered := covered + 1;
            break;
          end;
      end;
    end;
    if (total >= 3) and (covered >= 0.8 * total) then skip[i] := true;
  end;
  result := skip;
end;

function lampSpec(cls: Integer): TFloatArray;
begin
  if cls <= RC_TRUNK then result := [48.0, 11.0, 0.4, 2.5] else result := [36.0, 8.0, 1.5, 1.8];
end;

function POLE: TFloatArray; begin result := [96.0, 100.0, 102.0, K_PLAIN]; end;
function POLE_STY: TFloatArray; begin result := [70.0, 0.0, 150.0, 0.0]; end;

// Growable road vertex / index arrays.
type
  TRoadMesh = class
  public
    f: Variant;
    n: Integer;
    idx: TIntArray;
    radius: Float;
    constructor Create;
    function push(const p: TVec; q0, q1, q2, q3: Float; kind: Integer): Integer;
  end;

constructor TRoadMesh.Create;
begin
  f := F32(RV * 4096);
  n := 0;
  idx := [];
  radius := 0;
end;

function TRoadMesh.push(const p: TVec; q0, q1, q2, q3: Float; kind: Integer): Integer;
begin
  if (n + 1) * RV > ArrLen(f) then
  begin
    var g := F32(ArrLen(f) * 2);
    g.set(f);
    f := g;
  end;
  var o := n * RV;
  f[o] := p[0];
  f[o + 1] := p[1];
  f[o + 2] := p[2];
  f[o + 3] := q0;
  f[o + 4] := q1;
  f[o + 5] := q2;
  f[o + 6] := q3;
  f[o + 7] := kind;
  var r := Hypot3(p[0], p[1], p[2]);
  if r > radius then radius := r;
  result := n;
  n := n + 1;
end;

function bit(b: Boolean): Integer; begin if b then result := 1 else result := 0; end;

function sameRef(a, b: Variant): Boolean;
begin
  asm @result = (@a) === (@b); end;
end;

function keyMod32(k: Float): Integer;
begin
  asm @result = (@k) % 4294967296; end;
end;

type
  TPad = class
  public
    p: TVec;
    radius: Float;
    best: Integer;
  end;
  TStopAt = class
  public
    s: Float;
    j: TJunc;
  end;
  TMid = class
  public
    key: Float;
    path: Integer;
    s: Float;
  end;

// the state shared by one buildRoads call (the JS closures)
type
  TRoadBuild = class
  public
    cx: TCtx;
    mesh: TMesh;
    built: Variant;
    ext, um: Float;
    k: Float;
    // the current span
    n: Integer;
    pts, nrm: TVecArray;
    cum: Variant;
    zs: TFloatArray;
    isBridge: Boolean;
    function free(const p: TVec): Boolean;
    procedure anchorAt(const m: TVec; z: Float);
    function side(i: Integer; s, w: Float): TVec;
    // [p, nl, d, z] at a distance along the span
    procedure at(s: Float; var p, nl, d: TVec; var z: Float);
    // where a post stands: false if there is a building
    function stand(const p, nl: TVec; off, deckZ: Float; var m: TVec; var z: Float): Boolean;
  end;

function TRoadBuild.free(const p: TVec): Boolean;
begin
  var bx := MathFloor(p[0] * k); var by := MathFloor(p[1] * k);
  result := (p[0] >= 0) and (p[1] >= 0) and (bx < RASTER) and (by < RASTER) and not (Truthy(built) and (JNum(built[by * RASTER + bx]) <> 0));
end;

procedure TRoadBuild.anchorAt(const m: TVec; z: Float);
begin
  var q := cx.posM(m, z);
  mesh.anchor := [clamp(MathRound(q[0] * 8), -32767, 32767), clamp(MathRound(q[1] * 8), -32767, 32767), clamp(MathRound(q[2] * 8), -32767, 32767)];
end;

function TRoadBuild.side(i: Integer; s, w: Float): TVec;
begin
  result := [pts[i][0] + (nrm[i][0] * s * w) / um, pts[i][1] + (nrm[i][1] * s * w) / um];
end;

procedure TRoadBuild.at(s: Float; var p, nl, d: TVec; var z: Float);
begin
  var i := 0;
  while (i < n - 2) and (JNum(cum[i + 1]) <= s) do i := i + 1;
  var c0 := JNum(cum[i]); var c1 := JNum(cum[i + 1]);
  var t := clamp((s - c0) / Max(c1 - c0, 1e-3), 0, 1);
  p := [pts[i][0] + (pts[i + 1][0] - pts[i][0]) * t, pts[i][1] + (pts[i + 1][1] - pts[i][1]) * t];
  d := v2norm([pts[i + 1][0] - pts[i][0], pts[i + 1][1] - pts[i][1]]);
  nl := [d[1], -d[0]];
  z := zs[i] + (zs[i + 1] - zs[i]) * t;
end;

function TRoadBuild.stand(const p, nl: TVec; off, deckZ: Float; var m: TVec; var z: Float): Boolean;
begin
  var q: TVec := [p[0] + (nl[0] * off) / um, p[1] + (nl[1] * off) / um];
  if not free(q) then exit(false);
  m := cx.metres(q);
  if isBridge then z := deckZ else z := cx.ground(q);
  result := true;
end;

function prio(c: Integer): Integer;
begin
  if c = RC_PATH then result := 0
  else if c = RC_TRACK then result := 1
  else if c = RC_RAIL then result := 2
  else result := 12 - c;
end;

function quadUV(a0, a1, b0, b1, c0, c1, d0, d1: Float): TVecArray;
begin
  result := [V2(a0, a1), V2(b0, b1), V2(c0, c1), V2(d0, d1)];
end;

function buildRoads(cx: TCtx; vt: Variant; mesh: TMesh; built: Variant; nbr: Variant): Variant;
begin
  var B := TRoadBuild.Create;
  B.cx := cx;
  B.mesh := mesh;
  B.built := built;
  var ext := cx.ext; var um := cx.unitM;
  B.ext := ext;
  B.um := um;
  var urban := ArrLen(vt.buildings) > 150;
  var yellow := cx.lon < -30;
  var left := drivesLeft(cx.lat, cx.lon);
  var rm := TRoadMesh.Create;
  var paths := NewArr;
  var totalLen: Float := 0;
  var ownBridges := bridgePieces(vt);
  var dup := redundant(vt, urban, um);
  var wm := waterMask(vt, um);
  var nr := roadCount(vt);
  var order: TIntArray := [];
  var prios: TIntArray := [];
  for var i := 0 to nr - 1 do
  begin
    order.Add(i);
    prios.Add(prio(lineAt(vt, i).cls));
  end;
  asm (@order).sort((a, b) => (@prios)[a] - (@prios)[b]); end;
  var upv := cx.up([0.0, 0.0, 0.0]);
  var junc := junctions(vt, urban, um);
  var nLamps := 0; var nSignals := 0;
  B.k := RASTER / ext;

  // Junction aprons: fill the wedges between independently laid ribbons.
  var pads: array of TPad := [];
  for var entries in junc do
    for var ja in entries do
    begin
      var p := ja.p; var node := ja.j;
      if node.legs < 3 then continue;
      var ex: TPad := nil;
      for var q in pads do
        if Hypot2(q.p[0] - p[0], q.p[1] - p[1]) < 3 / um then
        begin
          ex := q;
          break;
        end;
      if Assigned(ex) then
      begin
        ex.radius := Max(ex.radius, node.half + 2);
        ex.best := Min(ex.best, node.best);
      end
      else
      begin
        var np := TPad.Create;
        np.p := p;
        np.radius := node.half + 2;
        np.best := node.best;
        pads.Add(np);
      end;
    end;
  for var padI := 0 to Min(pads.Length, 2048) - 1 do
  begin
    var p := pads[padI].p; var radius := pads[padI].radius; var cls := pads[padI].best;
    var kind := cls or (bit(yellow) shl 5) or (bit(left) shl 13);
    var c := rm.push(cx.pos(p, cx.ground(p) + 0.15), 0, 0, radius, 1e4, kind);
    var count := 16;
    for var i := 0 to count do
    begin
      var a := (i / count) * PI * 2;
      var off: TVec := [Cos(a) * radius, Sin(a) * radius];
      var q: TVec := [p[0] + off[0] / um, p[1] + off[1] / um];
      rm.push(cx.pos(q, cx.ground(q) + 0.15), off[0], 0, radius, 1e4, kind);
    end;
    for var i := 0 to count - 1 do
    begin
      rm.idx.Add(c);
      rm.idx.Add(c + i + 1);
      rm.idx.Add(c + i + 2);
    end;
  end;

  var mids: array of TMid := [];
  for var li in order do
  begin
    if dup[li] then continue;
    var line := lineAt(vt, li);
    var cf := cfg(line, urban);
    var walkW: Float := 0;
    if cf.walk then walkW := 1.9;
    var half := cf.drive * 0.5 + walkW;
    for var piece0 in clip(line.pts, ext) do
    begin
      var spans: array of TSpan;
      if line.brunnel = 0 then spans := waterSpans(piece0, wm, ext, um) else spans := [span(piece0, false)];
      for var sp0 in spans do
      begin
        var piece := sp0.pts; var autoBridge := sp0.bridge;
        var isBridge := ((line.brunnel = 1) or autoBridge) and (line.cls <> RC_PATH) and (line.cls <> RC_TRACK);
        B.isBridge := isBridge;
        var lit := urban and (line.brunnel <> 2) and (line.cls <= RC_MINOR) and (cf.walk or ((line.cls <= RC_TRUNK) and not line.ramp) or isBridge);
        var kind := line.cls or (bit(line.oneway) shl 4) or (bit(yellow) shl 5) or (bit(cf.walk) shl 6) or (cf.lanes shl 8) or (bit(cf.parking) shl 12) or (bit(left) shl 13) or (bit(lit) shl 14);
        // resample to at most ~9 m between points so the ribbon follows the ground
        var pts: TVecArray := []; var orig: TIntArray := [];
        for var q := 0 to piece.Length - 2 do
        begin
          var a := piece[q]; var b := piece[q + 1];
          var l := Hypot2(b[0] - a[0], b[1] - a[1]) * um;
          if (l < 0.05) and (q + 2 < piece.Length) then continue;
          var nn := Max(1, Ceil(l / 9));
          orig.Add(pts.Length);
          for var j := 0 to nn - 1 do
          begin
            var t := j / nn;
            pts.Add([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]);
          end;
        end;
        pts.Add(piece[piece.Length - 1]);
        if pts.Length < 2 then continue;
        var n := pts.Length;
        var cum := F32(n);
        for var i := 1 to n - 1 do cum[i] := JNum(cum[i - 1]) + Hypot2(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]) * um;
        var len := JNum(cum[n - 1]);
        if len < 0.5 then continue;
        var edges: TIntArray := [edgeOf(pts[0], ext), edgeOf(pts[n - 1], ext)];
        // junctions where this road gives way: [distance along, node]
        var stopsAt: array of TStopAt := [];
        for var ja in junc[li] do
        begin
          var p := ja.p; var j := ja.j;
          if not stops(j, line.cls, urban) then continue;
          var bd := 2 / um; var bs: Float := 0;
          for var i := 0 to n - 2 do
          begin
            var a := pts[i]; var b := pts[i + 1];
            var dx := b[0] - a[0]; var dy := b[1] - a[1];
            var t := clamp(((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / Max(dx * dx + dy * dy, 1e-9), 0, 1);
            var d := Hypot2(a[0] + dx * t - p[0], a[1] + dy * t - p[1]);
            if d < bd then
            begin
              bd := d;
              bs := JNum(cum[i]) + (JNum(cum[i + 1]) - JNum(cum[i])) * t;
            end;
          end;
          if bd < 2 / um then
          begin
            var sa := TStopAt.Create;
            sa.s := bs;
            sa.j := j;
            stopsAt.Add(sa);
          end;
        end;
        // left-pointing unit normals (x east, y south) with mitred corners
        var nrm: TVecArray := [];
        var dir := function (a, b: Integer): TVec begin result := v2norm([pts[b][0] - pts[a][0], pts[b][1] - pts[a][1]]); end;
        for var i := 0 to n - 1 do
        begin
          var d0, d1: TVec;
          if i > 0 then d0 := dir(i - 1, i) else d0 := dir(0, 1);
          if i + 1 < n then d1 := dir(i, i + 1) else d1 := dir(n - 2, n - 1);
          var m := v2norm([d0[0] + d1[0], d0[1] + d1[1]]);
          if (m[0] = 0) and (m[1] = 0) then m := d0;
          var s := 1 / Max(v2dot(m, d0), 0.55);
          nrm.Add([m[1] * s, -m[0] * s]);
        end;
        B.n := n;
        B.pts := pts;
        B.nrm := nrm;
        B.cum := cum;

        // surface height along the centreline
        var zs: TFloatArray := [];
        for var p in pts do zs.Add(cx.ground(p));
        var pre: Float := 0;
        if isBridge then
        begin
          var me := -1;
          for var bi := 0 to ArrLen(ownBridges) - 1 do
            if sameRef(ownBridges[bi][0], Variant(piece[0])) and (ArrLen(ownBridges[bi]) = piece.Length) then
            begin
              me := bi;
              break;
            end;
          var ea := bridgeEnd(cx, nbr, ownBridges, pts[0], me);
          var eb := bridgeEnd(cx, nbr, ownBridges, pts[n - 1], me);
          var total := ea[0] + len + eb[0];
          var za := ea[1]; var zb := eb[1];
          var camber := Min(total * 0.012, 5);
          pre := ea[0];
          for var i := 0 to n - 1 do
          begin
            var t := (ea[0] + JNum(cum[i])) / total;
            var clear := Max(Sin(PI * t), 0) * 6;
            zs[i] := Max(za + (zb - za) * t + camber * 4 * t * (1 - t), zs[i] + clear);
          end;
        end
        else
        begin
          var grade: Float;
          if line.cls = RC_MOTORWAY then grade := 0.06
          else if line.cls = RC_TRUNK then grade := 0.08
          else if (line.cls = RC_PRIMARY) or (line.cls = RC_SECONDARY) then grade := 0.09
          else grade := 0.12;
          zs := gradeProfile(zs, cum, grade);
        end;
        B.zs := zs;
        var endd := function (i: Integer): Float
          begin
            var m: Float := 1e4;
            for var sa in stopsAt do m := Min(m, Abs(JNum(cum[i]) - sa.s) - (sa.j.half - half));
            result := m;
          end;

        if line.brunnel <> 2 then
        begin
          if isBridge then
          begin
            // solid deck with parapets, soffit and piers, in the building mesh (every level of detail)
            var thick: Float := 1.0;
            if len + pre > 300 then thick := 1.8;
            var grey: TFloatArray := [150, 148, 142, K_PLAIN];
            var deck: TFloatArray := [52, 52, 54, K_PLAIN];
            var sty: TFloatArray := [90, 0, 120, 0];
            var i0 := mesh.idx[MAIN].Length;
            B.anchorAt(cx.metres(pts[n shr 1]), zs[n shr 1]);
            for var i := 0 to n - 2 do
            begin
              var c := function (q: Integer; s, dz: Float): TVec begin result := cx.pos(B.side(q, s, half), zs[q] + dz); end;
              var al0 := pre + JNum(cum[i]); var al1 := pre + JNum(cum[i + 1]);
              mesh.poly(MAIN, [c(i, 1, 0), c(i, -1, 0), c(i + 1, -1, 0), c(i + 1, 1, 0)], quadUV(-half, al0, half, al0, half, al1, -half, al1), deck, sty, upv);
              var sides: TFloatArray := [1.0, -1.0];
              for var s in sides do
              begin
                mesh.poly(MAIN, [c(i, s, -thick), c(i + 1, s, -thick), c(i + 1, s, 0.9), c(i, s, 0.9)], quadUV(al0, 0, al1, 0, al1, 1.9, al0, 1.9), grey, sty, []);
                mesh.poly(MAIN, [c(i, s, 0.92), c(i + 1, s, 0.92), c(i + 1, s, 1.08), c(i, s, 1.08)], quadUV(al0, 0, al1, 0, al1, 0.16, al0, 0.16), [172, 174, 173, K_PLAIN], sty, upv);
              end;
              mesh.poly(MAIN, [c(i, 1, -thick), c(i, -1, -thick), c(i + 1, -1, -thick), c(i + 1, 1, -thick)], quadUV(0, al0, 1, al0, 1, al1, 0, al1), grey, sty, []);
            end;
            var total := pre + len;
            var sp: Float := 34;
            if total > 400 then sp := 130;
            var next := Ceil(pre / sp) * sp;
            for var i := 0 to n - 2 do
            begin
              while (next >= pre + JNum(cum[i])) and (next < pre + JNum(cum[i + 1])) do
              begin
                var g := cx.ground(pts[i]);
                if zs[i] - g > 3.5 then
                begin
                  var m := cx.metres(pts[i]);
                  var nn := v2norm(nrm[i]);
                  var t: TVec := [nn[1], -nn[0]];
                  var big := sp > 100;
                  var kb: Float := 0.55; var kt: Float := 0.7;
                  if big then begin kb := 0.9; kt := 2.6; end;
                  mesh.boxm(cx, MAIN, m, v2mul(nn, half + 0.7), v2mul(t, 2.1), zs[i] - thick - 0.18, zs[i] - thick + 0.22, [142, 141, 136, K_PLAIN], [40, 0, 110, 0], []);
                  mesh.boxm(cx, MAIN, m, v2mul(nn, half * kb), v2mul(t, kt), g - 3, zs[i] - thick - 0.18, grey, [40, 0, 110, 0], []);
                end;
                next := next + sp;
              end;
            end;
            // the deck stays at every distance: its triangles in the far level too
            var ix := mesh.idx[MAIN];
            for var q := i0 to ix.Length - 1 do mesh.idx[FAR].Add(ix[q]);
            // the road on the deck, a little raised
            var v0 := rm.n;
            for var i := 0 to n - 1 do
            begin
              var e := endd(i);
              rm.push(cx.pos(B.side(i, 1, half), zs[i] + 0.08), -half, pre + JNum(cum[i]), half, e, kind);
              rm.push(cx.pos(B.side(i, -1, half), zs[i] + 0.08), half, pre + JNum(cum[i]), half, e, kind);
            end;
            for var i := 0 to n - 2 do
            begin
              var a := v0 + i * 2;
              rm.idx.Add(a); rm.idx.Add(a + 1); rm.idx.Add(a + 2);
              rm.idx.Add(a + 1); rm.idx.Add(a + 3); rm.idx.Add(a + 2);
            end;
          end
          else
          begin
            // ribbon on the ground: each edge takes its own height so it lies on slopes
            var v0 := rm.n;
            for var i := 0 to n - 1 do
            begin
              var e := endd(i);
              var sides: TFloatArray := [1.0, -1.0];
              for var s in sides do
              begin
                var p := B.side(i, s, half);
                // (the edge follows the ground across, the centre the graded profile)
                var z := Max(zs[i], cx.ground(p) - 0.3);
                rm.push(cx.pos(p, z + 0.12), -s * half, JNum(cum[i]), half, e, kind);
              end;
            end;
            for var i := 0 to n - 2 do
            begin
              var a := v0 + i * 2;
              rm.idx.Add(a); rm.idx.Add(a + 1); rm.idx.Add(a + 2);
              rm.idx.Add(a + 1); rm.idx.Add(a + 3); rm.idx.Add(a + 2);
            end;
          end;
          // street furniture: lights along the road, signals where it meets a big one
          if lit then
          begin
            var ls := lampSpec(line.cls);
            var sp := ls[0]; var h := ls[1]; var inset := ls[2]; var arm := ls[3];
            var j := Max(Ceil(pre / sp - 0.5), 0);
            while ((j + 0.5) * sp - pre < len) and (nLamps < MAX_LAMPS) do
            begin
              var p, nl, d: TVec; var deckZ: Float;
              B.at((j + 0.5) * sp - pre, p, nl, d, deckZ);
              var sgn := -1;
              if j mod 2 = 0 then sgn := 1;
              var m: TVec; var z: Float;
              if B.stand(p, nl, sgn * (half - inset), deckZ, m, z) then
              begin
                var toward := v2mul(nl, -sgn);
                B.anchorAt(m, z);
                mesh.boxm(cx, DET, m, v2mul(toward, 0.09), v2mul(d, 0.09), z - 0.4, z + h, POLE, POLE_STY, []);
                // arm and lamp head in one: glowing underneath and at the sides (shaders kind 4)
                mesh.boxm(cx, DET, v2add(m, v2mul(toward, arm * 0.55)), v2mul(toward, arm * 0.55), v2mul(d, 0.15), z + h - 0.22, z + h + 0.02, [255, 196, 120, K_STREET], [0, 0, 0, 0], [70, 72, 74, K_PLAIN]);
                nLamps := nLamps + 1;
              end;
              j := j + 1;
            end;
          end;
          // signals face the traffic arriving at each junction
          var kerb := half - walkW;
          if cf.lanes > 0 then
            for var sa in stopsAt do
            begin
              var sj := sa.s; var j := sa.j;
              if not signalled(j, urban) or (nSignals >= MAX_SIGNALS) then continue;
              var dirs: TIntArray := [1, -1];
              for var dirn in dirs do
              begin
                var s := sj - dirn * (j.half + 4.9);
                if (s < 2) or (s > len - 2) or (line.oneway and (dirn < 0)) then continue;
                var p, nl, d: TVec; var deckZ: Float;
                B.at(s, p, nl, d, deckZ);
                var sgn := -1;
                if (dirn < 0) <> left then sgn := 1;
                var m: TVec; var z: Float;
                if not B.stand(p, nl, sgn * (kerb + 0.5), deckZ, m, z) then continue;
                var jp, jn, jd: TVec; var jz: Float;
                B.at(sj, jp, jn, jd, jz);
                var key := nodeKey(cx.id, jp, ext);
                var axis := Floor(ArcTan2(d[1], d[0]) / RT(PI / 2) + 0.5) and 1;
                var seed := (Floor(hash(keyMod32(key), 7) * 127) or (axis shl 7)) and 255;
                var toward := v2mul(nl, -sgn);
                var mast: Float := 0;
                if kerb > 5 then mast := kerb * 0.6;
                B.anchorAt(m, z);
                var dark: TFloatArray := [28, 30, 30, K_PLAIN];
                var head := procedure (const c: TVec; z0: Float)
                  begin
                    mesh.boxm(cx, DET, c, v2mul(toward, 0.18), v2mul(d, 0.18), z0, z0 + 1.05, [20, 20, 20, K_STREET], [seed, 1, 0, 0], dark);
                  end;
                if mast > 0 then
                begin
                  mesh.boxm(cx, DET, m, v2mul(toward, 0.1), v2mul(d, 0.1), z - 0.4, z + 6.3, POLE, POLE_STY, []);
                  mesh.boxm(cx, DET, v2add(m, v2mul(toward, mast * 0.5)), v2mul(toward, mast * 0.5), v2mul(d, 0.07), z + 6.1, z + 6.3, POLE, POLE_STY, []);
                  head(v2add(m, v2mul(toward, mast)), z + 5.05);
                end
                else
                begin
                  mesh.boxm(cx, DET, m, v2mul(toward, 0.07), v2mul(d, 0.07), z - 0.4, z + 3.2, POLE, POLE_STY, []);
                  head(m, z + 3.2);
                end;
                nSignals := nSignals + 1;
              end;
            end;
        end;

        if cf.cars then
        begin
          var lanesAll := Max(cf.lanes, 1);
          var pk: Float := 0;
          if cf.parking then pk := 4.4;
          var driveHalf := (cf.drive - pk) * 0.5;
          var laneW := Min((2 * driveHalf) / lanesAll, 3.7);
          var pathI := ArrLen(paths);
          for var q := 1 to orig.Length - 1 do
          begin
            var md := TMid.Create;
            md.key := nodeKey(cx.id, pts[orig[q]], ext);
            md.path := pathI;
            md.s := JNum(cum[orig[q]]);
            mids.Add(md);
          end;
          totalLen := totalLen + len;
          var PP := F32(n * 3);
          var lift: Float := 0.14;
          if isBridge then lift := 0.02;
          for var i := 0 to n - 1 do PP.set(cx.pos(pts[i], zs[i] + lift), i * 3);
          var lanes := lanesAll;
          if not line.oneway then lanes := Max(lanesAll shr 1, 1);
          var parkOff: Float := 0;
          if cf.parking then parkOff := driveHalf + 1.1;
          var keepClear := NewArr;
          for var sa in stopsAt do keepClear.push([sa.s, sa.j.half + 6.5]);
          var nodes: TFloatArray := [nodeKey(cx.id, pts[0], ext), nodeKey(cx.id, pts[n - 1], ext)];
          paths.push(O(['pts', PP, 'cum', cum, 'len', len, 'cls', line.cls, 'oneway', line.oneway, 'lanes', lanes, 'laneW', laneW,
            'parkOff', parkOff, 'speed', cf.speed, 'hidden', line.brunnel = 2, 'nodes', nodes, 'edge', edges, 'junctions', NewArr, 'keepClear', keepClear]));
        end;
      end;
    end;
  end;
  // side roads joining part-way along a through road
  var ends: Variant;
  asm @ends = new Map(); end;
  for var i := 0 to ArrLen(paths) - 1 do
    for var e := 0 to 1 do
    begin
      var kk := paths[i].nodes[e];
      if not Truthy(ends.has(kk)) then asm (@ends).set(@kk, new Set()); end;
      ends.get(kk).add(i);
    end;
  for var md in mids do
  begin
    var st := ends.get(md.key);
    var pathI := md.path;
    var other := false;
    asm if (@st) for (const x of @st) if (x !== (@pathI)) { @other = true; break; } end;
    if other then paths[pathI].junctions.push([md.s, md.key]);
  end;
  var net := O(['paths', paths, 'left', left, 'totalLen', totalLen]);
  var idx := U32(0);
  var ri := rm.idx;
  asm @idx = new Uint32Array(@ri); end;
  result := O(['verts', rm.f.slice(0, rm.n * RV), 'idx', idx, 'radius', rm.radius, 'net', net, 'lamps', nLamps, 'signals', nSignals]);
end;

procedure samplePath(p: TRoadPath; s: Float; var &out: TFloatArray);
begin
  s := clamp(s, 0, p.len);
  var cum := p.cum;
  var lo := 0; var hi := ArrLen(cum) - 1;
  while hi - lo > 1 do
  begin
    var m := (lo + hi) shr 1;
    if JNum(cum[m]) <= s then lo := m else hi := m;
  end;
  var i := Min(lo, ArrLen(cum) - 2);
  var PT := p.pts;
  var l := Max(JNum(cum[i + 1]) - JNum(cum[i]), 1e-4);
  var t := (s - JNum(cum[i])) / l;
  for var c := 0 to 2 do
  begin
    var a := JNum(PT[i * 3 + c]); var b := JNum(PT[i * 3 + 3 + c]);
    &out[c] := a + (b - a) * t;
    &out[3 + c] := (b - a) / l;
  end;
end;

// ---------------------------------------------------------------- cars, shared with sw.detail.cars
function paint(h: Float): TFloatArray;
begin
  var cols: array of TFloatArray;
  asm @cols = [[0.8, 0.8, 0.78], [0.015, 0.015, 0.018], [0.16, 0.17, 0.18], [0.45, 0.46, 0.47], [0.02, 0.06, 0.22], [0.35, 0.02, 0.02], [0.03, 0.1, 0.05], [0.3, 0.22, 0.12], [0.55, 0.3, 0.02], [0.6, 0.48, 0.03]]; end;
  var ws: TFloatArray := [0.24, 0.19, 0.17, 0.13, 0.09, 0.08, 0.03, 0.03, 0.02, 0.02];
  var acc: Float := 0;
  for var i := 0 to ws.Length - 1 do
  begin
    acc := acc + ws[i];
    if h < acc then exit(cols[i]);
  end;
  result := cols[0];
end;

function carModel(h: Float; bigRoad: Boolean): Integer;
begin
  var table: TFloatArray;
  if bigRoad then table := [0.26, 0.14, 0.24, 0.1, 0.1, 0.03, 0.03, 0.1] else table := [0.3, 0.2, 0.26, 0.08, 0.07, 0.04, 0.02, 0.03];
  var acc: Float := 0;
  for var m := 0 to table.Length - 1 do
  begin
    acc := acc + table[m];
    if h < acc then exit(m);
  end;
  result := 0;
end;

function dot3(const a, b: TVec): Float; begin result := a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; end;
function norm3(const a: TVec): TVec;
begin
  var l := Hypot3(a[0], a[1], a[2]);
  if not ((l > 0) or (l < 0)) then l := 1;
  result := [a[0] / l, a[1] / l, a[2] / l];
end;

function parkSeed(k, x, y: Integer): Integer;
begin
  asm @result = (Math.imul(@k, 747796405) ^ Math.imul(@x, 31) ^ (@y)) >>> 0; end;
end;

function pathAt(net: Variant; i: Integer): TRoadPath;
begin
  asm @result = (@net).paths[@i]; end;
end;

function parkCars(cx: TCtx; net: Variant; hoods: THoods; built: Variant): Variant;
begin
  var &out: TFloatArray := [];
  var up0 := cx.up([0.0, 0.0, 0.0]);
  var s6: TFloatArray := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
  var count := 0;
  var left := Truthy(net.left);
  for var pathI := 0 to ArrLen(net.paths) - 1 do
  begin
    var p := pathAt(net, pathI);
    if (p.parkOff = 0) or p.hidden or (p.len < 30) then continue;
    for var si := 0 to 1 do
    begin
      var side := 1 - 2 * si;
      var seed := parkSeed(pathI * 2 + si, cx.id.x, cx.id.y);
      var s := 10 + hash(seed, 0) * 6;
      var j := 0;
      while s < p.len - 10 do
      begin
        j := j + 1;
        var h := hash(seed, j * 4);
        samplePath(p, s, s6);
        var t: TVec := [s6[3], s6[4], s6[5]];
        var r: TVec := [t[1] * up0[2] - t[2] * up0[1], t[2] * up0[0] - t[0] * up0[2], t[0] * up0[1] - t[1] * up0[0]];
        var rl := Hypot3(r[0], r[1], r[2]);
        if not ((rl > 0) or (rl < 0)) then rl := 1;
        r := [r[0] / rl, r[1] / rl, r[2] / rl];
        var pos: TVec := [s6[0] + r[0] * side * p.parkOff, s6[1] + r[1] * side * p.parkOff, s6[2] + r[2] * side * p.parkOff];
        // back to tile units for the neighbourhood maps
        var e := norm3([-up0[1], up0[0], 0]);
        var nn: TVec := [up0[1] * e[2] - up0[2] * e[1], up0[2] * e[0] - up0[0] * e[2], up0[0] * e[1] - up0[1] * e[0]];
        var u := cx.units([dot3(pos, e), -dot3(pos, nn)]);
        var hood := hoods.at(cx, u);
        var fill := clamp((hood.cover - 0.06) / 0.25, 0, 0.85);
        var k := RASTER / cx.ext;
        var bx := MathFloor(u[0] * k); var by := MathFloor(u[1] * k);
        var clear := (bx >= 1) and (by >= 1) and (bx < RASTER - 1) and (by < RASTER - 1) and not (Truthy(built) and (JNum(built[by * RASTER + bx]) <> 0));
        var crossing := false;
        for var i := 0 to ArrLen(p.keepClear) - 1 do
          if Abs(s - JNum(p.keepClear[i][0])) < JNum(p.keepClear[i][1]) then
          begin
            crossing := true;
            break;
          end;
        if (h < fill) and clear and not crossing and (count < 2600) then
        begin
          var model := Min(carModel(hash(seed, j * 4 + 1), false), 5);
          var facing := t;
          if ((side > 0) = left) and not p.oneway then facing := [-t[0], -t[1], -t[2]];
          var col := paint(hash(seed, j * 4 + 2));
          &out.Add(pos[0] - up0[0] * 0.02);
          &out.Add(pos[1] - up0[1] * 0.02);
          &out.Add(pos[2] - up0[2] * 0.02);
          &out.Add(facing[0]);
          &out.Add(facing[1]);
          &out.Add(facing[2]);
          &out.Add(model);
          &out.Add(col[0]);
          &out.Add(col[1]);
          &out.Add(col[2]);
          count := count + 1;
        end;
        s := s + RT(5.6 + hash(seed, j * 4 + 3) * 2.5);
      end;
    end;
  end;
  result := F32(Variant(&out));
end;

function packNet(net: Variant): Variant;
begin
  result := O(['left', net.left, 'totalLen', net.totalLen, 'paths', net.paths]);
end;

end.
