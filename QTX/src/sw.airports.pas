unit sw.airports;

// 1:1 port of NativeJS/src/airports.js
// Airport database (port of the parsing half of airports.rs): the bundled
// airports.tsv.gz, "A" lines for airports and "R" lines for their runways.
//
// Airports and runways stay plain JS objects (Variant), as in the original:
// { ident, iata, kind, lat, lon, elev, name, city, country, rwys: [
//   { len, width, paved, surface, ident: [a, b], pos: [[lat, lon] | null, ...], disp: [a, b] } ] }

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo;

// Promise of the airports (cached after the first load).
function loadAirports: Variant; overload;
function loadAirports(const url: String): Variant; overload;
function parseAirports(const text: String): Variant;
// best matches for a query (ICAO / IATA exact first, then name / city)
function searchAirports(apts: Variant; const q: String; limit: Integer = 12): Variant;
// runways with both ends known, as start options: [{rwy, end (0|1), from:[lat,lon], to:[lat,lon], name}]
function runwayStarts(apt: Variant): Variant;
// The runways by 1-degree cell, for asking which lie on a map tile: returns a
// JS function (tileId) -> [[latA, lonA, latB, lonB, width m]] (degrees) of the
// runways within or near it (detail/build keeps roads off them).
function runwayIndex(apts: Variant): Variant;
// Move the runway ends of an airport onto the OpenStreetMap runway lines (the
// aeroway layer of the vector tiles the airfield is drawn from). Many ends in
// the database are given to 3 decimals only (~100 m): PHOG 02/20 lies 35-45 m
// beside the drawn runway, and a start there begins on the grass. Once per
// airport; a runway without a clear match keeps its ends. `fetchVec` is
// sw.mvt fetchVector (a JS function (z, x, y) -> promise). Returns a promise.
function snapRunways(apt: Variant; fetchVec: Variant): Variant;

implementation

var
  db: Variant;

function FT: Float; begin result := 0.3048; end;

function rad(d: Float): Float; begin result := (d * PI) / 180; end;

function loadAirports: Variant;
begin
  result := loadAirports('airports.tsv.gz');
end;

function loadAirports(const url: String): Variant;
begin
  if Truthy(db) then exit(Resolved(db));
  result := FetchGzText(url, 'airports').then(function (text: Variant): Variant
    begin
      db := parseAirports(JStr(text));
      result := db;
    end);
end;

// num(s): null for a missing / empty / non-numeric field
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

function pavedSurface(const surf: String): Boolean;
begin
  asm @result = /ASP|BIT|TAR|PAV|MAC|ASF|SEAL|HARD|CON|COM|COP|PEM|BRI/.test(@surf); end;
  result := result or (surf = 'C') or (surf = 'A') or (surf = 'B');
end;

function latLonOrNull(a, b: Variant): Variant;
begin
  if (not IsNullish(num(a))) and (not IsNullish(num(b))) then result := Arr([num(a), num(b)])
  else result := JNull;
end;

function parseAirports(const text: String): Variant;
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
      a.lat := lat;
      a.lon := lon;
      a.elev := numOr0(f[6]) * FT;
      a.name := f[7];
      a.city := f[8];
      a.country := f[9];
      a.rwys := NewArr;
      apts.push(a);
    end else if (f0 = 'R') and (nf >= 13) and (ArrLen(apts) > 0) then
    begin
      var a := apts[ArrLen(apts) - 1];
      var p := latLonOrNull(f[6], f[7]);
      var q := latLonOrNull(f[10], f[11]);
      var len := numOr0(f[1]) * FT;
      if Truthy(p) and Truthy(q) then
      begin
        var d := distance(llaToPos(rad(p[0]), rad(p[1]), 0), llaToPos(rad(q[0]), rad(q[1]), 0));
        if (len < 100) or ((d > 200) and (Abs(d - len) > 0.3 * len)) then len := d;
      end;
      var w := numOr0(f[2]) * FT;
      var surf: String := f[3].toUpperCase();
      var paved := pavedSurface(surf);
      var width: Float;
      if (w >= 6) and (w <= 100) then width := w
      else if paved then
      begin
        if len >= 2400 then width := 45 else if len >= 1500 then width := 30 else width := 23;
      end else width := 25;
      var r := NewObj;
      r.len := len;
      r.width := width;
      r.paved := paved;
      r.surface := surf;
      r.ident := Arr([f[5].toUpperCase(), f[9].toUpperCase()]);
      r.pos := Arr([p, q]);
      r.disp := Arr([numOr0(f[8]) * FT, numOr0(f[12]) * FT]);
      a.rwys.push(r);
    end;
  end;
  result := apts;
