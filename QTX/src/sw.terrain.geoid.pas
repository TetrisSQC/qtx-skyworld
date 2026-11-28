unit sw.terrain.geoid;

// 1:1 port of NativeJS/src/terrain/geoid.js
// The elevation tiles (AWS Terrarium) give heights above the WGS84 ellipsoid,
// not above sea level, north of 60°N outside Alaska (their ArcticDEM part):
// Iceland stands ~65 m too high, so every coast there is a 65 m wall. Checked
// against airport elevations: diff = geoid height across Iceland, Greenland,
// Finland, north Sweden, Canada and Russia; south of 60°N and in Alaska
// (USGS data) the tiles are already above sea level.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.terrain.geoid_data;

// EGM96 geoid height (m) at latDeg >= 59, lonDeg; bilinear on the 1° grid
function geoidN(latDeg, lonDeg: Float): Float;
// whether the tiles' heights at latDeg, lonDeg are above the ellipsoid
function ellipsoidal(latDeg, lonDeg: Float): Boolean;
// sea-level height for a tile sample v (m) where `ellipsoidal`; the sea (bathymetry) is left alone
function toSeaLevel(v, n: Float): Float;
// Put a decoded elevation tile (n x n samples, row by row, metres; a typed
// array) of TileId id on sea level where it needs it. In place.
function fixEllipsoid(h: Variant; n: Integer; id: TTileId): Boolean;

implementation

const
  ROWS = 32;
  COLS = 360;
  LAT0 = 59;

var
  grid: Variant;

function table: Variant;
begin
  if IsUndef(grid) then
  begin
    var b64 := GEOID_N;
    asm
      const s = atob(@b64);
      const g = new Int8Array(s.length);
      for (let i = 0; i < s.length; i++) g[i] = (s.charCodeAt(i) << 24) >> 24;
      @grid = g;
    end;
  end;
  result := grid;
end;

function geoidN(latDeg, lonDeg: Float): Float;
begin
  var g := table;
  var fy := Min(Max(latDeg - LAT0, 0), RT(ROWS) - 1.0001);
  var fx := FMod(FMod(lonDeg + 180, 360) + 360, 360);
  var y0 := Floor(fy);
  var x0 := Floor(fx) mod COLS;
  var x1 := (x0 + 1) mod COLS;
  var a := fx - MathFloor(fx); var b := fy - y0;
  var r0 := y0 * COLS; var r1 := (y0 + 1) * COLS;
  var g00: Float := g[r0 + x0]; var g01: Float := g[r0 + x1];
  var g10: Float := g[r1 + x0]; var g11: Float := g[r1 + x1];
  result := (g00 * (1 - a) + g01 * a) * (1 - b) + (g10 * (1 - a) + g11 * a) * b;
end;

function ellipsoidal(latDeg, lonDeg: Float): Boolean;
begin
  result := (latDeg >= 60) and not ((lonDeg <= -141) or (lonDeg >= 172));
end;

function toSeaLevel(v, n: Float): Float;
begin
  if n >= 0 then
  begin
    if v > 0 then exit(Max(v - n, 0.5)) else exit(v);
  end;
  if v > n then result := v - n else result := v;
end;

function fixEllipsoid(h: Variant; n: Integer; id: TTileId): Boolean;
begin
  var latN := id.latLon(0.5, 0)[0];
  if (latN * 180) / PI < 60 then exit(false);
  var any := false;
  var lons: TFloatArray := [];
  for var i := 0 to n - 1 do lons.Add((id.latLon((i + 0.5) / n, 0.5)[1] * 180) / PI);
  for var j := 0 to n - 1 do
  begin
    var lat := (id.latLon(0.5, (j + 0.5) / n)[0] * 180) / PI;
    if lat < 60 then continue;
    for var i := 0 to n - 1 do
    begin
      if not ellipsoidal(lat, lons[i]) then continue;
      var k := j * n + i;
      h[k] := toSeaLevel(JNum(h[k]), geoidN(lat, lons[i]));
      any := true;
    end;
  end;
  result := any;
end;

end.
