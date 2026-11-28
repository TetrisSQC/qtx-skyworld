unit sw.snowmap;

// 1:1 port of NativeJS/src/snowmap.js
// Today's real snow cover (port of snowmap.rs, level 2 of the snow): where the
// satellites saw snow, the snow line comes down to the ground; where they saw
// none, it stays up on the peaks. The worked-out snow line (sw.weather) still
// shapes it inside each cell: the slope, the shady side.
//
// Source: NOAA/NESDIS and U.S. National Ice Center, "IMS Daily Northern
// Hemisphere Snow and Ice Analysis at 1 km, 4 km, and 24 km Resolutions,
// Version 1", distributed by NSIDC (G02156, doi:10.7265/N52R3PMC). The 4 km
// analysis, about 450 KB gzipped, one a day, through proxy.php (NSIDC sends no
// CORS headers). Northern hemisphere only.
//
// The file is ASCII: a header, then 6144 rows of 6144 digits, the bottom row
// first: 0 outside the hemisphere, 1 open water, 2 land without snow, 3 sea
// or lake ice, 4 snow-covered land. The grid is polar stereographic on WGS 84,
// true scale at 60°N, 80°W pointing down from the pole, 4 km cells, the pole
// in the middle. Pure: sw.snow_worker fetches and reads it.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo;

const
  // cells across the IMS 4 km grid
  GRID = 6144;
  // texels across the map round the aircraft (RG8), and a texel's side (m): about 1000 km
  N = 256;
  CELL = 4000;
  // how far the camera may move from the map's centre before it is redrawn (m)
  MOVE = 100000;
  // the same under unique names (GRID, N, CELL, MOVE exist in other units too: the last used one wins)
  SNOW_GRID = GRID;
  SNOW_N = N;
  SNOW_CELL = CELL;
  SNOW_MOVE = MOVE;

type
  // A streaming reader of the ASCII grid: feed it the decompressed bytes in
  // pieces; `bits` (a Uint8Array) holds two bits a cell (0 outside, 1 water,
  // 2 bare land, 3 snow or ice), row 0 the bottom one.
  TGridReader = class
  public
    n: Integer;
    bits: Variant;
    row: Integer;
    line: Variant;
    len: Integer;
    digits: Boolean;
    bad: Boolean;
    constructor Create(an: Integer = GRID);
    procedure feed(bytes: Variant);
    procedure endLine;
    function finish: Boolean;
    function done: Boolean;
  end;

// The URL parameters of the analysis for a UTC day `daysAgo` days before `now` (ms): {y, d} (d 1-based).
function utcDay(now: Float; daysAgo: Integer): Variant;
// the class (0..3) of a cell, row 0 the bottom one
function classAt(bits: Variant; col, row: Integer; n: Integer = GRID): Integer;
// Where a place (degrees) falls on the IMS grid: [column, row from the bottom]; null south of the equator or off it.
function cellOf(lat, lon: Float): Variant;
// The map round c (a point on the sea-level sphere): per texel the share of
// land under snow or ice (R) and the share the analysis says anything about (G). N x N x 2 bytes (Uint8Array).
function buildMap(bits: Variant; const c: TVec): Variant;
// how much the analysis of day `ddd` (1-based) counts on the game's day `doy` (0 = January 1st), 0..1
function dayWeight(ddd, doy: Float): Float;

implementation

const
  GRID_CELL = 4000;
  // the game's day may be this far (days) from the analysis' and still use it fully; from twice as far, not at all
  NEAR_DAYS = 3;

function utcDay(now: Float; daysAgo: Integer): Variant;
begin
  var y, mo, da: Integer;
  var t0 := now - daysAgo * 86400e3;
  asm
    var t = new Date(@t0);
    @y = t.getUTCFullYear(); @mo = t.getUTCMonth(); @da = t.getUTCDate();
  end;
  var a, b: Float;
  asm @a = Date.UTC(@y, @mo, @da); @b = Date.UTC(@y, 0, 1); end;
  result := NewObj;
  result.y := y;
  result.d := MathFloor((a - b) / 86400e3) + 1;
end;

{ TGridReader }

constructor TGridReader.Create(an: Integer = GRID);
begin
  n := an;
  bits := U8(Ceil((an * an) / 4));
  row := 0;
  line := U8(an + 2);
  len := 0;
  digits := true;
  bad := false;