end;

function searchAirports(apts: Variant; const q: String; limit: Integer = 12): Variant;
begin
  var qq: String := Variant(q).trim().toUpperCase();
  if qq = '' then exit(NewArr);
  var exact := NewArr;
  for var i := 0 to ArrLen(apts) - 1 do
  begin
    var a := apts[i];
    if (JStr(a.ident) = qq) or (JStr(a.iata) = qq) then exact.push(a);
  end;
  var rest := NewArr;
  for var i := 0 to ArrLen(apts) - 1 do
  begin
    var a := apts[i];
    if Truthy(exact.includes(a)) then continue;
    if Truthy(a.ident.startsWith(qq)) or Truthy(a.name.toUpperCase().includes(qq)) or Truthy(a.city.toUpperCase().includes(qq)) then rest.push(a);
  end;
  rest.sort(function (a, b: Variant): Float
    begin
      result := JNum(b.kind) - JNum(a.kind);
      if result = 0 then result := ArrLen(b.rwys) - ArrLen(a.rwys);
    end);
  result := exact.concat(rest).slice(0, limit);
end;

function start(rwy: Variant; e: Integer; from, &to: Variant; name: Variant): Variant;
begin
  result := NewObj;
  result.rwy := rwy;
  result.&end := e;
  result.from := from;
  result.&to := &to;
  result.name := OrElse(name, '?');
end;

function runwayStarts(apt: Variant): Variant;
begin
  result := NewArr;
  for var i := 0 to ArrLen(apt.rwys) - 1 do
  begin
    var r := apt.rwys[i];
    if (not Truthy(r.pos[0])) or (not Truthy(r.pos[1])) then continue;
    result.push(start(r, 0, r.pos[0], r.pos[1], r.ident[0]));
    result.push(start(r, 1, r.pos[1], r.pos[0], r.ident[1]));
  end;
end;

function cellKey(la, lo: Float): String;
begin
  result := JStr(MathFloor(la)) + ',' + JStr(MathFloor(lo));
end;

function runwayIndex(apts: Variant): Variant;
begin
  var cells := NewMap;
  for var ai := 0 to ArrLen(apts) - 1 do
  begin
    var rw := apts[ai].rwys;
    for var ri := 0 to ArrLen(rw) - 1 do
    begin
      var r := rw[ri];
      if IsNullish(r.pos) or (not Truthy(r.pos[0])) or (not Truthy(r.pos[1])) then continue;
      var p := r.pos[0]; var q := r.pos[1];
      var rec := Arr([p[0], p[1], q[0], q[1], r.width]);
      var k1 := cellKey(JNum(p[0]), JNum(p[1])); var k2 := cellKey(JNum(q[0]), JNum(q[1]));
      var ks: TStrArray := [k1];
      if k2 <> k1 then ks.Add(k2);
      for var k in ks do
      begin
        if not Truthy(cells.has(k)) then cells.set(k, NewArr);
        cells.get(k).push(rec);
      end;
    end;
  end;
  var fn := function (id: Variant): Variant
    begin
      var D := 180 / PI;
      var nw := id.latLon(0, 0); var se := id.latLon(1, 1);
      var n := JNum(nw[0]); var w := JNum(nw[1]); var s := JNum(se[0]); var e := JNum(se[1]);
      var m := 0.01; // (~1 km: a runway reaching in from beside the tile)
      var lo0 := s * D - m; var lo1 := w * D - m; var hi0 := n * D + m; var hi1 := e * D + m;
      var &out := NewSet;
      for var la := Floor(lo0) - 1 to Floor(hi0) do
        for var ln := Floor(lo1) - 1 to Floor(hi1) do
        begin
          var lst := cells.get(IntToStr(la) + ',' + IntToStr(ln));
          if not Truthy(lst) then continue;
          for var i := 0 to ArrLen(lst) - 1 do
          begin
            var r := lst[i];
            var a0 := JNum(r[0]); var a1 := JNum(r[1]); var b0 := JNum(r[2]); var b1 := JNum(r[3]);
            if (Max(a0, b0) < lo0) or (Min(a0, b0) > hi0) or (Max(a1, b1) < lo1) or (Min(a1, b1) > hi1) then continue;
            &out.add(r);
          end;
        end;
      asm @result = [...@out]; end;
    end;
  asm @result = @fn; end;
