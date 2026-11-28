unit sw.airfield.geo;

// 1:1 port of NativeJS/src/airfield/geo.js
// Airports, beyond the parsing in sw.airports (port of src/airports.rs):
// the full database (lit, concrete, scheduled), `near` / `owner` /
// `runwayMeta`, and `buildGeo`, which joins the database with the
// OpenStreetMap aeroway layer of the vector tiles into one airfield in a
// local east/north frame: runways (with which end is which, displaced
// thresholds and marking class), taxiways, aprons, gates, helipads, the taxi
// graph, holding positions and parking stands. Pure functions (no fetch), so
// node tests can run them; the worker feeds them the tiles.
//
// A Geo is a plain JS object (it crosses from the worker by structured
// clone), so everything that works on one is a function taking it (Variant).
// The database {apts, grid} is a JS object too. 2D points are [x, y] arrays.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.airfield.models;

const
  DATA_ZOOM = 14;

type
  THeightFn = function(lat, lon: Float): Variant;

function FT: Float;
function v2add(const a, b: TVec): TVec;
function v2sub(const a, b: TVec): TVec;
function v2scale(const a: TVec; s: Float): TVec;
function v2dot(const a, b: TVec): Float;
function v2perp(const a, b: TVec): Float;
function v2len(const a: TVec): Float;
function v2dist(const a, b: TVec): Float;
function v2norm(const a: TVec): TVec;
function v2lerp(const a, b: TVec; t: Float): TVec;
function v2mid(const a, b: TVec): TVec;
// Right of a direction (east, north).
function rightOf(const d: TVec): TVec;
// Compass bearing (degrees) of a local direction.
function bearing(const d: TVec): Float;
function segDist(const p, a, b: TVec): Float;
// Even-odd point in polygon (outer ring and holes): rings is a JS array of rings.
function inPoly(const p: TVec; rings: Variant): Boolean;
function ringArea(r: Variant): Float;
function ringCentroid(r: Variant): TVec;
// Clip a ring to the square [0, ext]^2 (Sutherland-Hodgman).
function clipRing(r: Variant; ext: Float): Variant;
// Clip a polyline to the square [0, ext]^2: the pieces inside (roads.rs `clip`).
function clipLine(pts: Variant; ext: Float): Variant;
// "09L" and "9L" are the same runway.
function normIdent(s: String): String;
// The compass heading (degrees) a runway identifier stands for, if it is a number (else null).
function identHeading(const s: String): Variant;
// [paved, concrete] from the surface code
function surface(const s: String; kind: Integer; len: Float; lighted: Boolean): array of Boolean;
// The whole airports.tsv as the Rust Db: {apts, grid}.
function parseDb(const text: String): Variant;
// A Db from a list of airports (as parseDb makes them).
function makeDb(apts: Variant): Variant;
function longest(a: Variant): Float;
function anyPaved(a: Variant): Boolean;
// How far its pavement may reach from the reference point (m).
function reach(a: Variant): Float;
// Airports within `radius` metres of a spot (degrees), nearest first: [[idx, d]]
function near(db: Variant; lat, lon, radius: Float): Variant;
function findApt(db: Variant; const code: String): Variant;
// Whose pavement is at this spot: the nearest airfield (index or null).
function owner(db: Variant; lat, lon: Float): Variant;
function runwayMeta(db: Variant; lat, lon, brg: Float; const refs: String): Variant;
// Width a taxiway is drawn and levelled with (the map does not say).
function taxiWidth(kind: Integer): Float;
// (distance along from a, distance right of the centreline)
function rwLocal(r: Variant; const p: TVec): TVec;
// Threshold and landing direction of one end: [threshold, dir].
function rwEnd(r: Variant; e: Integer): TVecArray;
// Scale of the painted numbers (1 = the full 18 m).
function markScale(r: Variant): Float;
function hasLetter(r: Variant): Boolean;
// How far from the centreline traffic holds short of a runway.
function holdDist(r: Variant): Float;
// How far past the threshold an arrival aims (the painted aiming point).
function aimDist(L: Float): Float;
function gWorld(g: Variant; const p: TVec; h: Float): TVec;
function gLocal(g: Variant; const w: TVec): TVec;
function gDir3(g: Variant; const d: TVec): TVec;
function gLla(g: Variant; const p: TVec): TVec;
function bilin(grid: Variant; nx, ny: Integer; fx, fy: Float): Float;
// Ground height (m above the sphere) at a local point (raw: the raw height there, or null).
function gH(g: Variant; const p: TVec): Float; overload;
function gH(g: Variant; const p: TVec; raw: Variant): Float; overload;
function gRel(g: Variant; const p: TVec; lift: Float): TVec;
// Which end of which paved runway to use: [ri, e] or null.
function activeRunway(g: Variant; windFrom, wind: Float): Variant;
// Is a local point over a runway's pavement? Which one (index or null).
function onRunway(g: Variant; const p: TVec; margin: Float): Variant;
function gOther(gr: Variant; e, n: Integer): Integer;
function gNearest(gr: Variant; const p: TVec; taxiOnly: Boolean): Variant;
// Shortest way between two nodes, as the nodes passed (or null).
function gPath(gr: Variant; from, &to: Integer): Variant;
// The map tiles (DATA_ZOOM) an airfield may reach into.
function geoTiles(apt: Variant): TTileIdArray;
// Gates (aeroway points, class gate) of a decoded aeroway layer, in its tile units scaled to `ext`.
function gatesOf(layer: Variant; ext: Float = 4096): Variant;
// Put an airfield together from its map tiles: tiles = [{id: TTileId (in a Variant), vt}].
function buildGeo(db: Variant; idx: Integer; tiles: Variant; elev: THeightFn): Variant;
// The taxi graph: taxiway and runway centrelines, joined wherever they meet.
procedure buildGraph(g: Variant);
// Wingspan of each size of aircraft a stand may take.
function SIZE_SPAN: TFloatArray;

implementation

function FT: Float; begin result := 0.3048; end;
function D2R: Float; begin result := PI / 180; end;
function remE(a, b: Float): Float; begin result := FMod(FMod(a, b) + b, b); end;

function v2add(const a, b: TVec): TVec; begin result := [a[0] + b[0], a[1] + b[1]]; end;
function v2sub(const a, b: TVec): TVec; begin result := [a[0] - b[0], a[1] - b[1]]; end;
function v2scale(const a: TVec; s: Float): TVec; begin result := [a[0] * s, a[1] * s]; end;
function v2dot(const a, b: TVec): Float; begin result := a[0] * b[0] + a[1] * b[1]; end;
function v2perp(const a, b: TVec): Float; begin result := a[0] * b[1] - a[1] * b[0]; end;
function v2len(const a: TVec): Float; begin result := Hypot2(a[0], a[1]); end;
function v2dist(const a, b: TVec): Float; begin result := Hypot2(a[0] - b[0], a[1] - b[1]); end;
function v2norm(const a: TVec): TVec;
begin
  var l := Hypot2(a[0], a[1]);
  if l > 1e-9 then result := [a[0] / l, a[1] / l] else result := [0.0, 0.0];