end;

procedure TGridReader.feed(bytes: Variant);
begin
  var nn := n;
  var ln := line;
  for var k := 0 to ArrLen(bytes) - 1 do
  begin
    var b := Integer(bytes[k]);
    if b = 10 then
    begin
      endLine;
      continue;
    end;
    if (b = 13) or (b = 32) or (b = 9) then continue;
    if len <= nn then ln[len] := b;
    len := len + 1;
    if (b < 48) or (b > 57) then digits := false;
  end;
end;

procedure TGridReader.endLine;
begin
  if (len = n) and digits and not bad then
  begin
    if row = n then bad := true
    else
    begin
      var base := row * n;
      var bs := bits; var ln := line;
      for var col := 0 to n - 1 do
      begin
        var v := Integer(ln[col]) - 48;
        if v > 4 then
        begin
          bad := true;
          break;
        end;
        var c := v;
        if v >= 3 then c := 3;
        var i := base + col;
        bs[i shr 2] := Integer(bs[i shr 2]) or (c shl ((i and 3) * 2));
      end;
      row := row + 1;
    end;
  end;
  len := 0;
  digits := true;
end;

function TGridReader.finish: Boolean;
begin
  if len <> 0 then endLine;
  result := done;
end;

function TGridReader.done: Boolean;
begin
  result := (not bad) and (row = n);
end;

function classAt(bits: Variant; col, row: Integer; n: Integer = GRID): Integer;
begin
  var i := row * n + col;
  result := (Integer(bits[i shr 2]) shr ((i and 3) * 2)) and 3;
end;

function EE: Float; begin result := 0.0818191908426; end;

function tfun(phi: Float): Float;
begin
  var es := EE * Sin(phi);
  result := Tan(PI / 4 - phi / 2) / Pow((1 - es) / (1 + es), EE / 2);
end;

function cellOf(lat, lon: Float): Variant;
begin
  if lat < 0 then exit(JNull);
  var A: Float := 6378137;
  var ts := (60 * PI) / 180;
  var mc := Cos(ts) / Sqrt(1 - Pow(EE * Sin(ts), 2));
  var rho := (A * mc * tfun((lat * PI) / 180)) / tfun(ts);
  var dl := ((lon + 80) * PI) / 180;
  var x := rho * Sin(dl); var y := -rho * Cos(dl);
  var half := (GRID * GRID_CELL) / 2;
  var c := (x + half) / GRID_CELL; var r := (y + half) / GRID_CELL;
  if (c >= 0) and (c < GRID) and (r >= 0) and (r < GRID) then result := Arr([MathFloor(c), MathFloor(r)])
  else result := JNull;
end;

function buildMap(bits: Variant; const c: TVec): Variant;
begin
  var en := enu(c);
  var e := en[0]; var nv := en[1];
  var px := U8(N * N * 2);
  var subs: TFloatArray := [0.25, 0.75];
  for var j := 0 to N - 1 do
    for var i := 0 to N - 1 do
    begin
      var snow := 0; var known := 0;
      for var sy in subs do
        for var sx in subs do
        begin
          var x := (i + sx - N / 2) * CELL; var y := (N / 2 - j - sy) * CELL;
          var ll := posToLla([c[0] + e[0] * x + nv[0] * y, c[1] + e[1] * x + nv[1] * y, c[2] + e[2] * x + nv[2] * y]);
          var gc := cellOf((ll[0] * 180) / PI, (ll[1] * 180) / PI);
          if IsNullish(gc) then continue;
          var k := classAt(bits, Integer(gc[0]), Integer(gc[1]));
          if k = 2 then known := known + 1
          else if k = 3 then
          begin
            known := known + 1;
            snow := snow + 1;
          end;
        end;
      var k := (j * N + i) * 2;
      px[k] := MathFloor((snow * 255) / 4);
      px[k + 1] := MathFloor((known * 255) / 4);
    end;
  result := px;
end;

function dayWeight(ddd, doy: Float): Float;
begin
  var d := FMod(FMod(doy - (ddd - 1), 365) + 365, 365);
  var days := Min(d, 365 - d);
  result := Min(Max((2 * NEAR_DAYS - days) / NEAR_DAYS, 0), 1);
end;

end.