end;


// a runway designator compared without leading zeros: "02" = "2", "09L" = "9L"
function rwKey(s: Variant): String;
begin
  asm @result = String((@s) || '').trim().toUpperCase().replace(/^0+(?=\d)/, ''); end;
end;

function snapTiles(apt: Variant; tiles: Variant): Variant; forward;

// one tile's vector data with where it is (a function: the loop's x, y would be shared by the closures)
function tileJob(fetchVec: Variant; z, x, y: Integer): Variant;
begin
  asm @result = (@fetchVec)(@z, @x, @y).then((vt) => ({ vt: vt, x: @x, y: @y })); end;
end;

function snapRunways(apt: Variant; fetchVec: Variant): Variant;
begin
  if Truthy(apt.free) or Truthy(apt.snapped) then exit(Resolved(Undefined));
  var rws := NewArr;
  for var i := 0 to ArrLen(apt.rwys) - 1 do
  begin
    var r := apt.rwys[i];
    if Truthy(r.pos[0]) and Truthy(r.pos[1]) then rws.push(r);
  end;
  if ArrLen(rws) = 0 then exit(Resolved(Undefined));
  var Z := 14;
  var N := Pow(2, Z);
  // the tiles round all runway ends (300 m more: an end may be that far off)
  var lats: TFloatArray := [];
  var lons: TFloatArray := [];
  for var i := 0 to ArrLen(rws) - 1 do
  begin
    var r := rws[i];
    lats.Add(Float(r.pos[0][0])); lats.Add(Float(r.pos[1][0]));
    lons.Add(Float(r.pos[0][1])); lons.Add(Float(r.pos[1][1]));
  end;
  var mLat: Float := 0.003;
  var mLon := 0.003 / Max(0.2, Cos(rad(apt.lat)));
  var tx := lambda (lon: Float): Float => ((lon + 180) / 360) * N;
  var ty := function (lat: Float): Float
    begin
      var s := Sin(rad(lat));
      result := (0.5 - Ln((1 + s) / (1 - s)) / RT(4 * PI)) * N;
    end;
  var x0 := MathFloor(tx(MinArr(lons) - mLon));
  var x1 := MathFloor(tx(MaxArr(lons) + mLon));
  var y0 := MathFloor(ty(MaxArr(lats) + mLat));
  var y1 := MathFloor(ty(MinArr(lats) - mLat));
  if (x1 - x0 + 1) * (y1 - y0 + 1) > 16 then exit(Resolved(Undefined));
  var jobs := NewArr;
  for var x := Integer(x0) to Integer(x1) do
    for var y := Integer(y0) to Integer(y1) do
      jobs.push(tileJob(fetchVec, Z, x, y));
  // (a tile that fails: no snapping at all, rather than half the runway)
  result := PromiseAll(jobs).then(function (tiles: Variant): Variant
    begin
      result := snapTiles(apt, tiles);
    end);
end;