end;
function v2lerp(const a, b: TVec; t: Float): TVec; begin result := [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]; end;
function v2mid(const a, b: TVec): TVec; begin result := [(a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5]; end;

function rightOf(const d: TVec): TVec; begin result := [d[1], -d[0]]; end;

function bearing(const d: TVec): Float;
begin
  result := FMod(FMod(ArcTan2(d[0], d[1]) / D2R, 360) + 360, 360);
end;

function segDist(const p, a, b: TVec): Float;
begin
  var d := v2sub(b, a);
  var t := Max(0, Min(1, v2dot(v2sub(p, a), d) / Max(v2dot(d, d), 1e-6)));
  result := v2dist(v2add(a, v2scale(d, t)), p);
end;

function inPoly(const p: TVec; rings: Variant): Boolean;
begin
  var c := false;
  for var ri := 0 to ArrLen(rings) - 1 do
  begin
    var r := rings[ri];
    var n := ArrLen(r);
    var j := n - 1;
    for var i := 0 to n - 1 do
    begin
      var a := TVec(r[i]); var b := TVec(r[j]);
      if ((a[1] > p[1]) <> (b[1] > p[1])) and (p[0] < ((b[0] - a[0]) * (p[1] - a[1])) / (b[1] - a[1]) + a[0]) then c := not c;
      j := i;
    end;
  end;
  result := c;
end;

function ringArea(r: Variant): Float;
begin
  var a: Float := 0;
  var n := ArrLen(r);
  for var i := 0 to n - 1 do a := a + v2perp(TVec(r[i]), TVec(r[(i + 1) mod n]));
  result := Abs(a) * 0.5;
end;

function ringCentroid(r: Variant): TVec;
begin
  var x: Float := 0; var y: Float := 0;
  var n := ArrLen(r);
  for var i := 0 to n - 1 do
  begin
    x := x + JNum(r[i][0]);
    y := y + JNum(r[i][1]);
  end;
  result := [x / n, y / n];
end;

function clipRing(r: Variant; ext: Float): Variant;
begin
  var cur := r.slice();
  var axes: TIntArray := [0, 0, 1, 1];
  var lims: TFloatArray := [0, ext, 0, ext];
  var less: array of Boolean := [false, true, false, true];
  for var s := 0 to 3 do
  begin
    var axis := axes[s]; var lim := lims[s]; var keepLess := less[s];
    var outv := NewArr;
    var n := ArrLen(cur);
    for var i := 0 to n - 1 do
    begin
      var a := TVec(cur[i]); var b := TVec(cur[(i + 1) mod n]);
      var ia, ib: Boolean;
      if keepLess then begin ia := a[axis] <= lim; ib := b[axis] <= lim; end
      else begin ia := a[axis] >= lim; ib := b[axis] >= lim; end;
      if ia then outv.push(a);
      if ia <> ib then
      begin
        var t := (lim - a[axis]) / (b[axis] - a[axis]);
        outv.push(Arr([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]));
      end;
    end;
    cur := outv;
    if ArrLen(cur) < 3 then exit(NewArr);
  end;
  result := cur;
end;

function clipLine(pts: Variant; ext: Float): Variant;
begin
  var outv := NewArr;
  var cur := NewArr;
  var inside := function (const p: TVec): Boolean
    begin
      result := (p[0] >= 0) and (p[0] <= ext) and (p[1] >= 0) and (p[1] <= ext);
    end;
  var n := ArrLen(pts);
  var i := 0;
  while i + 1 < n do
  begin
    var a := TVec(pts[i]); var b := TVec(pts[i + 1]);
    i := i + 1;
    // Liang-Barsky
    var t0: Float := 0; var t1: Float := 1;
    var dx := b[0] - a[0]; var dy := b[1] - a[1];
    var ok := true;
    var ps: TFloatArray := [-dx, dx, -dy, dy];
    var qs: TFloatArray := [a[0], ext - a[0], a[1], ext - a[1]];
    for var k := 0 to 3 do
    begin
      var p := ps[k]; var q := qs[k];
      if Abs(p) < 1e-12 then
      begin
        if q < 0 then ok := false;
      end else
      begin
        var t := q / p;
        if p < 0 then t0 := Max(t0, t) else t1 := Min(t1, t);
      end;
    end;
    if (not ok) or (t0 > t1) then
    begin
      if ArrLen(cur) >= 2 then outv.push(cur);
      cur := NewArr;
      continue;
    end;
    var pa := Arr([a[0] + dx * t0, a[1] + dy * t0]); var pb := Arr([a[0] + dx * t1, a[1] + dy * t1]);
    if ArrLen(cur) = 0 then cur.push(pa);
    cur.push(pb);
    if (t1 < 1) or not inside(b) then
    begin
      if ArrLen(cur) >= 2 then outv.push(cur);
      cur := NewArr;
    end;
  end;
  if ArrLen(cur) >= 2 then outv.push(cur);
  result := outv;
end;

// ---------------------------------------------------------------- database

function normIdent(s: String): String;
begin
  s := Variant(s).trim().toUpperCase();
  if (s.Length >= 2) and (s[1] = '0') and (s[2] >= '0') and (s[2] <= '9') then result := Variant(s).slice(1)
  else result := s;
end;

function identHeading(const s: String): Variant;
begin
  var m: Variant;
  asm @m = /^\d+/.exec(@s); end;
  if not Truthy(m) then exit(JNull);
  var n := JNum(m[0]);
  if (n >= 1) and (n <= 36) then result := n * 10 else result := JNull;
end;

function startsAny(const u: String; const k: TStrArray): Boolean;
begin
  for var p in k do if Truthy(Variant(u).startsWith(p)) then exit(true);
  result := false;
end;

function surface(const s: String; kind: Integer; len: Float; lighted: Boolean): array of Boolean;
begin
  var u: String := Variant(s).toUpperCase();
  if startsAny(u, ['CON', 'PEM', 'PCC']) then exit([true, true]);
  if startsAny(u, ['ASP', 'BIT', 'TAR', 'PAV', 'MAC', 'ASF', 'SEAL', 'HARD', 'COM', 'COP', 'B']) or (u = 'C') or (u = 'A') then exit([true, false]);
  if startsAny(u, ['TURF', 'GR', 'GVL', 'EARTH', 'DIRT', 'SAND', 'SOIL', 'CLAY', 'SNOW', 'ICE', 'WATER', 'CORAL', 'LAT', 'G', 'S', 'D', 'T']) then exit([false, false]);
  // unknown: big fields are paved, and so are lit or long strips
  result := [(kind >= 1) or lighted or (len > 1100), false];
end;

function posDeg(lat, lon: Float): TVec; begin result := llaToPos(lat * D2R, lon * D2R, 0); end;
function d3(const a, b: TVec): Float; begin result := Hypot3(a[0] - b[0], a[1] - b[1], a[2] - b[2]); end;

function num(s: Variant): Variant;
begin
  asm
    if (@s === undefined || @s === '') @result = null;
    else { const v = Number(@s); @result = Number.isFinite(v) ? v : null; }
  end;
end;

function numOr0(s: Variant): Float;
begin
  result := JNum(Coalesce(num(s), 0));
end;

function latLonOrNull(a, b: Variant): Variant;
begin
  if (not IsNullish(num(a))) and (not IsNullish(num(b))) then result := Arr([num(a), num(b)]) else result := JNull;
end;

function parseDb(const text: String): Variant;
begin
  var apts := NewArr;
  var lines := Variant(text).split(#10);
  for var li := 0 to ArrLen(lines) - 1 do
  begin
    var f := lines[li].split(#9);
    var nf := ArrLen(f);
    var f0 := JStr(f[0]);
    if (f0 = 'A') and (nf >= 11) then
    begin
      var lat := num(f[4]); var lon := num(f[5]);
      if IsNullish(lat) or IsNullish(lon) then continue;
      var a := NewObj;
      a.ident := f[1];
      a.iata := f[2];
      var k := JStr(f[3]);
      if k = 'L' then a.kind := 2 else if k = 'M' then a.kind := 1 else a.kind := 0;
      a.lat := lat; a.lon := lon;
      a.elev := numOr0(f[6]) * FT;
      a.name := f[7]; a.city := f[8]; a.country := f[9];
      a.sched := JStr(f[10]) = '1';
      a.rwys := NewArr;
      apts.push(a);
    end else if (f0 = 'R') and (nf >= 13) and (ArrLen(apts) > 0) then
    begin
      var a := apts[ArrLen(apts) - 1];
      var lighted := JStr(f[4]) = '1';
      var L := numOr0(f[1]) * FT;
      var p := latLonOrNull(f[6], f[7]);
      var q := latLonOrNull(f[10], f[11]);
      if Truthy(p) and Truthy(q) then
      begin
        var d := d3(posDeg(p[0], p[1]), posDeg(q[0], q[1]));
        if (L < 100) or ((d > 200) and (Abs(d - L) > 0.3 * L)) then L := d;
      end;
      var sc := surface(JStr(f[3]), Round(JNum(a.kind)), L, lighted);
      var paved := sc[0]; var concrete := sc[1];
      var w := numOr0(f[2]) * FT;
      var width: Float;
      if (w >= 6) and (w <= 100) then width := w
      else if not paved then width := 25
      else if L >= 2400 then width := 45
      else if L >= 1500 then width := 30
      else if L >= 900 then width := 23
      else width := 18;
      var r := NewObj;
      r.len := L; r.width := width; r.paved := paved; r.concrete := concrete; r.lighted := lighted;
      r.ident := Arr([f[5].toUpperCase(), f[9].toUpperCase()]);
      r.pos := Arr([p, q]);
      r.disp := Arr([numOr0(f[8]) * FT, numOr0(f[12]) * FT]);
      a.rwys.push(r);
    end;
  end;
  result := makeDb(apts);
end;

function gridKey(a, b: Integer): String;
begin
  result := IntToStr(a) + ',' + IntToStr(b);
end;

function makeDb(apts: Variant): Variant;
begin
  var grid := NewMap;
  for var i := 0 to ArrLen(apts) - 1 do
  begin
    var a := apts[i];
    var k := gridKey(Floor(JNum(a.lat)), Floor(JNum(a.lon)));
    var l := grid.get(k);
    if not Truthy(l) then
    begin
      l := NewArr;
      grid.set(k, l);
    end;
    l.push(i);
  end;
  result := NewObj;
  result.apts := apts;
  result.grid := grid;
end;

function longest(a: Variant): Float;
begin
  result := 0;
  for var i := 0 to ArrLen(a.rwys) - 1 do result := Max(result, JNum(a.rwys[i].len));
end;

function anyPaved(a: Variant): Boolean;
begin
  for var i := 0 to ArrLen(a.rwys) - 1 do if Truthy(a.rwys[i].paved) then exit(true);
  result := false;
end;

function reach(a: Variant): Float;
begin
  if not IsUndef(a._reach) then exit(JNum(a._reach));
  var p0 := posDeg(a.lat, a.lon);
  var far: Float := 0;
  for var i := 0 to ArrLen(a.rwys) - 1 do
  begin
    var r := a.rwys[i];
    for var k := 0 to 1 do
    begin
      var q := r.pos[k];
      if Truthy(q) then far := Max(far, d3(posDeg(q[0], q[1]), p0));
    end;
  end;
  var bases: TFloatArray := [1500, 2600, 4200];
  var b := Max(bases[Round(JNum(a.kind))], longest(a) * 0.75);
  var rr := Min(Max(far + 900, b), 9000);
  a._reach := rr;
  result := rr;
end;

function near(db: Variant; lat, lon, radius: Float): Variant;
begin
  var p := posDeg(lat, lon);
  var dlat := Ceil(radius / 111000) + 1;
  var dlon := Min(Ceil(radius / (111000 * Max(Cos(lat * D2R), 0.05))), 180) + 1;
  var outv := NewArr;
  var seen := NewSet;
  for var y := -dlat to dlat do
    for var x := -dlon to dlon do
    begin
      var k := gridKey(Floor(lat) + y, Round(remE(Floor(lon) + x + 180, 360) - 180));
      var l := db.grid.get(k);
      if not Truthy(l) then continue;
      for var li := 0 to ArrLen(l) - 1 do
      begin
        var i := l[li];
        if Truthy(seen.has(i)) then continue;
        seen.add(i);
        var a := db.apts[i];
        var d := d3(posDeg(a.lat, a.lon), p);
        if d <= radius then outv.push(Arr([i, d]));
      end;
    end;
  outv.sort(lambda (a, b: Variant): Float => JNum(a[1]) - JNum(b[1]));
  result := outv;
end;

function findApt(db: Variant; const code: String): Variant;
begin
  var c: String := Variant(code).trim().toUpperCase();
  if c = '' then exit(JNull);
  var n := ArrLen(db.apts);
  for var i := 0 to n - 1 do if JStr(db.apts[i].ident) = c then exit(i);
  for var i := 0 to n - 1 do if JStr(db.apts[i].iata) = c then exit(i);
  result := JNull;
end;

function kindK(kind: Variant): Float;
begin
  var ks: TFloatArray := [1, 1.6, 2.6];
  result := ks[Round(JNum(kind))];
end;

function owner(db: Variant; lat, lon: Float): Variant;
begin
  result := JNull;
  var bk := Inf;
  var l := near(db, lat, lon, 9000);
  for var li := 0 to ArrLen(l) - 1 do
  begin
    var i := l[li][0]; var d := JNum(l[li][1]);
    var a := db.apts[i];
    if d >= reach(a) + 400 then continue;
    var k := d / kindK(a.kind);
    if k < bk then
    begin
      bk := k;
      result := i;
    end;
  end;
end;

function fold180(a: Float): Float;
begin
  var d := remE(a, 180);
  result := Min(d, 180 - d);
end;

function runwayMeta(db: Variant; lat, lon, brg: Float; const refs: String): Variant;
begin
  var p := posDeg(lat, lon);
  var names := NewArr;
  var parts: Variant;
  asm @parts = (@refs).split(/[/\- ]/); end;
  for var i := 0 to ArrLen(parts) - 1 do
  begin
    var s := normIdent(JStr(parts[i]));
    if s <> '' then names.push(s);
  end;
  var hasBest := false;
  var bScore: Float := 0; var bI := 0; var bK := 0;
  var l := near(db, lat, lon, 9000);
  for var li := 0 to ArrLen(l) - 1 do
  begin
    var i := Round(JNum(l[li][0])); var d := JNum(l[li][1]);
    var a := db.apts[i];
    for var k := 0 to ArrLen(a.rwys) - 1 do
    begin
      var r := a.rwys[k];
      var named := ArrLen(names) > 0;
      if named then
        for var q := 0 to ArrLen(r.ident) - 1 do
          if not Truthy(names.includes(normIdent(JStr(r.ident[q])))) then begin named := false; break; end;
      var score := d / kindK(a.kind) + 4000;
      if Truthy(r.pos[0]) and Truthy(r.pos[1]) then
      begin
        var a0 := posDeg(r.pos[0][0], r.pos[0][1]); var a1 := posDeg(r.pos[1][0], r.pos[1][1]);
        var ab: TVec := [a1[0] - a0[0], a1[1] - a0[1], a1[2] - a0[2]];
        var ab2 := Max(ab[0] * ab[0] + ab[1] * ab[1] + ab[2] * ab[2], 1);
        var t := Max(0, Min(1, ((p[0] - a0[0]) * ab[0] + (p[1] - a0[1]) * ab[1] + (p[2] - a0[2]) * ab[2]) / ab2));
        var off := d3([a0[0] + ab[0] * t, a0[1] + ab[1] * t, a0[2] + ab[2] * t], p);
        var en := enu(a0);
        var e := en[0]; var n := en[1];
        var b := ArcTan2(ab[0] * e[0] + ab[1] * e[1] + ab[2] * e[2], ab[0] * n[0] + ab[1] * n[1] + ab[2] * n[2]) / D2R;
        if (off < 160) and (fold180(b - brg) < 9) then score := off;
      end else
      begin
        var h := identHeading(JStr(r.ident[0]));
        if (not IsNullish(h)) and (fold180(JNum(h) - brg) < 28) then score := score - 1500;
      end;
      if named then score := score - 6000;
      if ((not hasBest) or (score < bScore)) and (named or (score < 4000)) then
      begin
        hasBest := true;
        bScore := score; bI := i; bK := k;
      end;
    end;
  end;
  result := NewObj;
  if hasBest then
  begin
    var r := db.apts[bI].rwys[bK];
    result.width := r.width; result.paved := r.paved; result.concrete := r.concrete; result.lighted := r.lighted;
    result.ident := r.ident.slice(); result.disp := r.disp.slice(); result.found := true;
    exit;
  end;
  var o := owner(db, lat, lon);
  var kind := 0;
  if not IsNullish(o) then kind := Round(JNum(db.apts[o].kind));
  var widths: TFloatArray := [18, 30, 45];
  result.width := widths[kind]; result.paved := true; result.concrete := false; result.lighted := kind > 0;
  result.ident := Arr(['', '']); result.disp := Arr([0, 0]); result.found := false;
end;

function taxiWidth(kind: Integer): Float;
begin
  var ws: TFloatArray := [10, 18, 23];
  result := ws[kind];
end;

// ---------------------------------------------------------------- runways

function rwLocal(r: Variant; const p: TVec): TVec;
begin
  var v := v2sub(p, TVec(r.a));
  var dir := TVec(r.dir);
  result := [v2dot(v, dir), v2dot(v, rightOf(dir))];
end;

function rwEnd(r: Variant; e: Integer): TVecArray;
begin
  var dir := TVec(r.dir);
  if e = 0 then result := [v2add(TVec(r.a), v2scale(dir, JNum(r.thr[0]))), dir]
  else result := [v2sub(TVec(r.b), v2scale(dir, JNum(r.thr[1]))), v2scale(dir, -1)];
end;

function markScale(r: Variant): Float;
begin
  result := Max(6, Min(18, JNum(r.width) * 0.42)) / 18;
end;

function hasLetter(r: Variant): Boolean;
begin
  for var i := 0 to ArrLen(r.ident) - 1 do
  begin
    var s := JStr(r.ident[i]);
    // (/[LRC]$/: a `$` in asm breaks the parser)
    if (s.Length > 1) and ((s[s.Length] = 'L') or (s[s.Length] = 'R') or (s[s.Length] = 'C')) then exit(true);
  end;
  result := false;
end;

function holdDist(r: Variant): Float;
begin
  var ds: TFloatArray := [22, 38, 55];
  result := JNum(r.width) * 0.5 + ds[Round(JNum(r.cls))];
end;

function aimDist(L: Float): Float;
begin
  if L >= 2400 then exit(400);
  if L >= 1200 then exit(300);
  result := Max(L * 0.22, 120);
end;

// ---------------------------------------------------------------- Geo frame

function gWorld(g: Variant; const p: TVec; h: Float): TVec;
begin
  var o := TVec(g.origin); var e := TVec(g.e); var n := TVec(g.n);
  var x := o[0] + e[0] * p[0] + n[0] * p[1];
  var y := o[1] + e[1] * p[0] + n[1] * p[1];
  var z := o[2] + e[2] * p[0] + n[2] * p[1];
  var k := (R + h) / Hypot3(x, y, z);
  result := [x * k, y * k, z * k];
end;

function gLocal(g: Variant; const w: TVec): TVec;
begin
  var u := TVec(g.u); var o := TVec(g.origin); var e := TVec(g.e); var n := TVec(g.n);
  var s := R / Max(w[0] * u[0] + w[1] * u[1] + w[2] * u[2], 1);
  var v: TVec := [w[0] * s - o[0], w[1] * s - o[1], w[2] * s - o[2]];
  result := [v[0] * e[0] + v[1] * e[1] + v[2] * e[2], v[0] * n[0] + v[1] * n[1] + v[2] * n[2]];
end;

function gDir3(g: Variant; const d: TVec): TVec;
begin
  var e := TVec(g.e); var n := TVec(g.n); var u := TVec(g.u);
  result := [e[0] * d[0] + n[0] * d[1] + u[0] * d[2], e[1] * d[0] + n[1] * d[1] + u[1] * d[2], e[2] * d[0] + n[2] * d[1] + u[2] * d[2]];
end;

function gLla(g: Variant; const p: TVec): TVec;
begin
  var lla := posToLla(gWorld(g, p, 0));
  result := [lla[0], lla[1]];
end;

function bilin(grid: Variant; nx, ny: Integer; fx, fy: Float): Float;
begin
  var x := Max(0, Min(fx, nx - 1.001)); var y := Max(0, Min(fy, ny - 1.001));
  var x0 := Floor(x); var y0 := Floor(y);
  var ax := x - x0; var ay := y - y0;
  var i := y0 * nx + x0;
  var g0: Float := grid[i]; var g1: Float := grid[i + 1]; var g2: Float := grid[i + nx]; var g3: Float := grid[i + nx + 1];
  result := (g0 * (1 - ax) + g1 * ax) * (1 - ay) + (g2 * (1 - ax) + g3 * ax) * ay;
end;

function gH(g: Variant; const p: TVec): Float;
begin
  result := gH(g, p, JNull);
end;

function gH(g: Variant; const p: TVec; raw: Variant): Float;
begin
  var L := g.level;
  if Truthy(L) then
  begin
    var st := JNum(L.step); var nx := Round(JNum(L.nx)); var ny := Round(JNum(L.ny));
    var fx := (p[0] - JNum(L.lo[0])) / st; var fy := (p[1] - JNum(L.lo[1])) / st;
    if not IsNullish(raw) then
    begin
      var rw := JNum(raw);
      if (fx < 0) or (fy < 0) or (fx > nx - 1) or (fy > ny - 1) then exit(rw);
      var w := bilin(L.W, nx, ny, fx, fy);
      if w > 0 then exit(rw + w * (bilin(L.T, nx, ny, fx, fy) - rw)) else exit(rw);
    end;
    if (fx >= 0) and (fy >= 0) and (fx <= nx - 1) and (fy <= ny - 1) then exit(bilin(L.F, nx, ny, fx, fy));
  end;
  if Truthy(g.hgrid) then
  begin
    var hs := JNum(g.hstep);
    exit(bilin(g.hgrid, Round(JNum(g.hn[0])), Round(JNum(g.hn[1])), (p[0] - JNum(g.hx[0])) / hs, (p[1] - JNum(g.hx[1])) / hs));
  end;
  result := JNum(g.elev);
end;

function gRel(g: Variant; const p: TVec; lift: Float): TVec;
begin
  var w := gWorld(g, p, gH(g, p) + lift);
  var c := TVec(g.center);
  result := [w[0] - c[0], w[1] - c[1], w[2] - c[2]];
end;

function activeRunway(g: Variant; windFrom, wind: Float): Variant;
begin
  result := JNull;
  var bs := -Inf;
  for var ri := 0 to ArrLen(g.runways) - 1 do
  begin
    var r := g.runways[ri];
    for var e := 0 to 1 do
    begin
      var hd := bearing(rwEnd(r, e)[1]);
      var head := Cos((hd - windFrom) * D2R) * Max(wind, 0.5);
      var pk: Float := 0.5;
      if Truthy(r.paved) then pk := 1;
      var e0: Float := 0;
      if e = 0 then e0 := 1;
      var s := JNum(r.len) * pk + head * 600 + e0;
      if s > bs then
      begin
        bs := s;
        result := Arr([ri, e]);
      end;
    end;
  end;
end;

function onRunway(g: Variant; const p: TVec; margin: Float): Variant;
begin
  for var i := 0 to ArrLen(g.runways) - 1 do
  begin
    var r := g.runways[i];
    var sx := rwLocal(r, p);
    if (sx[0] > -margin) and (sx[0] < JNum(r.len) + margin) and (Abs(sx[1]) < JNum(r.width) * 0.5 + margin) then exit(i);
  end;
  result := JNull;
end;

// ---------------------------------------------------------------- graph

function gOther(gr: Variant; e, n: Integer): Integer;
begin
  var ed := gr.edges[e];
  if JNum(ed.a) = n then result := Round(JNum(ed.b)) else result := Round(JNum(ed.a));
end;

function gNearest(gr: Variant; const p: TVec; taxiOnly: Boolean): Variant;
begin
  result := JNull;
  var bd := Inf;
  for var i := 0 to ArrLen(gr.nodes) - 1 do
  begin
    var nd := gr.nodes[i];
    if taxiOnly then
    begin
      var any := false;
      for var k := 0 to ArrLen(nd.edges) - 1 do
        if IsNullish(gr.edges[nd.edges[k]].rwy) then begin any := true; break; end;
      if not any then continue;
    end;
    var d := Pow(JNum(nd.p[0]) - p[0], 2) + Pow(JNum(nd.p[1]) - p[1], 2);
    if d < bd then
    begin
      bd := d;
      result := i;
    end;
  end;
end;

function gPath(gr: Variant; from, &to: Integer): Variant;
begin
  var n := ArrLen(gr.nodes);
  var distA := F64(n);
  var prev := I32(n);
  asm (@distA).fill(Infinity); (@prev).fill(-1); end;
  var heap := NewArr;
  heap.push(Arr([0, from]));
  distA[from] := 0;
  var push := procedure (it: Variant)
    begin
      heap.push(it);
      var i := ArrLen(heap) - 1;
      while i > 0 do
      begin
        var p := Sar32(i - 1, 1);
        if JNum(heap[p][0]) <= JNum(heap[i][0]) then break;
        var t := heap[p]; heap[p] := heap[i]; heap[i] := t;
        i := p;
      end;
    end;
  var pop := function: Variant
    begin
      var top := heap[0]; var last := heap.pop();
      if ArrLen(heap) > 0 then
      begin
        heap[0] := last;
        var i := 0;
        while true do
        begin
          var l := 2 * i + 1; var r := l + 1;
          var m := i;
          if (l < ArrLen(heap)) and (JNum(heap[l][0]) < JNum(heap[m][0])) then m := l;
          if (r < ArrLen(heap)) and (JNum(heap[r][0]) < JNum(heap[m][0])) then m := r;
          if m = i then break;
          var t := heap[m]; heap[m] := heap[i]; heap[i] := t;
          i := m;
        end;
      end;
      result := top;
    end;
  while ArrLen(heap) > 0 do
  begin
    var it := pop();
    var d := JNum(it[0]); var u := Round(JNum(it[1]));
    if u = &to then break;
    if d > JNum(distA[u]) then continue;
    var nodeU := gr.nodes[u];
    for var k := 0 to ArrLen(nodeU.edges) - 1 do
    begin
      var ed := gr.edges[nodeU.edges[k]];
      var v: Integer;
      if JNum(ed.a) = u then v := Round(JNum(ed.b)) else v := Round(JNum(ed.a));
      var mk: Float := 1;
      if not IsNullish(ed.rwy) then mk := 3;
      var nd := JNum(distA[u]) + JNum(ed.len) * mk;
      if nd < JNum(distA[v]) then
      begin
        distA[v] := nd;
        prev[v] := u;
        push(Arr([nd, v]));
      end;
    end;
  end;
  if not IsFiniteJS(distA[&to]) then exit(JNull);
  var outv := NewArr;
  outv.push(&to);
  var cur := &to;
  while cur <> from do
  begin
    cur := Round(JNum(prev[cur]));
    outv.push(cur);
  end;
  result := outv.reverse();
end;

// ---------------------------------------------------------------- building one

function geoTiles(apt: Variant): TTileIdArray;
begin
  var lat0 := JNum(apt.lat) * D2R; var lon0 := JNum(apt.lon) * D2R;
  var rr := reach(apt);
  var dlat := rr / R; var dlon := dlat / Max(Cos(lat0), 0.05);
  var t0 := TTileId.at(lat0 + dlat, lon0 - dlon, DATA_ZOOM); var t1 := TTileId.at(lat0 - dlat, lon0 + dlon, DATA_ZOOM);
  var size := 1 shl DATA_ZOOM;
  result := [];
  var x := t0.x;
  while true do
  begin
    for var y := t0.y to t1.y do result.Add(TTileId.Create(DATA_ZOOM, x, y));
    if (x = t1.x) or (result.Length > 400) then break;
    x := (x + 1) mod size;
  end;
end;

function gatesOf(layer: Variant; ext: Float = 4096): Variant;
begin
  var outv := NewArr;
  if not Truthy(layer) then exit(outv);
  var k := ext / JNum(layer.extent);
  for var fi := 0 to ArrLen(layer.features) - 1 do
  begin
    var f := layer.features[fi];
    if (JNum(f.kind) = 1) and (JStr(f.props['class']) = 'gate') then
      for var ri := 0 to ArrLen(f.rings) - 1 do
        for var pi_ := 0 to ArrLen(f.rings[ri]) - 1 do
        begin
          var p := f.rings[ri][pi_];
          outv.push(Arr([Arr([JNum(p[0]) * k, JNum(p[1]) * k]), JStr(Coalesce(f.props.ref, ''))]));
        end;
  end;
  result := outv;
end;

procedure findHolds(g, apt: Variant); forward;
procedure findStands(g, apt, blds: Variant); forward;

function numb(bb: Float): String;
begin
  var k := Round(remE(MathRound(bb / 10), 36));
  if k = 0 then k := 36;
  result := PadStart(IntToStr(k), 2, '0');
end;

function buildGeo(db: Variant; idx: Integer; tiles: Variant; elev: THeightFn): Variant;
begin
  var apt := db.apts[idx];
  var lat0 := JNum(apt.lat) * D2R; var lon0 := JNum(apt.lon) * D2R;
  var origin := llaToPos(lat0, lon0, 0);
  var en := enu(origin);
  var e := en[0]; var n := en[1]; var u := en[2];
  var rch := reach(apt);
  var toLocal := function (lat, lon: Float): TVec
    begin
      var w := llaToPos(lat, lon, 0);
      var s := R / Max(w[0] * u[0] + w[1] * u[1] + w[2] * u[2], 1);
      var v: TVec := [w[0] * s - origin[0], w[1] * s - origin[1], w[2] * s - origin[2]];
      result := [v[0] * e[0] + v[1] * e[1] + v[2] * e[2], v[0] * n[0] + v[1] * n[1] + v[2] * n[2]];
    end;
  var fromLocal := function (const p: TVec): TVec
    begin
      result := posToLla([origin[0] + e[0] * p[0] + n[0] * p[1], origin[1] + e[1] * p[0] + n[1] * p[1], origin[2] + e[2] * p[0] + n[2] * p[1]]);
    end;
  var ownCache := NewMap;
  var mine := function (const p: TVec): Boolean
    begin
      if v2len(p) > rch + 600 then exit(false);
      // (owner looks round 9 km: cache it on a 50 m grid)
      var key := JStr(MathRound(p[0] / 50)) + ',' + JStr(MathRound(p[1] / 50));
      var o := ownCache.get(key);
      if IsUndef(o) then
      begin
        var ll := fromLocal(p);
        o := owner(db, ll[0] / D2R, ll[1] / D2R);
        ownCache.set(key, o);
      end;
      result := SameValue(o, idx);
    end;
  var rwPieces := NewArr;
  var taxiways := NewArr;
  var aprons := NewArr;
  var gates := NewArr;
  var helipads := NewArr;
  var blds := NewArr;
  var tw := taxiWidth(Round(JNum(apt.kind)));
  for var ti := 0 to ArrLen(tiles) - 1 do
  begin
    var tl := tiles[ti];
    var vt := tl.vt;
    if not Truthy(vt) then continue;
    var id: TTileId;
    asm @id = (@tl).id; end;
    var ext := JNum(vt.extent);
    var loc := function (p: Variant): Variant
      begin
        var ll := id.latLon(JNum(p[0]) / ext, JNum(p[1]) / ext);
        result := toLocal(ll[0], ll[1]);
      end;
    var lines := OrElse(vt.aeroLines, NewArr);
    for var li := 0 to ArrLen(lines) - 1 do
    begin
      var l := lines[li];
      var pieces := clipLine(l.pts, ext);
      for var pk := 0 to ArrLen(pieces) - 1 do
      begin
        var pts := NewArr;
        for var q := 0 to ArrLen(pieces[pk]) - 1 do pts.push(loc(pieces[pk][q]));
        var pieceLen: Float := 0;
        for var i := 1 to ArrLen(pts) - 1 do pieceLen := pieceLen + v2dist(TVec(pts[i]), TVec(pts[i - 1]));
        if (pieceLen < 2) or not mine(v2mid(TVec(pts[0]), TVec(pts[ArrLen(pts) - 1]))) then continue;
        if Truthy(l.runway) then
        begin
          var rp := NewObj;
          rp.pts := pts;
          rp.name := JStr(OrElse(l.name, ''));
          rwPieces.push(rp);
        end else taxiways.push(Arr([pts, tw]));
      end;
    end;
    var polys := OrElse(vt.aeroPolys, NewArr);
    for var pi_ := 0 to ArrLen(polys) - 1 do
    begin
      var kind := Round(JNum(polys[pi_][0])); var rings0 := polys[pi_][1];
      var rings := NewArr;
      for var ri := 0 to ArrLen(rings0) - 1 do
      begin
        var cr := clipRing(rings0[ri], ext);
        var lr := NewArr;
        for var q := 0 to ArrLen(cr) - 1 do lr.push(loc(cr[q]));
        if ArrLen(lr) >= 3 then rings.push(lr);
      end;
      if (ArrLen(rings) = 0) or not mine(ringCentroid(rings[0])) then continue;
      if kind = 4 then
      begin
        var c := ringCentroid(rings[0]);
        var rr: Float := 0;
        for var q := 0 to ArrLen(rings[0]) - 1 do rr := Max(rr, v2dist(TVec(rings[0][q]), c));
        var close := false;
        for var q := 0 to ArrLen(helipads) - 1 do if v2dist(TVec(helipads[q][0]), c) < 10 then close := true;
        if (rr > 4) and (rr < 40) and not close then helipads.push(Arr([c, rr]));
      end else if (kind = 2) or (kind = 5) then
      begin
        // runway polygons and airport grounds: not pavement drawn here
      end else aprons.push(rings);
    end;
    var bl := OrElse(vt.buildings, NewArr);
    for var bi := 0 to ArrLen(bl) - 1 do
    begin
      var b := bl[bi];
      if JNum(b.minHeight) > 2 then continue;
      var ring := NewArr;
      var r0 := b.rings[0];
      for var q := 0 to ArrLen(r0) - 1 do
      begin
        var p := r0[q];
        var px := JNum(p[0]); var py := JNum(p[1]);
        if (px > -64) and (py > -64) and (px < ext + 64) and (py < ext + 64) then ring.push(loc(p));
      end;
      if (ArrLen(ring) < 3) or (v2len(TVec(ring[0])) > rch + 800) then continue;
      var lo: TVec := [Inf, Inf]; var hi: TVec := [-Inf, -Inf];
      for var q := 0 to ArrLen(ring) - 1 do
      begin
        var p := TVec(ring[q]);
        lo := [Min(lo[0], p[0]), Min(lo[1], p[1])];
        hi := [Max(hi[0], p[0]), Max(hi[1], p[1])];
      end;
      blds.push(Arr([lo, hi, ring]));
    end;
    var gl := OrElse(vt.gates, NewArr);
    for var gi := 0 to ArrLen(gl) - 1 do
    begin
      var p := gl[gi][0]; var name := gl[gi][1];
      var px := JNum(p[0]); var py := JNum(p[1]);
      if (px >= 0) and (py >= 0) and (px < ext) and (py < ext) then
      begin
        var q := TVec(loc(p));
        var close := false;
        for var k := 0 to ArrLen(gates) - 1 do if v2dist(TVec(gates[k][0]), q) < 6 then close := true;
        if mine(q) and not close then gates.push(Arr([q, name]));
      end;
    end;
  end;

  // ---- runways: the pieces of each one, cut up by the tiles, joined again
  var runways := NewArr;
  var np := ArrLen(rwPieces);
  var used: array of Boolean := [];
  for var i := 0 to np - 1 do used.Add(false);
  var plen := function (p: Variant): Float
    begin
      result := v2dist(TVec(p.pts[ArrLen(p.pts) - 1]), TVec(p.pts[0]));
    end;
  var order := NewArr;
  for var i := 0 to np - 1 do order.push(i);
  order.sort(lambda (a, b: Variant): Float => plen(rwPieces[b]) - plen(rwPieces[a]));
  for var oi := 0 to np - 1 do
  begin
    var i := Round(JNum(order[oi]));
    if used[i] then continue;
    used[i] := true;
    var P := rwPieces[i];
    var p0 := TVec(P.pts[0]);
    var dir0 := v2norm(v2sub(TVec(P.pts[ArrLen(P.pts) - 1]), p0));
    if (dir0[0] = 0) and (dir0[1] = 0) then continue;
    var alo: Float := 0; var ahi := plen(P); var off: Float := 0; var wsum: Float := 0;
    var name := JStr(P.name);
    while true do
    begin
      var grew := false;
      for var oj := 0 to np - 1 do
      begin
        var j := Round(JNum(order[oj]));
        if used[j] then continue;
        var q := rwPieces[j];
        if (name <> '') and (JStr(q.name) <> '') and (JStr(q.name) <> name) then continue;
        var dj := v2norm(v2sub(TVec(q.pts[ArrLen(q.pts) - 1]), TVec(q.pts[0])));
        if Abs(v2dot(dj, dir0)) < 0.997 then continue;
        var a0 := Inf; var a1 := -Inf; var across: Float := 0;
        for var k := 0 to ArrLen(q.pts) - 1 do
        begin
          var pp := TVec(q.pts[k]);
          var al := v2dot(v2sub(pp, p0), dir0);
          a0 := Min(a0, al); a1 := Max(a1, al);
          across := Max(across, Abs(v2dot(v2sub(pp, p0), rightOf(dir0))));
        end;
        if (across > 14) or (a0 > ahi + 60) or (a1 < alo - 60) then continue;
        used[j] := true;
        grew := true;
        alo := Min(alo, a0);
        ahi := Max(ahi, a1);
        for var k := 0 to ArrLen(q.pts) - 1 do
        begin
          off := off + v2dot(v2sub(TVec(q.pts[k]), p0), rightOf(dir0));
          wsum := wsum + 1;
        end;
      end;
      if not grew then break;
    end;
    var shk: Float := 0;
    if wsum > 0 then shk := off / (wsum + 2);
    var shift := v2scale(rightOf(dir0), shk);
    var a := v2add(v2add(p0, v2scale(dir0, alo)), shift);
    var b := v2add(v2add(p0, v2scale(dir0, ahi)), shift);
    var L := v2dist(a, b);
    if L < 150 then continue;
    var ml := fromLocal(v2mid(a, b));
    var brg := bearing(dir0);
    var meta := runwayMeta(db, ml[0] / D2R, ml[1] / D2R, brg, name);
    var ids := NewArr;
    var sp := Variant(name).split('/');
    for var k := 0 to ArrLen(sp) - 1 do
    begin
      var s: String := sp[k].trim().toUpperCase();
      if s <> '' then ids.push(s);
    end;
    if ArrLen(ids) <> 2 then ids := meta.ident.slice();
    var disp := meta.disp.slice();
    var turn := function (h: Float): Float
      begin
        var d := remE(h - brg, 360);
        result := Min(d, 360 - d);
      end;
    var h0 := identHeading(JStr(ids[0])); var h1 := identHeading(JStr(ids[1]));
    var anyEmpty := (JStr(ids[0]) = '') or (JStr(ids[1]) = '');
    if (not IsNullish(h0)) and (not IsNullish(h1)) then
    begin
      if turn(JNum(h0)) > turn(JNum(h1)) then ids := Arr([ids[1], ids[0]]);
    end else if anyEmpty then
      ids := Arr([numb(brg), numb(brg + 180)])
    else if dir0[1] < 0 then
    begin
      var t := a; a := b; b := t;
    end;
    var dir := v2norm(v2sub(b, a));
    if Truthy(meta.found) and (normIdent(JStr(meta.ident[0])) <> normIdent(JStr(ids[0]))) then disp := Arr([disp[1], disp[0]]);
    var akind := Round(JNum(apt.kind));
    var lighted := Truthy(meta.lighted) or (akind = 2);
    var cls: Integer;
    if not Truthy(meta.paved) then cls := 0
    else if (L >= 1500) and ((akind = 2) or ((akind = 1) and (L >= 1800))) then cls := 2
    else if (L >= 1000) or (akind >= 1) then cls := 1
    else cls := 0;
    var thr := Arr([Max(0, Min(JNum(disp[0]), L * 0.3)), Max(0, Min(JNum(disp[1]), L * 0.3))]);
    var rw := NewObj;
    rw.a := a; rw.b := b; rw.dir := dir; rw.len := L; rw.width := meta.width; rw.ident := Arr([ids[0], ids[1]]);
    rw.thr := thr; rw.paved := meta.paved; rw.concrete := meta.concrete; rw.lighted := lighted; rw.cls := cls;
    runways.push(rw);
  end;
  // the longest (paved) first: it is "the" runway where one is asked for
  runways.sort(function (x, y: Variant): Float
    begin
      var px: Float := 0; var py: Float := 0;
      if Truthy(x.paved) then px := 1;
      if Truthy(y.paved) then py := 1;
      result := py - px;
      if result = 0 then result := JNum(y.len) - JNum(x.len);
    end);
  runways.length := Min(ArrLen(runways), 12);

  // ---- the ground the airfield lies on
  var lo: TVec := [Inf, Inf]; var hi: TVec := [-Inf, -Inf];
  var grow := procedure (p: Variant; m: Float)
    begin
      lo := [Min(lo[0], JNum(p[0]) - m), Min(lo[1], JNum(p[1]) - m)];
      hi := [Max(hi[0], JNum(p[0]) + m), Max(hi[1], JNum(p[1]) + m)];
    end;
  for var i := 0 to ArrLen(runways) - 1 do
  begin
    grow(runways[i].a, 1100);
    grow(runways[i].b, 1100);
  end;
  for var i := 0 to ArrLen(taxiways) - 1 do for var k := 0 to ArrLen(taxiways[i][0]) - 1 do grow(taxiways[i][0][k], 80);
  for var i := 0 to ArrLen(aprons) - 1 do for var k := 0 to ArrLen(aprons[i][0]) - 1 do grow(aprons[i][0][k], 80);
  if lo[0] > hi[0] then
  begin
    lo := [-300.0, -300.0];
    hi := [300.0, 300.0];
  end;
  var hstep: Float := 8;
  if Max(hi[0] - lo[0], hi[1] - lo[1]) > 6000 then hstep := 12;
  var hn: TIntArray := [Ceil((hi[0] - lo[0]) / hstep) + 2, Ceil((hi[1] - lo[1]) / hstep) + 2];
  var hgrid := F32(hn[0] * hn[1]);
  var aelev := JNum(apt.elev);
  asm (@hgrid).fill(@aelev); end;
  if Assigned(elev) then
    for var j := 0 to hn[1] - 1 do
      for var i := 0 to hn[0] - 1 do
      begin
        var ll := fromLocal([lo[0] + i * hstep, lo[1] + j * hstep]);
        var h := elev(ll[0], ll[1]);
        if not IsNullish(h) then hgrid[j * hn[0] + i] := Max(JNum(h), 0);
      end;
  var g := NewObj;
  g.idx := idx; g.ident := apt.ident; g.kind := apt.kind; g.origin := origin; g.e := e; g.n := n; g.u := u;
  g.center := origin; g.elev := apt.elev;
  g.radius := Max(v2len(lo), v2len(hi));
  g.runways := runways; g.taxiways := taxiways; g.aprons := aprons; g.gates := gates; g.helipads := helipads;
  var gr := NewObj; gr.nodes := NewArr; gr.edges := NewArr;
  g.graph := gr; g.stands := NewArr; g.holds := NewArr;
  g.hx := lo; g.hstep := hstep; g.hn := hn; g.hgrid := hgrid; g.level := JNull;
  if ArrLen(runways) > 0 then
  begin
    var s: Float := 0;
    for var i := 0 to ArrLen(runways) - 1 do s := s + gH(g, v2mid(TVec(runways[i].a), TVec(runways[i].b)));
    g.elev := s / ArrLen(runways);
  end else g.elev := gH(g, [0.0, 0.0]);
  g.center := gWorld(g, [0.0, 0.0], JNum(g.elev));
  buildGraph(g);
  findHolds(g, apt);
  findStands(g, apt, blds);
  result := g;
end;

function cellKey(x, y: Integer): String;
begin
  result := IntToStr(x) + ',' + IntToStr(y);
end;

procedure buildGraph(g: Variant);
begin
  var lines := NewArr;
  for var i := 0 to ArrLen(g.taxiways) - 1 do
  begin
    var l := NewObj; l.pts := g.taxiways[i][0]; l.rwy := JNull; l.cuts := NewArr;
    lines.push(l);
  end;
  for var i := 0 to ArrLen(g.runways) - 1 do
  begin
    var r := g.runways[i];
    var l := NewObj; l.pts := Arr([r.a, r.b]); l.rwy := i; l.cuts := NewArr;
    lines.push(l);
  end;
  var CELL := 80;
  var cells := NewMap;
  var addc := procedure (const k: String; v: Variant)
    begin
      var l := cells.get(k);
      if not Truthy(l) then
      begin
        l := NewArr;
        cells.set(k, l);
      end;
      l.push(v);
    end;
  for var li := 0 to ArrLen(lines) - 1 do
  begin
    var l := lines[li];
    var si := 0;
    while si + 1 < ArrLen(l.pts) do
    begin
      var w0 := TVec(l.pts[si]); var w1 := TVec(l.pts[si + 1]);
      var steps := Max(Ceil(v2dist(w0, w1) / (CELL * 0.5)), 1);
      if steps > 6 then
      begin
        var seen := NewSet;
        for var k := 0 to steps do
        begin
          var p := v2lerp(w0, w1, k / steps);
          for var dy := -1 to 1 do
            for var dx := -1 to 1 do
            begin
              var c := cellKey(Floor(p[0] / CELL) + dx, Floor(p[1] / CELL) + dy);
              if not Truthy(seen.has(c)) then
              begin
                seen.add(c);
                addc(c, Arr([li, si]));
              end;
            end;
        end;
      end else
      begin
        var lo: TVec := [Min(w0[0], w1[0]) - 3, Min(w0[1], w1[1]) - 3]; var hi: TVec := [Max(w0[0], w1[0]) + 3, Max(w0[1], w1[1]) + 3];
        for var cy := Floor(lo[1] / CELL) to Floor(hi[1] / CELL) do
          for var cx := Floor(lo[0] / CELL) to Floor(hi[0] / CELL) do addc(cellKey(cx, cy), Arr([li, si]));
      end;
      si := si + 1;
    end;
  end;
  var TOL := 2.5;
  var lists: Variant;
  asm @lists = Array.from((@cells).values()); end;
  for var ci := 0 to ArrLen(lists) - 1 do
  begin
    var list := lists[ci];
    for var x := 0 to ArrLen(list) - 1 do
      for var y := x + 1 to ArrLen(list) - 1 do
      begin
        var la := Round(JNum(list[x][0])); var sa := Round(JNum(list[x][1]));
        var lb := Round(JNum(list[y][0])); var sb := Round(JNum(list[y][1]));
        if la = lb then continue;
        var a := TVec(lines[la].pts[sa]); var r := v2sub(TVec(lines[la].pts[sa + 1]), a);
        var c := TVec(lines[lb].pts[sb]); var q := v2sub(TVec(lines[lb].pts[sb + 1]), c);
        var lr := v2len(r); var lq := v2len(q);
        var den := v2perp(r, q);
        if (lr < 1e-3) or (lq < 1e-3) or (Abs(den) < 0.03 * lr * lq) then continue;
        var t := v2perp(v2sub(c, a), q) / den; var s := v2perp(v2sub(c, a), r) / den;
        if (t < -TOL / lr) or (t > 1 + TOL / lr) or (s < -TOL / lq) or (s > 1 + TOL / lq) then continue;
        lines[la].cuts.push(Arr([sa, Max(0, Min(1, t))]));
        lines[lb].cuts.push(Arr([sb, Max(0, Min(1, s))]));
      end;
  end;
  var graph := NewObj;
  graph.nodes := NewArr;
  graph.edges := NewArr;
  var grid := NewMap;
  var SNAP := 2;
  var node := function (p: Variant): Integer
    begin
      var pv := TVec(p);
      var cx := Floor(pv[0] / SNAP); var cy := Floor(pv[1] / SNAP);
      for var dy := -1 to 1 do
        for var dx := -1 to 1 do
        begin
          var l := grid.get(cellKey(cx + dx, cy + dy));
          if Truthy(l) then
            for var q := 0 to ArrLen(l) - 1 do
            begin
              var k := Round(JNum(l[q]));
              if v2dist(TVec(graph.nodes[k].p), pv) < SNAP then exit(k);
            end;
        end;
      var nd := NewObj; nd.p := p; nd.edges := NewArr;
      graph.nodes.push(nd);
      var key := cellKey(cx, cy);
      var l := grid.get(key);
      if not Truthy(l) then
      begin
        l := NewArr;
        grid.set(key, l);
      end;
      l.push(ArrLen(graph.nodes) - 1);
      result := ArrLen(graph.nodes) - 1;
    end;
  for var li := 0 to ArrLen(lines) - 1 do
  begin
    var l := lines[li];
    // (cuts sorted per segment; JS sort is stable, mirrors the Rust sort)
    l.cuts.sort(function (p, q: Variant): Float
      begin
        result := JNum(p[0]) - JNum(q[0]);
        if result = 0 then result := JNum(p[1]) - JNum(q[1]);
      end);
    var seq := NewArr;
    var ci := 0;
    var np := ArrLen(l.pts);
    for var si := 0 to np - 2 do
    begin
      seq.push(l.pts[si]);
      while (ci < ArrLen(l.cuts)) and (JNum(l.cuts[ci][0]) = si) do
      begin
        seq.push(v2lerp(TVec(l.pts[si]), TVec(l.pts[si + 1]), JNum(l.cuts[ci][1])));
        ci := ci + 1;
      end;
    end;
    seq.push(l.pts[np - 1]);
    var prev := node(seq[0]);
    for var k := 1 to ArrLen(seq) - 1 do
    begin
      var cur := node(seq[k]);
      if cur = prev then continue;
      var segLen := v2dist(TVec(graph.nodes[cur].p), TVec(graph.nodes[prev].p));
      var dup := false;
      var pe := graph.nodes[prev].edges;
      for var q := 0 to ArrLen(pe) - 1 do if gOther(graph, Round(JNum(pe[q])), prev) = cur then begin dup := true; break; end;
      if not dup then
      begin
        var ed := NewObj; ed.a := prev; ed.b := cur; ed.len := segLen; ed.rwy := l.rwy;
        graph.edges.push(ed);
        var ei := ArrLen(graph.edges) - 1;
        graph.nodes[prev].edges.push(ei);
        graph.nodes[cur].edges.push(ei);
      end;
      prev := cur;
    end;
  end;
  g.graph := graph;
end;

procedure findHolds(g, apt: Variant);
begin
  var gr := g.graph;
  var holds := NewArr;
  for var ri := 0 to ArrLen(g.runways) - 1 do
  begin
    var r := g.runways[ri];
    if not Truthy(r.paved) then continue;
    var dh := holdDist(r);
    var across := function (p: Variant): Float begin result := Abs(rwLocal(r, TVec(p))[1]); end;
    for var ni := 0 to ArrLen(gr.nodes) - 1 do
    begin
      var nd := gr.nodes[ni];
      var onRw := false;
      for var k := 0 to ArrLen(nd.edges) - 1 do if SameValue(gr.edges[nd.edges[k]].rwy, ri) then begin onRw := true; break; end;
      if not onRw then continue;
      var taxis := NewArr;
      for var k := 0 to ArrLen(nd.edges) - 1 do if IsNullish(gr.edges[nd.edges[k]].rwy) then taxis.push(nd.edges[k]);
      for var ti := 0 to ArrLen(taxis) - 1 do
      begin
        var cur := ni; var edge := Round(JNum(taxis[ti]));
        for var it := 0 to 13 do
        begin
          var other := gOther(gr, edge, cur);
          var p0 := TVec(gr.nodes[cur].p); var p1 := TVec(gr.nodes[other].p);
          var d0 := across(p0); var d1 := across(p1);
          var seg := Max(v2dist(p1, p0), 1e-3);
          var toward := v2scale(v2sub(p0, p1), 1 / seg);
          var put := procedure (const p: TVec)
            begin
              for var h := 0 to ArrLen(holds) - 1 do if v2dist(TVec(holds[h].p), p) < 14 then exit;
              var ho := NewObj;
              ho.p := p; ho.dir := toward; ho.rwy := ri; ho.half := taxiWidth(Round(JNum(apt.kind))) * 0.5;
              holds.push(ho);
            end;
          if (d1 >= dh) and (d1 > d0) then
          begin
            put(v2lerp(p0, p1, Max(0, Min(1, (dh - d0) / (d1 - d0)))));
            break;
          end;
          var deg := ArrLen(gr.nodes[other].edges);
          if deg <> 2 then
          begin
            if (d1 >= JNum(r.width) * 0.5 + 16) and (deg >= 3) then put(v2add(p1, v2scale(toward, Min(12, seg * 0.5))));
            break;
          end;
          var next := -1;
          var oe := gr.nodes[other].edges;
          for var k := 0 to ArrLen(oe) - 1 do
          begin
            var x := Round(JNum(oe[k]));
            if (x <> edge) and IsNullish(gr.edges[x].rwy) then begin next := x; break; end;
          end;
          if next < 0 then break;
          cur := other;
          edge := next;
        end;
      end;
    end;
  end;
  g.holds := holds;
end;

function SIZE_SPAN: TFloatArray; begin result := [11, 16, 27, 36, 62]; end;

procedure findStands(g, apt, blds: Variant);
begin
  var gr := g.graph;
  var akind := Round(JNum(apt.kind));
  var nearApron := function (const p: TVec; m: Float): Boolean
    begin
      for var i := 0 to ArrLen(g.aprons) - 1 do
      begin
        var a := g.aprons[i];
        if inPoly(p, a) then exit(true);
        var r0 := a[0]; var n := ArrLen(r0);
        for var k := 0 to n - 1 do if segDist(p, TVec(r0[k]), TVec(r0[(k + 1) mod n])) < m then exit(true);
      end;
      result := false;
    end;
  var nearRwy := function (const p: TVec; m: Float): Boolean
    begin
      for var i := 0 to ArrLen(g.runways) - 1 do
      begin
        var r := g.runways[i];
        var sx := rwLocal(r, p);
        if (sx[0] > -m) and (sx[0] < JNum(r.len) + m) and (Abs(sx[1]) < JNum(r.width) * 0.5 + m) then exit(true);
      end;
      result := false;
    end;
  var L := longest(apt);
  var top: Integer;
  if akind = 2 then top := 4
  else if akind = 1 then begin if L >= 2400 then top := 4 else top := 3; end
  else if anyPaved(apt) and (L >= 1300) then top := 1
  else top := 0;
  var stands := NewArr;
  var mkStand := function (pos, dir: Variant; size: Integer; gate: Variant; node: Integer; terminal: Boolean): Variant
    begin
      result := NewObj;
      result.pos := pos; result.dir := dir; result.size := size; result.gate := gate; result.node := node; result.terminal := terminal;
    end;
  // taxi lanes that end on an apron or at a gate end at a stand
  for var ni := 0 to ArrLen(gr.nodes) - 1 do
  begin
    var nd := gr.nodes[ni];
    var ndp := TVec(nd.p);
    if (ArrLen(nd.edges) <> 1) or (not IsNullish(gr.edges[nd.edges[0]].rwy)) or nearRwy(ndp, 45) then continue;
    var gate: Variant := JNull; var gd: Float := 95;
    for var k := 0 to ArrLen(g.gates) - 1 do
    begin
      var gt := g.gates[k];
      var d := v2dist(TVec(gt[0]), ndp);
      if d < gd then
      begin
        gd := d;
        gate := gt;
      end;
    end;
    if (not Truthy(gate)) and (not nearApron(ndp, 20)) and (akind = 2) then continue;
    var cur := ni; var edge := Round(JNum(nd.edges[0])); var back := ndp;
    for var k := 0 to 5 do
    begin
      var o := gOther(gr, edge, cur);
      back := TVec(gr.nodes[o].p);
      if (v2dist(back, ndp) > 14) or (ArrLen(gr.nodes[o].edges) <> 2) then break;
      var oe := gr.nodes[o].edges;
      var nx := Round(JNum(oe[0]));
      if nx = edge then nx := Round(JNum(oe[1]));
      edge := nx;
      cur := o;
    end;
    var dir := v2norm(v2sub(ndp, back));
    if (dir[0] = 0) and (dir[1] = 0) then continue;
    var gname: Variant := '';
    if Truthy(gate) then gname := gate[1];
    stands.push(mkStand(nd.p, dir, top, gname, ni, Truthy(gate)));
  end;
  // gates no taxi lane was drawn to: the aircraft stands nose-in before them
  if akind >= 1 then
    for var k := 0 to ArrLen(g.gates) - 1 do
    begin
      var gp := TVec(g.gates[k][0]); var name := g.gates[k][1];
      var close := false;
      for var q := 0 to ArrLen(stands) - 1 do if v2dist(TVec(stands[q].pos), gp) < 70 then close := true;
      if close then continue;
      var nodeI := gNearest(gr, gp, true);
      if IsNullish(nodeI) then continue;
      var qp := TVec(gr.nodes[nodeI].p);
      var d := v2dist(qp, gp);
      if not ((d >= 30) and (d < 260)) then continue;
      var outd := v2scale(v2sub(qp, gp), 1 / d);
      stands.push(mkStand(v2add(gp, v2scale(outd, 14)), v2scale(outd, -1), top, name, Round(JNum(nodeI)), true));
    end;
  // light aircraft tie-downs in rows on the aprons, where nothing better is known
  var want := 22;
  if akind = 2 then want := 0 else if akind = 1 then want := 14;
  var ties := 0;
  var aprons := g.aprons.slice();
  aprons.sort(lambda (a, b: Variant): Float => ringArea(b[0]) - ringArea(a[0]));
  for var ai := 0 to ArrLen(aprons) - 1 do
  begin
    var a := aprons[ai];
    if (ties >= want) or (ringArea(a[0]) < 900) then continue;
    var r0 := a[0]; var nr := ArrLen(r0);
    var best: Float := 0; var axis: TVec := [1.0, 0.0];
    for var i := 0 to nr - 1 do
    begin
      var d := v2sub(TVec(r0[(i + 1) mod nr]), TVec(r0[i]));
      if v2len(d) > best then
      begin
        best := v2len(d);
        axis := v2scale(d, 1 / best);
      end;
    end;
    var side := rightOf(axis);
    var c := ringCentroid(r0);
    var ext: Float := 0;
    for var i := 0 to nr - 1 do ext := Max(ext, v2dist(TVec(r0[i]), c));
    var nrow := Floor(ext / 26); var ncol := Floor(ext / 13.5);
    var stop := false;
    for var row := -nrow to nrow do
    begin
      if stop then break;
      for var col := -ncol to ncol do
      begin
        var p := v2add(v2add(c, v2scale(side, row * 26)), v2scale(axis, col * 13.5));
        var facing: TVec;
        if remE(row, 2) = 0 then facing := side else facing := v2scale(side, -1);
        var offs: TVecArray := [V2(0, 0), v2scale(axis, 6), v2scale(axis, -6), v2scale(facing, 3), v2scale(facing, -8)];
        var fits := true;
        for var o in offs do if not inPoly(v2add(p, o), a) then begin fits := false; break; end;
        if not fits then continue;
        var nearTaxi := false;
        for var t := 0 to ArrLen(g.taxiways) - 1 do
        begin
          var tp := g.taxiways[t][0]; var tw := JNum(g.taxiways[t][1]);
          for var i := 0 to ArrLen(tp) - 2 do
            if segDist(p, TVec(tp[i]), TVec(tp[i + 1])) < tw * 0.5 + 9 then begin nearTaxi := true; break; end;
          if nearTaxi then break;
        end;
        if nearTaxi or nearRwy(p, 40) then continue;
        var crowded := false;
        for var q := 0 to ArrLen(stands) - 1 do if v2dist(TVec(stands[q].pos), p) < 13 then begin crowded := true; break; end;
        if crowded then continue;
        var nodeI := gNearest(gr, p, true);
        if IsNullish(nodeI) then nodeI := gNearest(gr, p, false);
        if IsNullish(nodeI) then
        begin
          stop := true;
          break;
        end;
        stands.push(mkStand(p, facing, 0, '', Round(JNum(nodeI)), false));
        ties := ties + 1;
        if ties >= want then
        begin
          stop := true;
          break;
        end;
      end;
    end;
  end;
  // nothing parks inside a building or off the airside pavement
  var inBld := function (const p: TVec): Boolean
    begin
      for var i := 0 to ArrLen(blds) - 1 do
      begin
        var lo := TVec(blds[i][0]); var hi := TVec(blds[i][1]);
        if (p[0] >= lo[0]) and (p[1] >= lo[1]) and (p[0] <= hi[0]) and (p[1] <= hi[1]) and inPoly(p, Arr([blds[i][2]])) then exit(true);
      end;
      result := false;
    end;
  var onPavement := function (const p: TVec): Boolean
    begin
      if nearApron(p, 25) then exit(true);
      for var t := 0 to ArrLen(g.taxiways) - 1 do
      begin
        var tp := g.taxiways[t][0]; var tw := JNum(g.taxiways[t][1]);
        for var i := 0 to ArrLen(tp) - 2 do
          if segDist(p, TVec(tp[i]), TVec(tp[i + 1])) < tw * 0.5 + 25 then exit(true);
      end;
      result := false;
    end;
  var types := TYPES;
  var kept := NewArr;
  for var si := 0 to ArrLen(stands) - 1 do
  begin
    var s := stands[si];
    var ty := types[s.size];
    var spos := TVec(s.pos); var sdir := TVec(s.dir);
    var o := v2sub(spos, v2scale(sdir, JNum(ty.nose)));
    var side := v2scale(rightOf(sdir), JNum(ty.span) * 0.45);
    var body: TVecArray := [v2sub(spos, v2scale(sdir, 6)), o, v2sub(o, v2scale(sdir, (JNum(ty.len) - JNum(ty.nose)) * 0.9)), v2add(o, side), v2sub(o, side)];
    var bad := false;
    for var bp in body do if inBld(bp) then begin bad := true; break; end;
    if onPavement(o) and not bad then kept.push(s);
  end;
  // what fits where: by the room to the next stand, and by what the airport takes
  var nk := ArrLen(kept);
  var spans := SIZE_SPAN;
  for var i := 0 to nk - 1 do
  begin
    var s := kept[i];
    var room: Float := 120;
    for var j := 0 to nk - 1 do
      if j <> i then room := Min(room, v2dist(TVec(kept[j].pos), TVec(s.pos)));
    var fit := 0;
    for var k := 4 downto 0 do
      if spans[k] + 5 <= room then
      begin
        fit := k;
        break;
      end;
    s.size := Min(Round(JNum(s.size)), fit);
    if (not Truthy(s.terminal)) and (akind < 2) then s.size := Min(Round(JNum(s.size)), 2);
    var h := Shr32(Imul(i, ToI32(2654435761)), 8) / 16777216;
    var hl: Float := 0.08;
    if akind = 2 then hl := 0.3;
    if (JNum(s.size) = 4) and (h > hl) then s.size := 3;
    if (JNum(s.size) = 3) and (akind < 2) and (h < 0.35) then s.size := 2;
  end;
  kept.length := Min(nk, 220);
  g.stands := kept;
end;

end.
