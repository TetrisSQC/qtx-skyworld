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

end.