function snapTiles(apt: Variant; tiles: Variant): Variant;
begin
  var N := Pow(2, 14);
  var rws := NewArr;
  for var i := 0 to ArrLen(apt.rwys) - 1 do
  begin
    var r := apt.rwys[i];
    if Truthy(r.pos[0]) and Truthy(r.pos[1]) then rws.push(r);
  end;
  // the OSM runway lines, in degrees
  var lines := NewArr;
  for var ti := 0 to ArrLen(tiles) - 1 do
  begin
    var vt := tiles[ti].vt;
    var x: Float := tiles[ti].x;
    var y: Float := tiles[ti].y;
    var al := NewArr;
    if Truthy(vt) and Truthy(vt.aeroLines) then al := vt.aeroLines;
    for var li := 0 to ArrLen(al) - 1 do
    begin
      var l := al[li];
      if (not Truthy(l.runway)) or (ArrLen(l.pts) < 2) then continue;
      var ext: Float := vt.extent;
      var pts := NewArr;
      for var k := 0 to ArrLen(l.pts) - 1 do
      begin
        var px: Float := l.pts[k][0];
        var py: Float := l.pts[k][1];
        pts.push(Arr([(ArcTan(SinhF(PI * (1 - (2 * RT(y + py / ext)) / N))) * 180) / PI, (RT(x + px / ext) / N) * 360 - 180]));
      end;
      var refs: Variant := JNull;
      if Truthy(l.name) then
      begin
        var parts: Variant;
        asm @parts = (@l).name.toUpperCase().split('/'); end;
        refs := NewArr;
        for var k := 0 to ArrLen(parts) - 1 do refs.push(rwKey(parts[k]));
      end;
      lines.push(O(['refs', refs, 'pts', pts]));
    end;
  end;
  for var ri := 0 to ArrLen(rws) - 1 do
  begin
    var r := rws[ri];
    // metres east / north of the runway's middle
    var p := r.pos[0];
    var q := r.pos[1];
    var cLat := (Float(p[0]) + Float(q[0])) / 2;
    var cLon := (Float(p[1]) + Float(q[1])) / 2;
    var kx := 111320 * Cos(rad(cLat));
    var ky: Float := 110574;
    var a: TVec := [(Float(p[1]) - cLon) * kx, (Float(p[0]) - cLat) * ky];
    var b: TVec := [(Float(q[1]) - cLon) * kx, (Float(q[0]) - cLat) * ky];
    var len := Hypot2(b[0] - a[0], b[1] - a[1]);
    if len < 100 then continue;
    var u: TVec := [(b[0] - a[0]) / len, (b[1] - a[1]) / len];
    var ids := NewArr;
    for var k := 0 to ArrLen(r.ident) - 1 do ids.push(rwKey(r.ident[k]));
    var pts: TVecArray := [];
    for var li := 0 to ArrLen(lines) - 1 do
    begin
      var l := lines[li];
      var named := false;
      if Truthy(l.refs) then
        for var k := 0 to ArrLen(ids) - 1 do
          if (JStr(ids[k]) <> '') and Truthy(l.refs.includes(ids[k])) then named := true;
      if Truthy(l.refs) and not named then continue;
      var m: TVecArray := [];
      for var k := 0 to ArrLen(l.pts) - 1 do m.Add([(Float(l.pts[k][1]) - cLon) * kx, (Float(l.pts[k][0]) - cLat) * ky]);
      var d: TVec := [m[m.Length - 1][0] - m[0][0], m[m.Length - 1][1] - m[0][1]];
      var dl := Hypot2(d[0], d[1]);
      // parallel (within 10°) and on the line (100 m, 150 m for a line named so)
      if (dl < 1) or (Abs(d[0] * u[0] + d[1] * u[1]) / dl < Cos(rad(10))) then continue;
      var off := -Inf;
      for var v in m do off := Max(off, Abs(v[0] * u[1] - v[1] * u[0]));
      var lim: Float := 100;
      if named then lim := 150;
      if off > lim then continue;
      for var v in m do pts.Add(v);
    end;
    if pts.Length < 2 then continue;
    // the line through them (principal axis) and its two ends
    var c: TVec := [0.0, 0.0];
    for var v in pts do
    begin
      c[0] := c[0] + v[0] / pts.Length;
      c[1] := c[1] + v[1] / pts.Length;
    end;
    var sxx: Float := 0;
    var sxy: Float := 0;
    var syy: Float := 0;
    for var v in pts do
    begin
      var dx := v[0] - c[0];
      var dy := v[1] - c[1];
      sxx := sxx + dx * dx;
      sxy := sxy + dx * dy;
      syy := syy + dy * dy;
    end;
    var ang := 0.5 * ArcTan2(2 * sxy, sxx - syy);
    var dir: TVec := [Cos(ang), Sin(ang)];
    if dir[0] * u[0] + dir[1] * u[1] < 0 then dir := [-dir[0], -dir[1]];
    var t0 := Inf;
    var t1 := -Inf;
    for var v in pts do
    begin
      var t := (v[0] - c[0]) * dir[0] + (v[1] - c[1]) * dir[1];
      t0 := Min(t0, t);
      t1 := Max(t1, t);
    end;
    var na: TVec := [c[0] + dir[0] * t0, c[1] + dir[1] * t0];
    var nb: TVec := [c[0] + dir[0] * t1, c[1] + dir[1] * t1];
    // only a fix, not another runway: each end within 250 m of the database's
    if (Hypot2(na[0] - a[0], na[1] - a[1]) > 250) or (Hypot2(nb[0] - b[0], nb[1] - b[1]) > 250) then continue;
    r.pos := Arr([Arr([cLat + na[1] / ky, cLon + na[0] / kx]), Arr([cLat + nb[1] / ky, cLon + nb[0] / kx])]);
  end;
  apt.snapped := true;
  result := Undefined;
end;

end.
